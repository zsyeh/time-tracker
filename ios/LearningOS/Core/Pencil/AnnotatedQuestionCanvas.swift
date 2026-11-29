import PencilKit
import SwiftUI
import UIKit

// MARK: - GoodNotes-Grade Base UIScrollView

/// Native UIKit scroll & zoom host tailored for Apple Pencil + GoodNotes interaction physics:
/// - Pencil-only mode: Apple Pencil draws with 0ms delay, 1 finger scrolls smoothly, 2 fingers pinch-zoom around focal point
/// - Finger-draw mode: 1 finger draws, 2 fingers pan + pinch-zoom
/// - Auto-recomputes fit-to-width scale synchronously in `layoutSubviews()` whenever pane width changes (split scratchpad / inspector / rotation)
/// - Finger double-tap zooms cleanly around tap point without ever firing from Apple Pencil
final class GoodNotesScrollView: UIScrollView {
    var onViewportSizeChanged: ((CGSize) -> Void)?
    private var lastReportedSize: CGSize = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        delaysContentTouches = false
        canCancelContentTouches = true
        bounces = true
        bouncesZoom = true
        alwaysBounceVertical = true
        alwaysBounceHorizontal = false
        showsVerticalScrollIndicator = true
        showsHorizontalScrollIndicator = false
        decelerationRate = .normal
        contentInsetAdjustmentBehavior = .never
        backgroundColor = .clear

        // Strictly prevent Apple Pencil from ever triggering pan or pinch on the scroll container.
        let directTouch: [NSNumber] = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        panGestureRecognizer.allowedTouchTypes = directTouch
        pinchGestureRecognizer?.allowedTouchTypes = directTouch
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func touchesShouldCancel(in view: UIView) -> Bool {
        true
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = bounds.size
        if size.width > 20, size.height > 20,
           abs(size.width - lastReportedSize.width) > 0.5 || abs(size.height - lastReportedSize.height) > 0.5 {
            lastReportedSize = size
            onViewportSizeChanged?(size)
        }
    }

    func updateFingerPolicy(allowFingerDrawing: Bool) {
        panGestureRecognizer.minimumNumberOfTouches = allowFingerDrawing ? 2 : 1
    }
}

// MARK: - Coordinate-Locked GoodNotes Question + Answer + Infinite Writing Canvas

/// GoodNotes-grade coordinate-locked zoomable question & inline answer canvas with overlaid PencilKit ink.
/// Supports infinite downward writing expansion in Fullscreen mode (auto-expands as you write or pull past bottom).
public struct AnnotatedQuestionCanvas: UIViewRepresentable {
    public let images: [UIImage]
    public var answerImages: [UIImage] = []
    public var showAnswer: Bool = false
    public var isLoadingAnswerImages: Bool = false
    public var hasAnswerMarkdown: Bool = false
    @Binding public var overlayDrawing: PKDrawing
    public var drawingRevision: Int
    public let controller: PencilToolController
    public var externalZoomMultiplier: CGFloat? = nil
    public var minimumZoomMultiplier: CGFloat = 0.4
    public var bottomContentInset: CGFloat = 128
    public var allowDrawing: Bool = true
    public var infiniteVerticalWriting: Bool = false
    public var writingPaperStyle: ScratchpadPaperStyle = .blank
    public var isDarkBackground: Bool = false
    public var onZoomMultiplierChanged: ((CGFloat) -> Void)? = nil
    public var onOverlayChanged: (PKDrawing) -> Void
    public var onCanvasReady: ((PKCanvasView) -> Void)?

    public init(
        images: [UIImage],
        answerImages: [UIImage] = [],
        showAnswer: Bool = false,
        isLoadingAnswerImages: Bool = false,
        hasAnswerMarkdown: Bool = false,
        overlayDrawing: Binding<PKDrawing>,
        drawingRevision: Int = 0,
        controller: PencilToolController,
        externalZoomMultiplier: CGFloat? = nil,
        minimumZoomMultiplier: CGFloat = 0.4,
        bottomContentInset: CGFloat = 128,
        allowDrawing: Bool = true,
        infiniteVerticalWriting: Bool = false,
        writingPaperStyle: ScratchpadPaperStyle = .blank,
        isDarkBackground: Bool = false,
        onZoomMultiplierChanged: ((CGFloat) -> Void)? = nil,
        onOverlayChanged: @escaping (PKDrawing) -> Void,
        onCanvasReady: ((PKCanvasView) -> Void)? = nil
    ) {
        self.images = images
        self.answerImages = answerImages
        self.showAnswer = showAnswer
        self.isLoadingAnswerImages = isLoadingAnswerImages
        self.hasAnswerMarkdown = hasAnswerMarkdown
        self._overlayDrawing = overlayDrawing
        self.drawingRevision = drawingRevision
        self.controller = controller
        self.externalZoomMultiplier = externalZoomMultiplier
        self.minimumZoomMultiplier = minimumZoomMultiplier
        self.bottomContentInset = bottomContentInset
        self.allowDrawing = allowDrawing
        self.infiniteVerticalWriting = infiniteVerticalWriting
        self.writingPaperStyle = writingPaperStyle
        self.isDarkBackground = isDarkBackground
        self.onZoomMultiplierChanged = onZoomMultiplierChanged
        self.onOverlayChanged = onOverlayChanged
        self.onCanvasReady = onCanvasReady
    }

