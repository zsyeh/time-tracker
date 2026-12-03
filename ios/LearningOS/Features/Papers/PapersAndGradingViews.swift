import Charts
import PencilKit
import SwiftUI
import UIKit

private struct ActiveExamPaperSheetItem: Identifiable {
    let id: String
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
                            Button {
                                activeExamPaper = ActiveExamPaperSheetItem(id: paper.uuid)
                            } label: {
                                Label(paper.status == "completed" ? "查看卷面" : "继续作答", systemImage: "pencil.and.list.clipboard")
                                    .font(.caption.weight(.semibold))
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)

                            if paper.status == "completed" {
                                NavigationLink {
                                    PaperReviewView(workspace: workspace, paperUUID: paper.uuid, sessionStore: sessionStore)
                                } label: {
                                    Label("批阅与回顾", systemImage: "checkmark.seal")
                                        .font(.caption)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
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

// MARK: - Paper Exam Runner (Unified Fullscreen Practice Reader + Answer Lock + Live Countdown + Async Handwriting Sync)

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
        let scoreStr = item.score.map { " · \(String(format: "%.0f", $0))分" } ?? ""
        return "第 \(item.position)/\(total) 题\(scoreStr)"
    }

    @ViewBuilder
    private var examTopBarActions: some View {
        HStack(spacing: 5) {
            Button {
                showExamNavigatorSheet = true
            } label: {
                Image(systemName: "square.grid.2x2")
                    .font(.caption2.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .help("题号导航与试卷工具")

            if !isCompleted {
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
                    examTopBarTrailing: AnyView(examTopBarActions),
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
                            ExamCountdownBadge(
                                startedAt: p.startedAt,
                                completedAt: p.completedAt,
                                durationMinutes: p.durationMinutes ?? 180,
                                isCompleted: isCompleted,
                                fallbackStart: localFallbackStartedAt
                            )
                        }
                    }

                    // Question number grid
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 46), spacing: 8)], spacing: 8) {
                        ForEach(orderedItems) { item in
                            let hasAnswer = item.position == selectedPos
                                ? !userAnswerDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                : (item.userAnswer?.isEmpty == false)
                            Button {
                                showExamNavigatorSheet = false
                                switchPosition(to: item.position)
                            } label: {
                                Text("\(item.position)")
                                    .font(.subheadline.monospacedDigit().weight(.semibold))
                                    .frame(maxWidth: .infinity, minHeight: 36)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(item.position == selectedPos ? .accentColor : (hasAnswer ? .green : .secondary.opacity(0.35)))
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
        flushOverlaySaveImmediately()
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
        flushOverlaySaveImmediately()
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
        flushOverlaySaveImmediately()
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
        // 5-Subject Score Bar Chart (when grading.subjects is present)
        let subjectRows = parseGradingSubjects(p.grading?["subjects"])
        if !subjectRows.isEmpty {
            AdaptiveGlassCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text("分科得分概览").font(.headline)
                    Chart(subjectRows) { row in
                        BarMark(
                            x: .value("科目", row.name),
                            y: .value("得分率", row.percent)
                        )
                        .foregroundStyle(row.percent >= 80 ? Color.green : (row.percent >= 60 ? Color.orange : Color.red))
                        .cornerRadius(5)
                        .annotation(position: .top) {
                            Text("\(String(format: "%.0f", row.earned))/\(String(format: "%.0f", row.total))")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .chartYScale(domain: 0...105)
                    .frame(height: 170)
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
