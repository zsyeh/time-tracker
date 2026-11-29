import Foundation

// MARK: - Workspace & Shared Enums

public enum LearningWorkspace: String, CaseIterable, Codable, Identifiable, Hashable {
    case timer
    case drill
    case ei

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .timer: return "Timer 计时"
        case .drill: return "Drill 数学"
        case .ei: return "EI 892 专业课"
        }
    }

    public var shortTitle: String {
        switch self {
        case .timer: return "Timer"
        case .drill: return "数学"
        case .ei: return "892"
        }
    }

    public var systemImage: String {
        switch self {
        case .timer: return "timer"
        case .drill: return "function"
        case .ei: return "cpu"
        }
    }

    public var practiceHeaderValue: String? {
        switch self {
        case .timer: return nil
        case .drill: return "drill"
        case .ei: return "ei"
        }
    }
}

public enum StudySubject: String, CaseIterable, Codable, Identifiable, Hashable {
    case math
    case english
    case major
    case training

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .math: return "数学"
        case .english: return "英语"
        case .major: return "892 专业课"
        case .training: return "政治 / 训练"
        }
    }

    public var shortCode: String {
        switch self {
        case .math: return "M"
        case .english: return "E"
        case .major: return "P"
        case .training: return "T"
        }
    }

    public var systemImage: String {
        switch self {
        case .math: return "x.squareroot"
        case .english: return "text.book.closed"
        case .major: return "waveform.path.ecg"
        case .training: return "flag"
        }
    }
}

// MARK: - Dynamic JSON Value Helper

public enum JSONValue: Codable, Hashable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case array([JSONValue])
    case object([String: JSONValue])
    case null

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let b = try? container.decode(Bool.self) {
            self = .bool(b)
        } else if let i = try? container.decode(Int.self) {
            self = .int(i)
        } else if let d = try? container.decode(Double.self) {
            self = .double(d)
        } else if let s = try? container.decode(String.self) {
            self = .string(s)
        } else if let arr = try? container.decode([JSONValue].self) {
            self = .array(arr)
        } else if let obj = try? container.decode([String: JSONValue].self) {
            self = .object(obj)
        } else {
            self = .null
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let s): try container.encode(s)
        case .int(let i): try container.encode(i)
        case .double(let d): try container.encode(d)
        case .bool(let b): try container.encode(b)
        case .array(let a): try container.encode(a)
        case .object(let o): try container.encode(o)
        case .null: try container.encodeNil()
        }
    }

    public var stringValue: String? {
        if case .string(let v) = self { return v }
        return nil
    }

    public var intValue: Int? {
        switch self {
        case .int(let v): return v
        case .double(let v): return Int(v)
        default: return nil
        }
    }

    public var doubleValue: Double? {
        switch self {
        case .double(let v): return v
        case .int(let v): return Double(v)
        default: return nil
        }
    }

    public var boolValue: Bool? {
        if case .bool(let v) = self { return v }
        return nil
    }

    public var objectValue: [String: JSONValue]? {
        if case .object(let v) = self { return v }
        return nil
    }

    public var arrayValue: [JSONValue]? {
        if case .array(let v) = self { return v }
        return nil
    }
}

// MARK: - Auth & Bootstrap

public struct AuthUser: Codable, Hashable, Identifiable {
    public let id: Int
    public let username: String
    public let isStaff: Bool
    public let isSuperuser: Bool

    enum CodingKeys: String, CodingKey {
        case id, username
        case isStaff = "is_staff"
        case isSuperuser = "is_superuser"
    }
}

public struct ShareOrigins: Codable, Hashable {
    public let timer: String
    public let drill: String
    public let ei: String

    public static let `default` = ShareOrigins(
        timer: "https://timer.ehzsy.site",
        drill: "https://drill.ehzsy.site",
        ei: "https://ei.ehzsy.site"
    )
}

public struct PreferenceSnapshot: Codable, Hashable {
    public let schemaVersion: Int
    public let revision: Int
    public let values: [String: JSONValue]
    public let fieldRevisions: [String: Int]

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case revision, values
        case fieldRevisions = "field_revisions"
    }
}

