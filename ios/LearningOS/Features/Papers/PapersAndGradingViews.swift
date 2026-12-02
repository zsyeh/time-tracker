import Charts
import SwiftUI
import UIKit

// MARK: - Papers History & Blueprint Generator

public struct PapersListView: View {
    public let workspace: LearningWorkspace
    @Bindable public var sessionStore: AppSessionStore

    @State private var papers: [ExamPaperSummary] = []
    @State private var blueprints: [ExamBlueprint] = []
    @State private var showNewSheet: Bool = false
    @State private var isLoading: Bool = false
    @State private var selectedTrendIndex: Int? = nil

    public init(workspace: LearningWorkspace, sessionStore: AppSessionStore) {
        self.workspace = workspace
        self.sessionStore = sessionStore
    }

    private struct ScoreTrendPoint: Identifiable {
        let index: Int
        let paper: ExamPaperSummary
        let earned: Double
        let total: Double
        var id: String { paper.uuid }
        var percent: Double { total > 0 ? min(100, earned / total * 100) : 0 }
    }

    private var scoredTrendPoints: [ScoreTrendPoint] {
        let graded = papers
            .filter { $0.status == "completed" && $0.earnedScore != nil && ($0.totalScore ?? 0) > 0 }
            .sorted { ($0.completedAt ?? $0.createdAt ?? $0.startedAt ?? "") < ($1.completedAt ?? $1.createdAt ?? $1.startedAt ?? "") }
        return graded.enumerated().map { idx, paper in
            ScoreTrendPoint(
                index: idx + 1,
                paper: paper,
                earned: paper.earnedScore ?? 0,
                total: paper.totalScore ?? 100
            )
        }
    }

