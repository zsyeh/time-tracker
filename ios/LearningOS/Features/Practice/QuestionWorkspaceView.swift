import PencilKit
import SwiftUI
import UIKit

/// iPadOS-first, Apple Pencil-optimized question workspace:
/// - Lazy loads and caches ONLY opened questions + images + local PencilKit drafts
/// - Supports coordinate-locked Overlay Annotation + side-by-side Multi-Page Scratchpad
/// - Full Protocol-2 wall_v1 timing, K/M/E + 8-code Diagnosis, Notes, Review Plan,
///   1x-8x Image Copy & Drag-and-Drop, StudyTimerGuard, Similar Questions, Errata & Shortcuts
public struct QuestionWorkspaceView: View {
    public let workspace: LearningWorkspace
    @State public var questionUUID: String
    @Bindable public var sessionStore: AppSessionStore
    public var specialPracticeBanner: String?
    public var navigationContextParams: [URLQueryItem]

    @State private var detail: QuestionDetail?
    @State private var questionImages: [UIImage] = []
    @State private var answerImages: [UIImage] = []
    @State private var isLoading: Bool = false
    @State private var showAnswer: Bool = false
    @State private var showInspector: Bool = UIDevice.current.userInterfaceIdiom == .pad
    @State private var showCompactInspectorSheet: Bool = false
    @State private var showCompactPencilBar: Bool = UIDevice.current.userInterfaceIdiom == .pad
    @State private var showScratchpadSplit: Bool = false
    @State private var showFullscreen: Bool = false
    @State private var toastMessage: String?

    // Apple Pencil Studio state
    @State private var pencilController = PencilToolController()
    @State private var overlayDrawing = PKDrawing()
    @State private var overlayCanvasRef: PKCanvasView?
    @State private var overlaySaveTask: Task<Void, Never>?

    // WallTimer v1
    @State private var timerEngine = WallTimerEngine()

    // User State & Diagnosis
    @State private var noteDraft: String = ""
    @State private var noteSaveTask: Task<Void, Never>?
    @State private var isFavorite: Bool = false
    @State private var reviewLater: Bool = false
    @State private var stateVersion: Int = 0
    @State private var lastAttemptId: Int?

    @State private var knowledgeLevel: String = "K1"
    @State private var methodLevel: String = "M1"
    @State private var executionLevel: String = "E1"
    @State private var selectedErrorCodes: Set<String> = []
    @State private var usedHint: Bool = false
    @State private var viewedAnswerBeforeSubmit: Bool = false

    // Dialogs & Sheets
    @State private var showStudyTimerAlert: Bool = false
    @State private var pendingAttemptResult: String?
    @State private var showErratumSheet: Bool = false
    @State private var showSimilarSheet: Bool = false
    @State private var similarQuestions: [QuestionSummary] = []

    @Environment(\.horizontalSizeClass) private var hSizeClass

    private let errorCodeList: [(String, String)] = [
        ("A", "概念/定义"),
        ("B1", "起手无思路"),
        ("B2", "方法选错"),
        ("B3", "变形卡壳"),
        ("C1", "计算粗心"),
        ("C2", "漏讨论/边界"),
        ("C3", "符号/抄错"),
        ("D", "时间不足"),
    ]

    public init(
        workspace: LearningWorkspace,
        questionUUID: String,
        sessionStore: AppSessionStore,
        specialPracticeBanner: String? = nil,
        navigationContextParams: [URLQueryItem] = []
    ) {
        self.workspace = workspace
        self._questionUUID = State(initialValue: questionUUID)
        self.sessionStore = sessionStore
        self.specialPracticeBanner = specialPracticeBanner
        self.navigationContextParams = navigationContextParams
    }

    private var draftScope: String {
        "\(APIClient.shared.cacheScopePrefix)|\(workspace.rawValue)"
    }

