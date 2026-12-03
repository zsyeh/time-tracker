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
        case .answer: return "答案 / 原题切换 (A)"
        case .zoom: return "缩放控制 (- 100% +)"
        case .zoomLock: return "锁定缩放（防手掌误触）(L)"
        case .copyAnnotated: return "复制含批注（默认）"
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
    private static let zoomKey = "learningos.fullscreen.zoom_scale.v1"

    public static func loadEnabled(defaults: UserDefaults = .standard) -> Set<FullscreenTopBarButton> {
        guard let raw = defaults.stringArray(forKey: key) else {
            return Set(FullscreenTopBarButton.defaultEnabled)
        }
        var enabled = Set(raw.compactMap(FullscreenTopBarButton.init(rawValue:)))
        // One-time migration: surface the new Zoom Lock toggle automatically for existing users,
        // while still respecting any subsequent customization if they turn it off.
        if !defaults.bool(forKey: zoomLockMigrationKey) {
            defaults.set(true, forKey: zoomLockMigrationKey)
            enabled.insert(.zoomLock)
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
    public var isLoadingQuestion: Bool = false
    public var questionLoadError: String? = nil
    public var onRetryLoadQuestion: (() -> Void)? = nil
    public var isLoadingAnswerImages: Bool = false
    public var isAnswerLocked: Bool = false
    public var isExamMode: Bool = false
    @Binding public var overlayDrawing: PKDrawing
    public var drawingRevision: Int = 0
    @Bindable public var pencilController: PencilToolController
    public let timerEngine: WallTimerEngine?
    public var customTimerBadge: AnyView? = nil
    public var examScoreBadge: AnyView? = nil
    public var examTopBarTrailing: AnyView? = nil
    public var answerHeaderBanner: AnyView? = nil
    public var onTitleTap: (() -> Void)? = nil
    public var onDismissRequested: (() -> Void)? = nil
    @Binding public var showAnswer: Bool
    public let isFavorite: Bool
    public let specialPracticeBanner: String?
    public var toastMessage: String? = nil
    public var canGoPrevious: Bool = true
    public var canGoNext: Bool = true
    public let onOverlayChanged: (PKDrawing) -> Void
    public let onAction: (FullscreenQuickAction) -> Void

    @State private var localDrawingRevision: Int = 0
    @State private var overlayCanvasRef: PKCanvasView?
    @State private var zoomScale: CGFloat = FullscreenTopBarConfigStore.loadZoomScale()
    @State private var externalZoomCommandRevision: Int = 0
    @State private var enabledButtons: Set<FullscreenTopBarButton> = FullscreenTopBarConfigStore.loadEnabled()
    @State private var showCustomizePopover: Bool = false
    @Environment(\.dismiss) private var dismiss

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

    private var effectiveShowAnswer: Bool {
        showAnswer && !isAnswerLocked
    }

    public var body: some View {
        ZStack(alignment: .bottom) {
            ZStack {
                // Keep the question AnnotatedQuestionCanvas mounted across "答案 / 原题" toggles
                // so toggling answers NEVER destroys PKCanvasView, loses strokes, resets scroll/zoom,
                // or clears Undo/Redo history.
                Group {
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
                            isActiveSurface: !effectiveShowAnswer,
                            infiniteVerticalWriting: true,
                            writingPaperStyle: pencilController.paperStyle,
                            onZoomMultiplierChanged: { newMult in
                                updateZoomScale(newMult, fromUserButton: false)
                            },
                            onOverlayChanged: onOverlayChanged,
                            onCanvasReady: { overlayCanvasRef = $0 }
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if let text = detail?.promptText, !text.isEmpty {
                        ScrollView {
                            KaTeXMarkdownView(markdown: text)
                                .frame(minHeight: 320)
                                .padding(16)
                        }
                    } else if let err = questionLoadError, !err.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: "exclamationmark.triangle")
                                .font(.title2)
                                .foregroundStyle(.orange)
                            Text(err)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                            if let onRetryLoadQuestion {
                                Button("重新加载") { onRetryLoadQuestion() }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                            }
                        }
                        .padding(24)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if isLoadingQuestion || detail == nil {
                        ProgressView("加载题目…")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        VStack(spacing: 12) {
                            Text("本题题图加载为空")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            if let onRetryLoadQuestion {
                                Button("重新加载") { onRetryLoadQuestion() }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .opacity(effectiveShowAnswer ? 0 : 1)
                .allowsHitTesting(!effectiveShowAnswer)

                if effectiveShowAnswer {
                    VStack(spacing: 0) {
                        if let answerHeaderBanner {
                            answerHeaderBanner
                            Divider()
                        }
                        Group {
                            if isLoadingAnswerImages && answerImages.isEmpty {
                                ProgressView("加载答案解析图…")
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            } else if !answerImages.isEmpty {
                                VStack(spacing: 0) {
                                    AnnotatedQuestionCanvas(
                                        images: answerImages,
                                        overlayDrawing: .constant(PKDrawing()),
                                        drawingRevision: 0,
                                        controller: pencilController,
                                        externalZoomMultiplier: zoomScale,
                                        externalZoomCommandRevision: externalZoomCommandRevision,
                                        bottomContentInset: 48,
                                        allowDrawing: false,
                                        isActiveSurface: false,
                                        onOverlayChanged: { _ in }
                                    )
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                                    if let md = detail?.answerMarkdown, !md.isEmpty {
                                        Divider()
                                        KaTeXMarkdownView(markdown: md)
                                            .frame(height: 220)
                                            .padding(.horizontal, 16)
                                    }
                                }
                            } else if let md = detail?.answerMarkdown, !md.isEmpty {
                                ScrollView {
                                    KaTeXMarkdownView(markdown: md)
                                        .frame(minHeight: 320)
                                        .padding(16)
                                }
                            } else {
                                Text("本题暂无答案解析。")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                        }
                    }
                    .background(Color(uiColor: .systemBackground))
                }
            }
            .background(Color(uiColor: .systemBackground))
            .onDisappear {
                flushLiveDrawingIfNeeded(forceEvenWhenShowingAnswer: true)
            }
            .pencilHardwareInteraction(controller: pencilController)
            .safeAreaInset(edge: .top, spacing: 0) {
                // Ultra-slim customizable single-row top bar (~half original height)
                HStack(spacing: 7) {
                    Button {
                        flushLiveDrawingIfNeeded(forceEvenWhenShowingAnswer: true)
                        if let onDismissRequested {
                            onDismissRequested()
                        } else {
                            dismiss()
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .frame(width: 26, height: 26)
                            .background(Color.primary.opacity(0.08), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help("退出全屏 (X)")
                    .keyboardShortcut("x", modifiers: [])

                    let titleString = (specialPracticeBanner?.isEmpty == false ? specialPracticeBanner : detail?.titleText) ?? ""
                    if let onTitleTap {
                        Button {
                            flushLiveDrawingIfNeeded(forceEvenWhenShowingAnswer: true)
                            onTitleTap()
                        } label: {
                            HStack(spacing: 4) {
                                Text(titleString)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(0.06), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .layoutPriority(0)
                    } else {
                        Text(titleString)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                            .layoutPriority(0)
                    }

                    if isExamMode {
                        if let examScoreBadge {
                            examScoreBadge
                        }
                    } else if let state = detail?.latestResult {
                        QuestionStateBadge(state: state, overdue: detail?.reviewOverdue == true)
                    }

                    Spacer(minLength: 4)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            if isExamMode || isEnabled(.prevNext) {
                                Button { dispatchAction(.previous) } label: { Image(systemName: "chevron.left") }
                                    .buttonStyle(.bordered).controlSize(.mini)
                                    .disabled(!canGoPrevious)
                                    .keyboardShortcut(.leftArrow, modifiers: [])

                                Button { dispatchAction(.next) } label: { Image(systemName: "chevron.right") }
                                    .buttonStyle(.bordered).controlSize(.mini)
                                    .disabled(!canGoNext)
                                    .keyboardShortcut(.rightArrow, modifiers: [])
                            }

                            if isExamMode || isEnabled(.answer) {
                                Button {
                                    guard !isAnswerLocked else { return }
                                    flushLiveDrawingIfNeeded()
                                    pencilController.dismissFloatingPanel(reactivateCanvas: false)
                                    showAnswer.toggle()
                                } label: {
                                    Label(
                                        isAnswerLocked ? "答案" : (effectiveShowAnswer ? "原题" : "答案"),
                                        systemImage: isAnswerLocked ? "lock.fill" : (effectiveShowAnswer ? "doc.plaintext" : "lightbulb")
                                    )
                                    .font(.caption2.weight(.semibold))
                                }
                                .buttonStyle(.bordered).controlSize(.mini)
                                .disabled(isAnswerLocked)
                                .help(isAnswerLocked ? "考试进行中，交卷后解锁答案" : "答案 / 原题切换 (A)")
                                .keyboardShortcut("a", modifiers: [])
                            }

                            if !isExamMode && isEnabled(.zoom) {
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

                            if isExamMode || isEnabled(.zoomLock) {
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
                                .help(pencilController.isZoomLocked ? "当前已锁定双指缩放（仍可单指滚动与点 +/- 调比例）" : "点击锁定双指缩放，彻底防止写字时手掌误触缩放")
                                .keyboardShortcut("l", modifiers: [])
                            }

                            if !isExamMode && isEnabled(.copyAnnotated) {
                                Button { dispatchAction(.copyAnnotatedImage) } label: {
                                    Label("复制含批注", systemImage: "doc.on.clipboard")
                                        .font(.caption2.weight(.semibold))
                                }
                                .buttonStyle(.bordered).controlSize(.mini)
                                .help("复制原题 + 手写批注高清图到剪贴板")
                            }

                            if !isExamMode && isEnabled(.copyCleanImage) {
                                Button { dispatchAction(.copyImage) } label: {
                                    Label("复制题图", systemImage: "doc.on.doc")
                                        .font(.caption2.weight(.medium))
                                }
                                .buttonStyle(.bordered).controlSize(.mini)
                                .help("仅复制原题高清图")
                            }

                            if !isExamMode && isEnabled(.exportDraft) {
                                Button { dispatchAction(.exportDraft) } label: {
                                    Label(pencilController.draftExportDestination.shortLabel, systemImage: pencilController.draftExportDestination.systemImage)
                                        .font(.caption2.weight(.semibold))
                                }
                                .buttonStyle(.bordered).controlSize(.mini)
                            }

                            if (!isExamMode && isEnabled(.favorite)) || (isExamMode && !isAnswerLocked) {
                                Button { dispatchAction(.toggleFavorite) } label: {
                                    Image(systemName: isFavorite ? "star.fill" : "star")
                                        .foregroundStyle(isFavorite ? .orange : .primary)
                                }
                                .buttonStyle(.bordered).controlSize(.mini)
                                .keyboardShortcut("f", modifiers: [])
                            }

                            if !isExamMode && isEnabled(.undoVerdict) {
                                Button { dispatchAction(.undo) } label: {
                                    Image(systemName: "arrow.uturn.backward")
                                }
                                .buttonStyle(.bordered).controlSize(.mini)
                                .help("撤销判定 (U)")
                                .keyboardShortcut("u", modifiers: [])
                            }

                            if !isExamMode && isEnabled(.verdictButtons) {
                                Button { dispatchAction(.mastered) } label: {
                                    Text("掌握")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .background(Color.green, in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .keyboardShortcut("m", modifiers: [])

                                Button { dispatchAction(.review) } label: {
                                    Text("待复习")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .background(Color(red: 0.85, green: 0.52, blue: 0.04), in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .keyboardShortcut("n", modifiers: [])
                            }
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)

                    HandwritingSyncBadge()

                    if isExamMode || isEnabled(.timer) {
                        if let customTimerBadge {
                            customTimerBadge
                        } else if let timerEngine {
                            FullscreenTimerBadge(timerEngine: timerEngine)
                        }
                    }

                    if let examTopBarTrailing {
                        examTopBarTrailing
                    }

                    if !isExamMode {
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
                            .frame(width: 260)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(.ultraThinMaterial)
                .overlay(alignment: .bottom) {
                    Divider()
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !effectiveShowAnswer {
                    StudyPencilToolbar(
                        controller: pencilController,
                        canUndo: overlayCanvasRef?.undoManager?.canUndo ?? true,
                        canRedo: overlayCanvasRef?.undoManager?.canRedo ?? true,
                        onUndo: { overlayCanvasRef?.undoManager?.undo() },
                        onRedo: { overlayCanvasRef?.undoManager?.redo() },
                        onClear: {
                            overlayDrawing = PKDrawing()
                            localDrawingRevision += 1
                            onOverlayChanged(overlayDrawing)
                        },
                        onExportDraft: { dispatchAction(.exportDraft) },
                        showPaperPicker: true
                    )
                }
            }

            if !effectiveShowAnswer {
                PencilFloatingPanelOverlay(controller: pencilController, bottomPadding: 54)
            }

            // In-fullscreen toast overlay so actions & Apple Pencil double-tap give instant feedback
            if let toast = toastMessage ?? pencilController.toolSwitchFeedback, !toast.isEmpty {
                Text(toast)
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(.ultraThinMaterial, in: Capsule())
                    .shadow(radius: 6)
                    .padding(.bottom, effectiveShowAnswer ? 20 : 54)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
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
