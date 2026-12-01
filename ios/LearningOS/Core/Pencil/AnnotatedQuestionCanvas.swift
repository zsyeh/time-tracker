import PencilKit
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

// MARK: - GoodNotes-Grade Palm Rejection & Gesture Arbitration

/// Pure palm-rejection and gesture-arbitration policy consulted by `GoodNotesPKCanvasView`
/// so resting a hand/palm on the iPad screen never triggers accidental pinch-zoom or blocks finger scrolling.
struct PalmTouchGate {
    /// On iPadOS capacitive digitizers, a normal fingertip/thumb reports `majorRadius` around 20–45pt.
    /// Only treat truly massive palm/wrist blobs (`>= 65pt`) as radius-based palms for 1-finger panning,
    /// and NEVER block normal finger scrolling by radius alone.
    static let massivePalmMajorRadiusThreshold: CGFloat = 65.0
    /// Slightly tighter radius ceiling for 2-finger pinch-zoom so palm blobs (`>= 52pt`) cannot trigger zoom
    /// while normal 20–45pt fingertips still pinch effortlessly.
    static let pinchPalmMajorRadiusThreshold: CGFloat = 52.0
    /// Two real human fingertips starting a pinch are typically >= 50–65pt center-to-center; adjacent
    /// palm/pinky skin patches are 15–35pt apart and cause instant 400% zoom explosions.
    static let minimumPinchStartDistance: CGFloat = 40.0
    /// Cooldown after Apple Pencil lifts before a 2-finger pinch can begin, covering natural pauses between strokes.
    static let postPencilPinchCooldown: CFTimeInterval = 0.55

    struct ActiveDirectTouch: Equatable {
        let maxRadius: CGFloat
        let startedDuringPencil: Bool
        let startedShortlyAfterPencil: Bool
        let coexistedWithPencil: Bool
        let location: CGPoint

        init(
            maxRadius: CGFloat,
            startedDuringPencil: Bool,
            startedShortlyAfterPencil: Bool,
            coexistedWithPencil: Bool? = nil,
            location: CGPoint = .zero
        ) {
            self.maxRadius = maxRadius
            self.startedDuringPencil = startedDuringPencil
            self.startedShortlyAfterPencil = startedShortlyAfterPencil
            self.coexistedWithPencil = coexistedWithPencil ?? startedDuringPencil
            self.location = location
        }

        /// True only when a touch is unambiguously a palm (landed before/during Apple Pencil and coexisted
        /// with it on the glass, or a massive >= 65pt palm/wrist contact). Normal 20–45pt fingertips are NEVER palms.
        var isPalm: Bool {
            if startedDuringPencil || coexistedWithPencil { return true }
            if maxRadius >= PalmTouchGate.massivePalmMajorRadiusThreshold { return true }
            return false
        }

        /// Stricter palm test used specifically for 2-finger pinch-zoom (never blocks 1-finger pan).
        var isPalmForPinch: Bool {
            if isPalm { return true }
            if maxRadius >= PalmTouchGate.pinchPalmMajorRadiusThreshold { return true }
            return false
        }
    }

    static func shouldAllowPinch(
        isZoomLocked: Bool = false,
        isPencilActive: Bool,
        isPencilHovering: Bool = false,
        secondsSincePencilEnded: CFTimeInterval,
        activeDirectTouches: [ActiveDirectTouch],
        touchSpan: CGFloat? = nil
    ) -> Bool {
        if isZoomLocked { return false }
        if isPencilActive || isPencilHovering { return false }
        if secondsSincePencilEnded >= 0 && secondsSincePencilEnded < postPencilPinchCooldown {
            return false
        }
        // Reject resting hand contacts with 3+ touch blobs.
        if activeDirectTouches.count > 2 {
            return false
        }
        // Never allow pinch-zoom if any active touch is a confirmed palm contact.
        if activeDirectTouches.contains(where: \.isPalmForPinch) {
            return false
        }
        // Reject ultra-close adjacent palm/pinky contact patches whose tiny initial span causes 400% zoom jumps.
        let resolvedSpan: CGFloat? = {
            if let span = touchSpan { return span }
            guard activeDirectTouches.count == 2 else { return nil }
            let p0 = activeDirectTouches[0].location
            let p1 = activeDirectTouches[1].location
            if p0 == .zero && p1 == .zero { return nil }
            return hypot(p1.x - p0.x, p1.y - p0.y)
        }()
        if let span = resolvedSpan, span < minimumPinchStartDistance {
            return false
        }
        return true
    }

    static func shouldAllowPan(
        isPencilActive: Bool,
        allowFingerDrawing: Bool,
        activeDirectTouches: [ActiveDirectTouch]
    ) -> Bool {
        if isPencilActive { return false }
        // Only block pan if EVERY active touch is a confirmed palm (coexisted with Apple Pencil
        // or massive >= 65pt wrist/palm contact) with zero independent finger touches.
        if !activeDirectTouches.isEmpty && activeDirectTouches.allSatisfy(\.isPalm) {
            return false
        }
        return true
    }
}

/// Passive, non-interfering touch observer attached to `GoodNotesPKCanvasView`.
/// Tracks live Apple Pencil contact and direct-touch radii with weak touch storage and staleness TTLs
/// so an orphaned UITouch can NEVER permanently lock canvas scrolling.
final class PalmAwareTouchTracker: UIGestureRecognizer {
    private struct TrackedPencil {
        weak var touch: UITouch?
        var lastUpdatedTime: CFTimeInterval
    }

    private struct TrackedDirect {
        weak var touch: UITouch?
        var maxRadius: CGFloat
        let startedDuringPencil: Bool
        let startedShortlyAfterPencil: Bool
        var coexistedWithPencil: Bool
        var lastUpdatedTime: CFTimeInterval
    }

    var onPencilTouchBegan: (() -> Void)?
    var onPinchContaminated: (() -> Void)?

