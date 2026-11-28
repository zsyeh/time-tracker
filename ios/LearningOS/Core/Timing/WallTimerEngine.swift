import Foundation
import Observation

/// Native Swift implementation of Learning OS Protocol-2 (`wall_v1`) question timing:
/// - 5-second warmup countdown before counting
/// - Wall-clock elapsed time survives app backgrounding cleanly
/// - Rounds exceeding 30 minutes (`1_800_000 ms`) are flagged as excluded while keeping attempt submission
/// - 15-second heartbeat checkpoints against the 45-second server lease
/// - Graceful offline fallback and 409 owner-conflict recovery
@MainActor
@Observable
public final class WallTimerEngine {
    public static let warmupMs: Int = 5_000
    public static let wallMaxMs: Int = 1_800_000 // 30 minutes
    public static let heartbeatIntervalSeconds: TimeInterval = 15

    public enum Phase: Equatable {
        case idle
        case warmup(remainingSeconds: Int)
        case running(elapsedSeconds: Int)
        case overCap(elapsedSeconds: Int)
        case conflict(reason: String, canReclaim: Bool)
        case offlineRunning(elapsedSeconds: Int)
    }

    public private(set) var phase: Phase = .idle
    public private(set) var timingKey: String = ""
    public private(set) var owner: String = UUID().uuidString
    public private(set) var sequence: Int = 0
    public private(set) var elapsedMs: Int = 0
    public private(set) var isOver30MinCap: Bool = false
    public private(set) var omitTiming: Bool = false

    private var questionUUID: String = ""
    private var workspace: LearningWorkspace = .drill
    private var startsAt: Date = Date()
    private var tickTask: Task<Void, Never>?
    private var heartbeatTask: Task<Void, Never>?

    public init() {}

    public func start(questionUUID: String, workspace: LearningWorkspace) {
        stopLocalLoops()
        self.questionUUID = questionUUID
        self.workspace = workspace
        self.timingKey = UUID().uuidString
        self.owner = UUID().uuidString
        self.sequence = 0
        self.elapsedMs = 0
        self.isOver30MinCap = false
        self.omitTiming = false
        self.startsAt = Date().addingTimeInterval(Double(Self.warmupMs) / 1000.0)
        self.phase = .warmup(remainingSeconds: 5)

        startTickLoop()
        Task { await claimServerLease(resumeOwner: false) }
    }

    public func reclaimLease() {
        Task { await claimServerLease(resumeOwner: true) }
    }

    public func markOmitTiming() {
        omitTiming = true
        stopLocalLoops()
        phase = .idle
    }

    public func pauseAndStop() {
        stopLocalLoops()
        let uuid = questionUUID
        let ws = workspace
        let key = timingKey
        let own = owner
        let seq = sequence
        let elapsed = currentWallElapsedMs()
        guard !uuid.isEmpty, !key.isEmpty else { return }
        Task {
            _ = try? await APIClient.shared.requestRaw(
                method: "POST",
                path: "/api/drill/questions/\(uuid)/timing/",
                workspace: ws,
                body: try? JSONSerialization.data(withJSONObject: [
                    "protocol": 2,
                    "action": "pause",
                    "timing_key": key,
                    "owner": own,
                    "time_basis": "wall_v1",
                    "sequence": seq + 1,
                    "elapsed_ms": elapsed,
                ])
            )
        }
    }

    public func currentWallElapsedMs(now: Date = Date()) -> Int {
        let diff = Int(now.timeIntervalSince(startsAt) * 1000.0)
        return max(0, min(43_200_000, diff))
    }

    public func attemptTimingFields() -> [String: Any] {
        let ms = currentWallElapsedMs()
        if omitTiming || ms > Self.wallMaxMs {
            return [
                "timing_protocol": 2,
                "timing_key": timingKey,
                "timing_owner": owner,
                "timing_omit": omitTiming,
                "timing_elapsed_ms": ms,
                "timing_sequence": sequence + 1,
            ]
        }
        return [
            "timing_protocol": 2,
            "timing_key": timingKey,
            "timing_owner": owner,
            "timing_omit": false,
            "timing_elapsed_ms": ms,
            "timing_sequence": sequence + 1,
            "time_spent_seconds": ms / 1000,
        ]
    }

    public var formattedDisplay: String {
        switch phase {
        case .idle:
            return omitTiming ? "不计用时" : "--:--"
        case .warmup(let rem):
            return "预热 \(rem)s"
        case .running(let sec), .offlineRunning(let sec):
            return Self.formatDuration(seconds: sec)
        case .overCap:
            return ">30:00 (不计入)"
        case .conflict:
            return "计时冲突"
        }
    }

