import Foundation

// MARK: - Drill & EI Catalog, Questions & Assets

public struct DrillCatalogResponse: Codable {
    public let summary: CatalogSummary?
    public let documents: [CatalogDocument]
    public let topics: [CatalogTopic]
}

public struct CatalogSummary: Codable {
    public let importedCount: Int?
    public let practiceableCount: Int?
    public let outlineCount: Int?

    enum CodingKeys: String, CodingKey {
        case importedCount = "imported_count"
        case practiceableCount = "practiceable_count"
        case outlineCount = "outline_count"
    }
}

public struct CatalogDocument: Codable, Identifiable, Hashable {
    public let id: Int
    public let title: String
    public let displayTitle: String?
    public let questionCount: Int?
    public let workspace: String?

    enum CodingKeys: String, CodingKey {
        case id, title, workspace
        case displayTitle = "display_title"
        case questionCount = "question_count"
    }

    public var label: String { displayTitle?.isEmpty == false ? displayTitle! : title }
}

public struct CatalogTopic: Codable, Identifiable, Hashable {
    public let id: Int
    public let documentId: Int?
    public let parentId: Int?
    public let title: String
    public let displayTitle: String?
    public let level: Int?
    public let questionCount: Int?

    enum CodingKeys: String, CodingKey {
        case id, title, level
        case documentId = "document_id"
        case parentId = "parent_id"
        case displayTitle = "display_title"
        case questionCount = "question_count"
    }

    public var label: String { displayTitle?.isEmpty == false ? displayTitle! : title }
}

public struct QuestionAssetRef: Codable, Identifiable, Hashable {
    public let id: Int
    public let url: String
    public let width: Int?
    public let height: Int?
    public let position: Int?
    public let assetType: String?
    public let sha256: String?

    enum CodingKeys: String, CodingKey {
        case id, url, width, height, position, sha256
        case assetType = "asset_type"
    }
}

public struct QuestionSummary: Codable, Identifiable, Hashable {
    public var id: String { uuid }
    public let questionId: Int?
    public let uuid: String
    public let displayLabel: String?
    public let sourceLabel: String?
    public let label: String?
    public let document: String?
    public let documentTitle: String?
    public let documentId: Int?
    public let topic: String?
    public let topicTitle: String?
    public let topicId: Int?
    public let sourceCategory: String?
    public let questionType: String?
    public let typeGroup: String?
    public let isPastExam: Bool?
    public let examYear: Int?
    public let latestResult: String?
    public let state: String?
    public let attemptCount: Int?
    public let isFavorite: Bool?
    public let reviewLater: Bool?
    public let reviewOverdue: Bool?
    public let hasAnswer: Bool?
    public let savedNote: String?
    public let promptExcerpt: String?

    enum CodingKeys: String, CodingKey {
        case uuid, label, document, topic, state
        case questionId = "id"
        case displayLabel = "display_label"
        case sourceLabel = "source_label"
        case documentTitle = "document_title"
        case documentId = "document_id"
        case topicTitle = "topic_title"
        case topicId = "topic_id"
        case sourceCategory = "source_category"
        case questionType = "question_type"
        case typeGroup = "type_group"
        case isPastExam = "is_past_exam"
        case examYear = "exam_year"
        case latestResult = "latest_result"
        case attemptCount = "attempt_count"
        case isFavorite = "is_favorite"
        case reviewLater = "review_later"
        case reviewOverdue = "review_overdue"
        case hasAnswer = "has_answer"
        case savedNote = "saved_note"
        case promptExcerpt = "prompt_excerpt"
    }

    public var titleText: String {
        if let d = displayLabel, !d.isEmpty { return d }
        if let l = label, !l.isEmpty { return l }
        if let s = sourceLabel, !s.isEmpty { return s }
        return String(uuid.prefix(8))
    }

    public var documentName: String { documentTitle ?? document ?? "" }
    public var topicName: String { topicTitle ?? topic ?? "" }
    public var resolvedState: String {
        if let s = state, !s.isEmpty { return s }
        switch latestResult {
        case "correct", "done": return "mastered"
        case "review": return "review"
        default: return "unattempted"
        }
    }
}

public struct QuestionListResponse: Codable {
    public let count: Int
    public let page: Int?
    public let pageSize: Int?
    public let totalPages: Int?
    public let next: String?
    public let previous: String?
    public let results: [QuestionSummary]
    public let typeStatistics: [String: JSONValue]?

    enum CodingKeys: String, CodingKey {
        case count, page, next, previous, results
        case pageSize = "page_size"
        case totalPages = "total_pages"
        case typeStatistics = "type_statistics"
    }
}

public struct SearchSuggestionFilters: Codable, Hashable {
    public let document: Int?
    public let topic: Int?
    public let questionId: Int?
    public let questionUuid: String?

    enum CodingKeys: String, CodingKey {
        case document, topic
        case questionId = "question_id"
        case questionUuid = "question_uuid"
    }
}

public struct SearchSuggestionItem: Codable, Identifiable, Hashable {
    public var id: String { "\(kind):\(label)" }
    public let kind: String
    public let label: String
    public let query: String?
    public let filters: SearchSuggestionFilters?
    public let reason: String?
}

public struct SearchSuggestionsResponse: Codable {
    public let query: String
    public let results: [SearchSuggestionItem]
}

// MARK: - Question Detail, Attempts, Diagnosis & Review Plan

public struct AttemptDiagnosis: Codable, Identifiable, Hashable {
    public let id: Int
    public let result: String?
    public let timeSpentSeconds: Int?
    public let createdAt: String?
    public let outcome: String?
    public let knowledgeLevel: String?
    public let methodLevel: String?
    public let executionLevel: String?
    public let usedHint: Bool?
    public let viewedAnswer: Bool?
    public let isIndependent: Bool?
    public let errorCodes: [String]?
    public let errors: [JSONValue]?
    public let primaryError: String?
    public let note: String?

    enum CodingKeys: String, CodingKey {
        case id, result, outcome, note, errors
        case timeSpentSeconds = "time_spent_seconds"
        case createdAt = "created_at"
        case knowledgeLevel = "knowledge_level"
        case methodLevel = "method_level"
        case executionLevel = "execution_level"
        case usedHint = "used_hint"
        case viewedAnswer = "viewed_answer"
        case isIndependent = "is_independent"
        case errorCodes = "error_codes"
        case primaryError = "primary_error"
    }

