import SwiftUI

/// Multi-window target payload for iPadOS Stage Manager / Split View side-by-side question study.
public struct QuestionWindowTarget: Codable, Hashable, Sendable {
    public let questionUUID: String
    public let workspace: String

    public init(questionUUID: String, workspace: String) {
        self.questionUUID = questionUUID
        self.workspace = workspace
    }
}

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

        WindowGroup("题目窗口", for: QuestionWindowTarget.self) { $target in
            Group {
                if !sessionStore.isAuthenticated {
                    LoginView(sessionStore: sessionStore)
                } else if let target {
                    let ws = LearningWorkspace(rawValue: target.workspace) ?? .drill
                    NavigationStack {
                        QuestionWorkspaceView(
                            workspace: ws,
                            questionUUID: target.questionUUID,
                            sessionStore: sessionStore
                        )
                    }
                    .id("\(ws.rawValue)-\(target.questionUUID)")
                } else {
                    ContentUnavailableView(
                        "分屏题目窗口",
                        systemImage: "rectangle.split.2x1",
                        description: Text("从主窗口中选择任意题目并在独立窗口打开，即可双窗对照作答与复习。")
                    )
                }
            }
            .tint(sessionStore.accent.color)
            .preferredColorScheme(sessionStore.appearance.colorScheme)
        }
    }
}