    public var body: some View {
        List {
            if scoredTrendPoints.count >= 2 {
                Section("模拟卷得分趋势") {
                    scoreTrendCard(scoredTrendPoints)
                }
            }

            if papers.isEmpty && isLoading {
                ProgressView("加载专注训练与模拟卷…").frame(maxWidth: .infinity)
            } else if papers.isEmpty {
                ContentUnavailableView("暂无试卷", systemImage: "doc.plaintext", description: Text("点击右上角新建专注训练或模拟卷"))
            } else {
                Section("试卷列表") {
                    ForEach(papers) { paper in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(paper.displayName).font(.headline)
                                Spacer()
                                if let earned = paper.earnedScore, let total = paper.totalScore {
                                    Text("\(String(format: "%.1f", earned))/\(String(format: "%.0f", total))")
                                        .font(.headline.weight(.heavy).monospacedDigit())
                                        .foregroundStyle(.red)
                                } else {
                                    Text(paper.status == "completed" ? "已完成" : "进行中")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(paper.status == "completed" ? .green : .orange)
                                }
                            }

                            HStack(spacing: 10) {
                                NavigationLink {
                                    PaperExamRunnerView(workspace: workspace, paperUUID: paper.uuid, sessionStore: sessionStore)
                                } label: {
                                    Label(paper.status == "completed" ? "查看卷面" : "继续作答", systemImage: "pencil.and.list.clipboard")
                                        .font(.caption.weight(.semibold))
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                .ipadHover()

                                if paper.status == "completed" {
                                    NavigationLink {
                                        PaperReviewView(workspace: workspace, paperUUID: paper.uuid, sessionStore: sessionStore)
                                    } label: {
                                        Label("批阅与回顾", systemImage: "checkmark.seal")
                                            .font(.caption)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .ipadHover()
                                }
                            }
                        }
                        .padding(.vertical, 4)
                        .swipeActions {
                            Button(role: .destructive) {
                                Haptics.warning()
                                Task { await deletePaper(paper.uuid) }
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("专注训练与考试")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Haptics.light()
                    showNewSheet = true
                } label: {
                    Label("新建试卷", systemImage: "plus")
                }
                .ipadHover()
            }
        }
        .refreshable { await load() }
        .task(id: workspace) { await load() }
        .onChange(of: selectedTrendIndex) { oldVal, newVal in
            if newVal != nil, newVal != oldVal {
                Haptics.selection()
            }
        }
        .sheet(isPresented: $showNewSheet) {
            PaperNewSheet(blueprints: blueprints) { code, includeMastered, excludeReview, cooldown in
                Task { await createPaper(code: code, includeMastered: includeMastered, excludeReview: excludeReview, cooldown: cooldown) }
            }
        }
    }

    private func scoreTrendCard(_ points: [ScoreTrendPoint]) -> some View {
        let latest = points.last!
        let prev = points[points.count - 2]
        let deltaPct = latest.percent - prev.percent
        let selectedPoint = selectedTrendIndex.flatMap { idx in points.first(where: { $0.index == idx }) }

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("最近 \(points.count) 次已批阅得分率")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(String(format: "%.1f / %.0f", latest.earned, latest.total))
                            .font(.title3.bold().monospacedDigit())
                            .foregroundStyle(.red)
                        Text(String(format: "(%.1f%%)", latest.percent))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Text(String(format: "%+.1f%%", deltaPct))
                    .font(.caption.bold().monospacedDigit())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background((deltaPct >= 0 ? Color.green : Color.red).opacity(0.14), in: Capsule())
                    .foregroundStyle(deltaPct >= 0 ? .green : .red)
            }

            Chart {
                ForEach(points) { pt in
                    AreaMark(
                        x: .value("场次", pt.index),
                        yStart: .value("基线", 0.0),
                        yEnd: .value("得分率", pt.percent)
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Color.red.opacity(0.22), Color.red.opacity(0.02)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .interpolationMethod(.catmullRom)

                    LineMark(
                        x: .value("场次", pt.index),
                        y: .value("得分率", pt.percent)
                    )
                    .foregroundStyle(.red)
                    .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.catmullRom)

                    PointMark(
                        x: .value("场次", pt.index),
                        y: .value("得分率", pt.percent)
                    )
                    .foregroundStyle(selectedPoint?.index == pt.index ? Color.accentColor : Color.red)
                    .symbolSize(selectedPoint?.index == pt.index ? 64 : 36)
                }

                if let sel = selectedPoint {
                    RuleMark(x: .value("场次", sel.index))
                        .foregroundStyle(Color.accentColor.opacity(0.35))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .annotation(
                            position: .top,
                            spacing: 4,
                            overflowResolution: .init(x: .fit(to: .chart), y: .disabled)
                        ) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(sel.paper.displayName)
                                    .font(.caption2.bold())
                                    .lineLimit(1)
                                Text(String(format: "%.1f / %.0f (%.1f%%)", sel.earned, sel.total, sel.percent))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.red)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                }
            }
            .chartYScale(domain: 0...105)
            .chartXScale(domain: 1...max(2, points.count))
            .chartXSelection(value: $selectedTrendIndex)
            .chartXAxis {
                let xTicks = Array(stride(from: 1, through: max(2, points.count), by: max(1, points.count / 5)))
                AxisMarks(values: xTicks) { val in
                    AxisGridLine()
                    AxisValueLabel {
                        if let i = val.as(Int.self) {
                            Text("#\(i)").font(.caption2)
                        }
                    }
                }
            }
            .frame(height: 156)
        }
        .padding(.vertical, 4)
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

// MARK: - Paper Exam Runner (Live Countdown + Auto-Save + Omitted-Timing Marks + Preview/Share/PDF)

public struct PaperExamRunnerView: View {
    public let workspace: LearningWorkspace
    public let paperUUID: String
    @Bindable public var sessionStore: AppSessionStore

    @State private var paper: ExamPaperSummary?
    @State private var selectedPos: Int = 1
    @State private var itemImages: [UIImage] = []
    @State private var answerImages: [UIImage] = []
    @State private var isLoadingItem: Bool = false
    @State private var loadError: String?
    @State private var userAnswerDraft: String = ""
    @State private var savedAnswerDraft: String = ""
    @State private var autoSaveTask: Task<Void, Never>?
    @State private var masteryOverrides: [Int: String] = [:]
    @State private var favoriteOverrides: [Int: Bool] = [:]
    @State private var showAnswer: Bool = false
    @State private var showPencilPad: Bool = false
    @State private var showPreviewSheet: Bool = false
    @State private var pencilController = PencilToolController()
    @State private var showEndExamConfirm: Bool = false
    @State private var exportedPDFURL: URL?
    @State private var statusMessage: String?

    public init(workspace: LearningWorkspace, paperUUID: String, sessionStore: AppSessionStore) {
        self.workspace = workspace
        self.paperUUID = paperUUID
        self.sessionStore = sessionStore
    }

    private var orderedItems: [ExamPaperItemPayload] {
        (paper?.items ?? []).sorted { $0.position < $1.position }
    }

    private var currentItem: ExamPaperItemPayload? {
        orderedItems.first(where: { $0.position == selectedPos }) ?? orderedItems.first
    }

    private var isCompleted: Bool { paper?.status == "completed" }

    private var currentIndex: Int? {
        guard let item = currentItem else { return nil }
        return orderedItems.firstIndex(where: { $0.position == item.position })
    }

    public var body: some View {
        VStack(spacing: 0) {
            if let p = paper {
                // Live Countdown + Prev/Next + Question Navigator Ribbon
                VStack(spacing: 6) {
                    HStack(spacing: 10) {
                        ExamCountdownBadge(
                            startedAt: p.startedAt,
                            durationMinutes: p.durationMinutes ?? 180,
                            isCompleted: isCompleted
                        )
                        Spacer()
                        Button {
                            navigateStep(-1)
                        } label: {
                            Label("上一题", systemImage: "chevron.left")
                                .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .disabled((currentIndex ?? 0) <= 0)
                        .keyboardShortcut(.leftArrow, modifiers: [])

                        Button {
                            navigateStep(1)
                        } label: {
                            Label("下一题", systemImage: "chevron.right")
                                .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .disabled((currentIndex ?? orderedItems.count) >= orderedItems.count - 1)
                        .keyboardShortcut(.rightArrow, modifiers: [])
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 6)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(orderedItems) { item in
                                let hasAnswer = item.position == selectedPos
                                    ? !userAnswerDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    : (item.userAnswer?.isEmpty == false)
                                Button("\(item.position)") {
                                    switchPosition(to: item.position)
                                }
                                .buttonStyle(.bordered)
                                .tint(item.position == selectedPos ? .accentColor : (hasAnswer ? .green : .secondary))
                                .controlSize(.small)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.bottom, 6)
                    }
                }
                .background(.bar)

                if let item = currentItem {
                    let currentMastery = masteryOverrides[item.position] ?? item.resolvedMasteryState
                    let currentFav = favoriteOverrides[item.position] ?? (item.question?.isFavorite ?? item.isFavorite ?? false)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("第 \(item.position) 题 · \(item.resolvedLabel)").font(.headline)
                                    if !item.resolvedDocument.isEmpty {
                                        Text("\(item.resolvedDocument)\(item.resolvedTopic.isEmpty ? "" : " · \(item.resolvedTopic)")")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                QuestionStateBadge(state: currentMastery)
                                if let score = item.score {
                                    Text("\(String(format: "%.0f", score)) 分")
                                        .font(.caption.bold())
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                                        .foregroundStyle(.tint)
                                }
                            }

                            // Omitted-timing quick mastery & favorite bar (M / N / U / F, 1:1 Web parity)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    Button {
                                        Task { await submitOmittedMastery(item: item, result: "correct") }
                                    } label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: "checkmark")
                                            Text("掌握 (M)")
                                        }
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(Color.green, in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                    .keyboardShortcut("m", modifiers: [])

                                    Button {
                                        Task { await submitOmittedMastery(item: item, result: "review") }
                                    } label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: "arrow.counterclockwise")
                                            Text("待复习 (N)")
                                        }
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(Color(red: 0.85, green: 0.52, blue: 0.04), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                    .keyboardShortcut("n", modifiers: [])

                                    Button {
                                        Task { await undoOmittedMastery(item: item) }
                                    } label: {
                                        Label("撤销 (U)", systemImage: "arrow.uturn.backward")
                                            .font(.caption.weight(.medium))
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .keyboardShortcut("u", modifiers: [])

                                    Button {
                                        Task { await toggleItemFavorite(item: item, currentFav: currentFav) }
                                    } label: {
                                        Label(currentFav ? "已收藏" : "收藏 (F)", systemImage: currentFav ? "star.fill" : "star")
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(currentFav ? .orange : .primary)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .keyboardShortcut("f", modifiers: [])
                                }
                            }

                            if let statusMessage {
                                Text(statusMessage).font(.caption).foregroundStyle(.green)
                            }

                            if isLoadingItem && itemImages.isEmpty {
                                ProgressView("正在加载题图…")
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 40)
                            } else if !itemImages.isEmpty {
                                ForEach(Array(itemImages.enumerated()), id: \.offset) { _, img in
                                    Image(uiImage: img)
                                        .resizable()
                                        .aspectRatio(contentMode: .fit)
                                        .background(Color.white)
                                        .clipShape(RoundedRectangle(cornerRadius: 10))
                                }
                            } else if !item.resolvedPromptText.isEmpty {
                                AdaptiveGlassCard {
                                    KaTeXMarkdownView(markdown: item.resolvedPromptText).frame(minHeight: 160)
                                }
                            }

                            if showPencilPad {
                                MultiPageScratchpadView(
                                    scope: "\(APIClient.shared.cacheScopePrefix)|paper_\(paperUUID)",
                                    questionUUID: item.resolvedQuestionUUID,
                                    controller: pencilController
                                )
                                .frame(height: 440)
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                                .pencilHardwareInteraction(controller: pencilController)
                            }

                            AdaptiveGlassCard {
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack {
                                        Text("本题作答 / 备注（自动保存）").font(.subheadline.weight(.semibold))
                                        Spacer()
                                        if userAnswerDraft != savedAnswerDraft {
                                            Text("待保存…").font(.caption2).foregroundStyle(.orange)
                                        }
                                    }
                                    TextEditor(text: $userAnswerDraft)
                                        .frame(minHeight: 90)
                                        .onChange(of: userAnswerDraft) { _, newVal in
                                            guard newVal != savedAnswerDraft else { return }
                                            scheduleAnswerAutoSave(item: item)
                                        }
                                    HStack {
                                        Button("立即保存") { Task { await saveItemAnswer(item) } }
                                            .buttonStyle(.borderedProminent).controlSize(.small)
                                        Spacer()
                                        if !isCompleted {
                                            Button("更换此题") { Task { await replaceItem(item) } }
                                                .buttonStyle(.bordered).controlSize(.small)
                                        }
                                    }
                                }
                            }

                            // Strict Exam Answer Lock!
                            if isCompleted {
                                Button(showAnswer ? "隐藏标准答案" : "查看标准答案") {
                                    showAnswer.toggle()
                                    if showAnswer && answerImages.isEmpty {
                                        Task { await loadAnswerImages(for: item) }
                                    }
                                }
                                .buttonStyle(.borderedProminent)

                                if showAnswer {
                                    ForEach(Array(answerImages.enumerated()), id: \.offset) { _, img in
                                        Image(uiImage: img).resizable().aspectRatio(contentMode: .fit)
                                            .background(Color.white).clipShape(RoundedRectangle(cornerRadius: 10))
                                    }
                                    if !item.resolvedAnswerMarkdown.isEmpty {
                                        KaTeXMarkdownView(markdown: item.resolvedAnswerMarkdown).frame(minHeight: 160)
                                    }
                                }
                            } else {
                                Label("考试未结束：标准答案已锁定（交卷后解锁）", systemImage: "lock.fill")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            }
                        }
                        .padding(16)
                    }
                }
            } else if let loadError {
                ContentUnavailableView("试卷加载失败", systemImage: "exclamationmark.triangle", description: Text(loadError))
                    .padding(.top, 40)
            } else {
                ProgressView("加载试卷…").padding(.top, 60)
            }
        }
        .navigationTitle(paper?.displayName ?? "考试进行中")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { showPencilPad.toggle() } label: {
                    Label("草稿纸", systemImage: showPencilPad ? "pencil.tip.crop.circle.fill" : "pencil.tip.crop.circle")
                }

                Menu {
                    Button { showPreviewSheet = true } label: { Label("整卷预览", systemImage: "rectangle.grid.1x2") }
                    Button { Task { await sharePaperLink() } } label: { Label("分享整卷（域名链接）", systemImage: "link") }
                    Button { Task { await exportPDF(kind: "questions") } } label: { Label("导出试题卷 PDF", systemImage: "doc.richtext") }
                    if isCompleted {
                        Button { Task { await exportPDF(kind: "solutions") } } label: { Label("导出解析卷 PDF", systemImage: "doc.text.magnifyingglass") }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }

                if !isCompleted {
                    Button("结束交卷") { showEndExamConfirm = true }
                        .tint(.red)
                }
            }
        }
        .alert("确定结束考试并解锁答案？", isPresented: $showEndExamConfirm) {
            Button("取消", role: .cancel) {}
            Button("确认交卷", role: .destructive) { Task { await completePaper() } }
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
        .onDisappear {
            if let item = currentItem, userAnswerDraft != savedAnswerDraft {
                Task { await saveItemAnswer(item) }
            }
        }
    }

    private func switchPosition(to newPos: Int) {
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
        loadError = nil
        do {
            var loaded = try await APIClient.shared.request(
                ExamPaperSummary.self,
                path: "/api/drill/papers/\(paperUUID)/",
                workspace: workspace
            )
            // Web parity: auto-start exam timer if not started yet
            if loaded.status != "completed" && loaded.startedAt == nil {
                if let started = try? await APIClient.shared.request(
                    ExamPaperSummary.self,
                    method: "PATCH",
                    path: "/api/drill/papers/\(paperUUID)/",
                    workspace: workspace,
                    jsonBody: ["action": "start"]
                ) {
                    loaded = started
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
        showAnswer = false
        answerImages = []
        guard let item = currentItem else { return }
        userAnswerDraft = item.userAnswer ?? ""
        savedAnswerDraft = userAnswerDraft
        isLoadingItem = true
        itemImages = await MediaDiskCache.shared.loadImagesParallel(assets: item.resolvedQuestionAssets, workspace: workspace)
        isLoadingItem = false
    }

    private func loadAnswerImages(for item: ExamPaperItemPayload) async {
        answerImages = await MediaDiskCache.shared.loadImagesParallel(assets: item.resolvedAnswerAssets, workspace: workspace)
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
        statusMessage = "第 \(item.position) 题作答已保存"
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
                "timing_omit": true,
                "submission_key": submissionKey,
            ],
            summary: result == "correct" ? "卷面标记掌握" : "卷面标记待复习",
            idempotencyKey: submissionKey
        )
        masteryOverrides[item.position] = result == "correct" ? "mastered" : "review"
        statusMessage = result == "correct" ? "第 \(item.position) 题已标记掌握（不计入单题时长）" : "第 \(item.position) 题已标记待复习（不计入单题时长）"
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
        statusMessage = "已撤销第 \(item.position) 题最近一次标记"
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
        statusMessage = nextFav ? "已收藏第 \(item.position) 题" : "已取消收藏第 \(item.position) 题"
    }

    private func replaceItem(_ item: ExamPaperItemPayload) async {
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
            statusMessage = "已替换第 \(item.position) 题"
            await syncSelectedItem()
        }
    }

    private func completePaper() async {
        if let item = currentItem, userAnswerDraft != savedAnswerDraft {
            await saveItemAnswer(item)
        }
        _ = try? await APIClient.shared.request(
            ExamPaperSummary.self,
            method: "PATCH",
            path: "/api/drill/papers/\(paperUUID)/",
            workspace: workspace,
            jsonBody: ["action": "complete"]
        )
        await loadPaper()
        statusMessage = "已交卷并解锁标准答案"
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
            statusMessage = "已复制整卷域名分享：\(canonical)"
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

/// Isolated 1-second exam countdown timer so ticks never re-render the exam canvas.
private struct ExamCountdownBadge: View {
    let startedAt: String?
    let durationMinutes: Int
    let isCompleted: Bool

    var body: some View {
        if isCompleted {
            Label("已交卷", systemImage: "checkmark.seal.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.green)
        } else if let startedAt, let startDate = ISO8601DateParser.parse(startedAt) {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                let totalSec = max(60, durationMinutes * 60)
                let elapsed = Int(ctx.date.timeIntervalSince(startDate))
                let remaining = totalSec - elapsed
                let isOver = remaining < 0
                let absSec = abs(remaining)
                let h = absSec / 3600
                let m = (absSec % 3600) / 60
                let s = absSec % 60
                let formatted = String(format: "%@%d:%02d:%02d", isOver ? "超时 +" : "", h, m, s)
                Label(formatted, systemImage: isOver ? "exclamationmark.clock.fill" : "timer")
                    .font(.caption.monospacedDigit().weight(.bold))
                    .foregroundStyle(isOver ? .red : (remaining < 600 ? .orange : .primary))
            }
        } else {
            Label("\(durationMinutes)m", systemImage: "timer")
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Paper Review (AI Grading Report + Original Media + 5-Subject Chart + Decimal Self Eval + Full Paper)

public struct PaperReviewView: View {
    public let workspace: LearningWorkspace
    public let paperUUID: String
    @Bindable public var sessionStore: AppSessionStore

    @State private var paper: ExamPaperSummary?
    @State private var mode: String = "grading" // grading | self | all
    @State private var selectedPos: Int = 1
    @State private var pendingSwitchPos: Int? = nil
    @State private var showUnsavedAlert: Bool = false
    @State private var gradingEditMode: Bool = false
    @State private var editUserAnswer: String = ""
    @State private var editReference: String = ""
    @State private var editNote: String = ""
    @State private var editPriority: String = ""
    @State private var editVerification: String = ""
    @State private var origValues: [String: String] = [:]
    @State private var selfScores: [Int: Double] = [:]
    @State private var selfNotes: [Int: String] = [:]
    @State private var feedback: String?

    public init(workspace: LearningWorkspace, paperUUID: String, sessionStore: AppSessionStore) {
        self.workspace = workspace
        self.paperUUID = paperUUID
        self.sessionStore = sessionStore
    }

    private var hasUnsavedGradingChanges: Bool {
        editUserAnswer != (origValues["user_answer"] ?? "")
            || editReference != (origValues["reference"] ?? "")
            || editNote != (origValues["note"] ?? "")
            || editPriority != (origValues["priority"] ?? "")
            || editVerification != (origValues["verification"] ?? "")
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Picker("模式", selection: $mode) {
                    Text("批阅报告").tag("grading")
                    Text("自评分").tag("self")
                    Text("整卷回顾").tag("all")
                }
                .pickerStyle(.segmented)

                if let p = paper {
                    // Unified Bold Red Score Header
                    AdaptiveGlassCard {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(p.displayName).font(.headline)
                                Text("共 \(p.items?.count ?? 0) 题").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let earned = p.earnedScore, let total = p.totalScore {
                                Text("\(String(format: "%.1f", earned)) / \(String(format: "%.0f", total))")
                                    .font(.system(size: 28, weight: .heavy, design: .rounded))
                                    .foregroundStyle(.red)
                            }
                        }
                    }

                    if let feedback {
                        Text(feedback).font(.footnote).foregroundStyle(.green)
                    }

                    if mode == "grading" {
                        gradingReportSection(p)
                    } else if mode == "self" {
                        selfEvalSection(p)
                    } else {
                        fullPaperReviewSection(p)
                    }
                } else {
                    ProgressView("加载批阅数据…").frame(maxWidth: .infinity).padding(.top, 48)
                }
            }
            .padding(16)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("批阅与回顾")
        .alert("当前题目批阅有未保存修改", isPresented: $showUnsavedAlert) {
            Button("放弃修改并切换", role: .destructive) {
                if let target = pendingSwitchPos, let p = paper {
                    selectedPos = target
                    loadGradingItemFields(p, pos: target)
                    pendingSwitchPos = nil
                }
            }
            Button("留在本题", role: .cancel) {
                pendingSwitchPos = nil
            }
        } message: {
            Text("是否放弃当前批阅表单中的改动？")
        }
        .task { await loadReview() }
    }

    @ViewBuilder
    private func gradingReportSection(_ p: ExamPaperSummary) -> some View {
        // Multi-Subject Radar + Score Rate Bars + Lost-Points Waterfall Badges (when grading.subjects is present)
        let subjectRows = parseGradingSubjects(p.grading?["subjects"])
        if !subjectRows.isEmpty {
            let totalLost = subjectRows.reduce(0.0) { $0 + max(0, $1.total - $1.earned) }
            AdaptiveGlassCard {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("分科得分与失分剖析").font(.headline)
                        Spacer()
                        Text(totalLost <= 0.05 ? "全科满分" : String(format: "合计失分 -%.1f 分", totalLost))
                            .font(.caption.bold().monospacedDigit())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background((totalLost <= 0.05 ? Color.green : Color.red).opacity(0.14), in: Capsule())
                            .foregroundStyle(totalLost <= 0.05 ? .green : .red)
                    }

                    if subjectRows.count >= 3 {
                        PolygonRadarChart(
                            axes: subjectRows.map { row in
                                RadarAxisItem(
                                    id: row.id,
                                    label: row.name,
                                    shortLabel: String(row.name.prefix(5))
                                )
                            },
                            series: [
                                RadarSeries(
                                    name: "分科得分率",
                                    color: .accentColor,
                                    values: subjectRows.map(\.percent)
                                )
                            ],
                            maxValue: 100
                        )
                    }

                    // Color-coded score rate bars + lost-points waterfall badges
                    VStack(spacing: 10) {
                        ForEach(subjectRows) { row in
                            let lost = max(0, row.total - row.earned)
                            let rateColor: Color = row.percent >= 80 ? .green : (row.percent >= 60 ? .orange : .red)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 8) {
                                    Text(row.name)
                                        .font(.subheadline.weight(.semibold))
                                        .lineLimit(1)
                                    Spacer()
                                    Text(String(format: "%.1f / %.0f (%.0f%%)", row.earned, row.total, row.percent))
                                        .font(.caption.monospacedDigit().weight(.medium))
                                        .foregroundStyle(.secondary)

                                    Text(lost <= 0.05 ? "满分" : String(format: "-%.1f", lost))
                                        .font(.caption2.bold().monospacedDigit())
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2.5)
                                        .background((lost <= 0.05 ? Color.green : Color.red).opacity(0.14), in: Capsule())
                                        .foregroundStyle(lost <= 0.05 ? .green : .red)
                                        .frame(minWidth: 44, alignment: .center)
                                }

                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule()
                                            .fill(Color.primary.opacity(0.08))
                                        Capsule()
                                            .fill(rateColor)
                                            .frame(width: max(4, geo.size.width * min(1, max(0, row.percent / 100.0))))
                                            .animation(.snappy, value: row.percent)
                                    }
                                }
                                .frame(height: 8)
                            }
                        }
                    }

                    // Lost-points waterfall summary strip (sorted largest loss first)
                    let lossSorted = subjectRows.filter { ($0.total - $0.earned) > 0.05 }.sorted { ($0.total - $0.earned) > ($1.total - $1.earned) }
                    if !lossSorted.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                Text("失分瀑布:")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                ForEach(lossSorted) { row in
                                    let lost = max(0, row.total - row.earned)
                                    HStack(spacing: 4) {
                                        Text(row.name)
                                            .font(.caption2.weight(.medium))
                                        Text(String(format: "-%.1f", lost))
                                            .font(.caption2.bold().monospacedDigit())
                                            .foregroundStyle(.red)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color.red.opacity(0.09), in: Capsule())
                                }
                            }
                        }
                    }
                }
            }
        }

        if let summary = p.grading?["summary"]?.stringValue, !summary.isEmpty {
            AdaptiveGlassCard {
                KaTeXMarkdownView(markdown: summary).frame(minHeight: 160)
            }
        }

        if let weaknessesObj = p.grading?["weaknesses"]?.objectValue, !weaknessesObj.isEmpty {
            AdaptiveGlassCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text("五科薄弱点诊断").font(.headline)
                    ForEach(weaknessesObj.keys.sorted(), id: \.self) { subj in
                        if let text = weaknessesObj[subj]?.stringValue, !text.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(subj).font(.subheadline.bold()).foregroundStyle(.tint)
                                Text(text).font(.footnote).foregroundStyle(.secondary)
                            }
                            Divider()
                        }
                    }
                }
            }
        } else if let weaknesses = p.grading?["weaknesses"]?.stringValue, !weaknesses.isEmpty {
            AdaptiveGlassCard {
                VStack(alignment: .leading, spacing: 6) {
                    Text("分科漏洞与复习策略").font(.headline)
                    KaTeXMarkdownView(markdown: weaknesses).frame(minHeight: 180)
                }
            }
        }

        if let conflicts = p.grading?["conflicts"]?.stringValue, !conflicts.isEmpty {
            AdaptiveGlassCard {
                VStack(alignment: .leading, spacing: 6) {
                    Text("标答冲突 / 争议复核").font(.headline)
                    KaTeXMarkdownView(markdown: conflicts).frame(minHeight: 120)
                }
            }
        }

        if let strategy = p.grading?["strategy"]?.stringValue, !strategy.isEmpty {
            AdaptiveGlassCard {
                VStack(alignment: .leading, spacing: 6) {
                    Text("下阶段复习策略").font(.headline)
                    KaTeXMarkdownView(markdown: strategy).frame(minHeight: 120)
                }
            }
        }

        if let items = p.items, !items.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(items) { item in
                        Button("Q\(item.position)") {
                            if item.position != selectedPos && hasUnsavedGradingChanges {
                                pendingSwitchPos = item.position
                                showUnsavedAlert = true
                            } else {
                                selectedPos = item.position
                                loadGradingItemFields(p, pos: item.position)
                            }
                        }
                        .buttonStyle(.bordered)
                        .tint(item.position == selectedPos ? .accentColor : .secondary)
                        .controlSize(.small)
                    }
                }
            }

            if let item = items.first(where: { $0.position == selectedPos }) {
                // Auto-expanded Original Question + Original Answer Images right above grading table (Web parity!)
                PaperReviewItemMediaCard(
                    item: item,
                    workspace: workspace,
                    expandAnswerByDefault: true
                )
                .id("media-\(item.position)-\(item.resolvedQuestionUUID)")

                AdaptiveGlassCard {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("第 \(item.position) 题批阅表").font(.headline)
                            Spacer()
                            Picker("视图", selection: $gradingEditMode) {
                                Text("阅读").tag(false)
                                Text("编辑").tag(true)
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 116)

                            NavigationLink("去刷此题") {
                                QuestionWorkspaceView(
                                    workspace: workspace,
                                    questionUUID: item.resolvedQuestionUUID,
                                    sessionStore: sessionStore,
                                    navigationContextParams: [
                                        URLQueryItem(name: "from", value: "paper"),
                                        URLQueryItem(name: "paper", value: paperUUID),
                                    ]
                                )
                            }
                            .font(.caption.weight(.semibold))
                        }

                        if gradingEditMode {
                            gradingFieldEditor(title: "我的作答", text: $editUserAnswer)
                            gradingFieldEditor(title: "标准参考", text: $editReference)
                            gradingFieldEditor(title: "批阅短评 / Note", text: $editNote)
                            TextField("优先级", text: $editPriority).textFieldStyle(.roundedBorder)
                            gradingFieldEditor(title: "复核结论", text: $editVerification)

                            Button("乐观锁保存五项批阅") {
                                Task { await saveGradingItem(item) }
                            }
                            .buttonStyle(.borderedProminent)
                        } else {
                            gradingReadBlock("我的作答", value: editUserAnswer)
                            gradingReadBlock("标准参考", value: editReference)
                            gradingReadBlock("批阅短评", value: editNote)
                            if !editPriority.isEmpty {
                                LabeledContent("优先级", value: editPriority).font(.footnote)
                            }
                            gradingReadBlock("复核结论", value: editVerification)
                        }
                    }
                }
            }
        }
    }

    private func gradingFieldEditor(title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            TextEditor(text: text)
                .font(.subheadline)
                .frame(minHeight: 68)
                .padding(6)
                .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    @ViewBuilder
    private func gradingReadBlock(_ title: String, value: String) -> some View {
        if !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                KaTeXMarkdownView(markdown: value)
                    .frame(minHeight: 54)
            }
            Divider()
        }
    }

    // Self-Evaluation mode: Decimal 0..score (step 0.5) + self_note; NEVER sends `result`!
    private func selfEvalSection(_ p: ExamPaperSummary) -> some View {
        VStack(spacing: 12) {
            ForEach(p.items ?? []) { item in
                let maxScore = item.score ?? 10
                let currentScore = selfScores[item.position] ?? item.selfScore ?? 0
                let noteBinding = Binding<String>(
                    get: { selfNotes[item.position] ?? item.selfNote ?? "" },
                    set: { selfNotes[item.position] = $0 }
                )
                AdaptiveGlassCard(cornerRadius: 14) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("第 \(item.position) 题 · \(item.resolvedLabel)")
                                    .font(.subheadline.weight(.semibold))
                                Text("满分 \(String(format: "%.1f", maxScore)) 分")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(String(format: "%.1f 分", currentScore))
                                .font(.headline.monospacedDigit().bold())
                                .foregroundStyle(.red)
                        }

                        HStack(spacing: 8) {
                            Stepper(
                                value: Binding(
                                    get: { selfScores[item.position] ?? item.selfScore ?? 0 },
                                    set: { selfScores[item.position] = max(0, min(maxScore, ($0 * 2).rounded() / 2)) }
                                ),
                                in: 0...max(0.5, maxScore),
                                step: 0.5
                            ) {
                                Text("调整分值 (±0.5)").font(.caption)
                            }

                            Button("0") { selfScores[item.position] = 0 }
                                .buttonStyle(.bordered).controlSize(.mini)
                            Button("半") { selfScores[item.position] = ((maxScore / 2) * 2).rounded() / 2 }
                                .buttonStyle(.bordered).controlSize(.mini)
                            Button("满") { selfScores[item.position] = maxScore }
                                .buttonStyle(.bordered).controlSize(.mini)
                        }

                        HStack(spacing: 8) {
                            TextField("自评备注（可选）", text: noteBinding)
                                .textFieldStyle(.roundedBorder)
                                .font(.caption)
                            Button("保存") {
                                Task {
                                    await saveSelfEvaluation(
                                        item,
                                        score: selfScores[item.position] ?? item.selfScore ?? 0,
                                        note: selfNotes[item.position] ?? item.selfNote ?? ""
                                    )
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                }
            }
        }
    }

    // Full Paper Review mode: inline question images + user_answer + expandable answer + jump to Practice/Grading
    private func fullPaperReviewSection(_ p: ExamPaperSummary) -> some View {
        VStack(spacing: 14) {
            ForEach(p.items ?? []) { item in
                AdaptiveGlassCard(cornerRadius: 14) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Q\(item.position) · \(item.resolvedLabel)").font(.headline)
                                Text(item.resolvedDocument).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            QuestionStateBadge(state: item.resolvedMasteryState)
                        }

                        PaperReviewItemMediaCard(
                            item: item,
                            workspace: workspace,
                            expandAnswerByDefault: false
                        )

                        if let ans = item.userAnswer, !ans.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("我的卷面作答").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                Text(ans).font(.footnote)
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8))
                        }

                        HStack(spacing: 10) {
                            Button("查看批阅") {
                                selectedPos = item.position
                                loadGradingItemFields(p, pos: item.position)
                                mode = "grading"
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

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
                                Label("去刷此题", systemImage: "arrow.right.circle")
                                    .font(.caption.weight(.semibold))
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                }
            }
        }
    }

    private struct SubjectScoreRow: Identifiable {
        let id: String
        let name: String
        let earned: Double
        let total: Double
        var percent: Double { total > 0 ? min(100, earned / total * 100) : 0 }
    }

    private func parseGradingSubjects(_ raw: JSONValue?) -> [SubjectScoreRow] {
        guard let raw else { return [] }
        if let arr = raw.arrayValue {
            return arr.compactMap { entry in
                guard let o = entry.objectValue else { return nil }
                let name = o["subject"]?.stringValue ?? o["label"]?.stringValue ?? o["name"]?.stringValue ?? ""
                let earned = o["earned"]?.doubleValue ?? o["score"]?.doubleValue ?? 0
                let total = o["total"]?.doubleValue ?? o["max_score"]?.doubleValue ?? 0
                guard !name.isEmpty, total > 0 else { return nil }
                return SubjectScoreRow(id: name, name: name, earned: earned, total: total)
            }
        }
        if let obj = raw.objectValue {
            return obj.keys.sorted().compactMap { key in
                guard let o = obj[key]?.objectValue else { return nil }
                let earned = o["earned"]?.doubleValue ?? o["score"]?.doubleValue ?? 0
                let total = o["total"]?.doubleValue ?? o["max_score"]?.doubleValue ?? 0
                guard total > 0 else { return nil }
                return SubjectScoreRow(id: key, name: key, earned: earned, total: total)
            }
        }
        return []
    }

    private func loadReview() async {
        if let loaded = try? await APIClient.shared.request(ExamPaperSummary.self, path: "/api/drill/papers/\(paperUUID)/review/", workspace: workspace) {
            paper = loaded
            for item in loaded.items ?? [] {
                if selfScores[item.position] == nil, let sc = item.selfScore {
                    selfScores[item.position] = sc
                }
                if selfNotes[item.position] == nil, let sn = item.selfNote {
                    selfNotes[item.position] = sn
                }
            }
            loadGradingItemFields(loaded, pos: selectedPos)
        }
    }

    private func loadGradingItemFields(_ p: ExamPaperSummary, pos: Int) {
        let itemsArr = p.grading?["items"]?.arrayValue ?? []
        let row = itemsArr.first(where: { $0.objectValue?["position"]?.intValue == pos })?.objectValue
        editUserAnswer = row?["user_answer"]?.stringValue ?? ""
        editReference = row?["reference"]?.stringValue ?? ""
        editNote = row?["note"]?.stringValue ?? ""
        editPriority = row?["priority"]?.stringValue ?? ""
        editVerification = row?["verification"]?.stringValue ?? ""
        origValues = [
            "user_answer": editUserAnswer,
            "reference": editReference,
            "note": editNote,
            "priority": editPriority,
            "verification": editVerification,
        ]
    }

    private func saveGradingItem(_ item: ExamPaperItemPayload) async {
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
            feedback = "无字段改动"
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
            origValues = current
            gradingEditMode = false
            feedback = "第 \(item.position) 题批阅已保存"
        } catch {
            feedback = "保存失败：\(error.localizedDescription)"
        }
    }

    private func saveSelfEvaluation(_ item: ExamPaperItemPayload, score: Double, note: String) async {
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
        feedback = "第 \(item.position) 题自评分（\(String(format: "%.1f", score)) 分）已保存"
        await loadReview()
    }
}