    public var resolvedErrorCodes: [String] {
        if let codes = errorCodes, !codes.isEmpty { return codes }
        return (errors ?? []).compactMap { val in
            if let s = val.stringValue { return s }
            return val.objectValue?["code"]?.stringValue
        }
    }
}

public struct QuestionReviewPlan: Codable, Hashable {
    public let status: String?
    public let step: Int?
    public let checkpoint: String?
    public let scheduleDays: [Int]?
    public let nextReviewAt: String?

    enum CodingKeys: String, CodingKey {
        case status, step, checkpoint
        case scheduleDays = "schedule_days"
        case nextReviewAt = "next_review_at"
    }
}

public struct QuestionDetail: Codable, Identifiable {
    public var id: String { uuid }
    public let questionId: Int?
    public let uuid: String
    public let displayLabel: String?
    public let sourceLabel: String?
    public let documentTitle: String?
    public let document: String?
    public let topicTitle: String?
    public let topic: String?
    public let promptText: String?
    public let latexText: String?
    public let contentMode: String?
    public var questionType: String?
    public var typeGroup: String?
    public var latestResult: String?
    public var attemptCount: Int?
    public var isFavorite: Bool?
    public var reviewLater: Bool?
    public var reviewOverdue: Bool?
    public var note: String?
    public var stateVersion: Int?
    public var lastTimeSpentSeconds: Int?
    public var lastTimedAt: String?
    public let markers: [String]?
    public var latestDiagnosis: AttemptDiagnosis?
    public var reviewPlan: QuestionReviewPlan?
    public let questionAssets: [QuestionAssetRef]?
    public let answerAssets: [QuestionAssetRef]?
    public let hasAnswer: Bool?
    public let answerMarkdown: String?
    public let previousQuestionUuid: String?
    public let nextQuestionUuid: String?
    public let sequentialNextQuestionUuid: String?
    public let nextOverdueReviewUuid: String?
    public let nextReviewUuid: String?
    public let previousOverdueReviewUuid: String?
    public let previousReviewUuid: String?
    public let nextUnattemptedQuestionUuid: String?
    public let previousUnattemptedQuestionUuid: String?
    public let sourceContext: [String: JSONValue]?
    public let originalSource: [String: JSONValue]?
    public let updatedAt: String?

    enum CodingKeys: String, CodingKey {
        case uuid, document, topic, note, markers
        case questionId = "id"
        case displayLabel = "display_label"
        case sourceLabel = "source_label"
        case documentTitle = "document_title"
        case topicTitle = "topic_title"
        case promptText = "prompt_text"
        case latexText = "latex_text"
        case contentMode = "content_mode"
        case questionType = "question_type"
        case typeGroup = "type_group"
        case latestResult = "latest_result"
        case attemptCount = "attempt_count"
        case isFavorite = "is_favorite"
        case reviewLater = "review_later"
        case reviewOverdue = "review_overdue"
        case stateVersion = "state_version"
        case lastTimeSpentSeconds = "last_time_spent_seconds"
        case lastTimedAt = "last_timed_at"
        case latestDiagnosis = "latest_diagnosis"
        case reviewPlan = "review_plan"
        case questionAssets = "question_assets"
        case answerAssets = "answer_assets"
        case hasAnswer = "has_answer"
        case answerMarkdown = "answer_markdown"
        case previousQuestionUuid = "previous_question_uuid"
        case nextQuestionUuid = "next_question_uuid"
        case sequentialNextQuestionUuid = "sequential_next_question_uuid"
        case nextOverdueReviewUuid = "next_overdue_review_uuid"
        case nextReviewUuid = "next_review_uuid"
        case previousOverdueReviewUuid = "previous_overdue_review_uuid"
        case previousReviewUuid = "previous_review_uuid"
        case nextUnattemptedQuestionUuid = "next_unattempted_question_uuid"
        case previousUnattemptedQuestionUuid = "previous_unattempted_question_uuid"
        case sourceContext = "source_context"
        case originalSource = "original_source"
        case updatedAt = "updated_at"
    }

    public var titleText: String {
        displayLabel ?? sourceLabel ?? String(uuid.prefix(8))
    }

    public static func fromExamItem(
        _ item: ExamPaperItemPayload,
        masteryOverride: String? = nil,
        favoriteOverride: Bool? = nil
    ) -> QuestionDetail {
        let mastery = masteryOverride ?? item.resolvedMasteryState
        let latestResult: String? = (mastery == "mastered") ? "correct" : (mastery == "review" ? "review" : nil)
        let isFav = favoriteOverride ?? item.question?.isFavorite ?? item.isFavorite ?? false
        return QuestionDetail(
            questionId: nil,
            uuid: item.resolvedQuestionUUID,
            displayLabel: "第 \(item.position) 题 · \(item.resolvedLabel)",
            sourceLabel: item.question?.sourceLabel ?? item.label,
            documentTitle: item.resolvedDocument,
            document: item.resolvedDocument,
            topicTitle: item.resolvedTopic,
            topic: item.resolvedTopic,
            promptText: item.resolvedPromptText,
            latexText: item.question?.latexText,
            contentMode: item.question?.contentMode,
            questionType: item.question?.questionType,
            typeGroup: nil,
            latestResult: latestResult,
            attemptCount: nil,
            isFavorite: isFav,
            reviewLater: false,
            reviewOverdue: false,
            note: item.userAnswer,
            stateVersion: item.question?.stateVersion,
            lastTimeSpentSeconds: nil,
            lastTimedAt: nil,
            markers: nil,
            latestDiagnosis: nil,
            reviewPlan: nil,
            questionAssets: item.resolvedQuestionAssets,
            answerAssets: item.resolvedAnswerAssets,
            hasAnswer: !item.resolvedAnswerAssets.isEmpty || !item.resolvedAnswerMarkdown.isEmpty,
            answerMarkdown: item.resolvedAnswerMarkdown,
            previousQuestionUuid: nil,
            nextQuestionUuid: nil,
            sequentialNextQuestionUuid: nil,
            nextOverdueReviewUuid: nil,
            nextReviewUuid: nil,
            previousOverdueReviewUuid: nil,
            previousReviewUuid: nil,
            nextUnattemptedQuestionUuid: nil,
            previousUnattemptedQuestionUuid: nil,
            sourceContext: nil,
            originalSource: nil,
            updatedAt: nil
        )
    }
}

public struct QuestionStatePayload: Codable {
    public let note: String
    public let isFavorite: Bool
    public let reviewLater: Bool
    public let version: Int
    public let updatedAt: String?
    public let conflict: Bool?