    public func makeUIView(context: Context) -> UIScrollView {
        let scrollView = GoodNotesScrollView()
        scrollView.delegate = context.coordinator

        let container = UIView(frame: CGRect(x: 0, y: 0, width: Coordinator.canonicalWidth, height: 900))
        container.backgroundColor = .clear

        let paperBelow = GoodNotesPaperSheetView(frame: container.bounds)
        paperBelow.paperStyle = writingPaperStyle
        paperBelow.isDarkPaper = isDarkBackground
        paperBelow.transparentWhenBlank = false
        paperBelow.isUserInteractionEnabled = false
        paperBelow.isHidden = !infiniteVerticalWriting
        container.addSubview(paperBelow)

        let cardsHost = UIView(frame: container.bounds)
        cardsHost.backgroundColor = .clear
        cardsHost.isUserInteractionEnabled = false
        container.addSubview(cardsHost)

        let canvas = PKCanvasView(frame: container.bounds)
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.isScrollEnabled = false
        canvas.alwaysBounceVertical = false
        canvas.showsVerticalScrollIndicator = false
        canvas.showsHorizontalScrollIndicator = false
        canvas.delegate = context.coordinator
        canvas.drawing = overlayDrawing
        canvas.drawingPolicy = controller.allowFingerDrawing ? .anyInput : .pencilOnly
        canvas.tool = controller.currentPKTool(isDarkPaper: false)
        canvas.isHidden = !allowDrawing || !controller.showOverlayInk
        canvas.isUserInteractionEnabled = allowDrawing && controller.showOverlayInk
        container.addSubview(canvas)

        scrollView.addSubview(container)

        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        scrollView.addGestureRecognizer(doubleTap)

        let coord = context.coordinator
        coord.scrollView = scrollView
        coord.contentContainer = container
        coord.paperBelowView = paperBelow
        coord.cardsHost = cardsHost
        coord.canvasView = canvas
        coord.lastDrawingRevision = drawingRevision
        coord.lastToolRevision = controller.toolRevision
        coord.lastAllowFinger = controller.allowFingerDrawing
        coord.lastShowOverlay = allowDrawing && controller.showOverlayInk
        coord.lastToolPickerVisible = controller.showSystemToolPicker
        coord.lastExternalZoom = externalZoomMultiplier
        coord.lastPaperStyle = writingPaperStyle
        coord.lastDarkBackground = isDarkBackground

        scrollView.updateFingerPolicy(allowFingerDrawing: controller.allowFingerDrawing)
        scrollView.onViewportSizeChanged = { [weak coord] newSize in
            coord?.handleViewportResize(newSize)
        }

        coord.rebuildContentIfNeeded(
            images: images,
            answerImages: answerImages,
            showAnswer: showAnswer,
            isLoadingAnswerImages: isLoadingAnswerImages,
            hasAnswerMarkdown: hasAnswerMarkdown,
            drawingBoundsMaxY: overlayDrawing.bounds.isNull ? 0 : overlayDrawing.bounds.maxY,
            force: true
        )

        DispatchQueue.main.async { onCanvasReady?(canvas) }
        return scrollView
    }

