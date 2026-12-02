import Foundation
import Observation
import PencilKit
import UIKit

public enum ScratchpadPaperStyle: String, CaseIterable, Identifiable, Codable {
    case grid
    case dot
    case ruled
    case blank

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .grid: return "方格纸"
        case .dot: return "点阵纸"
        case .ruled: return "横线纸"
        case .blank: return "空白纸"
        }
    }

    public var systemImage: String {
        switch self {
        case .grid: return "grid"
        case .dot: return "circle.grid.3x3"
        case .ruled: return "line.3.horizontal"
        case .blank: return "doc"
        }
    }
}

public enum iCloudStorageMode: Equatable {
    case nativeContainer(folderName: String)
    case userBoundFolder(folderName: String)
    case localOnly

    public var displayTitle: String {
        switch self {
        case .nativeContainer(let name): return "原生 iCloud Drive 容器（\(name)）"
        case .userBoundFolder(let name): return "已绑定目录（\(name)）"
        case .localOnly: return "仅本机存储（未连接 iCloud Drive）"
        }
    }

    public var isCloudActive: Bool {
        if case .localOnly = self { return false }
        return true
    }
}

public struct PortableDraftMeta: Codable, Equatable {
    public var paperStyle: String
    public var pageCount: Int
    public var showOverlay: Bool
    public var updatedAt: Double

    public init(paperStyle: String = "grid", pageCount: Int = 1, showOverlay: Bool = true, updatedAt: Double = Date().timeIntervalSince1970) {
        self.paperStyle = paperStyle
        self.pageCount = max(1, pageCount)
        self.showOverlay = showOverlay
        self.updatedAt = updatedAt
    }
}

public struct iCloudSyncSummary: Equatable {
    public let uploadedFiles: Int
    public let downloadedFiles: Int
    public let pendingCloudDownloads: Int
    public let mode: iCloudStorageMode
    public let syncedAt: Date
    public let errorMessage: String?

    public init(
        uploadedFiles: Int,
        downloadedFiles: Int,
        pendingCloudDownloads: Int = 0,
        mode: iCloudStorageMode,
        syncedAt: Date,
        errorMessage: String? = nil
    ) {
        self.uploadedFiles = uploadedFiles
        self.downloadedFiles = downloadedFiles
        self.pendingCloudDownloads = pendingCloudDownloads
        self.mode = mode
        self.syncedAt = syncedAt
        self.errorMessage = errorMessage
    }
}

public struct LocalDraftItem: Identifiable, Hashable {
    public let scopeKey: String
    public let questionUUID: String
    public let bytes: Int64
    public let fileCount: Int
    public let updatedAt: Date

    public var id: String { "\(scopeKey)/\(questionUUID)" }

    /// Resolve only this account's question workspaces; never open another user's draft.
    public func workspace(for accountScopePrefix: String) -> LearningWorkspace? {
        [LearningWorkspace.drill, .ei].first {
            scopeKey == PencilDraftStore.portableScopeKey(from: "\(accountScopePrefix)|\($0.rawValue)")
        }
    }
}

public struct LocalDraftStats: Equatable {
    public let totalBytes: Int64
    public let questionCount: Int
    public let fileCount: Int
    public let items: [LocalDraftItem]
}

public struct DraftBackupFileEntry: Codable, Equatable {
    public let relativePath: String
    public let modifiedAt: Double
    public let data: Data
}

public struct DraftBackupArchive: Codable, Equatable {
    public let schemaVersion: Int
    public let exportedAt: Double
    public let files: [DraftBackupFileEntry]
}

public struct DraftBackupImportResult: Equatable {
    public let importedFiles: Int
    public let skippedOlderFiles: Int
    public let totalInArchive: Int
}

public enum DraftBackupArchiveError: LocalizedError {
    case noDraftsToExport
    case invalidArchiveFormat

    public var errorDescription: String? {
        switch self {
        case .noDraftsToExport:
            return "本机暂无可导出的 Apple Pencil 手写草稿"
        case .invalidArchiveFormat:
            return "所选文件不是有效的 Learning OS 草稿备份包（.losdrafts）"
        }
    }
}

public enum iCloudFolderBindError: LocalizedError {
    case bookmarkFailed(String)
    case folderNotWritable(String)

    public var errorDescription: String? {
        switch self {
        case .bookmarkFailed(let detail):
            return "无法保存该目录的持久访问权限：\(detail)"
        case .folderNotWritable(let detail):
            return "所选目录不可写入（请确保选择 iCloud Drive 内的普通文件夹）：\(detail)"
        }
    }
}

@MainActor
@Observable
public final class iCloudSyncStatusStore {
    public static let shared = iCloudSyncStatusStore()