    enum CodingKeys: String, CodingKey {
        case note, version, conflict
        case isFavorite = "is_favorite"
        case reviewLater = "review_later"
        case updatedAt = "updated_at"
    }
}

public struct AttemptStateResponse: Codable {
    public let id: Int?
    public let attemptCount: Int?
    public let latestResult: String?
    public let state: String?
    public let canUndo: Bool?
    public let note: String?
    public let stateVersion: Int?
    public let noteConflict: Bool?
    public let isFavorite: Bool?
    public let reviewLater: Bool?
    public let reviewOverdue: Bool?
    public let timeSpentSeconds: Int?
    public let lastTimeSpentSeconds: Int?
    public let lastTimedAt: String?
    public let latestDiagnosis: AttemptDiagnosis?
    public let reviewPlan: QuestionReviewPlan?

    enum CodingKeys: String, CodingKey {
        case id, state, note
        case attemptCount = "attempt_count"
        case latestResult = "latest_result"
        case canUndo = "can_undo"
        case stateVersion = "state_version"
        case noteConflict = "note_conflict"
        case isFavorite = "is_favorite"
        case reviewLater = "review_later"
        case reviewOverdue = "review_overdue"
        case timeSpentSeconds = "time_spent_seconds"
        case lastTimeSpentSeconds = "last_time_spent_seconds"
        case lastTimedAt = "last_timed_at"
        case latestDiagnosis = "latest_diagnosis"
        case reviewPlan = "review_plan"
    }
}

public struct SimilarQuestionsResponse: Codable {
    public let topic: String?
    public let counts: SimilarCounts?
    public let results: [QuestionSummary]

    public struct SimilarCounts: Codable {
        public let pastExam: Int
        public let practice: Int

        enum CodingKeys: String, CodingKey {
            case pastExam = "past_exam"
            case practice
        }
    }
}

public struct ExamTypePatchResponse: Codable {
    public let questionType: String?
    public let typeGroup: String?
    public let classification: ExamTypeClassification?

    enum CodingKeys: String, CodingKey {
        case questionType = "question_type"
        case typeGroup = "type_group"
        case classification
    }

    public struct ExamTypeClassification: Codable {
        public let updatedAt: String?

        enum CodingKeys: String, CodingKey {
            case updatedAt = "updated_at"
        }
    }
}

public struct QuestionTimingResponse: Codable {
    public let `protocol`: Int?
    public let timeBasis: String?
    public let timingKey: String?
    public let serverNow: String?
    public let startsAt: String?
    public let elapsedMs: Int?
    public let countdownMs: Int?
    public let sequence: Int?
    public let leaseUntil: String?
    public let owner: String?
    public let finalized: Bool?
    public let reason: String?
    public let leaseRetryAfter: Double?
    public let canReclaim: Bool?

    enum CodingKeys: String, CodingKey {
        case `protocol`, sequence, owner, finalized, reason
        case timeBasis = "time_basis"
        case timingKey = "timing_key"
        case serverNow = "server_now"
        case startsAt = "starts_at"
        case elapsedMs = "elapsed_ms"
        case countdownMs = "countdown_ms"
        case leaseUntil = "lease_until"
        case leaseRetryAfter = "lease_retry_after"
        case canReclaim = "can_reclaim"
    }
}

public struct DrillContentShareResponse: Codable {
    public let shareUrl: String
    public let markdownUrl: String?

    enum CodingKeys: String, CodingKey {
        case shareUrl = "share_url"
        case markdownUrl = "markdown_url"
    }
}

// MARK: - Special Practice & Collection Preview

public struct SpecialPracticeListResponse: Codable {
    public let results: [SpecialPracticeItem]
}

public struct SpecialPracticeItem: Codable, Identifiable, Hashable {
    public var id: String { uuid }
    public let uuid: String
    public let key: String?
    public let title: String
    public let description: String?
    public let source: String?
    public let createdAt: String?
    public let questionCount: Int
    public let attemptedCount: Int?
    public let masteredCount: Int?
    public let reviewCount: Int?
    public let firstQuestion: String?
    public let nextUnmasteredQuestion: String?

    enum CodingKeys: String, CodingKey {
        case uuid, key, title, description, source
        case createdAt = "created_at"
        case questionCount = "question_count"
        case attemptedCount = "attempted_count"
        case masteredCount = "mastered_count"
        case reviewCount = "review_count"
        case firstQuestion = "first_question"
        case nextUnmasteredQuestion = "next_unmastered_question"
    }
}

public struct AgentPushGroupQuestionItem: Codable, Identifiable, Hashable {
    public var id: String { "\(position)-\(questionUuid)" }
    public let position: Int
    public let questionId: Int
    public let questionUuid: String
    public let label: String
    public let document: String
    public let topic: String?
    public let questionType: String?
    public let state: String
    public let reviewOverdue: Bool?
    public let isFavorite: Bool?
    public let reviewLater: Bool?

    enum CodingKeys: String, CodingKey {
        case position, label, document, topic, state
        case questionId = "question_id"
        case questionUuid = "question_uuid"
        case questionType = "question_type"
        case reviewOverdue = "review_overdue"
        case isFavorite = "is_favorite"
        case reviewLater = "review_later"
    }
}

public struct AgentPushGroupDetail: Codable, Identifiable, Hashable {
    public var id: String { uuid }
    public let uuid: String
    public let key: String?
    public let title: String
    public let description: String?
    public let source: String?
    public let createdAt: String?
    public let questionCount: Int
    public let attemptedCount: Int
    public let masteredCount: Int
    public let reviewCount: Int
    public let firstQuestion: String?
    public let nextUnmasteredQuestion: String?
    public let items: [AgentPushGroupQuestionItem]

    enum CodingKeys: String, CodingKey {
        case uuid, key, title, description, source, items
        case createdAt = "created_at"
        case questionCount = "question_count"
        case attemptedCount = "attempted_count"
        case masteredCount = "mastered_count"
        case reviewCount = "review_count"
        case firstQuestion = "first_question"
        case nextUnmasteredQuestion = "next_unmastered_question"
    }
}

public struct AgentPushOrderedCursor: Equatable {
    public let orderedUUIDs: [String]
    public let currentUUID: String
    public let label: String?

    public init(orderedUUIDs: [String], currentUUID: String, label: String? = nil) {
        self.orderedUUIDs = orderedUUIDs
        self.currentUUID = currentUUID
        self.label = label
    }

