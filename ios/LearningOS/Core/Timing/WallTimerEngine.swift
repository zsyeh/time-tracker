import Foundation
import Observation

/// Native Swift implementation of Learning OS Protocol-2 (`wall_v1`) question timing:
/// - 5-second warmup countdown before counting
/// - Wall-clock elapsed time survives app backgrounding cleanly
/// - Rounds exceeding 30 minutes (`1_800_000 ms`) are flagged as excluded while keeping attempt submission
/// - 15-second heartbeat checkpoints against the 45-second server lease
/// - Graceful offline fallback, broken-chain detection, and automatic timing-omit submission on conflict
@MainActor
@Observable
public final class WallTimerEngine {
    public static let warmupMs: Int = 5_000
    public static let wallMaxMs: Int = 1_800_000 // 30 minutes
    public static let heartbeatIntervalSeconds: TimeInterval = 15

    public static let timingConflictReasons: Set<String> = [
        "owner_mismatch",
        "lease_expired",
        "stale_sequence",
        "active_timer_mismatch",
        "timing_round_missing",
        "timing_round_mismatch",
        "timing_protocol_mismatch",
        "timing_finalized",
        "timing_conflict",
    ]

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
    public private(set) var hasServerLease: Bool = false
    public private(set) var serverFinalized: Bool = false
    public private(set) var leaseUntil: Date?

    private var questionUUID: String = ""
    private var workspace: LearningWorkspace = .drill
    private var startsAt: Date = Date()
    private var generation: Int = 0
    private var claimTask: Task<Void, Never>?
    private var tickTask: Task<Void, Never>?
    private var heartbeatTask: Task<Void, Never>?

    public init() {}

    public func start(questionUUID: String, workspace: LearningWorkspace) {
        generation += 1
        let gen = generation
        stopLocalLoops()
        self.questionUUID = questionUUID
        self.workspace = workspace
        self.timingKey = UUID().uuidString
        self.owner = UUID().uuidString
        self.sequence = 0
        self.elapsedMs = 0
        self.isOver30MinCap = false
        self.omitTiming = false
        self.hasServerLease = false
        self.serverFinalized = false
        self.leaseUntil = nil
        self.startsAt = Date().addingTimeInterval(Double(Self.warmupMs) / 1000.0)
        self.phase = .warmup(remainingSeconds: 5)

        startTickLoop()
        claimTask = Task { [weak self] in
            await self?.claimServerLease(expectedGeneration: gen)
        }
    }

    public func reclaimLease() {
        guard !questionUUID.isEmpty else { return }
        generation += 1
        let gen = generation
        stopLocalLoops()
        self.omitTiming = false
        self.hasServerLease = false
        self.serverFinalized = false
        self.leaseUntil = nil
        startTickLoop()
        claimTask = Task { [weak self] in
            await self?.claimServerLease(expectedGeneration: gen)
        }
    }

    public func markOmitTiming() {
        generation += 1
        omitTiming = true
        hasServerLease = false
        leaseUntil = nil
        stopLocalLoops()
        phase = .idle
    }

    public func markFinalizedAfterSubmission() {
        generation += 1
        serverFinalized = true
        hasServerLease = false
        leaseUntil = nil
        stopLocalLoops()
    }

