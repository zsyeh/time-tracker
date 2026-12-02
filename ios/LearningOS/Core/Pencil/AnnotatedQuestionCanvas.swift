import PencilKit
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

// MARK: - GoodNotes-Grade Palm Rejection & Gesture Arbitration

/// Pure palm-rejection and gesture-arbitration policy consulted by `GoodNotesPKCanvasView`
/// so resting a hand/palm on the iPad screen never triggers accidental pinch-zoom or blocks finger scrolling.
struct PalmTouchGate {
    /// Default fallback constants (runtime thresholds are driven dynamically by `CanvasFeelConfig`).
    static let massivePalmMajorRadiusThreshold: CGFloat = 68.0
    static let pinchPalmMajorRadiusThreshold: CGFloat = 64.0
    static let minimumPinchStartDistance: CGFloat = 0.0
    static let postPencilPinchCooldown: CFTimeInterval = 0.14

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

        func isPalm(radiusThreshold: CGFloat = PalmTouchGate.massivePalmMajorRadiusThreshold) -> Bool {
            if startedDuringPencil || coexistedWithPencil { return true }
            if radiusThreshold > 0 && maxRadius >= radiusThreshold { return true }
            return false
        }

        func isPalmForPinch(
            panRadiusThreshold: CGFloat = PalmTouchGate.massivePalmMajorRadiusThreshold,
            pinchRadiusThreshold: CGFloat = PalmTouchGate.pinchPalmMajorRadiusThreshold
        ) -> Bool {
            if isPalm(radiusThreshold: panRadiusThreshold) { return true }
            if pinchRadiusThreshold > 0 && maxRadius >= pinchRadiusThreshold { return true }
            return false
        }

        var isPalm: Bool {
            isPalm(radiusThreshold: PalmTouchGate.massivePalmMajorRadiusThreshold)
        }