    public static func formatDuration(seconds: Int) -> String {
        let s = max(0, seconds)
        let h = s / 3600
        let m = (s % 3600) / 60
        let rem = s % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, rem)
        }
        return String(format: "%02d:%02d", m, rem)
    }

    // MARK: - Server Protocol-2 Coordination

    private func claimServerLease(resumeOwner: Bool) async {
        guard !questionUUID.isEmpty else { return }
        do {
            var payload: [String: Any] = [
                "protocol": 2,
                "action": "claim",
                "timing_key": timingKey,
                "owner": owner,
                "time_basis": "wall_v1",
                "sequence": sequence + 1,
            ]
            if resumeOwner {
                payload["resume_owner"] = true
            }
            let resp = try await APIClient.shared.request(
                QuestionTimingResponse.self,
                method: "POST",
                path: "/api/drill/questions/\(questionUUID)/timing/",
                workspace: workspace,
                jsonBody: payload
            )
            applyServerTiming(resp)
            startHeartbeatLoop()
        } catch APIError.conflict(_, let data, let detail) {
            let parsed = try? JSONDecoder().decode(QuestionTimingResponse.self, from: data)
            let canReclaim = parsed?.canReclaim ?? true
            phase = .conflict(reason: parsed?.reason ?? detail, canReclaim: canReclaim)
        } catch APIError.offline {
            updateLocalTick(isOffline: true)
        } catch {
            // Keep wall clock running locally even on transient error
            updateLocalTick(isOffline: true)
        }
    }

    private func sendCheckpoint() async {
        guard !questionUUID.isEmpty, !timingKey.isEmpty, !omitTiming else { return }
        let elapsed = currentWallElapsedMs()
        do {
            let resp = try await APIClient.shared.request(
                QuestionTimingResponse.self,
                method: "POST",
                path: "/api/drill/questions/\(questionUUID)/timing/",
                workspace: workspace,
                jsonBody: [
                    "protocol": 2,
                    "action": "checkpoint",
                    "timing_key": timingKey,
                    "owner": owner,
                    "time_basis": "wall_v1",
                    "sequence": sequence + 1,
                    "elapsed_ms": elapsed,
                ]
            )
            applyServerTiming(resp)
        } catch APIError.conflict(_, let data, let detail) {
            let parsed = try? JSONDecoder().decode(QuestionTimingResponse.self, from: data)
            phase = .conflict(reason: parsed?.reason ?? detail, canReclaim: parsed?.canReclaim ?? true)
            heartbeatTask?.cancel()
        } catch {
            // Transient offline — wall clock stays accurate locally
        }
    }

    private func applyServerTiming(_ resp: QuestionTimingResponse) {
        if let key = resp.timingKey, !key.isEmpty {
            timingKey = key
        }
        if let seq = resp.sequence {
            sequence = max(sequence, seq)
        }
        if let startsStr = resp.startsAt, let parsed = ISO8601DateParser.parse(startsStr) {
            startsAt = parsed
        }
        updateLocalTick(isOffline: false)
    }

    private func startTickLoop() {
        tickTask?.cancel()
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                await MainActor.run {
                    self?.updateLocalTick(isOffline: !OfflineSyncEngine.shared.isOnline)
                }
            }
        }
    }

    private func startHeartbeatLoop() {
        heartbeatTask?.cancel()
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Self.heartbeatIntervalSeconds))
                guard !Task.isCancelled else { break }
                await self?.sendCheckpoint()
            }
        }
    }

    private func stopLocalLoops() {
        tickTask?.cancel()
        heartbeatTask?.cancel()
        tickTask = nil
        heartbeatTask = nil
    }

    private func updateLocalTick(isOffline: Bool) {
        if case .conflict = phase { return }
        if omitTiming {
            phase = .idle
            return
        }
        let now = Date()
        let diffMs = Int(now.timeIntervalSince(startsAt) * 1000.0)
        if diffMs < 0 {
            let rem = max(1, Int(ceil(Double(-diffMs) / 1000.0)))
            elapsedMs = 0
            isOver30MinCap = false
            phase = .warmup(remainingSeconds: rem)
            return
        }
        elapsedMs = diffMs
        let sec = diffMs / 1000
        if diffMs > Self.wallMaxMs {
            isOver30MinCap = true
            phase = .overCap(elapsedSeconds: sec)
        } else {
            isOver30MinCap = false
            phase = isOffline ? .offlineRunning(elapsedSeconds: sec) : .running(elapsedSeconds: sec)
        }
    }
}

public enum ISO8601DateParser {
    private static let withFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let standard: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    public static func parse(_ string: String) -> Date? {
        withFractional.date(from: string) ?? standard.date(from: string)
    }
}
