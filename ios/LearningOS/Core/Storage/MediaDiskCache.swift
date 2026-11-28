import Foundation
import UIKit

/// Strict on-demand media cache: never downloads unopened questions; once opened,
/// images are cached on disk with ETag conditional validation (`304 Not Modified`)
/// and bounded by an LRU disk budget.
public actor MediaDiskCache {
    public static let shared = MediaDiskCache()

    private let mediaDir: URL
    private let memoryCache = NSCache<NSString, UIImage>()
    private var maxBytes: Int64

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
        let savedMB = UserDefaults.standard.integer(forKey: "media_cache_max_mb")
        let effectiveMB = savedMB > 0 ? savedMB : maxMegabytes
        self.maxBytes = Int64(effectiveMB) * 1024 * 1024
        self.memoryCache.countLimit = 80
        self.memoryCache.totalCostLimit = 96 * 1024 * 1024
    }

    public func setMaxMegabytes(_ mb: Int) {
        let clamped = max(100, min(mb, 4096))
        UserDefaults.standard.set(clamped, forKey: "media_cache_max_mb")
        maxBytes = Int64(clamped) * 1024 * 1024
        enforceLRU()
    }

    public func currentMaxMegabytes() -> Int {
        Int(maxBytes / (1024 * 1024))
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

    public func loadImage(asset: QuestionAssetRef, workspace: LearningWorkspace) async throws -> UIImage {
        let memKey = "\(workspace.rawValue):\(asset.id)" as NSString
        let diskURL = fileURL(for: asset.id, workspace: workspace)
        let tagURL = etagURL(for: asset.id, workspace: workspace)

        let existingData = try? Data(contentsOf: diskURL)
        let savedETag = (try? String(contentsOf: tagURL, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)

        // If we already have the exact sha256 cached locally, serve instantly with zero network traffic!
        if let data = existingData,
           let expectedSha = asset.sha256,
           !expectedSha.isEmpty,
           let tag = savedETag,
           tag.contains(expectedSha),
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
            } else if let sha = asset.sha256 {
                try? "\"\(sha)\"".write(to: tagURL, atomically: true, encoding: .utf8)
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

    public func diskUsageBytes() -> Int64 {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(at: mediaDir, includingPropertiesForKeys: [.fileSizeKey]) else {
            return 0
        }
        return urls.reduce(0) { sum, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return sum + Int64(size)
        }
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
