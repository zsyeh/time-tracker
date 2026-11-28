import Foundation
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

/// Persists per-question Apple Pencil drawings (`overlay.pkdrawing` + multi-page `scratchpad_page_N.pkdrawing`)
/// strictly lazily when a user opens and writes on a question.
public actor PencilDraftStore {
    public static let shared = PencilDraftStore()

    private let rootDir: URL

    public init(directoryURL: URL? = nil) {
        let baseDir: URL
        if let custom = directoryURL {
            baseDir = custom
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            baseDir = appSupport.appendingPathComponent("LearningOS/Drafts", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
        self.rootDir = baseDir
    }

    private func questionDir(scope: String, questionUUID: String) -> URL {
        let safeScope = scope.replacingOccurrences(of: "[^a-zA-Z0-9_-]", with: "_", options: .regularExpression)
        let dir = rootDir
            .appendingPathComponent(safeScope, isDirectory: true)
            .appendingPathComponent(questionUUID, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public func loadOverlayDrawing(scope: String, questionUUID: String) -> PKDrawing {
        let url = questionDir(scope: scope, questionUUID: questionUUID).appendingPathComponent("overlay.pkdrawing")
        guard let data = try? Data(contentsOf: url), let drawing = try? PKDrawing(data: data) else {
            return PKDrawing()
        }
        return drawing
    }

    public func saveOverlayDrawing(_ drawing: PKDrawing, scope: String, questionUUID: String) {
        let url = questionDir(scope: scope, questionUUID: questionUUID).appendingPathComponent("overlay.pkdrawing")
        if drawing.strokes.isEmpty {
            try? FileManager.default.removeItem(at: url)
        } else {
            try? drawing.dataRepresentation().write(to: url, options: .atomic)
        }
    }

    public func loadScratchpadPage(scope: String, questionUUID: String, pageIndex: Int) -> PKDrawing {
        let url = questionDir(scope: scope, questionUUID: questionUUID)
            .appendingPathComponent("scratchpad_page_\(max(0, pageIndex)).pkdrawing")
        guard let data = try? Data(contentsOf: url), let drawing = try? PKDrawing(data: data) else {
            return PKDrawing()
        }
        return drawing
    }

    public func saveScratchpadPage(_ drawing: PKDrawing, scope: String, questionUUID: String, pageIndex: Int) {
        let url = questionDir(scope: scope, questionUUID: questionUUID)
            .appendingPathComponent("scratchpad_page_\(max(0, pageIndex)).pkdrawing")
        if drawing.strokes.isEmpty {
            try? FileManager.default.removeItem(at: url)
        } else {
            try? drawing.dataRepresentation().write(to: url, options: .atomic)
        }
    }

    public func clearQuestionDrafts(scope: String, questionUUID: String) {
        let dir = questionDir(scope: scope, questionUUID: questionUUID)
        try? FileManager.default.removeItem(at: dir)
    }

    public func totalDraftBytes() -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: rootDir, includingPropertiesForKeys: [.fileSizeKey]) else {
            return 0
        }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            total += Int64(size)
        }
        return total
    }
}
