import Foundation
import UIKit

public struct MediaCacheStats: Equatable {
    public let totalBytes: Int64
    public let fileCount: Int
    public let drillBytes: Int64
    public let drillCount: Int
    public let eiBytes: Int64
    public let eiCount: Int
    public let maxMegabytes: Int
}

/// Strict on-demand media cache: never downloads unopened questions; once opened,
/// images are cached on disk with ETag conditional validation (`304 Not Modified`)
/// and bounded by an LRU disk budget.
public actor MediaDiskCache {
    public static let shared = MediaDiskCache()

    private let mediaDir: URL
    private let memoryCache = NSCache<NSString, UIImage>()
    private var maxBytes: Int64

    private static let maxMBKey = "media_cache_max_mb"
    private static let unlimitedKey = "media_cache_unlimited"

    public init(directoryURL: URL? = nil, maxMegabytes: Int = 500) {
        let baseDir: URL
        if let custom = directoryURL {
            baseDir = custom
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            baseDir = appSupport.appendingPathComponent("LearningOS/MediaCache", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
        self.mediaDir = baseDir
        if directoryURL == nil && UserDefaults.standard.bool(forKey: Self.unlimitedKey) {
            self.maxBytes = 0 // 0 means unlimited (no LRU eviction)
        } else {
            let savedMB = directoryURL == nil ? UserDefaults.standard.integer(forKey: Self.maxMBKey) : 0
            let effectiveMB = savedMB > 0 ? savedMB : maxMegabytes
            self.maxBytes = effectiveMB <= 0 ? 0 : Int64(effectiveMB) * 1024 * 1024
        }
        self.memoryCache.countLimit = 80
        self.memoryCache.totalCostLimit = 96 * 1024 * 1024
    }

    /// Sets the LRU disk budget in megabytes. Pass `0` for unlimited (recommended for full offline question bank caching).
    public func setMaxMegabytes(_ mb: Int) {
        if mb <= 0 {
            UserDefaults.standard.set(true, forKey: Self.unlimitedKey)
            UserDefaults.standard.set(0, forKey: Self.maxMBKey)
            maxBytes = 0
            return
        }
        let clamped = max(100, min(mb, 8192))
        UserDefaults.standard.set(false, forKey: Self.unlimitedKey)
        UserDefaults.standard.set(clamped, forKey: Self.maxMBKey)
        maxBytes = Int64(clamped) * 1024 * 1024
        enforceLRU()
    }

    public func currentMaxMegabytes() -> Int {
        maxBytes == 0 ? 0 : Int(maxBytes / (1024 * 1024))
    }

    public func hasCachedAsset(assetID: Int, workspace: LearningWorkspace) -> Bool {
        let url = fileURL(for: assetID, workspace: workspace)
        guard let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              vals.isRegularFile == true,
              (vals.fileSize ?? 0) > 0 else {
            return false
        }
        return true
    }

    /// Streams an asset straight to disk cache without decoding into memory (`NSCache`),
    /// returning `(downloadedFromNetwork, byteCount)`. Ideal for bulk offline question bank prefetching.
    @discardableResult
    public func prefetchAsset(asset: QuestionAssetRef, workspace: LearningWorkspace) async throws -> (Bool, Int64) {
        let diskURL = fileURL(for: asset.id, workspace: workspace)
        let tagURL = etagURL(for: asset.id, workspace: workspace)
        let expectedVersion = Self.extractVersionToken(from: asset)
        let savedETag = (try? String(contentsOf: tagURL, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)

        if let vals = try? diskURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
           vals.isRegularFile == true,
           let size = vals.fileSize, size > 0 {
            if let expectedVer = expectedVersion {
                if let tag = savedETag, tag.contains(expectedVer) {
                    return (false, 0)
                }
            } else {
                return (false, 0)
            }
        }

        let (data, http) = try await APIClient.shared.requestRaw(
            method: "GET",
            path: asset.url,
            workspace: workspace,
            ifNoneMatch: savedETag
        )
        if http.statusCode == 304 {
            return (false, 0)
        }
        guard !data.isEmpty else {
            throw APIError.decodingError("题图 #\(asset.id) 返回为空")
        }
        try data.write(to: diskURL, options: .atomic)
        if let newTag = http.value(forHTTPHeaderField: "ETag") {
            try? newTag.write(to: tagURL, atomically: true, encoding: .utf8)
        } else if let ver = expectedVersion {
            try? "\"\(ver)\"".write(to: tagURL, atomically: true, encoding: .utf8)
        }
        enforceLRU()
        return (true, Int64(data.count))
    }

    private func fileURL(for assetID: Int, workspace: LearningWorkspace) -> URL {
        mediaDir.appendingPathComponent("\(workspace.rawValue)_asset_\(assetID).bin")
    }

    private func etagURL(for assetID: Int, workspace: LearningWorkspace) -> URL {
        mediaDir.appendingPathComponent("\(workspace.rawValue)_asset_\(assetID).etag")
    }

    public func cachedImage(assetID: Int, workspace: LearningWorkspace) -> UIImage? {
        let memKey = "\(workspace.rawValue):\(assetID)" as NSString
        if let img = memoryCache.object(forKey: memKey) {
            return img
        }
        let url = fileURL(for: assetID, workspace: workspace)
        guard let data = try? Data(contentsOf: url), let image = UIImage(data: data) else {
            return nil
        }
        touchFile(url)
        memoryCache.setObject(image, forKey: memKey, cost: data.count)
        return image
    }

    private static func extractVersionToken(from asset: QuestionAssetRef) -> String? {
        if let sha = asset.sha256, !sha.isEmpty { return sha }
        if let comps = URLComponents(string: asset.url),
           let v = comps.queryItems?.first(where: { $0.name == "v" })?.value,
           !v.isEmpty {
            return v
        }
        return nil
    }

    public func loadImagesParallel(assets: [QuestionAssetRef], workspace: LearningWorkspace) async -> [UIImage] {
        guard !assets.isEmpty else { return [] }
        return await withTaskGroup(of: (Int, UIImage?).self) { group in
            for (idx, asset) in assets.enumerated() {
                group.addTask {
                    let img = try? await self.loadImage(asset: asset, workspace: workspace)
                    return (idx, img)
                }
            }
            var ordered = Array<UIImage?>(repeating: nil, count: assets.count)
            for await (idx, img) in group {
                ordered[idx] = img
            }
            return ordered.compactMap { $0 }
        }
    }

    public func loadImage(asset: QuestionAssetRef, workspace: LearningWorkspace) async throws -> UIImage {
        let memKey = "\(workspace.rawValue):\(asset.id)" as NSString
        let expectedVersion = Self.extractVersionToken(from: asset)

        if let memImg = memoryCache.object(forKey: memKey), expectedVersion != nil {
            return memImg
        }

        let diskURL = fileURL(for: asset.id, workspace: workspace)
        let tagURL = etagURL(for: asset.id, workspace: workspace)

        let existingData = try? Data(contentsOf: diskURL)
        let savedETag = (try? String(contentsOf: tagURL, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)

        // Instant <1ms disk hit whenever the immutable ?v=<sha> or ETag matches!
        if let data = existingData,
           let expectedVer = expectedVersion,
           let tag = savedETag,
           tag.contains(expectedVer),
           let image = UIImage(data: data) {
            touchFile(diskURL)
            memoryCache.setObject(image, forKey: memKey, cost: data.count)
            return image
        }

        do {
            let (data, http) = try await APIClient.shared.requestRaw(
                method: "GET",
                path: asset.url,
                workspace: workspace,
                ifNoneMatch: savedETag
            )
            if http.statusCode == 304, let cached = existingData, let image = UIImage(data: cached) {
                touchFile(diskURL)
                memoryCache.setObject(image, forKey: memKey, cost: cached.count)
                return image
            }
            guard let image = UIImage(data: data) else {
                throw APIError.decodingError("无法解码题图 #\(asset.id)")
            }
            try? data.write(to: diskURL, options: .atomic)
            if let newTag = http.value(forHTTPHeaderField: "ETag") {
                try? newTag.write(to: tagURL, atomically: true, encoding: .utf8)
            } else if let ver = expectedVersion {
                try? "\"\(ver)\"".write(to: tagURL, atomically: true, encoding: .utf8)
            }
            memoryCache.setObject(image, forKey: memKey, cost: data.count)
            enforceLRU()
            return image
        } catch {
            // Offline fallback: return cached disk image if present.
            if let cached = existingData, let image = UIImage(data: cached) {
                memoryCache.setObject(image, forKey: memKey, cost: cached.count)
                return image
            }
            throw error
        }
    }

    public func stats() -> MediaCacheStats {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(at: mediaDir, includingPropertiesForKeys: [.fileSizeKey]) else {
            return MediaCacheStats(
                totalBytes: 0, fileCount: 0,
                drillBytes: 0, drillCount: 0,
                eiBytes: 0, eiCount: 0,
                maxMegabytes: currentMaxMegabytes()
            )
        }
        var totalBytes: Int64 = 0
        var fileCount = 0
        var drillBytes: Int64 = 0
        var drillCount = 0
        var eiBytes: Int64 = 0
        var eiCount = 0

        for url in urls {
            let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            totalBytes += size
            let name = url.lastPathComponent
            let isBin = url.pathExtension == "bin"
            if isBin { fileCount += 1 }
            if name.hasPrefix("drill_") {
                drillBytes += size
                if isBin { drillCount += 1 }
            } else if name.hasPrefix("ei_") {
                eiBytes += size
                if isBin { eiCount += 1 }
            }
        }
        return MediaCacheStats(
            totalBytes: totalBytes,
            fileCount: fileCount,
            drillBytes: drillBytes,
            drillCount: drillCount,
            eiBytes: eiBytes,
            eiCount: eiCount,
            maxMegabytes: currentMaxMegabytes()
        )
    }

    public func diskUsageBytes() -> Int64 {
        stats().totalBytes
    }

    public func clearWorkspace(_ workspace: LearningWorkspace) {
        memoryCache.removeAllObjects()
        let prefix = "\(workspace.rawValue)_"
        let fm = FileManager.default
        if let urls = try? fm.contentsOfDirectory(at: mediaDir, includingPropertiesForKeys: nil) {
            for url in urls where url.lastPathComponent.hasPrefix(prefix) {
                try? fm.removeItem(at: url)
            }
        }
    }

    @discardableResult
    public func pruneOlderThan(days: Int) -> Int {
        let cutoff = Date().addingTimeInterval(-Double(max(1, days)) * 86400)
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: mediaDir,
            includingPropertiesForKeys: [.contentModificationDateKey]
        ) else { return 0 }

        var removed = 0
        for url in urls where url.pathExtension == "bin" {
            let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if mtime < cutoff {
                try? fm.removeItem(at: url)
                let tagURL = url.deletingPathExtension().appendingPathExtension("etag")
                try? fm.removeItem(at: tagURL)
                removed += 1
            }
        }
        if removed > 0 {
            memoryCache.removeAllObjects()
        }
        return removed
    }

    public func clearMemoryCache() {
        memoryCache.removeAllObjects()
    }

    public func clearAll() {
        memoryCache.removeAllObjects()
        let fm = FileManager.default
        if let urls = try? fm.contentsOfDirectory(at: mediaDir, includingPropertiesForKeys: nil) {
            for url in urls { try? fm.removeItem(at: url) }
        }
    }

    private func touchFile(_ url: URL) {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
    }

    private func enforceLRU() {
        guard maxBytes > 0 else { return }
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: mediaDir,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]
        ) else { return }

        var entries: [(url: URL, size: Int64, mtime: Date)] = []
        var total: Int64 = 0
        for url in urls where url.pathExtension == "bin" {
            let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let size = Int64(vals?.fileSize ?? 0)
            let mtime = vals?.contentModificationDate ?? .distantPast
            total += size
            entries.append((url, size, mtime))
        }
        guard total > maxBytes else { return }
        entries.sort { $0.mtime < $1.mtime }
        for item in entries {
            try? fm.removeItem(at: item.url)
            let tagURL = item.url.deletingPathExtension().appendingPathExtension("etag")
            try? fm.removeItem(at: tagURL)
            total -= item.size
            if total <= Int64(Double(maxBytes) * 0.85) { break }
        }
    }
}
