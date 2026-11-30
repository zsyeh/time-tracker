import Foundation
import Observation

public struct OfflineCacheTarget: Sendable, Hashable {
    public let workspace: LearningWorkspace
    /// `nil` means all books in this workspace; non-nil restricts to specific `document_id`s.
    public let documentIDs: Set<Int>?
    /// Exact selection from a curated group; an empty set intentionally downloads nothing.
    public let questionUUIDs: Set<String>?

    public init(workspace: LearningWorkspace, documentIDs: Set<Int>? = nil, questionUUIDs: Set<String>? = nil) {
        self.workspace = workspace
        self.documentIDs = documentIDs
        self.questionUUIDs = questionUUIDs
    }
}

/// Proactive, resumable, cancellable offline question-bank pre-cacher.
/// Downloads catalogs, question lists, per-question metadata JSON into `SQLiteStore`,
/// and streams question + answer images straight to `MediaDiskCache` with bounded concurrency.
@MainActor
@Observable
public final class QuestionBankOfflineCacher {
    public static let shared = QuestionBankOfflineCacher()

    public private(set) var isCaching: Bool = false
    public private(set) var phaseMessage: String = ""
    public private(set) var currentItemTitle: String = ""
    public private(set) var totalQuestions: Int = 0
    public private(set) var completedQuestions: Int = 0
    public private(set) var skippedQuestions: Int = 0
    public private(set) var failedQuestions: Int = 0
    public private(set) var downloadedAssets: Int = 0
    public private(set) var downloadedBytes: Int64 = 0
    public private(set) var lastCompletedNote: String?
    public private(set) var lastError: String?

    public var includeAnswerAssets: Bool = true
    public var skipAlreadyCached: Bool = true
    public var autoExpandBudgetIfNeeded: Bool = true

    private var activeTask: Task<Void, Never>?

    public init() {}

    public var progressFraction: Double {
        guard totalQuestions > 0 else { return 0 }
        return min(1.0, max(0.0, Double(completedQuestions) / Double(totalQuestions)))
    }

    public func loadCatalogBooks(for workspace: LearningWorkspace) async -> [CatalogDocument] {
        let scope = "\(APIClient.shared.cacheScopePrefix)|\(workspace.rawValue)"
        if let fresh = try? await APIClient.shared.request(
            DrillCatalogResponse.self,
            path: "/api/drill/catalog/",
            workspace: workspace
        ) {
            await SQLiteStore.shared.saveCodable(fresh, scope: scope, key: "catalog")
            return fresh.documents
        }
        if let cached = await SQLiteStore.shared.loadCodable(DrillCatalogResponse.self, scope: scope, key: "catalog") {
            return cached.documents
        }
        return []
    }

    public func startCaching(targets: [OfflineCacheTarget]) {
        guard !isCaching, !targets.isEmpty else { return }
        activeTask?.cancel()
        isCaching = true
        phaseMessage = "正在准备离线题库清单…"
        currentItemTitle = ""
        totalQuestions = 0
        completedQuestions = 0
        skippedQuestions = 0
        failedQuestions = 0
        downloadedAssets = 0
        downloadedBytes = 0
        lastError = nil
        lastCompletedNote = nil

        let includeAnswers = includeAnswerAssets
        let skipCached = skipAlreadyCached
        let autoExpand = autoExpandBudgetIfNeeded

        activeTask = Task { [weak self] in
            guard let self else { return }
            await self.runCachingPipeline(
                targets: targets,
                includeAnswers: includeAnswers,
                skipCached: skipCached,
                autoExpand: autoExpand
            )
        }
    }

    public func cancel() {
        activeTask?.cancel()
        activeTask = nil
        if isCaching {
            phaseMessage = "正在停止…"
        }
    }

