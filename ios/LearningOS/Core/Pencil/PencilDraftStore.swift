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
        case .userBoundFolder(let name): return "已绑定 iCloud Drive 目录（\(name)）"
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
    public let mode: iCloudStorageMode
    public let syncedAt: Date
}

@MainActor
@Observable
public final class iCloudSyncStatusStore {
    public static let shared = iCloudSyncStatusStore()

    public var isSyncEnabled: Bool {
        didSet { UserDefaults.standard.set(isSyncEnabled, forKey: "icloud_draft_sync_enabled") }
    }
    public private(set) var mode: iCloudStorageMode = .localOnly
    public private(set) var isSyncing: Bool = false
    public private(set) var lastSyncedAt: Date?
    public private(set) var lastSyncNote: String?

    public init() {
        if UserDefaults.standard.object(forKey: "icloud_draft_sync_enabled") == nil {
            UserDefaults.standard.set(true, forKey: "icloud_draft_sync_enabled")
        }
        self.isSyncEnabled = UserDefaults.standard.bool(forKey: "icloud_draft_sync_enabled")
        Task { await refreshMode() }
    }

    public func refreshMode() async {
        mode = await PencilDraftStore.shared.activeCloudMode()
    }

    public func bindFolder(url: URL) async throws {
        try await PencilDraftStore.shared.bindUserCloudFolder(url: url)
        mode = await PencilDraftStore.shared.activeCloudMode()
        await syncNow()
    }

    public func unbindFolder() async {
        await PencilDraftStore.shared.clearBoundUserCloudFolder()
        mode = await PencilDraftStore.shared.activeCloudMode()
        lastSyncNote = "已解绑自定义 iCloud Drive 目录"
    }

    public func syncNow() async {
        guard isSyncEnabled, !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        let result = await PencilDraftStore.shared.syncAllWithiCloud()
        mode = result.mode
        lastSyncedAt = result.syncedAt
        if result.mode.isCloudActive {
            lastSyncNote = "已同步（上传 \(result.uploadedFiles) 项，拉取 \(result.downloadedFiles) 项）"
        } else {
            lastSyncNote = "当前仅本机保存；自签安装包可点击下方绑定 iCloud Drive 目录启用跨设备同步"
        }
    }
}