public struct MobileAuthResponse: Codable {
    public let token: String
    public let tokenId: Int
    public let tokenPrefix: String?
    public let deviceName: String?
    public let platform: String?
    public let expiresAt: String
    public let user: AuthUser
    public let preferences: PreferenceSnapshot?
    public let serverTime: String?
    public let shareOrigins: ShareOrigins?

    enum CodingKeys: String, CodingKey {
        case token, platform, user, preferences
        case tokenId = "token_id"
        case tokenPrefix = "token_prefix"
        case deviceName = "device_name"
        case expiresAt = "expires_at"
        case serverTime = "server_time"
        case shareOrigins = "share_origins"
    }
}

public struct MobileDeviceSession: Codable, Identifiable, Hashable {
    public let id: Int
    public let tokenPrefix: String
    public let deviceName: String
    public let platform: String
    public let createdAt: String
    public let lastUsedAt: String?
    public let expiresAt: String
    public let isCurrent: Bool

    enum CodingKeys: String, CodingKey {
        case id, platform
        case tokenPrefix = "token_prefix"
        case deviceName = "device_name"
        case createdAt = "created_at"
        case lastUsedAt = "last_used_at"
        case expiresAt = "expires_at"
        case isCurrent = "is_current"
    }
}

public struct MobileBootstrapResponse: Codable {
    public let apiVersion: Int
    public let serverTime: String
    public let user: AuthUser
    public let preferences: PreferenceSnapshot?
    public let features: [String: Bool]?
    public let sprintAvailable: Bool
    public let activeSession: StudySession?
    public let shareOrigins: ShareOrigins?
    public let workspaces: [String]

    enum CodingKeys: String, CodingKey {
        case user, preferences, features, workspaces
        case apiVersion = "api_version"
        case serverTime = "server_time"
        case sprintAvailable = "sprint_available"
        case activeSession = "active_session"
        case shareOrigins = "share_origins"
    }
}

// MARK: - Timer Models

public struct StudyTag: Codable, Identifiable, Hashable {
    public let id: Int
    public let name: String
    public let color: String
    public let createdAt: String?

    enum CodingKeys: String, CodingKey {
        case id, name, color
        case createdAt = "created_at"
    }
}

public struct TaskPreset: Codable, Identifiable, Hashable {
    public let id: Int
    public let uuid: String?
    public let subject: String
    public let subjectLabel: String?
    public let name: String
    public let parent: Int?
    public let depth: Int?
    public let path: String?
    public let shortcutLabel: String?
    public let tags: [StudyTag]?
    public let isHomeShortcut: Bool?
    public let isActive: Bool?
    public let sortOrder: Int?

    enum CodingKeys: String, CodingKey {
        case id, uuid, subject, name, parent, depth, path, tags
        case subjectLabel = "subject_label"
        case shortcutLabel = "shortcut_label"
        case isHomeShortcut = "is_home_shortcut"
        case isActive = "is_active"
        case sortOrder = "sort_order"
    }
}

public struct StudySession: Codable, Identifiable, Hashable {
    public let id: Int
    public let uuid: String?
    public let subject: String
    public let subjectLabel: String?
    public let taskPreset: Int?
    public let taskPath: String?
    public let tags: [StudyTag]?
    public let chapter: String?
    public let topic: String?
    public let startTime: String
    public let endTime: String?
    public let durationMinutes: Int?
    public let efficiencyGrade: String?
    public let efficiencyCoefficient: Double?
    public let creditedDurationMinutes: Int?
    public let status: String
    public let isPaused: Bool?
    public let learningMode: String?
    public let difficulty: Int?
    public let energyLevel: String?
    public let focusLevel: Int?
    public let confidenceBefore: Int?
    public let confidenceAfter: Int?
    public let title: String?
    public let details: String?
    public let detailsPreview: String?
    public let breakthrough: String?
    public let problems: String?
    public let nextAction: String?
    public let reviewCount: Int?
    public let lastReviewedAt: String?
    public let disturbanceCount: Int?
    public let lastDisturbanceAt: String?