    public func updateUIView(_ uiView: UIScrollView, context: Context) {
        guard let scrollView = uiView as? GoodNotesScrollView,
              let canvas = context.coordinator.canvasView else { return }
        let coord = context.coordinator
        coord.parent = self

        // 1. Rebuild stacked question + inline answer image cards only when content actually changed
        coord.rebuildContentIfNeeded(
            images: images,
            answerImages: answerImages,
            showAnswer: showAnswer,
            isLoadingAnswerImages: isLoadingAnswerImages,
            hasAnswerMarkdown: hasAnswerMarkdown,
            drawingBoundsMaxY: overlayDrawing.bounds.isNull ? 0 : overlayDrawing.bounds.maxY,
            force: false
        )

        // 2. Sync optional writing paper style below question card
        if coord.lastPaperStyle != writingPaperStyle || coord.lastDarkBackground != isDarkBackground {
            coord.lastPaperStyle = writingPaperStyle
            coord.lastDarkBackground = isDarkBackground
            coord.updateWritingPaperAppearance()
        }

        // 3. Sync Pencil / Finger policy
        if coord.lastAllowFinger != controller.allowFingerDrawing {
            coord.lastAllowFinger = controller.allowFingerDrawing
            canvas.drawingPolicy = controller.allowFingerDrawing ? .anyInput : .pencilOnly
            scrollView.updateFingerPolicy(allowFingerDrawing: controller.allowFingerDrawing)
        }

        // 4. Sync overlay visibility & drawing enablement
        let shouldShowCanvas = allowDrawing && controller.showOverlayInk
        if coord.lastShowOverlay != shouldShowCanvas {
            coord.lastShowOverlay = shouldShowCanvas
            canvas.isHidden = !shouldShowCanvas
            canvas.isUserInteractionEnabled = shouldShowCanvas
        }

        // 5. Sync active custom pen / eraser tool
        if !controller.showSystemToolPicker && coord.lastToolRevision != controller.toolRevision {
            coord.lastToolRevision = controller.toolRevision
            canvas.tool = controller.currentPKTool(isDarkPaper: false)
        }

        // 6. Sync external drawing load/clear (never serialize mid-stroke!)
        if coord.lastDrawingRevision != drawingRevision {
            coord.lastDrawingRevision = drawingRevision
            coord.suppressDelegate = true
            canvas.drawing = overlayDrawing
            coord.suppressDelegate = false
            let maxY = overlayDrawing.bounds.isNull ? 0 : overlayDrawing.bounds.maxY
            coord.ensureHeightCovers(strokeMaxY: maxY)
        }

        // 7. Sync system PKToolPicker if toggled
        if coord.lastToolPickerVisible != controller.showSystemToolPicker {
            coord.lastToolPickerVisible = controller.showSystemToolPicker
            coord.syncToolPicker(visible: controller.showSystemToolPicker, for: canvas)
        }

        // 8. Sync external zoom multiplier (e.g. Fullscreen +/- buttons)
        if let targetMult = externalZoomMultiplier, coord.lastExternalZoom != targetMult {
            coord.lastExternalZoom = targetMult
            coord.applyExternalZoomMultiplier(targetMult)
        }
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    public final class Coordinator: NSObject, UIScrollViewDelegate, PKCanvasViewDelegate {
        static let canonicalWidth: CGFloat = 820.0
        static let horizontalPadding: CGFloat = 24.0
        static let maxInfiniteHeight: CGFloat = 24000.0

        var parent: AnnotatedQuestionCanvas
        weak var scrollView: GoodNotesScrollView?
        weak var contentContainer: UIView?
        weak var paperBelowView: GoodNotesPaperSheetView?
        weak var cardsHost: UIView?
        weak var canvasView: PKCanvasView?
        var toolPicker: PKToolPicker?

        var suppressDelegate = false
        var lastDrawingRevision: Int = -1
        var lastToolRevision: Int = -1
        var lastAllowFinger: Bool = false
        var lastShowOverlay: Bool = true
        var lastToolPickerVisible: Bool = false
        var lastExternalZoom: CGFloat?
        var lastPaperStyle: ScratchpadPaperStyle = .blank
        var lastDarkBackground: Bool = false

        private var lastContentSignature: String = ""
        private var currentFitScale: CGFloat = 1.0
        private var hasAppliedInitialFit: Bool = false
        private var contentCardsBottomY: CGFloat = 0.0
        private var documentHeight: CGFloat = 900.0

        init(parent: AnnotatedQuestionCanvas) {
            self.parent = parent
        }

        func rebuildContentIfNeeded(
            images: [UIImage],
            answerImages: [UIImage],
            showAnswer: Bool,
            isLoadingAnswerImages: Bool,
            hasAnswerMarkdown: Bool,
            drawingBoundsMaxY: CGFloat,
            force: Bool
        ) {
            let qSig = images.map { "\(ObjectIdentifier($0).hashValue)" }.joined(separator: ",")
            let aSig = showAnswer ? answerImages.map { "\(ObjectIdentifier($0).hashValue)" }.joined(separator: ",") : ""
            let sig = "\(qSig)|\(showAnswer)|\(isLoadingAnswerImages)|\(hasAnswerMarkdown)|\(parent.infiniteVerticalWriting)|\(aSig)"
            guard force || sig != lastContentSignature else { return }
            let questionChanged = !lastContentSignature.hasPrefix("\(qSig)|")
            lastContentSignature = sig

            guard let container = contentContainer,
                  let cardsHost = cardsHost,
                  let canvas = canvasView else { return }

            cardsHost.subviews.forEach { $0.removeFromSuperview() }

            let width = Self.canonicalWidth
            var y: CGFloat = 0

            // Render question image cards
            for img in images {
                let aspect = img.size.height / max(1, img.size.width)
                let h = max(60, width * aspect)
                let card = makeImageCard(image: img, frame: CGRect(x: 0, y: y, width: width, height: h))
                cardsHost.addSubview(card)
                y += h + 16
            }

            // Inline answer section right below the question (zero nested ScrollView!)
            if showAnswer {
                let bannerHeight: CGFloat = 40
                let banner = makeSectionDivider(title: "答案解析", width: width)
                banner.frame = CGRect(x: 0, y: y + 4, width: width, height: bannerHeight)
                cardsHost.addSubview(banner)
                y += bannerHeight + 16

                if isLoadingAnswerImages && answerImages.isEmpty {
                    let spinnerBox = UIView(frame: CGRect(x: 0, y: y, width: width, height: 72))
                    let spinner = UIActivityIndicatorView(style: .medium)
                    spinner.startAnimating()
                    spinner.center = CGPoint(x: width / 2 - 58, y: 36)
                    let label = UILabel(frame: CGRect(x: width / 2 - 36, y: 20, width: 180, height: 32))
                    label.text = "加载答案解析图…"
                    label.font = .systemFont(ofSize: 15, weight: .medium)
                    label.textColor = .secondaryLabel
                    spinnerBox.addSubview(spinner)
                    spinnerBox.addSubview(label)
                    cardsHost.addSubview(spinnerBox)
                    y += 80
                }

                for img in answerImages {
                    let aspect = img.size.height / max(1, img.size.width)
                    let h = max(60, width * aspect)
                    let card = makeImageCard(image: img, frame: CGRect(x: 0, y: y, width: width, height: h))
                    cardsHost.addSubview(card)
                    y += h + 16
                }

                if !isLoadingAnswerImages && answerImages.isEmpty && !hasAnswerMarkdown {
                    let emptyLabel = UILabel(frame: CGRect(x: 0, y: y, width: width, height: 48))
                    emptyLabel.text = "本题暂无答案解析图片"
                    emptyLabel.textAlignment = .center
                    emptyLabel.font = .systemFont(ofSize: 15)
                    emptyLabel.textColor = .secondaryLabel
                    cardsHost.addSubview(emptyLabel)
                    y += 56
                }
            }

            contentCardsBottomY = y
            let initialExtraWriting: CGFloat = parent.infiniteVerticalWriting ? 1400 : 420
            let drawingRequiredHeight: CGFloat = drawingBoundsMaxY > 1 ? (drawingBoundsMaxY + (parent.infiniteVerticalWriting ? 900 : 480)) : 0
            let baseTargetHeight = min(Self.maxInfiniteHeight, max(720, y + initialExtraWriting, drawingRequiredHeight))
            documentHeight = questionChanged ? baseTargetHeight : max(documentHeight, baseTargetHeight)

            applyContainerHeight(documentHeight, preserveScrollPosition: !questionChanged)

            if let sv = scrollView, sv.bounds.width > 20 {
                if !hasAppliedInitialFit || questionChanged {
                    applyFitToWidth(viewportSize: sv.bounds.size, resetToTop: questionChanged)
                } else {
                    updateInsetsAndCentering(viewportSize: sv.bounds.size)
                }
            }
        }

        func updateWritingPaperAppearance() {
            guard let paper = paperBelowView else { return }
            paper.paperStyle = parent.writingPaperStyle
            paper.isDarkPaper = parent.isDarkBackground
            paper.transparentWhenBlank = false
            paper.isHidden = !parent.infiniteVerticalWriting
            paper.setNeedsDisplay()
        }

        func ensureHeightCovers(strokeMaxY: CGFloat) {
            guard strokeMaxY > 1 else { return }
            let threshold = parent.infiniteVerticalWriting ? 750.0 : 380.0
            guard strokeMaxY > documentHeight - threshold else { return }
            let step: CGFloat = parent.infiniteVerticalWriting ? 1000.0 : 600.0
            let desired = min(Self.maxInfiniteHeight, max(documentHeight + step, strokeMaxY + step))
            guard desired > documentHeight + 1 else { return }
            documentHeight = desired
            applyContainerHeight(desired, preserveScrollPosition: true)
        }

        private func expandCanvasDownwardByPull() {
            guard parent.infiniteVerticalWriting, documentHeight < Self.maxInfiniteHeight else { return }
            let nextHeight = min(Self.maxInfiniteHeight, documentHeight + 1000.0)
            guard nextHeight > documentHeight + 1 else { return }
            documentHeight = nextHeight
            applyContainerHeight(nextHeight, preserveScrollPosition: true)
        }

        private func applyContainerHeight(_ newHeight: CGFloat, preserveScrollPosition: Bool) {
            guard let sv = scrollView,
                  let container = contentContainer,
                  let cardsHost = cardsHost,
                  let canvas = canvasView else { return }

            let width = Self.canonicalWidth
            let newBounds = CGRect(x: 0, y: 0, width: width, height: newHeight)
            let currentZoom = sv.zoomScale
            let savedOffset = sv.contentOffset

            container.transform = .identity
            container.frame = newBounds
            cardsHost.frame = newBounds
            canvas.frame = newBounds

            if let paper = paperBelowView {
                paper.frame = newBounds
                updateWritingPaperAppearance()
            }

            container.transform = CGAffineTransform(scaleX: currentZoom, y: currentZoom)
            container.frame.origin = .zero
            sv.contentSize = CGSize(width: width * currentZoom, height: newHeight * currentZoom)

            if preserveScrollPosition {
                sv.contentOffset = savedOffset
            }
        }

        func handleViewportResize(_ viewportSize: CGSize) {
            guard let sv = scrollView, viewportSize.width > 20 else { return }
            let newFitScale = max(0.22, (viewportSize.width - Self.horizontalPadding) / Self.canonicalWidth)

            if !hasAppliedInitialFit {
                applyFitToWidth(viewportSize: viewportSize, resetToTop: true)
                return
            }

            let oldFit = currentFitScale > 0 ? currentFitScale : newFitScale
            var relativeZoom = sv.zoomScale / oldFit
            if abs(relativeZoom - 1.0) < 0.08 {
                relativeZoom = 1.0
            }

            let verticalProgress: CGFloat = {
                let scrollable = max(1, sv.contentSize.height)
                return max(0, (sv.contentOffset.y + sv.contentInset.top) / scrollable)
            }()

            let minZoomMult = max(0.3, min(1.0, parent.minimumZoomMultiplier))
            currentFitScale = newFitScale
            sv.minimumZoomScale = max(0.15, newFitScale * minZoomMult)
            sv.maximumZoomScale = max(newFitScale * 4.0, 2.5)

            let targetZoom = min(sv.maximumZoomScale, max(sv.minimumZoomScale, newFitScale * relativeZoom))
            sv.zoomScale = targetZoom
            updateInsetsAndCentering(viewportSize: viewportSize)

            let maxOffsetX = max(-sv.contentInset.left, sv.contentSize.width - viewportSize.width + sv.contentInset.right)
            let clampedX = relativeZoom <= 1.02
                ? -sv.contentInset.left
                : min(maxOffsetX, max(-sv.contentInset.left, sv.contentOffset.x))

            let maxOffsetY = max(-sv.contentInset.top, sv.contentSize.height - viewportSize.height + sv.contentInset.bottom)
            let targetY = verticalProgress * sv.contentSize.height - sv.contentInset.top
            let clampedY = min(maxOffsetY, max(-sv.contentInset.top, targetY))
            sv.setContentOffset(CGPoint(x: clampedX, y: clampedY), animated: false)
            refreshCanvasVectorResolution(for: targetZoom)
        }

        private func applyFitToWidth(viewportSize: CGSize, resetToTop: Bool) {
            guard let sv = scrollView, viewportSize.width > 20 else { return }
            let fitScale = max(0.22, (viewportSize.width - Self.horizontalPadding) / Self.canonicalWidth)
            let minZoomMult = max(0.3, min(1.0, parent.minimumZoomMultiplier))
            currentFitScale = fitScale
            hasAppliedInitialFit = true

            sv.minimumZoomScale = max(0.15, fitScale * minZoomMult)
            sv.maximumZoomScale = max(fitScale * 4.0, 2.5)
            let targetMult = parent.externalZoomMultiplier ?? 1.0
            let initialZoom = min(sv.maximumZoomScale, max(sv.minimumZoomScale, fitScale * targetMult))
            sv.zoomScale = initialZoom
            updateInsetsAndCentering(viewportSize: viewportSize)
            if resetToTop {
                sv.setContentOffset(CGPoint(x: -sv.contentInset.left, y: -sv.contentInset.top), animated: false)
            }
            refreshCanvasVectorResolution(for: initialZoom)
        }

        func applyExternalZoomMultiplier(_ multiplier: CGFloat) {
            guard let sv = scrollView, sv.bounds.width > 20 else { return }
            if !hasAppliedInitialFit {
                applyFitToWidth(viewportSize: sv.bounds.size, resetToTop: false)
                return
            }
            let minZoomMult = max(0.3, min(1.0, parent.minimumZoomMultiplier))
            sv.minimumZoomScale = max(0.15, currentFitScale * minZoomMult)
            sv.maximumZoomScale = max(currentFitScale * 4.0, 2.5)
            let target = min(sv.maximumZoomScale, max(sv.minimumZoomScale, currentFitScale * multiplier))
            sv.setZoomScale(target, animated: true)
            updateInsetsAndCentering(viewportSize: sv.bounds.size)
            refreshCanvasVectorResolution(for: target)
        }

        private func updateInsetsAndCentering(viewportSize: CGSize) {
            guard let sv = scrollView else { return }
            let scaledWidth = Self.canonicalWidth * sv.zoomScale
            let horizInset = max(Self.horizontalPadding / 2.0, (viewportSize.width - scaledWidth) / 2.0)
            sv.contentInset = UIEdgeInsets(
                top: 12,
                left: horizInset,
                bottom: parent.bottomContentInset,
                right: horizInset
            )
            sv.alwaysBounceHorizontal = scaledWidth > viewportSize.width - 4
        }

        private func refreshCanvasVectorResolution(for zoomScale: CGFloat) {
            guard let canvas = canvasView else { return }
            let screenScale = canvas.window?.screen.scale ?? UIScreen.main.scale
            let desired = min(screenScale * max(1.0, zoomScale), screenScale * 3.0)
            if abs(canvas.contentScaleFactor - desired) > 0.25 {
                canvas.contentScaleFactor = desired
            }
        }

        @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard let sv = scrollView, let container = contentContainer else { return }
            let fit = currentFitScale
            if sv.zoomScale > fit * 1.25 {
                sv.setZoomScale(fit, animated: true)
            } else {
                let targetScale = min(sv.maximumZoomScale, fit * 1.85)
                let tapInContainer = gesture.location(in: container)
                let w = sv.bounds.width / targetScale
                let h = sv.bounds.height / targetScale
                let rect = CGRect(x: tapInContainer.x - w / 2, y: tapInContainer.y - h / 2, width: w, height: h)
                sv.zoom(to: rect, animated: true)
            }
        }

        // MARK: UIScrollViewDelegate

        public func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            contentContainer
        }