    public var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                OfflineStatusBanner()
                headerControlStrip
                mainCanvasSplit
            }

            if let toast = toastMessage {
                Text(toast)
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(.ultraThinMaterial, in: Capsule())
                    .shadow(radius: 6)
                    .padding(.bottom, 22)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(detail?.titleText ?? "做题工作台")
        .navigationBarTitleDisplayMode(.inline)
        .inspector(isPresented: Binding(
            get: { hSizeClass == .regular && showInspector },
            set: { showInspector = $0 }
        )) {
            inspectorContent
                .inspectorColumnWidth(min: 300, ideal: 340, max: 420)
        }
        .sheet(isPresented: $showCompactInspectorSheet) {
            NavigationStack {
                inspectorContent
                    .navigationTitle("诊断、笔记与工具")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { showCompactInspectorSheet = false }
                        }
                    }
            }
            .presentationDetents([.medium, .large])
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if hSizeClass == .regular {
                    Button {
                        showScratchpadSplit.toggle()
                    } label: {
                        Label("演算草稿", systemImage: showScratchpadSplit ? "rectangle.split.2x1.fill" : "rectangle.split.2x1")
                    }
                    .help("展开/收起独立多页 Apple Pencil 草稿纸")

                    Button {
                        showFullscreen = true
                    } label: {
                        Label("全屏", systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                    .keyboardShortcut("p", modifiers: [])

                    Button {
                        copyQuestionImage(includeOverlay: false)
                    } label: {
                        Label("复制题图", systemImage: "doc.on.doc")
                    }

                    Button {
                        showInspector.toggle()
                    } label: {
                        Label("检查器", systemImage: "sidebar.right")
                    }
                    .keyboardShortcut("i", modifiers: .command)
                } else {
                    Button {
                        showCompactPencilBar.toggle()
                    } label: {
                        Image(systemName: showCompactPencilBar ? "pencil.tip.crop.circle.fill" : "pencil.tip.crop.circle")
                    }

                    Button {
                        showCompactInspectorSheet = true
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                    }

                    Menu {
                        Button { showFullscreen = true } label: { Label("全屏阅读", systemImage: "arrow.up.left.and.arrow.down.right") }
                        Button { showScratchpadSplit.toggle() } label: { Label(showScratchpadSplit ? "收起草稿纸" : "展开草稿纸", systemImage: "rectangle.split.2x1") }
                        Button { copyQuestionImage(includeOverlay: false) } label: { Label("复制高清题图", systemImage: "doc.on.doc") }
                        Button { Task { await toggleFavorite() } } label: { Label(isFavorite ? "取消收藏" : "收藏本题", systemImage: isFavorite ? "star.fill" : "star") }
                        Button { Task { await shareCanonicalQuestionLink() } } label: { Label("复制域名分享链接", systemImage: "link") }
                        Button { showErratumSheet = true } label: { Label("提交勘误", systemImage: "exclamationmark.bubble") }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
        }
        .fullScreenCover(isPresented: $showFullscreen) {
            FullscreenQuestionReaderView(
                workspace: workspace,
                detail: detail,
                questionImages: questionImages,
                answerImages: answerImages,
                overlayDrawing: $overlayDrawing,
                pencilController: pencilController,
                timerEngine: timerEngine,
                showAnswer: $showAnswer,
                isFavorite: isFavorite,
                specialPracticeBanner: specialPracticeBanner,
                onOverlayChanged: { scheduleOverlaySave($0) },
                onAction: { action in
                    switch action {
                    case .mastered: triggerAttemptSubmission("correct")
                    case .review: triggerAttemptSubmission("review")
                    case .undo: Task { await undoLastAttempt() }
                    case .toggleFavorite: Task { await toggleFavorite() }
                    case .copyImage: copyQuestionImage(includeOverlay: false)
                    case .previous: navigatePrevious()
                    case .next: navigateNext()
                    }
                }
            )
        }
        .sheet(isPresented: $showErratumSheet) {
            ErratumComposerSheet { kind, desc in
                Task { await submitErratum(kind: kind, description: desc) }
            }
        }
        .sheet(isPresented: $showSimilarSheet) {
            NavigationStack {
                List(similarQuestions) { q in
                    Button {
                        showSimilarSheet = false
                        switchQuestion(to: q.uuid)
                    } label: {
                        VStack(alignment: .leading) {
                            Text(q.titleText).font(.headline)
                            Text(q.documentName).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .navigationTitle("相似题推荐")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭") { showSimilarSheet = false }
                    }
                }
            }
        }
        .alert("全局学习计时未开启", isPresented: $showStudyTimerAlert) {
            Button("开启计时并提交") {
                Task {
                    await autoStartStudyTimer()
                    if let res = pendingAttemptResult { await submitAttempt(result: res) }
                }
            }
            Button("直接提交（不开启）") {
                if let res = pendingAttemptResult { Task { await submitAttempt(result: res) } }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("检测到当前没有正在进行的\(workspace == .ei ? "892 专业课" : "数学")学习计时，是否顺手开始计时？")
        }
        .task(id: questionUUID) {
            await loadQuestion()
        }
        .onDisappear {
            timerEngine.pauseAndStop()
        }
    }

    // MARK: - Top Control Strip

    private var headerControlStrip: some View {
        HStack(spacing: 10) {
            if let banner = specialPracticeBanner {
                Text(banner)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.accentColor.opacity(0.14), in: Capsule())
            }

            Label(timerEngine.formattedDisplay, systemImage: timerEngine.isOver30MinCap ? "exclamationmark.clock" : "stopwatch")
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(timerEngine.isOver30MinCap ? .orange : .primary)

            if case .conflict(let reason, let canReclaim) = timerEngine.phase {
                Text("冲突: \(reason)").font(.caption2).foregroundStyle(.red)
                if canReclaim {
                    Button("接管计时") { timerEngine.reclaimLease() }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                }
                Button("不计用时") { timerEngine.markOmitTiming() }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
            }

            Spacer()

            Button {
                pencilController.showOverlayInk.toggle()
            } label: {
                Label(pencilController.showOverlayInk ? "隐藏笔迹" : "显示笔迹", systemImage: pencilController.showOverlayInk ? "eye" : "eye.slash")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)

            Button { navigatePrevious() } label: {
                Image(systemName: "chevron.left")
            }
            .disabled(detail?.previousQuestionUuid == nil)
            .keyboardShortcut(.leftArrow, modifiers: [])

            Button { navigateNext() } label: {
                Image(systemName: "chevron.right")
            }
            .disabled(preferredNextUUID() == nil)
            .keyboardShortcut(.rightArrow, modifiers: [])
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
    }

    // MARK: - Main Canvas + Optional Split Scratchpad

    @ViewBuilder
    private var mainCanvasSplit: some View {
        if showScratchpadSplit && hSizeClass == .regular {
            HStack(spacing: 0) {
                questionScrollCanvas
                    .frame(maxWidth: .infinity)
                Divider()
                MultiPageScratchpadView(
                    scope: draftScope,
                    questionUUID: questionUUID,
                    controller: pencilController
                )
                .frame(maxWidth: .infinity)
            }
        } else if showScratchpadSplit {
            VStack(spacing: 0) {
                questionScrollCanvas.frame(maxHeight: .infinity)
                Divider()
                MultiPageScratchpadView(
                    scope: draftScope,
                    questionUUID: questionUUID,
                    controller: pencilController
                )
                .frame(height: 360)
            }
        } else {
            questionScrollCanvas
        }
    }

    private var questionScrollCanvas: some View {
        ZStack(alignment: .bottom) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let d = detail {
                        HStack {
                            Text(d.documentTitle ?? d.document ?? "")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            if let topic = d.topicTitle ?? d.topic, !topic.isEmpty {
                                Text("· \(topic)").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            QuestionStateBadge(state: d.latestResult ?? "unattempted", overdue: d.reviewOverdue == true)
                        }
                        .padding(.horizontal, 14)
                        .padding(.top, 10)

                        if !questionImages.isEmpty {
                            AnnotatedQuestionCanvas(
                                images: questionImages,
                                overlayDrawing: $overlayDrawing,
                                controller: pencilController,
                                onOverlayChanged: { scheduleOverlaySave($0) },
                                onCanvasReady: { overlayCanvasRef = $0 }
                            )
                            .frame(minHeight: 420)
                        } else if let text = d.promptText, !text.isEmpty {
                            AdaptiveGlassCard {
                                KaTeXMarkdownView(markdown: text)
                                    .frame(minHeight: 220)
                            }
                            .padding(.horizontal, 14)
                        } else if isLoading {
                            ProgressView("按需加载题干与题图…")
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 60)
                        }

                        // Answer Reveal Card
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Button {
                                    withAnimation { showAnswer.toggle() }
                                    if showAnswer { viewedAnswerBeforeSubmit = true }
                                } label: {
                                    Label(showAnswer ? "隐藏答案解析" : "查看答案解析 (A)", systemImage: showAnswer ? "eye.slash" : "lightbulb")
                                        .font(.subheadline.weight(.semibold))
                                }
                                .buttonStyle(.borderedProminent)
                                .keyboardShortcut("a", modifiers: [])

                                Spacer()

                                if let stitched = ImageStitcher.stitchVertically(images: questionImages, scaleMultiplier: CGFloat(sessionStore.copyImageScale)) {
                                    Label("拖入笔记软件", systemImage: "hand.draw")
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                                        .draggable(DraggableQuestionImage(image: stitched))
                                }
                            }

                            if showAnswer {
                                ForEach(Array(answerImages.enumerated()), id: \.offset) { _, img in
                                    Image(uiImage: img)
                                        .resizable()
                                        .aspectRatio(contentMode: .fit)
                                        .background(Color.white)
                                        .clipShape(RoundedRectangle(cornerRadius: 10))
                                }
                                if let md = d.answerMarkdown, !md.isEmpty {
                                    AdaptiveGlassCard {
                                        KaTeXMarkdownView(markdown: md)
                                            .frame(minHeight: 200)
                                    }
                                }
                                if answerImages.isEmpty && (d.answerMarkdown?.isEmpty ?? true) {
                                    Text("本题暂无答案解析。").font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.bottom, 86)
                    }
                }
            }

            // Bottom Floating Bar: Pencil Toolbar on iPad / toggled iPhone; One-Handed Action Bar on iPhone
            VStack(spacing: 8) {
                if hSizeClass == .regular || showCompactPencilBar {
                    StudyPencilToolbar(
                        controller: pencilController,
                        canUndo: overlayCanvasRef?.undoManager?.canUndo ?? true,
                        canRedo: overlayCanvasRef?.undoManager?.canRedo ?? true,
                        onUndo: { overlayCanvasRef?.undoManager?.undo() },
                        onRedo: { overlayCanvasRef?.undoManager?.redo() },
                        onClear: {
                            overlayDrawing = PKDrawing()
                            scheduleOverlaySave(overlayDrawing)
                        }
                    )
                    .padding(.horizontal, 12)
                }

                if hSizeClass == .compact {
                    HStack(spacing: 8) {
                        Button {
                            withAnimation { showAnswer.toggle() }
                            if showAnswer { viewedAnswerBeforeSubmit = true }
                        } label: {
                            Label(showAnswer ? "原题" : "答案", systemImage: showAnswer ? "doc.plaintext" : "lightbulb")
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)

                        Button {
                            triggerAttemptSubmission("review")
                        } label: {
                            Label("复习", systemImage: "arrow.counterclockwise")
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        .controlSize(.regular)

                        Button {
                            triggerAttemptSubmission("correct")
                        } label: {
                            Label("掌握", systemImage: "checkmark")
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.green)
                        .controlSize(.regular)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .padding(.horizontal, 12)
                }
            }
            .padding(.bottom, 10)
        }
    }

    // MARK: - Inspector (Diagnosis, Actions, Notes, Tools)

    private var inspectorContent: some View {
        List {
            Section("快捷判定") {
                HStack(spacing: 8) {
                    Button {
                        triggerAttemptSubmission("correct")
                    } label: {
                        Label("已掌握 (M)", systemImage: "checkmark.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                    .keyboardShortcut("m", modifiers: [])

                    Button {
                        triggerAttemptSubmission("review")
                    } label: {
                        Label("待复习 (N)", systemImage: "arrow.counterclockwise.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .keyboardShortcut("n", modifiers: [])
                }

                HStack(spacing: 8) {
                    Button {
                        Task { await toggleFavorite() }
                    } label: {
                        Label(isFavorite ? "已收藏" : "收藏 (F)", systemImage: isFavorite ? "star.fill" : "star")
                    }
                    .buttonStyle(.bordered)
                    .tint(isFavorite ? .yellow : .secondary)
                    .keyboardShortcut("f", modifiers: [])

                    Button {
                        Task { await toggleReviewLater() }
                    } label: {
                        Label(reviewLater ? "稍后复习" : "标记稍后", systemImage: reviewLater ? "bookmark.fill" : "bookmark")
                    }
                    .buttonStyle(.bordered)

                    Button {
                        Task { await undoLastAttempt() }
                    } label: {
                        Label("撤销", systemImage: "arrow.uturn.backward")
                    }
                    .buttonStyle(.bordered)
                    .keyboardShortcut("u", modifiers: [])
                }
                .font(.caption)
            }

            Section("三维诊断（K/M/E 与错误码）") {
                Picker("知识 K", selection: $knowledgeLevel) {
                    Text("K0 盲区").tag("K0")
                    Text("K1 模糊").tag("K1")
                    Text("K2 清晰").tag("K2")
                }.pickerStyle(.segmented)

                Picker("方法 M", selection: $methodLevel) {
                    Text("M0 无思路").tag("M0")
                    Text("M1 需提示").tag("M1")
                    Text("M2 独立").tag("M2")
                }.pickerStyle(.segmented)

                Picker("执行 E", selection: $executionLevel) {
                    Text("E0 失误").tag("E0")
                    Text("E1 磕绊").tag("E1")
                    Text("E2 稳准").tag("E2")
                }.pickerStyle(.segmented)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 84))], spacing: 6) {
                    ForEach(errorCodeList, id: \.0) { code, label in
                        let active = selectedErrorCodes.contains(code)
                        Button {
                            if active { selectedErrorCodes.remove(code) }
                            else { selectedErrorCodes.insert(code) }
                        } label: {
                            Text("\(code) \(label)")
                                .font(.caption2.weight(.medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5)
                                .background(active ? Color.red.opacity(0.18) : Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                                .foregroundStyle(active ? .red : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }

                Toggle("借助提示", isOn: $usedHint).font(.caption)
            }

            Section("题目笔记（自动本地草稿 + 云端同步）") {
                TextEditor(text: $noteDraft)
                    .frame(minHeight: 130)
                    .onChange(of: noteDraft) { _, _ in scheduleNoteSave() }
                Button("立即保存笔记") { Task { await saveStateNow() } }
                    .font(.caption)
            }

            if let plan = detail?.reviewPlan {
                Section("间隔复习计划") {
                    LabeledContent("状态", value: plan.status ?? "active")
                    if let cp = plan.checkpoint { LabeledContent("节点", value: cp) }
                    if let next = plan.nextReviewAt { LabeledContent("下次复习", value: LearningTime.formatTimestamp(next)) }
                    HStack {
                        Button("延后 3 天") { Task { await updateReviewPlan(action: "snooze", days: 3) } }
                            .buttonStyle(.bordered).controlSize(.mini)
                        Button(plan.status == "paused" ? "恢复" : "暂停") {
                            Task { await updateReviewPlan(action: plan.status == "paused" ? "resume" : "pause", days: nil) }
                        }
                        .buttonStyle(.bordered).controlSize(.mini)
                    }
                }
            }

            Section("工具与规范域名分享") {
                Button { copyQuestionImage(includeOverlay: false) } label: {
                    Label("复制高清题图（\(Int(sessionStore.copyImageScale))×）", systemImage: "photo.on.rectangle")
                }
                Button { copyQuestionImage(includeOverlay: true) } label: {
                    Label("复制「原题 + 手写批注」合并图", systemImage: "pencil.and.outline")
                }
                Button { Task { await shareCanonicalQuestionLink() } } label: {
                    Label("复制规范域名分享链接", systemImage: "link")
                }
                Button { Task { await loadSimilarQuestions() } } label: {
                    Label("查看相似题", systemImage: "square.stack.3d.up")
                }
                Button { showErratumSheet = true } label: {
                    Label("提交勘误反馈", systemImage: "exclamationmark.bubble")
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    // MARK: - Core Data & Offline Lazy Loading

    private func loadQuestion() async {
        isLoading = true
        showAnswer = false
        viewedAnswerBeforeSubmit = false
        questionImages = []
        answerImages = []
        defer { isLoading = false }

        // 1. Always restore local Apple Pencil overlay drawing immediately!
        overlayDrawing = await PencilDraftStore.shared.loadOverlayDrawing(scope: draftScope, questionUUID: questionUUID)

        // 2. Check strictly lazy opened-question cache first (instant offline reopen!)
        if let cached = await SQLiteStore.shared.loadOpenedQuestion(scope: draftScope, uuid: questionUUID) {
            applyDetail(cached)
            await loadAssets(for: cached, cacheOnly: false)
        }

        // 3. Start wall_v1 timer
        timerEngine.start(questionUUID: questionUUID, workspace: workspace)

        // 4. Refresh from primary HTTPS-IP backend when online
        do {
            let (rawData, _) = try await APIClient.shared.requestRaw(
                method: "GET",
                path: "/api/drill/questions/\(questionUUID)/",
                queryItems: navigationContextParams,
                workspace: workspace
            )
            if let fresh = try? JSONDecoder().decode(QuestionDetail.self, from: rawData) {
                applyDetail(fresh)
                // Save opened question to SQLite lazy cache!
                await SQLiteStore.shared.saveOpenedQuestion(scope: draftScope, uuid: questionUUID, detailData: rawData)
                await loadAssets(for: fresh, cacheOnly: false)
                if sessionStore.autoCopyMode == "image" {
                    copyQuestionImage(includeOverlay: false)
                }
            }
        } catch {
            if detail == nil {
                showToast("离线且该题尚未打开缓存")
            }
        }
    }

    private func applyDetail(_ d: QuestionDetail) {
        detail = d
        noteDraft = d.note ?? ""
        isFavorite = d.isFavorite ?? false
        reviewLater = d.reviewLater ?? false
        stateVersion = d.stateVersion ?? 0
        if let diag = d.latestDiagnosis {
            lastAttemptId = diag.id
            knowledgeLevel = diag.knowledgeLevel ?? "K1"
            methodLevel = diag.methodLevel ?? "M1"
            executionLevel = diag.executionLevel ?? "E1"
            selectedErrorCodes = Set(diag.resolvedErrorCodes)
        }
    }

    private func loadAssets(for d: QuestionDetail, cacheOnly: Bool) async {
        var qImgs: [UIImage] = []
        for asset in d.questionAssets ?? [] {
            if cacheOnly, let cached = await MediaDiskCache.shared.cachedImage(assetID: asset.id, workspace: workspace) {
                qImgs.append(cached)
            } else if let img = try? await MediaDiskCache.shared.loadImage(asset: asset, workspace: workspace) {
                qImgs.append(img)
            }
        }
        questionImages = qImgs

        var aImgs: [UIImage] = []
        for asset in d.answerAssets ?? [] {
            if cacheOnly, let cached = await MediaDiskCache.shared.cachedImage(assetID: asset.id, workspace: workspace) {
                aImgs.append(cached)
            } else if let img = try? await MediaDiskCache.shared.loadImage(asset: asset, workspace: workspace) {
                aImgs.append(img)
            }
        }
        answerImages = aImgs
    }

    // MARK: - Mutations

    private func triggerAttemptSubmission(_ result: String) {
        let requiredSubject = workspace == .ei ? "major" : "math"
        let hasMatchingTimer = sessionStore.activeSession?.subject == requiredSubject
        if !hasMatchingTimer && sessionStore.studyTimerMode == "remind" {
            pendingAttemptResult = result
            showStudyTimerAlert = true
            return
        }
        Task {
            if !hasMatchingTimer && sessionStore.studyTimerMode == "auto_start" {
                await autoStartStudyTimer()
            }
            await submitAttempt(result: result)
        }
    }

    private func autoStartStudyTimer() async {
        let subject = workspace == .ei ? "major" : "math"
        if let data = try? await OfflineSyncEngine.shared.executeOrEnqueue(
            method: "POST",
            path: "/api/sessions/",
            jsonBody: ["subject": subject],
            summary: "自动开始学习计时"
        ), let resp = try? JSONDecoder().decode(StartSessionResponse.self, from: data) {
            sessionStore.activeSession = resp.session
        }
    }

    private func submitAttempt(result: String) async {
        let submissionKey = UUID().uuidString
        var payload: [String: Any] = [
            "result": result,
            "note": noteDraft,
            "state_version": stateVersion,
            "knowledge_level": knowledgeLevel,
            "method_level": methodLevel,
            "execution_level": executionLevel,
            "used_hint": usedHint,
            "viewed_answer": viewedAnswerBeforeSubmit,
            "is_independent": !usedHint && !viewedAnswerBeforeSubmit,
            "error_codes": Array(selectedErrorCodes),
            "submission_key": submissionKey,
        ]
        if let primary = selectedErrorCodes.first {
            payload["primary_error"] = primary
        }
        for (k, v) in timerEngine.attemptTimingFields() {
            payload[k] = v
        }

        do {
            let data = try await OfflineSyncEngine.shared.executeOrEnqueue(
                method: "POST",
                path: "/api/drill/questions/\(questionUUID)/attempts/",
                workspace: workspace,
                jsonBody: payload,
                summary: result == "correct" ? "提交已掌握" : "提交待复习",
                idempotencyKey: submissionKey
            )
            if let data, let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let id = obj["id"] as? Int { lastAttemptId = id }
                if let v = obj["version"] as? Int { stateVersion = v }
            }
            showToast(result == "correct" ? "已记录：掌握" : "已记录：待复习")
            if (result == "correct" && sessionStore.autoNextOnMastered) || (result == "review" && sessionStore.autoNextOnReview) {
                navigateNext()
            }
        } catch {
            showToast("提交失败：\(error.localizedDescription)")
        }
    }

    private func undoLastAttempt() async {
        var path = "/api/drill/questions/\(questionUUID)/attempts/"
        if let id = lastAttemptId { path += "?expected_attempt_id=\(id)" }
        do {
            try await APIClient.shared.requestEmpty(method: "DELETE", path: path, workspace: workspace)
            lastAttemptId = nil
            showToast("已撤销最近一次作答")
            await loadQuestion()
        } catch {
            showToast("撤销失败：\(error.localizedDescription)")
        }
    }

    private func toggleFavorite() async {
        isFavorite.toggle()
        await saveStateNow()
        showToast(isFavorite ? "已收藏本题" : "已取消收藏")
    }

    private func toggleReviewLater() async {
        reviewLater.toggle()
        await saveStateNow()
        showToast(reviewLater ? "已加入稍后复习" : "已移出稍后复习")
    }

    private func scheduleNoteSave() {
        noteSaveTask?.cancel()
        noteSaveTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            await saveStateNow()
        }
    }

    private func saveStateNow() async {
        let body: [String: Any] = [
            "note": noteDraft,
            "is_favorite": isFavorite,
            "review_later": reviewLater,
            "version": stateVersion,
        ]
        if let data = try? await OfflineSyncEngine.shared.executeOrEnqueue(
            method: "POST",
            path: "/api/drill/questions/\(questionUUID)/state/",
            workspace: workspace,
            jsonBody: body,
            summary: "保存题目笔记与状态"
        ), let resp = try? JSONDecoder().decode(QuestionStatePayload.self, from: data) {
            stateVersion = resp.version
        }
    }

    private func updateReviewPlan(action: String, days: Int?) async {
        var body: [String: Any] = ["action": action]
        if let days { body["days"] = days }
        _ = try? await OfflineSyncEngine.shared.executeOrEnqueue(
            method: "PATCH",
            path: "/api/drill/questions/\(questionUUID)/review-plan/",
            workspace: workspace,
            jsonBody: body,
            summary: "调整复习计划"
        )
        showToast("复习计划已更新")
    }

    private func scheduleOverlaySave(_ drawing: PKDrawing) {
        overlaySaveTask?.cancel()
        let uuid = questionUUID
        let scope = draftScope
        overlaySaveTask = Task {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            await PencilDraftStore.shared.saveOverlayDrawing(drawing, scope: scope, questionUUID: uuid)
        }
    }

    private func copyQuestionImage(includeOverlay: Bool) {
        guard let base = ImageStitcher.stitchVertically(
            images: questionImages,
            scaleMultiplier: CGFloat(sessionStore.copyImageScale)
        ) else {
            showToast("暂无可复制的题图")
            return
        }
        let finalImg: UIImage
        if includeOverlay {
            let canvasSize = overlayCanvasRef?.bounds.size ?? base.size
            finalImg = ImageStitcher.compositeWithDrawing(baseImage: base, overlayDrawing: overlayDrawing, canvasSize: canvasSize)
        } else {
            finalImg = base
        }
        ImageStitcher.copyToPasteboard(image: finalImg)
        showToast(includeOverlay ? "已复制原题 + 手写批注图" : "已复制 \(Int(sessionStore.copyImageScale))× 高清题图")
    }

    private func shareCanonicalQuestionLink() async {
        if let resp = try? await APIClient.shared.request(
            DrillContentShareResponse.self,
            method: "POST",
            path: "/api/drill/questions/\(questionUUID)/share/",
            workspace: workspace
        ) {
            let canonical = APIClient.shared.canonicalShareURL(rawURL: resp.shareUrl, workspace: workspace)
            UIPasteboard.general.string = canonical
            showToast("已复制域名分享：\(canonical)")
        }
    }

    private func loadSimilarQuestions() async {
        if let resp = try? await APIClient.shared.request(
            [String: JSONValue].self,
            path: "/api/drill/questions/\(questionUUID)/similar/",
            queryItems: [URLQueryItem(name: "kind", value: "past_exam")],
            workspace: workspace
        ), let arr = resp["results"],
           let data = try? JSONEncoder().encode(arr),
           let decoded = try? JSONDecoder().decode([QuestionSummary].self, from: data) {
            similarQuestions = decoded
            showSimilarSheet = true
        }
    }

    private func submitErratum(kind: String, description: String) async {
        _ = try? await OfflineSyncEngine.shared.executeOrEnqueue(
            method: "POST",
            path: "/api/drill/errata/",
            workspace: workspace,
            jsonBody: [
                "question_uuid": questionUUID,
                "kind": kind,
                "description": description,
            ],
            summary: "提交题目勘误"
        )
        showToast("勘误已提交")
    }

    private func preferredNextUUID() -> String? {
        guard let d = detail else { return nil }
        switch sessionStore.nextQuestionMode {
        case "overdue": return d.nextOverdueReviewUuid ?? d.nextQuestionUuid
        case "review": return d.nextReviewUuid ?? d.nextQuestionUuid
        case "unattempted": return d.nextUnattemptedQuestionUuid ?? d.nextQuestionUuid
        default: return d.sequentialNextQuestionUuid ?? d.nextQuestionUuid
        }
    }

    private func navigateNext() {
        if let next = preferredNextUUID() {
            switchQuestion(to: next)
        }
    }

    private func navigatePrevious() {
        if let prev = detail?.previousQuestionUuid {
            switchQuestion(to: prev)
        }
    }

    private func switchQuestion(to uuid: String) {
        timerEngine.pauseAndStop()
        questionUUID = uuid
    }

    private func showToast(_ msg: String) {
        withAnimation { toastMessage = msg }
        Task {
            try? await Task.sleep(for: .milliseconds(1600))
            withAnimation { if toastMessage == msg { toastMessage = nil } }
        }
    }
}

private struct ErratumComposerSheet: View {
    let onSubmit: (String, String) -> Void
    @State private var kind: String = "crop"
    @State private var description: String = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Picker("勘误类型", selection: $kind) {
                    Text("裁图缺损").tag("crop")
                    Text("题干错误").tag("question")
                    Text("答案错误").tag("answer")
                    Text("公式排版").tag("formula")
                    Text("标签/分类").tag("metadata")
                    Text("其他").tag("other")
                }
                Section("详细说明") {
                    TextEditor(text: $description).frame(minHeight: 140)
                }
            }
            .navigationTitle("提交题目勘误")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("提交") {
                        onSubmit(kind, description)
                        dismiss()
                    }
                    .disabled(description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