    enum CodingKeys: String, CodingKey {
        case id, uuid, subject, tags, chapter, topic, status, difficulty, title, details, breakthrough, problems
        case subjectLabel = "subject_label"
        case taskPreset = "task_preset"
        case taskPath = "task_path"
        case startTime = "start_time"
        case endTime = "end_time"
        case durationMinutes = "duration_minutes"
        case efficiencyGrade = "efficiency_grade"
        case efficiencyCoefficient = "efficiency_coefficient"
        case creditedDurationMinutes = "credited_duration_minutes"
        case isPaused = "is_paused"
        case learningMode = "learning_mode"
        case energyLevel = "energy_level"
        case focusLevel = "focus_level"
        case confidenceBefore = "confidence_before"
        case confidenceAfter = "confidence_after"
        case detailsPreview = "details_preview"
        case nextAction = "next_action"
        case reviewCount = "review_count"
        case lastReviewedAt = "last_reviewed_at"
        case disturbanceCount = "disturbance_count"
        case lastDisturbanceAt = "last_disturbance_at"
    }

    public var displayTitle: String {
        if let t = title, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return t
        }
        if let path = taskPath, !path.isEmpty {
            return path
        }
        return subjectLabel ?? StudySubject(rawValue: subject)?.displayName ?? subject
    }
}

public struct PaginatedResponse<T: Codable>: Codable {
    public let count: Int
    public let next: String?
    public let previous: String?
    public let page: Int?
    public let pageSize: Int?
    public let totalPages: Int?
    public let results: [T]

    enum CodingKeys: String, CodingKey {
        case count, next, previous, page, results
        case pageSize = "page_size"
        case totalPages = "total_pages"
    }
}

public struct StartSessionResponse: Codable {
    public let reused: Bool
    public let session: StudySession
}

public struct FinishSessionResponse: Codable {
    public let changed: Bool?
    public let discarded: Bool
    public let discardReason: String?
    public let minimumMinutes: Int?
    public let maximumHours: Int?
    public let session: StudySession?

    enum CodingKeys: String, CodingKey {
        case changed, discarded, session
        case discardReason = "discard_reason"
        case minimumMinutes = "minimum_minutes"
        case maximumHours = "maximum_hours"
    }
}

public struct CompletionOptionsResponse: Codable {
    public let presets: [TaskPreset]
    public let tags: [StudyTag]
    public let recentTitles: [String]

    enum CodingKeys: String, CodingKey {
        case presets, tags
        case recentTitles = "recent_titles"
    }
}

public struct SessionReviewResponse: Codable {
    public let sessionId: Int?
    public let sessionUuid: String?
    public let total: Int
    public let lastReviewedAt: String?
    public let reviewDays: Int?
    public let windowDays: Int?
    public let created: Bool?
    public let daily: [DailyCountPoint]

    enum CodingKeys: String, CodingKey {
        case total, created, daily
        case sessionId = "session_id"
        case sessionUuid = "session_uuid"
        case lastReviewedAt = "last_reviewed_at"
        case reviewDays = "review_days"
        case windowDays = "window_days"
    }
}

public struct DailyCountPoint: Codable, Identifiable, Hashable {
    public var id: String { date }
    public let date: String
    public let count: Int
}

public struct SessionShareStatus: Codable {
    public let status: String
    public let isShared: Bool
    public let isActive: Bool
    public let createdAt: String?
    public let expiresAt: String?
    public let revokedAt: String?
    public let shareUrl: String?
    public let warning: String?

    enum CodingKeys: String, CodingKey {
        case status, warning
        case isShared = "is_shared"
        case isActive = "is_active"
        case createdAt = "created_at"
        case expiresAt = "expires_at"
        case revokedAt = "revoked_at"
        case shareUrl = "share_url"
    }
}

// MARK: - Dashboard Overview & Sprint 20