        public func scrollViewDidZoom(_ scrollView: UIScrollView) {
            updateInsetsAndCentering(viewportSize: scrollView.bounds.size)
        }

        public func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            updateInsetsAndCentering(viewportSize: scrollView.bounds.size)
            refreshCanvasVectorResolution(for: scale)
            if currentFitScale > 0 {
                let minZoomMult = max(0.3, min(1.0, parent.minimumZoomMultiplier))
                let mult = max(minZoomMult, min(4.0, scale / currentFitScale))
                let rounded = (mult * 100).rounded() / 100
                lastExternalZoom = rounded
                parent.onZoomMultiplierChanged?(rounded)
            }
        }

        public func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            guard parent.infiniteVerticalWriting else { return }
            let bottomVisibleY = scrollView.contentOffset.y + scrollView.bounds.height - scrollView.contentInset.bottom
            if bottomVisibleY > scrollView.contentSize.height + 44 {
                expandCanvasDownwardByPull()
            }
        }

        // MARK: PKCanvasViewDelegate

        public func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
            Task { @MainActor in
                parent.controller.activeCanvasID = "overlay"
            }
        }

        public func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            guard !suppressDelegate else { return }
            let updated = canvasView.drawing
            if !updated.bounds.isNull {
                ensureHeightCovers(strokeMaxY: updated.bounds.maxY)
            }
            parent.overlayDrawing = updated
            parent.onOverlayChanged(updated)
        }

        func syncToolPicker(visible: Bool, for canvas: PKCanvasView) {
            if visible {
                if toolPicker == nil {
                    toolPicker = PKToolPicker()
                }
                toolPicker?.addObserver(canvas)
                toolPicker?.setVisible(true, forFirstResponder: canvas)
                if !canvas.isFirstResponder {
                    canvas.becomeFirstResponder()
                }
            } else if let picker = toolPicker {
                picker.setVisible(false, forFirstResponder: canvas)
                picker.removeObserver(canvas)
            }
        }

        // MARK: Subview Builders

        private func makeImageCard(image: UIImage, frame: CGRect) -> UIView {
            let wrapper = UIView(frame: frame)
            wrapper.backgroundColor = .white
            wrapper.layer.cornerRadius = 14
            wrapper.layer.shadowColor = UIColor.black.cgColor
            wrapper.layer.shadowOpacity = 0.07
            wrapper.layer.shadowRadius = 8
            wrapper.layer.shadowOffset = CGSize(width: 0, height: 2)

            let iv = UIImageView(image: image)
            iv.frame = wrapper.bounds
            iv.contentMode = .scaleAspectFit
            iv.backgroundColor = .white
            iv.layer.cornerRadius = 14
            iv.clipsToBounds = true
            wrapper.addSubview(iv)
            return wrapper
        }

        private func makeSectionDivider(title: String, width: CGFloat) -> UIView {
            let view = UIView(frame: CGRect(x: 0, y: 0, width: width, height: 40))

            let leftLine = UIView(frame: CGRect(x: 0, y: 20, width: width * 0.36, height: 1))
            leftLine.backgroundColor = UIColor.separator.withAlphaComponent(0.5)
            view.addSubview(leftLine)

            let rightLine = UIView(frame: CGRect(x: width * 0.64, y: 20, width: width * 0.36, height: 1))
            rightLine.backgroundColor = UIColor.separator.withAlphaComponent(0.5)
            view.addSubview(rightLine)

            let pill = UILabel(frame: CGRect(x: width * 0.38, y: 5, width: width * 0.24, height: 30))
            pill.text = title
            pill.textAlignment = .center
            pill.font = .systemFont(ofSize: 15, weight: .semibold)
            pill.textColor = .secondaryLabel
            pill.backgroundColor = UIColor.secondarySystemGroupedBackground
            pill.layer.cornerRadius = 15
            pill.clipsToBounds = true
            view.addSubview(pill)
            return view
        }
    }
}