    public var isSyncEnabled: Bool {
        didSet { UserDefaults.standard.set(isSyncEnabled, forKey: "icloud_draft_sync_enabled") }
    }
    public private(set) var mode: iCloudStorageMode = .localOnly
    public private(set) var isBindingFolder: Bool = false
    public private(set) var isSyncing: Bool = false
    public private(set) var lastSyncedAt: Date?
    public private(set) var lastSyncNote: String?
    public private(set) var lastSyncError: String?

    public init() {
        if UserDefaults.standard.object(forKey: "icloud_draft_sync_enabled") == nil {
            UserDefaults.standard.set(true, forKey: "icloud_draft_sync_enabled")
        }
        self.isSyncEnabled = UserDefaults.standard.bool(forKey: "icloud_draft_sync_enabled")
        // Fast synchronous seed from persisted folder name so UI never flickers "localOnly"
        if let savedName = UserDefaults.standard.string(forKey: PencilDraftStore.boundFolderNameDefaultsKey),
           UserDefaults.standard.data(forKey: PencilDraftStore.bookmarkDefaultsKey) != nil {
            self.mode = .userBoundFolder(folderName: savedName)
        }
        Task.detached(priority: .utility) {
            let resolved = await PencilDraftStore.shared.activeCloudMode()
            await MainActor.run {
                self.mode = resolved
            }
        }
    }

    public func refreshMode() async {
        mode = await PencilDraftStore.shared.activeCloudMode()
    }

    /// Binds a user-picked folder immediately on a background task (typically <100ms),
    /// updates UI state at once, and kicks off non-blocking two-way sync in the background.
    public func bindFolder(url: URL, precomputedBookmark: Data? = nil) async throws {
        isBindingFolder = true
        lastSyncError = nil
        let displayName = url.lastPathComponent.isEmpty ? "iCloud Drive" : url.lastPathComponent
        lastSyncNote = "正在绑定目录「\(displayName)」…"
        defer { isBindingFolder = false }

        do {
            let boundName = try await Task.detached(priority: .userInitiated) {
                try await PencilDraftStore.shared.bindUserCloudFolder(url: url, precomputedBookmark: precomputedBookmark)
            }.value
            mode = .userBoundFolder(folderName: boundName)
            isSyncEnabled = true
            lastSyncError = nil
            lastSyncNote = "已绑定「\(boundName)」，正在后台同步草稿…"

            // Kick off background sync without blocking the folder picker callback!
            Task { [weak self] in
                await self?.syncNow()
            }
        } catch {
            lastSyncError = error.localizedDescription
            lastSyncNote = nil
            throw error
        }
    }

    public func unbindFolder() async {
        await PencilDraftStore.shared.clearBoundUserCloudFolder()
        mode = await PencilDraftStore.shared.activeCloudMode()
        lastSyncError = nil
        lastSyncNote = "已解绑自定义 iCloud Drive 目录"
    }

    public func syncNow() async {
        guard isSyncEnabled, !isSyncing else { return }
        isSyncing = true
        lastSyncError = nil
        defer { isSyncing = false }

        let result = await Task.detached(priority: .userInitiated) {
            await PencilDraftStore.shared.syncAllWithiCloud()
        }.value

        mode = result.mode
        lastSyncedAt = result.syncedAt
        if let err = result.errorMessage {
            lastSyncError = err
            lastSyncNote = nil
        } else if result.mode.isCloudActive {
            if result.pendingCloudDownloads > 0 {
                lastSyncNote = "已上传 \(result.uploadedFiles) 项、拉取 \(result.downloadedFiles) 项；另有 \(result.pendingCloudDownloads) 个云端文件正在由系统下载，稍后可再次同步"
            } else {
                lastSyncNote = "同步完成（上传 \(result.uploadedFiles) 项，拉取 \(result.downloadedFiles) 项）"
            }
        } else {
            lastSyncNote = "当前仅本机保存；点击下方绑定任意 iCloud Drive 文件夹即可启用跨设备同步"
        }
    }
}

