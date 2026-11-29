import PencilKit
import SwiftUI
import UIKit

/// Coordinate-locked zoomable question image canvas with an overlaid PencilKit annotation layer.
/// Apple Pencil writes directly on the question image while 1 finger scrolls and 2 fingers zoom smoothly.
public struct AnnotatedQuestionCanvas: View {
    public let images: [UIImage]
    @Binding public var overlayDrawing: PKDrawing
    public var drawingRevision: Int
    public let controller: PencilToolController
    public var onOverlayChanged: (PKDrawing) -> Void
    public var onCanvasReady: ((PKCanvasView) -> Void)?

    @State private var zoomScale: CGFloat = 1.0
    @State private var lastZoomScale: CGFloat = 1.0

    public init(
        images: [UIImage],
        overlayDrawing: Binding<PKDrawing>,
        drawingRevision: Int = 0,
        controller: PencilToolController,
        onOverlayChanged: @escaping (PKDrawing) -> Void,
        onCanvasReady: ((PKCanvasView) -> Void)? = nil
    ) {
        self.images = images
        self._overlayDrawing = overlayDrawing
        self.drawingRevision = drawingRevision
        self.controller = controller
        self.onOverlayChanged = onOverlayChanged
        self.onCanvasReady = onCanvasReady
    }

    public var body: some View {
        GeometryReader { geo in
            let baseWidth = max(280, geo.size.width - 24)
            let totalHeight = computeTotalHeight(forWidth: baseWidth)

            ScrollView([.horizontal, .vertical], showsIndicators: true) {
                ZStack(alignment: .topLeading) {
                    VStack(spacing: 12) {
                        ForEach(Array(images.enumerated()), id: \.offset) { _, img in
                            let aspect = img.size.height / max(1, img.size.width)
                            Image(uiImage: img)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(width: baseWidth, height: baseWidth * aspect)
                                .background(Color.white)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
                        }
                    }

                    if controller.showOverlayInk {
                        PencilCanvasRepresentable(
                            drawing: $overlayDrawing,
                            drawingRevision: drawingRevision,
                            controller: controller,
                            isDarkPaper: false,
                            isInteractive: true,
                            onDrawingChanged: onOverlayChanged,
                            onCanvasReady: onCanvasReady
                        )
                        .frame(width: baseWidth, height: max(220, totalHeight))
                    }
                }
                .frame(width: baseWidth * zoomScale, height: max(240, totalHeight) * zoomScale, alignment: .topLeading)
                .scaleEffect(zoomScale, anchor: .topLeading)
                .padding(12)
            }
            .simultaneousGesture(
                MagnificationGesture()
                    .onChanged { value in
                        zoomScale = max(0.8, min(3.5, lastZoomScale * value))
                    }
                    .onEnded { _ in
                        lastZoomScale = zoomScale
                    }
            )
            .onTapGesture(count: 2) {
                withAnimation(.snappy(duration: 0.22)) {
                    if zoomScale > 1.25 {
                        zoomScale = 1.0
                    } else {
                        zoomScale = 1.8
                    }
                    lastZoomScale = zoomScale
                }
            }
        }
    }

    private func computeTotalHeight(forWidth width: CGFloat) -> CGFloat {
        guard !images.isEmpty else { return 240 }
        let imgsHeight = images.reduce(CGFloat(0)) { sum, img in
            sum + width * (img.size.height / max(1, img.size.width))
        }
        return imgsHeight + CGFloat(max(0, images.count - 1)) * 12
    }
}

/// Multi-page dedicated scratchpad notebook for calculus, circuits, signals, and exam derivations.
public struct MultiPageScratchpadView: View {
    public let scope: String
    public let questionUUID: String
    @Bindable public var controller: PencilToolController

    @State private var currentPage: Int = 0
    @State private var pageCount: Int = 1
    @State private var drawing: PKDrawing = PKDrawing()
    @State private var drawingRevision: Int = 0
    @State private var canvasRef: PKCanvasView?
    @State private var saveTask: Task<Void, Never>?
    @Environment(\.colorScheme) private var colorScheme

    public init(scope: String, questionUUID: String, controller: PencilToolController) {
        self.scope = scope
        self.questionUUID = questionUUID
        self.controller = controller
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("草稿纸 · 第 \(currentPage + 1) / \(pageCount) 页")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    switchPage(to: currentPage - 1)
                } label: {
                    Image(systemName: "chevron.left")
                }
                .disabled(currentPage <= 0)