    public var currentIndex: Int? {
        orderedUUIDs.firstIndex(of: currentUUID)
    }

    public var previousUUID: String? {
        guard let idx = currentIndex, idx > 0 else { return nil }
        return orderedUUIDs[idx - 1]
    }

    public var nextUUID: String? {
        guard let idx = currentIndex, idx + 1 < orderedUUIDs.count else { return nil }
        return orderedUUIDs[idx + 1]
    }

    public var bannerText: String? {
        guard let idx = currentIndex, !orderedUUIDs.isEmpty else { return nil }
        let prefix = (label?.isEmpty == false) ? "\(label!) · " : "Agent 推送 · "
        return "\(prefix)第 \(idx + 1) / \(orderedUUIDs.count) 题"
    }
}

public struct CollectionPreviewNeighbor: Codable, Hashable {
    public let entryId: String
    public let questionUuid: String
    public let index: Int

    enum CodingKeys: String, CodingKey {
        case index
        case entryId = "entry_id"
        case questionUuid = "question_uuid"
    }
}

public struct CollectionPreviewResponse: Codable {
    public let count: Int
    public let offset: Int
    public let limit: Int
    public let hasMore: Bool
    public let collectionVersion: String
    public let located: CollectionPreviewNeighbor?
    public let previousEntry: CollectionPreviewNeighbor?
    public let nextEntry: CollectionPreviewNeighbor?
    public let notice: String?
    public let results: [CollectionPreviewEntry]

    enum CodingKeys: String, CodingKey {
        case count, offset, limit, located, notice, results
        case hasMore = "has_more"
        case collectionVersion = "collection_version"
        case previousEntry = "previous_entry"
        case nextEntry = "next_entry"
    }
}

public struct CollectionPreviewEntry: Codable, Identifiable, Hashable {
    public var id: String { entryId }
    public let entryId: String
    public let index: Int
    public let questionUuid: String
    public let label: String?
    public let document: String?
    public let topic: String?
    public let state: String?
    public let reviewOverdue: Bool?
    public let isFavorite: Bool?
    public let reviewLater: Bool?
    public let preview: PreviewSnippet?
    public let noteExcerpt: String?

    enum CodingKeys: String, CodingKey {
        case index, label, document, topic, state, preview
        case entryId = "entry_id"
        case questionUuid = "question_uuid"
        case reviewOverdue = "review_overdue"
        case isFavorite = "is_favorite"
        case reviewLater = "review_later"
        case noteExcerpt = "note_excerpt"
    }

    public var displayLabel: String {
        if let label, !label.isEmpty { return label }
        return String(questionUuid.prefix(8))
    }
}

public struct PreviewSnippet: Codable, Hashable {
    public let questionMarkdown: String?
    public let assets: [QuestionAssetRef]?
    public let sourcePage: Bool?

    enum CodingKeys: String, CodingKey {
        case assets
        case questionMarkdown = "question_markdown"
        case sourcePage = "source_page"
    }
}

// MARK: - Progress, Trends, Heatmaps, Activity, Feel, Insight, Diagnostics

public struct DrillProgressSummary: Codable {
    public let totalAttempts: Int
    public let attemptedQuestions: Int
    public let correctAttempts: Int
    public let reviewAttempts: Int
    public let pastExamQuestions: Int
    public let questionCount: Int
    public let pastExamCount: Int

    enum CodingKeys: String, CodingKey {
        case totalAttempts = "total_attempts"
        case attemptedQuestions = "attempted_questions"
        case correctAttempts = "correct_attempts"
        case reviewAttempts = "review_attempts"
        case pastExamQuestions = "past_exam_questions"
        case questionCount = "question_count"
        case pastExamCount = "past_exam_count"
    }
}

public struct PracticeTrendsResponse: Codable {
    public let workspace: String
    public let projectLabel: String?
    public let today: String
    public let rangeDays: Int
    public let dailyTarget: Int
    public let goal: PracticeGoalSummary?
    public let points: [PracticeTrendPoint]
    public let prediction: PracticePrediction?

    enum CodingKeys: String, CodingKey {
        case workspace, today, goal, points, prediction
        case projectLabel = "project_label"
        case rangeDays = "range_days"
        case dailyTarget = "daily_target"
    }
}

public struct PracticeGoalSummary: Codable {
    public let total: Int
    public let covered: Int
    public let mastered: Int
    public let review: Int
    public let remaining: Int
    public let coveragePercent: Double
    public let masteryPercent: Double

    enum CodingKeys: String, CodingKey {
        case total, covered, mastered, review, remaining
        case coveragePercent = "coverage_percent"
        case masteryPercent = "mastery_percent"
    }
}

public struct PracticeTrendPoint: Codable, Identifiable, Hashable {
    public var id: String { date }
    public let date: String
    public let count: Int?
    public let attempts: Int?
    public let submissions: Int?
    public let uniqueQuestions: Int?
    public let movingAverage7d: Double?
    public let movingAverage7: Double?

    enum CodingKeys: String, CodingKey {
        case date, count, attempts, submissions
        case uniqueQuestions = "unique_questions"
        case movingAverage7d = "moving_average_7d"
        case movingAverage7 = "moving_average_7"
    }

    public var value: Int { uniqueQuestions ?? count ?? attempts ?? 0 }
    public var ma7: Double? { movingAverage7 ?? movingAverage7d }
}

public struct PracticePrediction: Codable {
    public let deadline: String?
    public let daysRemainingIncludingToday: Int?
    public let requiredDaily: Double?

    enum CodingKeys: String, CodingKey {
        case deadline
        case daysRemainingIncludingToday = "days_remaining_including_today"
        case requiredDaily = "required_daily"
    }
}

public struct HeatmapTypeBucket: Codable, Hashable {
    public let total: Int?
    public let attempted: Int?
    public let mastered: Int?
    public let review: Int?
}

public struct HeatmapCourseOption: Codable, Identifiable, Hashable {
    public var id: String { key }
    public let key: String
    public let title: String
    public let total: Int?
    public let visible: Int?
}

public struct DrillHeatmapResponse: Codable {
    public let mode: String?
    public let questionCount: Int
    public let topicCount: Int?
    public let curationTotal: Int?
    public let qualityNotice: String?
    public let typeStatistics: [String: HeatmapTypeBucket]?
    public let courses: [HeatmapCourseOption]?
    public let statistics: HeatmapStats?
    public let groups: [HeatmapGroup]

