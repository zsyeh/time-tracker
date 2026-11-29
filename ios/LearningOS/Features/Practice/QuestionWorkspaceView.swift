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
    @State private var overlayDrawingRevision: Int = 0
    @State private var overlayCanvasRef: PKCanvasView?
    @State private var overlaySaveTask: Task<Void, Never>?
    @State private var showDiagnosisExpanded: Bool = false
    @State private var isLoadingAnswerImages: Bool = false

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
                drawingRevision: overlayDrawingRevision,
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
        .onChange(of: showAnswer) { _, isShown in
            if isShown {
                viewedAnswerBeforeSubmit = true
                Task { await ensureAnswerAssetsLoaded() }
            }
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

            QuestionTimerBadgeView(timerEngine: timerEngine)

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
                                drawingRevision: overlayDrawingRevision,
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
                                    if showAnswer {
                                        viewedAnswerBeforeSubmit = true
                                        Task { await ensureAnswerAssetsLoaded() }
                                    }
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: showAnswer ? "eye.slash" : "lightbulb")
                                        Text(showAnswer ? "隐藏答案" : "查看答案 (A)")
                                    }
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 9)
                                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                                .buttonStyle(.plain)
                                .keyboardShortcut("a", modifiers: [])

                                Spacer()

                                if !questionImages.isEmpty && hSizeClass == .regular {
                                    HStack(spacing: 5) {
                                        Image(systemName: "hand.draw")
                                        Text("拖入笔记软件")
                                    }
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
                                    .draggable(DraggableQuestionImage(images: questionImages, scaleMultiplier: CGFloat(sessionStore.copyImageScale)))
                                }
                            }

                            if showAnswer {
                                if isLoadingAnswerImages && answerImages.isEmpty {
                                    ProgressView("加载答案解析图…")
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 24)
                                }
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
                                if !isLoadingAnswerImages && answerImages.isEmpty && (d.answerMarkdown?.isEmpty ?? true) {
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
                            overlayDrawingRevision += 1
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
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.counterclockwise")
                                Text("复习")
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(Color.red, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        Button {
                            triggerAttemptSubmission("correct")
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "checkmark")
                                Text("掌握")
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(Color.green, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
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

    // MARK: - Inspector (Clean Apple HIG iPadOS 26 Design)

    private var inspectorContent: some View {
        ScrollView {
            VStack(spacing: 14) {
                // 1. Primary Verdict & Quick Actions Card
                AdaptiveGlassCard(cornerRadius: 16) {
                    VStack(spacing: 10) {
                        HStack(spacing: 10) {
                            Button {
                                triggerAttemptSubmission("correct")
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "checkmark")
                                        .font(.subheadline.weight(.bold))
                                    Text("已掌握")
                                        .font(.subheadline.weight(.semibold))
                                        .lineLimit(1)
                                }
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .background(Color.green, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .keyboardShortcut("m", modifiers: [])

                            Button {
                                triggerAttemptSubmission("review")
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "arrow.counterclockwise")
                                        .font(.subheadline.weight(.bold))
                                    Text("待复习")
                                        .font(.subheadline.weight(.semibold))
                                        .lineLimit(1)
                                }
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .background(Color.red, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .keyboardShortcut("n", modifiers: [])
                        }

                        HStack(spacing: 8) {
                            compactInspectorTile(
                                icon: isFavorite ? "star.fill" : "star",
                                title: isFavorite ? "已收藏" : "收藏",
                                tint: isFavorite ? .orange : .secondary,
                                active: isFavorite
                            ) { Task { await toggleFavorite() } }
                            .keyboardShortcut("f", modifiers: [])

                            compactInspectorTile(
                                icon: reviewLater ? "bookmark.fill" : "bookmark",
                                title: "稍后复习",
                                tint: reviewLater ? .indigo : .secondary,
                                active: reviewLater
                            ) { Task { await toggleReviewLater() } }

                            compactInspectorTile(
                                icon: "arrow.uturn.backward",
                                title: "撤销",
                                tint: .secondary,
                                active: false
                            ) { Task { await undoLastAttempt() } }
                            .keyboardShortcut("u", modifiers: [])
                        }
                    }
                }

                // 2. Notes Card (always front & center, clean minimalist frame)
                AdaptiveGlassCard(cornerRadius: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("笔记")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Button("保存") { Task { await saveStateNow() } }
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.tint)
                        }
                        TextEditor(text: $noteDraft)
                            .font(.subheadline)
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 110)
                            .padding(8)
                            .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .onChange(of: noteDraft) { _, _ in scheduleNoteSave() }
                    }
                }

                // 3. Collapsible Compact Diagnosis Card (K / M / E + Error Tags)
                AdaptiveGlassCard(cornerRadius: 16) {
                    DisclosureGroup(isExpanded: $showDiagnosisExpanded) {
                        VStack(alignment: .leading, spacing: 10) {
                            kmeSelectorRow(label: "知识", selection: $knowledgeLevel, options: [("K0", "盲区"), ("K1", "模糊"), ("K2", "清晰")])
                            kmeSelectorRow(label: "方法", selection: $methodLevel, options: [("M0", "无思路"), ("M1", "需提示"), ("M2", "独立")])
                            kmeSelectorRow(label: "执行", selection: $executionLevel, options: [("E0", "失误"), ("E1", "磕绊"), ("E2", "稳准")])

                            Divider()

                            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                                ForEach(errorCodeList, id: \.0) { code, label in
                                    let active = selectedErrorCodes.contains(code)
                                    Button {
                                        if active { selectedErrorCodes.remove(code) }
                                        else { selectedErrorCodes.insert(code) }
                                    } label: {
                                        HStack(spacing: 4) {
                                            Text(code).font(.caption2.bold().monospaced())
                                            Text(label).font(.caption2).lineLimit(1)
                                            Spacer(minLength: 0)
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 6)
                                        .background(
                                            active ? Color.red.opacity(0.15) : Color(uiColor: .tertiarySystemGroupedBackground),
                                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        )
                                        .foregroundStyle(active ? .red : .primary)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }

                            Toggle("借助提示完成", isOn: $usedHint)
                                .font(.caption)
                                .tint(.accentColor)
                        }
                        .padding(.top, 10)
                    } label: {
                        HStack {
                            Text("错因诊断")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            Spacer()
                            Text("\(knowledgeLevel)·\(methodLevel)·\(executionLevel)")
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                // 4. Review Plan (only when active)
                if let plan = detail?.reviewPlan {
                    AdaptiveGlassCard(cornerRadius: 16) {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("复习计划").font(.subheadline.weight(.semibold))
                                Spacer()
                                Text(plan.checkpoint ?? plan.status ?? "进行中")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if let next = plan.nextReviewAt {
                                Text("下次复习：\(LearningTime.formatTimestamp(next))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            HStack(spacing: 8) {
                                Button("延后 3 天") { Task { await updateReviewPlan(action: "snooze", days: 3) } }
                                    .buttonStyle(.bordered).controlSize(.small)
                                Button(plan.status == "paused" ? "恢复计划" : "暂停计划") {
                                    Task { await updateReviewPlan(action: plan.status == "paused" ? "resume" : "pause", days: nil) }
                                }
                                .buttonStyle(.bordered).controlSize(.small)
                            }
                        }
                    }
                }

                // 5. Compact 2x2 Utility Actions
                AdaptiveGlassCard(cornerRadius: 16) {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                        compactInspectorTile(icon: "photo.on.rectangle", title: "复制 \(Int(sessionStore.copyImageScale))× 题图", tint: .blue, active: false) {
                            copyQuestionImage(includeOverlay: false)
                        }
                        compactInspectorTile(icon: "pencil.and.outline", title: "含批注复制", tint: .indigo, active: false) {
                            copyQuestionImage(includeOverlay: true)
                        }
                        compactInspectorTile(icon: "link", title: "域名分享", tint: .teal, active: false) {
                            Task { await shareCanonicalQuestionLink() }
                        }
                        compactInspectorTile(icon: "square.stack.3d.up", title: "相似题", tint: .purple, active: false) {
                            Task { await loadSimilarQuestions() }
                        }
                    }
                    Button {
                        showErratumSheet = true
                    } label: {
                        HStack {
                            Image(systemName: "exclamationmark.bubble")
                            Text("提交题目勘误")
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 8)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(14)
        }
        .background(Color(uiColor: .systemGroupedBackground))
    }

    private func compactInspectorTile(icon: String, title: String, tint: Color, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(active ? tint : .primary)
                Text(title)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(active ? tint : .secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(
                active ? tint.opacity(0.14) : Color(uiColor: .tertiarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
        }
        .buttonStyle(.plain)
    }

    private func kmeSelectorRow(label: String, selection: Binding<String>, options: [(String, String)]) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 30, alignment: .leading)
            ForEach(options, id: \.0) { code, desc in
                let isSelected = selection.wrappedValue == code
                Button {
                    selection.wrappedValue = code
                } label: {
                    Text("\(code) \(desc)")
                        .font(.caption2.weight(isSelected ? .semibold : .regular))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(
                            isSelected ? Color.accentColor : Color(uiColor: .tertiarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                        .foregroundStyle(isSelected ? .white : .primary)
                }
                .buttonStyle(.plain)
            }
        }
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
        overlayDrawingRevision += 1

        // 2. Check strictly lazy opened-question cache first (instant offline reopen!)
        if let cached = await SQLiteStore.shared.loadOpenedQuestion(scope: draftScope, uuid: questionUUID) {
            applyDetail(cached)
            questionImages = await MediaDiskCache.shared.loadImagesParallel(assets: cached.questionAssets ?? [], workspace: workspace)
        }

        // 3. Start wall_v1 timer
        timerEngine.start(questionUUID: questionUUID, workspace: workspace)

        // 4. Refresh from primary HTTPS-IP backend when online (parallel question image load; answer assets lazy!)
        do {
            let (rawData, _) = try await APIClient.shared.requestRaw(
                method: "GET",
                path: "/api/drill/questions/\(questionUUID)/",
                queryItems: navigationContextParams,
                workspace: workspace
            )
            if let fresh = try? JSONDecoder().decode(QuestionDetail.self, from: rawData) {
                let prevAssetIds = detail?.questionAssets?.map(\.id) ?? []
                let nextAssetIds = fresh.questionAssets?.map(\.id) ?? []
                applyDetail(fresh)
                await SQLiteStore.shared.saveOpenedQuestion(scope: draftScope, uuid: questionUUID, detailData: rawData)
                if questionImages.isEmpty || prevAssetIds != nextAssetIds {
                    questionImages = await MediaDiskCache.shared.loadImagesParallel(assets: fresh.questionAssets ?? [], workspace: workspace)
                }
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

    private func ensureAnswerAssetsLoaded() async {
        guard answerImages.isEmpty, let assets = detail?.answerAssets, !assets.isEmpty else { return }
        isLoadingAnswerImages = true
        answerImages = await MediaDiskCache.shared.loadImagesParallel(assets: assets, workspace: workspace)
        isLoadingAnswerImages = false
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

/// Isolated observer for the 500ms wall-time tick so timer ticks NEVER re-render
/// the parent QuestionWorkspaceView or PKCanvasView while writing with Apple Pencil!
private struct QuestionTimerBadgeView: View {
    let timerEngine: WallTimerEngine

    var body: some View {
        HStack(spacing: 8) {
            Label(timerEngine.formattedDisplay, systemImage: timerEngine.isOver30MinCap ? "exclamationmark.clock" : "stopwatch")
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(timerEngine.isOver30MinCap ? .orange : .primary)

            if case .conflict(let reason, let canReclaim) = timerEngine.phase {
                Text("冲突: \(reason)").font(.caption2).foregroundStyle(.red).lineLimit(1)
                if canReclaim {
                    Button("接管") { timerEngine.reclaimLease() }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                }
                Button("不计") { timerEngine.markOmitTiming() }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
            }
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