/// Lazy-loaded Original Question + Answer images for PaperReviewView (Grading & Full Paper modes).
private struct PaperReviewItemMediaCard: View {
    let item: ExamPaperItemPayload
    let workspace: LearningWorkspace
    let expandAnswerByDefault: Bool

    @State private var questionImages: [UIImage] = []
    @State private var answerImages: [UIImage] = []
    @State private var showAnswer: Bool = false
    @State private var isLoadingQ: Bool = false
    @State private var isLoadingA: Bool = false

    var body: some View {
        AdaptiveGlassCard(cornerRadius: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("原题 · \(item.resolvedLabel)")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Button(showAnswer ? "收起标答" : "展开标答") {
                        withAnimation { showAnswer.toggle() }
                        if showAnswer && answerImages.isEmpty {
                            Task { await loadAnswer() }
                        }
                    }
                    .font(.caption.weight(.medium))
                }

                if isLoadingQ && questionImages.isEmpty {
                    ProgressView("加载原题图…").frame(maxWidth: .infinity).padding(.vertical, 16)
                } else if !questionImages.isEmpty {
                    ForEach(Array(questionImages.enumerated()), id: \.offset) { _, img in
                        Image(uiImage: img)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .background(Color.white)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                } else if !item.resolvedPromptText.isEmpty {
                    KaTeXMarkdownView(markdown: item.resolvedPromptText).frame(minHeight: 100)
                }

                if showAnswer {
                    Divider()
                    Text("标准答案").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    if isLoadingA && answerImages.isEmpty {
                        ProgressView("加载标答图…").frame(maxWidth: .infinity).padding(.vertical, 12)
                    }
                    ForEach(Array(answerImages.enumerated()), id: \.offset) { _, img in
                        Image(uiImage: img)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .background(Color.white)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    if !item.resolvedAnswerMarkdown.isEmpty {
                        KaTeXMarkdownView(markdown: item.resolvedAnswerMarkdown).frame(minHeight: 120)
                    }
                }
            }
        }
        .task {
            showAnswer = expandAnswerByDefault
            if questionImages.isEmpty && !item.resolvedQuestionAssets.isEmpty {
                isLoadingQ = true
                questionImages = await MediaDiskCache.shared.loadImagesParallel(assets: item.resolvedQuestionAssets, workspace: workspace)
                isLoadingQ = false
            }
            if expandAnswerByDefault {
                await loadAnswer()
            }
        }
    }

    private func loadAnswer() async {
        guard answerImages.isEmpty, !item.resolvedAnswerAssets.isEmpty else { return }
        isLoadingA = true
        answerImages = await MediaDiskCache.shared.loadImagesParallel(assets: item.resolvedAnswerAssets, workspace: workspace)
        isLoadingA = false
    }
}