    enum CodingKeys: String, CodingKey {
        case mode, statistics, groups, courses
        case questionCount = "question_count"
        case topicCount = "topic_count"
        case curationTotal = "curation_total"
        case qualityNotice = "quality_notice"
        case typeStatistics = "type_statistics"
    }
}

public struct HeatmapStats: Codable {
    public let total: Int?
    public let attempted: Int?
    public let mastered: Int?
    public let review: Int?
    public let unattempted: Int?
    public let overdue: Int?
    public let attemptedQuestionCount: Int?
    public let masteredQuestionCount: Int?
    public let reviewQuestionCount: Int?
    public let coveragePercent: Double?
    public let masterRatePercent: Double?
    public let averageTimeSeconds: Double?

    enum CodingKeys: String, CodingKey {
        case total, attempted, mastered, review, unattempted, overdue
        case attemptedQuestionCount = "attempted_question_count"
        case masteredQuestionCount = "mastered_question_count"
        case reviewQuestionCount = "review_question_count"
        case coveragePercent = "coverage_percent"
        case masterRatePercent = "master_rate_percent"
        case averageTimeSeconds = "average_time_seconds"
    }

    public var resolvedAttempted: Int { attempted ?? attemptedQuestionCount ?? 0 }
    public var resolvedMastered: Int { mastered ?? masteredQuestionCount ?? 0 }
    public var resolvedReview: Int { review ?? reviewQuestionCount ?? 0 }
}

public struct HeatmapGroup: Codable, Identifiable {
    public var id: String { "\(documentId ?? 0)-\(document)" }
    public let documentId: Int?
    public let document: String
    public let sourceCategory: String?
    public let questions: [HeatmapQuestionCell]?
    public let topics: [HeatmapTopicCell]?
    public let statistics: HeatmapStats?

    enum CodingKeys: String, CodingKey {
        case document, questions, topics, statistics
        case documentId = "document_id"
        case sourceCategory = "source_category"
    }
}

public struct HeatmapQuestionCell: Codable, Identifiable, Hashable {
    public var id: String { uuid }
    public let uuid: String
    public let order: Int?
    public let label: String?
    public let state: String?
    public let level: Int?
    public let reviewOverdue: Bool?
    public let questionType: String?
    public let typeGroup: String?
    public let topic: String?
    public let coreTopic: String?
    public let year: Int?
    public let variant: String?
    public let attemptCount: Int?
    public let sourceIndexed: Bool?

    enum CodingKeys: String, CodingKey {
        case uuid, order, label, state, level, topic, year, variant
        case reviewOverdue = "review_overdue"
        case questionType = "question_type"
        case typeGroup = "type_group"
        case coreTopic = "core_topic"
        case attemptCount = "attempt_count"
        case sourceIndexed = "source_indexed"
    }
}

public struct HeatmapTopicCell: Codable, Identifiable, Hashable {
    public var id: String { "\(topicId ?? 0)-\(displayTitle)" }
    public let topicId: Int?
    public let title: String?
    public let topic: String?
    public let path: String?
    public let questionCount: Int?
    public let attemptedCount: Int?
    public let attemptedQuestionCount: Int?
    public let masteredCount: Int?
    public let masteredQuestionCount: Int?
    public let reviewCount: Int?
    public let reviewQuestionCount: Int?
    public let level: Int?
    public let intensity: Int?
    public let state: String?

    enum CodingKeys: String, CodingKey {
        case title, topic, path, level, intensity, state
        case topicId = "topic_id"
        case questionCount = "question_count"
        case attemptedCount = "attempted_count"
        case attemptedQuestionCount = "attempted_question_count"
        case masteredCount = "mastered_count"
        case masteredQuestionCount = "mastered_question_count"
        case reviewCount = "review_count"
        case reviewQuestionCount = "review_question_count"
    }

    public var displayTitle: String { topic ?? title ?? "未分类" }
    public var resolvedAttempted: Int { attemptedQuestionCount ?? attemptedCount ?? 0 }
    public var resolvedMastered: Int { masteredQuestionCount ?? masteredCount ?? 0 }
    public var resolvedReview: Int { reviewQuestionCount ?? reviewCount ?? 0 }
}

public struct ActivityHeatmapResponse: Codable {
    public let startDate: String
    public let endDate: String
    public let today: String
    public let overall: ActivityCalendarBlock
    public let books: [ActivityCalendarBlock]

    enum CodingKeys: String, CodingKey {
        case today, overall, books
        case startDate = "start_date"
        case endDate = "end_date"
    }
}

public struct ActivityCalendarBlock: Codable, Identifiable {
    public var id: String { "\(documentId ?? 0)-\(document ?? "overall")" }
    public let documentId: Int?
    public let document: String?
    public let totalAttempts: Int
    public let activeDays: Int
    public let maxDailyCount: Int
    public let days: [ActivityDayCell]

    enum CodingKeys: String, CodingKey {
        case document, days
        case documentId = "document_id"
        case totalAttempts = "total_attempts"
        case activeDays = "active_days"
        case maxDailyCount = "max_daily_count"
    }
}

public struct ActivityDayCell: Codable, Identifiable, Hashable {
    public var id: String { date }
    public let date: String
    public let count: Int
    public let level: Int
}

public struct BookFeelResponse: Codable {
    public let books: [BookFeelItem]
}

public struct BookFeelItem: Codable, Identifiable, Hashable {
    public var id: Int { documentId }
    public let documentId: Int
    public let document: String
    public let questionCount: Int
    public let lastPracticedAt: String?
    public let daysIdle: Int?
    public let feelScore: Int?
    public let recentAttempts: Int

    enum CodingKeys: String, CodingKey {
        case document
        case documentId = "document_id"
        case questionCount = "question_count"
        case lastPracticedAt = "last_practiced_at"
        case daysIdle = "days_idle"
        case feelScore = "feel_score"
        case recentAttempts = "recent_attempts"
    }
}

public struct DrillErratumItem: Codable, Identifiable, Hashable {
    public let id: Int
    public let questionUuid: String
    public let questionLabel: String
    public let document: String
    public let reporter: String
    public let kind: String
    public let kindLabel: String
    public let description: String
    public let status: String
    public let resolution: String?
    public let createdAt: String

    enum CodingKeys: String, CodingKey {
        case id, document, reporter, kind, description, status, resolution
        case questionUuid = "question_uuid"
        case questionLabel = "question_label"
        case kindLabel = "kind_label"
        case createdAt = "created_at"
    }
}

// MARK: - EI Specific (Selected, Formulas, Cockpit)

