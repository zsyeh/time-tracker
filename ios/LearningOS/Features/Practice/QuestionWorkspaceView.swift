import PencilKit
import SwiftUI
import UIKit

/// iPadOS-first, Apple Pencil-optimized question workspace with 1:1 Web interaction parity:
/// - Lazy loads and caches ONLY opened questions + images + local PencilKit drafts
/// - Supports coordinate-locked Overlay Annotation + side-by-side Multi-Page Scratchpad
/// - Full Protocol-2 wall_v1 timing, K/M/E + 8-code Diagnosis + Primary Error, Reset,
///   Note Visibility Hide/Reveal, Inline ExamTypeEditor, Inline Page-Turn Settings,
///   Scroll Preview (Q), Similar Questions (真题/练习题), Review Plan,
///   1x-8x Image Copy & Drag-and-Drop, Auto-copy Image/Link, StudyTimerGuard, Errata & Shortcuts
public struct QuestionWorkspaceView: View {
    public let workspace: LearningWorkspace
    @State public var questionUUID: String
    @Bindable public var sessionStore: AppSessionStore
    public var specialPracticeBanner: String?
    public var navigationContextParams: [URLQueryItem]
    public var collectionPreviewSource: String?
    public var collectionPreviewParams: [URLQueryItem]
    public var orderedQuestionUUIDs: [String]?
    public var orderedCollectionLabel: String?

    @State private var detail: QuestionDetail?
    @State private var questionImages: [UIImage] = []
    @State private var answerImages: [UIImage] = []
    @State private var isLoading: Bool = false
    @State private var showAnswer: Bool = false
    @State private var isAnswerPanelExpanded: Bool = false
    @State private var showInspector: Bool = UIDevice.current.userInterfaceIdiom == .pad
    @State private var showCompactInspectorSheet: Bool = false
    @State private var showCompactPencilBar: Bool = UIDevice.current.userInterfaceIdiom == .pad
    @State private var showFullscreen: Bool = false
    @State private var showScrollPreview: Bool = false
    @State private var showPageTurnSettings: Bool = false
    @State private var showPageTurnPopover: Bool = false
    @State private var toastMessage: String?

    // Dynamic collection-preview cursor (for Special Practice / Collection Preview walking)
    @State private var previewPositionBanner: String?
    @State private var previewCursorLoaded: Bool = false
    @State private var previewPreviousUUID: String?
    @State private var previewNextUUID: String?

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

    // User State & Diagnosis (Web-exact optional K/M/E + primary error)
    @State private var noteDraft: String = ""
    @State private var noteSaveTask: Task<Void, Never>?
    @State private var noteSaveState: String = "" // "" | "saving" | "saved" | "error"
    @State private var noteRevealedThisQuestion: Bool = false
    @State private var isFavorite: Bool = false
    @State private var reviewLater: Bool = false
    @State private var stateVersion: Int = 0
    @State private var lastAttemptId: Int?
    @State private var isSubmittingAttempt: Bool = false

    @State private var knowledgeLevel: String? = nil
    @State private var methodLevel: String? = nil
    @State private var executionLevel: String? = nil
    @State private var selectedErrorCodes: [String] = []
    @State private var primaryError: String? = nil
    @State private var usedHint: Bool = false
    @State private var viewedAnswerBeforeSubmit: Bool = false

    // Inline ExamTypeEditor
    @State private var examTypeRevision: String? = nil
    @State private var isUpdatingExamType: Bool = false

    // Dialogs & Sheets
    @State private var showStudyTimerAlert: Bool = false
    @State private var pendingAttemptResult: String?
    @State private var showResetConfirm: Bool = false
    @State private var showErratumSheet: Bool = false
    @State private var showSimilarSheet: Bool = false
    @State private var similarKind: String = "past_exam"
    @State private var similarTopic: String = ""
    @State private var similarPastExamCount: Int = 0
    @State private var similarPracticeCount: Int = 0
    @State private var similarLoading: Bool = false
    @State private var similarQuestions: [QuestionSummary] = []

    // iPadOS Enhanced UX State (Reference PiP/Split, Adaptive Inspector, Shortcuts HUD, Note Focus Guard)
    @AppStorage("practice.answer_view_mode") private var answerViewModeRaw: String = ReferenceAnswerDisplayMode.floatingPiP.rawValue
    @State private var workspaceWidth: CGFloat = 1024
    @State private var splitAnswerZoomScale: CGFloat = 1.0
    @State private var splitAnswerZoomRevision: Int = 0
    @State private var showShortcutHUD: Bool = false
    @State private var draftPresence = DraftPresenceStore.shared
    @FocusState private var isNoteEditorFocused: Bool

