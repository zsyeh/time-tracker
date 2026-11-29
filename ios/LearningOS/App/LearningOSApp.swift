import SwiftUI

@main
public struct LearningOSApp: App {
    @State private var sessionStore = AppSessionStore.shared
    @Environment(\.scenePhase) private var scenePhase

    public init() {}

    public var body: some Scene {
        WindowGroup {
            Group {
                if sessionStore.isAuthenticated {
                    RootShellView(sessionStore: sessionStore)
                } else {
                    LoginView(sessionStore: sessionStore)
                }
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active && sessionStore.isAuthenticated {
                    Task {
                        await OfflineSyncEngine.shared.flushOutbox()
                        await iCloudSyncStatusStore.shared.syncNow()
                    }
                }
            }
        }
    }
}