    private var activePencilTouches: [ObjectIdentifier: TrackedPencil] = [:]
    private var activeDirectTouches: [ObjectIdentifier: TrackedDirect] = [:]
    private(set) var lastPencilActivityTime: CFTimeInterval = -1000.0
    private(set) var lastPencilEndTime: CFTimeInterval = -1000.0

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        requiresExclusiveTouchType = false
        allowedTouchTypes = [
            NSNumber(value: UITouch.TouchType.direct.rawValue),
            NSNumber(value: UITouch.TouchType.pencil.rawValue),
        ]
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func shouldRequireFailure(of otherGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func shouldBeRequiredToFail(by otherGestureRecognizer: UIGestureRecognizer) -> Bool { false }

    func isPencilTouching(isDrawingGestureActive: Bool = false, now: CFTimeInterval = CACurrentMediaTime()) -> Bool {
        pruneStaleTouches(now: now, isDrawingGestureActive: isDrawingGestureActive)
        return !activePencilTouches.isEmpty
    }

    func secondsSincePencilActivity(now: CFTimeInterval = CACurrentMediaTime()) -> CFTimeInterval {
        now - lastPencilActivityTime
    }

    func secondsSincePencilEnded(now: CFTimeInterval = CACurrentMediaTime()) -> CFTimeInterval {
        now - lastPencilEndTime
    }

    func markPencilEnded(now: CFTimeInterval = CACurrentMediaTime()) {
        activePencilTouches.removeAll()
        lastPencilEndTime = now
    }

    func currentDirectTouchSnapshots(in targetView: UIView? = nil, now: CFTimeInterval = CACurrentMediaTime()) -> [PalmTouchGate.ActiveDirectTouch] {
        pruneStaleTouches(now: now, isDrawingGestureActive: false)
        let refView = targetView ?? self.view
        return activeDirectTouches.values.map { entry in
            let loc = entry.touch.map { $0.location(in: refView) } ?? .zero
            return PalmTouchGate.ActiveDirectTouch(
                maxRadius: entry.maxRadius,
                startedDuringPencil: entry.startedDuringPencil,
                startedShortlyAfterPencil: entry.startedShortlyAfterPencil,
                coexistedWithPencil: entry.coexistedWithPencil,
                location: loc
            )
        }
    }

    func currentDirectTouchSpan(in targetView: UIView? = nil, now: CFTimeInterval = CACurrentMediaTime()) -> CGFloat? {
        pruneStaleTouches(now: now, isDrawingGestureActive: false)
        guard activeDirectTouches.count == 2 else { return nil }
        let refView = targetView ?? self.view
        let points = activeDirectTouches.values.compactMap { $0.touch?.location(in: refView) }
        guard points.count == 2 else { return nil }
        return hypot(points[1].x - points[0].x, points[1].y - points[0].y)
    }

    func pruneStaleTouches(now: CFTimeInterval = CACurrentMediaTime(), isDrawingGestureActive: Bool = false) {
        let hostWindow = self.view?.window
        activePencilTouches = activePencilTouches.filter { _, entry in
            guard let touch = entry.touch else { return false }
            if touch.phase == .ended || touch.phase == .cancelled { return false }
            if let hw = hostWindow, touch.window !== hw { return false }
            let age = now - entry.lastUpdatedTime
            if !isDrawingGestureActive && age > 0.45 { return false }
            if age > 1.5 { return false }
            return true
        }
        activeDirectTouches = activeDirectTouches.filter { _, entry in
            guard let touch = entry.touch else { return false }
            if touch.phase == .ended || touch.phase == .cancelled { return false }
            if let hw = hostWindow, touch.window !== hw { return false }
            if (now - entry.lastUpdatedTime) > 12.0 { return false }
            return true
        }
    }

    private func poisonExistingDirectTouchesAsPalm() {
        for key in activeDirectTouches.keys {
            activeDirectTouches[key]?.coexistedWithPencil = true
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        let now = CACurrentMediaTime()
        pruneStaleTouches(now: now, isDrawingGestureActive: false)
        var sawPencil = false
        var sawPalmContamination = false
        for touch in touches {
            let id = ObjectIdentifier(touch)
            if touch.type == .pencil {
                activePencilTouches[id] = TrackedPencil(touch: touch, lastUpdatedTime: now)
                lastPencilActivityTime = now
                lastPencilEndTime = now
                sawPencil = true
            } else if touch.type == .direct {
                let duringPencil = !activePencilTouches.isEmpty
                let shortlyAfter = (now - lastPencilEndTime) < PalmTouchGate.postPencilPinchCooldown
                activeDirectTouches[id] = TrackedDirect(
                    touch: touch,
                    maxRadius: touch.majorRadius,
                    startedDuringPencil: duringPencil,
                    startedShortlyAfterPencil: shortlyAfter,
                    coexistedWithPencil: duringPencil,
                    lastUpdatedTime: now
                )
                if touch.majorRadius >= PalmTouchGate.pinchPalmMajorRadiusThreshold || activeDirectTouches.count > 2 {
                    sawPalmContamination = true
                }
            }
        }
        if sawPencil {
            // Retroactively mark any resting palm that landed BEFORE Apple Pencil touched the glass!
            poisonExistingDirectTouchesAsPalm()
            onPencilTouchBegan?()
        } else if sawPalmContamination {
            onPinchContaminated?()
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        let now = CACurrentMediaTime()
        var sawPencil = false
        var sawPalmContamination = false
        for touch in touches {
            let id = ObjectIdentifier(touch)
            if touch.type == .pencil {
                activePencilTouches[id] = TrackedPencil(touch: touch, lastUpdatedTime: now)
                lastPencilActivityTime = now
                lastPencilEndTime = now
                sawPencil = true
            } else if touch.type == .direct, var existing = activeDirectTouches[id] {
                if touch.majorRadius > existing.maxRadius {
                    existing.maxRadius = touch.majorRadius
                }
                if !activePencilTouches.isEmpty {
                    existing.coexistedWithPencil = true
                }
                existing.lastUpdatedTime = now
                activeDirectTouches[id] = existing
                if existing.maxRadius >= PalmTouchGate.pinchPalmMajorRadiusThreshold {
                    sawPalmContamination = true
                }
            }
        }
        if sawPencil {
            poisonExistingDirectTouchesAsPalm()
        } else if sawPalmContamination {
            onPinchContaminated?()
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        let now = CACurrentMediaTime()
        for touch in touches {
            let id = ObjectIdentifier(touch)
            if touch.type == .pencil {
                activePencilTouches.removeValue(forKey: id)
                lastPencilEndTime = now
            } else if touch.type == .direct {
                activeDirectTouches.removeValue(forKey: id)
            }
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        let now = CACurrentMediaTime()
        for touch in touches {
            let id = ObjectIdentifier(touch)
            if touch.type == .pencil {
                activePencilTouches.removeValue(forKey: id)
                lastPencilEndTime = now
            } else if touch.type == .direct {
                activeDirectTouches.removeValue(forKey: id)
            }
        }
    }

    override func reset() {
        super.reset()
        activePencilTouches.removeAll()
        activeDirectTouches.removeAll()
    }
}

// MARK: - Razor-Sharp Apple-Native Zooming PKCanvasView

/// Native `PKCanvasView` subclass that acts directly as the scrolling & zooming `UIScrollView`.
/// Because `PKCanvasView` owns `zoomScale` directly (instead of being upscaled by an ancestor
/// `UIView.transform`), PencilKit's internal `PKTiledView` re-tessellates and renders vector
/// Metal ink tiles at full `zoomScale * screenScale` resolution — identical in crispness to
/// Apple Notes and Freeform at every zoom level from 40% to 400%.
final class GoodNotesPKCanvasView: PKCanvasView {
    /// Crisp, controlled GoodNotes-like deceleration (`.fast` = 0.99 vs UIScrollView's slippery `.normal` = 0.998).
    static let goodNotesDecelerationRate: UIScrollView.DecelerationRate = .fast

    var onViewportSizeChanged: ((CGSize) -> Void)?
    var onTransformOrScrollTick: (() -> Void)?
    weak var trackedZoomView: UIView?
    var expectedCanonicalSize: CGSize = .zero
    private var lastReportedSize: CGSize = .zero
    private var allowFingerDrawingMode: Bool = false
    private(set) var isZoomLocked: Bool = false
    private let touchTracker = PalmAwareTouchTracker()
    private var pencilHoverRecognizer: UIHoverGestureRecognizer?
    private var pencilHoverActive: Bool = false
    private var lastPencilHoverEventTime: CFTimeInterval = -1000.0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isScrollEnabled = true
        delaysContentTouches = false
        canCancelContentTouches = true
        bounces = true
        // Disable rubber-band over-zoom bounce so zoom clamps cleanly at 40%–400% with zero
        // post-release CoreAnimation model-vs-presentation desync between ink and paper.
        bouncesZoom = false
        alwaysBounceVertical = true
        alwaysBounceHorizontal = false
        showsVerticalScrollIndicator = true
        showsHorizontalScrollIndicator = false
        decelerationRate = Self.goodNotesDecelerationRate
        contentInsetAdjustmentBehavior = .never
        // Establish non-trivial zoom bounds before configuring gesture recognizers so UIKit
        // instantiates `pinchGestureRecognizer` immediately in init.
        minimumZoomScale = 0.2
        maximumZoomScale = 4.0

        touchTracker.onPencilTouchBegan = { [weak self] in
            self?.cancelActiveViewportGestures(cancelPan: true, cancelPinch: true)
        }
        touchTracker.onPinchContaminated = { [weak self] in
            self?.cancelActiveViewportGestures(cancelPan: false, cancelPinch: true)
        }
        addGestureRecognizer(touchTracker)

        // Track Apple Pencil hover (iPad Pro / Air M-series) so resting a palm while hovering
        // between words never triggers accidental 2-finger pinch-zoom explosions.
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handlePencilHover(_:)))
        hover.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        addGestureRecognizer(hover)
        pencilHoverRecognizer = hover

        enforceScrollAndGesturePolicy()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// True while PencilKit's drawing gesture is actively capturing Apple Pencil points.
    var isActivelyDrawing: Bool {
        let state = drawingGestureRecognizer.state
        return state == .began || state == .changed
    }

    /// True only when Apple Pencil is genuinely touching the glass (guards against a stuck
    /// `drawingGestureRecognizer` permanently blocking finger scrolling after thick pencil strokes).
    var isPencilCurrentlyActive: Bool {
        let drawingActive = isActivelyDrawing
        if touchTracker.isPencilTouching(isDrawingGestureActive: drawingActive) {
            return true
        }
        if drawingActive && touchTracker.secondsSincePencilActivity() < 0.35 {
            return true
        }
        return false
    }

    /// True while Apple Pencil is hovering within ~12mm above the screen (with staleness TTL so it can never stick).
    var isPencilHovering: Bool {
        guard pencilHoverActive else { return false }
        if (CACurrentMediaTime() - lastPencilHoverEventTime) > 1.2 {
            pencilHoverActive = false
            return false
        }
        return true
    }

    @objc private func handlePencilHover(_ recognizer: UIHoverGestureRecognizer) {
        let now = CACurrentMediaTime()
        switch recognizer.state {
        case .began, .changed:
            pencilHoverActive = true
            lastPencilHoverEventTime = now
            // If a resting palm just triggered a pinch while Pencil entered hover, abort it immediately.
            cancelActiveViewportGestures(cancelPan: false, cancelPinch: true)
        case .ended, .cancelled, .failed:
            pencilHoverActive = false
        default:
            break
        }
    }

    /// Cancels an in-flight palm-triggered pan or pinch gesture cleanly without permanently disabling it.
    func cancelActiveViewportGestures(cancelPan: Bool, cancelPinch: Bool) {
        if cancelPinch, let pinch = pinchGestureRecognizer,
           pinch.state == .began || pinch.state == .changed {
            pinch.isEnabled = false
            pinch.isEnabled = !isZoomLocked
        }
        if cancelPan,
           panGestureRecognizer.state == .began || panGestureRecognizer.state == .changed {
            panGestureRecognizer.isEnabled = false
            panGestureRecognizer.isEnabled = true
        }
    }

    /// Re-asserts scroll/gesture invariants so PencilKit tool changes (including thick `.pencil` strokes)
    /// can never silently disable scrolling or change finger pan touch requirements.
    func enforceScrollAndGesturePolicy() {
        if !isScrollEnabled {
            isScrollEnabled = true
        }
        let targetPolicy: PKCanvasViewDrawingPolicy = allowFingerDrawingMode ? .anyInput : .pencilOnly
        if drawingPolicy != targetPolicy {
            drawingPolicy = targetPolicy
        }
        let directTouch: [NSNumber] = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        panGestureRecognizer.allowedTouchTypes = directTouch
        panGestureRecognizer.minimumNumberOfTouches = allowFingerDrawingMode ? 2 : 1
        if !panGestureRecognizer.isEnabled {
            panGestureRecognizer.isEnabled = true
        }
        if let pinch = pinchGestureRecognizer {
            pinch.allowedTouchTypes = directTouch
            pinch.isEnabled = !isZoomLocked
        }
    }

    func applyTool(_ newTool: PKTool) {
        tool = newTool
        touchTracker.pruneStaleTouches(isDrawingGestureActive: false)
        enforceScrollAndGesturePolicy()
    }

    func handleStrokeDidBegin() {
        cancelActiveViewportGestures(cancelPan: true, cancelPinch: true)
    }

    func handleStrokeDidEnd() {
        touchTracker.markPencilEnded()
        enforceScrollAndGesturePolicy()
    }

    func setZoomLocked(_ locked: Bool) {
        isZoomLocked = locked
        if locked {
            cancelActiveViewportGestures(cancelPan: false, cancelPinch: true)
        }
        enforceScrollAndGesturePolicy()
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        let pencilActive = isPencilCurrentlyActive
        let directSnapshots = touchTracker.currentDirectTouchSnapshots(in: self)

        if gestureRecognizer === pinchGestureRecognizer {
            let span: CGFloat? = {
                if gestureRecognizer.numberOfTouches == 2 {
                    let p0 = gestureRecognizer.location(ofTouch: 0, in: self)
                    let p1 = gestureRecognizer.location(ofTouch: 1, in: self)
                    return hypot(p1.x - p0.x, p1.y - p0.y)
                }
                return touchTracker.currentDirectTouchSpan(in: self)
            }()
            guard PalmTouchGate.shouldAllowPinch(
                isZoomLocked: isZoomLocked,
                isPencilActive: pencilActive,
                isPencilHovering: isPencilHovering,
                secondsSincePencilEnded: touchTracker.secondsSincePencilEnded(),
                activeDirectTouches: directSnapshots,
                touchSpan: span
            ) else {
                return false
            }
            return super.gestureRecognizerShouldBegin(gestureRecognizer)
        }

        if gestureRecognizer === panGestureRecognizer {
            // Self-heal if PKCanvasView's drawingGestureRecognizer ever got stuck after a thick pencil stroke
            // while no Apple Pencil touch is actually present on the glass.
            if !pencilActive && isActivelyDrawing {
                let wasEnabled = drawingGestureRecognizer.isEnabled
                drawingGestureRecognizer.isEnabled = false
                drawingGestureRecognizer.isEnabled = wasEnabled
            }
            guard PalmTouchGate.shouldAllowPan(
                isPencilActive: pencilActive,
                allowFingerDrawing: allowFingerDrawingMode,
                activeDirectTouches: directSnapshots
            ) else {
                return false
            }
            return super.gestureRecognizerShouldBegin(gestureRecognizer)
        }

        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Self-heal if PencilKit ever collapsed contentSize after a tool/stroke update.
        let isViewportMoving = isDragging || isDecelerating || isZooming || isZoomBouncing
        if !isActivelyDrawing && !isZooming && expectedCanonicalSize.width > 20 && expectedCanonicalSize.height > 20 {
            let expectedW = expectedCanonicalSize.width * zoomScale
            let expectedH = expectedCanonicalSize.height * zoomScale
            if contentSize.width < expectedW - 2.0 || contentSize.height < expectedH - 2.0 {
                contentSize = CGSize(width: max(contentSize.width, expectedW), height: max(contentSize.height, expectedH))
            }
        }
        // Avoid touching background CALayer or inspecting subviews while Apple Pencil
        // is actively mid-stroke (unless a finger pan/zoom is simultaneously moving the viewport).
        if !isActivelyDrawing || isViewportMoving {
            onTransformOrScrollTick?()
        }
        let size = bounds.size
        if size.width > 20, size.height > 20,
           abs(size.width - lastReportedSize.width) > 0.5 || abs(size.height - lastReportedSize.height) > 0.5 {
            lastReportedSize = size
            onViewportSizeChanged?(size)
        }
    }

    func updateFingerPolicy(allowFingerDrawing: Bool) {
        allowFingerDrawingMode = allowFingerDrawing
        enforceScrollAndGesturePolicy()
    }

    /// Finds the exact UIView inside PKCanvasView that carries the zoomed PKDrawing coordinate space.
    /// Prefers the public `view` handed to `scrollViewWillBeginZooming(_:with:)`, falling back to
    /// inspecting non-indicator subviews once and caching the result to avoid per-frame BFS overhead.
    func resolveDrawingSpaceView(in host: UIView) -> UIView? {
        let z = max(0.01, zoomScale)
        if let zv = trackedZoomView, zv.isDescendant(of: self) {
            return zv
        }
        // Shallow BFS (depth <= 3) to locate the zoomed drawing container without relying on hardcoded indices.
        var queue: [(UIView, Int)] = subviews.map { ($0, 1) }
        var fallbackCandidate: UIView?
        while !queue.isEmpty {
            let (v, depth) = queue.removeFirst()
            let className = NSStringFromClass(type(of: v))
            if className.contains("ScrollIndicator") { continue }

            if abs(z - 1.0) > 0.02 {
                let p0 = v.convert(CGPoint.zero, to: host)
                let pX = v.convert(CGPoint(x: 100, y: 0), to: host)
                let sx = (pX.x - p0.x) / 100.0
                if abs(sx - z) < max(0.03, z * 0.04) {
                    trackedZoomView = v
                    return v
                }
            }
            if fallbackCandidate == nil,
               className.contains("AttachmentView") || className.contains("TiledCanvasView") {
                fallbackCandidate = v
            }
            if depth < 3 {
                for child in v.subviews {
                    queue.append((child, depth + 1))
                }
            }
        }
        if let fallbackCandidate {
            trackedZoomView = fallbackCandidate
        }
        return fallbackCandidate
    }

    /// Computes the exact affine transform mapping PKDrawing canonical coordinates `(x, y)` into `host` coordinates.
    /// Uses the presentation layer whenever CoreAnimation is animating the zoom/scroll layers so the paper &
    /// question surface stay frame-locked to PencilKit's rendered ink.
    func drawingToHostTransform(in host: UIView) -> CGAffineTransform {
        let z = max(0.01, zoomScale)
        if let dv = resolveDrawingSpaceView(in: host) {
            let hasActiveCAAnimation = (dv.layer.animationKeys()?.isEmpty == false)
                || (layer.animationKeys()?.isEmpty == false)
            if hasActiveCAAnimation,
               let dvPres = dv.layer.presentation(),
               let hostPres = host.layer.presentation() {
                let p0 = dvPres.convert(CGPoint.zero, to: hostPres)
                let pX = dvPres.convert(CGPoint(x: 100, y: 0), to: hostPres)
                let pY = dvPres.convert(CGPoint(x: 0, y: 100), to: hostPres)
                let sx = (pX.x - p0.x) / 100.0
                let sy = (pY.y - p0.y) / 100.0
                if sx > 0.05, sy > 0.05, sx.isFinite, sy.isFinite, p0.x.isFinite, p0.y.isFinite {
                    return CGAffineTransform(a: sx, b: 0, c: 0, d: sy, tx: p0.x, ty: p0.y)
                }
            }
            let p0 = dv.convert(CGPoint.zero, to: host)
            let pX = dv.convert(CGPoint(x: 100, y: 0), to: host)
            let pY = dv.convert(CGPoint(x: 0, y: 100), to: host)
            let sx = (pX.x - p0.x) / 100.0
            let sy = (pY.y - p0.y) / 100.0
            if sx > 0.05, sy > 0.05,
               abs(sx - z) < max(0.04, z * 0.06),
               abs(sy - z) < max(0.04, z * 0.06) {
                return CGAffineTransform(a: sx, b: 0, c: 0, d: sy, tx: p0.x, ty: p0.y)
            }
            // Cached candidate didn't match current zoomScale; clear so the next zoom re-resolves cleanly.
            trackedZoomView = nil
        }
        let ox = contentOffset.x
        let oy = contentOffset.y
        return CGAffineTransform(a: z, b: 0, c: 0, d: z, tx: -ox, ty: -oy)
    }
}

/// Layered host pairing a non-interactive, transform-synchronized background surface (question cards +
/// hardware-tiled paper) underneath a transparent, native-zooming `GoodNotesPKCanvasView`.
public final class GoodNotesCanvasHostView: UIView {
    let backgroundClipView = UIView()
    let backgroundContentView = UIView()
    let canvasView = GoodNotesPKCanvasView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        clipsToBounds = true

        backgroundClipView.backgroundColor = .clear
        backgroundClipView.clipsToBounds = true
        backgroundClipView.isUserInteractionEnabled = false
        addSubview(backgroundClipView)

        backgroundContentView.backgroundColor = .clear
        backgroundContentView.isUserInteractionEnabled = false
        backgroundContentView.layer.anchorPoint = .zero
        backgroundContentView.layer.position = .zero
        backgroundClipView.addSubview(backgroundContentView)

        addSubview(canvasView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        backgroundClipView.frame = bounds
        canvasView.frame = bounds
    }
}

// MARK: - Coordinate-Locked GoodNotes Question + Answer + Infinite Writing Canvas

/// GoodNotes-grade coordinate-locked zoomable question & inline answer canvas with razor-sharp
/// native-vector PencilKit ink and infinite downward writing expansion.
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
    /// Increment ONLY when the user explicitly taps external +/-/reset zoom controls.
    /// Pinch-to-zoom reports its scale upward for display without bumping this revision,
    /// guaranteeing a pinch gesture can NEVER echo back into `applyExternalZoomMultiplier`.
    public var externalZoomCommandRevision: Int = 0
    public var minimumZoomMultiplier: CGFloat = 0.4
    public var bottomContentInset: CGFloat = 128
    public var allowDrawing: Bool = true
    public var isActiveSurface: Bool = true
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
        externalZoomCommandRevision: Int = 0,
        minimumZoomMultiplier: CGFloat = 0.4,
        bottomContentInset: CGFloat = 128,
        allowDrawing: Bool = true,
        isActiveSurface: Bool = true,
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
        self.externalZoomCommandRevision = externalZoomCommandRevision
        self.minimumZoomMultiplier = minimumZoomMultiplier
        self.bottomContentInset = bottomContentInset
        self.allowDrawing = allowDrawing
        self.isActiveSurface = isActiveSurface
        self.infiniteVerticalWriting = infiniteVerticalWriting
        self.writingPaperStyle = writingPaperStyle
        self.isDarkBackground = isDarkBackground
        self.onZoomMultiplierChanged = onZoomMultiplierChanged
        self.onOverlayChanged = onOverlayChanged
        self.onCanvasReady = onCanvasReady
    }

    public func makeUIView(context: Context) -> GoodNotesCanvasHostView {
        let host = GoodNotesCanvasHostView()
        let bg = host.backgroundContentView
        let canvas = host.canvasView

        let initialRect = CGRect(x: 0, y: 0, width: Coordinator.canonicalWidth, height: 900)
        bg.bounds = initialRect

        let paperBelow = GoodNotesPaperSheetView(frame: initialRect)
        paperBelow.paperStyle = writingPaperStyle
        paperBelow.isDarkPaper = isDarkBackground
        paperBelow.transparentWhenBlank = false
        paperBelow.isUserInteractionEnabled = false
        paperBelow.isHidden = !infiniteVerticalWriting
        bg.addSubview(paperBelow)

        let cardsHost = UIView(frame: initialRect)
        cardsHost.backgroundColor = .clear
        cardsHost.isUserInteractionEnabled = false
        bg.addSubview(cardsHost)

        canvas.delegate = context.coordinator
        canvas.minimumZoomScale = 0.2
        canvas.maximumZoomScale = 4.0
        canvas.zoomScale = 1.0
        canvas.expectedCanonicalSize = initialRect.size
        canvas.contentSize = initialRect.size
        canvas.updateFingerPolicy(allowFingerDrawing: controller.allowFingerDrawing)
        canvas.setZoomLocked(controller.isZoomLocked)
        canvas.applyTool(controller.currentPKTool(isDarkPaper: false))

        let inkVisible = allowDrawing && controller.showOverlayInk
        canvas.drawingGestureRecognizer.isEnabled = inkVisible
        canvas.drawing = inkVisible ? overlayDrawing : PKDrawing()

        let coord = context.coordinator
        coord.hostView = host
        coord.backgroundContentView = bg
        coord.paperBelowView = paperBelow
        coord.cardsHost = cardsHost
        coord.canvasView = canvas
        coord.lastDrawingRevision = drawingRevision
        coord.lastToolRevision = controller.toolRevision
        coord.lastAllowFinger = controller.allowFingerDrawing
        coord.lastZoomLocked = controller.isZoomLocked
        coord.lastShowOverlay = inkVisible
        coord.lastToolPickerAttached = false
        coord.lastExternalZoom = externalZoomMultiplier
        coord.lastExternalZoomCommandRevision = externalZoomCommandRevision
        coord.lastPaperStyle = writingPaperStyle
        coord.lastDarkBackground = isDarkBackground

        canvas.onViewportSizeChanged = { [weak coord] newSize in
            coord?.handleViewportResize(newSize)
        }
        canvas.onTransformOrScrollTick = { [weak coord] in
            coord?.syncBackgroundTransform(animated: false)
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

        if allowDrawing && isActiveSurface && controller.showSystemToolPicker && controller.showOverlayInk {
            coord.lastToolPickerAttached = true
            coord.syncToolPicker(visible: true, for: canvas)
        }

        DispatchQueue.main.async { onCanvasReady?(canvas) }
        return host
    }

    public func updateUIView(_ host: GoodNotesCanvasHostView, context: Context) {
        guard let canvas = context.coordinator.canvasView else { return }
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

        // 3. Sync Pencil / Finger policy & Zoom Lock
        if coord.lastAllowFinger != controller.allowFingerDrawing {
            coord.lastAllowFinger = controller.allowFingerDrawing
            canvas.updateFingerPolicy(allowFingerDrawing: controller.allowFingerDrawing)
        }

        if coord.lastZoomLocked != controller.isZoomLocked {
            coord.lastZoomLocked = controller.isZoomLocked
            canvas.setZoomLocked(controller.isZoomLocked)
        }

        // 4. Sync overlay ink visibility & drawing gesture enablement (always keep scrolling enabled!)
        let shouldShowInk = allowDrawing && controller.showOverlayInk
        if coord.lastShowOverlay != shouldShowInk {
            coord.cancelPendingDrawingSync()
            coord.lastShowOverlay = shouldShowInk
            canvas.drawingGestureRecognizer.isEnabled = shouldShowInk
            coord.suppressDelegate = true
            canvas.drawing = shouldShowInk ? overlayDrawing : PKDrawing()
            coord.suppressDelegate = false
            canvas.enforceScrollAndGesturePolicy()
        }

        // 5. Sync active custom pen / eraser tool (only when system PKToolPicker is closed)
        if !controller.showSystemToolPicker && coord.lastToolRevision != controller.toolRevision {
            coord.lastToolRevision = controller.toolRevision
            canvas.applyTool(controller.currentPKTool(isDarkPaper: false))
        }

        // 6. Sync external drawing load/clear (never serialize mid-stroke!)
        if coord.lastDrawingRevision != drawingRevision {
            coord.cancelPendingDrawingSync()
            coord.lastDrawingRevision = drawingRevision
            if shouldShowInk {
                coord.suppressDelegate = true
                canvas.drawing = overlayDrawing
                coord.suppressDelegate = false
            }
            let maxY = overlayDrawing.bounds.isNull ? 0 : overlayDrawing.bounds.maxY
            coord.ensureHeightCovers(strokeMaxY: maxY)
        }

        // 7. Sync shared native PKToolPicker ONLY on the single active visible drawing surface
        let shouldAttachToolPicker = allowDrawing && isActiveSurface && controller.showSystemToolPicker && controller.showOverlayInk
        if coord.lastToolPickerAttached != shouldAttachToolPicker {
            coord.lastToolPickerAttached = shouldAttachToolPicker
            coord.syncToolPicker(visible: shouldAttachToolPicker, for: canvas)
        }

        // 8. Sync explicit external zoom button commands ONLY (never echo back from pinch-to-zoom!)
        if coord.lastExternalZoomCommandRevision != externalZoomCommandRevision,
           let targetMult = externalZoomMultiplier {
            coord.lastExternalZoomCommandRevision = externalZoomCommandRevision
            coord.lastExternalZoom = targetMult
            coord.applyExternalZoomMultiplier(targetMult)
        }
    }

    public static func dismantleUIView(_ uiView: GoodNotesCanvasHostView, coordinator: Coordinator) {
        coordinator.cancelZoomAnimation()
        coordinator.flushPendingDrawingSync(forceImmediate: true)
        if coordinator.lastToolPickerAttached {
            coordinator.lastToolPickerAttached = false
            Task { @MainActor in
                PencilToolPickerManager.shared.detach(canvas: uiView.canvasView)
            }
        }
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    public final class Coordinator: NSObject, PKCanvasViewDelegate {
        static let canonicalWidth: CGFloat = 820.0
        static let horizontalPadding: CGFloat = 24.0
        static let maxInfiniteHeight: CGFloat = 24000.0

        var parent: AnnotatedQuestionCanvas
        weak var hostView: GoodNotesCanvasHostView?
        weak var backgroundContentView: UIView?
        weak var paperBelowView: GoodNotesPaperSheetView?
        weak var cardsHost: UIView?
        weak var canvasView: GoodNotesPKCanvasView?

        var suppressDelegate = false
        var lastDrawingRevision: Int = -1
        var lastToolRevision: Int = -1
        var lastAllowFinger: Bool = false
        var lastZoomLocked: Bool = false
        var lastShowOverlay: Bool = true
        var lastToolPickerAttached: Bool = false
        var lastExternalZoom: CGFloat?
        var lastExternalZoomCommandRevision: Int = 0
        var lastPaperStyle: ScratchpadPaperStyle = .blank
        var lastDarkBackground: Bool = false

        private var lastContentSignature: String = ""
        private var currentFitScale: CGFloat = 1.0
        private var hasAppliedInitialFit: Bool = false
        private var contentCardsBottomY: CGFloat = 0.0
        private var documentHeight: CGFloat = 900.0
        private var lastAppliedBgTransform: CGAffineTransform?
        private var pendingDrawingSyncWorkItem: DispatchWorkItem?
        private var hasPendingDrawingSync: Bool = false

        private struct ZoomAnimationState {
            let startTime: CFTimeInterval
            let duration: CFTimeInterval
            let startZoom: CGFloat
            let targetZoom: CGFloat
            let centerXCanonical: CGFloat
            let centerYCanonical: CGFloat
        }
        private var zoomDisplayLink: CADisplayLink?
        private var zoomAnimation: ZoomAnimationState?

        init(parent: AnnotatedQuestionCanvas) {
            self.parent = parent
        }

        func rebuildContentIfNeeded(
            images: [UIImage],
            answerImages: [UIImage],
            showAnswer: Bool,
            isLoadingAnswerImages: Bool,
            hasAnswerMarkdown: Bool,
            drawingBoundsMaxY: @autoclosure () -> CGFloat,
            force: Bool
        ) {
            let qSig = images.map { "\(ObjectIdentifier($0).hashValue)" }.joined(separator: ",")
            let aSig = showAnswer ? answerImages.map { "\(ObjectIdentifier($0).hashValue)" }.joined(separator: ",") : ""
            let sig = "\(qSig)|\(showAnswer)|\(isLoadingAnswerImages)|\(hasAnswerMarkdown)|\(parent.infiniteVerticalWriting)|\(aSig)"
            guard force || sig != lastContentSignature else { return }
            let resolvedDrawingMaxY = drawingBoundsMaxY()
            let questionChanged = !lastContentSignature.hasPrefix("\(qSig)|")
            lastContentSignature = sig

            guard let cardsHost = cardsHost,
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
            let drawingRequiredHeight: CGFloat = resolvedDrawingMaxY > 1 ? (resolvedDrawingMaxY + (parent.infiniteVerticalWriting ? 900 : 480)) : 0
            let baseTargetHeight = min(Self.maxInfiniteHeight, max(720, y + initialExtraWriting, drawingRequiredHeight))
            documentHeight = questionChanged ? baseTargetHeight : max(documentHeight, baseTargetHeight)

            applyDocumentHeight(documentHeight, preserveScrollPosition: !questionChanged)

            if canvas.bounds.width > 20 {
                if !hasAppliedInitialFit || questionChanged {
                    applyFitToWidth(viewportSize: canvas.bounds.size, resetToTop: questionChanged)
                } else {
                    updateInsetsAndCentering(viewportSize: canvas.bounds.size)
                    syncBackgroundTransform(animated: false)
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
            guard strokeMaxY.isFinite && strokeMaxY > 1 else { return }
            let threshold = parent.infiniteVerticalWriting ? 750.0 : 380.0
            guard strokeMaxY > documentHeight - threshold else { return }
            let step: CGFloat = parent.infiniteVerticalWriting ? 1000.0 : 600.0
            let desired = min(Self.maxInfiniteHeight, max(documentHeight + step, strokeMaxY + step))
            guard desired > documentHeight + 1 else { return }
            documentHeight = desired
            applyDocumentHeight(desired, preserveScrollPosition: true)
        }

        private func expandCanvasDownwardByPull() {
            guard parent.infiniteVerticalWriting, documentHeight < Self.maxInfiniteHeight else { return }
            let nextHeight = min(Self.maxInfiniteHeight, documentHeight + 1000.0)
            guard nextHeight > documentHeight + 1 else { return }
            documentHeight = nextHeight
            applyDocumentHeight(nextHeight, preserveScrollPosition: true)
        }

        private func applyDocumentHeight(_ newHeight: CGFloat, preserveScrollPosition: Bool) {
            guard let canvas = canvasView,
                  let bg = backgroundContentView,
                  let cardsHost = cardsHost else { return }

            let width = Self.canonicalWidth
            let newBounds = CGRect(x: 0, y: 0, width: width, height: newHeight)
            let currentZoom = canvas.zoomScale
            let savedOffset = canvas.contentOffset

            bg.bounds = newBounds
            cardsHost.frame = newBounds
            if let paper = paperBelowView {
                paper.frame = newBounds
                updateWritingPaperAppearance()
            }

            canvas.expectedCanonicalSize = CGSize(width: width, height: newHeight)
            canvas.contentSize = CGSize(width: width * currentZoom, height: newHeight * currentZoom)
            if preserveScrollPosition && !canvas.isDragging && !canvas.isDecelerating {
                canvas.contentOffset = savedOffset
            }
            lastAppliedBgTransform = nil
            syncBackgroundTransform(animated: false)
        }

        private static func transformsNearlyEqual(_ lhs: CGAffineTransform, _ rhs: CGAffineTransform) -> Bool {
            abs(lhs.a - rhs.a) < 1e-4
                && abs(lhs.d - rhs.d) < 1e-4
                && abs(lhs.tx - rhs.tx) < 0.05
                && abs(lhs.ty - rhs.ty) < 0.05
                && abs(lhs.b - rhs.b) < 1e-4
                && abs(lhs.c - rhs.c) < 1e-4
        }

        func syncBackgroundTransform(animated: Bool) {
            guard let canvas = canvasView,
                  let host = hostView,
                  let bg = backgroundContentView else { return }
            let matrix = canvas.drawingToHostTransform(in: host)
            if !animated, let prev = lastAppliedBgTransform, Self.transformsNearlyEqual(prev, matrix) {
                return
            }
            lastAppliedBgTransform = matrix
            if animated {
                bg.layer.position = .zero
                bg.transform = matrix
            } else {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                bg.layer.position = .zero
                bg.layer.setAffineTransform(matrix)
                CATransaction.commit()
            }
        }

        func handleViewportResize(_ viewportSize: CGSize) {
            guard let canvas = canvasView, viewportSize.width > 20 else { return }
            let newFitScale = max(0.22, (viewportSize.width - Self.horizontalPadding) / Self.canonicalWidth)

            if !hasAppliedInitialFit {
                applyFitToWidth(viewportSize: viewportSize, resetToTop: true)
                return
            }

            let oldFit = currentFitScale > 0 ? currentFitScale : newFitScale
            var relativeZoom = canvas.zoomScale / oldFit
            if abs(relativeZoom - 1.0) < 0.08 {
                relativeZoom = 1.0
            }

            let verticalProgress: CGFloat = {
                let scrollable = max(1, canvas.contentSize.height)
                return max(0, (canvas.contentOffset.y + canvas.contentInset.top) / scrollable)
            }()

            let minZoomMult = max(0.3, min(1.0, parent.minimumZoomMultiplier))
            currentFitScale = newFitScale
            canvas.minimumZoomScale = max(0.15, newFitScale * minZoomMult)
            canvas.maximumZoomScale = max(newFitScale * 4.0, 3.0)

            let targetZoom = min(canvas.maximumZoomScale, max(canvas.minimumZoomScale, newFitScale * relativeZoom))
            canvas.zoomScale = targetZoom
            canvas.contentSize = CGSize(width: Self.canonicalWidth * targetZoom, height: documentHeight * targetZoom)
            updateInsetsAndCentering(viewportSize: viewportSize)

            let maxOffsetX = max(-canvas.contentInset.left, canvas.contentSize.width - viewportSize.width + canvas.contentInset.right)
            let clampedX = relativeZoom <= 1.02
                ? -canvas.contentInset.left
                : min(maxOffsetX, max(-canvas.contentInset.left, canvas.contentOffset.x))

            let maxOffsetY = max(-canvas.contentInset.top, canvas.contentSize.height - viewportSize.height + canvas.contentInset.bottom)
            let targetY = verticalProgress * canvas.contentSize.height - canvas.contentInset.top
            let clampedY = min(maxOffsetY, max(-canvas.contentInset.top, targetY))
            canvas.setContentOffset(CGPoint(x: clampedX, y: clampedY), animated: false)
            syncBackgroundTransform(animated: false)
        }

        private func applyFitToWidth(viewportSize: CGSize, resetToTop: Bool) {
            guard let canvas = canvasView, viewportSize.width > 20 else { return }
            let fitScale = max(0.22, (viewportSize.width - Self.horizontalPadding) / Self.canonicalWidth)
            let minZoomMult = max(0.3, min(1.0, parent.minimumZoomMultiplier))
            currentFitScale = fitScale
            hasAppliedInitialFit = true

            canvas.minimumZoomScale = max(0.15, fitScale * minZoomMult)
            canvas.maximumZoomScale = max(fitScale * 4.0, 3.0)
            let targetMult = parent.externalZoomMultiplier ?? 1.0
            let initialZoom = min(canvas.maximumZoomScale, max(canvas.minimumZoomScale, fitScale * targetMult))
            canvas.zoomScale = initialZoom
            canvas.contentSize = CGSize(width: Self.canonicalWidth * initialZoom, height: documentHeight * initialZoom)
            updateInsetsAndCentering(viewportSize: viewportSize)
            if resetToTop {
                canvas.setContentOffset(CGPoint(x: -canvas.contentInset.left, y: -canvas.contentInset.top), animated: false)
            }
            syncBackgroundTransform(animated: false)
        }

        func cancelZoomAnimation() {
            zoomDisplayLink?.invalidate()
            zoomDisplayLink = nil
            zoomAnimation = nil
        }

        func applyExternalZoomMultiplier(_ multiplier: CGFloat) {
            guard let canvas = canvasView, canvas.bounds.width > 20 else { return }
            if !hasAppliedInitialFit {
                applyFitToWidth(viewportSize: canvas.bounds.size, resetToTop: false)
                return
            }
            cancelZoomAnimation()
            let minZoomMult = max(0.3, min(1.0, parent.minimumZoomMultiplier))
            canvas.minimumZoomScale = max(0.15, currentFitScale * minZoomMult)
            canvas.maximumZoomScale = max(currentFitScale * 4.0, 3.0)
            let target = min(canvas.maximumZoomScale, max(canvas.minimumZoomScale, currentFitScale * multiplier))
            let viewport = canvas.bounds.size
            let oldZoom = max(0.01, canvas.zoomScale)
            let centerXCanonical = (canvas.contentOffset.x + viewport.width * 0.5) / oldZoom
            let centerYCanonical = (canvas.contentOffset.y + viewport.height * 0.5) / oldZoom

            if abs(target - oldZoom) < 0.002 {
                applyAtomicZoomStep(
                    scale: target,
                    centerXCanonical: centerXCanonical,
                    centerYCanonical: centerYCanonical
                )
                return
            }

            zoomAnimation = ZoomAnimationState(
                startTime: CACurrentMediaTime(),
                duration: 0.18,
                startZoom: oldZoom,
                targetZoom: target,
                centerXCanonical: centerXCanonical,
                centerYCanonical: centerYCanonical
            )
            let link = CADisplayLink(target: self, selector: #selector(stepZoomAnimation(_:)))
            link.add(to: .main, forMode: .common)
            zoomDisplayLink = link
        }

        @objc private func stepZoomAnimation(_ link: CADisplayLink) {
            guard let anim = zoomAnimation, let canvas = canvasView else {
                cancelZoomAnimation()
                return
            }
            if canvas.isDragging || canvas.isZooming {
                cancelZoomAnimation()
                return
            }
            let elapsed = CACurrentMediaTime() - anim.startTime
            let rawT = min(1.0, max(0.0, elapsed / max(0.01, anim.duration)))
            // Cubic ease-out for crisp GoodNotes-like feel
            let easedT = 1.0 - pow(1.0 - rawT, 3.0)
            let nextScale = anim.startZoom + (anim.targetZoom - anim.startZoom) * CGFloat(easedT)

            applyAtomicZoomStep(
                scale: nextScale,
                centerXCanonical: anim.centerXCanonical,
                centerYCanonical: anim.centerYCanonical
            )

            if rawT >= 1.0 {
                cancelZoomAnimation()
            }
        }

        private func applyAtomicZoomStep(scale: CGFloat, centerXCanonical: CGFloat, centerYCanonical: CGFloat) {
            guard let canvas = canvasView else { return }
            let viewport = canvas.bounds.size
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            canvas.zoomScale = scale
            canvas.contentSize = CGSize(width: Self.canonicalWidth * scale, height: documentHeight * scale)
            updateInsetsAndCentering(viewportSize: viewport)

            let minX = -canvas.contentInset.left
            let maxX = max(minX, canvas.contentSize.width - viewport.width + canvas.contentInset.right)
            let minY = -canvas.contentInset.top
            let maxY = max(minY, canvas.contentSize.height - viewport.height + canvas.contentInset.bottom)

            let desiredX = scale <= currentFitScale * 1.02
                ? minX
                : (centerXCanonical * scale - viewport.width * 0.5)
            let desiredY = centerYCanonical * scale - viewport.height * 0.5
            canvas.contentOffset = CGPoint(
                x: min(maxX, max(minX, desiredX)),
                y: min(maxY, max(minY, desiredY))
            )
            syncBackgroundTransform(animated: false)
            CATransaction.commit()
        }

        private func updateInsetsAndCentering(viewportSize: CGSize) {
            guard let canvas = canvasView else { return }
            let scaledWidth = Self.canonicalWidth * canvas.zoomScale
            let horizInset = max(Self.horizontalPadding / 2.0, (viewportSize.width - scaledWidth) / 2.0)
            let desired = UIEdgeInsets(
                top: 12,
                left: horizInset,
                bottom: parent.bottomContentInset,
                right: horizInset
            )
            if abs(canvas.contentInset.left - desired.left) > 0.5
                || abs(canvas.contentInset.right - desired.right) > 0.5
                || abs(canvas.contentInset.top - desired.top) > 0.5
                || abs(canvas.contentInset.bottom - desired.bottom) > 0.5 {
                canvas.contentInset = desired
            }
            canvas.alwaysBounceHorizontal = scaledWidth > viewportSize.width - 4
        }

        private func notifyZoomMultiplier(scale: CGFloat) {
            guard currentFitScale > 0 else { return }
            let minZoomMult = max(0.3, min(1.0, parent.minimumZoomMultiplier))
            let mult = max(minZoomMult, min(4.0, scale / currentFitScale))
            let rounded = (mult * 100).rounded() / 100
            lastExternalZoom = rounded
            parent.onZoomMultiplierChanged?(rounded)
        }

        // MARK: UIScrollViewDelegate (Note: intentionally do NOT implement viewForZooming so PKCanvasView zooms its own Metal PKTiledView!)

        public func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            cancelZoomAnimation()
        }

        public func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
            cancelZoomAnimation()
            if let view {
                canvasView?.trackedZoomView = view
            }
            syncBackgroundTransform(animated: false)
        }

        public func scrollViewDidScroll(_ scrollView: UIScrollView) {
            syncBackgroundTransform(animated: false)
        }

        public func scrollViewDidZoom(_ scrollView: UIScrollView) {
            // Do NOT mutate contentInset mid-pinch (mutating contentInset during an active pinch fights
            // UIScrollView/PKCanvasView's focal-point math and shifts PKTiledView horizontally!).
            syncBackgroundTransform(animated: false)
        }

        public func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            if let view {
                canvasView?.trackedZoomView = view
            }
            updateInsetsAndCentering(viewportSize: scrollView.bounds.size)
            syncBackgroundTransform(animated: false)
            notifyZoomMultiplier(scale: scale)
        }

        public func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            guard parent.infiniteVerticalWriting else { return }
            let bottomVisibleY = scrollView.contentOffset.y + scrollView.bounds.height - scrollView.contentInset.bottom
            if bottomVisibleY > scrollView.contentSize.height + 44 {
                expandCanvasDownwardByPull()
            }
        }

        // MARK: PKCanvasViewDelegate

        func cancelPendingDrawingSync() {
            pendingDrawingSyncWorkItem?.cancel()
            pendingDrawingSyncWorkItem = nil
            hasPendingDrawingSync = false
        }

        func flushPendingDrawingSync(forceImmediate: Bool) {
            guard hasPendingDrawingSync, let canvas = canvasView else { return }
            if !forceImmediate && canvas.isActivelyDrawing {
                scheduleCoalescedDrawingSync()
                return
            }
            pendingDrawingSyncWorkItem?.cancel()
            pendingDrawingSyncWorkItem = nil
            hasPendingDrawingSync = false

            let updated = canvas.drawing
            if !updated.bounds.isNull {
                ensureHeightCovers(strokeMaxY: updated.bounds.maxY)
            }
            parent.overlayDrawing = updated
            parent.onOverlayChanged(updated)
        }

        private func scheduleCoalescedDrawingSync() {
            pendingDrawingSyncWorkItem?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.flushPendingDrawingSync(forceImmediate: false)
            }
            pendingDrawingSyncWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: work)
        }

        public func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
            // Postpone SwiftUI state/binding sync while consecutive strokes are being written
            // so rapid math/Chinese strokes never suffer main-thread SwiftUI diff hitches.
            pendingDrawingSyncWorkItem?.cancel()
            pendingDrawingSyncWorkItem = nil
            (canvasView as? GoodNotesPKCanvasView)?.handleStrokeDidBegin()
            Task { @MainActor in
                if parent.controller.activeCanvasID != "overlay" {
                    parent.controller.activeCanvasID = "overlay"
                }
            }
        }

