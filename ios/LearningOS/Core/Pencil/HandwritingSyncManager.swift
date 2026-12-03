import CryptoKit
import Foundation
import Observation
import PencilKit
import SwiftUI
import UIKit

/// Asynchronous background sync manager that uploads ALL non-empty Apple Pencil handwriting
/// (both normal practice overlays/scratchpads and exam mode drafts) to the VPS
/// so grading agents can read crisp rendered PNGs directly.
@MainActor
@Observable
public final class HandwritingSyncManager {
    public static let shared = HandwritingSyncManager()

    public enum SyncState: String, Equatable {
        case idle
        case syncing
        case synced
    }

    public struct ParsedScope: Equatable {
        public let workspace: LearningWorkspace
        public let paperUUID: String?
        public let contextKey: String
    }

    public private(set) var state: SyncState = .idle

    private var debounceTasks: [String: Task<Void, Never>] = [:]
    private var inFlightTasks: [String: Task<Void, Never>] = [:]
    private var generations: [String: Int] = [:]
    private var syncedContentDigests: [String: String] = [:]
    private var pendingContentDigests: [String: String] = [:]

    public init() {}

    /// Parses runtime scopes such as:
    /// - `https://47.95.10.128|u1|ei` -> (.ei, nil, "")
    /// - `https://47.95.10.128|u1|ei|paper_<uuid>` -> (.ei, "<uuid>", "paper:<uuid>")
    /// - `https://47.95.10.128|u1|paper_<uuid>` -> (.drill, "<uuid>", "paper:<uuid>")
    public static func parseScope(_ scope: String) -> ParsedScope {
        let parts = scope.split(separator: "|").map(String.init)
        var workspace: LearningWorkspace = .drill
        var paperUUID: String? = nil

        for part in parts {
            let lower = part.lowercased()
            if lower == "ei" {
                workspace = .ei
            } else if lower == "drill" {
                workspace = .drill
            } else if part.hasPrefix("paper_") {
                let raw = String(part.dropFirst("paper_".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !raw.isEmpty {
                    paperUUID = raw
                }
            }
        }
        let contextKey = paperUUID.map { "paper:\($0)" } ?? ""
        return ParsedScope(workspace: workspace, paperUUID: paperUUID, contextKey: contextKey)
    }

    public static func shouldSync(drawing: PKDrawing) -> Bool {
        !drawing.strokes.isEmpty
    }

    private static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public func cancelPending(scope: String, questionUUID: String, slot: String = "overlay") {
        let cleanUUID = questionUUID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUUID.isEmpty else { return }
        let parsed = Self.parseScope(scope)
        let key = "\(parsed.workspace.rawValue)|\(parsed.contextKey)|\(cleanUUID)|\(slot)"
        guard debounceTasks[key] != nil || inFlightTasks[key] != nil else { return }
        generations[key] = (generations[key] ?? 0) + 1
        debounceTasks.removeValue(forKey: key)?.cancel()
        inFlightTasks.removeValue(forKey: key)?.cancel()
        pendingContentDigests.removeValue(forKey: key)
        if debounceTasks.isEmpty && inFlightTasks.isEmpty {
            state = .idle
        }
    }

    public func enqueue(
        drawing: PKDrawing,
        scope: String,
        questionUUID: String,
        slot: String = "overlay"
    ) {
        let cleanUUID = questionUUID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUUID.isEmpty else { return }

        // Never sync empty drawings (user has not written on this question).
        guard Self.shouldSync(drawing: drawing) else {
            cancelPending(scope: scope, questionUUID: cleanUUID, slot: slot)
            return
        }

        let parsed = Self.parseScope(scope)
        let key = "\(parsed.workspace.rawValue)|\(parsed.contextKey)|\(cleanUUID)|\(slot)"

        guard let token = APIClient.shared.authToken, !token.isEmpty else { return }

        let drawingData = drawing.dataRepresentation()
        guard !drawingData.isEmpty else { return }
        let digest = Self.sha256Hex(drawingData)

        // Skip redundant sync if identical strokes were already synced or queued (e.g. exit flush without new writing).
        if syncedContentDigests[key] == digest || pendingContentDigests[key] == digest {
            return
        }

        let nextGen = (generations[key] ?? 0) + 1
        generations[key] = nextGen
        pendingContentDigests[key] = digest

        debounceTasks[key]?.cancel()
        inFlightTasks[key]?.cancel()
        state = .syncing

        let strokeCount = drawing.strokes.count
        let drawingSnapshot = drawing

        debounceTasks[key] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled, let self else { return }
            self.debounceTasks.removeValue(forKey: key)
            self.startUpload(
                key: key,
                generation: nextGen,
                digest: digest,
                parsed: parsed,
                questionUUID: cleanUUID,
                slot: slot,
                drawing: drawingSnapshot,
                drawingData: drawingData,
                strokeCount: strokeCount
            )
        }
    }

    private func startUpload(
        key: String,
        generation: Int,
        digest: String,
        parsed: ParsedScope,
        questionUUID: String,
        slot: String,
        drawing: PKDrawing,
        drawingData: Data,
        strokeCount: Int
    ) {
        state = .syncing
        inFlightTasks[key]?.cancel()
        inFlightTasks[key] = Task { [weak self] in
            guard let self else { return }

            // Render crisp white-background ink PNG off the main thread for Agent grading.
            let renderedPayload: (png: Data, width: Int, height: Int) = await Task.detached(priority: .utility) {
                guard strokeCount > 0 else { return (Data(), 0, 0) }
                guard let img = ImageStitcher.renderHandwrittenDraftImage(
                    questionImages: [],
                    drawing: drawing,
                    includeQuestionImages: false,
                    renderScale: 2.0
                ), let png = img.pngData() else {
                    return (Data(), 0, 0)
                }
                return (png, Int(img.size.width.rounded()), Int(img.size.height.rounded()))
            }.value

            guard !Task.isCancelled, self.generations[key] == generation else { return }

            var fields: [String: String] = [
                "slot": slot,
                "context_key": parsed.contextKey,
                "stroke_count": String(strokeCount),
                "preview_width": String(renderedPayload.width),
                "preview_height": String(renderedPayload.height),
                "client_updated_at": ISO8601DateFormatter().string(from: Date()),
            ]
            if let paperUUID = parsed.paperUUID {
                fields["paper_uuid"] = paperUUID
            }

            var files: [APIClient.MultipartFilePart] = [
                APIClient.MultipartFilePart(
                    fieldName: "drawing_data",
                    filename: "\(slot).pkdrawing",
                    mimeType: "application/octet-stream",
                    data: drawingData
                ),
            ]
            if !renderedPayload.png.isEmpty {
                files.append(APIClient.MultipartFilePart(
                    fieldName: "preview_png",
                    filename: "\(slot).png",
                    mimeType: "image/png",
                    data: renderedPayload.png
                ))
            }

            let backoffSeconds: [UInt64] = [0, 3, 8]
            var succeeded = false
            for delay in backoffSeconds {
                if delay > 0 {
                    try? await Task.sleep(for: .seconds(delay))
                }
                guard !Task.isCancelled, self.generations[key] == generation else { return }
                do {
                    _ = try await APIClient.shared.requestMultipart(
                        method: "PUT",
                        path: "/api/drill/questions/\(questionUUID)/handwriting/",
                        workspace: parsed.workspace,
                        fields: fields,
                        files: files
                    )
                    succeeded = true
                    break
                } catch APIError.unauthorized {
                    break
                } catch {
                    continue
                }
            }

            guard self.generations[key] == generation else { return }
            self.inFlightTasks.removeValue(forKey: key)
            self.pendingContentDigests.removeValue(forKey: key)
            if succeeded {
                self.syncedContentDigests[key] = digest
            }

            if !self.debounceTasks.isEmpty || !self.inFlightTasks.isEmpty {
                self.state = .syncing
            } else {
                self.state = succeeded ? .synced : .idle
            }
        }
    }
}

/// Minimal pill badge showing strictly `idle` / `syncing` / `synced` for handwriting VPS sync.
public struct HandwritingSyncBadge: View {
    private let manager = HandwritingSyncManager.shared

    public init() {}

    private var dotColor: Color {
        switch manager.state {
        case .idle: return .secondary.opacity(0.6)
        case .syncing: return .blue
        case .synced: return .green
        }
    }

    public var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(dotColor)
                .frame(width: 6, height: 6)
            Text(manager.state.rawValue)
                .font(.caption2.monospaced().weight(.medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Color.primary.opacity(0.06), in: Capsule())
        .accessibilityLabel("Handwriting sync \(manager.state.rawValue)")
    }
}