        var isPalmForPinch: Bool {
            isPalmForPinch(
                panRadiusThreshold: PalmTouchGate.massivePalmMajorRadiusThreshold,
                pinchRadiusThreshold: PalmTouchGate.pinchPalmMajorRadiusThreshold
            )
        }
    }

    static func shouldAllowPinch(
        isZoomLocked: Bool = false,
        isPencilActive: Bool,
        isPencilHovering: Bool = false,
        secondsSincePencilEnded: CFTimeInterval,
        activeDirectTouches: [ActiveDirectTouch],
        touchSpan: CGFloat? = nil,
        config: CanvasFeelConfig = .preset(.responsiveBalanced)
    ) -> Bool {
        if isZoomLocked { return false }
        if isPencilActive { return false }
        if config.hoverPalmGuardEnabled && isPencilHovering { return false }
        if secondsSincePencilEnded >= 0 && secondsSincePencilEnded < config.postPencilPinchCooldown {
            return false
        }
        // Reject resting hand contacts with 3+ touch blobs.
        if activeDirectTouches.count > 2 {
            return false
        }
        let panThresh = CGFloat(config.panPalmRadiusThreshold)
        let pinchThresh = CGFloat(config.pinchPalmRadiusThreshold)
        // Never allow pinch-zoom if any active touch is a confirmed palm contact.
        if activeDirectTouches.contains(where: { $0.isPalmForPinch(panRadiusThreshold: panThresh, pinchRadiusThreshold: pinchThresh) }) {
            return false
        }
        // Optional minimum starting span guard (0pt by default for instant responsive pinch).
        let minSpan = CGFloat(config.minimumPinchStartSpan)
        if minSpan > 0.5 {
            let resolvedSpan: CGFloat? = {
                if let span = touchSpan { return span }
                guard activeDirectTouches.count == 2 else { return nil }
                let p0 = activeDirectTouches[0].location
                let p1 = activeDirectTouches[1].location
                if p0 == .zero && p1 == .zero { return nil }
                return hypot(p1.x - p0.x, p1.y - p0.y)
            }()
            if let span = resolvedSpan, span < minSpan {
                return false
            }
        }
        return true
    }

    static func shouldAllowPan(
        isPencilActive: Bool,
        allowFingerDrawing: Bool,
        activeDirectTouches: [ActiveDirectTouch],
        config: CanvasFeelConfig = .preset(.responsiveBalanced)
    ) -> Bool {
        if isPencilActive { return false }
        let panThresh = CGFloat(config.panPalmRadiusThreshold)
        // Only block pan if EVERY active touch is a confirmed palm with zero independent finger touches.
        if !activeDirectTouches.isEmpty && activeDirectTouches.allSatisfy({ $0.isPalm(radiusThreshold: panThresh) }) {
            return false
        }
        return true
    }

    /// Strict 7-gate palm-safe check for GoodNotes-style 2-finger Undo / 3-finger Redo tap gestures.
    static func shouldAllowMultiFingerTap(
        requiredTouches: Int,
        isPencilActive: Bool,
        isStrokeInProgress: Bool,
        isPencilHovering: Bool,
        secondsSincePencilEnded: CFTimeInterval,
        activeDirectTouches: [ActiveDirectTouch],
        isViewportMoving: Bool = false,
        config: CanvasFeelConfig = .preset(.responsiveBalanced)
    ) -> Bool {
        // 1. Feature toggle enabled
        guard config.multiFingerTapUndoEnabled else { return false }
        // 2. No active Apple Pencil touch or in-progress stroke/shape session
        guard !isPencilActive && !isStrokeInProgress else { return false }
        // 3. Respect optional hover palm guard
        if config.hoverPalmGuardEnabled && isPencilHovering { return false }
        // 4. Respect post-pencil cooldown so resting fingers don't undo immediately after lifting pen
        let minCooldown = max(0.22, config.postPencilPinchCooldown)
        if secondsSincePencilEnded >= 0 && secondsSincePencilEnded < minCooldown {
            return false
        }
        // 5. Reject while viewport is scrolling, decelerating, or zooming
        if isViewportMoving { return false }
        if !activeDirectTouches.isEmpty {
            // 6. Reject when simultaneous contacts exceed required finger count
            if activeDirectTouches.count > requiredTouches { return false }
            // 7. Reject when any active touch is a confirmed palm or coexisted with Apple Pencil
            let panThresh = CGFloat(config.panPalmRadiusThreshold)
            let pinchThresh = CGFloat(config.pinchPalmRadiusThreshold)
            if activeDirectTouches.contains(where: { $0.isPalmForPinch(panRadiusThreshold: panThresh, pinchRadiusThreshold: pinchThresh) }) {
                return false
            }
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
    var onAnyTouchBegan: (() -> Void)?
    var isDrawingActiveProvider: (() -> Bool)?
    var onPencilSampleBegan: ((CGPoint, UITouch) -> Void)?
    var onPencilSampleMoved: (([CGPoint], UITouch) -> Void)?
    var onPencilSampleEnded: ((UITouch) -> Void)?
    var onPencilSampleCancelled: (() -> Void)?
    var allowFingerSamplesForShape: Bool = false
    var feelConfig: CanvasFeelConfig = .preset(.responsiveBalanced)

    private var activePencilTouches: [ObjectIdentifier: TrackedPencil] = [:]
    private var activeDirectTouches: [ObjectIdentifier: TrackedDirect] = [:]
    private var activeFingerShapeTouchID: ObjectIdentifier? = nil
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

    func clearActivePencilTouches() {
        activePencilTouches.removeAll()
    }

    func currentDirectTouchSnapshots(in targetView: UIView? = nil, now: CFTimeInterval = CACurrentMediaTime()) -> [PalmTouchGate.ActiveDirectTouch] {
        pruneStaleTouches(now: now, isDrawingGestureActive: isDrawingActiveProvider?() ?? false)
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
        pruneStaleTouches(now: now, isDrawingGestureActive: isDrawingActiveProvider?() ?? false)
        guard activeDirectTouches.count == 2 else { return nil }
        let refView = targetView ?? self.view
        let points = activeDirectTouches.values.compactMap { $0.touch?.location(in: refView) }
        guard points.count == 2 else { return nil }
        return hypot(points[1].x - points[0].x, points[1].y - points[0].y)
    }

    func pruneStaleTouches(now: CFTimeInterval = CACurrentMediaTime(), isDrawingGestureActive: Bool = false) {
        let hostWindow = self.view?.window
        let drawingLive = isDrawingGestureActive || (isDrawingActiveProvider?() ?? false)
        activePencilTouches = activePencilTouches.filter { _, entry in
            guard let touch = entry.touch else { return false }
            if touch.phase == .ended || touch.phase == .cancelled { return false }
            if let hw = hostWindow, touch.window !== hw { return false }
            // Never prune a live UITouch whose phase is .began, .moved, or .stationary while drawing/tool use is active
            // (essential for thinking pauses and 0.38s Hold-to-Shape).
            if drawingLive && (touch.phase == .began || touch.phase == .moved || touch.phase == .stationary) {
                return true
            }
            let age = now - entry.lastUpdatedTime
            if !drawingLive && age > 0.45 { return false }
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
        pruneStaleTouches(now: now, isDrawingGestureActive: isDrawingActiveProvider?() ?? false)
        var sawPencil = false
        var sawPalmContamination = false
        for touch in touches {
            let id = ObjectIdentifier(touch)
            if touch.type == .pencil {
                activePencilTouches[id] = TrackedPencil(touch: touch, lastUpdatedTime: now)
                lastPencilActivityTime = now
                lastPencilEndTime = now
                sawPencil = true
                if let refView = self.view {
                    onPencilSampleBegan?(touch.location(in: refView), touch)
                }
            } else if touch.type == .direct {
                let duringPencil = !activePencilTouches.isEmpty
                let shortlyAfter = (now - lastPencilEndTime) < feelConfig.postPencilPinchCooldown
                activeDirectTouches[id] = TrackedDirect(
                    touch: touch,
                    maxRadius: touch.majorRadius,
                    startedDuringPencil: duringPencil,
                    startedShortlyAfterPencil: shortlyAfter,
                    coexistedWithPencil: duringPencil,
                    lastUpdatedTime: now
                )
                let pinchThresh = CGFloat(feelConfig.pinchPalmRadiusThreshold)
                if (pinchThresh > 0 && touch.majorRadius >= pinchThresh) || activeDirectTouches.count > 2 {
                    sawPalmContamination = true
                }
                if allowFingerSamplesForShape {
                    if activeDirectTouches.count == 1 && activePencilTouches.isEmpty, let refView = self.view {
                        activeFingerShapeTouchID = id
                        onPencilSampleBegan?(touch.location(in: refView), touch)
                    } else if activeFingerShapeTouchID != nil {
                        activeFingerShapeTouchID = nil
                        onPencilSampleCancelled?()
                    }
                }
            }
        }
        if !touches.isEmpty {
            onAnyTouchBegan?()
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
        let pinchThresh = CGFloat(feelConfig.pinchPalmRadiusThreshold)
        for touch in touches {
            let id = ObjectIdentifier(touch)
            if touch.type == .pencil {
                activePencilTouches[id] = TrackedPencil(touch: touch, lastUpdatedTime: now)
                lastPencilActivityTime = now
                lastPencilEndTime = now
                sawPencil = true
                if let refView = self.view {
                    let coalesced = event.coalescedTouches(for: touch) ?? [touch]
                    let pts = coalesced.map { $0.location(in: refView) }
                    onPencilSampleMoved?(pts, touch)
                }
            } else if touch.type == .direct, var existing = activeDirectTouches[id] {
                if touch.majorRadius > existing.maxRadius {
                    existing.maxRadius = touch.majorRadius
                }
                if !activePencilTouches.isEmpty {
                    existing.coexistedWithPencil = true
                }
                existing.lastUpdatedTime = now
                activeDirectTouches[id] = existing
                if pinchThresh > 0 && existing.maxRadius >= pinchThresh {
                    sawPalmContamination = true
                }
                if allowFingerSamplesForShape && activeFingerShapeTouchID == id, let refView = self.view {
                    let coalesced = event.coalescedTouches(for: touch) ?? [touch]
                    let pts = coalesced.map { $0.location(in: refView) }
                    onPencilSampleMoved?(pts, touch)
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
                onPencilSampleEnded?(touch)
            } else if touch.type == .direct {
                activeDirectTouches.removeValue(forKey: id)
                if activeFingerShapeTouchID == id {
                    activeFingerShapeTouchID = nil
                    onPencilSampleEnded?(touch)
                }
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
                onPencilSampleCancelled?()
            } else if touch.type == .direct {
                activeDirectTouches.removeValue(forKey: id)
                if activeFingerShapeTouchID == id {
                    activeFingerShapeTouchID = nil
                    onPencilSampleCancelled?()
                }
            }
        }
    }

    override func reset() {
        super.reset()
        activePencilTouches.removeAll()
        activeDirectTouches.removeAll()
        activeFingerShapeTouchID = nil
    }
}

// MARK: - Snapshot-Backed UndoManager (Immune to PKCanvasView.setDrawing Stack Wipes)

/// Snapshot-backed `UndoManager` owned by `GoodNotesPKCanvasView` so post-stroke
/// `StrokeRefinementEngine` smoothing, 2-step Hold-to-Shape snapping, Dedicated Shape Tool
/// strokes, and "Clear Canvas" NEVER wipe out the Undo/Redo stack when `canvas.drawing`
/// is reassigned, while staying 100% compatible with `canvas.undoManager?.undo()/redo()`
/// and iPadOS system `Cmd+Z` / `Cmd+Shift+Z` shortcuts.
final class DrawingHistoryUndoManager: UndoManager {
    private var snapshots: [PKDrawing] = [PKDrawing()]
    private var currentIndex: Int = 0
    private let maxHistoryCount: Int = 60

    var onBeforeUndo: (() -> Void)?
    var onApplySnapshot: ((PKDrawing) -> Void)?
    var onUndoStateChanged: ((_ canUndo: Bool, _ canRedo: Bool) -> Void)?

    override var canUndo: Bool {
        currentIndex > 0
    }

    override var canRedo: Bool {
        currentIndex + 1 < snapshots.count
    }

    override func removeAllActions() {
        // Intentionally ignore PencilKit's internal `setDrawing:` undo-stack clears;
        // call `resetHistory(to:)` explicitly when switching questions or scratchpad pages.
    }

    override func removeAllActions(withTarget target: Any) {
        // Intentionally ignore PencilKit's internal target-scoped clears.
    }

    func resetHistory(to drawing: PKDrawing) {
        snapshots = [drawing]
        currentIndex = 0
        onUndoStateChanged?(false, false)
    }

    func recordSnapshot(_ drawing: PKDrawing) {
        if currentIndex >= 0 && currentIndex < snapshots.count {
            let current = snapshots[currentIndex]
            if current.strokes.count == drawing.strokes.count
                && current.dataRepresentation() == drawing.dataRepresentation() {
                onUndoStateChanged?(canUndo, canRedo)
                return
            }
        }
        if currentIndex + 1 < snapshots.count {
            snapshots.removeSubrange((currentIndex + 1)..<snapshots.count)
        }
        snapshots.append(drawing)
        if snapshots.count > maxHistoryCount {
            let overflow = snapshots.count - maxHistoryCount
            snapshots.removeFirst(overflow)
        }
        currentIndex = snapshots.count - 1
        onUndoStateChanged?(canUndo, canRedo)
    }

    /// Pushes two distinct undoable states so Undo #1 reverts the snapped geometric shape back
    /// to the user's original freehand stroke and Undo #2 removes the stroke completely.
    func recordTwoStepShape(freehand: PKDrawing, snapped: PKDrawing) {
        recordSnapshot(freehand)
        recordSnapshot(snapped)
    }

    override func undo() {
        onBeforeUndo?()
        guard currentIndex > 0 else {
            onUndoStateChanged?(canUndo, canRedo)
            return
        }
        currentIndex -= 1
        let target = snapshots[currentIndex]
        onApplySnapshot?(target)
        onUndoStateChanged?(canUndo, canRedo)
    }

    override func redo() {
        guard currentIndex + 1 < snapshots.count else {
            onUndoStateChanged?(canUndo, canRedo)
            return
        }
        currentIndex += 1
        let target = snapshots[currentIndex]
        onApplySnapshot?(target)
        onUndoStateChanged?(canUndo, canRedo)
    }
}

public extension PKCanvasView {
    /// Clears all ink on a `GoodNotesPKCanvasView` as an undoable step (so Undo or 2-finger tap restores it).
    @MainActor
    func clearDrawingUndoably() {
        if let gnCanvas = self as? GoodNotesPKCanvasView {
            gnCanvas.performUndoableClear()
        } else {
            self.drawing = PKDrawing()
        }
    }
}

// MARK: - Razor-Sharp Apple-Native Zooming PKCanvasView

/// Native `PKCanvasView` subclass that acts directly as the scrolling & zooming `UIScrollView`.
/// Because `PKCanvasView` owns `zoomScale` directly (instead of being upscaled by an ancestor
/// `UIView.transform`), PencilKit's internal `PKTiledView` re-tessellates and renders vector
/// Metal ink tiles at full `zoomScale * screenScale` resolution — identical in crispness to
/// Apple Notes and Freeform at every zoom level from 40% to 400%.
final class GoodNotesPKCanvasView: PKCanvasView {
    /// Default balanced GoodNotes deceleration rate (configurable in Settings via `CanvasFeelConfig`).
    static let goodNotesDecelerationRate: UIScrollView.DecelerationRate = CanvasFeelConfig.preset(.responsiveBalanced).uiDecelerationRate

    var onViewportSizeChanged: ((CGSize) -> Void)?
    var onTransformOrScrollTick: (() -> Void)?
    var onAnyTouchBegan: (() -> Void)?
    var onHoverUpdate: ((CGPoint?, CGFloat) -> Void)?
    var onGestureUndo: (() -> Void)?
    var onGestureRedo: (() -> Void)?
    var onPerformUndoableClear: (() -> Void)?
    var shapeStyleProvider: (() -> (ink: PKInk, color: UIColor, width: CGFloat, opacity: CGFloat))?
    var onShapeGhostChanged: ((CGPath?, UIColor, CGFloat) -> Void)?
    var onCommitSnappedShape: ((_ freehandPoints: [CGPoint]?, _ shape: RecognizedShape, _ strokes: [PKStroke]) -> Void)?
    let historyUndoManager = DrawingHistoryUndoManager()
    override var undoManager: UndoManager? { historyUndoManager }

    func performUndoableClear() {
        if let handler = onPerformUndoableClear {
            handler()
        } else {
            let empty = PKDrawing()
            drawing = empty
            historyUndoManager.recordSnapshot(empty)
        }
    }
    var activeShapeMode: ShapeToolKind? = nil {
        didSet {
            if oldValue != activeShapeMode {
                cancelShapeSession()
                enforceScrollAndGesturePolicy()
            }
        }
    }
    var isDrawingSurfaceEnabled: Bool = true
    var expectedCanonicalSize: CGSize = .zero
    private(set) var feelConfig: CanvasFeelConfig = CanvasFeelSettingsStore.shared.config
    private var lastReportedSize: CGSize = .zero
    private var allowFingerDrawingMode: Bool = false
    private(set) var isZoomLocked: Bool = false
    private let touchTracker = PalmAwareTouchTracker()
    private var pencilHoverRecognizer: UIHoverGestureRecognizer?
    private var twoFingerTapRecognizer: UITapGestureRecognizer?
    private var threeFingerTapRecognizer: UITapGestureRecognizer?
    private var pencilHoverActive: Bool = false
    private var lastPencilHoverZOffset: CGFloat = 1.0
    private var lastPencilHoverEventTime: CFTimeInterval = -1000.0
    private var isUsingTool: Bool = false
    private var lastToolBeginTime: CFTimeInterval = -1000.0
    private var pendingToolToApply: PKTool?
    private var pendingDrawingEnabledToApply: Bool?

    // Smart Shape (Hold-to-Shape & Dedicated Shape Mode) live tracking state
    private(set) var isShapeSnapSessionActive: Bool = false
    private var sampledCanonicalPoints: [CGPoint] = []
    private var sampledArcLength: CGFloat = 0
    private var holdAnchorScreenPoint: CGPoint = .zero
    private var holdTimerWorkItem: DispatchWorkItem?
    private var activeSnappedShape: RecognizedShape?
    private var shapeDragOriginCanonical: CGPoint?
    private var isDeterministicShapeDrag: Bool = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isScrollEnabled = true
        delaysContentTouches = false
        canCancelContentTouches = true
        bounces = true
        // Disable rubber-band over-zoom bounce so zoom clamps cleanly with zero
        // post-release CoreAnimation model-vs-presentation desync between ink and paper.
        bouncesZoom = false
        alwaysBounceVertical = feelConfig.verticalBounceEnabled
        alwaysBounceHorizontal = false
        showsVerticalScrollIndicator = true
        showsHorizontalScrollIndicator = false
        decelerationRate = feelConfig.uiDecelerationRate
        contentInsetAdjustmentBehavior = .never
        // Establish non-trivial zoom bounds before configuring gesture recognizers so UIKit
        // instantiates `pinchGestureRecognizer` immediately in init.
        minimumZoomScale = 0.2
        maximumZoomScale = 4.0

        touchTracker.feelConfig = feelConfig
        touchTracker.isDrawingActiveProvider = { [weak self] in
            guard let self else { return false }
            return self.isActivelyDrawing || self.isUsingTool || self.isShapeSnapSessionActive
        }
        touchTracker.onPencilTouchBegan = { [weak self] in
            guard let self else { return }
            self.onHoverUpdate?(nil, 1.0)
            if self.feelConfig.cancelGestureOnPencilDown {
                self.cancelActiveViewportGestures(cancelPan: true, cancelPinch: true)
            }
        }
        touchTracker.onPinchContaminated = { [weak self] in
            self?.cancelActiveViewportGestures(cancelPan: false, cancelPinch: true)
        }
        touchTracker.onAnyTouchBegan = { [weak self] in
            self?.onAnyTouchBegan?()
        }
        touchTracker.onPencilSampleBegan = { [weak self] point, _ in
            self?.handlePencilSampleBegan(at: point)
        }
        touchTracker.onPencilSampleMoved = { [weak self] points, _ in
            self?.handlePencilSamplesMoved(points)
        }
        touchTracker.onPencilSampleEnded = { [weak self] _ in
            self?.handlePencilSampleEnded()
        }
        touchTracker.onPencilSampleCancelled = { [weak self] in
            self?.cancelShapeSession()
        }
        addGestureRecognizer(touchTracker)

        // Track Apple Pencil hover + zOffset height for optional hover palm guard & live brush preview ring.
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handlePencilHover(_:)))
        hover.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        hover.cancelsTouchesInView = false
        hover.delaysTouchesBegan = false
        hover.delaysTouchesEnded = false
        addGestureRecognizer(hover)
        pencilHoverRecognizer = hover

        // GoodNotes-style palm-gated 2-finger tap Undo & 3-finger tap Redo (zero delay, no requireToFail).
        let twoTap = UITapGestureRecognizer(target: self, action: #selector(handleTwoFingerTapUndo(_:)))
        twoTap.numberOfTouchesRequired = 2
        twoTap.numberOfTapsRequired = 1
        twoTap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        twoTap.cancelsTouchesInView = false
        twoTap.delaysTouchesBegan = false
        twoTap.delaysTouchesEnded = false
        addGestureRecognizer(twoTap)
        twoFingerTapRecognizer = twoTap

        let threeTap = UITapGestureRecognizer(target: self, action: #selector(handleThreeFingerTapRedo(_:)))
        threeTap.numberOfTouchesRequired = 3
        threeTap.numberOfTapsRequired = 1
        threeTap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        threeTap.cancelsTouchesInView = false
        threeTap.delaysTouchesBegan = false
        threeTap.delaysTouchesEnded = false
        addGestureRecognizer(threeTap)
        threeFingerTapRecognizer = threeTap
        twoTap.require(toFail: threeTap)

        enforceScrollAndGesturePolicy()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func applyFeelConfig(_ config: CanvasFeelConfig) {
        feelConfig = config
        touchTracker.feelConfig = config
        decelerationRate = config.uiDecelerationRate
        alwaysBounceVertical = config.verticalBounceEnabled
        bounces = config.verticalBounceEnabled || config.scrollDirectionMode != .verticalOnly
        if !config.hoverPalmGuardEnabled {
            pencilHoverActive = false
        }
    }

    /// True while PencilKit's drawing gesture is actively capturing Apple Pencil points.
    var isActivelyDrawing: Bool {
        let state = drawingGestureRecognizer.state
        return state == .began || state == .changed
    }

    /// True ONLY when a genuine, live stroke is currently in progress.
    /// Distinguishes an actively tracked stroke from a stuck `drawingGestureRecognizer`
    /// so self-healing in `applyTool` / `reactivateDrawingAfterPopover` is always reachable.
    var isStrokeInProgress: Bool {
        if isShapeSnapSessionActive {
            return true
        }
        let now = CACurrentMediaTime()
        if isUsingTool && (now - lastToolBeginTime) < 0.60 {
            return true
        }
        let drawingActive = isActivelyDrawing
        if touchTracker.isPencilTouching(isDrawingGestureActive: drawingActive, now: now) {
            return true
        }
        if allowFingerDrawingMode && drawingActive {
            return true
        }
        if drawingActive && touchTracker.secondsSincePencilActivity(now: now) < 0.45 {
            return true
        }
        return false
    }

    static func colorsAreEquivalent(_ lhs: UIColor, _ rhs: UIColor) -> Bool {
        if lhs == rhs { return true }
        var lr: CGFloat = 0, lg: CGFloat = 0, lb: CGFloat = 0, la: CGFloat = 0
        var rr: CGFloat = 0, rg: CGFloat = 0, rb: CGFloat = 0, ra: CGFloat = 0
        guard lhs.getRed(&lr, green: &lg, blue: &lb, alpha: &la),
              rhs.getRed(&rr, green: &rg, blue: &rb, alpha: &ra) else {
            return false
        }
        return abs(lr - rr) < 0.002
            && abs(lg - rg) < 0.002
            && abs(lb - rb) < 0.002
            && abs(la - ra) < 0.002
    }

    static func toolsAreEquivalent(_ lhs: PKTool, _ rhs: PKTool) -> Bool {
        if let l = lhs as? PKInkingTool, let r = rhs as? PKInkingTool {
            return l.inkType == r.inkType
                && abs(l.width - r.width) < 0.01
                && colorsAreEquivalent(l.color, r.color)
        }
        if let l = lhs as? PKEraserTool, let r = rhs as? PKEraserTool {
            guard l.eraserType == r.eraserType else { return false }
            if #available(iOS 16.4, *) {
                return abs(l.width - r.width) < 0.01
            }
            return true
        }
        if lhs is PKLassoTool && rhs is PKLassoTool {
            return true
        }
        return false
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

    /// True while Apple Pencil is hovering within the user-configured height (`zOffset <= hoverZOffsetThreshold`).
    var isPencilHoveringWithinGuardHeight: Bool {
        guard feelConfig.hoverPalmGuardEnabled, pencilHoverActive else { return false }
        if (CACurrentMediaTime() - lastPencilHoverEventTime) > 1.2 {
            pencilHoverActive = false
            return false
        }
        return Double(lastPencilHoverZOffset) <= feelConfig.hoverZOffsetThreshold
    }

    @objc private func handlePencilHover(_ recognizer: UIHoverGestureRecognizer) {
        let now = CACurrentMediaTime()
        switch recognizer.state {
        case .began, .changed:
            pencilHoverActive = true
            lastPencilHoverEventTime = now
            lastPencilHoverZOffset = recognizer.zOffset
            if feelConfig.hoverPalmGuardEnabled && Double(recognizer.zOffset) <= feelConfig.hoverZOffsetThreshold {
                cancelActiveViewportGestures(cancelPan: false, cancelPinch: true)
            }
            if feelConfig.hoverPreviewRingEnabled && !isPencilCurrentlyActive {
                onHoverUpdate?(recognizer.location(in: self), recognizer.zOffset)
            } else {
                onHoverUpdate?(nil, 1.0)
            }
        case .ended, .cancelled, .failed:
            pencilHoverActive = false
            lastPencilHoverZOffset = 1.0
            onHoverUpdate?(nil, 1.0)
        default:
            break
        }
    }

    @objc private func handleTwoFingerTapUndo(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        let directSnapshots = touchTracker.currentDirectTouchSnapshots(in: self)
        let viewportMoving = isDragging || isDecelerating || isZooming || isZoomBouncing
        guard PalmTouchGate.shouldAllowMultiFingerTap(
            requiredTouches: 2,
            isPencilActive: isPencilCurrentlyActive,
            isStrokeInProgress: isStrokeInProgress,
            isPencilHovering: isPencilHoveringWithinGuardHeight,
            secondsSincePencilEnded: touchTracker.secondsSincePencilEnded(),
            activeDirectTouches: directSnapshots,
            isViewportMoving: viewportMoving,
            config: feelConfig
        ) else { return }
        onGestureUndo?()
    }

    @objc private func handleThreeFingerTapRedo(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        let directSnapshots = touchTracker.currentDirectTouchSnapshots(in: self)
        let viewportMoving = isDragging || isDecelerating || isZooming || isZoomBouncing
        guard PalmTouchGate.shouldAllowMultiFingerTap(
            requiredTouches: 3,
            isPencilActive: isPencilCurrentlyActive,
            isStrokeInProgress: isStrokeInProgress,
            isPencilHovering: isPencilHoveringWithinGuardHeight,
            secondsSincePencilEnded: touchTracker.secondsSincePencilEnded(),
            activeDirectTouches: directSnapshots,
            isViewportMoving: viewportMoving,
            config: feelConfig
        ) else { return }
        onGestureRedo?()
    }

    // MARK: - Smart Shape (Hold-to-Shape & Dedicated Shape Mode) Live Session

    private func canonicalPoint(fromViewPoint pt: CGPoint) -> CGPoint {
        let z = max(0.01, zoomScale)
        return CGPoint(x: pt.x / z, y: pt.y / z)
    }

    private func cancelShapeSession() {
        holdTimerWorkItem?.cancel()
        holdTimerWorkItem = nil
        isShapeSnapSessionActive = false
        isDeterministicShapeDrag = false
        activeSnappedShape = nil
        shapeDragOriginCanonical = nil
        sampledCanonicalPoints.removeAll(keepingCapacity: true)
        sampledArcLength = 0
        onShapeGhostChanged?(nil, .clear, 2.0)
    }

    private func handlePencilSampleBegan(at viewPoint: CGPoint) {
        guard isDrawingSurfaceEnabled else { return }
        cancelShapeSession()

        let canonical = canonicalPoint(fromViewPoint: viewPoint)

        // Deterministic shape tool mode (line / arrow / dashed / wire / rect / ellipse / axes2D)
        if let mode = activeShapeMode, mode != .autoDetect {
            isDeterministicShapeDrag = true
            isShapeSnapSessionActive = true
            shapeDragOriginCanonical = canonical
            sampledCanonicalPoints = [canonical]
            if drawingGestureRecognizer.isEnabled {
                drawingGestureRecognizer.isEnabled = false
            }
            return
        }

        // Hold-to-shape or .autoDetect mode: only engage when an ink tool is active (never eraser/lasso!)
        guard tool is PKInkingTool else { return }
        guard activeShapeMode == .autoDetect || feelConfig.holdToShapeEnabled else { return }
        sampledCanonicalPoints = [canonical]
        sampledArcLength = 0
        holdAnchorScreenPoint = viewPoint
    }

    private func handlePencilSamplesMoved(_ viewPoints: [CGPoint]) {
        guard isDrawingSurfaceEnabled, !viewPoints.isEmpty else { return }

        // Deterministic drag-to-draw shape preview
        if isDeterministicShapeDrag, let mode = activeShapeMode, let origin = shapeDragOriginCanonical, let lastViewPt = viewPoints.last {
            let endCanonical = canonicalPoint(fromViewPoint: lastViewPt)
            let shape = ShapeRecognitionEngine.makeShape(
                kind: mode,
                from: origin,
                to: endCanonical,
                config: feelConfig.shapeRecognitionConfig
            )
            activeSnappedShape = shape
            let style = shapeStyleProvider?()
            let color = style?.color ?? .systemBlue
            let width = style?.width ?? 2.0
            onShapeGhostChanged?(ShapeRecognitionEngine.cgPath(for: shape, lineWidth: width), color, width)
            return
        }

        // If Hold-to-Shape already snapped, allow smooth endpoint fine-tuning before lifting the stylus!
        if isShapeSnapSessionActive, let baseShape = activeSnappedShape, let lastViewPt = viewPoints.last {
            let currentCanonical = canonicalPoint(fromViewPoint: lastViewPt)
            let updated = ShapeRecognitionEngine.adjustedShape(
                baseShape,
                to: currentCanonical,
                config: feelConfig.shapeRecognitionConfig
            )
            activeSnappedShape = updated
            let style = shapeStyleProvider?()
            let color = style?.color ?? .systemBlue
            let width = style?.width ?? 2.0
            onShapeGhostChanged?(ShapeRecognitionEngine.cgPath(for: updated, lineWidth: width), color, width)
            return
        }

        guard !sampledCanonicalPoints.isEmpty else { return }
        for vp in viewPoints {
            let cp = canonicalPoint(fromViewPoint: vp)
            if let prev = sampledCanonicalPoints.last {
                let d = hypot(cp.x - prev.x, cp.y - prev.y)
                if d >= 0.6 {
                    sampledArcLength += d
                    sampledCanonicalPoints.append(cp)
                }
            }
            // Reset hold timer whenever the pencil tip moves more than 4.5pt on screen
            let screenMove = hypot(vp.x - holdAnchorScreenPoint.x, vp.y - holdAnchorScreenPoint.y)
            if screenMove > 4.5 {
                holdAnchorScreenPoint = vp
                scheduleHoldToShapeTimerIfEligible()
            }
        }
    }

    private func scheduleHoldToShapeTimerIfEligible() {
        holdTimerWorkItem?.cancel()
        holdTimerWorkItem = nil
        guard activeShapeMode == nil,
              feelConfig.holdToShapeEnabled,
              !isShapeSnapSessionActive,
              sampledArcLength >= 22.0 else { return }

        let delay = feelConfig.shapeRecognitionConfig.holdDurationSeconds
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.triggerHoldToShapeSnap()
            }
        }
        holdTimerWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func triggerHoldToShapeSnap() {
        holdTimerWorkItem = nil
        guard !isShapeSnapSessionActive,
              activeShapeMode == nil,
              feelConfig.holdToShapeEnabled,
              sampledCanonicalPoints.count >= 4,
              let recognized = ShapeRecognitionEngine.classify(
                points: sampledCanonicalPoints,
                config: feelConfig.shapeRecognitionConfig
              ) else {
            return
        }

        isShapeSnapSessionActive = true
        activeSnappedShape = recognized

        // Cancel PencilKit's wet uncommitted stroke cleanly (without interrupting PalmAwareTouchTracker's UITouch!)
        let wasEnabled = drawingGestureRecognizer.isEnabled
        drawingGestureRecognizer.isEnabled = false
        drawingGestureRecognizer.isEnabled = wasEnabled

        let feedback = UIImpactFeedbackGenerator(style: .medium)
        feedback.impactOccurred()

        let style = shapeStyleProvider?()
        let color = style?.color ?? .systemBlue
        let width = style?.width ?? 2.0
        onShapeGhostChanged?(ShapeRecognitionEngine.cgPath(for: recognized, lineWidth: width), color, width)
    }

    private func handlePencilSampleEnded() {
        holdTimerWorkItem?.cancel()
        holdTimerWorkItem = nil

        // Case 1: Dedicated .autoDetect mode — classify immediately upon lifting!
        if activeShapeMode == .autoDetect && !isShapeSnapSessionActive && sampledCanonicalPoints.count >= 4 {
            if let recognized = ShapeRecognitionEngine.classify(
                points: sampledCanonicalPoints,
                config: feelConfig.shapeRecognitionConfig
            ) {
                let rawPoints = sampledCanonicalPoints
                let style = shapeStyleProvider?()
                let ink = style?.ink ?? PKInk(.pen, color: .black)
                let width = style?.width ?? 2.0
                let opacity = style?.opacity ?? 1.0
                let strokes = ShapeRecognitionEngine.buildPKStrokes(for: recognized, ink: ink, width: width, opacity: opacity)
                cancelShapeSession()
                if !strokes.isEmpty {
                    let feedback = UIImpactFeedbackGenerator(style: .light)
                    feedback.impactOccurred()
                    onCommitSnappedShape?(rawPoints, recognized, strokes)
                }
                return
            }
        }

        // Case 2: Active snapped shape (either from Hold-to-Shape or Deterministic Shape Drag)
        if isShapeSnapSessionActive, let shape = activeSnappedShape {
            let wasDeterministic = isDeterministicShapeDrag
            let rawPoints: [CGPoint]? = wasDeterministic ? nil : sampledCanonicalPoints
            let style = shapeStyleProvider?()
            let ink = style?.ink ?? PKInk(.pen, color: .black)
            let width = style?.width ?? 2.0
            let opacity = style?.opacity ?? 1.0
            let strokes = ShapeRecognitionEngine.buildPKStrokes(for: shape, ink: ink, width: width, opacity: opacity)
            cancelShapeSession()
            if wasDeterministic {
                enforceScrollAndGesturePolicy()
            }
            if !strokes.isEmpty {
                onCommitSnappedShape?(rawPoints, shape, strokes)
            }
            return
        }

        let wasDet = isDeterministicShapeDrag
        cancelShapeSession()
        if wasDet {
            enforceScrollAndGesturePolicy()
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
        if panGestureRecognizer.allowedTouchTypes != directTouch {
            panGestureRecognizer.allowedTouchTypes = directTouch
        }
        let targetMinTouches = allowFingerDrawingMode ? 2 : 1
        if panGestureRecognizer.minimumNumberOfTouches != targetMinTouches {
            panGestureRecognizer.minimumNumberOfTouches = targetMinTouches
        }
        if !panGestureRecognizer.isEnabled {
            panGestureRecognizer.isEnabled = true
        }
        if let pinch = pinchGestureRecognizer {
            if pinch.allowedTouchTypes != directTouch {
                pinch.allowedTouchTypes = directTouch
            }
            let shouldEnablePinch = !isZoomLocked
            if pinch.isEnabled != shouldEnablePinch {
                pinch.isEnabled = shouldEnablePinch
            }
        }
        touchTracker.allowFingerSamplesForShape = allowFingerDrawingMode && (activeShapeMode != nil)
        let deterministicShapeActive = (activeShapeMode != nil && activeShapeMode != .autoDetect)
        if deterministicShapeActive {
            if drawingGestureRecognizer.isEnabled {
                drawingGestureRecognizer.isEnabled = false
            }
        } else if !isStrokeInProgress {
            if drawingGestureRecognizer.isEnabled != isDrawingSurfaceEnabled {
                drawingGestureRecognizer.isEnabled = isDrawingSurfaceEnabled
            }
        }
    }

    func setDrawingEnabled(_ enabled: Bool) {
        isDrawingSurfaceEnabled = enabled
        let effectiveEnabled = enabled && !(activeShapeMode != nil && activeShapeMode != .autoDetect)
        if isStrokeInProgress {
            if drawingGestureRecognizer.isEnabled != effectiveEnabled {
                pendingDrawingEnabledToApply = effectiveEnabled
            }
            return
        }
        pendingDrawingEnabledToApply = nil
        if drawingGestureRecognizer.isEnabled != effectiveEnabled {
            drawingGestureRecognizer.isEnabled = effectiveEnabled
        }
    }

    private func selfHealStuckDrawingGestureIfNeeded(targetEnabled: Bool) {
        if !allowFingerDrawingMode
            && isActivelyDrawing
            && !touchTracker.isPencilTouching(isDrawingGestureActive: false)
            && touchTracker.secondsSincePencilActivity() > 0.45 {
            drawingGestureRecognizer.isEnabled = false
            drawingGestureRecognizer.isEnabled = targetEnabled
        }
    }

    func applyTool(_ newTool: PKTool) {
        isUserInteractionEnabled = true
        // CRITICAL: Never mutate `PKCanvasView.tool`, clear active pencil touches, or toggle
        // `drawingGestureRecognizer.isEnabled` while a stroke is actively in progress (for example,
        // from an async SwiftUI sync). Doing so mid-stroke cancels the live stroke in PencilKit
        // and makes the first stroke after a tool/width change vanish.
        if isStrokeInProgress {
            if !Self.toolsAreEquivalent(tool, newTool) {
                pendingToolToApply = newTool
            }
            return
        }
        pendingToolToApply = nil
        // Only prune genuinely ended/stale touches — NEVER wipe live touches before checking them!
        touchTracker.pruneStaleTouches(isDrawingGestureActive: isActivelyDrawing)
        selfHealStuckDrawingGestureIfNeeded(targetEnabled: drawingGestureRecognizer.isEnabled)
        if !Self.toolsAreEquivalent(tool, newTool) {
            tool = newTool
        }
        enforceScrollAndGesturePolicy()
    }

    func handleStrokeDidBegin() {
        isUsingTool = true
        lastToolBeginTime = CACurrentMediaTime()
        if feelConfig.cancelGestureOnPencilDown {
            cancelActiveViewportGestures(cancelPan: true, cancelPinch: true)
        }
    }

    func handleStrokeDidEnd() {
        isUsingTool = false
        // Keep active pencil touch tracking intact while Hold-to-Shape is adjusting a snapped shape before lift.
        if !isShapeSnapSessionActive {
            touchTracker.markPencilEnded()
        }
        if let deferredTool = pendingToolToApply {
            pendingToolToApply = nil
            if !Self.toolsAreEquivalent(tool, deferredTool) {
                tool = deferredTool
            }
        }
        if let deferredEnabled = pendingDrawingEnabledToApply {
            pendingDrawingEnabledToApply = nil
            if drawingGestureRecognizer.isEnabled != deferredEnabled {
                drawingGestureRecognizer.isEnabled = deferredEnabled
            }
        }
        enforceScrollAndGesturePolicy()
    }

    func reactivateDrawingAfterPopover(
        shouldEnableDrawing: Bool,
        tool: PKTool,
        isActiveSurface: Bool = true
    ) {
        isUserInteractionEnabled = true
        // If the user already put Apple Pencil on the glass and started writing Stroke #1,
        // NEVER resign window editing, reset touchTracker, or toggle drawingGestureRecognizer!
        if isStrokeInProgress {
            if !Self.toolsAreEquivalent(self.tool, tool) {
                pendingToolToApply = tool
            }
            if drawingGestureRecognizer.isEnabled != shouldEnableDrawing {
                pendingDrawingEnabledToApply = shouldEnableDrawing
            }
            return
        }
        touchTracker.pruneStaleTouches(isDrawingGestureActive: false)
        selfHealStuckDrawingGestureIfNeeded(targetEnabled: shouldEnableDrawing)
        setDrawingEnabled(shouldEnableDrawing)
        applyTool(tool)
        // Only the active drawing surface should manage window first-responder focus.
        // Inactive/read-only sibling canvases (e.g. answer panel or background workspace behind fullscreen)
        // must NEVER call `window?.endEditing(true)` and accidentally resign the active canvas!
        if shouldEnableDrawing && isActiveSurface && window != nil && !isHidden {
            if !isFirstResponder {
                window?.endEditing(true)
                _ = becomeFirstResponder()
            }
        }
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
                isPencilHovering: isPencilHoveringWithinGuardHeight,
                secondsSincePencilEnded: touchTracker.secondsSincePencilEnded(),
                activeDirectTouches: directSnapshots,
                touchSpan: span,
                config: feelConfig
            ) else {
                return false
            }
            return super.gestureRecognizerShouldBegin(gestureRecognizer)
        }

        if gestureRecognizer === panGestureRecognizer {
            let panThresh = CGFloat(feelConfig.panPalmRadiusThreshold)
            let allPalms = !directSnapshots.isEmpty && directSnapshots.allSatisfy({ $0.isPalm(radiusThreshold: panThresh) })
            // Self-heal ONLY if PKCanvasView's drawingGestureRecognizer genuinely got stuck after a thick pencil stroke
            // with no Apple Pencil touch present for > 0.60s and a non-palm finger is trying to scroll.
            if !allowFingerDrawingMode
                && !pencilActive
                && !allPalms
                && isActivelyDrawing
                && touchTracker.secondsSincePencilActivity() > 0.60 {
                let wasEnabled = drawingGestureRecognizer.isEnabled
                drawingGestureRecognizer.isEnabled = false
                drawingGestureRecognizer.isEnabled = wasEnabled
            }
            guard PalmTouchGate.shouldAllowPan(
                isPencilActive: pencilActive,
                allowFingerDrawing: allowFingerDrawingMode,
                activeDirectTouches: directSnapshots,
                config: feelConfig
            ) else {
                return false
            }
            return super.gestureRecognizerShouldBegin(gestureRecognizer)
        }

        if gestureRecognizer === twoFingerTapRecognizer || gestureRecognizer === threeFingerTapRecognizer {
            let required = (gestureRecognizer === threeFingerTapRecognizer) ? 3 : 2
            let viewportMoving = isDragging || isDecelerating || isZooming || isZoomBouncing
            guard PalmTouchGate.shouldAllowMultiFingerTap(
                requiredTouches: required,
                isPencilActive: pencilActive,
                isStrokeInProgress: isStrokeInProgress,
                isPencilHovering: isPencilHoveringWithinGuardHeight,
                secondsSincePencilEnded: touchTracker.secondsSincePencilEnded(),
                activeDirectTouches: directSnapshots,
                isViewportMoving: viewportMoving,
                config: feelConfig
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

    /// Computes the exact affine transform mapping PKDrawing canonical coordinates `(x, y)` into `host` coordinates.
    ///
    /// Apple's Metal `PKTiledView` renders canonical `PKDrawing` strokes strictly at:
    ///   `screen = (x * zoomScale - contentOffset.x, y * zoomScale - contentOffset.y)`.
    /// Reading `contentOffset` and `zoomScale` directly (or `layer.presentation()?.bounds.origin` during
    /// CoreAnimation transitions) guarantees 0.00px drift across every scroll and alternating zoom-in/zoom-out,
    /// completely immune to `PKTiledCanvasView` sticky-viewport overlays and `PKCanvasAttachmentView` stale origin offsets.
    func drawingToHostTransform(in host: UIView) -> CGAffineTransform {
        let z = max(0.01, zoomScale)
        if layer.animationKeys()?.isEmpty == false,
           let presBounds = layer.presentation()?.bounds {
            let ox = presBounds.origin.x
            let oy = presBounds.origin.y
            if ox.isFinite, oy.isFinite, z.isFinite {
                return CGAffineTransform(a: z, b: 0, c: 0, d: z, tx: -ox, ty: -oy)
            }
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
    let shapeGhostLayer = CAShapeLayer()
    let hoverCursorLayer = CAShapeLayer()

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

        shapeGhostLayer.fillColor = UIColor.clear.cgColor
        shapeGhostLayer.lineCap = .round
        shapeGhostLayer.lineJoin = .round
        shapeGhostLayer.opacity = 0.85
        shapeGhostLayer.isHidden = true
        layer.addSublayer(shapeGhostLayer)

        hoverCursorLayer.fillColor = UIColor.clear.cgColor
        hoverCursorLayer.lineWidth = 1.4
        hoverCursorLayer.isHidden = true
        layer.addSublayer(hoverCursorLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        backgroundClipView.frame = bounds
        canvasView.frame = bounds
        shapeGhostLayer.frame = bounds
        hoverCursorLayer.frame = bounds
    }

    func updateShapeGhost(canonicalPath: CGPath?, color: UIColor, canonicalLineWidth: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        guard let canonicalPath else {
            shapeGhostLayer.isHidden = true
            shapeGhostLayer.path = nil
            CATransaction.commit()
            return
        }
        var transform = canvasView.drawingToHostTransform(in: self)
        shapeGhostLayer.path = canonicalPath.copy(using: &transform)
        shapeGhostLayer.strokeColor = color.cgColor
        shapeGhostLayer.lineWidth = max(1.2, canonicalLineWidth * canvasView.zoomScale)
        shapeGhostLayer.isHidden = false
        CATransaction.commit()
    }

    func updateHoverRing(
        pointInCanvas: CGPoint?,
        zOffset: CGFloat,
        canonicalDiameter: CGFloat,
        color: UIColor,
        isEraser: Bool
    ) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        guard let pointInCanvas else {
            hoverCursorLayer.isHidden = true
            CATransaction.commit()
            return
        }
        let hostPt = canvasView.convert(pointInCanvas, to: self)
        let scaledDiameter = max(6.0, min(92.0, canonicalDiameter * canvasView.zoomScale))
        let rect = CGRect(
            x: hostPt.x - scaledDiameter * 0.5,
            y: hostPt.y - scaledDiameter * 0.5,
            width: scaledDiameter,
            height: scaledDiameter
        )
        hoverCursorLayer.path = UIBezierPath(ovalIn: rect).cgPath
        hoverCursorLayer.strokeColor = color.cgColor
        hoverCursorLayer.fillColor = isEraser ? color.withAlphaComponent(0.10).cgColor : color.withAlphaComponent(0.16).cgColor
        hoverCursorLayer.lineDashPattern = isEraser ? [3, 3] : nil
        hoverCursorLayer.opacity = Float(max(0.28, min(0.92, 1.0 - zOffset * 0.55)))
        hoverCursorLayer.isHidden = false
        CATransaction.commit()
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
    private let observedToolRevision: Int
    private let observedAllowFingerDrawing: Bool
    private let observedIsZoomLocked: Bool
    private let observedShowOverlayInk: Bool
    private let observedShowSystemToolPicker: Bool
    private let observedActiveShapeMode: ShapeToolKind?
    private let observedScanEyeCareMode: ScanEyeCareMode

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
        // Read @Observable properties in init (inside parent View.body) so SwiftUI ALWAYS calls updateUIView.
        self.observedToolRevision = controller.toolRevision
        self.observedAllowFingerDrawing = controller.allowFingerDrawing
        self.observedIsZoomLocked = controller.isZoomLocked
        self.observedShowOverlayInk = controller.showOverlayInk
        self.observedShowSystemToolPicker = controller.showSystemToolPicker
        self.observedActiveShapeMode = controller.activeShapeMode
        self.observedScanEyeCareMode = controller.scanEyeCareMode
    }

    public func makeUIView(context: Context) -> GoodNotesCanvasHostView {
        let host = GoodNotesCanvasHostView()
        let bg = host.backgroundContentView
        let canvas = host.canvasView

        let initialRect = CGRect(x: 0, y: 0, width: Coordinator.canonicalWidth, height: 900)
        bg.bounds = initialRect

        let effectiveDarkScan = controller.scanEyeCareMode.isDarkPaperEffective(systemIsDark: isDarkBackground)
        let paperBelow = GoodNotesPaperSheetView(frame: initialRect)
        paperBelow.paperStyle = writingPaperStyle
        paperBelow.isDarkPaper = effectiveDarkScan
        paperBelow.transparentWhenBlank = false
        paperBelow.isUserInteractionEnabled = false
        paperBelow.isHidden = !infiniteVerticalWriting
        bg.addSubview(paperBelow)

        let cardsHost = UIView(frame: initialRect)
        cardsHost.backgroundColor = .clear
        cardsHost.isUserInteractionEnabled = false
        bg.addSubview(cardsHost)

        canvas.delegate = context.coordinator
        canvas.overrideUserInterfaceStyle = effectiveDarkScan ? .dark : .light
        canvas.minimumZoomScale = 0.2
        canvas.maximumZoomScale = 4.0
        canvas.zoomScale = 1.0
        canvas.expectedCanonicalSize = initialRect.size
        canvas.contentSize = initialRect.size
        canvas.activeShapeMode = controller.activeShapeMode
        canvas.updateFingerPolicy(allowFingerDrawing: controller.allowFingerDrawing)
        canvas.setZoomLocked(controller.isZoomLocked)
        canvas.applyTool(controller.currentPKTool(isDarkPaper: effectiveDarkScan))

        let inkVisible = allowDrawing && controller.showOverlayInk
        canvas.setDrawingEnabled(inkVisible)
        let initialDrawing = inkVisible ? overlayDrawing : PKDrawing()
        canvas.drawing = initialDrawing
        canvas.historyUndoManager.resetHistory(to: initialDrawing)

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
        coord.lastEffectiveDarkScan = effectiveDarkScan
        coord.lastCommittedDrawing = initialDrawing
        coord.wireHistoryUndoManager(for: canvas)

        canvas.onViewportSizeChanged = { [weak coord] newSize in
            coord?.handleViewportResize(newSize)
        }
        canvas.onTransformOrScrollTick = { [weak coord] in
            coord?.syncBackgroundTransform(animated: false)
        }
        canvas.onAnyTouchBegan = { [weak coord] in
            coord?.dismissFloatingPanelIfOpen()
        }
        canvas.onHoverUpdate = { [weak coord] point, zOffset in
            coord?.handleHoverRingUpdate(pointInCanvas: point, zOffset: zOffset)
        }
        canvas.onGestureUndo = { [weak coord] in
            coord?.performGestureUndo()
        }
        canvas.onGestureRedo = { [weak coord] in
            coord?.performGestureRedo()
        }
        canvas.shapeStyleProvider = { [weak coord] in
            guard let coord else { return (PKInk(.pen, color: .black), .black, 2.0, 1.0) }
            let dark = coord.lastEffectiveDarkScan
            let visual = coord.parent.controller.currentInkVisualStyle(isEffectiveDark: dark)
            let pk = coord.parent.controller.currentShapePKInk()
            return (pk.ink, visual.color, pk.width, pk.opacity)
        }
        canvas.onShapeGhostChanged = { [weak host] canonicalPath, color, width in
            host?.updateShapeGhost(canonicalPath: canonicalPath, color: color, canonicalLineWidth: width)
        }
        canvas.onCommitSnappedShape = { [weak coord] freehandPoints, shape, strokes in
            coord?.commitSnappedShape(freehandPoints: freehandPoints, shape: shape, strokes: strokes)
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

        coord.registerLiveControllerSync()
        DispatchQueue.main.async { onCanvasReady?(canvas) }
        return host
    }

    public func updateUIView(_ host: GoodNotesCanvasHostView, context: Context) {
        guard let canvas = context.coordinator.canvasView else { return }
        let coord = context.coordinator
        coord.parent = self

        // 1. Rebuild stacked question + inline answer image cards only when content actually changed
        let questionChanged = coord.rebuildContentIfNeeded(
            images: images,
            answerImages: answerImages,
            showAnswer: showAnswer,
            isLoadingAnswerImages: isLoadingAnswerImages,
            hasAnswerMarkdown: hasAnswerMarkdown,
            drawingBoundsMaxY: overlayDrawing.bounds.isNull ? 0 : overlayDrawing.bounds.maxY,
            force: false
        )

        // 2. Sync optional writing paper style & dark scan eye-care appearance
        let effectiveDarkScan = controller.scanEyeCareMode.isDarkPaperEffective(systemIsDark: isDarkBackground)
        if coord.lastPaperStyle != writingPaperStyle || coord.lastDarkBackground != isDarkBackground || coord.lastEffectiveDarkScan != effectiveDarkScan {
            coord.lastPaperStyle = writingPaperStyle
            coord.lastDarkBackground = isDarkBackground
            coord.lastEffectiveDarkScan = effectiveDarkScan
            canvas.overrideUserInterfaceStyle = effectiveDarkScan ? .dark : .light
            coord.updateWritingPaperAppearance()
        }

        // 3–5 & 7. Sync live controller tool, finger policy, zoom lock, ink visibility, and system PKToolPicker
        coord.syncLiveControllerState()

        // 6. Sync external drawing load/clear (never serialize mid-stroke!)
        let shouldShowInk = allowDrawing && controller.showOverlayInk
        if coord.lastDrawingRevision != drawingRevision {
            coord.cancelPendingDrawingSync()
            coord.lastDrawingRevision = drawingRevision
            if shouldShowInk {
                let isSameQuestionClear = !questionChanged && overlayDrawing.strokes.isEmpty && !canvas.drawing.strokes.isEmpty
                coord.suppressDelegate = true
                canvas.drawing = overlayDrawing
                coord.lastCommittedDrawing = overlayDrawing
                coord.resetStrokeCountTracking(canvas.drawing.strokes.count)
                coord.suppressDelegate = false
                if isSameQuestionClear {
                    canvas.historyUndoManager.recordSnapshot(overlayDrawing)
                } else {
                    canvas.historyUndoManager.resetHistory(to: overlayDrawing)
                }
                coord.publishUndoState(for: canvas)
            }
            let maxY = overlayDrawing.bounds.isNull ? 0 : overlayDrawing.bounds.maxY
            coord.ensureHeightCovers(strokeMaxY: maxY)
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
        coordinator.unregisterLiveControllerSync()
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
        var lastEffectiveDarkScan: Bool = false
        var lastCommittedDrawing: PKDrawing = PKDrawing()

        private var lastContentSignature: String = ""
        private var currentFitScale: CGFloat = 1.0
        private var hasAppliedInitialFit: Bool = false
        private var contentCardsBottomY: CGFloat = 0.0
        private var documentHeight: CGFloat = 900.0
        private var lastAppliedBgTransform: CGAffineTransform?
        private var pendingDrawingSyncWorkItem: DispatchWorkItem?
        private var hasPendingDrawingSync: Bool = false
        private var controllerSyncToken: UUID?
        private var controllerReactivationToken: UUID?
        private var feelSettingsToken: UUID?
        private var lastKnownStrokeCount: Int = 0
        private var isApplyingHorizontalClamp: Bool = false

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

        @MainActor
        func registerLiveControllerSync() {
            unregisterLiveControllerSync()
            if let canvas = canvasView {
                lastKnownStrokeCount = canvas.drawing.strokes.count
                applyFeelConfig(CanvasFeelSettingsStore.shared.config)
            }
            controllerSyncToken = parent.controller.addCanvasSyncListener { [weak self] in
                self?.syncLiveControllerState()
            }
            controllerReactivationToken = parent.controller.addCanvasReactivationListener { [weak self] in
                self?.reactivateAfterPopoverDismissal()
            }
            feelSettingsToken = CanvasFeelSettingsStore.shared.addListener { [weak self] newConfig in
                self?.applyFeelConfig(newConfig)
            }
        }

        @MainActor
        func unregisterLiveControllerSync() {
            if let token = controllerSyncToken {
                parent.controller.removeCanvasSyncListener(token)
                controllerSyncToken = nil
            }
            if let token = controllerReactivationToken {
                parent.controller.removeCanvasReactivationListener(token)
                controllerReactivationToken = nil
            }
            if let token = feelSettingsToken {
                CanvasFeelSettingsStore.shared.removeListener(token)
                feelSettingsToken = nil
            }
        }

        @MainActor
        func applyFeelConfig(_ config: CanvasFeelConfig) {
            guard let canvas = canvasView else { return }
            canvas.applyFeelConfig(config)
            if currentFitScale > 0 && hasAppliedInitialFit {
                let minZoomMult = max(0.3, min(1.0, min(parent.minimumZoomMultiplier, config.minZoomMultiplier)))
                canvas.minimumZoomScale = max(0.15, currentFitScale * minZoomMult)
                canvas.maximumZoomScale = max(currentFitScale * config.maxZoomMultiplier, 3.0)
                if canvas.bounds.width > 20 {
                    updateInsetsAndCentering(viewportSize: canvas.bounds.size)
                }
            }
        }

        @MainActor
        func syncLiveControllerState() {
            guard let canvas = canvasView else { return }
            let controller = parent.controller

            if lastAllowFinger != controller.allowFingerDrawing {
                lastAllowFinger = controller.allowFingerDrawing
                canvas.updateFingerPolicy(allowFingerDrawing: controller.allowFingerDrawing)
            }

            if lastZoomLocked != controller.isZoomLocked {
                lastZoomLocked = controller.isZoomLocked
                canvas.setZoomLocked(controller.isZoomLocked)
            }

            let shouldShowInk = parent.allowDrawing && controller.showOverlayInk
            let effectiveDarkScan = controller.scanEyeCareMode.isDarkPaperEffective(systemIsDark: parent.isDarkBackground)
            if lastEffectiveDarkScan != effectiveDarkScan {
                lastEffectiveDarkScan = effectiveDarkScan
                canvas.overrideUserInterfaceStyle = effectiveDarkScan ? .dark : .light
                updateWritingPaperAppearance()
                rebuildContentIfNeeded(
                    images: parent.images,
                    answerImages: parent.answerImages,
                    showAnswer: parent.showAnswer,
                    isLoadingAnswerImages: parent.isLoadingAnswerImages,
                    hasAnswerMarkdown: parent.hasAnswerMarkdown,
                    drawingBoundsMaxY: canvas.drawing.bounds.isNull ? 0 : canvas.drawing.bounds.maxY,
                    force: true
                )
            }

            if canvas.activeShapeMode != controller.activeShapeMode {
                canvas.activeShapeMode = controller.activeShapeMode
            }

            if lastShowOverlay != shouldShowInk {
                cancelPendingDrawingSync()
                lastShowOverlay = shouldShowInk
                canvas.setDrawingEnabled(shouldShowInk)
                suppressDelegate = true
                canvas.drawing = shouldShowInk ? parent.overlayDrawing : PKDrawing()
                lastCommittedDrawing = canvas.drawing
                lastKnownStrokeCount = canvas.drawing.strokes.count
                suppressDelegate = false
                canvas.enforceScrollAndGesturePolicy()
                publishUndoState(for: canvas)
            }

            if !controller.showSystemToolPicker && lastToolRevision != controller.toolRevision {
                lastToolRevision = controller.toolRevision
                canvas.setDrawingEnabled(shouldShowInk)
                canvas.applyTool(controller.currentPKTool(isDarkPaper: effectiveDarkScan))
            }

            let shouldAttachToolPicker = parent.allowDrawing && parent.isActiveSurface && controller.showSystemToolPicker && controller.showOverlayInk
            if lastToolPickerAttached != shouldAttachToolPicker {
                lastToolPickerAttached = shouldAttachToolPicker
                syncToolPicker(visible: shouldAttachToolPicker, for: canvas)
            }
        }

        @MainActor
        func reactivateAfterPopoverDismissal() {
            guard let canvas = canvasView else { return }
            let shouldShowInk = parent.allowDrawing && parent.controller.showOverlayInk
            lastToolRevision = parent.controller.toolRevision
            canvas.reactivateDrawingAfterPopover(
                shouldEnableDrawing: shouldShowInk,
                tool: parent.controller.currentPKTool(isDarkPaper: lastEffectiveDarkScan),
                isActiveSurface: parent.isActiveSurface
            )
        }

        func dismissFloatingPanelIfOpen() {
            let controller = parent.controller
            Task { @MainActor in
                if controller.activeFloatingPanel != nil {
                    controller.dismissFloatingPanel(reactivateCanvas: false)
                }
            }
        }

        @discardableResult
        func rebuildContentIfNeeded(
            images: [UIImage],
            answerImages: [UIImage],
            showAnswer: Bool,
            isLoadingAnswerImages: Bool,
            hasAnswerMarkdown: Bool,
            drawingBoundsMaxY: @autoclosure () -> CGFloat,
            force: Bool
        ) -> Bool {
            let qSig = images.map { "\(ObjectIdentifier($0).hashValue)" }.joined(separator: ",")
            let aSig = showAnswer ? answerImages.map { "\(ObjectIdentifier($0).hashValue)" }.joined(separator: ",") : ""
            let effectiveDarkScan = parent.controller.scanEyeCareMode.isDarkPaperEffective(systemIsDark: parent.isDarkBackground)
            lastEffectiveDarkScan = effectiveDarkScan
            let sig = "\(qSig)|\(showAnswer)|\(isLoadingAnswerImages)|\(hasAnswerMarkdown)|\(parent.infiniteVerticalWriting)|\(effectiveDarkScan)|\(aSig)"
            guard force || sig != lastContentSignature else { return false }
            let resolvedDrawingMaxY = drawingBoundsMaxY()
            let questionChanged = !lastContentSignature.hasPrefix("\(qSig)|")
            lastContentSignature = sig

            guard let cardsHost = cardsHost,
                  let canvas = canvasView else { return questionChanged }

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
            return questionChanged
        }

        func updateWritingPaperAppearance() {
            guard let paper = paperBelowView else { return }
            paper.paperStyle = parent.writingPaperStyle
            paper.isDarkPaper = lastEffectiveDarkScan
            paper.transparentWhenBlank = false
            paper.isHidden = !parent.infiniteVerticalWriting
            paper.setNeedsDisplay()
        }

        @MainActor
        func wireHistoryUndoManager(for canvas: GoodNotesPKCanvasView) {
            canvas.historyUndoManager.onBeforeUndo = { [weak self] in
                MainActor.assumeIsolated {
                    self?.flushPendingDrawingSync(forceImmediate: true)
                }
            }
            canvas.historyUndoManager.onApplySnapshot = { [weak self, weak canvas] snapshot in
                MainActor.assumeIsolated {
                    guard let self, let canvas else { return }
                    self.cancelPendingDrawingSync()
                    self.suppressDelegate = true
                    canvas.drawing = snapshot
                    self.lastCommittedDrawing = snapshot
                    self.lastKnownStrokeCount = snapshot.strokes.count
                    self.suppressDelegate = false
                    self.parent.overlayDrawing = snapshot
                    self.parent.onOverlayChanged(snapshot)
                }
            }
            canvas.historyUndoManager.onUndoStateChanged = { [weak self] canUndo, canRedo in
                MainActor.assumeIsolated {
                    self?.parent.controller.updateUndoState(canvasID: "overlay", canUndo: canUndo, canRedo: canRedo)
                }
            }
            canvas.onPerformUndoableClear = { [weak self, weak canvas] in
                MainActor.assumeIsolated {
                    guard let self, let canvas else { return }
                    self.flushPendingDrawingSync(forceImmediate: true)
                    guard !canvas.drawing.strokes.isEmpty else { return }
                    let empty = PKDrawing()
                    self.suppressDelegate = true
                    canvas.drawing = empty
                    self.lastCommittedDrawing = empty
                    self.lastKnownStrokeCount = 0
                    self.suppressDelegate = false
                    canvas.historyUndoManager.recordSnapshot(empty)
                    self.parent.overlayDrawing = empty
                    self.parent.onOverlayChanged(empty)
                    self.parent.controller.emitShapeFeedback("已清空（可撤销）")
                }
            }
            publishUndoState(for: canvas)
        }

        @MainActor
        func publishUndoState(for canvas: PKCanvasView) {
            let canUndo = canvas.undoManager?.canUndo ?? false
            let canRedo = canvas.undoManager?.canRedo ?? false
            parent.controller.updateUndoState(canvasID: "overlay", canUndo: canUndo, canRedo: canRedo)
        }

        @MainActor
        func handleHoverRingUpdate(pointInCanvas: CGPoint?, zOffset: CGFloat) {
            guard let host = hostView else { return }
            guard let pointInCanvas else {
                host.updateHoverRing(pointInCanvas: nil, zOffset: 1.0, canonicalDiameter: 8, color: .clear, isEraser: false)
                return
            }
            let controller = parent.controller
            switch controller.activeTool {
            case .bitmapEraser:
                host.updateHoverRing(
                    pointInCanvas: pointInCanvas,
                    zOffset: zOffset,
                    canonicalDiameter: CGFloat(controller.bitmapEraserWidth),
                    color: .systemPink,
                    isEraser: true
                )
            case .vectorEraser:
                host.updateHoverRing(
                    pointInCanvas: pointInCanvas,
                    zOffset: zOffset,
                    canonicalDiameter: 16.0,
                    color: .systemPink,
                    isEraser: true
                )
            case .lasso:
                host.updateHoverRing(
                    pointInCanvas: pointInCanvas,
                    zOffset: zOffset,
                    canonicalDiameter: 14.0,
                    color: .systemIndigo,
                    isEraser: true
                )
            case .preset:
                let style = controller.currentInkVisualStyle(isEffectiveDark: lastEffectiveDarkScan)
                host.updateHoverRing(
                    pointInCanvas: pointInCanvas,
                    zOffset: zOffset,
                    canonicalDiameter: max(4.0, style.width),
                    color: controller.activeShapeMode != nil ? .systemTeal : style.color,
                    isEraser: false
                )
            }
        }

        @MainActor
        func performGestureUndo() {
            guard let canvas = canvasView, canvas.undoManager?.canUndo == true else { return }
            canvas.undoManager?.undo()
            let feedback = UIImpactFeedbackGenerator(style: .light)
            feedback.impactOccurred()
            publishUndoState(for: canvas)
            parent.controller.emitShapeFeedback("撤销")
        }

        @MainActor
        func performGestureRedo() {
            guard let canvas = canvasView, canvas.undoManager?.canRedo == true else { return }
            canvas.undoManager?.redo()
            let feedback = UIImpactFeedbackGenerator(style: .light)
            feedback.impactOccurred()
            publishUndoState(for: canvas)
            parent.controller.emitShapeFeedback("重做")
        }

        @MainActor
        func commitSnappedShape(freehandPoints: [CGPoint]?, shape: RecognizedShape, strokes: [PKStroke]) {
            guard let canvas = canvasView, !strokes.isEmpty else { return }
            cancelPendingDrawingSync()

            var baseDrawing = canvas.drawing
            var freehandStroke: PKStroke? = nil

            // If PencilKit committed a raw stroke just before snapping/lifting, pop it cleanly so
            // there is never a duplicate freehand stroke underneath the snapped vector shape.
            if baseDrawing.strokes.count > lastKnownStrokeCount {
                freehandStroke = baseDrawing.strokes.last
                baseDrawing = PKDrawing(strokes: Array(baseDrawing.strokes.dropLast()))
                canvas.historyUndoManager.recordSnapshot(baseDrawing)
            } else if let pts = freehandPoints, pts.count >= 2 {
                // Reconstruct user's original freehand stroke so Undo #1 restores their handwritten sketch!
                let pkStyle = parent.controller.currentShapePKInk()
                let size = CGSize(width: pkStyle.width, height: pkStyle.width)
                var ctrl: [PKStrokePoint] = []
                ctrl.reserveCapacity(pts.count)
                for (idx, pt) in pts.enumerated() {
                    ctrl.append(PKStrokePoint(
                        location: pt,
                        timeOffset: TimeInterval(idx) * 0.008,
                        size: size,
                        opacity: pkStyle.opacity,
                        force: 1.0,
                        azimuth: 0,
                        altitude: .pi / 2.0
                    ))
                }
                freehandStroke = PKStroke(
                    ink: pkStyle.ink,
                    path: PKStrokePath(controlPoints: ctrl, creationDate: Date()),
                    transform: .identity,
                    mask: nil
                )
            }

            let snappedDrawing = PKDrawing(strokes: baseDrawing.strokes + strokes)

            suppressDelegate = true
            canvas.drawing = snappedDrawing
            lastCommittedDrawing = snappedDrawing
            lastKnownStrokeCount = snappedDrawing.strokes.count
            suppressDelegate = false

            if let rawStroke = freehandStroke {
                // 2-step Undo: Undo #1 reverts snapped shape -> user's raw freehand stroke; Undo #2 removes stroke completely!
                let freehandDrawing = PKDrawing(strokes: baseDrawing.strokes + [rawStroke])
                canvas.historyUndoManager.recordTwoStepShape(freehand: freehandDrawing, snapped: snappedDrawing)
            } else {
                canvas.historyUndoManager.recordSnapshot(snappedDrawing)
            }

            if !snappedDrawing.bounds.isNull {
                ensureHeightCovers(strokeMaxY: snappedDrawing.bounds.maxY)
            }
            parent.overlayDrawing = snappedDrawing
            parent.onOverlayChanged(snappedDrawing)
            parent.controller.emitShapeFeedback("已规整：\(shape.displayName)")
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

            let minZoomMult = max(0.3, min(1.0, min(parent.minimumZoomMultiplier, canvas.feelConfig.minZoomMultiplier)))
            currentFitScale = newFitScale
            canvas.minimumZoomScale = max(0.15, newFitScale * minZoomMult)
            canvas.maximumZoomScale = max(newFitScale * canvas.feelConfig.maxZoomMultiplier, 3.0)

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
            let minZoomMult = max(0.3, min(1.0, min(parent.minimumZoomMultiplier, canvas.feelConfig.minZoomMultiplier)))
            currentFitScale = fitScale
            hasAppliedInitialFit = true

            canvas.minimumZoomScale = max(0.15, fitScale * minZoomMult)
            canvas.maximumZoomScale = max(fitScale * canvas.feelConfig.maxZoomMultiplier, 3.0)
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
            let minZoomMult = max(0.3, min(1.0, min(parent.minimumZoomMultiplier, canvas.feelConfig.minZoomMultiplier)))
            canvas.minimumZoomScale = max(0.15, currentFitScale * minZoomMult)
            canvas.maximumZoomScale = max(currentFitScale * canvas.feelConfig.maxZoomMultiplier, 3.0)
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
            switch canvas.feelConfig.scrollDirectionMode {
            case .freeBoth:
                canvas.alwaysBounceHorizontal = true
            case .verticalOnly:
                canvas.alwaysBounceHorizontal = false
            case .autoHorizontalOnZoom:
                canvas.alwaysBounceHorizontal = scaledWidth > viewportSize.width - 4
            }
        }

        private func enforceScrollDirectionLockIfNeeded(_ scrollView: UIScrollView) {
            guard !isApplyingHorizontalClamp,
                  let canvas = canvasView,
                  !canvas.isZooming,
                  !canvas.isZoomBouncing else { return }
            let mode = canvas.feelConfig.scrollDirectionMode
            let scaledWidth = Self.canonicalWidth * canvas.zoomScale
            let lockHorizontal: Bool = {
                switch mode {
                case .freeBoth: return false
                case .verticalOnly: return true
                case .autoHorizontalOnZoom: return scaledWidth <= canvas.bounds.width + 2.0
                }
            }()
            if lockHorizontal {
                let targetX = -canvas.contentInset.left
                if abs(canvas.contentOffset.x - targetX) > 0.5 {
                    isApplyingHorizontalClamp = true
                    canvas.contentOffset = CGPoint(x: targetX, y: canvas.contentOffset.y)
                    isApplyingHorizontalClamp = false
                }
            }
        }

        private func notifyZoomMultiplier(scale: CGFloat) {
            guard currentFitScale > 0 else { return }
            let maxMult = canvasView?.feelConfig.maxZoomMultiplier ?? 4.0
            let minZoomMult = max(0.3, min(1.0, min(parent.minimumZoomMultiplier, canvasView?.feelConfig.minZoomMultiplier ?? 0.4)))
            let mult = max(minZoomMult, min(maxMult, scale / currentFitScale))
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
            syncBackgroundTransform(animated: false)
        }

        public func scrollViewDidScroll(_ scrollView: UIScrollView) {
            enforceScrollDirectionLockIfNeeded(scrollView)
            syncBackgroundTransform(animated: false)
        }

        public func scrollViewDidZoom(_ scrollView: UIScrollView) {
            // Do NOT mutate contentInset mid-pinch (mutating contentInset during an active pinch fights
            // UIScrollView/PKCanvasView's focal-point math!).
            syncBackgroundTransform(animated: false)
        }

        public func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            updateInsetsAndCentering(viewportSize: scrollView.bounds.size)
            // Cleanly clamp horizontal offset after inset update so transitioning between <100% and >100%
            // leaves background and ink locked at identical coordinates with zero ghost offset.
            let minX = -scrollView.contentInset.left
            let maxX = max(minX, scrollView.contentSize.width - scrollView.bounds.width + scrollView.contentInset.right)
            let clampedX = min(maxX, max(minX, scrollView.contentOffset.x))
            if abs(clampedX - scrollView.contentOffset.x) > 0.5 {
                scrollView.contentOffset = CGPoint(x: clampedX, y: scrollView.contentOffset.y)
            }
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

        func resetStrokeCountTracking(_ count: Int) {
            lastKnownStrokeCount = count
        }

        func cancelPendingDrawingSync() {
            pendingDrawingSyncWorkItem?.cancel()
            pendingDrawingSyncWorkItem = nil
            hasPendingDrawingSync = false
        }

        @MainActor
        func flushPendingDrawingSync(forceImmediate: Bool) {
            guard hasPendingDrawingSync, let canvas = canvasView else { return }
            if !forceImmediate && canvas.isStrokeInProgress {
                scheduleCoalescedDrawingSync()
                return
            }
            pendingDrawingSyncWorkItem?.cancel()
            pendingDrawingSyncWorkItem = nil
            hasPendingDrawingSync = false

            var updated = canvas.drawing
            updated = refineNewlyAddedStrokesIfNeeded(in: updated, on: canvas)
            lastCommittedDrawing = updated
            lastKnownStrokeCount = updated.strokes.count
            canvas.historyUndoManager.recordSnapshot(updated)
            if !updated.bounds.isNull {
                ensureHeightCovers(strokeMaxY: updated.bounds.maxY)
            }
            publishUndoState(for: canvas)
            parent.overlayDrawing = updated
            parent.onOverlayChanged(updated)
        }

        @MainActor
        private func refineNewlyAddedStrokesIfNeeded(
            in drawing: PKDrawing,
            on canvas: GoodNotesPKCanvasView
        ) -> PKDrawing {
            let currentCount = drawing.strokes.count
            guard currentCount > lastKnownStrokeCount,
                  !parent.controller.showSystemToolPicker,
                  let preset = parent.controller.activePreset,
                  StrokeRefinementEngine.needsRefinement(
                    pressureSensitivity: preset.pressureSensitivity,
                    stabilization: preset.strokeStabilization
                  ) else {
                return drawing
            }
            var strokes = drawing.strokes
            let startIdx = max(0, lastKnownStrokeCount)
            var changed = false
            for idx in startIdx..<strokes.count {
                let refined = StrokeRefinementEngine.refineStroke(
                    strokes[idx],
                    pressureSensitivity: preset.pressureSensitivity,
                    stabilization: preset.strokeStabilization
                )
                strokes[idx] = refined
                changed = true
            }
            guard changed else { return drawing }
            let nextDrawing = PKDrawing(strokes: strokes)
            suppressDelegate = true
            canvas.drawing = nextDrawing
            suppressDelegate = false
            return nextDrawing
        }

        private func scheduleCoalescedDrawingSync() {
            pendingDrawingSyncWorkItem?.cancel()
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    self?.flushPendingDrawingSync(forceImmediate: false)
                }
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
            dismissFloatingPanelIfOpen()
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

        @MainActor
        func syncToolPicker(visible: Bool, for canvas: PKCanvasView) {
            if visible {
                PencilToolPickerManager.shared.attach(canvas: canvas, controller: parent.controller)
            } else {
                PencilToolPickerManager.shared.detach(
                    canvas: canvas,
                    restoreTool: parent.controller.currentPKTool(isDarkPaper: lastEffectiveDarkScan)
                )
            }
        }

        // MARK: Subview Builders

        private func makeImageCard(image: UIImage, frame: CGRect) -> UIView {
            let darkEyeCare = lastEffectiveDarkScan
            let displayImage = ScanEyeCareFilter.shared.processedImage(from: image, enabled: darkEyeCare)
            let cardBg: UIColor = darkEyeCare ? ScanEyeCareFilter.darkPaperUIColor : .white

            let wrapper = UIView(frame: frame)
            wrapper.backgroundColor = cardBg
            wrapper.layer.cornerRadius = 14
            wrapper.layer.shadowColor = UIColor.black.cgColor
            wrapper.layer.shadowOpacity = darkEyeCare ? 0.24 : 0.07
            wrapper.layer.shadowRadius = 8
            wrapper.layer.shadowOffset = CGSize(width: 0, height: 2)

            let iv = UIImageView(image: displayImage)
            iv.frame = wrapper.bounds
            iv.contentMode = .scaleAspectFit
            iv.backgroundColor = cardBg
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
    var isActiveSurface: Bool = true
    var bottomContentInset: CGFloat = 128
    var onDrawingChanged: (PKDrawing) -> Void
    var onCanvasReady: (PKCanvasView) -> Void
    private let observedToolRevision: Int
    private let observedAllowFingerDrawing: Bool
    private let observedIsZoomLocked: Bool
    private let observedPaperStyle: ScratchpadPaperStyle
    private let observedShowSystemToolPicker: Bool
    private let observedActiveShapeMode: ShapeToolKind?

    init(
        drawing: Binding<PKDrawing>,
        drawingRevision: Int,
        controller: PencilToolController,
        isDarkPaper: Bool,
        isActiveSurface: Bool = true,
        bottomContentInset: CGFloat = 128,
        onDrawingChanged: @escaping (PKDrawing) -> Void,
        onCanvasReady: @escaping (PKCanvasView) -> Void
    ) {
        self._drawing = drawing
        self.drawingRevision = drawingRevision
        self.controller = controller
        self.isDarkPaper = isDarkPaper
        self.isActiveSurface = isActiveSurface
        self.bottomContentInset = bottomContentInset
        self.onDrawingChanged = onDrawingChanged
        self.onCanvasReady = onCanvasReady
        self.observedToolRevision = controller.toolRevision
        self.observedAllowFingerDrawing = controller.allowFingerDrawing
        self.observedIsZoomLocked = controller.isZoomLocked
        self.observedPaperStyle = controller.paperStyle
        self.observedShowSystemToolPicker = controller.showSystemToolPicker
        self.observedActiveShapeMode = controller.activeShapeMode
    }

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
        canvas.overrideUserInterfaceStyle = isDarkPaper ? .dark : .light
        canvas.minimumZoomScale = 0.2
        canvas.maximumZoomScale = 4.0
        canvas.zoomScale = 1.0
        canvas.expectedCanonicalSize = pageRect.size
        canvas.contentSize = pageRect.size
        canvas.drawing = drawing
        canvas.historyUndoManager.resetHistory(to: drawing)
        canvas.activeShapeMode = controller.activeShapeMode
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
        coord.lastCommittedDrawing = drawing
        coord.wireHistoryUndoManager(for: canvas)

        canvas.onViewportSizeChanged = { [weak coord] newSize in
            coord?.handleViewportResize(newSize)
        }
        canvas.onTransformOrScrollTick = { [weak coord] in
            coord?.syncBackgroundTransform(animated: false)
        }
        canvas.onAnyTouchBegan = { [weak coord] in
            coord?.dismissFloatingPanelIfOpen()
        }
        canvas.onHoverUpdate = { [weak coord] point, zOffset in
            coord?.handleHoverRingUpdate(pointInCanvas: point, zOffset: zOffset)
        }
        canvas.onGestureUndo = { [weak coord] in
            coord?.performGestureUndo()
        }
        canvas.onGestureRedo = { [weak coord] in
            coord?.performGestureRedo()
        }
        canvas.shapeStyleProvider = { [weak coord] in
            guard let coord else { return (PKInk(.pen, color: .black), .black, 2.0, 1.0) }
            let visual = coord.parent.controller.currentInkVisualStyle(isEffectiveDark: coord.parent.isDarkPaper)
            let pk = coord.parent.controller.currentShapePKInk()
            return (pk.ink, visual.color, pk.width, pk.opacity)
        }
        canvas.onShapeGhostChanged = { [weak host] canonicalPath, color, width in
            host?.updateShapeGhost(canonicalPath: canonicalPath, color: color, canonicalLineWidth: width)
        }
        canvas.onCommitSnappedShape = { [weak coord] freehandPoints, shape, strokes in
            coord?.commitSnappedShape(freehandPoints: freehandPoints, shape: shape, strokes: strokes)
        }

        if controller.showSystemToolPicker {
            coord.lastToolPickerAttached = true
            coord.syncToolPicker(visible: true, for: canvas)
        }

        coord.registerLiveControllerSync()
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
            canvas.overrideUserInterfaceStyle = isDarkPaper ? .dark : .light
            host.backgroundColor = isDarkPaper ? UIColor(white: 0.08, alpha: 1) : UIColor.systemGroupedBackground
        }

        if coord.lastPaperStyle != controller.paperStyle {
            coord.lastPaperStyle = controller.paperStyle
            paper.paperStyle = controller.paperStyle
        }

        coord.syncLiveControllerState(forceToolRefresh: darkChanged)

        if coord.lastDrawingRevision != drawingRevision {
            coord.cancelPendingDrawingSync()
            coord.lastDrawingRevision = drawingRevision
            coord.suppressDelegate = true
            canvas.drawing = drawing
            coord.lastCommittedDrawing = drawing
            coord.resetStrokeCountTracking(canvas.drawing.strokes.count)
            coord.suppressDelegate = false
            canvas.historyUndoManager.resetHistory(to: drawing)
            coord.publishUndoState(for: canvas)
            let needed = max(Coordinator.basePageHeight, drawing.bounds.isNull ? 0 : drawing.bounds.maxY + 700)
            coord.resizePageHeight(needed, preserveScrollPosition: false)
            if canvas.bounds.width > 20 {
                canvas.setContentOffset(CGPoint(x: -canvas.contentInset.left, y: -canvas.contentInset.top), animated: false)
                coord.syncBackgroundTransform(animated: false)
            }
        }
    }

    static func dismantleUIView(_ uiView: GoodNotesCanvasHostView, coordinator: Coordinator) {
        coordinator.unregisterLiveControllerSync()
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
        private var controllerSyncToken: UUID?
        private var controllerReactivationToken: UUID?
        private var feelSettingsToken: UUID?
        private var lastKnownStrokeCount: Int = 0
        private var isApplyingHorizontalClamp: Bool = false
        var lastCommittedDrawing: PKDrawing = PKDrawing()

        init(parent: GoodNotesScratchpadCanvasRepresentable) {
            self.parent = parent
        }

        @MainActor
        func registerLiveControllerSync() {
            unregisterLiveControllerSync()
            if let canvas = canvasView {
                lastKnownStrokeCount = canvas.drawing.strokes.count
                applyFeelConfig(CanvasFeelSettingsStore.shared.config)
            }
            controllerSyncToken = parent.controller.addCanvasSyncListener { [weak self] in
                self?.syncLiveControllerState(forceToolRefresh: false)
            }
            controllerReactivationToken = parent.controller.addCanvasReactivationListener { [weak self] in
                guard let self, let canvas = self.canvasView else { return }
                self.lastToolRevision = self.parent.controller.toolRevision
                canvas.reactivateDrawingAfterPopover(
                    shouldEnableDrawing: true,
                    tool: self.parent.controller.currentPKTool(isDarkPaper: self.parent.isDarkPaper),
                    isActiveSurface: self.parent.isActiveSurface
                )
            }
            feelSettingsToken = CanvasFeelSettingsStore.shared.addListener { [weak self] newConfig in
                self?.applyFeelConfig(newConfig)
            }
        }

        @MainActor
        func applyFeelConfig(_ config: CanvasFeelConfig) {
            guard let canvas = canvasView else { return }
            canvas.applyFeelConfig(config)
            if currentFitScale > 0 && hasAppliedInitialFit {
                canvas.minimumZoomScale = max(0.15, currentFitScale * config.minZoomMultiplier)
                canvas.maximumZoomScale = max(currentFitScale * config.maxZoomMultiplier, 3.0)
                if canvas.bounds.width > 20 {
                    updateInsetsAndCentering(viewportSize: canvas.bounds.size)
                }
            }
        }

        @MainActor
        func wireHistoryUndoManager(for canvas: GoodNotesPKCanvasView) {
            canvas.historyUndoManager.onBeforeUndo = { [weak self] in
                MainActor.assumeIsolated {
                    self?.flushPendingDrawingSync(forceImmediate: true)
                }
            }
            canvas.historyUndoManager.onApplySnapshot = { [weak self, weak canvas] snapshot in
                MainActor.assumeIsolated {
                    guard let self, let canvas else { return }
                    self.cancelPendingDrawingSync()
                    self.suppressDelegate = true
                    canvas.drawing = snapshot
                    self.lastCommittedDrawing = snapshot
                    self.lastKnownStrokeCount = snapshot.strokes.count
                    self.suppressDelegate = false
                    self.parent.drawing = snapshot
                    self.parent.onDrawingChanged(snapshot)
                }
            }
            canvas.historyUndoManager.onUndoStateChanged = { [weak self] canUndo, canRedo in
                MainActor.assumeIsolated {
                    self?.parent.controller.updateUndoState(canvasID: "scratchpad", canUndo: canUndo, canRedo: canRedo)
                }
            }
            canvas.onPerformUndoableClear = { [weak self, weak canvas] in
                MainActor.assumeIsolated {
                    guard let self, let canvas else { return }
                    self.flushPendingDrawingSync(forceImmediate: true)
                    guard !canvas.drawing.strokes.isEmpty else { return }
                    let empty = PKDrawing()
                    self.suppressDelegate = true
                    canvas.drawing = empty
                    self.lastCommittedDrawing = empty
                    self.lastKnownStrokeCount = 0
                    self.suppressDelegate = false
                    canvas.historyUndoManager.recordSnapshot(empty)
                    self.parent.drawing = empty
                    self.parent.onDrawingChanged(empty)
                    self.parent.controller.emitShapeFeedback("已清空草稿页（可撤销）")
                }
            }
            publishUndoState(for: canvas)
        }

        @MainActor
        func publishUndoState(for canvas: PKCanvasView) {
            parent.controller.updateUndoState(
                canvasID: "scratchpad",
                canUndo: canvas.undoManager?.canUndo ?? false,
                canRedo: canvas.undoManager?.canRedo ?? false
            )
        }

        @MainActor
        func handleHoverRingUpdate(pointInCanvas: CGPoint?, zOffset: CGFloat) {
            guard let host = hostView else { return }
            guard let pointInCanvas else {
                host.updateHoverRing(pointInCanvas: nil, zOffset: 1.0, canonicalDiameter: 8, color: .clear, isEraser: false)
                return
            }
            let controller = parent.controller
            switch controller.activeTool {
            case .bitmapEraser:
                host.updateHoverRing(pointInCanvas: pointInCanvas, zOffset: zOffset, canonicalDiameter: CGFloat(controller.bitmapEraserWidth), color: .systemPink, isEraser: true)
            case .vectorEraser:
                host.updateHoverRing(pointInCanvas: pointInCanvas, zOffset: zOffset, canonicalDiameter: 16.0, color: .systemPink, isEraser: true)
            case .lasso:
                host.updateHoverRing(pointInCanvas: pointInCanvas, zOffset: zOffset, canonicalDiameter: 14.0, color: .systemIndigo, isEraser: true)
            case .preset:
                let style = controller.currentInkVisualStyle(isEffectiveDark: parent.isDarkPaper)
                host.updateHoverRing(
                    pointInCanvas: pointInCanvas,
                    zOffset: zOffset,
                    canonicalDiameter: max(4.0, style.width),
                    color: controller.activeShapeMode != nil ? .systemTeal : style.color,
                    isEraser: false
                )
            }
        }

        @MainActor
        func performGestureUndo() {
            guard let canvas = canvasView, canvas.undoManager?.canUndo == true else { return }
            canvas.undoManager?.undo()
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            publishUndoState(for: canvas)
            parent.controller.emitShapeFeedback("撤销")
        }

        @MainActor
        func performGestureRedo() {
            guard let canvas = canvasView, canvas.undoManager?.canRedo == true else { return }
            canvas.undoManager?.redo()
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            publishUndoState(for: canvas)
            parent.controller.emitShapeFeedback("重做")
        }

        @MainActor
        func commitSnappedShape(freehandPoints: [CGPoint]?, shape: RecognizedShape, strokes: [PKStroke]) {
            guard let canvas = canvasView, !strokes.isEmpty else { return }
            cancelPendingDrawingSync()
            var baseDrawing = canvas.drawing
            var freehandStroke: PKStroke? = nil
            if baseDrawing.strokes.count > lastKnownStrokeCount {
                freehandStroke = baseDrawing.strokes.last
                baseDrawing = PKDrawing(strokes: Array(baseDrawing.strokes.dropLast()))
                canvas.historyUndoManager.recordSnapshot(baseDrawing)
            } else if let pts = freehandPoints, pts.count >= 2 {
                let pkStyle = parent.controller.currentShapePKInk()
                let size = CGSize(width: pkStyle.width, height: pkStyle.width)
                let ctrl = pts.enumerated().map { idx, pt in
                    PKStrokePoint(location: pt, timeOffset: TimeInterval(idx) * 0.008, size: size, opacity: pkStyle.opacity, force: 1.0, azimuth: 0, altitude: .pi / 2.0)
                }
                freehandStroke = PKStroke(ink: pkStyle.ink, path: PKStrokePath(controlPoints: ctrl, creationDate: Date()), transform: .identity, mask: nil)
            }
            let snappedDrawing = PKDrawing(strokes: baseDrawing.strokes + strokes)
            suppressDelegate = true
            canvas.drawing = snappedDrawing
            lastCommittedDrawing = snappedDrawing
            lastKnownStrokeCount = snappedDrawing.strokes.count
            suppressDelegate = false
            if let rawStroke = freehandStroke {
                let freehandDrawing = PKDrawing(strokes: baseDrawing.strokes + [rawStroke])
                canvas.historyUndoManager.recordTwoStepShape(freehand: freehandDrawing, snapped: snappedDrawing)
            } else {
                canvas.historyUndoManager.recordSnapshot(snappedDrawing)
            }
            if !snappedDrawing.bounds.isNull, snappedDrawing.bounds.maxY > currentPageHeight - 600 {
                resizePageHeight(max(currentPageHeight + 900, snappedDrawing.bounds.maxY + 800), preserveScrollPosition: true)
            }
            parent.drawing = snappedDrawing
            parent.onDrawingChanged(snappedDrawing)
            parent.controller.emitShapeFeedback("已规整：\(shape.displayName)")
        }

        @MainActor
        func unregisterLiveControllerSync() {
            if let token = controllerSyncToken {
                parent.controller.removeCanvasSyncListener(token)
                controllerSyncToken = nil
            }
            if let token = controllerReactivationToken {
                parent.controller.removeCanvasReactivationListener(token)
                controllerReactivationToken = nil
            }
            if let token = feelSettingsToken {
                CanvasFeelSettingsStore.shared.removeListener(token)
                feelSettingsToken = nil
            }
        }

        @MainActor
        func syncLiveControllerState(forceToolRefresh: Bool) {
            guard let canvas = canvasView else { return }
            let controller = parent.controller

            if lastAllowFinger != controller.allowFingerDrawing {
                lastAllowFinger = controller.allowFingerDrawing
                canvas.updateFingerPolicy(allowFingerDrawing: controller.allowFingerDrawing)
            }

            if lastZoomLocked != controller.isZoomLocked {
                lastZoomLocked = controller.isZoomLocked
                canvas.setZoomLocked(controller.isZoomLocked)
            }

            if canvas.activeShapeMode != controller.activeShapeMode {
                canvas.activeShapeMode = controller.activeShapeMode
            }

            if !controller.showSystemToolPicker && (lastToolRevision != controller.toolRevision || forceToolRefresh) {
                lastToolRevision = controller.toolRevision
                canvas.applyTool(controller.currentPKTool(isDarkPaper: parent.isDarkPaper))
            }

            if lastToolPickerAttached != controller.showSystemToolPicker {
                lastToolPickerAttached = controller.showSystemToolPicker
                syncToolPicker(visible: controller.showSystemToolPicker, for: canvas)
            }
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
            let minZoomMult = max(0.3, min(1.0, canvas.feelConfig.minZoomMultiplier))
            let maxZoomMult = canvas.feelConfig.maxZoomMultiplier

            if !hasAppliedInitialFit {
                hasAppliedInitialFit = true
                currentFitScale = newFitScale
                canvas.minimumZoomScale = max(0.15, newFitScale * minZoomMult)
                canvas.maximumZoomScale = max(newFitScale * maxZoomMult, 3.0)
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
            canvas.minimumZoomScale = max(0.15, newFitScale * minZoomMult)
            canvas.maximumZoomScale = max(newFitScale * maxZoomMult, 3.0)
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
            switch canvas.feelConfig.scrollDirectionMode {
            case .freeBoth:
                canvas.alwaysBounceHorizontal = true
            case .verticalOnly:
                canvas.alwaysBounceHorizontal = false
            case .autoHorizontalOnZoom:
                canvas.alwaysBounceHorizontal = scaledWidth > viewportSize.width - 4
            }
        }

        private func enforceScrollDirectionLockIfNeeded(_ scrollView: UIScrollView) {
            guard !isApplyingHorizontalClamp,
                  let canvas = canvasView,
                  !canvas.isZooming,
                  !canvas.isZoomBouncing else { return }
            let mode = canvas.feelConfig.scrollDirectionMode
            let scaledWidth = Self.pageWidth * canvas.zoomScale
            let lockHorizontal: Bool = {
                switch mode {
                case .freeBoth: return false
                case .verticalOnly: return true
                case .autoHorizontalOnZoom: return scaledWidth <= canvas.bounds.width + 2.0
                }
            }()
            if lockHorizontal {
                let targetX = -canvas.contentInset.left
                if abs(canvas.contentOffset.x - targetX) > 0.5 {
                    isApplyingHorizontalClamp = true
                    canvas.contentOffset = CGPoint(x: targetX, y: canvas.contentOffset.y)
                    isApplyingHorizontalClamp = false
                }
            }
        }

        func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
            syncBackgroundTransform(animated: false)
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            enforceScrollDirectionLockIfNeeded(scrollView)
            syncBackgroundTransform(animated: false)
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            syncBackgroundTransform(animated: false)
        }

        func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            updateInsetsAndCentering(viewportSize: scrollView.bounds.size)
            let minX = -scrollView.contentInset.left
            let maxX = max(minX, scrollView.contentSize.width - scrollView.bounds.width + scrollView.contentInset.right)
            let clampedX = min(maxX, max(minX, scrollView.contentOffset.x))
            if abs(clampedX - scrollView.contentOffset.x) > 0.5 {
                scrollView.contentOffset = CGPoint(x: clampedX, y: scrollView.contentOffset.y)
            }
            syncBackgroundTransform(animated: false)
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            let bottomVisibleY = scrollView.contentOffset.y + scrollView.bounds.height - scrollView.contentInset.bottom
            if bottomVisibleY > scrollView.contentSize.height + 44 {
                resizePageHeight(currentPageHeight + 900, preserveScrollPosition: true)
            }
        }

        func resetStrokeCountTracking(_ count: Int) {
            lastKnownStrokeCount = count
        }

        func cancelPendingDrawingSync() {
            pendingDrawingSyncWorkItem?.cancel()
            pendingDrawingSyncWorkItem = nil
            hasPendingDrawingSync = false
        }

        @MainActor
        func flushPendingDrawingSync(forceImmediate: Bool) {
            guard hasPendingDrawingSync, let canvas = canvasView else { return }
            if !forceImmediate && canvas.isStrokeInProgress {
                scheduleCoalescedDrawingSync()
                return
            }
            pendingDrawingSyncWorkItem?.cancel()
            pendingDrawingSyncWorkItem = nil
            hasPendingDrawingSync = false

            var updated = canvas.drawing
            let currentCount = updated.strokes.count
            if currentCount > lastKnownStrokeCount,
               !parent.controller.showSystemToolPicker,
               let preset = parent.controller.activePreset,
               StrokeRefinementEngine.needsRefinement(
                pressureSensitivity: preset.pressureSensitivity,
                stabilization: preset.strokeStabilization
               ) {
                var strokes = updated.strokes
                for idx in max(0, lastKnownStrokeCount)..<strokes.count {
                    strokes[idx] = StrokeRefinementEngine.refineStroke(
                        strokes[idx],
                        pressureSensitivity: preset.pressureSensitivity,
                        stabilization: preset.strokeStabilization
                    )
                }
                updated = PKDrawing(strokes: strokes)
                suppressDelegate = true
                canvas.drawing = updated
                suppressDelegate = false
            }
            lastCommittedDrawing = updated
            lastKnownStrokeCount = updated.strokes.count
            canvas.historyUndoManager.recordSnapshot(updated)
            publishUndoState(for: canvas)
            if !updated.bounds.isNull, updated.bounds.maxY > currentPageHeight - 600 {
                resizePageHeight(max(currentPageHeight + 900, updated.bounds.maxY + 800), preserveScrollPosition: true)
            }
            parent.drawing = updated
            parent.onDrawingChanged(updated)
        }

        private func scheduleCoalescedDrawingSync() {
            pendingDrawingSyncWorkItem?.cancel()
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    self?.flushPendingDrawingSync(forceImmediate: false)
                }
            }
            pendingDrawingSyncWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: work)
        }

        func dismissFloatingPanelIfOpen() {
            let controller = parent.controller
            Task { @MainActor in
                if controller.activeFloatingPanel != nil {
                    controller.dismissFloatingPanel(reactivateCanvas: false)
                }
            }
        }

        func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
            pendingDrawingSyncWorkItem?.cancel()
            pendingDrawingSyncWorkItem = nil
            (canvasView as? GoodNotesPKCanvasView)?.handleStrokeDidBegin()
            dismissFloatingPanelIfOpen()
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

        @MainActor
        func syncToolPicker(visible: Bool, for canvas: PKCanvasView) {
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
                    isActiveSurface: showInlineToolbar || controller.activeCanvasID == "scratchpad",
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
                    VStack(spacing: 0) {
                        PencilFloatingPanelOverlay(controller: controller, bottomPadding: 8)
                        StudyPencilToolbar(
                            controller: controller,
                            canUndo: controller.activeCanUndo,
                            canRedo: controller.activeCanRedo,
                            onUndo: { canvasRef?.undoManager?.undo() },
                            onRedo: { canvasRef?.undoManager?.redo() },
                            onClear: { clearCurrentPage() },
                            showPaperPicker: true
                        )
                    }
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
        if let canvas = canvasRef {
            canvas.clearDrawingUndoably()
        } else {
            drawing = PKDrawing()
            drawingRevision += 1
            scheduleSave(drawing: drawing)
        }
    }

    private func loadDraftState() async {
        saveTask?.cancel()
        saveTask = nil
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
        saveTask?.cancel()
        saveTask = nil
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
        saveTask?.cancel()
        saveTask = nil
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
