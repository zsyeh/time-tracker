import PencilKit
import SwiftUI
import UIKit

public enum FullscreenQuickAction {
    case mastered
    case review
    case undo
    case toggleFavorite
    case copyImage
    case copyAnnotatedImage
    case exportDraft
    case previous
    case next
}

public enum FullscreenTopBarButton: String, CaseIterable, Codable, Identifiable {
    case prevNext
    case answer
    case referencePiP
    case zoom
    case zoomLock
    case copyAnnotated
    case copyCleanImage
    case exportDraft
    case favorite
    case undoVerdict
    case verdictButtons
    case timer

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .prevNext: return "上 / 下一题 (< >)"
        case .answer: return "答案对照开关 (A)"
        case .referencePiP: return "对照模式切换（悬浮/分屏）(R)"
        case .zoom: return "缩放控制 (- 100% +)"
        case .zoomLock: return "锁定缩放（防手掌误触）(L)"
        case .copyAnnotated: return "复制/拖拽含批注（默认）"
        case .copyCleanImage: return "复制纯题图"
        case .exportDraft: return "导出草稿（剪贴板/图库）"
        case .favorite: return "收藏本题 (F)"
        case .undoVerdict: return "撤销判定 (U)"
        case .verdictButtons: return "掌握 / 待复习 (M / N)"
        case .timer: return "本轮计时显示"
        }
    }

    public static let defaultEnabled: [FullscreenTopBarButton] = [
        .prevNext,
        .answer,
        .referencePiP,
        .zoom,
        .zoomLock,
        .copyAnnotated,
        .favorite,
        .undoVerdict,
        .verdictButtons,
        .timer,
    ]
}

public enum FullscreenTopBarConfigStore {
    private static let key = "learningos.fullscreen.top_bar_buttons.v1"
    private static let zoomLockMigrationKey = "learningos.fullscreen.migrated_zoom_lock_v1"
    private static let referencePiPMigrationKey = "learningos.fullscreen.migrated_reference_pip_v1"
    private static let zoomKey = "learningos.fullscreen.zoom_scale.v1"

    public static func loadEnabled(defaults: UserDefaults = .standard) -> Set<FullscreenTopBarButton> {
        guard let raw = defaults.stringArray(forKey: key) else {
            return Set(FullscreenTopBarButton.defaultEnabled)
        }
        var enabled = Set(raw.compactMap(FullscreenTopBarButton.init(rawValue:)))
        var migrated = false
        if !defaults.bool(forKey: zoomLockMigrationKey) {
            defaults.set(true, forKey: zoomLockMigrationKey)
            enabled.insert(.zoomLock)
            migrated = true
        }
        if !defaults.bool(forKey: referencePiPMigrationKey) {
            defaults.set(true, forKey: referencePiPMigrationKey)
            enabled.insert(.referencePiP)
            migrated = true
        }
        if migrated {
            saveEnabled(enabled, defaults: defaults)
        }
        return enabled
    }

    public static func saveEnabled(_ enabled: Set<FullscreenTopBarButton>, defaults: UserDefaults = .standard) {
        let ordered = FullscreenTopBarButton.allCases.filter { enabled.contains($0) }.map(\.rawValue)
        defaults.set(ordered, forKey: key)
    }

    public static func loadZoomScale(defaults: UserDefaults = .standard) -> CGFloat {
        let val = defaults.double(forKey: zoomKey)
        if val >= 0.4 && val <= 4.0 {
            return CGFloat(val)
        }
        return 1.0
    }

    public static func saveZoomScale(_ scale: CGFloat, defaults: UserDefaults = .standard) {
        let clamped = max(0.4, min(4.0, Double(scale)))
        defaults.set(clamped, forKey: zoomKey)
    }
}

public struct FullscreenQuestionReaderView: View {
    public let workspace: LearningWorkspace
    public let detail: QuestionDetail?
    public let questionImages: [UIImage]
    public let answerImages: [UIImage]
    public var isLoadingAnswerImages: Bool = false
    @Binding public var overlayDrawing: PKDrawing
    public var drawingRevision: Int = 0
    @Bindable public var pencilController: PencilToolController
    public let timerEngine: WallTimerEngine
    @Binding public var showAnswer: Bool
    public let isFavorite: Bool
    public let specialPracticeBanner: String?
    public var toastMessage: String? = nil
    public var canGoPrevious: Bool = true
    public var canGoNext: Bool = true
    public var scrubberItems: [ScrubberQuestionItem] = []
    public var currentScrubberIndex: Int = 0
    public var onJumpToUUID: ((String) -> Void)? = nil
    public let onOverlayChanged: (PKDrawing) -> Void
    public let onAction: (FullscreenQuickAction) -> Void