// MARK: - GoodNotes-Grade Zoomable & Scrollable Paper Scratchpad

/// Native UIKit hardware-tiled paper sheet (`UIColor(patternImage:)`) that scales & pans in 100% lockstep
/// with `PKCanvasView` using ~4 KB RAM even across 24,000pt infinite canvases.
final class GoodNotesPaperSheetView: UIView {
    var paperStyle: ScratchpadPaperStyle = .grid {
        didSet { if oldValue != paperStyle { updatePattern() } }
    }
    var isDarkPaper: Bool = false {
        didSet { if oldValue != isDarkPaper { updatePattern() } }
    }
    var transparentWhenBlank: Bool = false {
        didSet { if oldValue != transparentWhenBlank { updatePattern() } }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = 12
        clipsToBounds = true
        updatePattern()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func updatePattern() {
        if transparentWhenBlank && paperStyle == .blank {
            isOpaque = false
            backgroundColor = .clear
            return
        }
        isOpaque = true
        let bg: UIColor = isDarkPaper
            ? UIColor(white: 0.11, alpha: 1.0)
            : UIColor(red: 0.992, green: 0.990, blue: 0.978, alpha: 1.0)
        if paperStyle == .blank {
            backgroundColor = bg
            return
        }
        let lineColor: UIColor = isDarkPaper
            ? UIColor.white.withAlphaComponent(0.09)
            : UIColor.black.withAlphaComponent(0.085)

        let step: CGFloat = 28.0
        let tileSize: CGSize = paperStyle == .ruled
            ? CGSize(width: step, height: 32.0)
            : CGSize(width: step, height: step)

        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.scale = UIScreen.main.scale
        let tile = UIGraphicsImageRenderer(size: tileSize, format: format).image { ctx in
            bg.setFill()
            ctx.fill(CGRect(origin: .zero, size: tileSize))
            let cg = ctx.cgContext
            switch paperStyle {
            case .grid:
                cg.setStrokeColor(lineColor.cgColor)
                cg.setLineWidth(0.75)
                cg.move(to: CGPoint(x: 0.375, y: 0))
                cg.addLine(to: CGPoint(x: 0.375, y: tileSize.height))
                cg.move(to: CGPoint(x: 0, y: 0.375))
                cg.addLine(to: CGPoint(x: tileSize.width, y: 0.375))
                cg.strokePath()
            case .ruled:
                cg.setStrokeColor(lineColor.cgColor)
                cg.setLineWidth(0.85)
                cg.move(to: CGPoint(x: 0, y: tileSize.height - 0.5))
                cg.addLine(to: CGPoint(x: tileSize.width, y: tileSize.height - 0.5))
                cg.strokePath()
            case .dot:
                cg.setFillColor(lineColor.withAlphaComponent(isDarkPaper ? 0.22 : 0.18).cgColor)
                cg.fillEllipse(in: CGRect(x: step / 2 - 1.2, y: step / 2 - 1.2, width: 2.4, height: 2.4))
            case .blank:
                break
            }
        }
        backgroundColor = UIColor(patternImage: tile)
    }
}

/// UIKit zoomable + scrollable GoodNotes scratchpad canvas (`820pt × 1600pt` sheet per page, auto-expands downward if you write past the bottom).
private struct GoodNotesScratchpadCanvasRepresentable: UIViewRepresentable {
    @Binding var drawing: PKDrawing
    var drawingRevision: Int
    let controller: PencilToolController
    var isDarkPaper: Bool
    var bottomContentInset: CGFloat = 128
    var onDrawingChanged: (PKDrawing) -> Void
    var onCanvasReady: (PKCanvasView) -> Void

