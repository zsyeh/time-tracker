import Charts
import PencilKit
import SwiftUI
import UIKit

private struct ActiveExamPaperSheetItem: Identifiable {
    let id: String
}

private struct LightboxImageItem: Identifiable {
    let id = UUID()
    let title: String
    let images: [UIImage]
}

// MARK: - Red Bold Heiti Exam Score Typography & Verdict Styling

private let examRedInkColor = Color(red: 0.78, green: 0.14, blue: 0.14)

private extension ExamGradingVerdict {
    var tintColor: Color {
        switch self {
        case .correct: return Color(red: 0.12, green: 0.58, blue: 0.30)
        case .partial: return Color(red: 0.85, green: 0.52, blue: 0.04)
        case .incorrect: return examRedInkColor
        case .incomplete: return Color(red: 0.65, green: 0.24, blue: 0.24)
        case .ungraded: return .secondary
        }
    }
}

private struct ExamRedBoldScoreText: View {
    let text: String
    var fontSize: CGFloat = 22
    var muted: Bool = false

    private var heitiFont: Font {
        if UIFont(name: "PingFangSC-Semibold", size: fontSize) != nil {
            return .system(size: fontSize, weight: .black, design: .default)
        }
        return .system(size: fontSize, weight: .heavy, design: .default)
    }

    var body: some View {
        Text(text)
            .font(heitiFont)
            .monospacedDigit()
            .foregroundStyle(muted ? examRedInkColor.opacity(0.45) : examRedInkColor)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
    }
}

private struct ExamVerdictBadge: View {
    let verdict: ExamGradingVerdict
    var compact: Bool = false

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: verdict.symbolName)
                .font(.system(size: compact ? 10 : 11, weight: .bold))
            Text(verdict.label)
                .font(.system(size: compact ? 11 : 12, weight: .bold))
        }
        .foregroundStyle(verdict.tintColor)
        .padding(.horizontal, compact ? 6 : 8)
        .padding(.vertical, compact ? 2 : 3)
        .background(verdict.tintColor.opacity(0.13), in: Capsule())
    }
}

// MARK: - Papers History & Blueprint Generator

public struct PapersListView: View {
    public let workspace: LearningWorkspace
    @Bindable public var sessionStore: AppSessionStore

    @State private var papers: [ExamPaperSummary] = []
    @State private var blueprints: [ExamBlueprint] = []
    @State private var showNewSheet: Bool = false
    @State private var isLoading: Bool = false
    @State private var activeExamPaper: ActiveExamPaperSheetItem? = nil

    public init(workspace: LearningWorkspace, sessionStore: AppSessionStore) {
        self.workspace = workspace
        self.sessionStore = sessionStore
    }

