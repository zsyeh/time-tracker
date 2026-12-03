import CryptoKit
import Foundation
import Observation
import PencilKit
import SwiftUI
import UIKit

/// Asynchronous background sync queue for Apple Pencil handwriting.
/// - Practice & Exam question switching: enqueues the departed question with a 15-second delay
///   only when non-empty strokes exist (0-ink questions never trigger sync).
/// - Exam submission ("交卷"): immediately flushes all non-empty drawings across the entire paper (0s delay).
/// - Badge state (`idle` / `syncing` / `synced`): always reflects the most recently departed question
///   (or the exam submit batch upon submission).
@MainActor
@Observable
public final class HandwritingSyncManager {
    public static let shared = HandwritingSyncManager()
    public static let defaultDepartureDelaySeconds: Double = 15.0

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

    public typealias UploadHandler = @Sendable (
        _ workspace: LearningWorkspace,
        _ questionUUID: String,
        _ fields: [String: String],
        _ files: [APIClient.MultipartFilePart]
    ) async throws -> Void

    public private(set) var state: SyncState = .idle
    public private(set) var trackedTargetKey: String? = nil

    private var questionStates: [String: SyncState] = [:]
    private var questionTasks: [String: Task<Void, Never>] = [:]
    private var questionGenerations: [String: Int] = [:]
    private var pendingDelayQuestionKeys: Set<String> = []
    private var pendingPaperByQuestionKey: [String: String] = [:]
    private var syncedContentDigests: [String: String] = [:]

    private let authTokenProvider: @Sendable () -> String?
    private let uploadHandler: UploadHandler
    private let retryDelaysSeconds: [UInt64]

    public init(
        authTokenProvider: @escaping @Sendable () -> String? = { APIClient.shared.authToken },
        retryDelaysSeconds: [UInt64] = [0, 3, 8],
        uploadHandler: UploadHandler? = nil
    ) {
        self.authTokenProvider = authTokenProvider
        self.retryDelaysSeconds = retryDelaysSeconds
        self.uploadHandler = uploadHandler ?? { workspace, questionUUID, fields, files in
            _ = try await APIClient.shared.requestMultipart(
                method: "PUT",
                path: "/api/drill/questions/\(questionUUID)/handwriting/",
                workspace: workspace,
                fields: fields,
                files: files
            )
        }
    }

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

    public static func questionKey(scope: String, questionUUID: String) -> String {
        let parsed = parseScope(scope)
        let cleanUUID = questionUUID.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(parsed.workspace.rawValue)|\(parsed.contextKey)|\(cleanUUID)"
    }

    private static func slotKey(questionKey: String, slot: String) -> String {
        "\(questionKey)|\(slot)"
    }

    private static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func updateState(_ newState: SyncState, for key: String) {
        questionStates[key] = newState
        if trackedTargetKey == key {
            state = newState
        }
    }

    private func focusBadge(on key: String, defaultState: SyncState = .idle) {
        trackedTargetKey = key
        state = questionStates[key] ?? defaultState
    }

    /// Cancels a pending 15-second wait if the user re-enters the same question before upload starts.
    /// Does not cancel already-uploading tasks or other questions in the queue.
    public func cancelPendingDelayIfReentered(scope: String, questionUUID: String) {
        let cleanUUID = questionUUID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUUID.isEmpty else { return }
        let qKey = Self.questionKey(scope: scope, questionUUID: cleanUUID)
        guard pendingDelayQuestionKeys.contains(qKey) else { return }
        questionGenerations[qKey] = (questionGenerations[qKey] ?? 0) + 1
        questionTasks.removeValue(forKey: qKey)?.cancel()
        pendingDelayQuestionKeys.remove(qKey)
        pendingPaperByQuestionKey.removeValue(forKey: qKey)
    }