public struct EISelectedResponse: Codable {
    public let title: String
    public let basis: String?
    public let groups: [EISelectedGroup]
    public let readyCount: Int?
    public let selectedCount: Int?
    public let reviewCount: Int?
    public let coverageNotes: [String]?
    public let reviewItems: [JSONValue]?

    enum CodingKeys: String, CodingKey {
        case title, basis, groups
        case readyCount = "ready_count"
        case selectedCount = "selected_count"
        case reviewCount = "review_count"
        case coverageNotes = "coverage_notes"
        case reviewItems = "review_items"
    }
}

public struct EISelectedGroup: Codable, Identifiable {
    public var id: String { key }
    public let key: String
    public let title: String
    public let tier: String?
    public let focus: String?
    public let questions: [QuestionSummary]
}

public struct SignalFormulaResponse: Codable {
    public let track: String
    public let date: String
    public let dayNumber: Int?
    public let cycleDay: Int?
    public let title: String
    public let topic: String?
    public let durationMinutes: Int?
    public let recall: [SignalFormulaItem]
    public let core: [SignalFormulaItem]
    public let applications: [QuestionSummary]?
    public let mistakes: [String]?
    public let weakReview: [SignalFormulaItem]?

    enum CodingKeys: String, CodingKey {
        case track, date, title, topic, recall, core, applications, mistakes
        case dayNumber = "day_number"
        case cycleDay = "cycle_day"
        case durationMinutes = "duration_minutes"
        case weakReview = "weak_review"
    }
}

public struct SignalFormulaMastery: Codable, Hashable {
    public let grade: String?
    public let lastReviewedOn: String?
    public let nextReviewOn: String?
    public let reviewCount: Int?

    enum CodingKeys: String, CodingKey {
        case grade
        case lastReviewedOn = "last_reviewed_on"
        case nextReviewOn = "next_review_on"
        case reviewCount = "review_count"
    }
}

public struct SignalFormulaItem: Codable, Identifiable, Hashable {
    public var id: String { formulaKey ?? key ?? title }
    public let formulaKey: String?
    public let key: String?
    public let section: String?
    public let title: String
    public let prompt: String?
    public let formulaMarkdown: String?
    public let formula: String?
    public let formulas: [String]?
    public let condition: String?
    public let principle: String?
    public let pitfall: String?
    public let note: String?
    public let grade: String?
    public let mastery: SignalFormulaMastery?

    enum CodingKeys: String, CodingKey {
        case key, section, title, prompt, formula, formulas, condition, principle, pitfall, note, grade, mastery
        case formulaKey = "formula_key"
        case formulaMarkdown = "formula_markdown"
    }

    public var resolvedKey: String { formulaKey ?? key ?? title }
    public var resolvedGrade: String? { mastery?.grade ?? grade }
    public var resolvedFormula: String {
        if let md = formulaMarkdown, !md.isEmpty { return md }
        if let f = formula, !f.isEmpty { return f }
        var parts: [String] = []
        if let arr = formulas, !arr.isEmpty {
            parts.append(arr.joined(separator: "\n\n"))
        }
        if let c = condition, !c.isEmpty { parts.append("**适用条件**：\(c)") }
        if let p = principle, !p.isEmpty { parts.append("**物理/数学含义**：\(p)") }
        if let pf = pitfall, !pf.isEmpty { parts.append("> 易错点：\(pf)") }
        return parts.joined(separator: "\n\n")
    }
}

public struct EICockpitResponse: Codable {
    public let coveragePercent: Double
    public let counts: [String: Int]
    public let dueCount: Int
    public let courses: [EICockpitCourse]
    public let recommendations: [EICockpitTopic]?
    public let requirementNotice: String?

    enum CodingKeys: String, CodingKey {
        case counts, courses, recommendations
        case coveragePercent = "coverage_percent"
        case dueCount = "due_count"
        case requirementNotice = "requirement_notice"
    }
}

public struct EICockpitCourse: Codable, Identifiable {
    public var id: String { code }
    public let code: String
    public let label: String
    public let coveragePercent: Double
    public let counts: [String: Int]
    public let topics: [EICockpitTopic]

    enum CodingKeys: String, CodingKey {
        case code, label, counts, topics
        case coveragePercent = "coverage_percent"
    }
}

public struct EICockpitTopic: Codable, Identifiable, Hashable {
    public var id: Int { rawId ?? topicId ?? title.hashValue }
    public let rawId: Int?
    public let topicId: Int?
    public let chapter: String?
    public let title: String
    public let grade: String?
    public let questionCount: Int?
    public let attempts: Int?
    public let accuracy: Double?
    public let due: Bool?
    public let representativeQuestionUuid: String?

    enum CodingKeys: String, CodingKey {
        case chapter, title, grade, due, attempts, accuracy
        case rawId = "id"
        case topicId = "topic_id"
        case questionCount = "question_count"
        case representativeQuestionUuid = "representative_question_uuid"
    }

    public var resolvedTopicId: Int? { rawId ?? topicId }
}

// MARK: - Papers & Exam Grading

public struct ExamBlueprint: Codable, Identifiable, Hashable {
    public var id: String { code }
    public let uuid: String?
    public let code: String
    public let title: String
    public let mode: String?
    public let durationMinutes: Int
    public let totalScore: Double?
    public let cooldownDays: Int?
    public let questionCount: Int

    enum CodingKeys: String, CodingKey {
        case uuid, code, title, mode
        case durationMinutes = "duration_minutes"
        case totalScore = "total_score"
        case cooldownDays = "cooldown_days"
        case questionCount = "question_count"
    }
}

public struct ExamPaperSummary: Codable, Identifiable {
    public var id: String { uuid }
    public let uuid: String
    public let title: String?
    public let blueprintCode: String?
    public let blueprintTitle: String?
    public let status: String
    public let durationMinutes: Int?
    public let totalScore: Double?
    public let earnedScore: Double?
    public let hasGrading: Bool?
    public let gradingDate: String?
    public let startedAt: String?
    public let completedAt: String?
    public let createdAt: String?
    public let questionCount: Int?
    public let items: [ExamPaperItemPayload]?
    public let grading: [String: JSONValue]?

    enum CodingKeys: String, CodingKey {
        case uuid, title, status, items, grading
        case blueprintCode = "blueprint_code"
        case blueprintTitle = "blueprint_title"
        case durationMinutes = "duration_minutes"
        case totalScore = "total_score"
        case earnedScore = "earned_score"
        case hasGrading = "has_grading"
        case gradingDate = "grading_date"
        case startedAt = "started_at"
        case completedAt = "completed_at"
        case createdAt = "created_at"
        case questionCount = "question_count"
    }