    func makeUIView(context: Context) -> UIScrollView {
        let scrollView = GoodNotesScrollView()
        scrollView.delegate = context.coordinator
        scrollView.backgroundColor = isDarkPaper ? UIColor(white: 0.08, alpha: 1) : UIColor.systemGroupedBackground

        let initialHeight = max(Coordinator.basePageHeight, drawing.bounds.isNull ? 0 : drawing.bounds.maxY + 700)
        let pageRect = CGRect(x: 0, y: 0, width: Coordinator.pageWidth, height: initialHeight)
        let container = UIView(frame: pageRect)
        container.backgroundColor = .clear
        container.layer.shadowColor = UIColor.black.cgColor
        container.layer.shadowOpacity = 0.08
        container.layer.shadowRadius = 8
        container.layer.shadowOffset = CGSize(width: 0, height: 2)

        let paper = GoodNotesPaperSheetView(frame: pageRect)
        paper.paperStyle = controller.paperStyle
        paper.isDarkPaper = isDarkPaper
        paper.isUserInteractionEnabled = false
        container.addSubview(paper)

        let canvas = PKCanvasView(frame: pageRect)
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.isScrollEnabled = false
        canvas.alwaysBounceVertical = false
        canvas.showsVerticalScrollIndicator = false
        canvas.showsHorizontalScrollIndicator = false
        canvas.delegate = context.coordinator
        canvas.drawing = drawing
        canvas.drawingPolicy = controller.allowFingerDrawing ? .anyInput : .pencilOnly
        canvas.tool = controller.currentPKTool(isDarkPaper: isDarkPaper)
        container.addSubview(canvas)

        scrollView.addSubview(container)

        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        scrollView.addGestureRecognizer(doubleTap)

        let coord = context.coordinator
        coord.scrollView = scrollView
        coord.contentContainer = container
        coord.paperView = paper
        coord.canvasView = canvas
        coord.currentPageHeight = initialHeight
        coord.lastDrawingRevision = drawingRevision
        coord.lastToolRevision = controller.toolRevision
        coord.lastDarkPaper = isDarkPaper
        coord.lastPaperStyle = controller.paperStyle
        coord.lastAllowFinger = controller.allowFingerDrawing
        coord.lastToolPickerVisible = controller.showSystemToolPicker

        scrollView.updateFingerPolicy(allowFingerDrawing: controller.allowFingerDrawing)
        scrollView.onViewportSizeChanged = { [weak coord] newSize in
            coord?.handleViewportResize(newSize)
        }

        DispatchQueue.main.async { onCanvasReady(canvas) }
        return scrollView
    }