/// Dual-mode Local + iCloud Drive Apple Pencil draft persistence:
/// 1. User-bound iCloud Drive folder via Security-Scoped Bookmark (works 100% on SideStore/AltStore/TrollStore IPAs!).
/// 2. Native iCloud Drive Ubiquity Container (`iCloud.site.ehzsy.learningos`) when signed with iCloud entitlement.
/// 3. Always keeps a fast local mirror (`Application Support/LearningOS/Drafts`) so offline reopen is instantaneous.
public actor PencilDraftStore {
    public static let shared = PencilDraftStore()
    public static let containerID = "iCloud.site.ehzsy.learningos"
    static let bookmarkDefaultsKey = "icloud_bound_drafts_folder_bookmark"
    static let boundFolderNameDefaultsKey = "icloud_bound_drafts_folder_name"

    private let localRootDir: URL
    private var overrideCloudDir: URL?
    private var cachedNativeUbiquityChecked: Bool = false
    private var cachedNativeUbiquityURL: URL?

    public init(directoryURL: URL? = nil, cloudDirectoryURL: URL? = nil) {
        let baseDir: URL
        if let custom = directoryURL {
            baseDir = custom
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            baseDir = appSupport.appendingPathComponent("LearningOS/Drafts", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
        self.localRootDir = baseDir
        self.overrideCloudDir = cloudDirectoryURL
    }

    // MARK: - Portable Key Normalization (Server-IP Independent!)

    /// Normalizes a runtime scope like `https://47.95.10.128|u1|ei` into a portable
    /// iCloud directory key `u1_ei` so drafts stay matched even if the server IP/domain changes.
    public static func portableScopeKey(from scope: String) -> String {
        let parts = scope.split(separator: "|").map(String.init)
        let relevant: String
        if parts.count >= 3 {
            relevant = "\(parts[parts.count - 2])_\(parts[parts.count - 1])"
        } else if parts.count == 2 {
            relevant = parts[1]
        } else {
            relevant = scope
        }
        let cleaned = relevant.replacingOccurrences(of: "[^a-zA-Z0-9_-]", with: "_", options: .regularExpression)
        return cleaned.isEmpty ? "default" : cleaned
    }

    // MARK: - iCloud Root Resolution (Bound Folder OR Native Container)

    public func activeCloudMode() -> iCloudStorageMode {
        if let custom = overrideCloudDir {
            return .userBoundFolder(folderName: custom.lastPathComponent)
        }
        if let bound = resolveBoundFolderURL() {
            let savedName = UserDefaults.standard.string(forKey: Self.boundFolderNameDefaultsKey)
            let name = (savedName?.isEmpty == false ? savedName! : bound.lastPathComponent)
            return .userBoundFolder(folderName: name.isEmpty ? "iCloud Drive" : name)
        }
        if nativeUbiquityDraftsURL() != nil {
            return .nativeContainer(folderName: "Learning OS / Drafts")
        }
        return .localOnly
    }

    /// Creates (or stores a synchronously captured) security-scoped bookmark for the picked folder
    /// and verifies `LearningOS-Drafts/` can be created right away (supports empty iCloud folders
    /// with zero blocking NSFileCoordinator stalls).
    @discardableResult
    public func bindUserCloudFolder(url: URL, precomputedBookmark: Data? = nil) throws -> String {
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }

        let bookmark: Data
        if let precomputedBookmark, !precomputedBookmark.isEmpty {
            bookmark = precomputedBookmark
        } else {
            do {
                bookmark = try url.bookmarkData(
                    options: [],
                    includingResourceValuesForKeys: nil,
                    relativeTo: nil
                )
            } catch {
                do {
                    bookmark = try url.bookmarkData(
                        options: .minimalBookmark,
                        includingResourceValuesForKeys: nil,
                        relativeTo: nil
                    )
                } catch {
                    throw iCloudFolderBindError.bookmarkFailed(error.localizedDescription)
                }
            }
        }

        // Verify we can actually create/access the LearningOS-Drafts subfolder (works even on brand-new empty folders).
        var targetURL = url
        var resolvedGranted = false
        if !granted {
            var isStale = false
            if let resolved = try? URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &isStale) {
                targetURL = resolved
                resolvedGranted = resolved.startAccessingSecurityScopedResource()
            }
        }
        defer { if resolvedGranted { targetURL.stopAccessingSecurityScopedResource() } }

        let draftsDir = targetURL.appendingPathComponent("LearningOS-Drafts", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: draftsDir, withIntermediateDirectories: true)
        } catch {
            throw iCloudFolderBindError.folderNotWritable(error.localizedDescription)
        }

        let folderName = targetURL.lastPathComponent.isEmpty ? "iCloud Drive" : targetURL.lastPathComponent
        UserDefaults.standard.set(bookmark, forKey: Self.bookmarkDefaultsKey)
        UserDefaults.standard.set(folderName, forKey: Self.boundFolderNameDefaultsKey)
        return folderName
    }

    public func clearBoundUserCloudFolder() {
        UserDefaults.standard.removeObject(forKey: Self.bookmarkDefaultsKey)
        UserDefaults.standard.removeObject(forKey: Self.boundFolderNameDefaultsKey)
    }

    private func nativeUbiquityDraftsURL() -> URL? {
        if cachedNativeUbiquityChecked {
            return cachedNativeUbiquityURL
        }
        cachedNativeUbiquityChecked = true
        guard let root = FileManager.default.url(forUbiquityContainerIdentifier: Self.containerID)
                ?? FileManager.default.url(forUbiquityContainerIdentifier: nil) else {
            cachedNativeUbiquityURL = nil
            return nil
        }
        let dir = root
            .appendingPathComponent("Documents", isDirectory: true)
            .appendingPathComponent("Drafts", isDirectory: true)
        cachedNativeUbiquityURL = dir
        return dir
    }

    private func resolveBoundFolderURL() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: Self.bookmarkDefaultsKey) else { return nil }
        var isStale = false
        guard let url = try? URL(
            resolvingBookmarkData: data,
            options: [],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ) else {
            return nil
        }
        if isStale {
            let granted = url.startAccessingSecurityScopedResource()
            defer { if granted { url.stopAccessingSecurityScopedResource() } }
            if let refreshed = try? url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil) {
                UserDefaults.standard.set(refreshed, forKey: Self.bookmarkDefaultsKey)
            }
        }
        return url
    }

    private func withCloudRoot<T>(_ body: (URL) -> T) -> T? {
        guard UserDefaults.standard.object(forKey: "icloud_draft_sync_enabled") == nil
                || UserDefaults.standard.bool(forKey: "icloud_draft_sync_enabled") else {
            return nil
        }
        if let custom = overrideCloudDir {
            try? FileManager.default.createDirectory(at: custom, withIntermediateDirectories: true)
            return body(custom)
        }
        if let bound = resolveBoundFolderURL() {
            let granted = bound.startAccessingSecurityScopedResource()
            defer { if granted { bound.stopAccessingSecurityScopedResource() } }
            let draftsDir = bound.appendingPathComponent("LearningOS-Drafts", isDirectory: true)
            try? FileManager.default.createDirectory(at: draftsDir, withIntermediateDirectories: true)
            return body(draftsDir)
        }
        if let native = nativeUbiquityDraftsURL() {
            try? FileManager.default.createDirectory(at: native, withIntermediateDirectories: true)
            return body(native)
        }
        return nil
    }

    // MARK: - Non-Blocking Cloud Read / Write Helpers

    private func localQuestionDir(scope: String, questionUUID: String) -> URL {
        let key = Self.portableScopeKey(from: scope)
        let dir = localRootDir
            .appendingPathComponent(key, isDirectory: true)
            .appendingPathComponent(questionUUID, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func isDraftPayloadFile(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        return name == "overlay.pkdrawing"
            || name == "meta.json"
            || (name.hasPrefix("scratchpad_page_") && name.hasSuffix(".pkdrawing"))
    }

    private enum CloudReadResult {
        case data(Data)
        case downloading
        case missing
    }

    /// Reads a cloud draft file without stalling on undownloaded iCloud placeholders.
    private func safeCloudRead(url: URL) -> CloudReadResult {
        let fm = FileManager.default
        if fm.isUbiquitousItem(at: url) {
            let status = try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus
            if status == .notDownloaded {
                try? fm.startDownloadingUbiquitousItem(at: url)
                return .downloading
            }
        }
        guard fm.fileExists(atPath: url.path) else { return .missing }
        if let direct = try? Data(contentsOf: url, options: .mappedIfSafe) {
            return .data(direct)
        }
        return .missing
    }

    private func safeCloudWrite(data: Data, to url: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private func safeCloudRemove(url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    private func loadNewestFile(scope: String, questionUUID: String, filename: String) -> Data? {
        let localURL = localQuestionDir(scope: scope, questionUUID: questionUUID).appendingPathComponent(filename)
        let localMTime = (try? localURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        let localData = try? Data(contentsOf: localURL)

        let cloudResult: (Data?, Date)? = withCloudRoot { cloudRoot in
            let cloudURL = cloudRoot
                .appendingPathComponent(Self.portableScopeKey(from: scope), isDirectory: true)
                .appendingPathComponent(questionUUID, isDirectory: true)
                .appendingPathComponent(filename)
            if case .data(let data) = safeCloudRead(url: cloudURL) {
                let mtime = (try? cloudURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return (data, mtime)
            }
            return (nil, .distantPast)
        }

        if let (cloudData, cloudMTime) = cloudResult, let cloudData {
            if localData == nil || cloudMTime > localMTime {
                try? cloudData.write(to: localURL, options: .atomic)
                return cloudData
            }
        }
        return localData
    }

    private func saveMirrorFile(data: Data?, scope: String, questionUUID: String, filename: String) {
        let localURL = localQuestionDir(scope: scope, questionUUID: questionUUID).appendingPathComponent(filename)
        if let data {
            try? data.write(to: localURL, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: localURL)
        }

        _ = withCloudRoot { cloudRoot in
            let cloudURL = cloudRoot
                .appendingPathComponent(Self.portableScopeKey(from: scope), isDirectory: true)
                .appendingPathComponent(questionUUID, isDirectory: true)
                .appendingPathComponent(filename)
            if let data {
                _ = safeCloudWrite(data: data, to: cloudURL)
            } else {
                safeCloudRemove(url: cloudURL)
            }
        }
    }

    // MARK: - Public Drawing & Metadata API

    public func loadOverlayDrawing(scope: String, questionUUID: String) -> PKDrawing {
        guard let data = loadNewestFile(scope: scope, questionUUID: questionUUID, filename: "overlay.pkdrawing"),
              let drawing = try? PKDrawing(data: data) else {
            return PKDrawing()
        }
        return drawing
    }

    public func saveOverlayDrawing(_ drawing: PKDrawing, scope: String, questionUUID: String) {
        let data = drawing.strokes.isEmpty ? nil : drawing.dataRepresentation()
        saveMirrorFile(data: data, scope: scope, questionUUID: questionUUID, filename: "overlay.pkdrawing")
        let hasAny = hasAnyDrawingFiles(scope: scope, questionUUID: questionUUID)
        let portableScope = Self.portableScopeKey(from: scope)
        Task { @MainActor in
            DraftPresenceStore.shared.markDraftExists(hasAny, questionUUID: questionUUID, scopeKey: portableScope)
        }
    }

    public func loadScratchpadPage(scope: String, questionUUID: String, pageIndex: Int) -> PKDrawing {
        let filename = "scratchpad_page_\(max(0, pageIndex)).pkdrawing"
        guard let data = loadNewestFile(scope: scope, questionUUID: questionUUID, filename: filename),
              let drawing = try? PKDrawing(data: data) else {
            return PKDrawing()
        }
        return drawing
    }

    public func saveScratchpadPage(_ drawing: PKDrawing, scope: String, questionUUID: String, pageIndex: Int) {
        let filename = "scratchpad_page_\(max(0, pageIndex)).pkdrawing"
        let data = drawing.strokes.isEmpty ? nil : drawing.dataRepresentation()
        saveMirrorFile(data: data, scope: scope, questionUUID: questionUUID, filename: filename)
        let hasAny = hasAnyDrawingFiles(scope: scope, questionUUID: questionUUID)
        let portableScope = Self.portableScopeKey(from: scope)
        Task { @MainActor in
            DraftPresenceStore.shared.markDraftExists(hasAny, questionUUID: questionUUID, scopeKey: portableScope)
        }
    }

    public func loadPortableMeta(scope: String, questionUUID: String) -> PortableDraftMeta? {
        guard let data = loadNewestFile(scope: scope, questionUUID: questionUUID, filename: "meta.json") else {
            return nil
        }
        return try? JSONDecoder().decode(PortableDraftMeta.self, from: data)
    }

    public func savePortableMeta(_ meta: PortableDraftMeta, scope: String, questionUUID: String) {
        if let data = try? JSONEncoder().encode(meta) {
            saveMirrorFile(data: data, scope: scope, questionUUID: questionUUID, filename: "meta.json")
        }
    }

    public func clearQuestionDrafts(scope: String, questionUUID: String) {
        let localDir = localQuestionDir(scope: scope, questionUUID: questionUUID)
        try? FileManager.default.removeItem(at: localDir)
        let portableScope = Self.portableScopeKey(from: scope)
        _ = withCloudRoot { cloudRoot in
            let cloudDir = cloudRoot
                .appendingPathComponent(portableScope, isDirectory: true)
                .appendingPathComponent(questionUUID, isDirectory: true)
            safeCloudRemove(url: cloudDir)
        }
        Task { @MainActor in
            DraftPresenceStore.shared.markDraftExists(false, questionUUID: questionUUID, scopeKey: portableScope)
        }
    }

    /// Two-way timestamp-aware reconciliation between local Drafts and iCloud Drive.
    /// Strictly scoped to draft payload files so unrelated files in a user folder are never touched.
    public func syncAllWithiCloud() -> iCloudSyncSummary {
        let mode = activeCloudMode()
        guard mode.isCloudActive else {
            return iCloudSyncSummary(uploadedFiles: 0, downloadedFiles: 0, mode: mode, syncedAt: Date())
        }

        var uploaded = 0
        var downloaded = 0
        var pendingDownloads = 0

        let didRun: Bool? = withCloudRoot { cloudRoot in
            let localFiles = enumerateRelativeDraftFiles(under: localRootDir)
            let cloudFiles = enumerateRelativeDraftFiles(under: cloudRoot)
            let allPaths = Set(localFiles.keys).union(cloudFiles.keys)

            for rel in allPaths {
                let localURL = localRootDir.appendingPathComponent(rel)
                let cloudURL = cloudRoot.appendingPathComponent(rel)
                let localDate = localFiles[rel]
                let cloudDate = cloudFiles[rel]

                switch (localDate, cloudDate) {
                case (let l?, nil):
                    if let data = try? Data(contentsOf: localURL), safeCloudWrite(data: data, to: cloudURL) {
                        uploaded += 1
                    }
                    _ = l
                case (nil, let c?):
                    switch safeCloudRead(url: cloudURL) {
                    case .data(let data):
                        try? FileManager.default.createDirectory(at: localURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try? data.write(to: localURL, options: .atomic)
                        downloaded += 1
                    case .downloading:
                        pendingDownloads += 1
                    case .missing:
                        break
                    }
                    _ = c
                case (let l?, let c?):
                    if l.timeIntervalSince(c) > 2.0 {
                        if let data = try? Data(contentsOf: localURL), safeCloudWrite(data: data, to: cloudURL) {
                            uploaded += 1
                        }
                    } else if c.timeIntervalSince(l) > 2.0 {
                        switch safeCloudRead(url: cloudURL) {
                        case .data(let data):
                            try? data.write(to: localURL, options: .atomic)
                            downloaded += 1
                        case .downloading:
                            pendingDownloads += 1
                        case .missing:
                            break
                        }
                    }
                case (nil, nil):
                    break
                }
            }
            return true
        }

        if didRun == nil {
            return iCloudSyncSummary(
                uploadedFiles: 0,
                downloadedFiles: 0,
                mode: mode,
                syncedAt: Date(),
                errorMessage: "无法访问已绑定的 iCloud 目录，请重新选择目录授权"
            )
        }

        if downloaded > 0 {
            Task { @MainActor in
                await DraftPresenceStore.shared.refreshAllLoadedScopes()
            }
        }

        return iCloudSyncSummary(
            uploadedFiles: uploaded,
            downloadedFiles: downloaded,
            pendingCloudDownloads: pendingDownloads,
            mode: mode,
            syncedAt: Date()
        )
    }

    // MARK: - Local Cache Management & Introspection

    public func totalDraftBytes() -> Int64 {
        localDraftStats().totalBytes
    }

    public func localDraftStats() -> LocalDraftStats {
        let fm = FileManager.default
        guard let scopeDirs = try? fm.contentsOfDirectory(
            at: localRootDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return LocalDraftStats(totalBytes: 0, questionCount: 0, fileCount: 0, items: [])
        }

        var items: [LocalDraftItem] = []
        var totalBytes: Int64 = 0
        var totalFiles = 0

        for scopeDir in scopeDirs {
            guard (try? scopeDir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            let scopeKey = scopeDir.lastPathComponent
            guard let qDirs = try? fm.contentsOfDirectory(
                at: scopeDir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for qDir in qDirs {
                guard (try? qDir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
                guard let files = try? fm.contentsOfDirectory(
                    at: qDir,
                    includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
                    options: [.skipsHiddenFiles]
                ) else { continue }

                var qBytes: Int64 = 0
                var qFiles = 0
                var newestDate = Date.distantPast
                for f in files {
                    let vals = try? f.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey])
                    guard vals?.isRegularFile == true else { continue }
                    qBytes += Int64(vals?.fileSize ?? 0)
                    qFiles += 1
                    if let mtime = vals?.contentModificationDate, mtime > newestDate {
                        newestDate = mtime
                    }
                }
                if qFiles > 0 {
                    totalBytes += qBytes
                    totalFiles += qFiles
                    items.append(LocalDraftItem(
                        scopeKey: scopeKey,
                        questionUUID: qDir.lastPathComponent,
                        bytes: qBytes,
                        fileCount: qFiles,
                        updatedAt: newestDate
                    ))
                }
            }
        }

        items.sort { $0.updatedAt > $1.updatedAt }
        return LocalDraftStats(
            totalBytes: totalBytes,
            questionCount: items.count,
            fileCount: totalFiles,
            items: items
        )
    }

    public func deleteLocalDraft(scopeKey: String, questionUUID: String, alsoDeleteCloud: Bool = false) {
        let localDir = localRootDir
            .appendingPathComponent(scopeKey, isDirectory: true)
            .appendingPathComponent(questionUUID, isDirectory: true)
        try? FileManager.default.removeItem(at: localDir)
        if alsoDeleteCloud {
            _ = withCloudRoot { cloudRoot in
                let cloudDir = cloudRoot
                    .appendingPathComponent(scopeKey, isDirectory: true)
                    .appendingPathComponent(questionUUID, isDirectory: true)
                safeCloudRemove(url: cloudDir)
            }
        }
        Task { @MainActor in
            DraftPresenceStore.shared.markDraftExists(false, questionUUID: questionUUID, scopeKey: scopeKey)
        }
    }

    /// Fast non-recursive scan returning all question UUIDs that currently hold at least one `.pkdrawing` file in the given scope.
    public func questionUUIDsWithDrafts(scope: String) -> Set<String> {
        let fm = FileManager.default
        let portableScope = Self.portableScopeKey(from: scope)
        let scopeDir = localRootDir.appendingPathComponent(portableScope, isDirectory: true)
        guard let qDirs = try? fm.contentsOfDirectory(
            at: scopeDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        var found: Set<String> = []
        for qDir in qDirs {
            guard (try? qDir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            if hasAnyDrawingFiles(in: qDir) {
                found.insert(qDir.lastPathComponent)
            }
        }
        return found
    }

    private func hasAnyDrawingFiles(scope: String, questionUUID: String) -> Bool {
        let dir = localQuestionDir(scope: scope, questionUUID: questionUUID)
        return hasAnyDrawingFiles(in: dir)
    }

    private func hasAnyDrawingFiles(in dir: URL) -> Bool {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return false
        }
        for file in files {
            guard file.pathExtension == "pkdrawing" else { continue }
            let vals = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            if vals?.isRegularFile == true && (vals?.fileSize ?? 0) > 0 {
                return true
            }
        }
        return false
    }

    /// Clears only local draft files on this device (does NOT delete synced backups in iCloud Drive).
    public func clearAllLocalDrafts() {
        let fm = FileManager.default
        if let children = try? fm.contentsOfDirectory(at: localRootDir, includingPropertiesForKeys: nil) {
            for url in children {
                try? fm.removeItem(at: url)
            }
        }
        Task { @MainActor in
            DraftPresenceStore.shared.clearAll()
        }
    }

    // MARK: - Portable Single-File Backup & Restore (.losdrafts — works on ANY iCloud Drive folder!)

    /// Packages all local Apple Pencil overlay drawings, multi-page scratchpads, and metadata
    /// into a single LZFSE-compressed `.losdrafts` archive ready for `UIDocumentPickerViewController(forExporting:)`.
    public func exportAllDraftsArchive() throws -> (url: URL, fileCount: Int, byteSize: Int64) {
        let relFiles = enumerateRelativeDraftFiles(under: localRootDir)
        guard !relFiles.isEmpty else {
            throw DraftBackupArchiveError.noDraftsToExport
        }
        var entries: [DraftBackupFileEntry] = []
        entries.reserveCapacity(relFiles.count)
        for (rel, mtime) in relFiles.sorted(by: { $0.key < $1.key }) {
            let fullURL = localRootDir.appendingPathComponent(rel)
            if let data = try? Data(contentsOf: fullURL) {
                entries.append(DraftBackupFileEntry(
                    relativePath: rel,
                    modifiedAt: mtime.timeIntervalSince1970,
                    data: data
                ))
            }
        }
        guard !entries.isEmpty else {
            throw DraftBackupArchiveError.noDraftsToExport
        }

        let archive = DraftBackupArchive(
            schemaVersion: 1,
            exportedAt: Date().timeIntervalSince1970,
            files: entries
        )
        let rawJSON = try JSONEncoder().encode(archive)
        let payload: Data
        if let compressed = try? (rawJSON as NSData).compressed(using: .lzfse) as Data {
            payload = compressed
        } else {
            payload = rawJSON
        }

        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd-HHmm"
        let fileName = "LearningOS-Drafts-\(df.string(from: Date())).losdrafts"
        let outURL = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        try payload.write(to: outURL, options: .atomic)
        return (outURL, entries.count, Int64(payload.count))
    }

    /// Restores and merges a `.losdrafts` backup archive into local storage using timestamp-aware reconciliation
    /// (never overwrites a strictly newer local draft).
    public func importDraftsArchive(from fileURL: URL) throws -> DraftBackupImportResult {
        let granted = fileURL.startAccessingSecurityScopedResource()
        defer { if granted { fileURL.stopAccessingSecurityScopedResource() } }

        let raw = try Data(contentsOf: fileURL)
        let jsonData: Data
        if let decompressed = try? (raw as NSData).decompressed(using: .lzfse) as Data {
            jsonData = decompressed
        } else {
            jsonData = raw
        }

        guard let archive = try? JSONDecoder().decode(DraftBackupArchive.self, from: jsonData) else {
            throw DraftBackupArchiveError.invalidArchiveFormat
        }

        let fm = FileManager.default
        var imported = 0
        var skipped = 0

        for entry in archive.files {
            // Security guard against path traversal
            let parts = entry.relativePath.split(separator: "/").map(String.init)
            guard parts.count == 3,
                  !parts.contains(".."),
                  !parts.contains(".") else { continue }
            let targetURL = localRootDir
                .appendingPathComponent(parts[0], isDirectory: true)
                .appendingPathComponent(parts[1], isDirectory: true)
                .appendingPathComponent(parts[2])
            guard Self.isDraftPayloadFile(targetURL) else { continue }

            let incomingDate = Date(timeIntervalSince1970: entry.modifiedAt)
            if fm.fileExists(atPath: targetURL.path),
               let localDate = (try? targetURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate),
               localDate.timeIntervalSince(incomingDate) > 2.0 {
                skipped += 1
                continue
            }

            try fm.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try entry.data.write(to: targetURL, options: .atomic)
            try? fm.setAttributes([.modificationDate: incomingDate], ofItemAtPath: targetURL.path)
            imported += 1
        }

        if imported > 0 {
            Task { @MainActor in
                await DraftPresenceStore.shared.refreshAllLoadedScopes()
            }
        }

        return DraftBackupImportResult(
            importedFiles: imported,
            skippedOlderFiles: skipped,
            totalInArchive: archive.files.count
        )
    }

    private func enumerateRelativeDraftFiles(under root: URL) -> [String: Date] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return [:]
        }
        var map: [String: Date] = [:]
        let prefix = root.standardizedFileURL.path
        for case let url as URL in enumerator {
            guard Self.isDraftPayloadFile(url) else { continue }
            let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey])
            guard vals?.isRegularFile == true else { continue }
            let full = url.standardizedFileURL.path
            if full.hasPrefix(prefix) {
                var rel = String(full.dropFirst(prefix.count))
                if rel.hasPrefix("/") { rel.removeFirst() }
                if !rel.isEmpty {
                    map[rel] = vals?.contentModificationDate ?? .distantPast
                }
            }
        }
        return map
    }
}

// MARK: - Lightweight MainActor Draft Presence Index (for Lists, Heatmaps & Scrubbers)

@MainActor
@Observable
public final class DraftPresenceStore {
    public static let shared = DraftPresenceStore()

    public private(set) var draftUUIDsByScope: [String: Set<String>] = [:]
    public private(set) var draftQuestionUUIDs: Set<String> = []
    public private(set) var activeScopeKey: String? = nil

    public init() {}

    public func hasDraft(for questionUUID: String, scopeKey: String) -> Bool {
        let key = PencilDraftStore.portableScopeKey(from: scopeKey)
        return draftUUIDsByScope[key]?.contains(questionUUID) ?? false
    }

    public func hasDraft(for questionUUID: String, scope: String) -> Bool {
        hasDraft(for: questionUUID, scopeKey: scope)
    }

    public func draftUUIDs(for scopeKey: String) -> Set<String> {
        let key = PencilDraftStore.portableScopeKey(from: scopeKey)
        return draftUUIDsByScope[key] ?? []
    }

    public func refresh(scopeKey: String) async {
        let key = PencilDraftStore.portableScopeKey(from: scopeKey)
        let uuids = await PencilDraftStore.shared.questionUUIDsWithDrafts(scope: scopeKey)
        draftUUIDsByScope[key] = uuids
        activeScopeKey = key
        draftQuestionUUIDs = uuids
    }

    public func refresh(scope: String) async {
        await refresh(scopeKey: scope)
    }

    public func refreshAllLoadedScopes() async {
        let scopesToRefresh = Array(draftUUIDsByScope.keys)
        for key in scopesToRefresh {
            let uuids = await PencilDraftStore.shared.questionUUIDsWithDrafts(scope: key)
            draftUUIDsByScope[key] = uuids
            if activeScopeKey == key {
                draftQuestionUUIDs = uuids
            }
        }
    }

    public func markDraftExists(_ exists: Bool, questionUUID: String, scopeKey: String) {
        let key = PencilDraftStore.portableScopeKey(from: scopeKey)
        var current = draftUUIDsByScope[key] ?? []
        if exists {
            current.insert(questionUUID)
        } else {
            current.remove(questionUUID)
        }
        draftUUIDsByScope[key] = current
        if activeScopeKey == nil || activeScopeKey == key {
            activeScopeKey = key
            draftQuestionUUIDs = current
        }
    }

    public func clearAll() {
        draftUUIDsByScope.removeAll()
        draftQuestionUUIDs.removeAll()
    }
}