    public var displayName: String {
        if let gt = parsedGrading?.title, !gt.isEmpty { return gt }
        return title ?? blueprintTitle ?? String(uuid.prefix(8))
    }

    public var parsedGrading: ExamGradingReport? {
        ExamGradingReport.parse(from: grading)
    }

    public var resolvedEarnedScore: Double? {
        if let gs = parsedGrading?.score { return gs }
        if let es = earnedScore { return es }
        if let items, items.contains(where: { $0.selfScore != nil }) {
            return items.reduce(0.0) { $0 + ($1.selfScore ?? 0) }
        }
        return nil
    }

    public var resolvedTotalScore: Double? {
        if let gm = parsedGrading?.maximum, gm > 0 { return gm }
        if let ts = totalScore, ts > 0 { return ts }
        if let items, !items.isEmpty {
            let sum = items.reduce(0.0) { $0 + ($1.score ?? 0) }
            if sum > 0 { return sum }
        }
        return nil
    }

    public var hasAnyGradingData: Bool {
        hasGrading == true || parsedGrading != nil
    }
}

public enum ExamScoreFormatter {
    public static func format(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        if abs(rounded - rounded.rounded()) < 0.001 {
            return String(Int(rounded.rounded()))
        }
        return String(format: "%.1f", rounded)
    }

    public static func fraction(earned: Double?, maximum: Double?) -> String? {
        guard let maxVal = maximum, maxVal > 0 else {
            return earned.map { "\(format($0))分" }
        }
        if let earned {
            return "\(format(earned))/\(format(maxVal))"
        }
        return "-/\(format(maxVal))"
    }
}

public enum ExamGradingVerdict: String, Hashable {
    case correct
    case partial
    case incorrect
    case incomplete
    case ungraded

    public var label: String {
        switch self {
        case .correct: return "正确"
        case .partial: return "部分"
        case .incorrect: return "错误"
        case .incomplete: return "未做"
        case .ungraded: return "未评"
        }
    }

    public var symbolName: String {
        switch self {
        case .correct: return "checkmark.circle.fill"
        case .partial: return "circle.lefthalf.filled"
        case .incorrect: return "xmark.circle.fill"
        case .incomplete: return "minus.circle.fill"
        case .ungraded: return "questionmark.circle"
        }
    }

    public var isFullCredit: Bool { self == .correct }
    public var needsAttention: Bool { self == .incorrect || self == .partial || self == .incomplete }
}

public struct ExamGradingSubject: Identifiable, Hashable {
    public var id: String { name }
    public let name: String
    public let earned: Double
    public let maximum: Double
    public var percent: Double { maximum > 0 ? min(100, earned / maximum * 100) : 0 }
}

public struct ExamGradingItem: Identifiable, Hashable {
    public var id: Int { position }
    public let position: Int
    public let questionUuid: String
    public let status: String
    public let userAnswer: String
    public let reference: String
    public let note: String
    public let priority: String
    public let verification: String
    public let earned: Double?
    public let maximum: Double?

    public var verdict: ExamGradingVerdict {
        switch status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "correct", "right", "full":
            return .correct
        case "partial", "half":
            return .partial
        case "incorrect", "wrong":
            return .incorrect
        case "incomplete", "blank", "unanswered", "skipped":
            return .incomplete
        default:
            if let earned, let maximum, maximum > 0 {
                if earned >= maximum - 0.001 { return .correct }
                if earned <= 0.001 { return .incorrect }
                return .partial
            }
            return .ungraded
        }
    }
}

public struct ExamGradingWeakness: Identifiable, Hashable {
    public var id: String { subject }
    public let subject: String
    public let text: String
}

public struct ExamGradingReport: Hashable {
    public let title: String?
    public let examDate: String?
    public let score: Double?
    public let maximum: Double?
    public let actualDurationSeconds: Int?
    public let summary: String
    public let strategy: String
    public let conflicts: [String]
    public let weaknesses: [ExamGradingWeakness]
    public let subjects: [ExamGradingSubject]
    public let items: [ExamGradingItem]
    public let itemsByPosition: [Int: ExamGradingItem]