    func updateUIView(_ uiView: UIScrollView, context: Context) {
        guard let scrollView = uiView as? GoodNotesScrollView,
              let canvas = context.coordinator.canvasView,
              let paper = context.coordinator.paperView else { return }
        let coord = context.coordinator
        coord.parent = self

        let darkChanged = coord.lastDarkPaper != isDarkPaper
        if darkChanged {
            coord.lastDarkPaper = isDarkPaper
            paper.isDarkPaper = isDarkPaper
            scrollView.backgroundColor = isDarkPaper ? UIColor(white: 0.08, alpha: 1) : UIColor.systemGroupedBackground
        }

        if coord.lastPaperStyle != controller.paperStyle {
            coord.lastPaperStyle = controller.paperStyle
            paper.paperStyle = controller.paperStyle
        }

        if coord.lastAllowFinger != controller.allowFingerDrawing {
            coord.lastAllowFinger = controller.allowFingerDrawing
            canvas.drawingPolicy = controller.allowFingerDrawing ? .anyInput : .pencilOnly
            scrollView.updateFingerPolicy(allowFingerDrawing: controller.allowFingerDrawing)
        }

        if !controller.showSystemToolPicker && (coord.lastToolRevision != controller.toolRevision || darkChanged) {
            coord.lastToolRevision = controller.toolRevision
            canvas.tool = controller.currentPKTool(isDarkPaper: isDarkPaper)
        }

        if coord.lastDrawingRevision != drawingRevision {
            coord.lastDrawingRevision = drawingRevision
            coord.suppressDelegate = true
            canvas.drawing = drawing
            coord.suppressDelegate = false
            let needed = max(Coordinator.basePageHeight, drawing.bounds.isNull ? 0 : drawing.bounds.maxY + 700)
            coord.resizePageHeight(needed, preserveScrollPosition: false)
            if scrollView.bounds.width > 20 {
                scrollView.setContentOffset(CGPoint(x: -scrollView.contentInset.left, y: -scrollView.contentInset.top), animated: false)
            }
        }

        if coord.lastToolPickerVisible != controller.showSystemToolPicker {
            coord.lastToolPickerVisible = controller.showSystemToolPicker
            coord.syncToolPicker(visible: controller.showSystemToolPicker, for: canvas)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    final class Coordinator: NSObject, UIScrollViewDelegate, PKCanvasViewDelegate {
        static let pageWidth: CGFloat = 820.0
        static let basePageHeight: CGFloat = 1600.0
        static let maxPageHeight: CGFloat = 16000.0
        static let horizontalPadding: CGFloat = 20.0

        var parent: GoodNotesScratchpadCanvasRepresentable
        weak var scrollView: GoodNotesScrollView?
        weak var contentContainer: UIView?
        weak var paperView: GoodNotesPaperSheetView?
        weak var canvasView: PKCanvasView?
        var toolPicker: PKToolPicker?

        var suppressDelegate = false
        var currentPageHeight: CGFloat = basePageHeight
        var lastDrawingRevision: Int = -1
        var lastToolRevision: Int = -1
        var lastDarkPaper: Bool = false
        var lastPaperStyle: ScratchpadPaperStyle = .grid
        var lastAllowFinger: Bool = false
        var lastToolPickerVisible: Bool = false

        private var currentFitScale: CGFloat = 1.0
        private var hasAppliedInitialFit: Bool = false

        init(parent: GoodNotesScratchpadCanvasRepresentable) {
            self.parent = parent
        }

        func resizePageHeight(_ newHeight: CGFloat, preserveScrollPosition: Bool) {
            let clamped = min(Self.maxPageHeight, max(Self.basePageHeight, newHeight))
            guard abs(clamped - currentPageHeight) > 1,
                  let sv = scrollView,
                  let container = contentContainer,
                  let paper = paperView,
                  let canvas = canvasView else { return }

            currentPageHeight = clamped
            let currentZoom = sv.zoomScale
            let savedOffset = sv.contentOffset
            let rect = CGRect(x: 0, y: 0, width: Self.pageWidth, height: clamped)

            container.transform = .identity
            container.frame = rect
            paper.frame = rect
            paper.setNeedsDisplay()
            canvas.frame = rect
            container.transform = CGAffineTransform(scaleX: currentZoom, y: currentZoom)
            container.frame.origin = .zero
            sv.contentSize = CGSize(width: Self.pageWidth * currentZoom, height: clamped * currentZoom)
            if preserveScrollPosition {
                sv.contentOffset = savedOffset
            }
        }

        func handleViewportResize(_ viewportSize: CGSize) {
            guard let sv = scrollView, viewportSize.width > 20 else { return }
            let newFitScale = max(0.22, (viewportSize.width - Self.horizontalPadding) / Self.pageWidth)

            if !hasAppliedInitialFit {
                hasAppliedInitialFit = true
                currentFitScale = newFitScale
                sv.minimumZoomScale = newFitScale
                sv.maximumZoomScale = max(newFitScale * 4.0, 2.5)
                sv.zoomScale = newFitScale
                updateInsetsAndCentering(viewportSize: viewportSize)
                sv.setContentOffset(CGPoint(x: -sv.contentInset.left, y: -sv.contentInset.top), animated: false)
                refreshCanvasVectorResolution(for: newFitScale)
                return
            }

            let oldFit = currentFitScale > 0 ? currentFitScale : newFitScale
            var relativeZoom = sv.zoomScale / oldFit
            if abs(relativeZoom - 1.0) < 0.08 { relativeZoom = 1.0 }

            currentFitScale = newFitScale
            sv.minimumZoomScale = newFitScale
            sv.maximumZoomScale = max(newFitScale * 4.0, 2.5)
            let targetZoom = min(sv.maximumZoomScale, max(sv.minimumZoomScale, newFitScale * relativeZoom))
            sv.zoomScale = targetZoom
            updateInsetsAndCentering(viewportSize: viewportSize)
            refreshCanvasVectorResolution(for: targetZoom)
        }

        private func updateInsetsAndCentering(viewportSize: CGSize) {
            guard let sv = scrollView else { return }
            let scaledWidth = Self.pageWidth * sv.zoomScale
            let horizInset = max(Self.horizontalPadding / 2.0, (viewportSize.width - scaledWidth) / 2.0)
            sv.contentInset = UIEdgeInsets(
                top: 10,
                left: horizInset,
                bottom: parent.bottomContentInset,
                right: horizInset
            )
            sv.alwaysBounceHorizontal = scaledWidth > viewportSize.width - 4
        }

        private func refreshCanvasVectorResolution(for zoomScale: CGFloat) {
            guard let canvas = canvasView else { return }
            let screenScale = canvas.window?.screen.scale ?? UIScreen.main.scale
            let desired = min(screenScale * max(1.0, zoomScale), screenScale * 3.0)
            if abs(canvas.contentScaleFactor - desired) > 0.25 {
                canvas.contentScaleFactor = desired
            }
        }

        @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard let sv = scrollView, let container = contentContainer else { return }
            let fit = currentFitScale
            if sv.zoomScale > fit * 1.25 {
                sv.setZoomScale(fit, animated: true)
            } else {
                let targetScale = min(sv.maximumZoomScale, fit * 1.85)
                let tapInContainer = gesture.location(in: container)
                let w = sv.bounds.width / targetScale
                let h = sv.bounds.height / targetScale
                let rect = CGRect(x: tapInContainer.x - w / 2, y: tapInContainer.y - h / 2, width: w, height: h)
                sv.zoom(to: rect, animated: true)
            }
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            contentContainer
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            updateInsetsAndCentering(viewportSize: scrollView.bounds.size)
        }

        func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            updateInsetsAndCentering(viewportSize: scrollView.bounds.size)
            refreshCanvasVectorResolution(for: scale)
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            let bottomVisibleY = scrollView.contentOffset.y + scrollView.bounds.height - scrollView.contentInset.bottom
            if bottomVisibleY > scrollView.contentSize.height + 44 {
                resizePageHeight(currentPageHeight + 900, preserveScrollPosition: true)
            }
        }

        func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
            Task { @MainActor in
                parent.controller.activeCanvasID = "scratchpad"
            }
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            guard !suppressDelegate else { return }
            let updated = canvasView.drawing
            if !updated.bounds.isNull, updated.bounds.maxY > currentPageHeight - 600 {
                resizePageHeight(max(currentPageHeight + 900, updated.bounds.maxY + 800), preserveScrollPosition: true)
            }
            parent.drawing = updated
            parent.onDrawingChanged(updated)
        }