    @AppStorage("practice.answer_view_mode") private var answerViewModeRaw: String = ReferenceAnswerDisplayMode.floatingPiP.rawValue
    @State private var localDrawingRevision: Int = 0
    @State private var overlayCanvasRef: PKCanvasView?
    @State private var zoomScale: CGFloat = FullscreenTopBarConfigStore.loadZoomScale()
    @State private var externalZoomCommandRevision: Int = 0
    @State private var splitAnswerZoomScale: CGFloat = 1.0
    @State private var splitAnswerZoomRevision: Int = 0
    @State private var enabledButtons: Set<FullscreenTopBarButton> = FullscreenTopBarConfigStore.loadEnabled()
    @State private var showCustomizePopover: Bool = false
    @State private var showShortcutHUD: Bool = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    private var answerDisplayMode: ReferenceAnswerDisplayMode {
        ReferenceAnswerDisplayMode(rawValue: answerViewModeRaw) ?? .floatingPiP
    }

    private var answerDisplayModeBinding: Binding<ReferenceAnswerDisplayMode> {
        Binding(
            get: { ReferenceAnswerDisplayMode(rawValue: answerViewModeRaw) ?? .floatingPiP },
            set: { answerViewModeRaw = $0.rawValue }
        )
    }

    private func cycleAnswerDisplayMode() {
        let all = ReferenceAnswerDisplayMode.allCases
        let idx = all.firstIndex(of: answerDisplayMode) ?? 0
        answerViewModeRaw = all[(idx + 1) % all.count].rawValue
        Haptics.selection()
        if !showAnswer {
            showAnswer = true
        }
    }

    private func makeAnnotatedDragProvider() -> NSItemProvider {
        let live = overlayCanvasRef?.drawing ?? overlayDrawing
        let label = detail?.questionId.map { "Q\($0)" } ?? "question"
        return ImageStitcher.makeQuestionDragItemProvider(
            questionImages: questionImages,
            overlayDrawing: live,
            questionLabel: label,
            includeOverlay: true,
            darkEyeCare: pencilController.draftExportDarkEyeCare,
            scaleMultiplier: 2.0
        )
    }

    private func flushLiveDrawingIfNeeded(forceEvenWhenShowingAnswer: Bool = false) {
        guard (forceEvenWhenShowingAnswer || !showAnswer),
              let live = overlayCanvasRef?.drawing,
              live != overlayDrawing else { return }
        overlayDrawing = live
        onOverlayChanged(live)
    }

    private func dispatchAction(_ action: FullscreenQuickAction) {
        flushLiveDrawingIfNeeded(forceEvenWhenShowingAnswer: true)
        onAction(action)
    }

    private func isEnabled(_ button: FullscreenTopBarButton) -> Bool {
        enabledButtons.contains(button)
    }

    private func updateZoomScale(_ newScale: CGFloat, fromUserButton: Bool = false) {
        let clamped = max(0.4, min(4.0, newScale)).rounded(toPlaces: 2)
        zoomScale = clamped
        FullscreenTopBarConfigStore.saveZoomScale(clamped)
        if fromUserButton {
            externalZoomCommandRevision += 1
        }
    }