public struct DashboardOverview: Codable {
    public let serverTime: String
    public let rangeDays: Int
    public let features: [String: Bool]?
    public let calendar: OverviewCalendar
    public let privateDisplay: PrivateDisplay?
    public let today: TodayMetrics
    public let dailyTarget: TargetPair
    public let subjectTargets: [String: TargetPair]?
    public let activeSession: StudySession?
    public let summary: OverviewSummary
    public let subjectTotals: [SubjectTotal]
    public let todaySubjectTotals: [SubjectTotal]
    public let taskShortcuts: [TaskShortcut]?
    public let tagTotals: [TagTotal]?
    public let taskTotals: [TaskTotal]?
    public let weeklyTotals: [WeeklyTotal]?
    public let monthlyTotals: [MonthlyTotal]?
    public let heatmap: [TimerHeatmapCell]
    public let dailyStartTimes: [DailyStartTime]?
    public let sprintAvailable: Bool?
    public let sprintProgress: SprintProgress?

    enum CodingKeys: String, CodingKey {
        case features, calendar, today, summary, heatmap
        case serverTime = "server_time"
        case rangeDays = "range_days"
        case privateDisplay = "private_display"
        case dailyTarget = "daily_target"
        case subjectTargets = "subject_targets"
        case activeSession = "active_session"
        case subjectTotals = "subject_totals"
        case todaySubjectTotals = "today_subject_totals"
        case taskShortcuts = "task_shortcuts"
        case tagTotals = "tag_totals"
        case taskTotals = "task_totals"
        case weeklyTotals = "weekly_totals"
        case monthlyTotals = "monthly_totals"
        case dailyStartTimes = "daily_start_times"
        case sprintAvailable = "sprint_available"
        case sprintProgress = "sprint_progress"
    }
}

public struct OverviewCalendar: Codable {
    public let today: String
    public let examDate: String
    public let daysUntilExam: Int
    public let heatmapStartDate: String

    enum CodingKeys: String, CodingKey {
        case today
        case examDate = "exam_date"
        case daysUntilExam = "days_until_exam"
        case heatmapStartDate = "heatmap_start_date"
    }
}

public struct PrivateDisplay: Codable {
    public let studyRoomCode: String?
    public let homepageContent: String?
    public let countdownLabel: String?

    enum CodingKeys: String, CodingKey {
        case studyRoomCode = "study_room_code"
        case homepageContent = "homepage_content"
        case countdownLabel = "countdown_label"
    }
}

public struct TodayMetrics: Codable {
    public let minutes: Int
    public let sessions: Int
    public let firstStart: String?

    enum CodingKeys: String, CodingKey {
        case minutes, sessions
        case firstStart = "first_start"
    }
}

public struct TargetPair: Codable {
    public let minutes: Double
    public let hours: Double
}

public struct OverviewSummary: Codable {
    public let totalMinutes: Int
    public let sessionCount: Int
    public let activeDays: Int
    public let fiveHourDays: Int
    public let currentStreak: Int
    public let longestStreak: Int
    public let currentFiveHourStreak: Int?
    public let longestFiveHourStreak: Int?
    public let averageStartTime: String?

    enum CodingKeys: String, CodingKey {
        case totalMinutes = "total_minutes"
        case sessionCount = "session_count"
        case activeDays = "active_days"
        case fiveHourDays = "five_hour_days"
        case currentStreak = "current_streak"
        case longestStreak = "longest_streak"
        case currentFiveHourStreak = "current_five_hour_streak"
        case longestFiveHourStreak = "longest_five_hour_streak"
        case averageStartTime = "average_start_time"
    }
}

public struct SubjectTotal: Codable, Identifiable, Hashable {
    public var id: String { subject }
    public let subject: String
    public let minutes: Int
}

public struct TaskShortcut: Codable, Identifiable, Hashable {
    public let id: Int
    public let subject: String
    public let subjectLabel: String?
    public let name: String
    public let path: String?
    public let label: String?
    public let tags: [StudyTag]?

    enum CodingKeys: String, CodingKey {
        case id, subject, name, path, label, tags
        case subjectLabel = "subject_label"
    }
}

public struct TagTotal: Codable, Identifiable, Hashable {
    public let id: Int
    public let name: String
    public let color: String
    public let minutes: Int
    public let sessions: Int
}

