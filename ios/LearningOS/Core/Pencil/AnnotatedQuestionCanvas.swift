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

// MARK: - Coordinate-Locked GoodNotes Question + Answer Canvas

/// GoodNotes-grade coordinate-locked zoomable question & inline answer canvas with overlaid PencilKit ink.
/// Renders images and `PKCanvasView` inside a unified canonical `820pt` coordinate space zoomed by a single
/// native UIKit `UIScrollView`, eliminating nested ScrollView conflicts, right-edge clipping, and ink drift.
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
    public var bottomContentInset: CGFloat = 128
    public var allowDrawing: Bool = true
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
        bottomContentInset: CGFloat = 128,
        allowDrawing: Bool = true,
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
        self.bottomContentInset = bottomContentInset
        self.allowDrawing = allowDrawing
        self.onOverlayChanged = onOverlayChanged
        self.onCanvasReady = onCanvasReady
    }

    public func makeUIView(context: Context) -> UIScrollView {
        let scrollView = GoodNotesScrollView()
        scrollView.delegate = context.coordinator

        let container = UIView(frame: CGRect(x: 0, y: 0, width: Coordinator.canonicalWidth, height: 600))
        container.backgroundColor = .clear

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
        canvas.tool = controller.activePreset.makePKTool(isDarkPaper: false)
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
        coord.cardsHost = cardsHost
        coord.canvasView = canvas
        coord.lastDrawingRevision = drawingRevision
        coord.lastToolRevision = controller.toolRevision
        coord.lastPreset = controller.activePreset
        coord.lastAllowFinger = controller.allowFingerDrawing
        coord.lastShowOverlay = allowDrawing && controller.showOverlayInk
        coord.lastToolPickerVisible = controller.showSystemToolPicker
        coord.lastExternalZoom = externalZoomMultiplier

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
            force: false
        )

        // 2. Sync Pencil / Finger policy
        if coord.lastAllowFinger != controller.allowFingerDrawing {
            coord.lastAllowFinger = controller.allowFingerDrawing
            canvas.drawingPolicy = controller.allowFingerDrawing ? .anyInput : .pencilOnly
            scrollView.updateFingerPolicy(allowFingerDrawing: controller.allowFingerDrawing)
        }

        // 3. Sync overlay visibility & drawing enablement
        let shouldShowCanvas = allowDrawing && controller.showOverlayInk
        if coord.lastShowOverlay != shouldShowCanvas {
            coord.lastShowOverlay = shouldShowCanvas
            canvas.isHidden = !shouldShowCanvas
            canvas.isUserInteractionEnabled = shouldShowCanvas
        }

        // 4. Sync active pen / eraser tool
        if !controller.showSystemToolPicker && (coord.lastPreset != controller.activePreset || coord.lastToolRevision != controller.toolRevision) {
            coord.lastPreset = controller.activePreset
            coord.lastToolRevision = controller.toolRevision
            canvas.tool = controller.activePreset.makePKTool(isDarkPaper: false)
        }

        // 5. Sync external drawing load/clear (never serialize mid-stroke!)
        if coord.lastDrawingRevision != drawingRevision {
            coord.lastDrawingRevision = drawingRevision
            coord.suppressDelegate = true
            canvas.drawing = overlayDrawing
            coord.suppressDelegate = false
        }

        // 6. Sync system PKToolPicker if toggled
        if coord.lastToolPickerVisible != controller.showSystemToolPicker {
            coord.lastToolPickerVisible = controller.showSystemToolPicker
            coord.syncToolPicker(visible: controller.showSystemToolPicker, for: canvas)
        }

        // 7. Sync external zoom multiplier (e.g. Fullscreen +/- buttons)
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

        var parent: AnnotatedQuestionCanvas
        weak var scrollView: GoodNotesScrollView?
        weak var contentContainer: UIView?
        weak var cardsHost: UIView?
        weak var canvasView: PKCanvasView?
        var toolPicker: PKToolPicker?

        var suppressDelegate = false
        var lastDrawingRevision: Int = -1
        var lastToolRevision: Int = -1
        var lastPreset: StudyPenPreset?
        var lastAllowFinger: Bool = false
        var lastShowOverlay: Bool = true
        var lastToolPickerVisible: Bool = false
        var lastExternalZoom: CGFloat?

        private var lastContentSignature: String = ""
        private var currentFitScale: CGFloat = 1.0
        private var hasAppliedInitialFit: Bool = false
        private var documentHeight: CGFloat = 560.0

        init(parent: AnnotatedQuestionCanvas) {
            self.parent = parent
        }

        func rebuildContentIfNeeded(
            images: [UIImage],
            answerImages: [UIImage],
            showAnswer: Bool,
            isLoadingAnswerImages: Bool,
            hasAnswerMarkdown: Bool,
            force: Bool
        ) {
            let qSig = images.map { "\(ObjectIdentifier($0).hashValue)" }.joined(separator: ",")
            let aSig = showAnswer ? answerImages.map { "\(ObjectIdentifier($0).hashValue)" }.joined(separator: ",") : ""
            let sig = "\(qSig)|\(showAnswer)|\(isLoadingAnswerImages)|\(hasAnswerMarkdown)|\(aSig)"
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

            documentHeight = max(560, y + 48)
            let newBounds = CGRect(x: 0, y: 0, width: width, height: documentHeight)

            // Update container size in unscaled coordinates cleanly without corrupting active zoomScale
            if let sv = scrollView {
                let currentZoom = sv.zoomScale
                container.transform = .identity
                container.frame = newBounds
                cardsHost.frame = newBounds
                canvas.frame = newBounds
                container.transform = CGAffineTransform(scaleX: currentZoom, y: currentZoom)
                container.frame.origin = .zero
                sv.contentSize = CGSize(width: width * currentZoom, height: documentHeight * currentZoom)

                if sv.bounds.width > 20 {
                    if !hasAppliedInitialFit || questionChanged {
                        applyFitToWidth(viewportSize: sv.bounds.size, resetToTop: questionChanged)
                    } else {
                        updateInsetsAndCentering(viewportSize: sv.bounds.size)
                    }
                }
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

            // Preserve vertical reading fraction across split-screen / inspector toggle
            let verticalProgress: CGFloat = {
                let scrollable = max(1, sv.contentSize.height)
                return max(0, (sv.contentOffset.y + sv.contentInset.top) / scrollable)
            }()

            currentFitScale = newFitScale
            sv.minimumZoomScale = newFitScale
            sv.maximumZoomScale = max(newFitScale * 4.0, 2.5)

            let targetZoom = min(sv.maximumZoomScale, max(sv.minimumZoomScale, newFitScale * relativeZoom))
            sv.zoomScale = targetZoom
            updateInsetsAndCentering(viewportSize: viewportSize)

            // Clamp horizontal offset cleanly so right edge is never clipped off-screen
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
            currentFitScale = fitScale
            hasAppliedInitialFit = true

            sv.minimumZoomScale = fitScale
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
            let minScale = max(0.15, currentFitScale * 0.5)
            sv.minimumZoomScale = min(minScale, currentFitScale)
            sv.maximumZoomScale = max(currentFitScale * 4.0, 2.5)
            let target = min(sv.maximumZoomScale, max(sv.minimumZoomScale, currentFitScale * multiplier))
            sv.setZoomScale(target, animated: true)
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

/// Native UIKit paper sheet that scales & pans in 100% lockstep with `PKCanvasView`.
final class GoodNotesPaperSheetView: UIView {
    var paperStyle: ScratchpadPaperStyle = .grid {
        didSet { if oldValue != paperStyle { setNeedsDisplay() } }
    }
    var isDarkPaper: Bool = false {
        didSet { if oldValue != isDarkPaper { setNeedsDisplay() } }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = true
        contentMode = .redraw
        layer.cornerRadius = 12
        clipsToBounds = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let bg: UIColor = isDarkPaper
            ? UIColor(white: 0.11, alpha: 1.0)
            : UIColor(red: 0.992, green: 0.990, blue: 0.978, alpha: 1.0)
        bg.setFill()
        ctx.fill(rect)

        guard paperStyle != .blank else { return }
        let lineColor: UIColor = isDarkPaper
            ? UIColor.white.withAlphaComponent(0.09)
            : UIColor.black.withAlphaComponent(0.08)

        let step: CGFloat = 28.0
        ctx.setStrokeColor(lineColor.cgColor)
        ctx.setFillColor(lineColor.withAlphaComponent(isDarkPaper ? 0.16 : 0.14).cgColor)

        switch paperStyle {
        case .grid:
            ctx.setLineWidth(0.75)
            var x: CGFloat = step
            while x < bounds.width {
                ctx.move(to: CGPoint(x: x, y: 0))
                ctx.addLine(to: CGPoint(x: x, y: bounds.height))
                x += step
            }
            var y: CGFloat = step
            while y < bounds.height {
                ctx.move(to: CGPoint(x: 0, y: y))
                ctx.addLine(to: CGPoint(x: bounds.width, y: y))
                y += step
            }
            ctx.strokePath()
        case .ruled:
            ctx.setLineWidth(0.85)
            var y: CGFloat = step * 1.3
            while y < bounds.height {
                ctx.move(to: CGPoint(x: 0, y: y))
                ctx.addLine(to: CGPoint(x: bounds.width, y: y))
                y += step * 1.15
            }
            ctx.strokePath()
        case .dot:
            var x: CGFloat = step
            while x < bounds.width {
                var y: CGFloat = step
                while y < bounds.height {
                    ctx.fillEllipse(in: CGRect(x: x - 1.1, y: y - 1.1, width: 2.2, height: 2.2))
                    y += step
                }
                x += step
            }
        case .blank:
            break
        }
    }
}

/// UIKit zoomable + scrollable GoodNotes scratchpad canvas (`820pt × 1400pt` sheet per page).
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

        let pageRect = CGRect(x: 0, y: 0, width: Coordinator.pageWidth, height: Coordinator.pageHeight)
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
        canvas.tool = controller.activePreset.makePKTool(isDarkPaper: isDarkPaper)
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
        coord.lastDrawingRevision = drawingRevision
        coord.lastToolRevision = controller.toolRevision
        coord.lastPreset = controller.activePreset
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

        if !controller.showSystemToolPicker && (coord.lastPreset != controller.activePreset || coord.lastToolRevision != controller.toolRevision || darkChanged) {
            coord.lastPreset = controller.activePreset
            coord.lastToolRevision = controller.toolRevision
            canvas.tool = controller.activePreset.makePKTool(isDarkPaper: isDarkPaper)
        }

        if coord.lastDrawingRevision != drawingRevision {
            coord.lastDrawingRevision = drawingRevision
            coord.suppressDelegate = true
            canvas.drawing = drawing
            coord.suppressDelegate = false
            // Return to top when switching/clearing page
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
        static let pageHeight: CGFloat = 1400.0
        static let horizontalPadding: CGFloat = 20.0

        var parent: GoodNotesScratchpadCanvasRepresentable
        weak var scrollView: GoodNotesScrollView?
        weak var contentContainer: UIView?
        weak var paperView: GoodNotesPaperSheetView?
        weak var canvasView: PKCanvasView?
        var toolPicker: PKToolPicker?

        var suppressDelegate = false
        var lastDrawingRevision: Int = -1
        var lastToolRevision: Int = -1
        var lastPreset: StudyPenPreset?
        var lastDarkPaper: Bool = false
        var lastPaperStyle: ScratchpadPaperStyle = .grid
        var lastAllowFinger: Bool = false
        var lastToolPickerVisible: Bool = false

        private var currentFitScale: CGFloat = 1.0
        private var hasAppliedInitialFit: Bool = false

        init(parent: GoodNotesScratchpadCanvasRepresentable) {
            self.parent = parent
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

        func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
            Task { @MainActor in
                parent.controller.activeCanvasID = "scratchpad"
            }
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            guard !suppressDelegate else { return }
            let updated = canvasView.drawing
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
                    .padding(.bottom, 12)
                    .padding(.horizontal, 12)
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