        public func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
            (canvasView as? GoodNotesPKCanvasView)?.handleStrokeDidEnd()
        }

        public func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            guard !suppressDelegate else { return }
            hasPendingDrawingSync = true
            scheduleCoalescedDrawingSync()
        }

        func syncToolPicker(visible: Bool, for canvas: PKCanvasView) {
            Task { @MainActor in
                if visible {
                    PencilToolPickerManager.shared.attach(canvas: canvas, controller: parent.controller)
                } else {
                    PencilToolPickerManager.shared.detach(
                        canvas: canvas,
                        restoreTool: parent.controller.currentPKTool(isDarkPaper: false)
                    )
                }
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
            iv.contentScaleFactor = UIScreen.main.scale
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

/// Native UIKit hardware-tiled paper sheet (`UIColor(patternImage:)`) rendered at 2× screen scale
/// (~12 KB RAM even across 24,000pt infinite canvases) so grid/dot/ruled lines stay crisp on zoom.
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
        // Render the tiny 28×28 tile at 2× screen scale so lines/dots remain razor-sharp even at 250% zoom.
        format.scale = min(6.0, UIScreen.main.scale * 2.0)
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
                cg.fillEllipse(in: CGRect(x: step / 2 - 1.15, y: step / 2 - 1.15, width: 2.3, height: 2.3))
            case .blank:
                break
            }
        }
        backgroundColor = UIColor(patternImage: tile)
    }
}