    /// Enqueues the departed question into the delayed upload queue (default 15 seconds).
    /// - 0-ink questions never trigger sync and reset the previous-question indicator to `idle`.
    /// - Identical already-synced strokes skip upload and show `synced`.
    /// - Unsynced non-empty strokes start transferring after `delaySeconds` (`idle` -> `syncing` -> `synced`).
    public func enqueueQuestionDeparture(
        scope: String,
        questionUUID: String,
        overlayDrawing: PKDrawing? = nil,
        delaySeconds: Double = defaultDepartureDelaySeconds,
        store: PencilDraftStore = .shared
    ) {
        let cleanUUID = questionUUID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUUID.isEmpty else { return }

        let parsed = Self.parseScope(scope)
        let qKey = Self.questionKey(scope: scope, questionUUID: cleanUUID)

        // Badge always displays the status of the most recently departed question.
        focusBadge(on: qKey, defaultState: .idle)

        let nextGen = (questionGenerations[qKey] ?? 0) + 1
        questionGenerations[qKey] = nextGen
        questionTasks[qKey]?.cancel()
        pendingDelayQuestionKeys.remove(qKey)
        pendingPaperByQuestionKey.removeValue(forKey: qKey)

        questionTasks[qKey] = Task { [weak self] in
            guard let self else { return }

            let slots = await self.collectNonEmptySlots(
                scope: scope,
                questionUUID: cleanUUID,
                explicitOverlay: overlayDrawing,
                store: store
            )
            guard !Task.isCancelled, self.questionGenerations[qKey] == nextGen else { return }

            // 0 ink: never trigger sync.
            guard !slots.isEmpty else {
                self.questionTasks.removeValue(forKey: qKey)
                self.updateState(.idle, for: qKey)
                return
            }

            let dirtySlots = self.filterDirtySlots(qKey: qKey, slots: slots)
            if dirtySlots.isEmpty {
                self.questionTasks.removeValue(forKey: qKey)
                self.updateState(.synced, for: qKey)
                return
            }

            guard let token = self.authTokenProvider(), !token.isEmpty else {
                self.questionTasks.removeValue(forKey: qKey)
                self.updateState(.idle, for: qKey)
                return
            }

            if delaySeconds > 0 {
                self.pendingDelayQuestionKeys.insert(qKey)
                if let pUUID = parsed.paperUUID {
                    self.pendingPaperByQuestionKey[qKey] = pUUID
                }
                self.updateState(.idle, for: qKey)
                try? await Task.sleep(for: .seconds(delaySeconds))
                self.pendingDelayQuestionKeys.remove(qKey)
                self.pendingPaperByQuestionKey.removeValue(forKey: qKey)
                guard !Task.isCancelled, self.questionGenerations[qKey] == nextGen else { return }
            }

            self.updateState(.syncing, for: qKey)
            let allSucceeded = await self.uploadSlots(
                qKey: qKey,
                generation: nextGen,
                parsed: parsed,
                questionUUID: cleanUUID,
                slots: dirtySlots
            )
            guard !Task.isCancelled, self.questionGenerations[qKey] == nextGen else { return }
            self.questionTasks.removeValue(forKey: qKey)
            self.updateState(allSucceeded ? .synced : .idle, for: qKey)
        }
    }