    public func pauseAndStop() {
        generation += 1
        stopLocalLoops()
        let uuid = questionUUID
        let ws = workspace
        let key = timingKey
        let own = owner
        let seq = sequence
        let elapsed = currentWallElapsedMs()
        let shouldNotifyServer = hasServerLease && !serverFinalized && !omitTiming
        hasServerLease = false
        leaseUntil = nil
        guard shouldNotifyServer, !uuid.isEmpty, !key.isEmpty else { return }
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

    public func isLeaseExpired(now: Date = Date()) -> Bool {
        guard let leaseUntil else { return false }
        return now >= leaseUntil
    }

    /// True whenever timing is omitted, conflicted, offline, unclaimed, finalized, or its server lease expired (断链).
    public func isTimingBrokenOrConflicted(
        now: Date = Date(),
        isOnline: Bool? = nil
    ) -> Bool {
        let online = isOnline ?? OfflineSyncEngine.shared.isOnline
        if omitTiming || serverFinalized || !hasServerLease || !online {
            return true
        }
        if isLeaseExpired(now: now) {
            return true
        }
        switch phase {
        case .conflict, .offlineRunning, .idle:
            return true
        case .warmup, .running, .overCap:
            return false
        }
    }

    /// Protocol-2 explicit `timing_omit: true` fields that satisfy backend validation without duration.
    public func omittedAttemptTimingFields(preserveExistingKey: Bool = false) -> [String: Any] {
        let resolvedOwner = UUID(uuidString: owner) != nil ? owner : UUID().uuidString
        let resolvedKey: String
        if preserveExistingKey, !serverFinalized, UUID(uuidString: timingKey) != nil {
            resolvedKey = timingKey
        } else {
            resolvedKey = UUID().uuidString
        }
        return [
            "timing_protocol": 2,
            "timing_key": resolvedKey,
            "timing_owner": resolvedOwner,
            "timing_omit": true,
        ]
    }

    public func attemptTimingFields(
        now: Date = Date(),
        isOnline: Bool? = nil
    ) -> [String: Any] {
        let online = isOnline ?? OfflineSyncEngine.shared.isOnline
        if isTimingBrokenOrConflicted(now: now, isOnline: online) {
            // If we held our own non-finalized server lease that simply expired (or user tapped omit),
            // preserve our key so the backend cleanly closes that timer; otherwise mint a fresh UUID
            // so foreign/finalized/missing rounds can never trigger a 409.
            let isConflictPhase: Bool
            if case .conflict = phase { isConflictPhase = true } else { isConflictPhase = false }
            let canCloseOwnTimer = hasServerLease && !serverFinalized && !isConflictPhase && online
            return omittedAttemptTimingFields(preserveExistingKey: canCloseOwnTimer)
        }

        let ms = currentWallElapsedMs(now: now)
        let resolvedKey = UUID(uuidString: timingKey) != nil ? timingKey : UUID().uuidString
        let resolvedOwner = UUID(uuidString: owner) != nil ? owner : UUID().uuidString
        var fields: [String: Any] = [
            "timing_protocol": 2,
            "timing_key": resolvedKey,
            "timing_owner": resolvedOwner,
            "timing_omit": false,
            "timing_elapsed_ms": ms,
            "timing_sequence": sequence + 1,
        ]
        let seconds = ms / 1000
        if ms <= Self.wallMaxMs && seconds >= 1 {
            fields["time_spent_seconds"] = seconds
        }
        return fields
    }

    /// Converts any attempt submission payload into a guaranteed Protocol-2 `timing_omit: true` payload
    /// (preserving `submission_key`, `result`, `note`, diagnosis fields, etc., and removing duration fields).
    public static func stripTimingToOmit(from payload: [String: Any], freshTimingKey: Bool = true) -> [String: Any] {
        var copy = payload
        copy.removeValue(forKey: "time_spent_seconds")
        copy.removeValue(forKey: "timing_sequence")
        copy.removeValue(forKey: "timing_elapsed_ms")
        copy.removeValue(forKey: "started_at")
        copy["timing_protocol"] = 2
        copy["timing_omit"] = true

        let existingOwner = copy["timing_owner"] as? String
        if let existingOwner, UUID(uuidString: existingOwner) != nil {
            copy["timing_owner"] = existingOwner
        } else {
            copy["timing_owner"] = UUID().uuidString
        }

        let existingKey = copy["timing_key"] as? String
        if !freshTimingKey, let existingKey, UUID(uuidString: existingKey) != nil {
            copy["timing_key"] = existingKey
        } else {
            copy["timing_key"] = UUID().uuidString
        }

        if let subKey = copy["submission_key"] as? String, UUID(uuidString: subKey) != nil {
            copy["submission_key"] = subKey
        } else {
            copy["submission_key"] = UUID().uuidString
        }
        return copy
    }

    public static func timingConflictReason(from data: Data) -> String? {
        if let parsed = try? JSONDecoder().decode(QuestionTimingResponse.self, from: data),
           let reason = parsed.reason, !reason.isEmpty {
            return reason
        }
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let reason = obj["reason"] as? String, !reason.isEmpty {
            return reason
        }
        return nil
    }

    public static func isTimingConflict(data: Data, detail: String = "") -> Bool {
        if let reason = timingConflictReason(from: data), timingConflictReasons.contains(reason) {
            return true
        }
        let lower = detail.lowercased()
        return lower.contains("timer") || lower.contains("timing") || lower.contains("lease")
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

    private func claimServerLease(expectedGeneration: Int) async {
        guard expectedGeneration == generation, !questionUUID.isEmpty else { return }
        let uuid = questionUUID
        let ws = workspace
        do {
            let payload: [String: Any] = [
                "protocol": 2,
                "action": "claim",
                "timing_key": timingKey,
                "owner": owner,
                "time_basis": "wall_v1",
                "sequence": sequence + 1,
            ]
            let resp = try await APIClient.shared.request(
                QuestionTimingResponse.self,
                method: "POST",
                path: "/api/drill/questions/\(uuid)/timing/",
                workspace: ws,
                jsonBody: payload
            )
            guard expectedGeneration == generation else { return }
            applyServerTiming(resp)
            if !serverFinalized {
                startHeartbeatLoop(expectedGeneration: expectedGeneration)
            }
        } catch APIError.conflict(_, let data, let detail) {
            guard expectedGeneration == generation else { return }
            let parsed = try? JSONDecoder().decode(QuestionTimingResponse.self, from: data)
            let reason = parsed?.reason ?? detail
            applyConflictState(reason: reason, canReclaim: parsed?.canReclaim ?? true)
        } catch APIError.offline {
            guard expectedGeneration == generation else { return }
            hasServerLease = false
            leaseUntil = nil
            updateLocalTick(isOffline: true)
        } catch {
            guard expectedGeneration == generation else { return }
            // Keep wall clock running locally even on transient error; submission will auto-omit if unleased
            hasServerLease = false
            leaseUntil = nil
            updateLocalTick(isOffline: true)
        }
    }

    private func sendCheckpoint(expectedGeneration: Int) async {
        guard expectedGeneration == generation,
              !questionUUID.isEmpty,
              !timingKey.isEmpty,
              !omitTiming,
              !serverFinalized else { return }
        let uuid = questionUUID
        let ws = workspace
        let elapsed = currentWallElapsedMs()
        do {
            let resp = try await APIClient.shared.request(
                QuestionTimingResponse.self,
                method: "POST",
                path: "/api/drill/questions/\(uuid)/timing/",
                workspace: ws,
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
            guard expectedGeneration == generation else { return }
            applyServerTiming(resp)
        } catch APIError.conflict(_, let data, let detail) {
            guard expectedGeneration == generation else { return }
            let parsed = try? JSONDecoder().decode(QuestionTimingResponse.self, from: data)
            let reason = parsed?.reason ?? detail
            let canReclaim = parsed?.canReclaim ?? true
            if reason == "lease_expired" && canReclaim {
                // Attempt silent chain recovery once (e.g. after iPad woke from brief sleep).
                await claimServerLease(expectedGeneration: expectedGeneration)
                return
            }
            applyConflictState(reason: reason, canReclaim: canReclaim)
        } catch {
            // Transient offline — wall clock stays accurate locally; leaseUntil tracks expiry for broken-chain detection.
        }
    }

    internal func applyServerTiming(_ resp: QuestionTimingResponse, now: Date = Date()) {
        if let key = resp.timingKey, !key.isEmpty {
            timingKey = key
        }
        if let seq = resp.sequence {
            sequence = max(sequence, seq)
        }
        if let startsStr = resp.startsAt, let parsed = ISO8601DateParser.parse(startsStr) {
            startsAt = parsed
        }
        if let leaseStr = resp.leaseUntil, let parsedLease = ISO8601DateParser.parse(leaseStr) {
            leaseUntil = parsedLease
        }
        if resp.finalized == true {
            serverFinalized = true
            hasServerLease = false
            heartbeatTask?.cancel()
            heartbeatTask = nil
            return
        }
        serverFinalized = false
        hasServerLease = true
        updateLocalTick(isOffline: false, now: now)
    }

    internal func applyConflictState(reason: String, canReclaim: Bool) {
        hasServerLease = false
        leaseUntil = nil
        if reason == "timing_finalized" {
            serverFinalized = true
        }
        phase = .conflict(reason: reason, canReclaim: canReclaim)
        heartbeatTask?.cancel()
        heartbeatTask = nil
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

    private func startHeartbeatLoop(expectedGeneration: Int) {
        heartbeatTask?.cancel()
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Self.heartbeatIntervalSeconds))
                guard !Task.isCancelled else { break }
                await self?.sendCheckpoint(expectedGeneration: expectedGeneration)
            }
        }
    }

    private func stopLocalLoops() {
        claimTask?.cancel()
        tickTask?.cancel()
        heartbeatTask?.cancel()
        claimTask = nil
        tickTask = nil
        heartbeatTask = nil
    }

    private func updateLocalTick(isOffline: Bool, now: Date = Date()) {
        if case .conflict = phase { return }
        if omitTiming {
            phase = .idle
            return
        }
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
