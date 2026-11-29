import SwiftUI
import UIKit

public struct SpecialPracticeView: View {
    public let workspace: LearningWorkspace
    @Bindable public var sessionStore: AppSessionStore

    @State private var items: [SpecialPracticeItem] = []
    @State private var isLoading: Bool = false
    @State private var statusBanner: String?
    @State private var cachingPaperUUID: String?

    public init(workspace: LearningWorkspace, sessionStore: AppSessionStore) {
        self.workspace = workspace
        self.sessionStore = sessionStore
    }

    public var body: some View {
        List {
            if let statusBanner {
                Section {
                    Label(statusBanner, systemImage: "checkmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(.green)
                }
            }

            if items.isEmpty && isLoading {
                ProgressView("加载专练题单…").frame(maxWidth: .infinity)
            } else if items.isEmpty {
                ContentUnavailableView("暂无专练题单", systemImage: "target", description: Text("由 Agent 推送的定向复习专练会展示在这里"))
            } else {
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(item.title).font(.headline)
                            Spacer()
                            Text("\(item.questionCount) 题")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.accentColor.opacity(0.14), in: Capsule())
                        }
                        if let desc = item.description, !desc.isEmpty {
                            Text(desc).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                        }
                        HStack(spacing: 8) {
                            if let first = item.firstQuestion {
                                NavigationLink {
                                    QuestionWorkspaceView(
                                        workspace: workspace,
                                        questionUUID: first,
                                        sessionStore: sessionStore,
                                        specialPracticeBanner: "专练 · 第 1 / \(item.questionCount) 题",
                                        navigationContextParams: [
                                            URLQueryItem(name: "from", value: "paper"),
                                            URLQueryItem(name: "paper", value: item.uuid),
                                        ],
                                        collectionPreviewSource: "paper",
                                        collectionPreviewParams: [
                                            URLQueryItem(name: "paper", value: item.uuid),
                                        ]
                                    )
                                } label: {
                                    Label("开始刷题", systemImage: "play.fill")
                                        .font(.caption.weight(.semibold))
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            }

                            NavigationLink {
                                CollectionPreviewView(
                                    workspace: workspace,
                                    source: "paper",
                                    extraParams: [URLQueryItem(name: "paper", value: item.uuid)],
                                    sessionStore: sessionStore
                                )
                            } label: {
                                Label("预览", systemImage: "rectangle.grid.1x2")
                                    .font(.caption)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Button {
                                Task { await shareSpecialSet(item) }
                            } label: {
                                Label("域名分享", systemImage: "link").font(.caption)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Button {
                                Task { await downloadSetForOffline(item) }
                            } label: {
                                if cachingPaperUUID == item.uuid {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Label("离线缓存", systemImage: "arrow.down.circle").font(.caption)
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
        }
        .navigationTitle("专练模式")
        .refreshable { await load() }
        .task(id: workspace) { await load() }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        let scope = "\(APIClient.shared.cacheScopePrefix)|\(workspace.rawValue)"
        if items.isEmpty, let cached = await SQLiteStore.shared.loadCodable(SpecialPracticeListResponse.self, scope: scope, key: "special_practice") {
            items = cached.results
        }
        if let fresh = try? await APIClient.shared.request(SpecialPracticeListResponse.self, path: "/api/drill/special-practice/", workspace: workspace) {
            items = fresh.results
            await SQLiteStore.shared.saveCodable(fresh, scope: scope, key: "special_practice")
        }
    }

    private func shareSpecialSet(_ item: SpecialPracticeItem) async {
        if let resp = try? await APIClient.shared.request(
            DrillContentShareResponse.self,
            method: "POST",
            path: "/api/drill/papers/\(item.uuid)/share/",
            workspace: workspace
        ) {
            let canonical = APIClient.shared.canonicalShareURL(rawURL: resp.shareUrl, workspace: workspace)
            UIPasteboard.general.string = canonical
            statusBanner = "已复制整单规范域名分享：\(canonical)"
        }
    }

    /// Explicit opt-in offline download for a specific chosen Special Practice set.
    private func downloadSetForOffline(_ item: SpecialPracticeItem) async {
        cachingPaperUUID = item.uuid
        defer { cachingPaperUUID = nil }
        let scope = "\(APIClient.shared.cacheScopePrefix)|\(workspace.rawValue)"
        guard let preview = try? await APIClient.shared.request(
            CollectionPreviewResponse.self,
            path: "/api/drill/collection-preview/",
            queryItems: [
                URLQueryItem(name: "source", value: "paper"),
                URLQueryItem(name: "paper", value: item.uuid),
                URLQueryItem(name: "limit", value: "50"),
                URLQueryItem(name: "offset", value: "0"),
            ],
            workspace: workspace
        ) else { return }

        var cachedCount = 0
        for entry in preview.results {
            if let (rawData, _) = try? await APIClient.shared.requestRaw(
                method: "GET",
                path: "/api/drill/questions/\(entry.questionUuid)/",
                workspace: workspace
            ), let detail = try? JSONDecoder().decode(QuestionDetail.self, from: rawData) {
                await SQLiteStore.shared.saveOpenedQuestion(scope: scope, uuid: entry.questionUuid, detailData: rawData)
                for asset in (detail.questionAssets ?? []) + (detail.answerAssets ?? []) {
                    _ = try? await MediaDiskCache.shared.loadImage(asset: asset, workspace: workspace)
                }
                cachedCount += 1
            }
        }
        statusBanner = "已离线缓存「\(item.title)」共 \(cachedCount) 题及高清题图"
    }
}

public struct CollectionPreviewView: View {
    public let workspace: LearningWorkspace
    public let source: String
    public let extraParams: [URLQueryItem]
    @Bindable public var sessionStore: AppSessionStore
    public var showCloseButton: Bool
    public var locateUUID: String?
    public var onSelectQuestion: ((String) -> Void)?

    @State private var entries: [CollectionPreviewEntry] = []
    @State private var totalCount: Int = 0
    @State private var offset: Int = 0
    @State private var hasMore: Bool = false
    @State private var collectionVersion: String?
    @State private var jumpText: String = ""
    @State private var noticeMessage: String?
    @State private var isLoading: Bool = false
    @Environment(\.dismiss) private var dismiss

    public init(
        workspace: LearningWorkspace,
        source: String,
        extraParams: [URLQueryItem] = [],
        sessionStore: AppSessionStore,
        showCloseButton: Bool = false,
        locateUUID: String? = nil,
        onSelectQuestion: ((String) -> Void)? = nil
    ) {
        self.workspace = workspace
        self.source = source
        self.extraParams = extraParams
        self.sessionStore = sessionStore
        self.showCloseButton = showCloseButton
        self.locateUUID = locateUUID
        self.onSelectQuestion = onSelectQuestion
    }

    public var body: some View {
        ScrollView {
            LazyVStack(spacing: 14) {
                HStack {
                    Text("共 \(totalCount) 题 · 已加载 \(entries.count) 题")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    TextField("跳至题号", text: $jumpText)
                        .keyboardType(.numberPad)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 86)
                    Button("跳转") {
                        if let idx = Int(jumpText), idx >= 1 {
                            Task { await loadChunk(newOffset: max(0, idx - 1), reset: true, locate: nil) }
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.horizontal, 16)

                if let notice = noticeMessage, !notice.isEmpty {
                    Text(notice)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                if isLoading && entries.isEmpty {
                    ProgressView("加载题单预览…")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 48)
                }

                ForEach(entries) { entry in
                    if let onSelectQuestion {
                        Button {
                            onSelectQuestion(entry.questionUuid)
                            dismiss()
                        } label: {
                            PreviewEntryCard(
                                entry: entry,
                                workspace: workspace,
                                isHighlighted: entry.questionUuid == locateUUID
                            )
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 16)
                    } else {
                        NavigationLink {
                            QuestionWorkspaceView(
                                workspace: workspace,
                                questionUUID: entry.questionUuid,
                                sessionStore: sessionStore,
                                specialPracticeBanner: "\(source == "paper" ? "专练 · " : "")第 \(entry.index + 1) / \(max(1, totalCount)) 题",
                                navigationContextParams: extraParams,
                                collectionPreviewSource: source,
                                collectionPreviewParams: extraParams
                            )
                        } label: {
                            PreviewEntryCard(
                                entry: entry,
                                workspace: workspace,
                                isHighlighted: entry.questionUuid == locateUUID
                            )
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 16)
                    }
                }

                if hasMore {
                    Button("加载下一批（50 题）") {
                        Task { await loadChunk(newOffset: offset + 50, reset: false, locate: nil) }
                    }
                    .buttonStyle(.bordered)
                    .padding(.vertical, 12)
                }
            }
            .padding(.vertical, 12)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("题单全局预览")
        .toolbar {
            if showCloseButton {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .task { await loadChunk(newOffset: 0, reset: true, locate: locateUUID) }
    }

    private func loadChunk(newOffset: Int, reset: Bool, locate: String?) async {
        isLoading = true
        defer { isLoading = false }
        var items = extraParams.filter { !["source", "limit", "offset", "collection_version", "locate_uuid"].contains($0.name) } + [
            URLQueryItem(name: "source", value: source),
            URLQueryItem(name: "limit", value: "50"),
            URLQueryItem(name: "offset", value: String(newOffset)),
        ]
        if let locate, !locate.isEmpty {
            items.append(URLQueryItem(name: "locate_uuid", value: locate))
        }
        if !reset, let ver = collectionVersion {
            items.append(URLQueryItem(name: "collection_version", value: ver))
        }
        do {
            let resp = try await APIClient.shared.request(
                CollectionPreviewResponse.self,
                path: "/api/drill/collection-preview/",
                queryItems: items,
                workspace: workspace
            )
            totalCount = resp.count
            offset = resp.offset
            hasMore = resp.hasMore
            collectionVersion = resp.collectionVersion
            noticeMessage = resp.notice
            if let located = resp.located {
                jumpText = "\(located.index + 1)"
            }
            if reset { entries = resp.results } else { entries.append(contentsOf: resp.results) }
        } catch APIError.conflict {
            collectionVersion = nil
            await loadChunk(newOffset: newOffset, reset: true, locate: locate)
        } catch {}
    }
}

private struct PreviewEntryCard: View {
    let entry: CollectionPreviewEntry
    let workspace: LearningWorkspace
    var isHighlighted: Bool = false
    @State private var firstImage: UIImage?

    var body: some View {
        AdaptiveGlassCard(cornerRadius: 16) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("#\(entry.index + 1) · \(entry.label)")
                        .font(.subheadline.weight(.semibold))
                    if isHighlighted {
                        Text("当前")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor, in: Capsule())
                    }
                    Spacer()
                    QuestionStateBadge(state: entry.state ?? "unattempted", overdue: entry.reviewOverdue == true)
                }
                if let img = firstImage {
                    Image(uiImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxHeight: 220)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                } else if let md = entry.preview?.questionMarkdown, !md.isEmpty {
                    Text(md).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                }
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(isHighlighted ? Color.accentColor : Color.clear, lineWidth: 1.5)
        )
        .task {
            if firstImage == nil, let firstAsset = entry.preview?.assets?.first {
                firstImage = try? await MediaDiskCache.shared.loadImage(asset: firstAsset, workspace: workspace)
            }
        }
    }
}