    private func runCachingPipeline(
        targets: [OfflineCacheTarget],
        includeAnswers: Bool,
        skipCached: Bool,
        autoExpand: Bool
    ) async {
        defer {
            isCaching = false
            activeTask = nil
        }

        if autoExpand {
            let currentCap = await MediaDiskCache.shared.currentMaxMegabytes()
            if currentCap > 0 && currentCap < 4096 {
                await MediaDiskCache.shared.setMaxMegabytes(0)
            }
        }

        struct WorkItem: Sendable {
            let workspace: LearningWorkspace
            let uuid: String
            let label: String
            let bookTitle: String
        }

        var workItems: [WorkItem] = []
        var seenKeys = Set<String>()

        // Phase 1: Collect catalogs, lists, and target question UUIDs for each workspace
        for target in targets {
            if Task.isCancelled { break }
            let ws = target.workspace
            let wsName = ws == .ei ? "892 专业课" : "数学 Drill"
            let scope = "\(APIClient.shared.cacheScopePrefix)|\(ws.rawValue)"
            phaseMessage = "正在同步 \(wsName) 题库目录与清单…"

            // 1a. Cache catalog
            if let catalog = try? await APIClient.shared.request(
                DrillCatalogResponse.self,
                path: "/api/drill/catalog/",
                workspace: ws
            ) {
                await SQLiteStore.shared.saveCodable(catalog, scope: scope, key: "catalog")
            }

            // A curated selection must never fall back to downloading its entire book/workspace.
            if let uuids = target.questionUUIDs {
                for uuid in uuids.sorted() {
                    guard seenKeys.insert("\(ws.rawValue):\(uuid)").inserted else { continue }
                    workItems.append(WorkItem(workspace: ws, uuid: uuid, label: String(uuid.prefix(8)), bookTitle: "严选题"))
                }
                continue
            }

            // 1b. Cache PracticeListView page 1 so practice list opens immediately offline
            if target.documentIDs == nil {
                if let listResp = try? await APIClient.shared.request(
                    QuestionListResponse.self,
                    path: "/api/drill/questions/",
                    queryItems: [URLQueryItem(name: "page", value: "1")],
                    workspace: ws
                ) {
                    await SQLiteStore.shared.saveCodable(listResp, scope: scope, key: "qlist_page=1")
                }
            } else if let docIDs = target.documentIDs {
                for docID in docIDs {
                    if Task.isCancelled { break }
                    let qItems = [
                        URLQueryItem(name: "page", value: "1"),
                        URLQueryItem(name: "document", value: String(docID)),
                    ]
                    if let listResp = try? await APIClient.shared.request(
                        QuestionListResponse.self,
                        path: "/api/drill/questions/",
                        queryItems: qItems,
                        workspace: ws
                    ) {
                        await SQLiteStore.shared.saveCodable(listResp, scope: scope, key: "qlist_page=1&document=\(docID)")
                    }
                }
            }

            // 1c. Enumerate all target question UUIDs cleanly via heatmap (1 single API call!)
            var gatheredForWS = 0
            if let heatmap = try? await APIClient.shared.request(
                DrillHeatmapResponse.self,
                path: "/api/drill/heatmap/",
                queryItems: [URLQueryItem(name: "mode", value: "questions")],
                workspace: ws
            ) {
                await SQLiteStore.shared.saveCodable(heatmap, scope: scope, key: "heatmap_questions")
                for group in heatmap.groups {
                    if let filterDocs = target.documentIDs {
                        guard let docId = group.documentId, filterDocs.contains(docId) else { continue }
                    }
                    for cell in group.questions ?? [] {
                        let dedupeKey = "\(ws.rawValue):\(cell.uuid)"
                        guard seenKeys.insert(dedupeKey).inserted else { continue }
                        workItems.append(WorkItem(
                            workspace: ws,
                            uuid: cell.uuid,
                            label: cell.label ?? String(cell.uuid.prefix(8)),
                            bookTitle: group.document
                        ))
                        gatheredForWS += 1
                    }
                }
            }

            // 1d. Fallback to paginated /api/drill/questions/ if heatmap returned empty
            if gatheredForWS == 0 && !Task.isCancelled {
                let docList: [Int?] = target.documentIDs.map { Array($0).sorted().map(Optional.some) } ?? [nil]
                for docId in docList {
                    var page = 1
                    while !Task.isCancelled && page <= 300 {
                        var queryItems = [URLQueryItem(name: "page", value: String(page))]
                        if let docId {
                            queryItems.append(URLQueryItem(name: "document", value: String(docId)))
                        }
                        guard let resp = try? await APIClient.shared.request(
                            QuestionListResponse.self,
                            path: "/api/drill/questions/",
                            queryItems: queryItems,
                            workspace: ws
                        ) else { break }
                        let cacheKey = "qlist_\(queryItems.map { "\($0.name)=\($0.value ?? "")" }.joined(separator: "&"))"
                        await SQLiteStore.shared.saveCodable(resp, scope: scope, key: cacheKey)
                        for q in resp.results {
                            let dedupeKey = "\(ws.rawValue):\(q.uuid)"
                            guard seenKeys.insert(dedupeKey).inserted else { continue }
                            workItems.append(WorkItem(
                                workspace: ws,
                                uuid: q.uuid,
                                label: q.titleText,
                                bookTitle: q.documentName
                            ))
                        }
                        if resp.next == nil || resp.results.isEmpty { break }
                        page += 1
                    }
                }
            }
        }

        if Task.isCancelled {
            lastCompletedNote = "已取消离线题库缓存"
            phaseMessage = ""
            return
        }

        if workItems.isEmpty {
            lastError = "未能获取到可缓存的题目清单，请确认网络连接与登录状态"
            phaseMessage = ""
            return
        }

        totalQuestions = workItems.count
        phaseMessage = "正在缓存题干与高清题图（共 \(workItems.count) 题）…"

        // Phase 2: Bounded 4-worker parallel download & persistence
        let scopePrefix = APIClient.shared.cacheScopePrefix
        let maxConcurrency = 4

        var nextIndex = 0
        await withTaskGroup(of: OfflineItemOutcome.self) { group in
            func enqueueNext() {
                guard !Task.isCancelled, nextIndex < workItems.count else { return }
                let item = workItems[nextIndex]
                nextIndex += 1
                group.addTask {
                    await Self.cacheSingleQuestion(
                        uuid: item.uuid,
                        label: item.label,
                        bookTitle: item.bookTitle,
                        workspace: item.workspace,
                        scopePrefix: scopePrefix,
                        includeAnswers: includeAnswers,
                        skipCached: skipCached
                    )
                }
            }

            for _ in 0..<min(maxConcurrency, workItems.count) {
                enqueueNext()
            }

            for await outcome in group {
                completedQuestions += 1
                if outcome.skipped { skippedQuestions += 1 }
                if outcome.failed { failedQuestions += 1 }
                downloadedAssets += outcome.assetsDownloaded
                downloadedBytes += outcome.bytesDownloaded
                currentItemTitle = outcome.title
                enqueueNext()
            }
        }

        phaseMessage = ""
        currentItemTitle = ""
        let formattedSize = ByteCountFormatter.string(fromByteCount: max(0, downloadedBytes), countStyle: .file)
        if Task.isCancelled {
            lastCompletedNote = "已手动停止：已完成 \(completedQuestions)/\(totalQuestions) 题（新下载 \(downloadedAssets) 张图，\(formattedSize)），已缓存内容完好保留"
        } else if failedQuestions > 0 {
            lastCompletedNote = "缓存完成：共处理 \(completedQuestions) 题（跳过 \(skippedQuestions) 题、新下 \(downloadedAssets) 张图 \(formattedSize)、失败 \(failedQuestions) 题，可再次点击增量补全）"
        } else {
            lastCompletedNote = "离线题库缓存完成：共 \(completedQuestions) 题（跳过已有 \(skippedQuestions) 题、新下载 \(downloadedAssets) 张高清图，\(formattedSize)）"
        }
    }

