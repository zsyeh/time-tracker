import PencilKit
import SwiftUI
import UIKit

public enum FullscreenQuickAction {
    case mastered
    case review
    case undo
    case toggleFavorite
    case copyImage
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
            GeometryReader { geo in
                ScrollView([.vertical, .horizontal]) {
                    VStack(spacing: 16) {
                        if !showAnswer {
                            if !questionImages.isEmpty {
                                AnnotatedQuestionCanvas(
                                    images: questionImages,
                                    overlayDrawing: $overlayDrawing,
                                    drawingRevision: drawingRevision + localDrawingRevision,
                                    controller: pencilController,
                                    onOverlayChanged: onOverlayChanged,
                                    onCanvasReady: { overlayCanvasRef = $0 }
                                )
                                .frame(minHeight: 540)
                            } else if let text = detail?.promptText, !text.isEmpty {
                                KaTeXMarkdownView(markdown: text)
                                    .frame(minHeight: 320)
                                    .padding(.horizontal, 16)
                            } else {
                                ProgressView("加载题目…")
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 80)
                            }
                        } else {
                            if isLoadingAnswerImages && answerImages.isEmpty {
                                ProgressView("加载答案解析图…")
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 60)
                            }
                            ForEach(Array(answerImages.enumerated()), id: \.offset) { _, img in
                                Image(uiImage: img)
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .background(Color.white)
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                    .padding(.horizontal, 12)
                            }
                            if let md = detail?.answerMarkdown, !md.isEmpty {
                                KaTeXMarkdownView(markdown: md)
                                    .frame(minHeight: 320)
                                    .padding(.horizontal, 16)
                            }
                            if !isLoadingAnswerImages && answerImages.isEmpty && (detail?.answerMarkdown?.isEmpty ?? true) {
                                Text("本题暂无答案解析。")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .padding(.vertical, 48)
                            }
                        }
                    }
                    .frame(width: max(geo.size.width * zoomScale, geo.size.width * 0.5))
                    .frame(minWidth: geo.size.width, alignment: .center)
                    .padding(.vertical, 12)
                }
            }
            .background(Color(uiColor: .systemBackground))
            .safeAreaInset(edge: .top) {
                VStack(spacing: 6) {
                    HStack(spacing: 10) {
                        Button { dismiss() } label: {
                            Label("退出", systemImage: "xmark.circle.fill")
                                .font(.subheadline.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .keyboardShortcut("x", modifiers: [])

                        if let banner = specialPracticeBanner, !banner.isEmpty {
                            Text(banner)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tint)
                                .lineLimit(1)
                        } else {
                            Text(detail?.titleText ?? "")
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                        }

                        if let state = detail?.latestResult {
                            QuestionStateBadge(state: state, overdue: detail?.reviewOverdue == true)
                        }

                        Spacer()

                        FullscreenTimerBadge(timerEngine: timerEngine)
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            Button { onAction(.previous) } label: { Image(systemName: "chevron.left") }
                                .buttonStyle(.bordered).controlSize(.small)
                                .disabled(!canGoPrevious)
                                .keyboardShortcut(.leftArrow, modifiers: [])

                            Button { onAction(.next) } label: { Image(systemName: "chevron.right") }
                                .buttonStyle(.bordered).controlSize(.small)
                                .disabled(!canGoNext)
                                .keyboardShortcut(.rightArrow, modifiers: [])

                            Button { showAnswer.toggle() } label: {
                                Label(showAnswer ? "原题" : "答案", systemImage: showAnswer ? "doc.plaintext" : "lightbulb")
                            }
                            .buttonStyle(.bordered).controlSize(.small)
                            .keyboardShortcut("a", modifiers: [])

                            // Zoom controls (50% - 250%, matching Web FullscreenReader)
                            HStack(spacing: 2) {
                                Button {
                                    zoomScale = max(0.5, (zoomScale - 0.15).rounded(toPlaces: 2))
                                } label: {
                                    Image(systemName: "minus.magnifyingglass")
                                }
                                .buttonStyle(.bordered).controlSize(.small)
                                .disabled(zoomScale <= 0.51)

                                Button {
                                    zoomScale = 1.0
                                } label: {
                                    Text("\(Int((zoomScale * 100).rounded()))%")
                                        .font(.caption2.monospacedDigit().weight(.medium))
                                        .frame(minWidth: 38)
                                }
                                .buttonStyle(.bordered).controlSize(.small)

                                Button {
                                    zoomScale = min(2.5, (zoomScale + 0.15).rounded(toPlaces: 2))
                                } label: {
                                    Image(systemName: "plus.magnifyingglass")
                                }
                                .buttonStyle(.bordered).controlSize(.small)
                                .disabled(zoomScale >= 2.49)
                            }

                            Button { onAction(.toggleFavorite) } label: {
                                Image(systemName: isFavorite ? "star.fill" : "star")
                                    .foregroundStyle(isFavorite ? .orange : .primary)
                            }
                            .buttonStyle(.bordered).controlSize(.small)
                            .keyboardShortcut("f", modifiers: [])

                            Button { onAction(.undo) } label: {
                                Label("撤销", systemImage: "arrow.uturn.backward")
                            }
                            .buttonStyle(.bordered).controlSize(.small)
                            .keyboardShortcut("u", modifiers: [])

                            Button { onAction(.copyImage) } label: {
                                Image(systemName: "doc.on.doc")
                            }
                            .buttonStyle(.bordered).controlSize(.small)

                            Button { onAction(.mastered) } label: {
                                Text("掌握 (M)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(Color.green, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .keyboardShortcut("m", modifiers: [])

                            Button { onAction(.review) } label: {
                                Text("待复习 (N)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(Color(red: 0.85, green: 0.52, blue: 0.04), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .keyboardShortcut("n", modifiers: [])
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial)
            }
            .safeAreaInset(edge: .bottom) {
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
                        }
                    )
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
                }
            }

            // In-fullscreen toast overlay so actions inside fullScreenCover give instant feedback
            if let toast = toastMessage, !toast.isEmpty {
                Text(toast)
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(.ultraThinMaterial, in: Capsule())
                    .shadow(radius: 6)
                    .padding(.bottom, showAnswer ? 28 : 82)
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
