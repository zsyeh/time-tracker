import AuthenticationServices
import Foundation
import Observation
import SwiftUI
import UIKit

@MainActor
@Observable
public final class AppSessionStore {
    public static let shared = AppSessionStore()

    public var isAuthenticated: Bool = false
    public var isBootstrapping: Bool = false
    public var user: AuthUser?
    public var preferences: PreferenceSnapshot?
    public var sprintAvailable: Bool = false
    public var activeSession: StudySession?
    public var activeWorkspace: LearningWorkspace = .drill
    public var authError: String?

    // Synced UI & Study Preferences (1:1 exact Web schema keys in /api/user-preferences/)
    public var appearance: LearningAppearance = .system
    public var accent: LearningAccent = .blue
    public var copyImageScale: Double = 2.0
    public var drillCopyMode: String = "off" // off | link | image
    public var eiCopyMode: String = "off" // off | link | image
    public var drillStudyTimerMode: String = "remind" // remind | auto_start | off
    public var eiStudyTimerMode: String = "remind" // remind | auto_start | off
    public var nextQuestionMode: String = "sequential" // sequential | overdue | review | unattempted
    public var autoNextOnMastered: Bool = true // Web default is true!
    public var autoNextOnReview: Bool = false
    public var hideNotesDrill: Bool = false
    public var hideNotesEI: Bool = false
    public var sprintMode: String = "standard" // standard | sprint20
    public var sprintStartDate: String = LearningTime.todayShanghaiISO()
    public var preferenceConflictFields: [String] = []

    public func copyMode(for workspace: LearningWorkspace) -> String {
        workspace == .ei ? eiCopyMode : drillCopyMode
    }

    public func setCopyMode(_ mode: String, for workspace: LearningWorkspace) async {
        if workspace == .ei {
            eiCopyMode = mode
            await updatePreference(key: "practice.ei.copy_mode", value: mode)
        } else {
            drillCopyMode = mode
            await updatePreference(key: "practice.drill.copy_mode", value: mode)
        }
    }

    public func studyTimerMode(for workspace: LearningWorkspace) -> String {
        workspace == .ei ? eiStudyTimerMode : drillStudyTimerMode
    }

    public func setStudyTimerMode(_ mode: String, for workspace: LearningWorkspace) async {
        if workspace == .ei {
            eiStudyTimerMode = mode
            await updatePreference(key: "practice.ei.study_timer_mode", value: mode)
        } else {
            drillStudyTimerMode = mode
            await updatePreference(key: "practice.drill.study_timer_mode", value: mode)
        }
    }

    public func notesHidden(for workspace: LearningWorkspace) -> Bool {
        workspace == .ei ? hideNotesEI : hideNotesDrill
    }

    public func setNotesHidden(_ hidden: Bool, for workspace: LearningWorkspace) {
        if workspace == .ei {
            hideNotesEI = hidden
            UserDefaults.standard.set(hidden, forKey: "learning_hide_notes_ei")
        } else {
            hideNotesDrill = hidden
            UserDefaults.standard.set(hidden, forKey: "learning_hide_notes_drill")
        }
    }

    public init() {
        self.hideNotesDrill = UserDefaults.standard.bool(forKey: "learning_hide_notes_drill")
        self.hideNotesEI = UserDefaults.standard.bool(forKey: "learning_hide_notes_ei")
        APIClient.shared.onUnauthorized = { [weak self] in
            Task { @MainActor in
                self?.handleSessionExpired()
            }
        }
        if APIClient.shared.authToken != nil {
            isAuthenticated = true
            Task { await bootstrap() }
        }
    }

    public func bootstrap() async {
        guard APIClient.shared.authToken != nil else {
            isAuthenticated = false
            return
        }
        isBootstrapping = true
        defer { isBootstrapping = false }

        let scope = "\(APIClient.shared.cacheScopePrefix)|bootstrap"
        if let cached = await SQLiteStore.shared.loadCodable(MobileBootstrapResponse.self, scope: scope, key: "bootstrap") {
            applyBootstrap(cached)
        }

        do {
            let boot = try await APIClient.shared.request(MobileBootstrapResponse.self, path: "/api/mobile/bootstrap/")
            applyBootstrap(boot)
            await SQLiteStore.shared.saveCodable(boot, scope: scope, key: "bootstrap")
            await OfflineSyncEngine.shared.flushOutbox()
        } catch APIError.offline {
            // Keep cached bootstrap state offline
        } catch APIError.unauthorized {
            handleSessionExpired()
        } catch {
            authError = error.localizedDescription
        }
    }