public struct TaskTotal: Codable, Identifiable, Hashable {
    public var id: String { "\(subject):\(path)" }
    public let subject: String
    public let subjectLabel: String?
    public let path: String
    public let minutes: Int
    public let sessions: Int

    enum CodingKeys: String, CodingKey {
        case subject, path, minutes, sessions
        case subjectLabel = "subject_label"
    }
}

public struct WeeklyTotal: Codable, Identifiable, Hashable {
    public var id: String { weekStart }
    public let weekStart: String
    public let minutes: Int

    enum CodingKeys: String, CodingKey {
        case weekStart = "week_start"
        case minutes
    }
}

public struct MonthlyTotal: Codable, Identifiable, Hashable {
    public var id: String { month }
    public let month: String
    public let minutes: Int
}

public struct TimerHeatmapCell: Codable, Identifiable, Hashable {
    public var id: String { date }
    public let date: String
    public let minutes: Int
    public let sessions: Int
    public let firstStart: String?
    public let level: Int
    public let fiveHourGoal: Bool?
    public let isFuture: Bool?
    public let isExamDay: Bool?

    enum CodingKeys: String, CodingKey {
        case date, minutes, sessions, level
        case firstStart = "first_start"
        case fiveHourGoal = "five_hour_goal"
        case isFuture = "is_future"
        case isExamDay = "is_exam_day"
    }
}

public struct DailyStartTime: Codable, Identifiable, Hashable {
    public var id: String { date }
    public let date: String
    public let firstStart: String

    enum CodingKeys: String, CodingKey {
        case date
        case firstStart = "first_start"
    }
}

public struct SprintProgress: Codable {
    public let name: String
    public let startDate: String
    public let endDate: String
    public let days: Int
    public let dayIndex: Int
    public let dailyTargetMinutes: Int
    public let today: SprintDayPayload
    public let cumulative: SprintCumulative
    public let calendar: [SprintDayPayload]?
    public let updatedAt: String?

    enum CodingKeys: String, CodingKey {
        case name, days, today, cumulative, calendar
        case startDate = "start_date"
        case endDate = "end_date"
        case dayIndex = "day_index"
        case dailyTargetMinutes = "daily_target_minutes"
        case updatedAt = "updated_at"
    }
}

public struct SprintDayPayload: Codable, Identifiable {
    public var id: String { date ?? "today" }
    public let date: String?
    public let dayNumber: Int?
    public let subjects: [SprintSubjectProgress]?
    public let creditedMinutes: Double
    public let actualMinutes: Double
    public let extraMinutes: Double
    public let complete: Bool
    public let completionPercent: Double?
    public let remainingMinutes: Double?

    enum CodingKeys: String, CodingKey {
        case date, subjects, complete
        case dayNumber = "day_number"
        case creditedMinutes = "credited_minutes"
        case actualMinutes = "actual_minutes"
        case extraMinutes = "extra_minutes"
        case completionPercent = "completion_percent"
        case remainingMinutes = "remaining_minutes"
    }
}

public struct SprintSubjectProgress: Codable, Identifiable {
    public var id: String { subject }
    public let subject: String
    public let label: String
    public let targetMinutes: Double
    public let actualMinutes: Double
    public let baseMinutes: Double
    public let extraMinutes: Double
    public let remainingMinutes: Double
    public let completionPercent: Double
    public let task: String?

    enum CodingKeys: String, CodingKey {
        case subject, label, task
        case targetMinutes = "target_minutes"
        case actualMinutes = "actual_minutes"
        case baseMinutes = "base_minutes"
        case extraMinutes = "extra_minutes"
        case remainingMinutes = "remaining_minutes"
        case completionPercent = "completion_percent"
    }
}

public struct SprintCumulative: Codable {
    public let targetMinutes: Double
    public let creditedMinutes: Double
    public let actualMinutes: Double
    public let extraMinutes: Double
    public let completionPercent: Double
    public let completedDays: Int

    enum CodingKeys: String, CodingKey {
        case targetMinutes = "target_minutes"
        case creditedMinutes = "credited_minutes"
        case actualMinutes = "actual_minutes"
        case extraMinutes = "extra_minutes"
        case completionPercent = "completion_percent"
        case completedDays = "completed_days"
    }
}