/// Dual-mode Local + iCloud Drive Apple Pencil draft persistence:
/// 1. Native iCloud Drive Ubiquity Container (`iCloud.site.ehzsy.learningos`) when signed with iCloud entitlement.
/// 2. User-bound iCloud Drive folder via Security-Scoped Bookmark (works 100% on free SideStore/AltStore/TrollStore IPAs!).
/// 3. Always keeps a fast local mirror (`Application Support/LearningOS/Drafts`) so offline reopen is instantaneous.
public actor PencilDraftStore {
    public static let shared = PencilDraftStore()
    public static let containerID = "iCloud.site.ehzsy.learningos"
    private static let bookmarkDefaultsKey = "icloud_bound_drafts_folder_bookmark"

    private let localRootDir: URL
    private var overrideCloudDir: URL?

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

    // MARK: - iCloud Root Resolution (Native Container OR Bound Folder)

    public func activeCloudMode() -> iCloudStorageMode {
        if let custom = overrideCloudDir {
            return .userBoundFolder(folderName: custom.lastPathComponent)
        }
        if let bound = resolveBoundFolderURL() {
            return .userBoundFolder(folderName: bound.lastPathComponent)
        }
        if nativeUbiquityDraftsURL() != nil {
            return .nativeContainer(folderName: "Learning OS / Drafts")
        }
        return .localOnly
    }

    public func bindUserCloudFolder(url: URL) throws {
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        let bookmark = try url.bookmarkData(
            options: [],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        UserDefaults.standard.set(bookmark, forKey: Self.bookmarkDefaultsKey)
    }

    public func clearBoundUserCloudFolder() {
        UserDefaults.standard.removeObject(forKey: Self.bookmarkDefaultsKey)
    }

    private func nativeUbiquityDraftsURL() -> URL? {
        guard let root = FileManager.default.url(forUbiquityContainerIdentifier: Self.containerID)
                ?? FileManager.default.url(forUbiquityContainerIdentifier: nil) else {
            return nil
        }
        return root
            .appendingPathComponent("Documents", isDirectory: true)
            .appendingPathComponent("Drafts", isDirectory: true)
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
            if let refreshed = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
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

    // MARK: - Coordinated Read / Write Helpers

    private func localQuestionDir(scope: String, questionUUID: String) -> URL {
        let key = Self.portableScopeKey(from: scope)
        let dir = localRootDir
            .appendingPathComponent(key, isDirectory: true)
            .appendingPathComponent(questionUUID, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func coordinatedRead(url: URL) -> Data? {
        let fm = FileManager.default
        if fm.isUbiquitousItem(at: url) {
            try? fm.startDownloadingUbiquitousItem(at: url)
        }
        guard fm.fileExists(atPath: url.path) else { return nil }
        var readData: Data?
        var coordError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordError) { coordURL in
            readData = try? Data(contentsOf: coordURL)
        }
        return readData
    }

    private func coordinatedWrite(data: Data, to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var coordError: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordError) { coordURL in
            try? data.write(to: coordURL, options: .atomic)
        }
    }

    private func coordinatedRemove(url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        var coordError: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forDeleting, error: &coordError) { coordURL in
            try? FileManager.default.removeItem(at: coordURL)
        }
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
            let data = coordinatedRead(url: cloudURL)
            let mtime = (try? cloudURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return (data, mtime)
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
                coordinatedWrite(data: data, to: cloudURL)
            } else {
                coordinatedRemove(url: cloudURL)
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
        _ = withCloudRoot { cloudRoot in
            let cloudDir = cloudRoot
                .appendingPathComponent(Self.portableScopeKey(from: scope), isDirectory: true)
                .appendingPathComponent(questionUUID, isDirectory: true)
            coordinatedRemove(url: cloudDir)
        }
    }

    /// Two-way timestamp-aware reconciliation between local Drafts and iCloud Drive.
    public func syncAllWithiCloud() -> iCloudSyncSummary {
        let mode = activeCloudMode()
        guard mode.isCloudActive else {
            return iCloudSyncSummary(uploadedFiles: 0, downloadedFiles: 0, mode: mode, syncedAt: Date())
        }

        var uploaded = 0
        var downloaded = 0

        _ = withCloudRoot { cloudRoot in
            let localFiles = enumerateRelativeFiles(under: localRootDir)
            let cloudFiles = enumerateRelativeFiles(under: cloudRoot)
            let allPaths = Set(localFiles.keys).union(cloudFiles.keys)

            for rel in allPaths {
                let localURL = localRootDir.appendingPathComponent(rel)
                let cloudURL = cloudRoot.appendingPathComponent(rel)
                let localDate = localFiles[rel]
                let cloudDate = cloudFiles[rel]

                switch (localDate, cloudDate) {
                case (let l?, nil):
                    if let data = try? Data(contentsOf: localURL) {
                        coordinatedWrite(data: data, to: cloudURL)
                        uploaded += 1
                    }
                    _ = l
                case (nil, let c?):
                    if let data = coordinatedRead(url: cloudURL) {
                        try? FileManager.default.createDirectory(at: localURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try? data.write(to: localURL, options: .atomic)
                        downloaded += 1
                    }
                    _ = c
                case (let l?, let c?):
                    if l.timeIntervalSince(c) > 2.0 {
                        if let data = try? Data(contentsOf: localURL) {
                            coordinatedWrite(data: data, to: cloudURL)
                            uploaded += 1
                        }
                    } else if c.timeIntervalSince(l) > 2.0 {
                        if let data = coordinatedRead(url: cloudURL) {
                            try? data.write(to: localURL, options: .atomic)
                            downloaded += 1
                        }
                    }
                case (nil, nil):
                    break
                }
            }
        }

        return iCloudSyncSummary(uploadedFiles: uploaded, downloadedFiles: downloaded, mode: mode, syncedAt: Date())
    }

    public func totalDraftBytes() -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: localRootDir, includingPropertiesForKeys: [.fileSizeKey]) else {
            return 0
        }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            total += Int64(size)
        }
        return total
    }

    private func enumerateRelativeFiles(under root: URL) -> [String: Date] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey]
        ) else {
            return [:]
        }
        var map: [String: Date] = [:]
        let prefix = root.standardizedFileURL.path
        for case let url as URL in enumerator {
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