/// UIKit zoomable + scrollable razor-sharp GoodNotes scratchpad canvas (`820pt × 1600pt` sheet per page, auto-expands downward).
private struct GoodNotesScratchpadCanvasRepresentable: UIViewRepresentable {
    @Binding var drawing: PKDrawing
    var drawingRevision: Int
    let controller: PencilToolController
    var isDarkPaper: Bool
    var bottomContentInset: CGFloat = 128
    var onDrawingChanged: (PKDrawing) -> Void
    var onCanvasReady: (PKCanvasView) -> Void

    func makeUIView(context: Context) -> GoodNotesCanvasHostView {
        let host = GoodNotesCanvasHostView()
        host.backgroundColor = isDarkPaper ? UIColor(white: 0.08, alpha: 1) : UIColor.systemGroupedBackground

        let initialHeight = max(Coordinator.basePageHeight, drawing.bounds.isNull ? 0 : drawing.bounds.maxY + 700)
        let pageRect = CGRect(x: 0, y: 0, width: Coordinator.pageWidth, height: initialHeight)

        let bg = host.backgroundContentView
        bg.bounds = pageRect
        bg.layer.shadowColor = UIColor.black.cgColor
        bg.layer.shadowOpacity = 0.08
        bg.layer.shadowRadius = 8
        bg.layer.shadowOffset = CGSize(width: 0, height: 2)

        let paper = GoodNotesPaperSheetView(frame: pageRect)
        paper.paperStyle = controller.paperStyle
        paper.isDarkPaper = isDarkPaper
        paper.isUserInteractionEnabled = false
        bg.addSubview(paper)

        let canvas = host.canvasView
        canvas.delegate = context.coordinator
        canvas.minimumZoomScale = 0.2
        canvas.maximumZoomScale = 4.0
        canvas.zoomScale = 1.0
        canvas.expectedCanonicalSize = pageRect.size
        canvas.contentSize = pageRect.size
        canvas.drawing = drawing
        canvas.updateFingerPolicy(allowFingerDrawing: controller.allowFingerDrawing)
        canvas.setZoomLocked(controller.isZoomLocked)
        canvas.applyTool(controller.currentPKTool(isDarkPaper: isDarkPaper))

        let coord = context.coordinator
        coord.hostView = host
        coord.backgroundContentView = bg
        coord.paperView = paper
        coord.canvasView = canvas
        coord.currentPageHeight = initialHeight
        coord.lastDrawingRevision = drawingRevision
        coord.lastToolRevision = controller.toolRevision
        coord.lastDarkPaper = isDarkPaper
        coord.lastPaperStyle = controller.paperStyle
        coord.lastAllowFinger = controller.allowFingerDrawing
        coord.lastZoomLocked = controller.isZoomLocked
        coord.lastToolPickerAttached = false

        canvas.onViewportSizeChanged = { [weak coord] newSize in
            coord?.handleViewportResize(newSize)
        }
        canvas.onTransformOrScrollTick = { [weak coord] in
            coord?.syncBackgroundTransform(animated: false)
        }

        if controller.showSystemToolPicker {
            coord.lastToolPickerAttached = true
            coord.syncToolPicker(visible: true, for: canvas)
        }

        DispatchQueue.main.async { onCanvasReady(canvas) }
        return host
    }

