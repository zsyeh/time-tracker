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
    @Binding public var overlayDrawing: PKDrawing
    public var drawingRevision: Int = 0
    @Bindable public var pencilController: PencilToolController
    public let timerEngine: WallTimerEngine
    @Binding public var showAnswer: Bool
    public let isFavorite: Bool
    public let specialPracticeBanner: String?
    public let onOverlayChanged: (PKDrawing) -> Void
    public let onAction: (FullscreenQuickAction) -> Void

    @State private var localDrawingRevision: Int = 0
    @State private var overlayCanvasRef: PKCanvasView?
    @Environment(\.dismiss) private var dismiss

    public var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if !showAnswer {
                    AnnotatedQuestionCanvas(
                        images: questionImages,
                        overlayDrawing: $overlayDrawing,
                        drawingRevision: drawingRevision + localDrawingRevision,
                        controller: pencilController,
                        onOverlayChanged: onOverlayChanged,
                        onCanvasReady: { overlayCanvasRef = $0 }
                    )
                    .frame(minHeight: 540)
                } else {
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
                }
            }
            .padding(.vertical, 12)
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

                    if let banner = specialPracticeBanner {
                        Text(banner).font(.caption.weight(.semibold)).foregroundStyle(.tint).lineLimit(1)
                    } else {
                        Text(detail?.titleText ?? "")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                    }

                    Spacer()

                    Label(timerEngine.formattedDisplay, systemImage: "stopwatch")
                        .font(.caption.monospacedDigit().weight(.semibold))
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Button { onAction(.previous) } label: { Image(systemName: "chevron.left") }
                            .buttonStyle(.bordered).controlSize(.small)
                            .keyboardShortcut(.leftArrow, modifiers: [])
                        Button { onAction(.next) } label: { Image(systemName: "chevron.right") }
                            .buttonStyle(.bordered).controlSize(.small)
                            .keyboardShortcut(.rightArrow, modifiers: [])

                        Button { showAnswer.toggle() } label: {
                            Label(showAnswer ? "原题" : "答案", systemImage: showAnswer ? "doc.plaintext" : "lightbulb")
                        }
                        .buttonStyle(.bordered).controlSize(.small)
                        .keyboardShortcut("a", modifiers: [])

                        Button { onAction(.toggleFavorite) } label: {
                            Image(systemName: isFavorite ? "star.fill" : "star")
                                .foregroundStyle(isFavorite ? .yellow : .primary)
                        }
                        .buttonStyle(.bordered).controlSize(.small)
                        .keyboardShortcut("f", modifiers: [])

                        Button { onAction(.copyImage) } label: {
                            Image(systemName: "doc.on.doc")
                        }
                        .buttonStyle(.bordered).controlSize(.small)

                        Button { onAction(.mastered) } label: {
                            Text("掌握")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Color.green, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut("m", modifiers: [])

                        Button { onAction(.review) } label: {
                            Text("复习")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Color.red, in: Capsule())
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
    }
}
