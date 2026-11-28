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
    @Bindable public var pencilController: PencilToolController
    public let timerEngine: WallTimerEngine
    @Binding public var showAnswer: Bool
    public let isFavorite: Bool
    public let specialPracticeBanner: String?
    public let onOverlayChanged: (PKDrawing) -> Void
    public let onAction: (FullscreenQuickAction) -> Void

    @State private var overlayCanvasRef: PKCanvasView?
    @Environment(\.dismiss) private var dismiss

    public var body: some View {
        ZStack(alignment: .top) {
            Color(uiColor: .systemBackground).ignoresSafeArea()

            ScrollView {
                VStack(spacing: 16) {
                    Spacer().frame(height: 54)
                    if !showAnswer {
                        AnnotatedQuestionCanvas(
                            images: questionImages,
                            overlayDrawing: $overlayDrawing,
                            controller: pencilController,
                            onOverlayChanged: onOverlayChanged,
                            onCanvasReady: { overlayCanvasRef = $0 }
                        )
                        .frame(minHeight: 560)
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
                    Spacer().frame(height: 90)
                }
            }

            // Top Liquid Glass Floating HUD
            HStack(spacing: 10) {
                Button { dismiss() } label: {
                    Label("退出", systemImage: "xmark.circle.fill")
                }
                .keyboardShortcut("x", modifiers: [])

                if let banner = specialPracticeBanner {
                    Text(banner).font(.caption.weight(.semibold)).foregroundStyle(.tint)
                }
                Text(detail?.titleText ?? "")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)

                Spacer()

                Label(timerEngine.formattedDisplay, systemImage: "stopwatch")
                    .font(.caption.monospacedDigit().weight(.semibold))

                Button { onAction(.previous) } label: { Image(systemName: "chevron.left") }
                    .keyboardShortcut(.leftArrow, modifiers: [])
                Button { onAction(.next) } label: { Image(systemName: "chevron.right") }
                    .keyboardShortcut(.rightArrow, modifiers: [])

                Button { showAnswer.toggle() } label: {
                    Label(showAnswer ? "原题" : "答案", systemImage: showAnswer ? "doc.plaintext" : "lightbulb")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .keyboardShortcut("a", modifiers: [])

                Button { onAction(.toggleFavorite) } label: {
                    Image(systemName: isFavorite ? "star.fill" : "star")
                        .foregroundStyle(isFavorite ? .yellow : .primary)
                }
                .keyboardShortcut("f", modifiers: [])

                Button { onAction(.copyImage) } label: {
                    Image(systemName: "doc.on.doc")
                }

                Button("掌握") { onAction(.mastered) }
                    .buttonStyle(.borderedProminent).tint(.green).controlSize(.small)
                    .keyboardShortcut("m", modifiers: [])

                Button("复习") { onAction(.review) }
                    .buttonStyle(.borderedProminent).tint(.red).controlSize(.small)
                    .keyboardShortcut("n", modifiers: [])
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial)

            if !showAnswer {
                VStack {
                    Spacer()
                    StudyPencilToolbar(
                        controller: pencilController,
                        canUndo: overlayCanvasRef?.undoManager?.canUndo ?? true,
                        canRedo: overlayCanvasRef?.undoManager?.canRedo ?? true,
                        onUndo: { overlayCanvasRef?.undoManager?.undo() },
                        onRedo: { overlayCanvasRef?.undoManager?.redo() },
                        onClear: {
                            overlayDrawing = PKDrawing()
                            onOverlayChanged(overlayDrawing)
                        }
                    )
                    .padding(.bottom, 16)
                }
            }
        }
    }
}