    public func loginWithPassword(serverURL: String, username: String, password: String) async throws {
        authError = nil
        APIClient.shared.baseURLString = serverURL
        let deviceName = UIDevice.current.name
        let platform = UIDevice.current.userInterfaceIdiom == .pad ? "ipados" : "ios"
        let resp = try await APIClient.shared.request(
            MobileAuthResponse.self,
            method: "POST",
            path: "/api/mobile/auth/login/",
            jsonBody: [
                "username": username,
                "password": password,
                "device_name": deviceName,
                "platform": platform,
            ],
            includeAuth: false
        )
        completeLogin(resp)
        await bootstrap()
    }

    public func exchangeHandoffCode(serverURL: String, code: String) async throws {
        authError = nil
        APIClient.shared.baseURLString = serverURL
        let deviceName = UIDevice.current.name
        let platform = UIDevice.current.userInterfaceIdiom == .pad ? "ipados" : "ios"
        let resp = try await APIClient.shared.request(
            MobileAuthResponse.self,
            method: "POST",
            path: "/api/mobile/auth/exchange/",
            jsonBody: [
                "code": code,
                "device_name": deviceName,
                "platform": platform,
            ],
            includeAuth: false
        )
        completeLogin(resp)
        await bootstrap()
    }

    public func logout() async {
        _ = try? await APIClient.shared.requestEmpty(method: "POST", path: "/api/mobile/auth/logout/")
        APIClient.shared.authToken = nil
        APIClient.shared.currentUserId = nil
        user = nil
        activeSession = nil
        preferences = nil
        isAuthenticated = false
    }

    public func updatePreference(key: String, value: Any) async {
        let baseRev = preferences?.fieldRevisions[key] ?? 0
        let payload: [String: Any] = [
            "schema_version": 1,
            "changes": [key: value],
            "base_revisions": [key: baseRev],
        ]
        do {
            if let data = try await OfflineSyncEngine.shared.executeOrEnqueue(
                method: "PATCH",
                path: "/api/user-preferences/",
                jsonBody: payload,
                summary: "更新偏好 \(key)"
            ), let snapshot = try? JSONDecoder().decode(PreferenceSnapshot.self, from: data) {
                applyPreferences(snapshot)
            }
        } catch APIError.conflict(_, let data, _) {
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let conflicts = obj["conflicts"] as? [String] {
                preferenceConflictFields = conflicts
            }
            if let fresh = try? await APIClient.shared.request(PreferenceSnapshot.self, path: "/api/user-preferences/") {
                applyPreferences(fresh)
            }
        } catch {
            // Silently keep local optimistic state
        }
    }

    private func completeLogin(_ resp: MobileAuthResponse) {
        APIClient.shared.authToken = resp.token
        APIClient.shared.currentUserId = resp.user.id
        if let origins = resp.shareOrigins {
            APIClient.shared.shareOrigins = origins
        }
        user = resp.user
        if let prefs = resp.preferences {
            applyPreferences(prefs)
        }
        isAuthenticated = true
    }

    private func applyBootstrap(_ boot: MobileBootstrapResponse) {
        APIClient.shared.currentUserId = boot.user.id
        if let origins = boot.shareOrigins {
            APIClient.shared.shareOrigins = origins
        }
        user = boot.user
        sprintAvailable = boot.sprintAvailable
        activeSession = boot.activeSession
        if let prefs = boot.preferences {
            applyPreferences(prefs)
        }
        isAuthenticated = true
    }

    private func applyPreferences(_ snapshot: PreferenceSnapshot) {
        preferences = snapshot
        let v = snapshot.values
        if let a = v["appearance"]?.stringValue, let parsed = LearningAppearance(rawValue: a) {
            appearance = parsed
        }
        if let ac = v["accent"]?.stringValue, let parsed = LearningAccent(rawValue: ac) {
            accent = parsed
        }
        if let scale = v["practice.image_copy_scale"]?.doubleValue {
            copyImageScale = max(1, min(8, scale))
        }
        if let copy = v["practice.drill.copy_mode"]?.stringValue {
            drillCopyMode = copy
        }
        if let copy = v["practice.ei.copy_mode"]?.stringValue {
            eiCopyMode = copy
        }
        if let st = v["practice.drill.study_timer_mode"]?.stringValue {
            drillStudyTimerMode = st
        }
        if let st = v["practice.ei.study_timer_mode"]?.stringValue {
            eiStudyTimerMode = st
        }
        if let next = v["practice.next_mode"]?.stringValue {
            nextQuestionMode = next
        }
        if let am = v["practice.mastered_auto_next"]?.boolValue {
            autoNextOnMastered = am
        }
        if let ar = v["practice.review_auto_next"]?.boolValue {
            autoNextOnReview = ar
        }
        if let plan = v["timer.goal_plan"]?.objectValue {
            if let mode = plan["mode"]?.stringValue { sprintMode = mode }
            if let start = plan["start_date"]?.stringValue { sprintStartDate = start }
        }
    }

    private func handleSessionExpired() {
        APIClient.shared.authToken = nil
        isAuthenticated = false
    }
}