                Button {
                    switchPage(to: currentPage + 1)
                } label: {
                    Image(systemName: "chevron.right")
                }
                .disabled(currentPage >= pageCount - 1)

                Button {
                    addNewPage()
                } label: {
                    Label("加一页", systemImage: "plus.rectangle.on.rectangle")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.bar)

            ZStack(alignment: .bottom) {
                ScratchpadPaperBackground(style: controller.paperStyle)
                PencilCanvasRepresentable(
                    drawing: $drawing,
                    drawingRevision: drawingRevision,
                    controller: controller,
                    isDarkPaper: colorScheme == .dark,
                    isInteractive: true,
                    onDrawingChanged: { updated in
                        scheduleSave(drawing: updated)
                    },
                    onCanvasReady: { canvas in
                        canvasRef = canvas
                    }
                )
                StudyPencilToolbar(
                    controller: controller,
                    canUndo: canvasRef?.undoManager?.canUndo ?? true,
                    canRedo: canvasRef?.undoManager?.canRedo ?? true,
                    onUndo: { canvasRef?.undoManager?.undo() },
                    onRedo: { canvasRef?.undoManager?.redo() },
                    onClear: {
                        drawing = PKDrawing()
                        drawingRevision += 1
                        scheduleSave(drawing: drawing)
                    },
                    showPaperPicker: true
                )
                .padding(.bottom, 12)
                .padding(.horizontal, 12)
            }
        }
        .task(id: "\(scope):\(questionUUID)") {
            await loadDraftState()
        }
        .onChange(of: controller.paperStyle) { _, newStyle in
            Task { await persistMeta(style: newStyle.rawValue) }
        }
    }

    private func loadDraftState() async {
        currentPage = 0
        if let cloudMeta = await PencilDraftStore.shared.loadPortableMeta(scope: scope, questionUUID: questionUUID) {
            pageCount = max(1, cloudMeta.pageCount)
            if let style = ScratchpadPaperStyle(rawValue: cloudMeta.paperStyle) {
                controller.paperStyle = style
            }
        } else if let meta = await SQLiteStore.shared.loadDraftMeta(scope: scope, uuid: questionUUID) {
            pageCount = max(1, meta.pageCount)
            if let style = ScratchpadPaperStyle(rawValue: meta.paperStyle) {
                controller.paperStyle = style
            }
        } else {
            pageCount = 1
        }
        drawing = await PencilDraftStore.shared.loadScratchpadPage(scope: scope, questionUUID: questionUUID, pageIndex: 0)
        drawingRevision += 1
    }

    private func switchPage(to next: Int) {
        guard next >= 0, next < pageCount, next != currentPage else { return }
        let saving = drawing
        let oldPage = currentPage
        currentPage = next
        Task {
            await PencilDraftStore.shared.saveScratchpadPage(saving, scope: scope, questionUUID: questionUUID, pageIndex: oldPage)
            drawing = await PencilDraftStore.shared.loadScratchpadPage(scope: scope, questionUUID: questionUUID, pageIndex: next)
            drawingRevision += 1
        }
    }

    private func addNewPage() {
        let saving = drawing
        let oldPage = currentPage
        pageCount += 1
        currentPage = pageCount - 1
        drawing = PKDrawing()
        drawingRevision += 1
        Task {
            await PencilDraftStore.shared.saveScratchpadPage(saving, scope: scope, questionUUID: questionUUID, pageIndex: oldPage)
            await persistMeta(style: controller.paperStyle.rawValue)
        }
    }

    private func scheduleSave(drawing: PKDrawing) {
        saveTask?.cancel()
        let page = currentPage
        let style = controller.paperStyle.rawValue
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            await PencilDraftStore.shared.saveScratchpadPage(drawing, scope: scope, questionUUID: questionUUID, pageIndex: page)
            await persistMeta(style: style)
        }
    }

    private func persistMeta(style: String) async {
        let now = Date().timeIntervalSince1970
        let meta = PencilDraftMeta(
            scope: scope,
            questionUUID: questionUUID,
            paperStyle: style,
            pageCount: pageCount,
            showOverlay: controller.showOverlayInk,
            updatedAt: now
        )
        await SQLiteStore.shared.saveDraftMeta(meta)
        await PencilDraftStore.shared.savePortableMeta(
            PortableDraftMeta(paperStyle: style, pageCount: pageCount, showOverlay: controller.showOverlayInk, updatedAt: now),
            scope: scope,
            questionUUID: questionUUID
        )
    }
}