    public var body: some View {
        GeometryReader { geo in
            let useSideSplit = showAnswer && answerDisplayMode == .rightSplit && geo.size.width >= 680
            let useBottomSplit = showAnswer && answerDisplayMode == .bottomSplit
            let useFloatingPiP = showAnswer && (answerDisplayMode == .floatingPiP || (answerDisplayMode == .rightSplit && geo.size.width < 680))

            ZStack(alignment: toolbarAlignment) {
                // Main Question Handwriting Canvas (ALWAYS stays mounted & active even when reading answers!)
                Group {
                    if useSideSplit {
                        HStack(spacing: 0) {
                            questionCanvasSurface
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                            Divider()
                            VStack(spacing: 0) {
                                splitAnswerHeader(title: "右侧分屏参考答案")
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
                            .frame(width: min(520, max(310, geo.size.width * 0.42)))
                            .background(Color(uiColor: .secondarySystemGroupedBackground))
                        }
                    } else if useBottomSplit {
                        VStack(spacing: 0) {
                            questionCanvasSurface
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                            Divider()
                            VStack(spacing: 0) {
                                splitAnswerHeader(title: "参考答案解析")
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
                            .frame(height: max(220, geo.size.height * 0.38))
                            .background(Color(uiColor: .secondarySystemGroupedBackground))
                        }
                    } else {
                        questionCanvasSurface
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .background(Color(uiColor: .systemBackground))
                .onDisappear {
                    flushLiveDrawingIfNeeded(forceEvenWhenShowingAnswer: true)
                }
                .pencilHardwareInteraction(controller: pencilController)
                .safeAreaInset(edge: .top, spacing: 0) {
                    VStack(spacing: 0) {
                        fullscreenTopBar
                        if scrubberItems.count > 1 {
                            QuickQuestionScrubberBar(
                                items: scrubberItems,
                                currentIndex: currentScrubberIndex,
                                onSelectIndex: { idx in
                                    guard scrubberItems.indices.contains(idx) else { return }
                                    flushLiveDrawingIfNeeded(forceEvenWhenShowingAnswer: true)
                                    onJumpToUUID?(scrubberItems[idx].id)
                                }
                            )
                            .padding(.horizontal, 12)
                            .padding(.vertical, 3)
                            .background(.ultraThinMaterial)
                            .overlay(alignment: .bottom) { Divider() }
                        }
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if !pencilController.isToolbarCollapsed && pencilController.toolbarDock == .bottom {
                        fullscreenPencilToolbar
                    }
                }
                .safeAreaInset(edge: .top, spacing: 0) {
                    if !pencilController.isToolbarCollapsed && pencilController.toolbarDock == .top {
                        fullscreenPencilToolbar
                    }
                }

                // Vertical docked or collapsed floating toolbar
                if pencilController.isToolbarCollapsed || pencilController.toolbarDock.isVertical {
                    fullscreenPencilToolbar
                        .padding(.top, 52)
                }

                // Floating non-modal Reference Answer PiP card (never blocks or steals PKCanvasView focus!)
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
                    .padding(.top, 58)
                    .padding(.trailing, 16)
                    .transition(.scale(scale: 0.94, anchor: .topTrailing).combined(with: .opacity))
                }

                // Non-modal pen / shape / squeeze floating panel
                PencilFloatingPanelOverlay(controller: pencilController, bottomPadding: 54)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)

                // Toast overlay
                if let toast = toastMessage ?? pencilController.toolSwitchFeedback, !toast.isEmpty {
                    Text(toast)
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(.ultraThinMaterial, in: Capsule())
                        .shadow(radius: 6)
                        .padding(.bottom, 56)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                // Shortcut Cheat Sheet HUD
                ShortcutCheatSheetHUD(isPresented: $showShortcutHUD)
            }
            .background {
                fullscreenDecoupledShortcuts
            }
        }
    }

    private var toolbarAlignment: Alignment {
        if pencilController.isToolbarCollapsed {
            return .bottomTrailing
        }
        switch pencilController.toolbarDock {
        case .leading: return .leading
        case .trailing: return .trailing
        case .top: return .top
        case .bottom: return .bottom
        }
    }

    @ViewBuilder
    private var questionCanvasSurface: some View {
        if !questionImages.isEmpty {
            AnnotatedQuestionCanvas(
                images: questionImages,
                overlayDrawing: $overlayDrawing,
                drawingRevision: drawingRevision + localDrawingRevision,
                controller: pencilController,
                externalZoomMultiplier: zoomScale,
                externalZoomCommandRevision: externalZoomCommandRevision,
                minimumZoomMultiplier: 0.4,
                bottomContentInset: 48,
                allowDrawing: true,
                isActiveSurface: true,
                infiniteVerticalWriting: true,
                writingPaperStyle: pencilController.paperStyle,
                isDarkBackground: colorScheme == .dark,
                onZoomMultiplierChanged: { newMult in
                    updateZoomScale(newMult, fromUserButton: false)
                },
                onOverlayChanged: onOverlayChanged,
                onCanvasReady: { overlayCanvasRef = $0 }
            )
        } else if let text = detail?.promptText, !text.isEmpty {
            ScrollView {
                KaTeXMarkdownView(markdown: text, enablePinchZoom: true)
                    .frame(minHeight: 320)
                    .padding(16)
            }
        } else {
            ProgressView("加载题目…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var fullscreenPencilToolbar: some View {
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
                localDrawingRevision += 1
                onOverlayChanged(overlayDrawing)
                Haptics.medium()
            },
            onExportDraft: { dispatchAction(.exportDraft) },
            dragItemProvider: { makeAnnotatedDragProvider() },
            showPaperPicker: true,
            allowDockingControls: true
        )
    }

    private func splitAnswerHeader(title: String) -> some View {
        HStack(spacing: 8) {
            Label(title, systemImage: "lightbulb.fill")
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
            .ipadHover()

            Button {
                cycleAnswerDisplayMode()
            } label: {
                Label(answerDisplayMode.title, systemImage: answerDisplayMode.systemImage)
                    .font(.caption2.weight(.medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)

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
    }

    /// Decoupled hardware keyboard shortcuts — ALWAYS active regardless of top-bar button customization!
    private var fullscreenDecoupledShortcuts: some View {
        ZStack {
            Button("上一题") { if canGoPrevious { dispatchAction(.previous) } }
                .keyboardShortcut(.leftArrow, modifiers: [])
            Button("下一题") { if canGoNext { dispatchAction(.next) } }
                .keyboardShortcut(.rightArrow, modifiers: [])
            Button("展开/收起答案") {
                flushLiveDrawingIfNeeded(forceEvenWhenShowingAnswer: true)
                pencilController.dismissFloatingPanel(reactivateCanvas: false)
                withAnimation(.snappy(duration: 0.2)) { showAnswer.toggle() }
            }
            .keyboardShortcut("a", modifiers: [])
            Button("切换参考答案模式") { cycleAnswerDisplayMode() }
                .keyboardShortcut("r", modifiers: [])
            Button("锁定缩放") { pencilController.toggleZoomLocked() }
                .keyboardShortcut("l", modifiers: [])
            Button("收藏") { dispatchAction(.toggleFavorite) }
                .keyboardShortcut("f", modifiers: [])
            Button("撤销判定") { dispatchAction(.undo) }
                .keyboardShortcut("u", modifiers: [])
            Button("掌握") { dispatchAction(.mastered) }
                .keyboardShortcut("m", modifiers: [])
            Button("待复习") { dispatchAction(.review) }
                .keyboardShortcut("n", modifiers: [])
            Button("画笔 1") { pencilController.selectPresetByIndex(0) }
                .keyboardShortcut("1", modifiers: [])
            Button("画笔 2") { pencilController.selectPresetByIndex(1) }
                .keyboardShortcut("2", modifiers: [])
            Button("画笔 3") { pencilController.selectPresetByIndex(2) }
                .keyboardShortcut("3", modifiers: [])
            Button("画笔 4") { pencilController.selectPresetByIndex(3) }
                .keyboardShortcut("4", modifiers: [])
            Button("画笔 5") { pencilController.selectPresetByIndex(4) }
                .keyboardShortcut("5", modifiers: [])
            Button("橡皮切换") { pencilController.handlePencilDoubleTap(actionOverride: .switchEraser, bypassDebounce: true) }
                .keyboardShortcut("e", modifiers: [])
            Button("套索") { pencilController.selectTool(.lasso) }
                .keyboardShortcut("v", modifiers: [])
            Button("图形模式") { pencilController.toggleShapeMode() }
                .keyboardShortcut("s", modifiers: [])
            Button("画布撤销") { overlayCanvasRef?.undoManager?.undo() }
                .keyboardShortcut("z", modifiers: .command)
            Button("画布重做") { overlayCanvasRef?.undoManager?.redo() }
                .keyboardShortcut("z", modifiers: [.command, .shift])
            Button("退出或关闭浮层") {
                if showShortcutHUD {
                    showShortcutHUD = false
                } else if pencilController.activeFloatingPanel != nil {
                    pencilController.dismissFloatingPanel(reactivateCanvas: true)
                } else if showAnswer {
                    withAnimation(.snappy) { showAnswer = false }
                } else {
                    flushLiveDrawingIfNeeded(forceEvenWhenShowingAnswer: true)
                    dismiss()
                }
            }
            .keyboardShortcut(.escape, modifiers: [])
            Button("退出全屏") {
                flushLiveDrawingIfNeeded(forceEvenWhenShowingAnswer: true)
                dismiss()
            }
            .keyboardShortcut("x", modifiers: [])
            Button("快捷键速查") {
                withAnimation(.snappy) { showShortcutHUD.toggle() }
            }
            .keyboardShortcut("/", modifiers: .command)
        }
        .frame(width: 0, height: 0)
        .opacity(0.001)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var fullscreenTopBar: some View {
        // Ultra-slim customizable single-row top bar (~half original height)
        HStack(spacing: 7) {
                    Button {
                        flushLiveDrawingIfNeeded(forceEvenWhenShowingAnswer: true)
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .frame(width: 26, height: 26)
                            .background(Color.primary.opacity(0.08), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .ipadHover()
                    .help("退出全屏 (X / Esc)")

                    Text((specialPracticeBanner?.isEmpty == false ? specialPracticeBanner : detail?.titleText) ?? "")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .layoutPriority(0)

                    if let state = detail?.latestResult {
                        QuestionStateBadge(state: state, overdue: detail?.reviewOverdue == true)
                    }

                    Spacer(minLength: 4)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            if isEnabled(.prevNext) {
                                Button { dispatchAction(.previous) } label: { Image(systemName: "chevron.left") }
                                    .buttonStyle(.bordered).controlSize(.mini)
                                    .disabled(!canGoPrevious)
                                    .ipadHover()

                                Button { dispatchAction(.next) } label: { Image(systemName: "chevron.right") }
                                    .buttonStyle(.bordered).controlSize(.mini)
                                    .disabled(!canGoNext)
                                    .ipadHover()
                            }

                            if isEnabled(.answer) {
                                Button {
                                    flushLiveDrawingIfNeeded(forceEvenWhenShowingAnswer: true)
                                    pencilController.dismissFloatingPanel(reactivateCanvas: false)
                                    withAnimation(.snappy(duration: 0.2)) { showAnswer.toggle() }
                                } label: {
                                    Label(showAnswer ? "收起答案" : "参考答案", systemImage: showAnswer ? "lightbulb.slash" : "lightbulb.fill")
                                        .font(.caption2.weight(.semibold))
                                }
                                .buttonStyle(.bordered).controlSize(.mini)
                                .tint(showAnswer ? .orange : .accentColor)
                                .ipadHover()
                            }

                            if isEnabled(.referencePiP) {
                                Menu {
                                    ForEach(ReferenceAnswerDisplayMode.allCases) { mode in
                                        Button {
                                            answerViewModeRaw = mode.rawValue
                                            showAnswer = true
                                            Haptics.selection()
                                        } label: {
                                            if answerDisplayMode == mode {
                                                Label("\(mode.title)（当前）", systemImage: "checkmark")
                                            } else {
                                                Label(mode.title, systemImage: mode.systemImage)
                                            }
                                        }
                                    }
                                } label: {
                                    Label(answerDisplayMode.title, systemImage: answerDisplayMode.systemImage)
                                        .font(.caption2.weight(.medium))
                                }
                                .buttonStyle(.bordered).controlSize(.mini)
                                .ipadHover()
                                .help("切换参考答案对照模式（悬浮小窗 / 右侧分屏 / 底部展开 · 快捷键 R）")
                            }

                            if isEnabled(.zoom) {
                                HStack(spacing: 1) {
                                    Button {
                                        updateZoomScale(zoomScale - 0.10, fromUserButton: true)
                                    } label: {
                                        Image(systemName: "minus.magnifyingglass")
                                    }
                                    .buttonStyle(.bordered).controlSize(.mini)
                                    .disabled(zoomScale <= 0.41)

                                    Button {
                                        updateZoomScale(abs(zoomScale - 1.0) < 0.05 ? 0.60 : 1.0, fromUserButton: true)
                                    } label: {
                                        Text("\(Int((zoomScale * 100).rounded()))%")
                                            .font(.caption2.monospacedDigit().weight(.medium))
                                            .frame(minWidth: 34)
                                    }
                                    .buttonStyle(.bordered).controlSize(.mini)
                                    .help("点击在 60% 居中页宽与 100% 满宽间快速切换")

                                    Button {
                                        updateZoomScale(zoomScale + 0.10, fromUserButton: true)
                                    } label: {
                                        Image(systemName: "plus.magnifyingglass")
                                    }
                                    .buttonStyle(.bordered).controlSize(.mini)
                                    .disabled(zoomScale >= 3.99)
                                }
                            }

                            if isEnabled(.zoomLock) {
                                Button {
                                    pencilController.toggleZoomLocked()
                                } label: {
                                    Label(
                                        pencilController.isZoomLocked ? "已锁缩放" : "锁缩放",
                                        systemImage: pencilController.isZoomLocked ? "lock.fill" : "lock.open"
                                    )
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(pencilController.isZoomLocked ? .white : .primary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(
                                        pencilController.isZoomLocked
                                            ? AnyShapeStyle(Color.orange)
                                            : AnyShapeStyle(Color.primary.opacity(0.08)),
                                        in: Capsule()
                                    )
                                }
                                .buttonStyle(.plain)
                                .ipadHover()
                                .help(pencilController.isZoomLocked ? "当前已锁定双指缩放（仍可单指滚动与点 +/- 调比例）" : "点击锁定双指缩放，彻底防止写字时手掌误触缩放")
                            }

                            if isEnabled(.copyAnnotated) {
                                Button { dispatchAction(.copyAnnotatedImage) } label: {
                                    Label("复制含批注", systemImage: "doc.on.clipboard")
                                        .font(.caption2.weight(.semibold))
                                }
                                .buttonStyle(.bordered).controlSize(.mini)
                                .ipadHover()
                                .onDrag { makeAnnotatedDragProvider() }
                                .help("点击复制到剪贴板 · 长按直接拖到分屏 GoodNotes / 备忘录")
                            }

                            if isEnabled(.copyCleanImage) {
                                Button { dispatchAction(.copyImage) } label: {
                                    Label("复制题图", systemImage: "doc.on.doc")
                                        .font(.caption2.weight(.medium))
                                }
                                .buttonStyle(.bordered).controlSize(.mini)
                                .help("仅复制原题高清图")
                            }

                            if isEnabled(.exportDraft) {
                                Button { dispatchAction(.exportDraft) } label: {
                                    Label(pencilController.draftExportDestination.shortLabel, systemImage: pencilController.draftExportDestination.systemImage)
                                        .font(.caption2.weight(.semibold))
                                }
                                .buttonStyle(.bordered).controlSize(.mini)
                            }

                            if isEnabled(.favorite) {
                                Button { dispatchAction(.toggleFavorite) } label: {
                                    Image(systemName: isFavorite ? "star.fill" : "star")
                                        .foregroundStyle(isFavorite ? .orange : .primary)
                                }
                                .buttonStyle(.bordered).controlSize(.mini)
                                .ipadHover()
                            }

                            if isEnabled(.undoVerdict) {
                                Button { dispatchAction(.undo) } label: {
                                    Image(systemName: "arrow.uturn.backward")
                                }
                                .buttonStyle(.bordered).controlSize(.mini)
                                .help("撤销判定 (U)")
                            }

                            if isEnabled(.verdictButtons) {
                                Button { dispatchAction(.mastered) } label: {
                                    Text("掌握")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .background(Color.green, in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .ipadHover()

                                Button { dispatchAction(.review) } label: {
                                    Text("待复习")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .background(Color(red: 0.85, green: 0.52, blue: 0.04), in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .ipadHover()
                            }
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)

                    if isEnabled(.timer) {
                        FullscreenTimerBadge(timerEngine: timerEngine)
                    }

                    Button {
                        showCustomizePopover = true
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 26, height: 26)
                            .background(Color.primary.opacity(0.06), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .ipadHover()
                    .help("自定义全屏顶栏按钮")
                    .popover(isPresented: $showCustomizePopover) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("自定义全屏顶栏按钮")
                                    .font(.subheadline.weight(.bold))
                                Spacer()
                                Button("恢复默认") {
                                    enabledButtons = Set(FullscreenTopBarButton.defaultEnabled)
                                    FullscreenTopBarConfigStore.saveEnabled(enabledButtons)
                                }
                                .font(.caption)
                            }
                            Divider()
                            ForEach(FullscreenTopBarButton.allCases) { item in
                                Toggle(item.title, isOn: Binding(
                                    get: { enabledButtons.contains(item) },
                                    set: { on in
                                        if on {
                                            enabledButtons.insert(item)
                                        } else {
                                            enabledButtons.remove(item)
                                        }
                                        FullscreenTopBarConfigStore.saveEnabled(enabledButtons)
                                    }
                                ))
                                .font(.caption)
                            }
                        }
                        .padding(14)
                        .frame(width: 280)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(.ultraThinMaterial)
                .overlay(alignment: .bottom) {
                    Divider()
                }
    }
}

private struct FullscreenTimerBadge: View {
    let timerEngine: WallTimerEngine

    var body: some View {
        Label(timerEngine.formattedDisplay, systemImage: "stopwatch")
            .font(.caption.monospacedDigit().weight(.semibold))
            .foregroundStyle(timerEngine.isOver30MinCap ? .orange : .primary)
    }
}

private extension CGFloat {
    func rounded(toPlaces places: Int) -> CGFloat {
        let divisor = pow(10.0, CGFloat(places))
        return (self * divisor).rounded() / divisor
    }
}