    public static func parse(from raw: [String: JSONValue]?) -> ExamGradingReport? {
        guard let raw, !raw.isEmpty else { return nil }
        let title = raw["title"]?.stringValue
        let examDate = raw["exam_date"]?.stringValue
        let score = raw["score"]?.doubleValue ?? raw["earned"]?.doubleValue
        let maximum = raw["maximum"]?.doubleValue ?? raw["total"]?.doubleValue ?? raw["max_score"]?.doubleValue
        let duration = raw["actual_duration_seconds"]?.intValue
        let summary = raw["summary"]?.stringValue ?? ""
        let strategy = raw["strategy"]?.stringValue ?? ""

        var conflicts: [String] = []
        if let arr = raw["conflicts"]?.arrayValue {
            conflicts = arr.compactMap { $0.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        } else if let str = raw["conflicts"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !str.isEmpty {
            conflicts = [str]
        }

        var weaknesses: [ExamGradingWeakness] = []
        if let obj = raw["weaknesses"]?.objectValue {
            for key in obj.keys.sorted() {
                if let text = obj[key]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                    weaknesses.append(ExamGradingWeakness(subject: key, text: text))
                }
            }
        } else if let str = raw["weaknesses"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !str.isEmpty {
            weaknesses.append(ExamGradingWeakness(subject: "薄弱点诊断", text: str))
        }

        var subjects: [ExamGradingSubject] = []
        if let arr = raw["subjects"]?.arrayValue {
            for entry in arr {
                guard let o = entry.objectValue else { continue }
                let name = o["subject"]?.stringValue ?? o["label"]?.stringValue ?? o["name"]?.stringValue ?? ""
                let earned = o["score"]?.doubleValue ?? o["earned"]?.doubleValue ?? 0
                let maxVal = o["maximum"]?.doubleValue ?? o["total"]?.doubleValue ?? o["max_score"]?.doubleValue ?? 0
                if !name.isEmpty && maxVal > 0 {
                    subjects.append(ExamGradingSubject(name: name, earned: earned, maximum: maxVal))
                }
            }
        } else if let obj = raw["subjects"]?.objectValue {
            for key in obj.keys.sorted() {
                guard let o = obj[key]?.objectValue else { continue }
                let earned = o["score"]?.doubleValue ?? o["earned"]?.doubleValue ?? 0
                let maxVal = o["maximum"]?.doubleValue ?? o["total"]?.doubleValue ?? o["max_score"]?.doubleValue ?? 0
                if maxVal > 0 {
                    subjects.append(ExamGradingSubject(name: key, earned: earned, maximum: maxVal))
                }
            }
        }

        var parsedItems: [ExamGradingItem] = []
        var byPos: [Int: ExamGradingItem] = [:]
        if let arr = raw["items"]?.arrayValue {
            for entry in arr {
                guard let o = entry.objectValue, let pos = o["position"]?.intValue else { continue }
                let item = ExamGradingItem(
                    position: pos,
                    questionUuid: o["question_uuid"]?.stringValue ?? "",
                    status: o["status"]?.stringValue ?? "",
                    userAnswer: o["user_answer"]?.stringValue ?? "",
                    reference: o["reference"]?.stringValue ?? "",
                    note: o["note"]?.stringValue ?? "",
                    priority: o["priority"]?.stringValue ?? "",
                    verification: o["verification"]?.stringValue ?? "",
                    earned: o["earned"]?.doubleValue ?? o["score"]?.doubleValue,
                    maximum: o["maximum"]?.doubleValue ?? o["max_score"]?.doubleValue ?? o["total"]?.doubleValue
                )
                parsedItems.append(item)
                byPos[pos] = item
            }
        }

        return ExamGradingReport(
            title: title,
            examDate: examDate,
            score: score,
            maximum: maximum,
            actualDurationSeconds: duration,
            summary: summary,
            strategy: strategy,
            conflicts: conflicts,
            weaknesses: weaknesses,
            subjects: subjects,
            items: parsedItems.sorted { $0.position < $1.position },
            itemsByPosition: byPos
        )
    }
}

public struct ExamPaperQuestionPayload: Codable {
    public let uuid: String
    public let displayLabel: String?
    public let sourceLabel: String?
    public let document: String?
    public let topic: String?
    public let questionType: String?
    public let promptText: String?
    public let latexText: String?
    public let contentMode: String?
    public let isFavorite: Bool?
    public let stateVersion: Int?
    public let masteryState: String?
    public let questionAssets: [QuestionAssetRef]?
    public let answerAssets: [QuestionAssetRef]?
    public let answerMarkdown: String?

    enum CodingKeys: String, CodingKey {
        case uuid, document, topic
        case displayLabel = "display_label"
        case sourceLabel = "source_label"
        case questionType = "question_type"
        case promptText = "prompt_text"
        case latexText = "latex_text"
        case contentMode = "content_mode"
        case isFavorite = "is_favorite"
        case stateVersion = "state_version"
        case masteryState = "mastery_state"
        case questionAssets = "question_assets"
        case answerAssets = "answer_assets"
        case answerMarkdown = "answer_markdown"
    }
}

public struct ExamPaperItemPayload: Codable, Identifiable {
    public var id: Int { position }
    public let position: Int
    public let questionUuid: String?
    public let question: ExamPaperQuestionPayload?
    public let label: String?
    public let document: String?
    public let topic: String?
    public let score: Double?
    public let selfScore: Double?
    public let userAnswer: String?
    public let selfNote: String?
    public let result: String?
    public let isFavorite: Bool?
    public let masteryState: String?
    public let questionAssets: [QuestionAssetRef]?
    public let answerAssets: [QuestionAssetRef]?
    public let answerMarkdown: String?

    enum CodingKeys: String, CodingKey {
        case position, question, label, document, topic, score, result
        case questionUuid = "question_uuid"
        case selfScore = "self_score"
        case userAnswer = "user_answer"
        case selfNote = "self_note"
        case isFavorite = "is_favorite"
        case masteryState = "mastery_state"
        case questionAssets = "question_assets"
        case answerAssets = "answer_assets"
        case answerMarkdown = "answer_markdown"
    }

    public var resolvedQuestionUUID: String { question?.uuid ?? questionUuid ?? "" }
    public var resolvedLabel: String {
        let base = question?.displayLabel ?? label ?? "Question \(position)"
        if let src = question?.sourceLabel, !src.isEmpty, src != base {
            return "\(base) · \(src)"
        }
        return base
    }
    public var resolvedDocument: String { question?.document ?? document ?? "" }
    public var resolvedTopic: String { question?.topic ?? topic ?? "" }
    public var resolvedQuestionAssets: [QuestionAssetRef] { question?.questionAssets ?? questionAssets ?? [] }
    public var resolvedAnswerAssets: [QuestionAssetRef] { question?.answerAssets ?? answerAssets ?? [] }
    public var resolvedAnswerMarkdown: String { question?.answerMarkdown ?? answerMarkdown ?? "" }
    public var resolvedPromptText: String { question?.promptText ?? "" }
    public var resolvedMasteryState: String { question?.masteryState ?? masteryState ?? result ?? "unattempted" }

    public func resolvedEarnedScore(gradingItem: ExamGradingItem?) -> Double? {
        gradingItem?.earned ?? selfScore
    }

    public func resolvedMaxScore(gradingItem: ExamGradingItem?) -> Double? {
        gradingItem?.maximum ?? score
    }

    public func resolvedVerdict(gradingItem: ExamGradingItem?) -> ExamGradingVerdict {
        if let gradingItem, gradingItem.verdict != .ungraded {
            return gradingItem.verdict
        }
        if let sc = selfScore, let maxVal = score, maxVal > 0 {
            if sc >= maxVal - 0.001 { return .correct }
            if sc <= 0.001 { return .incorrect }
            return .partial
        }
        switch result {
        case "correct": return .correct
        case "incorrect", "review": return .incorrect
        default: return .ungraded
        }
    }

    public func resolvedBriefComment(gradingItem: ExamGradingItem?) -> String {
        if let note = gradingItem?.note.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            return note
        }
        if let selfNote = selfNote?.trimmingCharacters(in: .whitespacesAndNewlines), !selfNote.isEmpty {
            return selfNote
        }
        return ""
    }
}

public struct LearningShareItem: Codable, Identifiable, Hashable {
    public let id: Int
    public let kind: String
    public let includeNotes: Bool
    public let createdAt: String
    public let expiresAt: String
    public let url: String?

    enum CodingKeys: String, CodingKey {
        case id, kind, url
        case includeNotes = "include_notes"
        case createdAt = "created_at"
        case expiresAt = "expires_at"
    }
}