    /// Immediately flushes ALL non-empty unsynced handwriting drawings across an entire exam paper (0s delay),
    /// called when the user confirms exam submission ("交卷").
    public func flushExamPaperNow(
        scope: String,
        paperUUID: String,
        questionUUIDs: [String],
        currentQuestionUUID: String? = nil,
        currentOverlay: PKDrawing? = nil,
        store: PencilDraftStore = .shared
    ) async {
        let cleanPaperUUID = paperUUID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanPaperUUID.isEmpty else { return }

        let parsed = Self.parseScope(scope)
        let batchKey = "batch:\(cleanPaperUUID)"
        focusBadge(on: batchKey, defaultState: .idle)

        // Cancel any pending 15s wait timers belonging to this paper so they upload immediately now.
        let pendingForPaper = pendingPaperByQuestionKey.filter { $0.value == cleanPaperUUID }.map(\.key)
        for qKey in pendingForPaper {
            questionGenerations[qKey] = (questionGenerations[qKey] ?? 0) + 1
            questionTasks.removeValue(forKey: qKey)?.cancel()
            pendingDelayQuestionKeys.remove(qKey)
            pendingPaperByQuestionKey.removeValue(forKey: qKey)
        }

        // Deduplicate question UUIDs in order.
        var uniqueUUIDs: [String] = []
        var seen: Set<String> = []
        for raw in questionUUIDs {
            let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty && seen.insert(clean).inserted {
                uniqueUUIDs.append(clean)
            }
        }
        if let cur = currentQuestionUUID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !cur.isEmpty, seen.insert(cur).inserted {
            uniqueUUIDs.append(cur)
        }

        struct PaperDirtyItem {
            let questionUUID: String
            let qKey: String
            let dirtySlots: [PreparedSlot]
        }

        var dirtyItems: [PaperDirtyItem] = []
        var anyNonEmptyAlreadySynced = false

        for qUUID in uniqueUUIDs {
            let explicitOverlay = (qUUID == currentQuestionUUID) ? currentOverlay : nil
            let slots = await collectNonEmptySlots(
                scope: scope,
                questionUUID: qUUID,
                explicitOverlay: explicitOverlay,
                store: store
            )
            guard !slots.isEmpty else { continue }
            let qKey = Self.questionKey(scope: scope, questionUUID: qUUID)
            let dirty = filterDirtySlots(qKey: qKey, slots: slots)
            if dirty.isEmpty {
                anyNonEmptyAlreadySynced = true
                questionStates[qKey] = .synced
            } else {
                dirtyItems.append(PaperDirtyItem(questionUUID: qUUID, qKey: qKey, dirtySlots: dirty))
            }
        }

        guard !dirtyItems.isEmpty else {
            updateState(anyNonEmptyAlreadySynced ? .synced : .idle, for: batchKey)
            return
        }

        guard let token = authTokenProvider(), !token.isEmpty else {
            updateState(.idle, for: batchKey)
            return
        }

        updateState(.syncing, for: batchKey)

        var allSucceeded = true
        for item in dirtyItems {
            let nextGen = (questionGenerations[item.qKey] ?? 0) + 1
            questionGenerations[item.qKey] = nextGen
            questionTasks[item.qKey]?.cancel()
            questionTasks.removeValue(forKey: item.qKey)
            questionStates[item.qKey] = .syncing

            let ok = await uploadSlots(
                qKey: item.qKey,
                generation: nextGen,
                parsed: parsed,
                questionUUID: item.questionUUID,
                slots: item.dirtySlots
            )
            questionStates[item.qKey] = ok ? .synced : .idle
            if !ok {
                allSucceeded = false
            }
        }

        updateState(allSucceeded ? .synced : .idle, for: batchKey)
    }

    /// Inspection helper for unit tests and diagnostics.
    public var pendingDelayedCount: Int {
        pendingDelayQuestionKeys.count
    }

    public func stateForQuestion(scope: String, questionUUID: String) -> SyncState {
        let qKey = Self.questionKey(scope: scope, questionUUID: questionUUID)
        return questionStates[qKey] ?? .idle
    }

    // MARK: - Internal Preparation & Upload

    private struct PreparedSlot {
        let slot: String
        let drawing: PKDrawing
        let drawingData: Data
        let digest: String
        let strokeCount: Int
    }

    private func collectNonEmptySlots(
        scope: String,
        questionUUID: String,
        explicitOverlay: PKDrawing?,
        store: PencilDraftStore
    ) async -> [(slot: String, drawing: PKDrawing)] {
        var result: [(slot: String, drawing: PKDrawing)] = []
        if let explicitOverlay {
            if Self.shouldSync(drawing: explicitOverlay) {
                result.append((slot: "overlay", drawing: explicitOverlay))
            }
            let scratchpads = await store.loadNonEmptyDrawings(
                scope: scope,
                questionUUID: questionUUID,
                includeOverlay: false
            )
            result.append(contentsOf: scratchpads)
        } else {
            result = await store.loadNonEmptyDrawings(
                scope: scope,
                questionUUID: questionUUID,
                includeOverlay: true
            )
        }
        return result
    }