        func syncToolPicker(visible: Bool, for canvas: PKCanvasView) {
            if visible {
                if toolPicker == nil {
                    toolPicker = PKToolPicker()
                }
                toolPicker?.addObserver(canvas)
                toolPicker?.setVisible(true, forFirstResponder: canvas)
                if !canvas.isFirstResponder {
                    canvas.becomeFirstResponder()
                }
            } else if let picker = toolPicker {
                picker.setVisible(false, forFirstResponder: canvas)
                picker.removeObserver(canvas)
            }
        }
    }
}

/// Multi-page dedicated GoodNotes-style scratchpad notebook for calculus, circuits, signals, and exam derivations.
public struct MultiPageScratchpadView: View {
    public let scope: String
    public let questionUUID: String
    @Bindable public var controller: PencilToolController
    public var showInlineToolbar: Bool = true
    public var externalClearToken: Int = 0
    public var onCanvasReady: ((PKCanvasView) -> Void)? = nil

    @State private var currentPage: Int = 0
    @State private var pageCount: Int = 1
    @State private var drawing: PKDrawing = PKDrawing()
    @State private var drawingRevision: Int = 0
    @State private var canvasRef: PKCanvasView?
    @State private var saveTask: Task<Void, Never>?
    @Environment(\.colorScheme) private var colorScheme

    public init(
        scope: String,
        questionUUID: String,
        controller: PencilToolController,
        showInlineToolbar: Bool = true,
        externalClearToken: Int = 0,
        onCanvasReady: ((PKCanvasView) -> Void)? = nil
    ) {
        self.scope = scope
        self.questionUUID = questionUUID
        self.controller = controller
        self.showInlineToolbar = showInlineToolbar
        self.externalClearToken = externalClearToken
        self.onCanvasReady = onCanvasReady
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
                GoodNotesScratchpadCanvasRepresentable(
                    drawing: $drawing,
                    drawingRevision: drawingRevision,
                    controller: controller,
                    isDarkPaper: colorScheme == .dark,
                    bottomContentInset: showInlineToolbar ? 96 : 120,
                    onDrawingChanged: { updated in
                        scheduleSave(drawing: updated)
                    },
                    onCanvasReady: { canvas in
                        canvasRef = canvas
                        onCanvasReady?(canvas)
                    }
                )

                if showInlineToolbar {
                    StudyPencilToolbar(
                        controller: controller,
                        canUndo: canvasRef?.undoManager?.canUndo ?? true,
                        canRedo: canvasRef?.undoManager?.canRedo ?? true,
                        onUndo: { canvasRef?.undoManager?.undo() },
                        onRedo: { canvasRef?.undoManager?.redo() },
                        onClear: { clearCurrentPage() },
                        showPaperPicker: true
                    )
                }
            }
        }
        .clipped()
        .task(id: "\(scope):\(questionUUID)") {
            await loadDraftState()
        }
        .onChange(of: controller.paperStyle) { _, newStyle in
            Task { await persistMeta(style: newStyle.rawValue) }
        }
        .onChange(of: externalClearToken) { _, newToken in
            if newToken > 0 {
                clearCurrentPage()
            }
        }
    }

    private func clearCurrentPage() {
        drawing = PKDrawing()
        drawingRevision += 1
        scheduleSave(drawing: drawing)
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