    func updateUIView(_ host: GoodNotesCanvasHostView, context: Context) {
        guard let canvas = context.coordinator.canvasView,
              let paper = context.coordinator.paperView else { return }
        let coord = context.coordinator
        coord.parent = self

        let darkChanged = coord.lastDarkPaper != isDarkPaper
        if darkChanged {
            coord.lastDarkPaper = isDarkPaper
            paper.isDarkPaper = isDarkPaper
            host.backgroundColor = isDarkPaper ? UIColor(white: 0.08, alpha: 1) : UIColor.systemGroupedBackground
        }

        if coord.lastPaperStyle != controller.paperStyle {
            coord.lastPaperStyle = controller.paperStyle
            paper.paperStyle = controller.paperStyle
        }

        if coord.lastAllowFinger != controller.allowFingerDrawing {
            coord.lastAllowFinger = controller.allowFingerDrawing
            canvas.updateFingerPolicy(allowFingerDrawing: controller.allowFingerDrawing)
        }

        if coord.lastZoomLocked != controller.isZoomLocked {
            coord.lastZoomLocked = controller.isZoomLocked
            canvas.setZoomLocked(controller.isZoomLocked)
        }

        if !controller.showSystemToolPicker && (coord.lastToolRevision != controller.toolRevision || darkChanged) {
            coord.lastToolRevision = controller.toolRevision
            canvas.applyTool(controller.currentPKTool(isDarkPaper: isDarkPaper))
        }

        if coord.lastDrawingRevision != drawingRevision {
            coord.cancelPendingDrawingSync()
            coord.lastDrawingRevision = drawingRevision
            coord.suppressDelegate = true
            canvas.drawing = drawing
            coord.suppressDelegate = false
            let needed = max(Coordinator.basePageHeight, drawing.bounds.isNull ? 0 : drawing.bounds.maxY + 700)
            coord.resizePageHeight(needed, preserveScrollPosition: false)
            if canvas.bounds.width > 20 {
                canvas.setContentOffset(CGPoint(x: -canvas.contentInset.left, y: -canvas.contentInset.top), animated: false)
                coord.syncBackgroundTransform(animated: false)
            }
        }

        if coord.lastToolPickerAttached != controller.showSystemToolPicker {
            coord.lastToolPickerAttached = controller.showSystemToolPicker
            coord.syncToolPicker(visible: controller.showSystemToolPicker, for: canvas)
        }
    }

