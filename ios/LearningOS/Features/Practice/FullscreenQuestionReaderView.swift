import PencilKit
import SwiftUI
import UIKit

public enum FullscreenQuickAction {
    case mastered
    case review
    case undo
    case toggleFavorite
    case copyImage
    case exportDraft
    case previous
    case next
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
    public let onOverlayChanged: (PKDrawing) -> Void
    public let onAction: (FullscreenQuickAction) -> Void

    @State private var localDrawingRevision: Int = 0
    @State private var overlayCanvasRef: PKCanvasView?
    @State private var zoomScale: CGFloat = 1.0
    @Environment(\.dismiss) private var dismiss

    public var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                if !showAnswer {
                    if !questionImages.isEmpty {
                        AnnotatedQuestionCanvas(
                            images: questionImages,
                            overlayDrawing: $overlayDrawing,
                            drawingRevision: drawingRevision + localDrawingRevision,
                            controller: pencilController,
                            externalZoomMultiplier: zoomScale,
                            bottomContentInset: 48,
                            allowDrawing: true,
                            infiniteVerticalWriting: true,
                            writingPaperStyle: pencilController.paperStyle,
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
                    } else {
                        ProgressView("加载题目…")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                } else {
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
                                bottomContentInset: 48,
                                allowDrawing: false,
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
            .pencilHardwareInteraction(controller: pencilController)
            .safeAreaInset(edge: .top, spacing: 0) {
                // Ultra-slim single-row top bar (~half the original height!)
                HStack(spacing: 8) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .frame(width: 26, height: 26)
                            .background(Color.primary.opacity(0.08), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help("退出全屏 (X)")
                    .keyboardShortcut("x", modifiers: [])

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
                            Button { onAction(.previous) } label: { Image(systemName: "chevron.left") }
                                .buttonStyle(.bordered).controlSize(.mini)
                                .disabled(!canGoPrevious)
                                .keyboardShortcut(.leftArrow, modifiers: [])

                            Button { onAction(.next) } label: { Image(systemName: "chevron.right") }
                                .buttonStyle(.bordered).controlSize(.mini)
                                .disabled(!canGoNext)
                                .keyboardShortcut(.rightArrow, modifiers: [])

                            Button { showAnswer.toggle() } label: {
                                Label(showAnswer ? "原题" : "答案", systemImage: showAnswer ? "doc.plaintext" : "lightbulb")
                                    .font(.caption2.weight(.semibold))
                            }
                            .buttonStyle(.bordered).controlSize(.mini)
                            .keyboardShortcut("a", modifiers: [])

                            HStack(spacing: 1) {
                                Button {
                                    zoomScale = max(0.5, (zoomScale - 0.15).rounded(toPlaces: 2))
                                } label: {
                                    Image(systemName: "minus.magnifyingglass")
                                }
                                .buttonStyle(.bordered).controlSize(.mini)
                                .disabled(zoomScale <= 0.51)

                                Button {
                                    zoomScale = 1.0
                                } label: {
                                    Text("\(Int((zoomScale * 100).rounded()))%")
                                        .font(.caption2.monospacedDigit().weight(.medium))
                                        .frame(minWidth: 32)
                                }
                                .buttonStyle(.bordered).controlSize(.mini)

                                Button {
                                    zoomScale = min(2.5, (zoomScale + 0.15).rounded(toPlaces: 2))
                                } label: {
                                    Image(systemName: "plus.magnifyingglass")
                                }
                                .buttonStyle(.bordered).controlSize(.mini)
                                .disabled(zoomScale >= 2.49)
                            }

                            Button { onAction(.toggleFavorite) } label: {
                                Image(systemName: isFavorite ? "star.fill" : "star")
                                    .foregroundStyle(isFavorite ? .orange : .primary)
                            }
                            .buttonStyle(.bordered).controlSize(.mini)
                            .keyboardShortcut("f", modifiers: [])

                            Button { onAction(.undo) } label: {
                                Image(systemName: "arrow.uturn.backward")
                            }
                            .buttonStyle(.bordered).controlSize(.mini)
                            .help("撤销判定 (U)")
                            .keyboardShortcut("u", modifiers: [])

                            Button { onAction(.copyImage) } label: {
                                Image(systemName: "doc.on.doc")
                            }
                            .buttonStyle(.bordered).controlSize(.mini)

                            Button { onAction(.mastered) } label: {
                                Text("掌握")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(Color.green, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .keyboardShortcut("m", modifiers: [])

                            Button { onAction(.review) } label: {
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
                    .fixedSize(horizontal: false, vertical: true)

                    FullscreenTimerBadge(timerEngine: timerEngine)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(.ultraThinMaterial)
                .overlay(alignment: .bottom) {
                    Divider()
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !showAnswer {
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
                        onExportDraft: { onAction(.exportDraft) },
                        showPaperPicker: true
                    )
                }
            }

            // In-fullscreen toast overlay so actions & Apple Pencil double-tap give instant feedback
            if let toast = toastMessage ?? pencilController.toolSwitchFeedback, !toast.isEmpty {
                Text(toast)
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(.ultraThinMaterial, in: Capsule())
                    .shadow(radius: 6)
                    .padding(.bottom, showAnswer ? 20 : 54)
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