    private func filterDirtySlots(qKey: String, slots: [(slot: String, drawing: PKDrawing)]) -> [PreparedSlot] {
        var dirty: [PreparedSlot] = []
        for entry in slots {
            guard Self.shouldSync(drawing: entry.drawing) else { continue }
            let data = entry.drawing.dataRepresentation()
            guard !data.isEmpty else { continue }
            let digest = Self.sha256Hex(data)
            let sKey = Self.slotKey(questionKey: qKey, slot: entry.slot)
            if syncedContentDigests[sKey] == digest {
                continue
            }
            dirty.append(PreparedSlot(
                slot: entry.slot,
                drawing: entry.drawing,
                drawingData: data,
                digest: digest,
                strokeCount: entry.drawing.strokes.count
            ))
        }
        return dirty
    }

    private func uploadSlots(
        qKey: String,
        generation: Int,
        parsed: ParsedScope,
        questionUUID: String,
        slots: [PreparedSlot]
    ) async -> Bool {
        var allSucceeded = true
        for prepared in slots {
            guard !Task.isCancelled, questionGenerations[qKey] == generation else {
                return false
            }

            let drawing = prepared.drawing
            let strokeCount = prepared.strokeCount
            // PKDrawing.image(from:scale:) and UITraitCollection.performAsCurrent are MainActor UIKit APIs;
            // render the UIImage on MainActor to avoid background-thread stalls, then PNG-encode off-main-thread.
            let renderedImage: UIImage? = strokeCount > 0
                ? ImageStitcher.renderHandwrittenDraftImage(
                    questionImages: [],
                    drawing: drawing,
                    includeQuestionImages: false,
                    renderScale: 2.0
                )
                : nil
            let renderedWidth = Int((renderedImage?.size.width ?? 0).rounded())
            let renderedHeight = Int((renderedImage?.size.height ?? 0).rounded())
            let renderedPNG: Data = await Task.detached(priority: .utility) {
                renderedImage?.pngData() ?? Data()
            }.value

            guard !Task.isCancelled, questionGenerations[qKey] == generation else {
                return false
            }

            var fields: [String: String] = [
                "slot": prepared.slot,
                "context_key": parsed.contextKey,
                "stroke_count": String(prepared.strokeCount),
                "preview_width": String(renderedWidth),
                "preview_height": String(renderedHeight),
                "client_updated_at": ISO8601DateFormatter().string(from: Date()),
            ]
            if let paperUUID = parsed.paperUUID {
                fields["paper_uuid"] = paperUUID
            }

            var files: [APIClient.MultipartFilePart] = [
                APIClient.MultipartFilePart(
                    fieldName: "drawing_data",
                    filename: "\(prepared.slot).pkdrawing",
                    mimeType: "application/octet-stream",
                    data: prepared.drawingData
                ),
            ]
            if !renderedPNG.isEmpty {
                files.append(APIClient.MultipartFilePart(
                    fieldName: "preview_png",
                    filename: "\(prepared.slot).png",
                    mimeType: "image/png",
                    data: renderedPNG
                ))
            }

            var slotSucceeded = false
            for delay in retryDelaysSeconds {
                if delay > 0 {
                    try? await Task.sleep(for: .seconds(delay))
                }
                guard !Task.isCancelled, questionGenerations[qKey] == generation else {
                    return false
                }
                do {
                    try await uploadHandler(parsed.workspace, questionUUID, fields, files)
                    slotSucceeded = true
                    break
                } catch APIError.unauthorized {
                    break
                } catch {
                    continue
                }
            }

            if slotSucceeded {
                let sKey = Self.slotKey(questionKey: qKey, slot: prepared.slot)
                syncedContentDigests[sKey] = prepared.digest
            } else {
                allSucceeded = false
            }
        }
        return allSucceeded
    }
}

/// Minimal pill badge showing strictly `idle` / `syncing` / `synced` for the previous question's handwriting sync.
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