    static func dismantleUIView(_ uiView: GoodNotesCanvasHostView, coordinator: Coordinator) {
        coordinator.flushPendingDrawingSync(forceImmediate: true)
        if coordinator.lastToolPickerAttached {
            coordinator.lastToolPickerAttached = false
            Task { @MainActor in
                PencilToolPickerManager.shared.detach(canvas: uiView.canvasView)
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        static let pageWidth: CGFloat = 820.0
        static let basePageHeight: CGFloat = 1600.0
        static let maxPageHeight: CGFloat = 16000.0
        static let horizontalPadding: CGFloat = 20.0

        var parent: GoodNotesScratchpadCanvasRepresentable
        weak var hostView: GoodNotesCanvasHostView?
        weak var backgroundContentView: UIView?
        weak var paperView: GoodNotesPaperSheetView?
        weak var canvasView: GoodNotesPKCanvasView?

        var suppressDelegate = false
        var currentPageHeight: CGFloat = basePageHeight
        var lastDrawingRevision: Int = -1
        var lastToolRevision: Int = -1
        var lastDarkPaper: Bool = false
        var lastPaperStyle: ScratchpadPaperStyle = .grid
        var lastAllowFinger: Bool = false
        var lastZoomLocked: Bool = false
        var lastToolPickerAttached: Bool = false

        private var currentFitScale: CGFloat = 1.0
        private var hasAppliedInitialFit: Bool = false
        private var lastAppliedBgTransform: CGAffineTransform?
        private var pendingDrawingSyncWorkItem: DispatchWorkItem?
        private var hasPendingDrawingSync: Bool = false

        init(parent: GoodNotesScratchpadCanvasRepresentable) {
            self.parent = parent
        }

        func resizePageHeight(_ newHeight: CGFloat, preserveScrollPosition: Bool) {
            let clamped = min(Self.maxPageHeight, max(Self.basePageHeight, newHeight))
            guard abs(clamped - currentPageHeight) > 1,
                  let canvas = canvasView,
                  let bg = backgroundContentView,
                  let paper = paperView else { return }

            currentPageHeight = clamped
            let currentZoom = canvas.zoomScale
            let savedOffset = canvas.contentOffset
            let rect = CGRect(x: 0, y: 0, width: Self.pageWidth, height: clamped)

            bg.bounds = rect
            paper.frame = rect
            paper.setNeedsDisplay()
            canvas.expectedCanonicalSize = CGSize(width: Self.pageWidth, height: clamped)
            canvas.contentSize = CGSize(width: Self.pageWidth * currentZoom, height: clamped * currentZoom)
            if preserveScrollPosition && !canvas.isDragging && !canvas.isDecelerating {
                canvas.contentOffset = savedOffset
            }
            lastAppliedBgTransform = nil
            syncBackgroundTransform(animated: false)
        }

        private static func transformsNearlyEqual(_ lhs: CGAffineTransform, _ rhs: CGAffineTransform) -> Bool {
            abs(lhs.a - rhs.a) < 1e-4
                && abs(lhs.d - rhs.d) < 1e-4
                && abs(lhs.tx - rhs.tx) < 0.05
                && abs(lhs.ty - rhs.ty) < 0.05
                && abs(lhs.b - rhs.b) < 1e-4
                && abs(lhs.c - rhs.c) < 1e-4
        }

        func syncBackgroundTransform(animated: Bool) {
            guard let canvas = canvasView,
                  let host = hostView,
                  let bg = backgroundContentView else { return }
            let matrix = canvas.drawingToHostTransform(in: host)
            if !animated, let prev = lastAppliedBgTransform, Self.transformsNearlyEqual(prev, matrix) {
                return
            }
            lastAppliedBgTransform = matrix
            if animated {
                bg.layer.position = .zero
                bg.transform = matrix
            } else {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                bg.layer.position = .zero
                bg.layer.setAffineTransform(matrix)
                CATransaction.commit()
            }
        }

        func handleViewportResize(_ viewportSize: CGSize) {
            guard let canvas = canvasView, viewportSize.width > 20 else { return }
            let newFitScale = max(0.22, (viewportSize.width - Self.horizontalPadding) / Self.pageWidth)

            if !hasAppliedInitialFit {
                hasAppliedInitialFit = true
                currentFitScale = newFitScale
                canvas.minimumZoomScale = max(0.2, newFitScale * 0.5)
                canvas.maximumZoomScale = max(newFitScale * 4.0, 3.0)
                canvas.zoomScale = newFitScale
                canvas.contentSize = CGSize(width: Self.pageWidth * newFitScale, height: currentPageHeight * newFitScale)
                updateInsetsAndCentering(viewportSize: viewportSize)
                canvas.setContentOffset(CGPoint(x: -canvas.contentInset.left, y: -canvas.contentInset.top), animated: false)
                syncBackgroundTransform(animated: false)
                return
            }

            let oldFit = currentFitScale > 0 ? currentFitScale : newFitScale
            var relativeZoom = canvas.zoomScale / oldFit
            if abs(relativeZoom - 1.0) < 0.08 { relativeZoom = 1.0 }

            currentFitScale = newFitScale
            canvas.minimumZoomScale = max(0.2, newFitScale * 0.5)
            canvas.maximumZoomScale = max(newFitScale * 4.0, 3.0)
            let targetZoom = min(canvas.maximumZoomScale, max(canvas.minimumZoomScale, newFitScale * relativeZoom))
            canvas.zoomScale = targetZoom
            canvas.contentSize = CGSize(width: Self.pageWidth * targetZoom, height: currentPageHeight * targetZoom)
            updateInsetsAndCentering(viewportSize: viewportSize)
            syncBackgroundTransform(animated: false)
        }

        private func updateInsetsAndCentering(viewportSize: CGSize) {
            guard let canvas = canvasView else { return }
            let scaledWidth = Self.pageWidth * canvas.zoomScale
            let horizInset = max(Self.horizontalPadding / 2.0, (viewportSize.width - scaledWidth) / 2.0)
            let desired = UIEdgeInsets(
                top: 10,
                left: horizInset,
                bottom: parent.bottomContentInset,
                right: horizInset
            )
            if abs(canvas.contentInset.left - desired.left) > 0.5
                || abs(canvas.contentInset.right - desired.right) > 0.5
                || abs(canvas.contentInset.top - desired.top) > 0.5
                || abs(canvas.contentInset.bottom - desired.bottom) > 0.5 {
                canvas.contentInset = desired
            }
            canvas.alwaysBounceHorizontal = scaledWidth > viewportSize.width - 4
        }

        func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
            if let view {
                canvasView?.trackedZoomView = view
            }
            syncBackgroundTransform(animated: false)
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            syncBackgroundTransform(animated: false)
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            syncBackgroundTransform(animated: false)
        }

        func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            if let view {
                canvasView?.trackedZoomView = view
            }
            updateInsetsAndCentering(viewportSize: scrollView.bounds.size)
            syncBackgroundTransform(animated: false)
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            let bottomVisibleY = scrollView.contentOffset.y + scrollView.bounds.height - scrollView.contentInset.bottom
            if bottomVisibleY > scrollView.contentSize.height + 44 {
                resizePageHeight(currentPageHeight + 900, preserveScrollPosition: true)
            }
        }

        func cancelPendingDrawingSync() {
            pendingDrawingSyncWorkItem?.cancel()
            pendingDrawingSyncWorkItem = nil
            hasPendingDrawingSync = false
        }

        func flushPendingDrawingSync(forceImmediate: Bool) {
            guard hasPendingDrawingSync, let canvas = canvasView else { return }
            if !forceImmediate && canvas.isActivelyDrawing {
                scheduleCoalescedDrawingSync()
                return
            }
            pendingDrawingSyncWorkItem?.cancel()
            pendingDrawingSyncWorkItem = nil
            hasPendingDrawingSync = false

            let updated = canvas.drawing
            if !updated.bounds.isNull, updated.bounds.maxY > currentPageHeight - 600 {
                resizePageHeight(max(currentPageHeight + 900, updated.bounds.maxY + 800), preserveScrollPosition: true)
            }
            parent.drawing = updated
            parent.onDrawingChanged(updated)
        }

        private func scheduleCoalescedDrawingSync() {
            pendingDrawingSyncWorkItem?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.flushPendingDrawingSync(forceImmediate: false)
            }
            pendingDrawingSyncWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: work)
        }

        func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
            pendingDrawingSyncWorkItem?.cancel()
            pendingDrawingSyncWorkItem = nil
            (canvasView as? GoodNotesPKCanvasView)?.handleStrokeDidBegin()
            Task { @MainActor in
                if parent.controller.activeCanvasID != "scratchpad" {
                    parent.controller.activeCanvasID = "scratchpad"
                }
            }
        }

        func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
            (canvasView as? GoodNotesPKCanvasView)?.handleStrokeDidEnd()
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            guard !suppressDelegate else { return }
            hasPendingDrawingSync = true
            scheduleCoalescedDrawingSync()
        }

        func syncToolPicker(visible: Bool, for canvas: PKCanvasView) {
            Task { @MainActor in
                if visible {
                    PencilToolPickerManager.shared.attach(canvas: canvas, controller: parent.controller)
                } else {
                    PencilToolPickerManager.shared.detach(
                        canvas: canvas,
                        restoreTool: parent.controller.currentPKTool(isDarkPaper: parent.isDarkPaper)
                    )
                }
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
        let saving = canvasRef?.drawing ?? drawing
        drawing = saving
        let oldPage = currentPage
        currentPage = next
        Task {
            await PencilDraftStore.shared.saveScratchpadPage(saving, scope: scope, questionUUID: questionUUID, pageIndex: oldPage)
            drawing = await PencilDraftStore.shared.loadScratchpadPage(scope: scope, questionUUID: questionUUID, pageIndex: next)
            drawingRevision += 1
        }
    }

    private func addNewPage() {
        let saving = canvasRef?.drawing ?? drawing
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