    public var body: some View {
        List {
            if papers.isEmpty && isLoading {
                ProgressView("加载专注训练与模拟卷…").frame(maxWidth: .infinity)
            } else if papers.isEmpty {
                ContentUnavailableView("暂无试卷", systemImage: "doc.plaintext", description: Text("点击右上角新建专注训练或模拟卷"))
            } else {
                ForEach(papers) { paper in
                    if paper.status == "completed" {
                        completedPaperRow(paper)
                    } else {
                        inProgressPaperRow(paper)
                    }
                }
            }
        }
        .navigationTitle("专注训练与考试")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showNewSheet = true
                } label: {
                    Label("新建试卷", systemImage: "plus")
                }
            }
        }
        .refreshable { await load() }
        .task(id: workspace) { await load() }
        .sheet(isPresented: $showNewSheet) {
            PaperNewSheet(blueprints: blueprints) { code, includeMastered, excludeReview, cooldown in
                Task { await createPaper(code: code, includeMastered: includeMastered, excludeReview: excludeReview, cooldown: cooldown) }
            }
        }
        .fullScreenCover(item: $activeExamPaper, onDismiss: {
            Task { await load() }
        }) { target in
            PaperExamRunnerView(workspace: workspace, paperUUID: target.id, sessionStore: sessionStore)
        }
    }

    @ViewBuilder
    private func completedPaperRow(_ paper: ExamPaperSummary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            NavigationLink {
                PaperReviewView(workspace: workspace, paperUUID: paper.uuid, sessionStore: sessionStore)
            } label: {
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(paper.displayName)
                            .font(.headline)
                            .foregroundStyle(.primary)
                        HStack(spacing: 8) {
                            Text(paper.hasAnyGradingData ? "已批阅" : "已交卷")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(
                                    (paper.hasAnyGradingData ? Color.green : Color.blue).opacity(0.14),
                                    in: Capsule()
                                )
                                .foregroundStyle(paper.hasAnyGradingData ? .green : .blue)
                            if let count = paper.questionCount {
                                Text("\(count) 题")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if let date = paper.gradingDate, !date.isEmpty {
                                Text(date)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    Spacer()
                    if let fraction = ExamScoreFormatter.fraction(earned: paper.resolvedEarnedScore, maximum: paper.resolvedTotalScore) {
                        ExamRedBoldScoreText(text: fraction, fontSize: 21)
                    }
                }
            }

            HStack(spacing: 10) {
                NavigationLink {
                    PaperReviewView(workspace: workspace, paperUUID: paper.uuid, sessionStore: sessionStore)
                } label: {
                    Label("看批阅与答案", systemImage: "doc.text.magnifyingglass")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button {
                    activeExamPaper = ActiveExamPaperSheetItem(id: paper.uuid)
                } label: {
                    Label("全屏卷面", systemImage: "pencil.and.list.clipboard")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.vertical, 4)
        .swipeActions {
            Button(role: .destructive) {
                Task { await deletePaper(paper.uuid) }
            } label: {
                Label("删除", systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private func inProgressPaperRow(_ paper: ExamPaperSummary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(paper.displayName).font(.headline)
                    HStack(spacing: 8) {
                        Text("进行中")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(0.14), in: Capsule())
                            .foregroundStyle(.orange)
                        if let count = paper.questionCount {
                            Text("\(count) 题").font(.caption).foregroundStyle(.secondary)
                        }
                        if let mins = paper.durationMinutes, mins > 0 {
                            Text("\(mins) 分钟").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer()
                Button {
                    activeExamPaper = ActiveExamPaperSheetItem(id: paper.uuid)
                } label: {
                    Label("继续作答", systemImage: "pencil.and.list.clipboard")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(.vertical, 4)
        .swipeActions {
            Button(role: .destructive) {
                Task { await deletePaper(paper.uuid) }
            } label: {
                Label("删除", systemImage: "trash")
            }
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        if let bpResp = try? await APIClient.shared.request([String: [ExamBlueprint]].self, path: "/api/drill/papers/blueprints/", workspace: workspace) {
            blueprints = bpResp["results"] ?? []
        }
        if let pResp = try? await APIClient.shared.request([String: [ExamPaperSummary]].self, path: "/api/drill/papers/", workspace: workspace) {
            papers = pResp["results"] ?? []
        } else if let direct = try? await APIClient.shared.request([ExamPaperSummary].self, path: "/api/drill/papers/", workspace: workspace) {
            papers = direct
        }
    }

    private func createPaper(code: String, includeMastered: Bool, excludeReview: Bool, cooldown: Int) async {
        _ = try? await APIClient.shared.request(
            ExamPaperSummary.self,
            method: "POST",
            path: "/api/drill/papers/",
            workspace: workspace,
            jsonBody: [
                "blueprint": code,
                "include_mastered": includeMastered,
                "exclude_review": excludeReview,
                "cooldown_days": cooldown,
            ]
        )
        await load()
    }

    private func deletePaper(_ uuid: String) async {
        _ = try? await APIClient.shared.requestEmpty(method: "DELETE", path: "/api/drill/papers/\(uuid)/", workspace: workspace)
        papers.removeAll { $0.uuid == uuid }
    }
}

private struct PaperNewSheet: View {
    let blueprints: [ExamBlueprint]
    let onCreate: (String, Bool, Bool, Int) -> Void

    @State private var selectedCode: String = ""
    @State private var includeMastered: Bool = false
    @State private var excludeReview: Bool = false
    @State private var cooldownDays: Int = 3
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("选择组卷蓝图") {
                    Picker("模板", selection: $selectedCode) {
                        ForEach(blueprints) { bp in
                            Text("\(bp.title) (\(bp.questionCount)题 · \(bp.durationMinutes)m)").tag(bp.code)
                        }
                    }
                }
                Section("选题规则") {
                    Toggle("允许包含已掌握题目", isOn: $includeMastered)
                    Toggle("排除当前待复习题目", isOn: $excludeReview)
                    Picker("重复冷却天数", selection: $cooldownDays) {
                        ForEach([0, 1, 3, 7, 14], id: \.self) { d in Text("\(d) 天").tag(d) }
                    }
                }
            }
            .navigationTitle("新建专注训练 / 模拟卷")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("生成") {
                        let code = selectedCode.isEmpty ? (blueprints.first?.code ?? "") : selectedCode
                        if !code.isEmpty { onCreate(code, includeMastered, excludeReview, cooldownDays) }
                        dismiss()
                    }
                    .disabled(blueprints.isEmpty)
                }
            }
            .onAppear { selectedCode = blueprints.first?.code ?? "" }
        }
    }
}

// MARK: - Paper Exam Runner (Decluttered Fullscreen Canvas + Answer Lock + Live Countdown + Async Handwriting Sync)

public struct PaperExamRunnerView: View {
    public let workspace: LearningWorkspace
    public let paperUUID: String
    @Bindable public var sessionStore: AppSessionStore

    @State private var paper: ExamPaperSummary?
    @State private var selectedPos: Int = 1
    @State private var itemImages: [UIImage] = []
    @State private var answerImages: [UIImage] = []
    @State private var isLoadingItem: Bool = false
    @State private var isLoadingAnswerImages: Bool = false
    @State private var itemLoadError: String?
    @State private var loadError: String?
    @State private var itemLoadGeneration: Int = 0
    @State private var localFallbackStartedAt: Date? = nil
    @State private var didFlushOnExit: Bool = false

    // Apple Pencil overlay state (auto-synced to VPS via PencilDraftStore -> HandwritingSyncManager)
    @State private var pencilController = PencilToolController()
    @State private var overlayDrawing = PKDrawing()
    @State private var overlayDrawingRevision: Int = 0
    @State private var overlaySaveTask: Task<Void, Never>?

    // Optional text answer draft & mastery/favorite overrides
    @State private var userAnswerDraft: String = ""
    @State private var savedAnswerDraft: String = ""
    @State private var autoSaveTask: Task<Void, Never>?
    @State private var masteryOverrides: [Int: String] = [:]
    @State private var favoriteOverrides: [Int: Bool] = [:]
    @State private var showAnswer: Bool = false

    // Sheets & Alerts
    @State private var showExamNavigatorSheet: Bool = false
    @State private var showSinglePageReviewSheet: Bool = false
    @State private var showPreviewSheet: Bool = false
    @State private var showEndExamConfirm: Bool = false
    @State private var exportedPDFURL: URL?
    @State private var statusMessage: String?
    @State private var toastClearTask: Task<Void, Never>?

    @Environment(\.dismiss) private var dismiss

    public init(workspace: LearningWorkspace, paperUUID: String, sessionStore: AppSessionStore) {
        self.workspace = workspace
        self.paperUUID = paperUUID
        self.sessionStore = sessionStore
    }

    private var draftScope: String {
        "\(APIClient.shared.cacheScopePrefix)|\(workspace.rawValue)|paper_\(paperUUID)"
    }

    private var orderedItems: [ExamPaperItemPayload] {
        (paper?.items ?? []).sorted { $0.position < $1.position }
    }

    private var currentItem: ExamPaperItemPayload? {
        orderedItems.first(where: { $0.position == selectedPos }) ?? orderedItems.first
    }

    private var currentGradingItem: ExamGradingItem? {
        guard let item = currentItem else { return nil }
        return paper?.parsedGrading?.itemsByPosition[item.position]
    }

    private var isCompleted: Bool { paper?.status == "completed" }

    private var currentIndex: Int? {
        guard let item = currentItem else { return nil }
        return orderedItems.firstIndex(where: { $0.position == item.position })
    }

    private var currentFavorite: Bool {
        guard let item = currentItem else { return false }
        return favoriteOverrides[item.position] ?? (item.question?.isFavorite ?? item.isFavorite ?? false)
    }

    private var currentDetail: QuestionDetail? {
        guard let item = currentItem else { return nil }
        return QuestionDetail.fromExamItem(
            item,
            masteryOverride: masteryOverrides[item.position],
            favoriteOverride: favoriteOverrides[item.position]
        )
    }

    private var currentBannerText: String? {
        guard let item = currentItem else { return paper?.displayName }
        let total = orderedItems.count
        let scoreStr = item.score.map { " · \(ExamScoreFormatter.format($0))分" } ?? ""
        return "第 \(item.position)/\(total) 题\(scoreStr)"
    }

    @ViewBuilder
    private var currentExamScoreBadge: some View {
        if isCompleted, let item = currentItem {
            let verdict = item.resolvedVerdict(gradingItem: currentGradingItem)
            let earned = item.resolvedEarnedScore(gradingItem: currentGradingItem)
            let maxVal = item.resolvedMaxScore(gradingItem: currentGradingItem)
            HStack(spacing: 5) {
                if verdict != .ungraded {
                    ExamVerdictBadge(verdict: verdict, compact: true)
                }
                if let frac = ExamScoreFormatter.fraction(earned: earned, maximum: maxVal), earned != nil {
                    ExamRedBoldScoreText(text: frac, fontSize: 15)
                }
            }
        }
    }

    @ViewBuilder
    private var currentAnswerHeaderBanner: some View {
        if isCompleted, let item = currentItem {
            let gItem = currentGradingItem
            let verdict = item.resolvedVerdict(gradingItem: gItem)
            let earned = item.resolvedEarnedScore(gradingItem: gItem)
            let maxVal = item.resolvedMaxScore(gradingItem: gItem)
            let brief = item.resolvedBriefComment(gradingItem: gItem)
            let userAns = (gItem?.userAnswer.isEmpty == false ? gItem?.userAnswer : item.userAnswer)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let refAns = gItem?.reference.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

            if verdict != .ungraded || !brief.isEmpty || !userAns.isEmpty || !refAns.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        ExamVerdictBadge(verdict: verdict)
                        if !userAns.isEmpty {
                            Text("我答：\(userAns)").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        }
                        if !refAns.isEmpty {
                            Text("参考：\(refAns)").font(.caption.weight(.semibold)).foregroundStyle(.primary)
                        }
                        Spacer()
                        if let frac = ExamScoreFormatter.fraction(earned: earned, maximum: maxVal) {
                            ExamRedBoldScoreText(text: frac, fontSize: 20, muted: earned == nil)
                        }
                    }
                    if !brief.isEmpty {
                        RichGradingTextView(text: brief, fontSize: 13.5)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(verdict.tintColor.opacity(0.06))
            }
        }
    }

    @ViewBuilder
    private var examTopBarActions: some View {
        HStack(spacing: 5) {
            if isCompleted {
                Button {
                    showSinglePageReviewSheet = true
                } label: {
                    Label("单页批阅", systemImage: "list.bullet.rectangle")
                        .font(.caption2.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
            } else {
                Button("交卷") {
                    showEndExamConfirm = true
                }
                .font(.caption2.weight(.bold))
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.mini)
            }
        }
    }

    public var body: some View {
        Group {
            if paper != nil {
                FullscreenQuestionReaderView(
                    workspace: workspace,
                    detail: currentDetail,
                    questionImages: itemImages,
                    answerImages: answerImages,
                    isLoadingQuestion: isLoadingItem,
                    questionLoadError: itemLoadError,
                    onRetryLoadQuestion: { Task { await syncSelectedItem() } },
                    isLoadingAnswerImages: isLoadingAnswerImages,
                    isAnswerLocked: !isCompleted,
                    isExamMode: true,
                    overlayDrawing: $overlayDrawing,
                    drawingRevision: overlayDrawingRevision,
                    pencilController: pencilController,
                    timerEngine: nil,
                    customTimerBadge: AnyView(
                        ExamCountdownBadge(
                            startedAt: paper?.startedAt,
                            completedAt: paper?.completedAt,
                            durationMinutes: paper?.durationMinutes ?? 180,
                            isCompleted: isCompleted,
                            fallbackStart: localFallbackStartedAt
                        )
                    ),
                    examScoreBadge: isCompleted ? AnyView(currentExamScoreBadge) : nil,
                    examTopBarTrailing: AnyView(examTopBarActions),
                    answerHeaderBanner: isCompleted ? AnyView(currentAnswerHeaderBanner) : nil,
                    onTitleTap: { showExamNavigatorSheet = true },
                    onDismissRequested: {
                        flushBeforeExit()
                        dismiss()
                    },
                    showAnswer: $showAnswer,
                    isFavorite: currentFavorite,
                    specialPracticeBanner: currentBannerText,
                    toastMessage: statusMessage,
                    canGoPrevious: (currentIndex ?? 0) > 0,
                    canGoNext: (currentIndex ?? orderedItems.count) < orderedItems.count - 1,
                    onOverlayChanged: { scheduleOverlaySave($0) },
                    onAction: { handleFullscreenAction($0) }
                )
            } else if let loadError {
                VStack(spacing: 14) {
                    ContentUnavailableView("试卷加载失败", systemImage: "exclamationmark.triangle", description: Text(loadError))
                    HStack(spacing: 12) {
                        Button("重试") { Task { await loadPaper() } }
                            .buttonStyle(.borderedProminent)
                        Button("返回") { dismiss() }
                            .buttonStyle(.bordered)
                    }
                }
                .padding()
            } else {
                VStack(spacing: 14) {
                    ProgressView("加载试卷…")
                    Button("取消") { dismiss() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(uiColor: .systemBackground))
            }
        }
        .alert("确定结束考试并解锁答案？", isPresented: $showEndExamConfirm) {
            Button("取消", role: .cancel) {}
            Button("确认交卷", role: .destructive) { Task { await completePaper() } }
        }
        .sheet(isPresented: $showExamNavigatorSheet) {
            examNavigatorSheet
        }
        .sheet(isPresented: $showSinglePageReviewSheet, onDismiss: {
            Task { await loadPaper() }
        }) {
            NavigationStack {
                PaperReviewView(workspace: workspace, paperUUID: paperUUID, sessionStore: sessionStore)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("返回卷面") { showSinglePageReviewSheet = false }
                        }
                    }
            }
        }
        .sheet(isPresented: $showPreviewSheet) {
            NavigationStack {
                CollectionPreviewView(
                    workspace: workspace,
                    source: "paper",
                    extraParams: [URLQueryItem(name: "paper", value: paperUUID)],
                    sessionStore: sessionStore,
                    showCloseButton: true,
                    locateUUID: currentItem?.resolvedQuestionUUID,
                    onSelectQuestion: { uuid in
                        showPreviewSheet = false
                        if let found = orderedItems.first(where: { $0.resolvedQuestionUUID == uuid }) {
                            switchPosition(to: found.position)
                        }
                    }
                )
            }
        }
        .sheet(isPresented: Binding(get: { exportedPDFURL != nil }, set: { if !$0 { exportedPDFURL = nil } })) {
            if let url = exportedPDFURL { ShareLinkSheet(activityItems: [url]) }
        }
        .task { await loadPaper() }
        .onChange(of: selectedPos) { _, _ in Task { await syncSelectedItem() } }
        .onChange(of: showAnswer) { _, isShowing in
            if isShowing && isCompleted, let item = currentItem, answerImages.isEmpty {
                Task { await loadAnswerImages(for: item) }
            }
        }
        .onDisappear {
            flushBeforeExit()
        }
    }

    @ViewBuilder
    private var examNavigatorSheet: some View {
        let gradingMap = paper?.parsedGrading?.itemsByPosition ?? [:]
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let p = paper {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.displayName).font(.headline)
                                Text("共 \(orderedItems.count) 题 · \(isCompleted ? "已交卷" : "考试进行中（答案已锁定）")")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if isCompleted, let frac = ExamScoreFormatter.fraction(earned: p.resolvedEarnedScore, maximum: p.resolvedTotalScore) {
                                ExamRedBoldScoreText(text: frac, fontSize: 22)
                            } else {
                                ExamCountdownBadge(
                                    startedAt: p.startedAt,
                                    completedAt: p.completedAt,
                                    durationMinutes: p.durationMinutes ?? 180,
                                    isCompleted: isCompleted,
                                    fallbackStart: localFallbackStartedAt
                                )
                            }
                        }
                    }

                    // Question number grid (color-coded by verdict when completed & graded)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 56), spacing: 8)], spacing: 8) {
                        ForEach(orderedItems) { item in
                            let gItem = gradingMap[item.position]
                            let verdict = item.resolvedVerdict(gradingItem: gItem)
                            let hasAnswer = item.position == selectedPos
                                ? !userAnswerDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                : (item.userAnswer?.isEmpty == false)
                            let tileTint: Color = {
                                if item.position == selectedPos { return .accentColor }
                                if isCompleted && verdict != .ungraded { return verdict.tintColor }
                                return hasAnswer ? .green : .secondary.opacity(0.35)
                            }()
                            Button {
                                showExamNavigatorSheet = false
                                switchPosition(to: item.position)
                            } label: {
                                VStack(spacing: 2) {
                                    Text("\(item.position)")
                                        .font(.subheadline.monospacedDigit().weight(.bold))
                                    if isCompleted, let earned = item.resolvedEarnedScore(gradingItem: gItem), let maxVal = item.resolvedMaxScore(gradingItem: gItem) {
                                        Text("\(ExamScoreFormatter.format(earned))/\(ExamScoreFormatter.format(maxVal))")
                                            .font(.system(size: 10, weight: .bold).monospacedDigit())
                                    }
                                }
                                .frame(maxWidth: .infinity, minHeight: 42)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(tileTint)
                        }
                    }

                    if let item = currentItem {
                        Divider()
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("第 \(item.position) 题文字备注 / 答案（可选）")
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                if userAnswerDraft != savedAnswerDraft {
                                    Text("待保存…").font(.caption2).foregroundStyle(.orange)
                                }
                            }
                            TextEditor(text: $userAnswerDraft)
                                .frame(minHeight: 88)
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.25)))
                                .onChange(of: userAnswerDraft) { _, newVal in
                                    guard newVal != savedAnswerDraft else { return }
                                    scheduleAnswerAutoSave(item: item)
                                }
                            HStack {
                                Button("立即保存") { Task { await saveItemAnswer(item) } }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                                Spacer()
                                if !isCompleted {
                                    Button("更换此题") {
                                        showExamNavigatorSheet = false
                                        Task { await replaceItem(item) }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                        }
                    }

                    Divider()

                    VStack(spacing: 10) {
                        if isCompleted {
                            Button {
                                showExamNavigatorSheet = false
                                showSinglePageReviewSheet = true
                            } label: {
                                Label("单页批阅与全部答案", systemImage: "list.bullet.rectangle").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                        }

                        Button {
                            showExamNavigatorSheet = false
                            showPreviewSheet = true
                        } label: {
                            Label("整卷预览", systemImage: "rectangle.grid.1x2").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)

                        HStack(spacing: 10) {
                            Button {
                                showExamNavigatorSheet = false
                                Task { await sharePaperLink() }
                            } label: {
                                Label("分享整卷", systemImage: "link").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)

                            Button {
                                showExamNavigatorSheet = false
                                Task { await exportPDF(kind: "questions") }
                            } label: {
                                Label("试题 PDF", systemImage: "doc.richtext").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)

                            if isCompleted {
                                Button {
                                    showExamNavigatorSheet = false
                                    Task { await exportPDF(kind: "solutions") }
                                } label: {
                                    Label("解析 PDF", systemImage: "doc.text.magnifyingglass").frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                    }
                }
                .padding(16)
            }
            .navigationTitle("试卷导航与工具")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showExamNavigatorSheet = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func showToast(_ message: String) {
        statusMessage = message
        toastClearTask?.cancel()
        toastClearTask = Task {
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            if statusMessage == message {
                statusMessage = nil
            }
        }
    }

    private func handleFullscreenAction(_ action: FullscreenQuickAction) {
        guard let item = currentItem else { return }
        switch action {
        case .previous:
            navigateStep(-1)
        case .next:
            navigateStep(1)
        case .mastered:
            Task { await submitOmittedMastery(item: item, result: "correct") }
        case .review:
            Task { await submitOmittedMastery(item: item, result: "review") }
        case .undo:
            Task { await undoOmittedMastery(item: item) }
        case .toggleFavorite:
            Task { await toggleItemFavorite(item: item, currentFav: currentFavorite) }
        case .copyImage:
            if let img = ImageStitcher.stitchVertically(images: itemImages, scaleMultiplier: CGFloat(sessionStore.copyImageScale)) {
                ImageStitcher.copyToPasteboard(image: img)
                showToast("已复制纯题图到剪贴板")
            } else {
                showToast("暂无可复制的题图")
            }
        case .copyAnnotatedImage:
            Task { await copyAnnotatedCompositeToClipboard() }
        case .exportDraft:
            Task { await exportHandwrittenDraft() }
        }
    }

    private func flushBeforeExit() {
        guard !didFlushOnExit else { return }
        didFlushOnExit = true
        let departingUUID = currentItem?.resolvedQuestionUUID
        let departingDrawing = overlayDrawing
        let scope = draftScope
        flushOverlaySaveImmediately()
        if !isCompleted, let departingUUID, !departingUUID.isEmpty {
            HandwritingSyncManager.shared.enqueueQuestionDeparture(
                scope: scope,
                questionUUID: departingUUID,
                overlayDrawing: departingDrawing
            )
        }
        if let item = currentItem, userAnswerDraft != savedAnswerDraft {
            autoSaveTask?.cancel()
            Task { await saveItemAnswer(item) }
        }
    }

    private func scheduleOverlaySave(_ drawing: PKDrawing) {
        overlaySaveTask?.cancel()
        guard let uuid = currentItem?.resolvedQuestionUUID, !uuid.isEmpty else { return }
        let scope = draftScope
        overlaySaveTask = Task {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            await PencilDraftStore.shared.saveOverlayDrawing(drawing, scope: scope, questionUUID: uuid)
        }
    }

    private func flushOverlaySaveImmediately() {
        overlaySaveTask?.cancel()
        guard let uuid = currentItem?.resolvedQuestionUUID, !uuid.isEmpty else { return }
        let drawing = overlayDrawing
        let scope = draftScope
        Task {
            await PencilDraftStore.shared.saveOverlayDrawing(drawing, scope: scope, questionUUID: uuid)
        }
    }

    private func switchPosition(to newPos: Int) {
        guard newPos != selectedPos else { return }
        let departingUUID = currentItem?.resolvedQuestionUUID
        let departingDrawing = overlayDrawing
        let scope = draftScope
        flushOverlaySaveImmediately()
        if let departingUUID, !departingUUID.isEmpty {
            HandwritingSyncManager.shared.enqueueQuestionDeparture(
                scope: scope,
                questionUUID: departingUUID,
                overlayDrawing: departingDrawing
            )
        }
        if let targetUUID = orderedItems.first(where: { $0.position == newPos })?.resolvedQuestionUUID, !targetUUID.isEmpty {
            HandwritingSyncManager.shared.cancelPendingDelayIfReentered(scope: scope, questionUUID: targetUUID)
        }
        if let item = currentItem, userAnswerDraft != savedAnswerDraft {
            autoSaveTask?.cancel()
            Task { await saveItemAnswer(item) }
        }
        selectedPos = newPos
    }

    private func navigateStep(_ delta: Int) {
        guard let idx = currentIndex else { return }
        let targetIdx = idx + delta
        guard targetIdx >= 0 && targetIdx < orderedItems.count else { return }
        switchPosition(to: orderedItems[targetIdx].position)
    }

    private func loadPaper() async {
        didFlushOnExit = false
        loadError = nil
        do {
            var loaded = try await APIClient.shared.request(
                ExamPaperSummary.self,
                path: "/api/drill/papers/\(paperUUID)/",
                workspace: workspace
            )
            // Ensure exam timer starts immediately on server (with 1 retry + local fallback so timer never freezes).
            if loaded.status != "completed" && loaded.startedAt == nil {
                var startedResp: ExamPaperSummary? = nil
                for attempt in 0..<2 {
                    if let started = try? await APIClient.shared.request(
                        ExamPaperSummary.self,
                        method: "PATCH",
                        path: "/api/drill/papers/\(paperUUID)/",
                        workspace: workspace,
                        jsonBody: ["action": "start"]
                    ) {
                        startedResp = started
                        break
                    }
                    if attempt == 0 {
                        try? await Task.sleep(for: .milliseconds(400))
                    }
                }
                if let startedResp {
                    loaded = startedResp
                } else if localFallbackStartedAt == nil {
                    localFallbackStartedAt = Date()
                }
            }
            paper = loaded
            if loaded.status == "completed",
               let rev = try? await APIClient.shared.request(ExamPaperSummary.self, path: "/api/drill/papers/\(paperUUID)/review/", workspace: workspace) {
                paper = rev
            }
            if let firstPos = paper?.items?.first?.position, paper?.items?.contains(where: { $0.position == selectedPos }) != true {
                selectedPos = firstPos
            }
            await syncSelectedItem()
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func syncSelectedItem() async {
        itemLoadGeneration += 1
        let gen = itemLoadGeneration
        showAnswer = false
        answerImages = []
        itemLoadError = nil

        guard let item = currentItem else { return }
        userAnswerDraft = item.userAnswer ?? ""
        savedAnswerDraft = userAnswerDraft

        let uuid = item.resolvedQuestionUUID
        let scope = draftScope
        HandwritingSyncManager.shared.cancelPendingDelayIfReentered(scope: scope, questionUUID: uuid)
        let loadedDrawing = await PencilDraftStore.shared.loadOverlayDrawing(scope: scope, questionUUID: uuid)
        guard gen == itemLoadGeneration else { return }
        overlayDrawing = loadedDrawing
        overlayDrawingRevision += 1

        isLoadingItem = true
        let assets = item.resolvedQuestionAssets
        let imgs = await MediaDiskCache.shared.loadImagesParallel(assets: assets, workspace: workspace)
        guard gen == itemLoadGeneration else { return }
        itemImages = imgs
        isLoadingItem = false
        if imgs.isEmpty && !assets.isEmpty && item.resolvedPromptText.isEmpty {
            itemLoadError = "题图加载失败，请检查网络后重试"
        }
    }

    private func loadAnswerImages(for item: ExamPaperItemPayload) async {
        guard isCompleted else { return }
        isLoadingAnswerImages = true
        defer { isLoadingAnswerImages = false }
        answerImages = await MediaDiskCache.shared.loadImagesParallel(assets: item.resolvedAnswerAssets, workspace: workspace)
    }

    private func copyAnnotatedCompositeToClipboard() async {
        let images = itemImages
        let drawing = overlayDrawing
        guard !images.isEmpty || !drawing.strokes.isEmpty else {
            showToast("暂无可复制的题图与批注")
            return
        }
        let rendered: UIImage? = await Task.detached(priority: .userInitiated) {
            ImageStitcher.renderHandwrittenDraftImage(
                questionImages: images,
                drawing: drawing,
                includeQuestionImages: true
            )
        }.value
        guard let img = rendered else {
            showToast("批注图渲染失败")
            return
        }
        ImageStitcher.copyToPasteboard(image: img)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        showToast("已复制原题 + 批注图到剪贴板")
    }

    private func exportHandwrittenDraft() async {
        let images = itemImages
        let drawing = overlayDrawing
        guard !drawing.strokes.isEmpty else {
            showToast("当前题目暂无手写笔迹")
            return
        }
        let includeQuestion = pencilController.draftExportIncludeQuestion
        let rendered: UIImage? = await Task.detached(priority: .userInitiated) {
            ImageStitcher.renderHandwrittenDraftImage(
                questionImages: images,
                drawing: drawing,
                includeQuestionImages: includeQuestion
            )
        }.value
        guard let img = rendered else {
            showToast("草稿渲染失败")
            return
        }
        ImageStitcher.copyToPasteboard(image: img)
        showToast("已导出手写草稿到剪贴板")
    }

    private func scheduleAnswerAutoSave(item: ExamPaperItemPayload) {
        autoSaveTask?.cancel()
        autoSaveTask = Task {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            await saveItemAnswer(item)
        }
    }

    private func saveItemAnswer(_ item: ExamPaperItemPayload) async {
        let draftToSave = userAnswerDraft
        _ = try? await OfflineSyncEngine.shared.executeOrEnqueue(
            method: "PATCH",
            path: "/api/drill/papers/\(paperUUID)/items/\(item.position)/",
            workspace: workspace,
            jsonBody: [
                "expected_question_uuid": item.resolvedQuestionUUID,
                "user_answer": draftToSave,
            ],
            summary: "保存试卷第 \(item.position) 题作答"
        )
        savedAnswerDraft = draftToSave
        showToast("第 \(item.position) 题备注已保存")
    }

    private func submitOmittedMastery(item: ExamPaperItemPayload, result: String) async {
        let uuid = item.resolvedQuestionUUID
        guard !uuid.isEmpty else { return }
        let submissionKey = UUID().uuidString
        _ = try? await OfflineSyncEngine.shared.executeOrEnqueue(
            method: "POST",
            path: "/api/drill/questions/\(uuid)/attempts/",
            workspace: workspace,
            jsonBody: [
                "result": result,
                "timing_protocol": 2,
                "timing_key": UUID().uuidString,
                "timing_owner": UUID().uuidString,
                "timing_omit": true,
                "submission_key": submissionKey,
            ],
            summary: result == "correct" ? "卷面标记掌握" : "卷面标记待复习",
            idempotencyKey: submissionKey
        )
        masteryOverrides[item.position] = result == "correct" ? "mastered" : "review"
        showToast(result == "correct" ? "第 \(item.position) 题已标记掌握" : "第 \(item.position) 题已标记待复习")
    }

    private func undoOmittedMastery(item: ExamPaperItemPayload) async {
        let uuid = item.resolvedQuestionUUID
        guard !uuid.isEmpty else { return }
        _ = try? await APIClient.shared.requestEmpty(
            method: "DELETE",
            path: "/api/drill/questions/\(uuid)/attempts/",
            workspace: workspace
        )
        masteryOverrides[item.position] = "unattempted"
        showToast("已撤销第 \(item.position) 题最近一次标记")
    }

    private func toggleItemFavorite(item: ExamPaperItemPayload, currentFav: Bool) async {
        let uuid = item.resolvedQuestionUUID
        guard !uuid.isEmpty else { return }
        let nextFav = !currentFav
        favoriteOverrides[item.position] = nextFav
        _ = try? await OfflineSyncEngine.shared.executeOrEnqueue(
            method: "POST",
            path: "/api/drill/questions/\(uuid)/state/",
            workspace: workspace,
            jsonBody: [
                "is_favorite": nextFav,
                "version": item.question?.stateVersion ?? 0,
            ],
            summary: nextFav ? "收藏卷面题目" : "取消收藏卷面题目"
        )
        showToast(nextFav ? "已收藏第 \(item.position) 题" : "已取消收藏第 \(item.position) 题")
    }

    private func replaceItem(_ item: ExamPaperItemPayload) async {
        flushOverlaySaveImmediately()
        if userAnswerDraft != savedAnswerDraft {
            await saveItemAnswer(item)
        }
        if let updated = try? await APIClient.shared.request(
            ExamPaperSummary.self,
            method: "POST",
            path: "/api/drill/papers/\(paperUUID)/items/\(item.position)/replace/",
            workspace: workspace,
            jsonBody: ["expected_question_uuid": item.resolvedQuestionUUID]
        ) {
            paper = updated
            showToast("已替换第 \(item.position) 题")
            await syncSelectedItem()
        }
    }

    private func completePaper() async {
        overlaySaveTask?.cancel()
        let curUUID = currentItem?.resolvedQuestionUUID
        let curDrawing = overlayDrawing
        let scope = draftScope
        let allQuestionUUIDs = orderedItems.map(\.resolvedQuestionUUID)
        if let curUUID, !curUUID.isEmpty {
            await PencilDraftStore.shared.saveOverlayDrawing(curDrawing, scope: scope, questionUUID: curUUID)
        }
        if let item = currentItem, userAnswerDraft != savedAnswerDraft {
            await saveItemAnswer(item)
        }
        // Immediately flush all non-empty unsynced drawings across the entire exam paper (0s delay).
        Task {
            await HandwritingSyncManager.shared.flushExamPaperNow(
                scope: scope,
                paperUUID: paperUUID,
                questionUUIDs: allQuestionUUIDs,
                currentQuestionUUID: curUUID,
                currentOverlay: curDrawing
            )
        }
        _ = try? await APIClient.shared.request(
            ExamPaperSummary.self,
            method: "PATCH",
            path: "/api/drill/papers/\(paperUUID)/",
            workspace: workspace,
            jsonBody: ["action": "complete"]
        )
        await loadPaper()
        showToast("已交卷，答案已解锁")
    }

    private func sharePaperLink() async {
        if let resp = try? await APIClient.shared.request(
            DrillContentShareResponse.self,
            method: "POST",
            path: "/api/drill/papers/\(paperUUID)/share/",
            workspace: workspace
        ) {
            let canonical = APIClient.shared.canonicalShareURL(rawURL: resp.shareUrl, workspace: workspace)
            UIPasteboard.general.string = canonical
            showToast("已复制整卷域名分享")
        }
    }

    private func exportPDF(kind: String) async {
        if let (data, _) = try? await APIClient.shared.requestRaw(
            method: "GET",
            path: "/api/drill/papers/\(paperUUID)/pdf/\(kind)/",
            workspace: workspace
        ) {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("paper-\(paperUUID.prefix(8))-\(kind).pdf")
            try? data.write(to: url, options: .atomic)
            exportedPDFURL = url
        }
    }
}

/// Isolated 1-second exam countdown (or count-up when untimed) timer so ticks never re-render the canvas.
private struct ExamCountdownBadge: View {
    let startedAt: String?
    let completedAt: String?
    let durationMinutes: Int
    let isCompleted: Bool
    let fallbackStart: Date?

    private static func formatHMS(_ totalSeconds: Int) -> String {
        let absSec = max(0, totalSeconds)
        let h = absSec / 3600
        let m = (absSec % 3600) / 60
        let s = absSec % 60
        return String(format: "%d:%02d:%02d", h, m, s)
    }

    var body: some View {
        if isCompleted {
            if let s = startedAt.flatMap(ISO8601DateParser.parse),
               let e = completedAt.flatMap(ISO8601DateParser.parse) {
                let elapsed = max(0, Int(e.timeIntervalSince(s)))
                Label("已交卷 \(Self.formatHMS(elapsed))", systemImage: "checkmark.seal.fill")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.green)
            } else {
                Label("已交卷", systemImage: "checkmark.seal.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)
            }
        } else if let startDate = startedAt.flatMap(ISO8601DateParser.parse) ?? fallbackStart {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                let elapsed = max(0, Int(ctx.date.timeIntervalSince(startDate)))
                if durationMinutes <= 0 {
                    Label(Self.formatHMS(elapsed), systemImage: "stopwatch")
                        .font(.caption.monospacedDigit().weight(.bold))
                        .foregroundStyle(.primary)
                } else {
                    let totalSec = durationMinutes * 60
                    let remaining = totalSec - elapsed
                    let isOver = remaining < 0
                    let formatted = (isOver ? "超时 +" : "") + Self.formatHMS(abs(remaining))
                    Label(formatted, systemImage: isOver ? "exclamationmark.clock.fill" : "timer")
                        .font(.caption.monospacedDigit().weight(.bold))
                        .foregroundStyle(isOver ? .red : (remaining < 600 ? .orange : .primary))
                }
            }
        } else {
            Label(durationMinutes > 0 ? "\(durationMinutes)m" : "计时中", systemImage: "timer")
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Single-Page Exam Review (Top-to-Bottom Scroll · Right-Aligned Red Bold Scores · Visible Question & AI Brief)

private enum ExamReviewFilter: String, CaseIterable, Identifiable {
    case all
    case wrongOrPartial
    case correct

    var id: String { rawValue }
}

public struct PaperReviewView: View {
    public let workspace: LearningWorkspace
    public let paperUUID: String
    @Bindable public var sessionStore: AppSessionStore

    @State private var paper: ExamPaperSummary?
    @State private var loadError: String?
    @State private var filter: ExamReviewFilter = .all
    @State private var expandAllAnswers: Bool = false
    @State private var expandedAnswerPositions: Set<Int> = []
    @State private var favoriteOverrides: [Int: Bool] = [:]
    @State private var editingItem: ExamPaperItemPayload? = nil
    @State private var showOverviewSheet: Bool = false
    @State private var showJumpSheet: Bool = false
    @State private var showFullscreenRunner: Bool = false
    @State private var lightboxItem: LightboxImageItem? = nil
    @State private var toastMessage: String? = nil
    @State private var toastTask: Task<Void, Never>? = nil

    public init(workspace: LearningWorkspace, paperUUID: String, sessionStore: AppSessionStore) {
        self.workspace = workspace
        self.paperUUID = paperUUID
        self.sessionStore = sessionStore
    }

    private var orderedItems: [ExamPaperItemPayload] {
        (paper?.items ?? []).sorted { $0.position < $1.position }
    }

    private var gradingReport: ExamGradingReport? {
        paper?.parsedGrading
    }

    private func verdict(for item: ExamPaperItemPayload) -> ExamGradingVerdict {
        item.resolvedVerdict(gradingItem: gradingReport?.itemsByPosition[item.position])
    }

    private var verdictCounts: (correct: Int, partial: Int, incorrect: Int, ungraded: Int) {
        var c = 0, p = 0, w = 0, u = 0
        for item in orderedItems {
            switch verdict(for: item) {
            case .correct: c += 1
            case .partial: p += 1
            case .incorrect, .incomplete: w += 1
            case .ungraded: u += 1
            }
        }
        return (c, p, w, u)
    }

    private var filteredItems: [ExamPaperItemPayload] {
        switch filter {
        case .all:
            return orderedItems
        case .wrongOrPartial:
            return orderedItems.filter { verdict(for: $0).needsAttention }
        case .correct:
            return orderedItems.filter { verdict(for: $0) == .correct }
        }
    }

    public var body: some View {
        ScrollViewReader { proxy in
            ZStack(alignment: .bottom) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if let p = paper {
                            compactScoreHeader(p)
                            compactFilterBar()

                            if filteredItems.isEmpty {
                                ContentUnavailableView(
                                    "该筛选下暂无题目",
                                    systemImage: "checkmark.circle",
                                    description: Text("可切换回「全部」浏览整份试卷")
                                )
                                .padding(.top, 24)
                            } else {
                                ForEach(filteredItems) { item in
                                    let gItem = gradingReport?.itemsByPosition[item.position]
                                    let isFav = favoriteOverrides[item.position] ?? (item.question?.isFavorite ?? item.isFavorite ?? false)
                                    let isAnswerExpanded = expandAllAnswers || expandedAnswerPositions.contains(item.position)

                                    SinglePageExamQuestionRow(
                                        item: item,
                                        gradingItem: gItem,
                                        workspace: workspace,
                                        paperUUID: paperUUID,
                                        sessionStore: sessionStore,
                                        isFavorite: isFav,
                                        isAnswerExpanded: isAnswerExpanded,
                                        onToggleAnswer: {
                                            withAnimation(.easeInOut(duration: 0.2)) {
                                                if expandAllAnswers {
                                                    // Detach from global expand-all while keeping others open
                                                    expandedAnswerPositions = Set(orderedItems.map(\.position))
                                                    expandAllAnswers = false
                                                    expandedAnswerPositions.remove(item.position)
                                                } else if expandedAnswerPositions.contains(item.position) {
                                                    expandedAnswerPositions.remove(item.position)
                                                } else {
                                                    expandedAnswerPositions.insert(item.position)
                                                }
                                            }
                                        },
                                        onToggleFavorite: {
                                            Task { await toggleFavorite(item, currentFav: isFav) }
                                        },
                                        onQuickSelfScore: { score in
                                            Task { await saveSelfScore(item: item, score: score, note: item.selfNote ?? "") }
                                        },
                                        onEditTap: {
                                            editingItem = item
                                        },
                                        onZoomImages: { title, imgs in
                                            guard !imgs.isEmpty else { return }
                                            lightboxItem = LightboxImageItem(title: title, images: imgs)
                                        }
                                    )
                                    .id(item.position)
                                }
                            }
                        } else if let loadError {
                            VStack(spacing: 12) {
                                ContentUnavailableView("加载批阅失败", systemImage: "exclamationmark.triangle", description: Text(loadError))
                                Button("重试") { Task { await loadReview() } }
                                    .buttonStyle(.borderedProminent)
                            }
                            .padding(.top, 40)
                        } else {
                            ProgressView("加载试卷与批阅…")
                                .frame(maxWidth: .infinity)
                                .padding(.top, 60)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                }
                .background(Color(uiColor: .systemGroupedBackground))
                .refreshable { await loadReview() }

                if let toastMessage, !toastMessage.isEmpty {
                    Text(toastMessage)
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(.ultraThinMaterial, in: Capsule())
                        .shadow(radius: 6)
                        .padding(.bottom, 16)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .navigationTitle(paper?.displayName ?? "批阅与答案")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if gradingReport != nil {
                        Button {
                            showOverviewSheet = true
                        } label: {
                            Label("总评", systemImage: "chart.bar.doc.horizontal")
                        }
                    }
                    if !orderedItems.isEmpty {
                        Button {
                            showJumpSheet = true
                        } label: {
                            Label("题号", systemImage: "square.grid.2x2")
                        }
                    }
                }
            }
            .sheet(isPresented: $showOverviewSheet) {
                if let p = paper, let report = gradingReport {
                    PaperOverviewReportSheet(paper: p, report: report)
                }
            }
            .sheet(isPresented: $showJumpSheet) {
                if let p = paper {
                    ExamQuestionJumpSheet(
                        paper: p,
                        items: orderedItems,
                        gradingMap: gradingReport?.itemsByPosition ?? [:]
                    ) { pos in
                        showJumpSheet = false
                        if filter != .all && !filteredItems.contains(where: { $0.position == pos }) {
                            filter = .all
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                            withAnimation(.easeInOut(duration: 0.25)) {
                                proxy.scrollTo(pos, anchor: .top)
                            }
                        }
                    }
                }
            }
            .sheet(item: $editingItem) { item in
                ExamItemGradingEditSheet(
                    paperUUID: paperUUID,
                    workspace: workspace,
                    item: item,
                    gradingItem: gradingReport?.itemsByPosition[item.position]
                ) { msg in
                    showToast(msg)
                    Task { await loadReview() }
                }
            }
            .fullScreenCover(isPresented: $showFullscreenRunner, onDismiss: {
                Task { await loadReview() }
            }) {
                PaperExamRunnerView(workspace: workspace, paperUUID: paperUUID, sessionStore: sessionStore)
            }
            .fullScreenCover(item: $lightboxItem) { target in
                ZoomableImageLightboxSheet(title: target.title, images: target.images)
            }
            .task { await loadReview() }
        }
    }

    @ViewBuilder
    private func compactScoreHeader(_ p: ExamPaperSummary) -> some View {
        let counts = verdictCounts
        let scoreStr = ExamScoreFormatter.fraction(earned: p.resolvedEarnedScore, maximum: p.resolvedTotalScore)
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 10) {
                    if counts.correct > 0 {
                        Label("\(counts.correct)", systemImage: "checkmark.circle.fill")
                            .font(.subheadline.weight(.bold).monospacedDigit())
                            .foregroundStyle(ExamGradingVerdict.correct.tintColor)
                    }
                    if counts.partial > 0 {
                        Label("\(counts.partial)", systemImage: "circle.lefthalf.filled")
                            .font(.subheadline.weight(.bold).monospacedDigit())
                            .foregroundStyle(ExamGradingVerdict.partial.tintColor)
                    }
                    if counts.incorrect > 0 {
                        Label("\(counts.incorrect)", systemImage: "xmark.circle.fill")
                            .font(.subheadline.weight(.bold).monospacedDigit())
                            .foregroundStyle(ExamGradingVerdict.incorrect.tintColor)
                    }
                    if counts.ungraded > 0 {
                        Text("未评 \(counts.ungraded)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }

                HStack(spacing: 8) {
                    Text("共 \(orderedItems.count) 题")
                    if let sec = gradingReport?.actualDurationSeconds, sec > 0 {
                        Text("· 用时 \(Int((Double(sec) / 60.0).rounded())) 分钟")
                    }
                    if let date = gradingReport?.examDate, !date.isEmpty {
                        Text("· \(date)")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            if let scoreStr {
                VStack(alignment: .trailing, spacing: 1) {
                    ExamRedBoldScoreText(text: scoreStr, fontSize: 28, muted: p.resolvedEarnedScore == nil)
                    if let earned = p.resolvedEarnedScore, let total = p.resolvedTotalScore, total > 0 {
                        Text(String(format: "%.0f%%", earned / total * 100))
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private func compactFilterBar() -> some View {
        let counts = verdictCounts
        let attentionCount = counts.partial + counts.incorrect
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterPill(title: "全部 \(orderedItems.count)", target: .all)
                if attentionCount > 0 {
                    filterPill(title: "错题/未满 \(attentionCount)", target: .wrongOrPartial, accent: examRedInkColor)
                }
                if counts.correct > 0 {
                    filterPill(title: "已对 \(counts.correct)", target: .correct, accent: ExamGradingVerdict.correct.tintColor)
                }

                Divider().frame(height: 18)

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        expandAllAnswers.toggle()
                        if !expandAllAnswers {
                            expandedAnswerPositions.removeAll()
                        }
                    }
                } label: {
                    Label(expandAllAnswers ? "收起全部标答" : "展开全部标答", systemImage: expandAllAnswers ? "eye.slash" : "eye")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    showFullscreenRunner = true
                } label: {
                    Label("全屏卷面", systemImage: "pencil.tip.crop.circle")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    @ViewBuilder
    private func filterPill(title: String, target: ExamReviewFilter, accent: Color = .accentColor) -> some View {
        let active = filter == target
        Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                filter = target
            }
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(active ? .white : .primary)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(
                    active ? AnyShapeStyle(accent) : AnyShapeStyle(Color(uiColor: .secondarySystemGroupedBackground)),
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
    }

    private func showToast(_ message: String) {
        withAnimation { toastMessage = message }
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            withAnimation {
                if toastMessage == message { toastMessage = nil }
            }
        }
    }

    private func loadReview() async {
        loadError = nil
        do {
            let loaded = try await APIClient.shared.request(
                ExamPaperSummary.self,
                path: "/api/drill/papers/\(paperUUID)/review/",
                workspace: workspace
            )
            paper = loaded
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func toggleFavorite(_ item: ExamPaperItemPayload, currentFav: Bool) async {
        let uuid = item.resolvedQuestionUUID
        guard !uuid.isEmpty else { return }
        let nextFav = !currentFav
        favoriteOverrides[item.position] = nextFav
        _ = try? await OfflineSyncEngine.shared.executeOrEnqueue(
            method: "POST",
            path: "/api/drill/questions/\(uuid)/state/",
            workspace: workspace,
            jsonBody: [
                "is_favorite": nextFav,
                "version": item.question?.stateVersion ?? 0,
            ],
            summary: nextFav ? "收藏试卷第 \(item.position) 题" : "取消收藏试卷第 \(item.position) 题"
        )
        showToast(nextFav ? "已收藏第 \(item.position) 题" : "已取消收藏第 \(item.position) 题")
    }

    private func saveSelfScore(item: ExamPaperItemPayload, score: Double, note: String) async {
        // Exact Web parity: NEVER send `result` from self-evaluation!
        _ = try? await OfflineSyncEngine.shared.executeOrEnqueue(
            method: "PATCH",
            path: "/api/drill/papers/\(paperUUID)/items/\(item.position)/",
            workspace: workspace,
            jsonBody: [
                "expected_question_uuid": item.resolvedQuestionUUID,
                "self_score": score,
                "self_note": note,
            ],
            summary: "保存自评分 Q\(item.position)"
        )
        showToast("第 \(item.position) 题自评 \(ExamScoreFormatter.format(score)) 分已保存")
        await loadReview()
    }
}

// MARK: - Single-Page Question Row Card (Outside: Original Question + AI Brief + Right Red Bold Score)

private struct SinglePageExamQuestionRow: View {
    let item: ExamPaperItemPayload
    let gradingItem: ExamGradingItem?
    let workspace: LearningWorkspace
    let paperUUID: String
    @Bindable var sessionStore: AppSessionStore
    let isFavorite: Bool
    let isAnswerExpanded: Bool
    let onToggleAnswer: () -> Void
    let onToggleFavorite: () -> Void
    let onQuickSelfScore: (Double) -> Void
    let onEditTap: () -> Void
    let onZoomImages: (String, [UIImage]) -> Void

    @State private var questionImages: [UIImage] = []
    @State private var answerImages: [UIImage] = []
    @State private var isLoadingQ: Bool = false
    @State private var isLoadingA: Bool = false
    @Environment(\.colorScheme) private var colorScheme

    private var verdict: ExamGradingVerdict {
        item.resolvedVerdict(gradingItem: gradingItem)
    }

    private var earnedScore: Double? {
        item.resolvedEarnedScore(gradingItem: gradingItem)
    }

    private var maxScore: Double? {
        item.resolvedMaxScore(gradingItem: gradingItem)
    }

    private var scoreLabelText: String {
        ExamScoreFormatter.fraction(earned: earnedScore, maximum: maxScore) ?? "-"
    }

    private var userAnswerText: String {
        let g = gradingItem?.userAnswer.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !g.isEmpty { return g }
        return item.userAnswer?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private var referenceText: String {
        gradingItem?.reference.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private var briefCommentText: String {
        item.resolvedBriefComment(gradingItem: gradingItem)
    }

    private var verificationText: String {
        gradingItem?.verification.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private var priorityText: String {
        gradingItem?.priority.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private var questionPlaceholderAspectRatio: CGFloat {
        guard let first = item.resolvedQuestionAssets.first,
              let w = first.width, let h = first.height,
              w > 0, h > 0 else {
            return 2.4
        }
        return max(0.6, min(6.0, CGFloat(w) / CGFloat(h)))
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            // Left color stripe immediately distinguishes correct / partial / wrong while scrolling
            RoundedRectangle(cornerRadius: 2)
                .fill(verdict.tintColor)
                .frame(width: 4)
                .padding(.vertical, 8)

            VStack(alignment: .leading, spacing: 10) {
                // 1. Header Row: Question # + Verdict Badge on Left · Red Bold Heiti Score on Right
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text("第 \(item.position) 题")
                                .font(.headline.weight(.bold))
                            ExamVerdictBadge(verdict: verdict)
                            if !priorityText.isEmpty {
                                Text(priorityText)
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.purple.opacity(0.14), in: Capsule())
                                    .foregroundStyle(.purple)
                            }
                        }

                        let metaLine = [item.resolvedDocument, item.resolvedTopic]
                            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                            .filter { !$0.isEmpty }
                            .joined(separator: " · ")
                        if !metaLine.isEmpty {
                            Text(metaLine)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 8)

                    // Red Bold Heiti Score right-aligned on every question row (tap to edit/self-score)
                    Button(action: onEditTap) {
                        ExamRedBoldScoreText(
                            text: scoreLabelText,
                            fontSize: 23,
                            muted: earnedScore == nil
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("第 \(item.position) 题得分 \(scoreLabelText)")
                }

                // 2. Original Question Directly Visible Outside
                if !item.resolvedQuestionAssets.isEmpty {
                    if !questionImages.isEmpty {
                        VStack(spacing: 6) {
                            ForEach(Array(questionImages.enumerated()), id: \.offset) { _, img in
                                Image(uiImage: img)
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(maxWidth: .infinity)
                                    .background(Color.white)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.6)
                                    )
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            onZoomImages("第 \(item.position) 题 · 原题", questionImages)
                        }
                    } else {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color(uiColor: .tertiarySystemGroupedBackground))
                                .aspectRatio(questionPlaceholderAspectRatio, contentMode: .fit)
                                .frame(maxHeight: 220)
                            if isLoadingQ {
                                ProgressView()
                            } else {
                                Button("重新加载原题") {
                                    Task { await loadQuestionImages() }
                                }
                                .font(.caption)
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }
                } else if !item.resolvedPromptText.isEmpty {
                    RichGradingTextView(text: item.resolvedPromptText, fontSize: 15)
                }

                // 3. Answer Comparison & AI Brief Comment Directly Visible Outside (Zero Truncation!)
                if !userAnswerText.isEmpty || !referenceText.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        if !userAnswerText.isEmpty {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text("我的作答")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 54, alignment: .leading)
                                RichGradingTextView(text: userAnswerText, fontSize: 13.5)
                            }
                        }
                        if !referenceText.isEmpty {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text("参考答案")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 54, alignment: .leading)
                                RichGradingTextView(text: referenceText, fontSize: 13.5)
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }

                if !briefCommentText.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            Image(systemName: gradingItem != nil ? "sparkles" : "note.text")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(verdict.tintColor)
                            Text(gradingItem != nil ? "AI 简评" : "自评备注")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(verdict.tintColor)
                            Spacer()
                        }
                        RichGradingTextView(text: briefCommentText, fontSize: 14)

                        if !verificationText.isEmpty {
                            Text("核实：\(verificationText)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.top, 2)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(verdict.tintColor.opacity(colorScheme == .dark ? 0.14 : 0.07), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                } else if !verificationText.isEmpty {
                    Text("核实：\(verificationText)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                // Inline quick self-score strip when a completed exam has not been graded yet
                if gradingItem == nil, let maxVal = maxScore, maxVal > 0 {
                    HStack(spacing: 8) {
                        Text("快速自评")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Button("0 分") { onQuickSelfScore(0) }
                            .buttonStyle(.bordered)
                            .tint(examRedInkColor)
                            .controlSize(.mini)
                        if maxVal > 3 {
                            let half = ((maxVal / 2.0) * 2.0).rounded() / 2.0
                            Button("半 \(ExamScoreFormatter.format(half))") { onQuickSelfScore(half) }
                                .buttonStyle(.bordered)
                                .tint(.orange)
                                .controlSize(.mini)
                        }
                        Button("满 \(ExamScoreFormatter.format(maxVal))") { onQuickSelfScore(maxVal) }
                            .buttonStyle(.bordered)
                            .tint(.green)
                            .controlSize(.mini)
                        Spacer()
                    }
                }

                // 4. Compact Action Row
                HStack(spacing: 8) {
                    Button(action: onToggleAnswer) {
                        Label(
                            isAnswerExpanded ? "收起标答" : "看标答",
                            systemImage: isAnswerExpanded ? "chevron.up" : "lightbulb"
                        )
                        .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .tint(isAnswerExpanded ? .secondary : .accentColor)
                    .controlSize(.small)

                    Button(action: onEditTap) {
                        Label(gradingItem != nil ? "编辑批阅" : "详细自评", systemImage: "square.and.pencil")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button(action: onToggleFavorite) {
                        Image(systemName: isFavorite ? "star.fill" : "star")
                            .foregroundStyle(isFavorite ? .orange : .secondary)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityLabel(isFavorite ? "取消收藏" : "收藏")

                    Spacer()

                    NavigationLink {
                        QuestionWorkspaceView(
                            workspace: workspace,
                            questionUUID: item.resolvedQuestionUUID,
                            sessionStore: sessionStore,
                            navigationContextParams: [
                                URLQueryItem(name: "from", value: "paper"),
                                URLQueryItem(name: "paper", value: paperUUID),
                            ]
                        )
                    } label: {
                        Label("去刷此题", systemImage: "arrow.up.right")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }

                // 5. Inline Expanded Standard Answer (Images + Markdown, Zero Truncation)
                if isAnswerExpanded {
                    VStack(alignment: .leading, spacing: 8) {
                        Divider()
                        HStack {
                            Label("标准答案解析", systemImage: "checkmark.seal")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            if !answerImages.isEmpty {
                                Text("点击图片可放大")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                        }

                        if isLoadingA && answerImages.isEmpty {
                            ProgressView("加载标答图…")
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                        } else if !answerImages.isEmpty {
                            VStack(spacing: 6) {
                                ForEach(Array(answerImages.enumerated()), id: \.offset) { _, img in
                                    Image(uiImage: img)
                                        .resizable()
                                        .aspectRatio(contentMode: .fit)
                                        .frame(maxWidth: .infinity)
                                        .background(Color.white)
                                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.6)
                                        )
                                }
                            }
                            .contentShape(Rectangle())
                            .onTapGesture {
                                onZoomImages("第 \(item.position) 题 · 标准答案", answerImages)
                            }
                        }

                        if !item.resolvedAnswerMarkdown.isEmpty {
                            RichGradingTextView(text: item.resolvedAnswerMarkdown, fontSize: 14)
                        } else if answerImages.isEmpty && !isLoadingA {
                            Text("本题暂无标准答案图片或文字解析。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .padding(.leading, 10)
            .padding(.trailing, 12)
            .padding(.vertical, 12)
        }
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06), lineWidth: 0.6)
        )
        .task(id: item.resolvedQuestionUUID) {
            await loadQuestionImages()
            if isAnswerExpanded {
                await loadAnswerImages()
            }
        }
        .onChange(of: isAnswerExpanded) { _, expanded in
            if expanded && answerImages.isEmpty {
                Task { await loadAnswerImages() }
            }
        }
    }

    private func loadQuestionImages() async {
        guard questionImages.isEmpty, !item.resolvedQuestionAssets.isEmpty else { return }
        isLoadingQ = true
        questionImages = await MediaDiskCache.shared.loadImagesParallel(assets: item.resolvedQuestionAssets, workspace: workspace)
        isLoadingQ = false
    }

    private func loadAnswerImages() async {
        guard answerImages.isEmpty, !item.resolvedAnswerAssets.isEmpty else { return }
        isLoadingA = true
        answerImages = await MediaDiskCache.shared.loadImagesParallel(assets: item.resolvedAnswerAssets, workspace: workspace)
        isLoadingA = false
    }
}

// MARK: - Exam Overview Report Sheet (5-Subject Chart + Full Unclipped Summary / Weaknesses / Strategy)

private struct PaperOverviewReportSheet: View {
    let paper: ExamPaperSummary
    let report: ExamGradingReport
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    AdaptiveGlassCard {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(paper.displayName).font(.headline)
                                HStack(spacing: 8) {
                                    if let date = report.examDate, !date.isEmpty {
                                        Text(date)
                                    }
                                    if let sec = report.actualDurationSeconds, sec > 0 {
                                        Text("用时 \(Int((Double(sec) / 60.0).rounded())) / \(paper.durationMinutes ?? 180) 分钟")
                                    }
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let frac = ExamScoreFormatter.fraction(earned: paper.resolvedEarnedScore, maximum: paper.resolvedTotalScore) {
                                ExamRedBoldScoreText(text: frac, fontSize: 28)
                            }
                        }
                    }

                    if !report.subjects.isEmpty {
                        AdaptiveGlassCard {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("分科得分概览").font(.headline)
                                Chart(report.subjects) { row in
                                    BarMark(
                                        x: .value("科目", row.name),
                                        y: .value("得分率", row.percent)
                                    )
                                    .foregroundStyle(row.percent >= 80 ? Color.green : (row.percent >= 60 ? Color.orange : examRedInkColor))
                                    .cornerRadius(5)
                                    .annotation(position: .top) {
                                        Text("\(ExamScoreFormatter.format(row.earned))/\(ExamScoreFormatter.format(row.maximum))")
                                            .font(.caption2.bold().monospacedDigit())
                                            .foregroundStyle(examRedInkColor)
                                    }
                                }
                                .chartYScale(domain: 0...110)
                                .frame(height: 175)
                            }
                        }
                    }

                    if !report.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        AdaptiveGlassCard {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("总体批阅与估分说明").font(.headline)
                                RichGradingTextView(text: report.summary, fontSize: 14)
                            }
                        }
                    }

                    if !report.conflicts.isEmpty {
                        AdaptiveGlassCard {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("标答冲突 / 核对差异").font(.headline)
                                ForEach(Array(report.conflicts.enumerated()), id: \.offset) { _, line in
                                    HStack(alignment: .top, spacing: 6) {
                                        Text("•").foregroundStyle(.orange).font(.subheadline.bold())
                                        RichGradingTextView(text: line, fontSize: 13.5)
                                    }
                                }
                            }
                        }
                    }

                    if !report.weaknesses.isEmpty {
                        AdaptiveGlassCard {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("分科薄弱点诊断").font(.headline)
                                ForEach(report.weaknesses) { w in
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(w.subject).font(.subheadline.bold()).foregroundStyle(.tint)
                                        RichGradingTextView(text: w.text, fontSize: 13.5, foregroundStyle: .secondary)
                                    }
                                    if w.id != report.weaknesses.last?.id {
                                        Divider()
                                    }
                                }
                            }
                        }
                    }

                    if !report.strategy.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        AdaptiveGlassCard {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("下阶段复习策略").font(.headline)
                                RichGradingTextView(text: report.strategy, fontSize: 14)
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("整卷总评与诊断")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Quick Question Jump Grid Sheet

private struct ExamQuestionJumpSheet: View {
    let paper: ExamPaperSummary
    let items: [ExamPaperItemPayload]
    let gradingMap: [Int: ExamGradingItem]
    let onSelect: (Int) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 10)], spacing: 10) {
                    ForEach(items) { item in
                        let gItem = gradingMap[item.position]
                        let verdict = item.resolvedVerdict(gradingItem: gItem)
                        let earned = item.resolvedEarnedScore(gradingItem: gItem)
                        let maxVal = item.resolvedMaxScore(gradingItem: gItem)
                        Button {
                            onSelect(item.position)
                        } label: {
                            VStack(spacing: 3) {
                                Text("Q\(item.position)")
                                    .font(.subheadline.weight(.bold).monospacedDigit())
                                    .foregroundStyle(.primary)
                                if let frac = ExamScoreFormatter.fraction(earned: earned, maximum: maxVal) {
                                    Text(frac)
                                        .font(.caption.weight(.heavy).monospacedDigit())
                                        .foregroundStyle(earned == nil ? .secondary : examRedInkColor)
                                }
                                Text(verdict.label)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(verdict.tintColor)
                            }
                            .frame(maxWidth: .infinity, minHeight: 62)
                            .background(verdict.tintColor.opacity(0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(verdict.tintColor.opacity(0.35), lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
            .navigationTitle("快速跳转题号")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Edit Grading / Self-Score Sheet (Optimistic Lock 5-Field Edit + Decimal Self Score)

private struct ExamItemGradingEditSheet: View {
    let paperUUID: String
    let workspace: LearningWorkspace
    let item: ExamPaperItemPayload
    let gradingItem: ExamGradingItem?
    let onSaved: (String) -> Void

    @State private var editUserAnswer: String = ""
    @State private var editReference: String = ""
    @State private var editNote: String = ""
    @State private var editPriority: String = ""
    @State private var editVerification: String = ""
    @State private var origValues: [String: String] = [:]

    @State private var selfScore: Double = 0
    @State private var selfNote: String = ""
    @State private var isSaving: Bool = false
    @State private var errorMessage: String? = nil

    @Environment(\.dismiss) private var dismiss

    private var maxScore: Double {
        item.resolvedMaxScore(gradingItem: gradingItem) ?? 10
    }

    var body: some View {
        NavigationStack {
            Form {
                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(.red).font(.footnote)
                    }
                }

                if gradingItem != nil {
                    Section("AI 批阅记录（乐观锁保存）") {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("我的作答").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            TextEditor(text: $editUserAnswer).frame(minHeight: 64)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("参考核对").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            TextEditor(text: $editReference).frame(minHeight: 64)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("AI 简评 / 批阅说明").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            TextEditor(text: $editNote).frame(minHeight: 96)
                        }
                        TextField("复习优先级（如 P0 / P1）", text: $editPriority)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("核实结论").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            TextEditor(text: $editVerification).frame(minHeight: 56)
                        }
                    }
                } else {
                    Section("自评分（满分 \(ExamScoreFormatter.format(maxScore)) 分）") {
                        HStack {
                            Text("当前自评")
                            Spacer()
                            ExamRedBoldScoreText(text: "\(ExamScoreFormatter.format(selfScore))/\(ExamScoreFormatter.format(maxScore))", fontSize: 22)
                        }
                        Stepper(
                            value: $selfScore,
                            in: 0...max(0.5, maxScore),
                            step: 0.5
                        ) {
                            Text("微调分值 (±0.5)")
                        }
                        HStack(spacing: 10) {
                            Button("0 分") { selfScore = 0 }
                                .buttonStyle(.bordered).controlSize(.small)
                            if maxScore > 3 {
                                let half = ((maxScore / 2.0) * 2.0).rounded() / 2.0
                                Button("半分 (\(ExamScoreFormatter.format(half)))") { selfScore = half }
                                    .buttonStyle(.bordered).controlSize(.small)
                            }
                            Button("满分 (\(ExamScoreFormatter.format(maxScore)))") { selfScore = maxScore }
                                .buttonStyle(.bordered).controlSize(.small)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("自评备注").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            TextEditor(text: $selfNote).frame(minHeight: 88)
                        }
                    }
                }
            }
            .navigationTitle("第 \(item.position) 题 · \(gradingItem != nil ? "编辑批阅" : "自评分")")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "保存中…" : "保存") {
                        Task { await save() }
                    }
                    .disabled(isSaving)
                }
            }
            .onAppear {
                if let g = gradingItem {
                    editUserAnswer = g.userAnswer
                    editReference = g.reference
                    editNote = g.note
                    editPriority = g.priority
                    editVerification = g.verification
                    origValues = [
                        "user_answer": g.userAnswer,
                        "reference": g.reference,
                        "note": g.note,
                        "priority": g.priority,
                        "verification": g.verification,
                    ]
                } else {
                    selfScore = item.selfScore ?? 0
                    selfNote = item.selfNote ?? ""
                }
            }
        }
    }

    private func save() async {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }

        if gradingItem != nil {
            let current: [String: String] = [
                "user_answer": editUserAnswer,
                "reference": editReference,
                "note": editNote,
                "priority": editPriority,
                "verification": editVerification,
            ]
            var changes: [String: String] = [:]
            var expected: [String: String] = [:]
            for (k, v) in current where origValues[k] != v {
                changes[k] = v
                expected[k] = origValues[k] ?? ""
            }
            guard !changes.isEmpty else {
                dismiss()
                return
            }
            do {
                _ = try await APIClient.shared.requestRaw(
                    method: "PATCH",
                    path: "/api/drill/papers/\(paperUUID)/items/\(item.position)/grading/",
                    workspace: workspace,
                    body: try JSONSerialization.data(withJSONObject: [
                        "expected_question_uuid": item.resolvedQuestionUUID,
                        "changes": changes,
                        "expected": expected,
                    ])
                )
                onSaved("第 \(item.position) 题批阅已保存")
                dismiss()
            } catch {
                errorMessage = "保存失败：\(error.localizedDescription)"
            }
        } else {
            // Exact Web parity: NEVER send `result` from self-evaluation!
            _ = try? await OfflineSyncEngine.shared.executeOrEnqueue(
                method: "PATCH",
                path: "/api/drill/papers/\(paperUUID)/items/\(item.position)/",
                workspace: workspace,
                jsonBody: [
                    "expected_question_uuid": item.resolvedQuestionUUID,
                    "self_score": selfScore,
                    "self_note": selfNote,
                ],
                summary: "保存自评分 Q\(item.position)"
            )
            onSaved("第 \(item.position) 题自评 \(ExamScoreFormatter.format(selfScore)) 分已保存")
            dismiss()
        }
    }
}

// MARK: - Pinch-to-Zoom Fullscreen Image Lightbox

private struct ZoomableImageLightboxSheet: View {
    let title: String
    let images: [UIImage]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZoomableImageStackView(images: images)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("关闭") { dismiss() }
                    }
                }
        }
    }
}

private struct ZoomableImageStackView: UIViewRepresentable {
    let images: [UIImage]

    func makeUIView(context: Context) -> UIScrollView {
        let scrollView = UIScrollView()
        scrollView.minimumZoomScale = 1.0
        scrollView.maximumZoomScale = 4.0
        scrollView.bouncesZoom = true
        scrollView.backgroundColor = .systemBackground
        scrollView.delegate = context.coordinator

        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 12
        stack.alignment = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)
        context.coordinator.contentView = stack

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -24),
            stack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -12),
            stack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -24),
        ])

        for img in images {
            let iv = UIImageView(image: img)
            iv.contentMode = .scaleAspectFit
            iv.backgroundColor = .white
            iv.layer.cornerRadius = 8
            iv.clipsToBounds = true
            iv.translatesAutoresizingMaskIntoConstraints = false
            let ratio = img.size.height / max(1, img.size.width)
            iv.heightAnchor.constraint(equalTo: iv.widthAnchor, multiplier: ratio).isActive = true
            stack.addArrangedSubview(iv)
        }

        return scrollView
    }

    func updateUIView(_ uiView: UIScrollView, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        weak var contentView: UIView?
        func viewForZooming(in scrollView: UIScrollView) -> UIView? { contentView }
    }
}