// MARK: - Issues, Search, Settings, Invites, Launch Tokens

public struct LearningIssue: Codable, Identifiable, Hashable {
    public let id: Int
    public let subject: String
    public let topic: String?
    public let studySession: Int?
    public let issueType: String
    public let description: String
    public let solution: String?
    public let resolved: Bool
    public let repeatCount: Int?
    public let createdAt: String?
    public let updatedAt: String?

    enum CodingKeys: String, CodingKey {
        case id, subject, topic, description, solution, resolved
        case studySession = "study_session"
        case issueType = "issue_type"
        case repeatCount = "repeat_count"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

public struct GlobalSearchResponse: Codable {
    public let query: String
    public let results: [GlobalSearchItem]
}

public struct GlobalSearchItem: Codable, Identifiable, Hashable {
    public var id: String { "\(kind)-\(recordId)" }
    public let kind: String
    public let recordId: Int
    public let sessionUuid: String?
    public let title: String
    public let snippet: String?
    public let subject: String?
    public let subjectLabel: String?
    public let occurredAt: String?

    enum CodingKeys: String, CodingKey {
        case kind, title, snippet, subject
        case recordId = "record_id"
        case sessionUuid = "session_uuid"
        case subjectLabel = "subject_label"
        case occurredAt = "occurred_at"
    }
}

public struct RuntimeSettingsResponse: Codable {
    public let values: [String: String]
    public let defaults: [String: String]
    public let writable: Bool
    public let localEnvExists: Bool?

    enum CodingKeys: String, CodingKey {
        case values, defaults, writable
        case localEnvExists = "local_env_exists"
    }
}

public struct DataEncryptionResponse: Codable {
    public let enabled: Bool
    public let available: Bool
    public let algorithm: String?
    public let mode: String?
    public let updatedAt: String?
    public let migratedRecords: Int?

    enum CodingKeys: String, CodingKey {
        case enabled, available, algorithm, mode
        case updatedAt = "updated_at"
        case migratedRecords = "migrated_records"
    }
}

public struct InviteCodeItem: Codable, Identifiable, Hashable {
    public let id: Int
    public let name: String?
    public let maxUses: Int
    public let usedCount: Int?
    public let isActive: Bool
    public let expiresAt: String?
    public let createdAt: String?
    public let rawCode: String?
    public let signupUrl: String?

    enum CodingKeys: String, CodingKey {
        case id, name
        case maxUses = "max_uses"
        case usedCount = "used_count"
        case isActive = "is_active"
        case expiresAt = "expires_at"
        case createdAt = "created_at"
        case rawCode = "raw_code"
        case signupUrl = "signup_url"
    }
}

public struct LaunchTokenItem: Codable, Identifiable, Hashable {
    public let id: Int
    public let name: String
    public let subject: String
    public let isActive: Bool
    public let isPaused: Bool
    public let availableFrom: String?
    public let availableUntil: String?
    public let expiresAt: String?
    public let maxUses: Int?
    public let usageCount: Int?
    public let sourceLabel: String?
    public let notes: String?
    public let rawToken: String?
    public let rawDisturbanceToken: String?
    public let launchUrl: String?
    public let shortcutStartUrl: String?
    public let disturbanceUrl: String?
    public let shortcutsCreateUrl: String?

    enum CodingKeys: String, CodingKey {
        case id, name, subject, notes
        case isActive = "is_active"
        case isPaused = "is_paused"
        case availableFrom = "available_from"
        case availableUntil = "available_until"
        case expiresAt = "expires_at"
        case maxUses = "max_uses"
        case usageCount = "usage_count"
        case sourceLabel = "source_label"
        case rawToken = "raw_token"
        case rawDisturbanceToken = "raw_disturbance_token"
        case launchUrl = "launch_url"
        case shortcutStartUrl = "shortcut_start_url"
        case disturbanceUrl = "disturbance_url"
        case shortcutsCreateUrl = "shortcuts_create_url"
    }
}