    private struct OfflineItemOutcome: Sendable {
        let skipped: Bool
        let failed: Bool
        let assetsDownloaded: Int
        let bytesDownloaded: Int64
        let title: String
    }

    private nonisolated static func cacheSingleQuestion(
        uuid: String,
        label: String,
        bookTitle: String,
        workspace: LearningWorkspace,
        scopePrefix: String,
        includeAnswers: Bool,
        skipCached: Bool
    ) async -> OfflineItemOutcome {
        let displayTitle = bookTitle.isEmpty ? label : "\(bookTitle) · \(label)"
        let scope = "\(scopePrefix)|\(workspace.rawValue)"

        if skipCached, let existing = await SQLiteStore.shared.loadOpenedQuestion(scope: scope, uuid: uuid) {
            var requiredAssets = existing.questionAssets ?? []
            if includeAnswers {
                requiredAssets.append(contentsOf: existing.answerAssets ?? [])
            }
            var allAssetsPresent = true
            for asset in requiredAssets {
                if !(await MediaDiskCache.shared.hasCachedAsset(assetID: asset.id, workspace: workspace)) {
                    allAssetsPresent = false
                    break
                }
            }
            if allAssetsPresent {
                return OfflineItemOutcome(skipped: true, failed: false, assetsDownloaded: 0, bytesDownloaded: 0, title: displayTitle)
            }
        }

        do {
            let (rawData, _) = try await APIClient.shared.requestRaw(
                method: "GET",
                path: "/api/drill/questions/\(uuid)/",
                workspace: workspace
            )
            let detail = try JSONDecoder().decode(QuestionDetail.self, from: rawData)
            await SQLiteStore.shared.saveOpenedQuestion(scope: scope, uuid: uuid, detailData: rawData)

            var assetsToCache = detail.questionAssets ?? []
            if includeAnswers {
                assetsToCache.append(contentsOf: detail.answerAssets ?? [])
            }

            var downloadedCount = 0
            var downloadedBytes: Int64 = 0
            for asset in assetsToCache {
                if Task.isCancelled { break }
                let (didDownload, bytes) = try await MediaDiskCache.shared.prefetchAsset(asset: asset, workspace: workspace)
                if didDownload {
                    downloadedCount += 1
                    downloadedBytes += bytes
                }
            }
            return OfflineItemOutcome(skipped: false, failed: false, assetsDownloaded: downloadedCount, bytesDownloaded: downloadedBytes, title: displayTitle)
        } catch {
            return OfflineItemOutcome(skipped: false, failed: true, assetsDownloaded: 0, bytesDownloaded: 0, title: displayTitle)
        }
    }
}