    @Environment(\.horizontalSizeClass) private var hSizeClass
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openWindow) private var openWindow

    private var answerDisplayMode: ReferenceAnswerDisplayMode {
        ReferenceAnswerDisplayMode(rawValue: answerViewModeRaw) ?? .floatingPiP
    }

    private var answerDisplayModeBinding: Binding<ReferenceAnswerDisplayMode> {
        Binding(
            get: { ReferenceAnswerDisplayMode(rawValue: answerViewModeRaw) ?? .floatingPiP },
            set: { answerViewModeRaw = $0.rawValue }
        )
    }

    private var canShowInlineInspector: Bool {
        hSizeClass == .regular && workspaceWidth >= 760
    }

    private var workspaceDraftScope: String {
        "\(APIClient.shared.cacheScopePrefix)|\(workspace.rawValue)"
    }

    private var workspaceScrubberItems: [ScrubberQuestionItem] {
        guard let uuids = orderedQuestionUUIDs, uuids.count > 1 else { return [] }
        let draftSet = draftPresence.draftUUIDs(for: workspaceDraftScope)
        return uuids.enumerated().map { idx, uuid in
            ScrubberQuestionItem(
                id: uuid,
                index: idx,
                label: "第 \(idx + 1)/\(uuids.count) 题",
                statusColor: uuid == questionUUID ? Color.accentColor : Color.secondary.opacity(0.45),
                hasDraft: draftSet.contains(uuid)
            )
        }
    }

    private var currentScrubberIndex: Int {
        orderedQuestionUUIDs?.firstIndex(of: questionUUID) ?? 0
    }

    private func cycleAnswerDisplayMode() {
        let all = ReferenceAnswerDisplayMode.allCases
        let idx = all.firstIndex(of: answerDisplayMode) ?? 0
        answerViewModeRaw = all[(idx + 1) % all.count].rawValue
        Haptics.selection()
        if !showAnswer {
            showAnswer = true
            viewedAnswerBeforeSubmit = true
            Task { await ensureAnswerAssetsLoaded() }
        }
    }

    private func makeAnnotatedDragProvider() -> NSItemProvider {
        let label = detail?.questionId.map { "Q\($0)" } ?? "question"
        return ImageStitcher.makeQuestionDragItemProvider(
            questionImages: questionImages,
            overlayDrawing: resolvedLiveOverlayDrawing(),
            questionLabel: label,
            includeOverlay: true,
            darkEyeCare: pencilController.draftExportDarkEyeCare,
            scaleMultiplier: CGFloat(sessionStore.copyImageScale)
        )
    }

    // Exact Web error code labels (QuestionView.vue:102-111)
    private let errorCodeList: [(String, String)] = [
        ("A", "知识断层"),
        ("B1", "想不起来"),
        ("B2", "不会启动"),
        ("B3", "不会组合"),
        ("C1", "计算错误"),
        ("C2", "符号/方向/单位"),
        ("C3", "边界/条件错误"),
        ("D", "看解析仍不懂"),
    ]

    public init(
        workspace: LearningWorkspace,
        questionUUID: String,
        sessionStore: AppSessionStore,
        specialPracticeBanner: String? = nil,
        navigationContextParams: [URLQueryItem] = [],
        collectionPreviewSource: String? = nil,
        collectionPreviewParams: [URLQueryItem] = [],
        orderedQuestionUUIDs: [String]? = nil,
        orderedCollectionLabel: String? = nil
    ) {
        self.workspace = workspace
        self._questionUUID = State(initialValue: questionUUID)
        self.sessionStore = sessionStore
        self.specialPracticeBanner = specialPracticeBanner
        self.navigationContextParams = navigationContextParams
        self.collectionPreviewSource = collectionPreviewSource
        self.collectionPreviewParams = collectionPreviewParams
        self.orderedQuestionUUIDs = orderedQuestionUUIDs
        self.orderedCollectionLabel = orderedCollectionLabel
    }

    private var orderedCursor: AgentPushOrderedCursor? {
        guard let list = orderedQuestionUUIDs, !list.isEmpty else { return nil }
        return AgentPushOrderedCursor(
            orderedUUIDs: list,
            currentUUID: questionUUID,
            label: orderedCollectionLabel
        )
    }

    private var draftScope: String {
        "\(APIClient.shared.cacheScopePrefix)|\(workspace.rawValue)"
    }

    private var activeBannerText: String? {
        if let cursorBanner = orderedCursor?.bannerText { return cursorBanner }
        if let dynamic = previewPositionBanner, !dynamic.isEmpty { return dynamic }
        return specialPracticeBanner
    }

    private var nextModeShortLabel: String {
        if orderedCursor != nil { return "本组顺序" }
        if collectionPreviewSource != nil { return "题单顺序" }
        switch sessionStore.nextQuestionMode {
        case "overdue": return "到期复习"
        case "review": return "待复习"
        case "unattempted": return "未做"
        default: return "顺序"
        }
    }

    private var examTypeOptions: [(String, String)] {
        if workspace == .ei {
            return [
                ("choice", "选择题"),
                ("fill", "填空题"),
                ("judgment", "判断题"),
                ("short_answer", "简答题"),
                ("large", "大题"),
                ("unknown", "未分类"),
            ]
        }
        return [
            ("choice", "选择题"),
            ("fill", "填空题"),
            ("large", "解答题"),
        ]
    }

    private func examTypeLabel(_ raw: String?) -> String {
        switch raw {
        case "choice": return "选择题"
        case "fill": return "填空题"
        case "judgment": return "判断题"
        case "short_answer": return "简答题"
        case "large": return workspace == .ei ? "大题" : "解答题"
        default: return "题型"
        }
    }

    public var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                OfflineStatusBanner()
                workspaceContextBar
                if workspaceScrubberItems.count > 1 {
                    QuickQuestionScrubberBar(
                        items: workspaceScrubberItems,
                        currentIndex: currentScrubberIndex,
                        onSelectIndex: { idx in
                            guard let uuids = orderedQuestionUUIDs, uuids.indices.contains(idx) else { return }
                            let target = uuids[idx]
                            if target != questionUUID {
                                switchQuestion(to: target)
                            }
                        }
                    )
                    .padding(.horizontal, 12)
                    .padding(.vertical, 3)
                    .background(.bar)
                    .overlay(alignment: .bottom) { Divider() }
                }
                mainCanvasSplit
            }

            if let toast = toastMessage ?? pencilController.toolSwitchFeedback {
                Text(toast)
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(.ultraThinMaterial, in: Capsule())
                    .shadow(radius: 6)
                    .padding(.bottom, hSizeClass == .compact ? 118 : 74)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            ShortcutCheatSheetHUD(isPresented: $showShortcutHUD)
        }
        .background {
            workspaceDecoupledShortcuts
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { newWidth in
            if abs(newWidth - workspaceWidth) > 2 {
                workspaceWidth = newWidth
            }
        }
        .task(id: workspaceDraftScope) {
            await draftPresence.refresh(scope: workspaceDraftScope)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .pencilHardwareInteraction(controller: pencilController)
        .navigationTitle(detail?.titleText ?? "做题工作台")
        .navigationBarTitleDisplayMode(.inline)
        .inspector(isPresented: Binding(
            get: { canShowInlineInspector && showInspector },
            set: { showInspector = $0 }
        )) {
            inspectorContent
                .inspectorColumnWidth(min: 310, ideal: 350, max: 430)
        }
        .sheet(isPresented: $showCompactInspectorSheet) {
            NavigationStack {
                inspectorContent
                    .navigationTitle("诊断、笔记与翻题设置")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { showCompactInspectorSheet = false }
                        }
                    }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showScrollPreview) {
            NavigationStack {
                CollectionPreviewView(
                    workspace: workspace,
                    source: resolvedPreviewSource(),
                    extraParams: resolvedPreviewParams(),
                    sessionStore: sessionStore,
                    showCloseButton: true,
                    locateUUID: questionUUID,
                    onSelectQuestion: { selectedUUID in
                        showScrollPreview = false
                        if selectedUUID != questionUUID {
                            switchQuestion(to: selectedUUID)
                        }
                    }
                )
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if hSizeClass == .regular {
                    // Group 1: Navigation (< >) + Page-turn policy popover
                    HStack(spacing: 4) {
                        Button { navigatePrevious() } label: {
                            Image(systemName: "chevron.left")
                        }
                        .disabled(preferredPreviousUUID() == nil)
                        .help("上一题 (←)")
                        .ipadHover()

                        Button {
                            showPageTurnPopover = true
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "arrow.left.arrow.right.circle")
                                Text(nextModeShortLabel)
                                    .font(.caption.weight(.medium))
                            }
                        }
                        .help("翻题与刷题设置")
                        .popover(isPresented: $showPageTurnPopover) {
                            VStack(alignment: .leading, spacing: 12) {
                                Text("翻题与刷题设置")
                                    .font(.headline)
                                pageTurnSettingsPopoverBody
                            }
                            .padding(16)
                            .frame(width: 310)
                        }

                        Button { navigateNext() } label: {
                            Image(systemName: "chevron.right")
                        }
                        .disabled(preferredNextUUID() == nil)
                        .help("下一题 (→)")
                        .ipadHover()
                    }

                    // Group 2: View modes (Preview / Fullscreen / Inspector)
                    Button {
                        showScrollPreview = true
                    } label: {
                        Label("题单预览", systemImage: "rectangle.grid.1x2")
                    }
                    .help("题单全局预览 (Q)")
                    .ipadHover()

                    Button {
                        pencilController.dismissFloatingPanel(reactivateCanvas: false)
                        showFullscreen = true
                    } label: {
                        Label("全屏", systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                    .help("全屏专注做题 (P)")
                    .ipadHover()

                    Button {
                        if canShowInlineInspector {
                            showInspector.toggle()
                        } else {
                            showCompactInspectorSheet.toggle()
                        }
                    } label: {
                        Label("侧边栏", systemImage: "sidebar.right")
                    }
                    .help("展开/收起诊断与笔记侧边栏 (⌘I)")
                    .ipadHover()

                    Button {
                        openWindow(value: QuestionWindowTarget(questionUUID: questionUUID, workspace: workspace.rawValue))
                        Haptics.light()
                    } label: {
                        Label("新窗口", systemImage: "macwindow.badge.plus")
                    }
                    .help("在 iPadOS 台前调度 / 分屏新窗口打开本题")
                    .ipadHover()
                } else {
                    Button { navigatePrevious() } label: {
                        Image(systemName: "chevron.left")
                    }
                    .disabled(preferredPreviousUUID() == nil)

                    Button { navigateNext() } label: {
                        Image(systemName: "chevron.right")
                    }
                    .disabled(preferredNextUUID() == nil)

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
                        Button { showScrollPreview = true } label: { Label("题单预览 (Q)", systemImage: "rectangle.grid.1x2") }
                        Button { showPageTurnSettings = true } label: { Label("翻题设置（\(nextModeShortLabel)）", systemImage: "arrow.left.arrow.right.circle") }
                        Button { showFullscreen = true } label: { Label("全屏专注 (P)", systemImage: "arrow.up.left.and.arrow.down.right") }
                        Divider()
                        Button { copyQuestionImage(includeOverlay: false) } label: { Label("复制高清题图", systemImage: "doc.on.doc") }
                        Button { Task { await copyAnnotatedCompositeToClipboard() } } label: { Label("复制含批注图", systemImage: "doc.on.clipboard") }
                        Button { Task { await toggleFavorite() } } label: { Label(isFavorite ? "取消收藏" : "收藏本题", systemImage: isFavorite ? "star.fill" : "star") }
                        Button { Task { await shareCanonicalQuestionLink() } } label: { Label("复制域名分享链接", systemImage: "link") }
                        Divider()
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
                isLoadingAnswerImages: isLoadingAnswerImages,
                overlayDrawing: $overlayDrawing,
                drawingRevision: overlayDrawingRevision,
                pencilController: pencilController,
                timerEngine: timerEngine,
                showAnswer: $showAnswer,
                isFavorite: isFavorite,
                specialPracticeBanner: activeBannerText,
                toastMessage: toastMessage,
                canGoPrevious: preferredPreviousUUID() != nil,
                canGoNext: preferredNextUUID() != nil,
                scrubberItems: workspaceScrubberItems,
                currentScrubberIndex: currentScrubberIndex,
                onJumpToUUID: { target in
                    if target != questionUUID {
                        switchQuestion(to: target)
                    }
                },
                onOverlayChanged: { scheduleOverlaySave($0) },
                onAction: { action in
                    switch action {
                    case .mastered: triggerAttemptSubmission("correct")
                    case .review: triggerAttemptSubmission("review")
                    case .undo: Task { await undoLastAttempt() }
                    case .toggleFavorite: Task { await toggleFavorite() }
                    case .copyImage: copyQuestionImage(includeOverlay: false)
                    case .copyAnnotatedImage: Task { await copyAnnotatedCompositeToClipboard() }
                    case .exportDraft: Task { await exportHandwrittenDraft() }
                    case .previous: navigatePrevious()
                    case .next: navigateNext()
                    }
                }
            )
        }
        .sheet(isPresented: $showPageTurnSettings) {
            NavigationStack {
                Form {
                    pageTurnSettingsFormSections
                }
                .navigationTitle("翻题与刷题设置")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { showPageTurnSettings = false }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showErratumSheet) {
            ErratumComposerSheet { kind, desc in
                Task { await submitErratum(kind: kind, description: desc) }
            }
        }
        .sheet(isPresented: $showSimilarSheet) {
            NavigationStack {
                VStack(spacing: 0) {
                    Picker("相似题类型", selection: $similarKind) {
                        Text("真题 (\(similarPastExamCount))").tag("past_exam")
                        Text("练习题 (\(similarPracticeCount))").tag("practice")
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .onChange(of: similarKind) { _, newKind in
                        Task { await loadSimilarQuestions(kind: newKind, openSheet: false) }
                    }

                    if similarLoading {
                        ProgressView("加载相似题…")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if similarQuestions.isEmpty {
                        ContentUnavailableView(
                            "暂无此类相似题",
                            systemImage: "square.stack.3d.up",
                            description: Text(similarTopic.isEmpty ? "当前知识点下没有更多匹配题目" : "知识点：\(similarTopic)")
                        )
                    } else {
                        List(similarQuestions) { q in
                            Button {
                                showSimilarSheet = false
                                switchQuestion(to: q.uuid)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(q.titleText).font(.subheadline.weight(.semibold))
                                        Text(q.documentName).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    QuestionStateBadge(state: q.resolvedState, overdue: q.reviewOverdue == true)
                                }
                            }
                        }
                    }
                }
                .navigationTitle(similarTopic.isEmpty ? "相似题推荐" : "相似题 · \(similarTopic)")
                .navigationBarTitleDisplayMode(.inline)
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
        .confirmationDialog("确定要重置本题作答状态吗？", isPresented: $showResetConfirm, titleVisibility: .visible) {
            Button("重置本题状态", role: .destructive) {
                Task { await submitAttempt(result: "reset") }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将清空本题当前掌握/待复习状态并重新开始本轮计时。")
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
        .onChange(of: showFullscreen) { wasOpen, isOpen in
            if !wasOpen && isOpen {
                // Entering Fullscreen: flush any pending workspace strokes into overlayDrawing first.
                if let live = overlayCanvasRef?.drawing, live != overlayDrawing {
                    overlayDrawing = live
                }
                overlayDrawingRevision += 1
            } else if wasOpen && !isOpen {
                // Exiting Fullscreen: overlayDrawing holds the authoritative latest strokes from Fullscreen.
                // NEVER read from the stale background workspace overlayCanvasRef here!
                overlayDrawingRevision += 1
                flushOverlaySaveImmediately(useLiveWorkspaceCanvas: false)
            }
        }
        .onDisappear {
            flushOverlaySaveImmediately()
            timerEngine.pauseAndStop()
        }
    }

    // MARK: - Unified Slim Context & Primary Action Bar (replaces 2 separate cluttered top bars)

    private var workspaceContextBar: some View {
        HStack(spacing: 8) {
            // Left: Horizontally scrollable question context so Split View narrow widths never clip metadata
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    if let banner = activeBannerText, !banner.isEmpty {
                        Text(banner)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                    }

                    if let d = detail {
                        if let qid = d.questionId {
                            Button {
                                UIPasteboard.general.string = String(qid)
                                Haptics.light()
                                showToast("已复制题目 ID \(qid)")
                            } label: {
                                Text("ID \(qid)")
                                    .font(.caption2.monospacedDigit().weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.primary.opacity(0.06), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .ipadHover()
                        }

                        let docName = d.documentTitle ?? d.document ?? ""
                        let topicName = d.topicTitle ?? d.topic ?? ""
                        let subtitle = [docName, topicName].filter { !$0.isEmpty }.joined(separator: " · ")
                        if !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        // Inline ExamTypeEditor (matches Web ExamTypeEditor.vue)
                        Menu {
                            ForEach(examTypeOptions, id: \.0) { value, title in
                                Button {
                                    Task { await updateExamType(to: value) }
                                } label: {
                                    if d.questionType == value {
                                        Label(title, systemImage: "checkmark")
                                    } else {
                                        Text(title)
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 3) {
                                Text(examTypeLabel(d.questionType))
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.system(size: 8))
                            }
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.primary.opacity(0.06), in: Capsule())
                        }
                        .disabled(isUpdatingExamType)
                        .ipadHover()

                        QuestionStateBadge(state: d.latestResult ?? "unattempted", overdue: d.reviewOverdue == true)
                    }
                }
            }
            .layoutPriority(0)

            Spacer(minLength: 6)

            // Right: Active Question Study Controls (available across all widths, including Split View!)
            HStack(spacing: 6) {
                QuestionTimerBadgeView(timerEngine: timerEngine)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.primary.opacity(0.05), in: Capsule())

                Button {
                    pencilController.showOverlayInk.toggle()
                    Haptics.selection()
                } label: {
                    Image(systemName: pencilController.showOverlayInk ? "eye" : "eye.slash")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(pencilController.showOverlayInk ? .primary : .secondary)
                        .frame(width: 28, height: 26)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                }
                .buttonStyle(.plain)
                .ipadHover()
                .help(pencilController.showOverlayInk ? "隐藏手写笔迹" : "显示手写笔迹")

                if !questionImages.isEmpty {
                    HStack(spacing: 3) {
                        Image(systemName: "hand.draw")
                        if workspaceWidth >= 560 {
                            Text("拖入笔记")
                        }
                    }
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                    .ipadHover()
                    .onDrag { makeAnnotatedDragProvider() }
                    .help("长按拖出原题 + 手写批注高清 PNG 至分屏 GoodNotes / 备忘录")
                }

                // Reference Answer layout switcher (PiP / Right Split / Bottom)
                Menu {
                    ForEach(ReferenceAnswerDisplayMode.allCases) { mode in
                        Button {
                            answerViewModeRaw = mode.rawValue
                            Haptics.selection()
                            if !showAnswer {
                                withAnimation(.snappy(duration: 0.22)) { showAnswer = true }
                                viewedAnswerBeforeSubmit = true
                                Task { await ensureAnswerAssetsLoaded() }
                            }
                        } label: {
                            if answerDisplayMode == mode {
                                Label("\(mode.title)（当前）", systemImage: "checkmark")
                            } else {
                                Label(mode.title, systemImage: mode.systemImage)
                            }
                        }
                    }
                } label: {
                    Image(systemName: answerDisplayMode.systemImage)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(showAnswer ? Color.accentColor : .secondary)
                        .frame(width: 28, height: 26)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                }
                .ipadHover()
                .help("切换参考答案对照模式（悬浮小窗 / 右侧分屏 / 底部展开 · 快捷键 R）")

                // Primary Highlight CTA: Show/Hide Answer (A)
                Button {
                    Haptics.light()
                    withAnimation(.snappy(duration: 0.22)) { showAnswer.toggle() }
                    if showAnswer {
                        viewedAnswerBeforeSubmit = true
                        Task { await ensureAnswerAssetsLoaded() }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: showAnswer ? "eye.slash" : "lightbulb.fill")
                        Text(showAnswer ? "收起答案" : "答案 (A)")
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(showAnswer ? Color.primary : Color.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(
                        showAnswer ? AnyShapeStyle(Color.primary.opacity(0.10)) : AnyShapeStyle(Color.accentColor),
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)
                .ipadHover()
            }
            .layoutPriority(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
        .overlay(alignment: .bottom) {
            Divider()
        }
    }

    // MARK: - Inline Page-Turn Settings Controls

    @ViewBuilder
    private var pageTurnSettingsPopoverBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("翻题范围").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Picker("翻题范围", selection: Binding(
                    get: { sessionStore.nextQuestionMode },
                    set: { val in
                        sessionStore.nextQuestionMode = val
                        Task { await sessionStore.updatePreference(key: "practice.next_mode", value: val) }
                    }
                )) {
                    Text("顺序").tag("sequential")
                    Text("到期").tag("overdue")
                    Text("复习").tag("review")
                    Text("未做").tag("unattempted")
                }
                .pickerStyle(.segmented)
            }

            Toggle("掌握后自动切题", isOn: Binding(
                get: { sessionStore.autoNextOnMastered },
                set: { val in
                    sessionStore.autoNextOnMastered = val
                    Task { await sessionStore.updatePreference(key: "practice.mastered_auto_next", value: val) }
                }
            ))
            .font(.subheadline)

            Toggle("待复习后自动切题", isOn: Binding(
                get: { sessionStore.autoNextOnReview },
                set: { val in
                    sessionStore.autoNextOnReview = val
                    Task { await sessionStore.updatePreference(key: "practice.review_auto_next", value: val) }
                }
            ))
            .font(.subheadline)

            VStack(alignment: .leading, spacing: 4) {
                Text("翻题自动复制").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Picker("翻题自动复制", selection: Binding(
                    get: { sessionStore.copyMode(for: workspace) },
                    set: { val in Task { await sessionStore.setCopyMode(val, for: workspace) } }
                )) {
                    Text("关闭").tag("off")
                    Text("复制链接").tag("link")
                    Text("复制题图").tag("image")
                }
                .pickerStyle(.segmented)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("全局学习计时联动").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Picker("学习计时联动", selection: Binding(
                    get: { sessionStore.studyTimerMode(for: workspace) },
                    set: { val in Task { await sessionStore.setStudyTimerMode(val, for: workspace) } }
                )) {
                    Text("提醒").tag("remind")
                    Text("自动开启").tag("auto_start")
                    Text("关闭").tag("off")
                }
                .pickerStyle(.segmented)
            }
        }
    }

    @ViewBuilder
    private var pageTurnSettingsFormSections: some View {
        Section("切题模式") {
            Picker("下一题顺序", selection: Binding(
                get: { sessionStore.nextQuestionMode },
                set: { val in
                    sessionStore.nextQuestionMode = val
                    Task { await sessionStore.updatePreference(key: "practice.next_mode", value: val) }
                }
            )) {
                Text("顺序下一题").tag("sequential")
                Text("下一到期复习题").tag("overdue")
                Text("下一待复习题").tag("review")
                Text("下一未做题").tag("unattempted")
            }

            Toggle("掌握后自动切题", isOn: Binding(
                get: { sessionStore.autoNextOnMastered },
                set: { val in
                    sessionStore.autoNextOnMastered = val
                    Task { await sessionStore.updatePreference(key: "practice.mastered_auto_next", value: val) }
                }
            ))

            Toggle("待复习后自动切题", isOn: Binding(
                get: { sessionStore.autoNextOnReview },
                set: { val in
                    sessionStore.autoNextOnReview = val
                    Task { await sessionStore.updatePreference(key: "practice.review_auto_next", value: val) }
                }
            ))
        }

        Section("翻题自动复制（\(workspace == .ei ? "892 专业课" : "数学 Drill")）") {
            Picker("翻题自动复制", selection: Binding(
                get: { sessionStore.copyMode(for: workspace) },
                set: { val in Task { await sessionStore.setCopyMode(val, for: workspace) } }
            )) {
                Text("关闭").tag("off")
                Text("复制分享链接").tag("link")
                Text("复制高清题图").tag("image")
            }
            .pickerStyle(.segmented)
        }

        Section("学习计时联动（\(workspace == .ei ? "892 专业课" : "数学 Drill")）") {
            Picker("提交时未计时", selection: Binding(
                get: { sessionStore.studyTimerMode(for: workspace) },
                set: { val in Task { await sessionStore.setStudyTimerMode(val, for: workspace) } }
            )) {
                Text("弹窗提醒").tag("remind")
                Text("自动开启").tag("auto_start")
                Text("不联动").tag("off")
            }
            .pickerStyle(.segmented)
        }
    }

    // MARK: - Main Unified Question + Infinite Paper Canvas

    @ViewBuilder
    private var mainCanvasSplit: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                let useFloatingPiP = showAnswer && !questionImages.isEmpty && (answerDisplayMode == .floatingPiP || (answerDisplayMode == .rightSplit && geo.size.width < 680))
                let useRightSplit = showAnswer && !questionImages.isEmpty && answerDisplayMode == .rightSplit && geo.size.width >= 680

                ZStack(alignment: .bottom) {
                    if useRightSplit {
                        HStack(spacing: 0) {
                            questionScrollCanvas(showInlineBottomAnswer: false)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .clipped()
                            Divider()
                            VStack(spacing: 0) {
                                HStack(spacing: 8) {
                                    Label("右侧分屏参考答案", systemImage: "lightbulb.fill")
                                        .font(.caption.weight(.bold))
                                    Spacer()
                                    Button {
                                        if pencilController.presets.contains(where: { $0.id == "preset-red-correction" }) {
                                            pencilController.activeShapeMode = nil
                                            pencilController.selectPreset(id: "preset-red-correction")
                                            pencilController.emitShapeFeedback("已切至红笔订正")
                                        }
                                        Haptics.selection()
                                    } label: {
                                        HStack(spacing: 3) {
                                            Circle().fill(Color.red).frame(width: 7, height: 7)
                                            Text("红笔订正").font(.caption2.weight(.semibold))
                                        }
                                        .foregroundStyle(.red)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 3)
                                        .background(Color.red.opacity(0.12), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                    Button {
                                        withAnimation(.snappy(duration: 0.2)) { showAnswer = false }
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.caption2.weight(.bold))
                                            .frame(width: 24, height: 24)
                                            .background(Color.primary.opacity(0.08), in: Circle())
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(.bar)
                                Divider()
                                ReferenceAnswerContentView(
                                    answerImages: answerImages,
                                    answerMarkdown: detail?.answerMarkdown,
                                    isLoadingAnswerImages: isLoadingAnswerImages,
                                    pencilController: pencilController,
                                    answerZoomScale: $splitAnswerZoomScale,
                                    zoomCommandRevision: $splitAnswerZoomRevision
                                )
                            }
                            .frame(width: min(460, max(290, geo.size.width * 0.42)))
                            .background(Color(uiColor: .secondarySystemGroupedBackground))
                        }
                    } else {
                        questionScrollCanvas(showInlineBottomAnswer: showAnswer && answerDisplayMode == .bottomSplit)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .clipped()
                    }

                    if useFloatingPiP {
                        ReferenceAnswerPiPView(
                            containerSize: geo.size,
                            answerImages: answerImages,
                            answerMarkdown: detail?.answerMarkdown,
                            isLoadingAnswerImages: isLoadingAnswerImages,
                            pencilController: pencilController,
                            displayMode: answerDisplayModeBinding,
                            onClose: {
                                withAnimation(.snappy(duration: 0.2)) { showAnswer = false }
                            }
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(.top, 12)
                        .padding(.trailing, 14)
                        .transition(.scale(scale: 0.94, anchor: .topTrailing).combined(with: .opacity))
                    }

                    if hSizeClass == .regular || showCompactPencilBar {
                        PencilFloatingPanelOverlay(controller: pencilController, bottomPadding: 10)
                    }
                }
            }

            // Flush-bottom docked GoodNotes-style pen bar (zero dead gap at bottom!)
            VStack(spacing: 0) {
                if hSizeClass == .regular || showCompactPencilBar {
                    StudyPencilToolbar(
                        controller: pencilController,
                        canUndo: pencilController.activeCanUndo || (overlayCanvasRef?.undoManager?.canUndo ?? false),
                        canRedo: pencilController.activeCanRedo || (overlayCanvasRef?.undoManager?.canRedo ?? false),
                        onUndo: {
                            overlayCanvasRef?.undoManager?.undo()
                            Haptics.light()
                        },
                        onRedo: {
                            overlayCanvasRef?.undoManager?.redo()
                            Haptics.light()
                        },
                        onClear: {
                            overlayDrawing = PKDrawing()
                            overlayDrawingRevision += 1
                            scheduleOverlaySave(overlayDrawing)
                            Haptics.medium()
                        },
                        onExportDraft: {
                            Task { await exportHandwrittenDraft() }
                        },
                        dragItemProvider: { makeAnnotatedDragProvider() },
                        showPaperPicker: true
                    )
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
                                Text("待复习")
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(Color(red: 0.85, green: 0.52, blue: 0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(isSubmittingAttempt)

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
                        .disabled(isSubmittingAttempt)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial)
                    .overlay(alignment: .top) { Divider() }
                }
            }
        }
    }

    private func questionScrollCanvas(showInlineBottomAnswer: Bool) -> some View {
        VStack(spacing: 0) {
            if let d = detail {
                if !questionImages.isEmpty {
                    // Single native UIKit zooming PKCanvasView with razor-sharp vector ink + infinite paper below question
                    AnnotatedQuestionCanvas(
                        images: questionImages,
                        overlayDrawing: $overlayDrawing,
                        drawingRevision: overlayDrawingRevision,
                        controller: pencilController,
                        bottomContentInset: 24,
                        allowDrawing: true,
                        isActiveSurface: !showFullscreen,
                        infiniteVerticalWriting: true,
                        writingPaperStyle: pencilController.paperStyle,
                        isDarkBackground: colorScheme == .dark,
                        onOverlayChanged: { scheduleOverlaySave($0) },
                        onCanvasReady: { overlayCanvasRef = $0 }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    // Compact bottom answer panel fallback (when user picks bottomSplit mode)
                    if showInlineBottomAnswer {
                        Divider()
                        VStack(spacing: 0) {
                            HStack(spacing: 10) {
                                Label("答案解析", systemImage: "lightbulb.fill")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button {
                                    withAnimation(.snappy(duration: 0.22)) {
                                        isAnswerPanelExpanded.toggle()
                                    }
                                } label: {
                                    Label(
                                        isAnswerPanelExpanded ? "缩小" : "放大",
                                        systemImage: isAnswerPanelExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
                                    )
                                    .font(.caption.weight(.medium))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)

                                Button("收起") {
                                    withAnimation(.snappy(duration: 0.22)) { showAnswer = false }
                                }
                                .font(.caption.weight(.semibold))
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(.bar)

                            ReferenceAnswerContentView(
                                answerImages: answerImages,
                                answerMarkdown: d.answerMarkdown,
                                isLoadingAnswerImages: isLoadingAnswerImages,
                                pencilController: pencilController,
                                answerZoomScale: $splitAnswerZoomScale,
                                zoomCommandRevision: $splitAnswerZoomRevision
                            )
                        }
                        .frame(height: hSizeClass == .regular ? (isAnswerPanelExpanded ? 460 : 300) : (isAnswerPanelExpanded ? 360 : 230))
                        .background(Color(uiColor: .secondarySystemGroupedBackground))
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                } else if let text = d.promptText, !text.isEmpty {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            AdaptiveGlassCard {
                                KaTeXMarkdownView(markdown: text)
                                    .frame(minHeight: 220)
                            }
                            if showAnswer {
                                if let md = d.answerMarkdown, !md.isEmpty {
                                    AdaptiveGlassCard {
                                        KaTeXMarkdownView(markdown: md)
                                            .frame(minHeight: 200)
                                    }
                                } else {
                                    Text("本题暂无答案解析。").font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.bottom, 100)
                    }
                } else if isLoading {
                    ProgressView("按需加载题干与题图…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ContentUnavailableView("暂无题干内容", systemImage: "doc.questionmark")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else if isLoading {
                ProgressView("按需加载题目…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Spacer()
            }
        }
    }

    // MARK: - Inspector (Apple HIG + 1:1 Web Interaction Parity)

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
                            .disabled(isSubmittingAttempt)
                            .ipadHover()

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
                                .background(Color(red: 0.85, green: 0.52, blue: 0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .disabled(isSubmittingAttempt)
                            .ipadHover()
                        }

                        HStack(spacing: 8) {
                            compactInspectorTile(
                                icon: isFavorite ? "star.fill" : "star",
                                title: isFavorite ? "已收藏" : "收藏",
                                tint: isFavorite ? .orange : .secondary,
                                active: isFavorite
                            ) { Task { await toggleFavorite() } }
                            .ipadHover()

                            compactInspectorTile(
                                icon: reviewLater ? "bookmark.fill" : "bookmark",
                                title: "稍后复习",
                                tint: reviewLater ? .indigo : .secondary,
                                active: reviewLater
                            ) { Task { await toggleReviewLater() } }
                            .ipadHover()

                            compactInspectorTile(
                                icon: "arrow.uturn.backward",
                                title: "撤销",
                                tint: .secondary,
                                active: false
                            ) { Task { await undoLastAttempt() } }
                            .ipadHover()
                        }
                    }
                }

                // 2. Notes Card (with Web-exact "隐藏笔记" visibility toggle + save status)
                AdaptiveGlassCard(cornerRadius: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Text("笔记")
                                .font(.subheadline.weight(.semibold))
                            if noteSaveState == "saving" {
                                Text("保存中…").font(.caption2).foregroundStyle(.secondary)
                            } else if noteSaveState == "saved" {
                                Text("已保存").font(.caption2).foregroundStyle(.green)
                            }
                            Spacer()
                            Button {
                                let nextHidden = !sessionStore.notesHidden(for: workspace)
                                sessionStore.setNotesHidden(nextHidden, for: workspace)
                                noteRevealedThisQuestion = !nextHidden
                            } label: {
                                Label(
                                    sessionStore.notesHidden(for: workspace) ? "默认隐藏" : "隐藏笔记",
                                    systemImage: sessionStore.notesHidden(for: workspace) ? "eye.slash" : "eye"
                                )
                                .font(.caption2.weight(.medium))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)

                            Button("保存") { Task { await saveStateNow() } }
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.tint)
                        }

                        if sessionStore.notesHidden(for: workspace) && !noteRevealedThisQuestion && !noteDraft.isEmpty {
                            Button {
                                withAnimation { noteRevealedThisQuestion = true }
                            } label: {
                                HStack {
                                    Image(systemName: "eye.slash")
                                    Text("笔记已隐藏 · 点击显示")
                                }
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 28)
                                .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        } else {
                            TextEditor(text: $noteDraft)
                                .focused($isNoteEditorFocused)
                                .font(.subheadline)
                                .scrollContentBackground(.hidden)
                                .frame(minHeight: 106)
                                .padding(8)
                                .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .onChange(of: noteDraft) { _, _ in scheduleNoteSave() }
                        }
                    }
                }

                // 3. Collapsible Compact Diagnosis Card (Web-exact optional K/M/E + 8 Error Codes + Primary Error)
                AdaptiveGlassCard(cornerRadius: 16) {
                    DisclosureGroup(isExpanded: $showDiagnosisExpanded) {
                        VStack(alignment: .leading, spacing: 10) {
                            optionalKMESelectorRow(label: "知识", selection: $knowledgeLevel, options: [("K0", "盲区"), ("K1", "模糊"), ("K2", "清晰")])
                            optionalKMESelectorRow(label: "方法", selection: $methodLevel, options: [("M0", "无思路"), ("M1", "需提示"), ("M2", "独立")])
                            optionalKMESelectorRow(label: "执行", selection: $executionLevel, options: [("E0", "失误"), ("E1", "磕绊"), ("E2", "稳准")])

                            Divider()

                            Text("错因标签（待复习提交时记录）")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)

                            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                                ForEach(errorCodeList, id: \.0) { code, label in
                                    let active = selectedErrorCodes.contains(code)
                                    let isPrimary = primaryError == code
                                    Button {
                                        toggleErrorCode(code)
                                    } label: {
                                        HStack(spacing: 4) {
                                            Text(code).font(.caption2.bold().monospaced())
                                            Text(label).font(.caption2).lineLimit(1)
                                            Spacer(minLength: 0)
                                            if isPrimary {
                                                Image(systemName: "star.fill")
                                                    .font(.system(size: 9))
                                                    .foregroundStyle(.orange)
                                            }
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

                            if selectedErrorCodes.count > 1 {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("主错因").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                                    HStack(spacing: 6) {
                                        ForEach(selectedErrorCodes, id: \.self) { code in
                                            let isPrimary = primaryError == code
                                            Button {
                                                primaryError = code
                                            } label: {
                                                Text(code)
                                                    .font(.caption2.bold().monospaced())
                                                    .padding(.horizontal, 8)
                                                    .padding(.vertical, 4)
                                                    .background(
                                                        isPrimary ? Color.orange : Color(uiColor: .tertiarySystemGroupedBackground),
                                                        in: Capsule()
                                                    )
                                                    .foregroundStyle(isPrimary ? .white : .primary)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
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
                            Text(diagnosisSummaryBadge)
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

                // 5. Export, Similar Questions & Maintenance (Clear Visual Grouping, Zero Nav Duplication)
                AdaptiveGlassCard(cornerRadius: 16) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("导出与延伸")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        HStack(spacing: 8) {
                            compactInspectorTile(icon: "photo.on.rectangle", title: "题图 \(Int(sessionStore.copyImageScale))×", tint: .blue, active: false) {
                                copyQuestionImage(includeOverlay: false)
                            }
                            compactInspectorTile(icon: "pencil.and.outline", title: "含批注图", tint: .indigo, active: false) {
                                Task { await copyAnnotatedCompositeToClipboard() }
                            }
                            compactInspectorTile(icon: "link", title: "分享链接", tint: .teal, active: false) {
                                Task { await shareCanonicalQuestionLink() }
                            }
                        }

                        Button {
                            Task { await loadSimilarQuestions(kind: similarKind, openSheet: true) }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "square.stack.3d.up.fill")
                                    .font(.subheadline)
                                    .foregroundStyle(.purple)
                                Text("相似题推荐（真题 / 练习题）")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        Divider().padding(.vertical, 2)

                        HStack(spacing: 12) {
                            Button {
                                showErratumSheet = true
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "exclamationmark.bubble")
                                    Text("提交勘误")
                                }
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 4)
                            }
                            .buttonStyle(.plain)

                            Button {
                                showResetConfirm = true
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "arrow.counterclockwise.circle")
                                    Text("重置状态")
                                }
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.red)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 4)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(14)
        }
        .background(Color(uiColor: .systemGroupedBackground))
    }

    private var diagnosisSummaryBadge: String {
        let parts = [knowledgeLevel, methodLevel, executionLevel].compactMap { $0 }
        if !parts.isEmpty { return parts.joined(separator: "·") }
        if !selectedErrorCodes.isEmpty { return selectedErrorCodes.joined(separator: ",") }
        return "可选"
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

    private func optionalKMESelectorRow(label: String, selection: Binding<String?>, options: [(String, String)]) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 30, alignment: .leading)
            ForEach(options, id: \.0) { code, desc in
                let isSelected = selection.wrappedValue == code
                Button {
                    selection.wrappedValue = isSelected ? nil : code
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

    private func toggleErrorCode(_ code: String) {
        if let idx = selectedErrorCodes.firstIndex(of: code) {
            selectedErrorCodes.remove(at: idx)
            if primaryError == code {
                primaryError = selectedErrorCodes.first
            }
        } else {
            selectedErrorCodes.append(code)
            if primaryError == nil {
                primaryError = code
            }
        }
    }

    // MARK: - Core Data & Offline Lazy Loading

    private func loadQuestion() async {
        isLoading = true
        showAnswer = false
        viewedAnswerBeforeSubmit = false
        noteRevealedThisQuestion = !sessionStore.notesHidden(for: workspace)
        noteSaveState = ""
        examTypeRevision = nil
        questionImages = []
        answerImages = []
        UserDefaults.standard.set(questionUUID, forKey: "learning_last_opened_\(workspace.rawValue)")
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

        // 4. Refresh collection-preview cursor in parallel if walking a Special Practice / Collection Preview
        async let previewCursorTask: Void = refreshCollectionPreviewCursor()

        // 5. Refresh from primary HTTPS-IP backend when online (parallel question image load; answer assets lazy!)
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
                await performAutoPageTurnCopyIfNeeded()
            }
        } catch {
            if detail == nil {
                showToast("离线且该题尚未打开缓存")
            }
        }
        await previewCursorTask
    }

    private func refreshCollectionPreviewCursor() async {
        guard let source = collectionPreviewSource, !source.isEmpty else { return }
        previewCursorLoaded = false
        let items = collectionPreviewParams.filter { !["source", "limit", "offset", "locate_uuid"].contains($0.name) } + [
            URLQueryItem(name: "source", value: source),
            URLQueryItem(name: "locate_uuid", value: questionUUID),
            URLQueryItem(name: "limit", value: "50"),
            URLQueryItem(name: "offset", value: "0"),
        ]
        if let resp = try? await APIClient.shared.request(
            CollectionPreviewResponse.self,
            path: "/api/drill/collection-preview/",
            queryItems: items,
            workspace: workspace
        ) {
            previewCursorLoaded = true
            previewPreviousUUID = resp.previousEntry?.questionUuid
            previewNextUUID = resp.nextEntry?.questionUuid
            if let located = resp.located {
                let prefix = source == "paper" ? "专练 · " : ""
                previewPositionBanner = "\(prefix)第 \(located.index + 1) / \(max(1, resp.count)) 题"
            }
        }
    }

    private func performAutoPageTurnCopyIfNeeded() async {
        let mode = sessionStore.copyMode(for: workspace)
        if mode == "image" {
            copyQuestionImage(includeOverlay: false)
        } else if mode == "link" {
            await shareCanonicalQuestionLink()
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
            knowledgeLevel = diag.knowledgeLevel
            methodLevel = diag.methodLevel
            executionLevel = diag.executionLevel
            selectedErrorCodes = diag.resolvedErrorCodes
            primaryError = diag.primaryError ?? diag.resolvedErrorCodes.first
            usedHint = diag.usedHint == true
        } else {
            lastAttemptId = nil
            knowledgeLevel = nil
            methodLevel = nil
            executionLevel = nil
            selectedErrorCodes = []
            primaryError = nil
            usedHint = false
        }
    }

    private func applyAttemptResponse(_ resp: AttemptStateResponse) {
        if let id = resp.id { lastAttemptId = id }
        if let v = resp.stateVersion { stateVersion = v }
        if let fav = resp.isFavorite { isFavorite = fav }
        if let rl = resp.reviewLater { reviewLater = rl }
        if var d = detail {
            if let r = resp.latestResult { d.latestResult = r }
            else if resp.state == "unattempted" { d.latestResult = nil }
            if let c = resp.attemptCount { d.attemptCount = c }
            if let od = resp.reviewOverdue { d.reviewOverdue = od }
            if let fav = resp.isFavorite { d.isFavorite = fav }
            if let rl = resp.reviewLater { d.reviewLater = rl }
            if let v = resp.stateVersion { d.stateVersion = v }
            if let plan = resp.reviewPlan { d.reviewPlan = plan }
            if let diag = resp.latestDiagnosis { d.latestDiagnosis = diag }
            if let lt = resp.lastTimeSpentSeconds { d.lastTimeSpentSeconds = lt }
            if let lta = resp.lastTimedAt { d.lastTimedAt = lta }
            detail = d
        }
    }

    // MARK: - Mutations

    private func triggerAttemptSubmission(_ result: String) {
        guard !isSubmittingAttempt else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        let timerMode = sessionStore.studyTimerMode(for: workspace)
        let requiredSubject = workspace == .ei ? "major" : "math"
        let hasMatchingTimer = sessionStore.activeSession?.subject == requiredSubject
        if result != "reset" && !hasMatchingTimer && timerMode == "remind" {
            pendingAttemptResult = result
            showStudyTimerAlert = true
            return
        }
        Task {
            if result != "reset" && !hasMatchingTimer && timerMode == "auto_start" {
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
        isSubmittingAttempt = true
        defer { isSubmittingAttempt = false }
        let submissionKey = UUID().uuidString
        var payload: [String: Any] = [
            "result": result,
            "note": noteDraft,
            "submission_key": submissionKey,
        ]
        if stateVersion > 0 {
            payload["state_version"] = stateVersion
        }
        if result == "correct" || result == "review" {
            payload["used_hint"] = usedHint
            payload["viewed_answer"] = viewedAnswerBeforeSubmit
            payload["is_independent"] = !usedHint && !viewedAnswerBeforeSubmit
            payload["judgement_source"] = "self"
            payload["knowledge_level"] = knowledgeLevel ?? NSNull()
            payload["method_level"] = methodLevel ?? NSNull()
            payload["execution_level"] = executionLevel ?? NSNull()
            if result == "review" {
                payload["error_codes"] = selectedErrorCodes
                payload["primary_error"] = (primaryError ?? selectedErrorCodes.first) ?? NSNull()
            } else {
                payload["error_codes"] = []
                payload["primary_error"] = NSNull()
            }
        }
        for (k, v) in timerEngine.attemptTimingFields() {
            payload[k] = v
        }

        let summaryText: String
        switch result {
        case "correct": summaryText = "提交已掌握"
        case "review": summaryText = "提交待复习"
        default: summaryText = "重置本题状态"
        }

        do {
            let data = try await OfflineSyncEngine.shared.executeOrEnqueue(
                method: "POST",
                path: "/api/drill/questions/\(questionUUID)/attempts/",
                workspace: workspace,
                jsonBody: payload,
                summary: summaryText,
                idempotencyKey: submissionKey
            )
            if let data {
                if let resp = try? JSONDecoder().decode(AttemptStateResponse.self, from: data) {
                    applyAttemptResponse(resp)
                } else if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    if let id = obj["id"] as? Int { lastAttemptId = id }
                    if let v = obj["state_version"] as? Int ?? obj["version"] as? Int { stateVersion = v }
                }
            }

            if result == "reset" {
                knowledgeLevel = nil
                methodLevel = nil
                executionLevel = nil
                selectedErrorCodes = []
                primaryError = nil
                usedHint = false
                viewedAnswerBeforeSubmit = false
                timerEngine.pauseAndStop()
                timerEngine.start(questionUUID: questionUUID, workspace: workspace)
                showToast("已重置本题状态")
                return
            }

            showToast(result == "correct" ? "已标记掌握" : "已标记待复习")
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
            let (data, _) = try await APIClient.shared.requestRaw(method: "DELETE", path: path, workspace: workspace)
            if let resp = try? JSONDecoder().decode(AttemptStateResponse.self, from: data) {
                applyAttemptResponse(resp)
            }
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
        noteSaveState = "saving"
        noteSaveTask = Task {
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            await saveStateNow()
        }
    }

    private func saveStateNow() async {
        noteSaveState = "saving"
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
            noteSaveState = "saved"
        } else {
            noteSaveState = "saved"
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
        await loadQuestion()
    }

    private func updateExamType(to newType: String) async {
        isUpdatingExamType = true
        defer { isUpdatingExamType = false }
        let path = "/api/drill/questions/\(questionUUID)/exam-type/"
        do {
            // Match Web ExamTypeEditor.vue: fetch revision first if needed, then PATCH
            if examTypeRevision == nil {
                if let info = try? await APIClient.shared.request(ExamTypePatchResponse.self, path: path, workspace: workspace) {
                    examTypeRevision = info.classification?.updatedAt
                }
            }
            var body: [String: Any] = ["question_type": newType]
            body["expected_updated_at"] = examTypeRevision ?? NSNull()
            let updated = try await APIClient.shared.request(
                ExamTypePatchResponse.self,
                method: "PATCH",
                path: path,
                workspace: workspace,
                jsonBody: body
            )
            examTypeRevision = updated.classification?.updatedAt
            if var d = detail {
                d.questionType = updated.questionType ?? newType
                d.typeGroup = updated.typeGroup ?? d.typeGroup
                detail = d
            }
            showToast("题型已更新为\(examTypeLabel(newType))")
        } catch {
            showToast("题型更新失败，请重试")
        }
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

    private func resolvedLiveOverlayDrawing() -> PKDrawing {
        if !showFullscreen, let live = overlayCanvasRef?.drawing, live != overlayDrawing {
            overlayDrawing = live
            return live
        }
        return overlayDrawing
    }

    private func flushOverlaySaveImmediately(useLiveWorkspaceCanvas: Bool = true) {
        overlaySaveTask?.cancel()
        let drawing = useLiveWorkspaceCanvas ? resolvedLiveOverlayDrawing() : overlayDrawing
        let uuid = questionUUID
        let scope = draftScope
        Task {
            await PencilDraftStore.shared.saveOverlayDrawing(drawing, scope: scope, questionUUID: uuid)
        }
    }

    private func copyAnnotatedCompositeToClipboard() async {
        let images = questionImages
        let drawing = resolvedLiveOverlayDrawing()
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
            showToast("批注图渲染失败，请重试")
            return
        }
        ImageStitcher.copyToPasteboard(image: img)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        showToast("已复制原题 + 批注图到剪贴板")
    }

    /// Decoupled hardware keyboard shortcuts — active even when inspector is collapsed or in compact Split View,
    /// while safely yielding single-letter keys whenever the Note `TextEditor` is focused!
    private var workspaceDecoupledShortcuts: some View {
        ZStack {
            if !isNoteEditorFocused {
                Button("上一题") { navigatePrevious() }.keyboardShortcut(.leftArrow, modifiers: [])
                Button("下一题") { navigateNext() }.keyboardShortcut(.rightArrow, modifiers: [])
                Button("已掌握") { triggerAttemptSubmission("correct") }.keyboardShortcut("m", modifiers: [])
                Button("待复习") { triggerAttemptSubmission("review") }.keyboardShortcut("n", modifiers: [])
                Button("收藏") { Task { await toggleFavorite() } }.keyboardShortcut("f", modifiers: [])
                Button("撤销判定") { Task { await undoLastAttempt() } }.keyboardShortcut("u", modifiers: [])
                Button("答案") {
                    Haptics.light()
                    withAnimation(.snappy(duration: 0.22)) { showAnswer.toggle() }
                    if showAnswer {
                        viewedAnswerBeforeSubmit = true
                        Task { await ensureAnswerAssetsLoaded() }
                    }
                }.keyboardShortcut("a", modifiers: [])
                Button("对照模式") { cycleAnswerDisplayMode() }.keyboardShortcut("r", modifiers: [])
                Button("题单预览") { showScrollPreview = true }.keyboardShortcut("q", modifiers: [])
                Button("全屏") {
                    pencilController.dismissFloatingPanel(reactivateCanvas: false)
                    showFullscreen = true
                }.keyboardShortcut("p", modifiers: [])
                Button("画笔 1") { pencilController.selectPresetByIndex(0) }.keyboardShortcut("1", modifiers: [])
                Button("画笔 2") { pencilController.selectPresetByIndex(1) }.keyboardShortcut("2", modifiers: [])
                Button("画笔 3") { pencilController.selectPresetByIndex(2) }.keyboardShortcut("3", modifiers: [])
                Button("画笔 4") { pencilController.selectPresetByIndex(3) }.keyboardShortcut("4", modifiers: [])
                Button("画笔 5") { pencilController.selectPresetByIndex(4) }.keyboardShortcut("5", modifiers: [])
                Button("橡皮切换") { pencilController.handlePencilDoubleTap(actionOverride: .switchEraser, bypassDebounce: true) }.keyboardShortcut("e", modifiers: [])
                Button("套索") { pencilController.selectTool(.lasso) }.keyboardShortcut("v", modifiers: [])
                Button("图形模式") { pencilController.toggleShapeMode() }.keyboardShortcut("s", modifiers: [])
            }
            Button("侧边栏") {
                if canShowInlineInspector {
                    showInspector.toggle()
                } else {
                    showCompactInspectorSheet.toggle()
                }
            }.keyboardShortcut("i", modifiers: .command)
            Button("画布撤销") { overlayCanvasRef?.undoManager?.undo() }.keyboardShortcut("z", modifiers: .command)
            Button("画布重做") { overlayCanvasRef?.undoManager?.redo() }.keyboardShortcut("z", modifiers: [.command, .shift])
            Button("关闭浮层") {
                if showShortcutHUD {
                    showShortcutHUD = false
                } else if pencilController.activeFloatingPanel != nil {
                    pencilController.dismissFloatingPanel(reactivateCanvas: true)
                } else if showAnswer {
                    withAnimation(.snappy) { showAnswer = false }
                }
            }.keyboardShortcut(.escape, modifiers: [])
        }
        .frame(width: 0, height: 0)
        .opacity(0.001)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func copyQuestionImage(includeOverlay: Bool) {
        if includeOverlay {
            Task { await copyAnnotatedCompositeToClipboard() }
            return
        }
        guard let base = ImageStitcher.stitchVertically(
            images: questionImages,
            scaleMultiplier: CGFloat(sessionStore.copyImageScale)
        ) else {
            showToast("暂无可复制的题图")
            return
        }
        ImageStitcher.copyToPasteboard(image: base)
        Haptics.light()
        showToast("已复制 \(Int(sessionStore.copyImageScale))× 高清题图")
    }

    private func exportHandwrittenDraft() async {
        let images = questionImages
        let drawing = resolvedLiveOverlayDrawing()
        let includeQuestion = pencilController.draftExportIncludeQuestion
        let darkEyeCare = pencilController.draftExportDarkEyeCare
        let destination = pencilController.draftExportDestination

        if !includeQuestion && drawing.strokes.isEmpty {
            showToast("当前还没有手写笔迹可导出")
            return
        }
        if images.isEmpty && drawing.strokes.isEmpty {
            showToast("暂无可导出的草稿内容")
            return
        }

        let rendered: UIImage? = await Task.detached(priority: .userInitiated) {
            ImageStitcher.renderHandwrittenDraftImage(
                questionImages: images,
                drawing: drawing,
                includeQuestionImages: includeQuestion,
                darkEyeCare: darkEyeCare
            )
        }.value

        guard let image = rendered else {
            showToast("草稿图渲染失败，请重试")
            return
        }

        switch destination {
        case .clipboard:
            ImageStitcher.copyToPasteboard(image: image)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            showToast(includeQuestion ? "已复制草稿图到剪贴板，可直接粘贴给 AI" : "已复制手写笔迹到剪贴板，可直接粘贴给 AI")
        case .photoLibrary:
            do {
                try await ImageStitcher.saveToPhotoLibrary(image: image)
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                showToast("已保存手写草稿图到系统图库")
            } catch {
                showToast(error.localizedDescription)
            }
        }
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

    private func loadSimilarQuestions(kind: String, openSheet: Bool) async {
        similarKind = kind
        similarLoading = true
        if openSheet { showSimilarSheet = true }
        defer { similarLoading = false }
        if let resp = try? await APIClient.shared.request(
            SimilarQuestionsResponse.self,
            path: "/api/drill/questions/\(questionUUID)/similar/",
            queryItems: [URLQueryItem(name: "kind", value: kind)],
            workspace: workspace
        ) {
            similarTopic = resp.topic ?? ""
            similarPastExamCount = resp.counts?.pastExam ?? 0
            similarPracticeCount = resp.counts?.practice ?? 0
            similarQuestions = resp.results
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

    // MARK: - Exact Web Prev/Next Navigation & Scroll Preview Context

    private func resolvedPreviewSource() -> String {
        if let src = collectionPreviewSource, !src.isEmpty { return src }
        if let fromVal = navigationContextParams.first(where: { $0.name == "from" })?.value {
            if fromVal == "paper" { return "paper" }
            if fromVal == "heatmap" || fromVal == "selected-heatmap" || fromVal == "core-heatmap" { return "heatmap" }
            if fromVal.hasSuffix("-selected") { return "selected" }
            if fromVal == "practice" { return "practice" }
            if fromVal == "favorites" { return "favorite" }
            if fromVal == "review-later" { return "review_later" }
            if fromVal == "diagnostics" { return "diagnostics" }
        }
        return "navigation"
    }

    private func resolvedPreviewParams() -> [URLQueryItem] {
        let src = resolvedPreviewSource()
        if !collectionPreviewParams.isEmpty { return collectionPreviewParams }
        var items = navigationContextParams.filter { $0.name != "from" }
        if src == "navigation" {
            items.append(URLQueryItem(name: "navigation_anchor", value: questionUUID))
            items.append(URLQueryItem(name: "navigation_mode", value: sessionStore.nextQuestionMode))
        }
        return items
    }

    private func preferredPreviousUUID() -> String? {
        if let cursor = orderedCursor {
            return cursor.previousUUID
        }
        if collectionPreviewSource != nil && previewCursorLoaded {
            return previewPreviousUUID
        }
        guard let d = detail else { return nil }
        switch sessionStore.nextQuestionMode {
        case "overdue": return d.previousOverdueReviewUuid
        case "review": return d.previousReviewUuid
        case "unattempted": return d.previousUnattemptedQuestionUuid
        default: return d.previousQuestionUuid
        }
    }

    private func preferredNextUUID() -> String? {
        if let cursor = orderedCursor {
            return cursor.nextUUID
        }
        if collectionPreviewSource != nil && previewCursorLoaded {
            return previewNextUUID
        }
        guard let d = detail else { return nil }
        switch sessionStore.nextQuestionMode {
        case "overdue": return d.nextOverdueReviewUuid
        case "review": return d.nextReviewUuid
        case "unattempted": return d.nextUnattemptedQuestionUuid
        default: return d.sequentialNextQuestionUuid ?? d.nextQuestionUuid
        }
    }

    private func emptyNavigationMessage(direction: String) -> String {
        if orderedCursor != nil || collectionPreviewSource != nil {
            return direction == "prev" ? "已经是本组第一题" : "已经是本组最后一题"
        }
        switch sessionStore.nextQuestionMode {
        case "overdue":
            return direction == "prev" ? "当前列表没有上一道到期复习题" : "当前列表没有更多到期复习题"
        case "review":
            return direction == "prev" ? "当前列表没有上一道待复习题" : "当前列表没有更多待复习题"
        case "unattempted":
            return direction == "prev" ? "当前列表没有上一道未做题" : "当前列表没有更多未做题"
        default:
            return direction == "prev" ? "已经是当前列表第一题" : "已经是当前列表最后一题"
        }
    }

    private func navigateNext() {
        if let next = preferredNextUUID() {
            switchQuestion(to: next)
        } else {
            showToast(emptyNavigationMessage(direction: "next"))
        }
    }

    private func navigatePrevious() {
        if let prev = preferredPreviousUUID() {
            switchQuestion(to: prev)
        } else {
            showToast(emptyNavigationMessage(direction: "prev"))
        }
    }

    private func switchQuestion(to uuid: String) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        flushOverlaySaveImmediately()
        timerEngine.pauseAndStop()
        isAnswerPanelExpanded = false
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
