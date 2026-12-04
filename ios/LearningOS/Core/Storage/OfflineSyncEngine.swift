import Foundation
import Network
import Observation

@MainActor
@Observable
public final class OfflineSyncEngine {
    public static let shared = OfflineSyncEngine()

    public private(set) var isOnline: Bool = true
    public private(set) var isSyncing: Bool = false
    public private(set) var pendingMutations: [PendingMutation] = []
    public private(set) var lastSyncedAt: Date?
    public private(set) var lastSyncError: String?

    private let monitor = NWPathMonitor()
    private let monitorQueue = DispatchQueue(label: "site.ehzsy.learningos.netmonitor")

    public init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in
                guard let self else { return }
                let wasOffline = !self.isOnline
                self.isOnline = online
                if online && wasOffline {
                    await self.flushOutbox()
                }
            }
        }
        monitor.start(queue: monitorQueue)
        Task { await reloadPending() }
    }

    public var pendingCount: Int {
        pendingMutations.filter { $0.status == "pending" }.count
    }

    public var conflictCount: Int {
        pendingMutations.filter { $0.status == "conflict" }.count
    }

    public func reloadPending() async {
        let prefix = APIClient.shared.cacheScopePrefix
        pendingMutations = await SQLiteStore.shared.listMutations(scopePrefix: prefix)
    }

    /// Executes a write immediately when online; queues persistently into SQLite when offline.
    public func executeOrEnqueue(
        method: String,
        path: String,
        workspace: LearningWorkspace? = nil,
        jsonBody: [String: Any],
        summary: String,
        idempotencyKey: String = UUID().uuidString
    ) async throws -> Data? {
        let bodyData = try JSONSerialization.data(withJSONObject: jsonBody)
        if isOnline {
            do {
                let (data, _) = try await APIClient.shared.requestRaw(
                    method: method,
                    path: path,
                    workspace: workspace,
                    body: bodyData,
                    idempotencyKey: idempotencyKey
                )
                return data
            } catch APIError.offline {
                // Fall through to offline queue
            }
        }
        let bodyString = String(data: bodyData, encoding: .utf8) ?? "{}"
        let scope = "\(APIClient.shared.cacheScopePrefix)|\(workspace?.rawValue ?? "timer")"
        _ = await SQLiteStore.shared.enqueueMutation(
            scope: scope,
            method: method,
            path: path,
            workspace: workspace?.rawValue,
            idempotencyKey: idempotencyKey,
            bodyJSON: bodyString,
            summary: summary
        )
        await reloadPending()
        return nil
    }

    public func flushOutbox() async {
        guard isOnline, !isSyncing, APIClient.shared.authToken != nil else { return }
        isSyncing = true
        lastSyncError = nil
        defer { isSyncing = false }

        let prefix = APIClient.shared.cacheScopePrefix
        let queue = await SQLiteStore.shared.listMutations(scopePrefix: prefix)
        for item in queue where item.status == "pending" {
            let ws = item.workspace.flatMap(LearningWorkspace.init(rawValue:))
            let bodyData = Data(item.bodyJSON.utf8)
            do {
                _ = try await APIClient.shared.requestRaw(
                    method: item.method,
                    path: item.path,
                    workspace: ws,
                    body: bodyData,
                    idempotencyKey: item.idempotencyKey
                )
                await SQLiteStore.shared.removeMutation(id: item.id)
            } catch APIError.offline {
                lastSyncError = "网络已断开，将在恢复后继续同步"
                break
            } catch APIError.conflict(_, _, let detail) {
                if item.method.uppercased() == "POST",
                   item.path.hasSuffix("/attempts/"),
                   let obj = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any] {
                    let fallback = WallTimerEngine.stripTimingToOmit(from: obj, freshTimingKey: true)
                    if let fallbackData = try? JSONSerialization.data(withJSONObject: fallback) {
                        do {
                            _ = try await APIClient.shared.requestRaw(
                                method: item.method,
                                path: item.path,
                                workspace: ws,
                                body: fallbackData,
                                idempotencyKey: item.idempotencyKey
                            )
                            await SQLiteStore.shared.removeMutation(id: item.id)
                            continue
                        } catch APIError.offline {
                            lastSyncError = "网络已断开，将在恢复后继续同步"
                            break
                        } catch {
                            // Fall through to mark conflict below if fallback also fails
                        }
                    }
                }
                await SQLiteStore.shared.updateMutationStatus(
                    id: item.id,
                    status: "conflict",
                    retryCount: item.retryCount + 1,
                    lastError: detail
                )
            } catch {
                await SQLiteStore.shared.updateMutationStatus(
                    id: item.id,
                    status: "pending",
                    retryCount: item.retryCount + 1,
                    lastError: error.localizedDescription
                )
                lastSyncError = error.localizedDescription
                break
            }
        }
        lastSyncedAt = Date()
        await reloadPending()
    }

    public func discardMutation(id: Int64) async {
        await SQLiteStore.shared.removeMutation(id: id)
        await reloadPending()
    }

    public func clearMutations(onlyConflicts: Bool = false) async {
        await SQLiteStore.shared.clearMutations(scopePrefix: APIClient.shared.cacheScopePrefix, onlyConflicts: onlyConflicts)
        await reloadPending()
    }

    public func retryMutation(id: Int64) async {
        await SQLiteStore.shared.updateMutationStatus(id: id, status: "pending", retryCount: 0, lastError: nil)
        await reloadPending()
        await flushOutbox()
    }
}
