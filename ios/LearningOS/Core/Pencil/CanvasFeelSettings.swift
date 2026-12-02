import Foundation
import Observation
import PencilKit
import UIKit

// MARK: - Canvas Feel & Palm Rejection Settings

public enum CanvasScrollDirectionMode: String, CaseIterable, Codable, Identifiable {
    case freeBoth
    case verticalOnly
    case autoHorizontalOnZoom

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .freeBoth: return "自由双向"
        case .verticalOnly: return "仅纵向滑动"
        case .autoHorizontalOnZoom: return "放大后解锁横向"
        }
    }

    public var subtitle: String {
        switch self {
        case .freeBoth: return "任意缩放比例下都可自由上下左右拖动"
        case .verticalOnly: return "始终锁定水平方向，仅允许上下翻页滑动"
        case .autoHorizontalOnZoom: return "100% 页宽时防左右晃动，双指放大后自动解锁横向拖动"
        }
    }
}

public enum CanvasFeelPresetKind: String, CaseIterable, Codable, Identifiable {
    case responsiveBalanced
    case nativeFree
    case strictPalmGuard

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .responsiveBalanced: return "跟手均衡（推荐）"
        case .nativeFree: return "自由顺滑"
        case .strictPalmGuard: return "严防误触"
        }
    }

    public var summary: String {
        switch self {
        case .responsiveBalanced: return "双指缩放即刻跟手，中等滑动阻尼，拦截明显掌触"
        case .nativeFree: return "接近系统原生丝滑惯性与自由双向，极低防误触干预"
        case .strictPalmGuard: return "紧致阻尼 + 启用近距离悬停防误触与掌面严格过滤"
        }
    }
}

public struct CanvasFeelConfig: Codable, Equatable, Hashable {
    /// Scroll deceleration rate (0.980 tight stop ... 0.998 native slippery inertia).
    public var scrollDecelerationRate: Double
    /// Permitted scroll axes.
    public var scrollDirectionMode: CanvasScrollDirectionMode
    /// Vertical rubber-band bounce at top/bottom edges.
    public var verticalBounceEnabled: Bool
    /// Minimum zoom multiplier relative to fit-to-width (0.40 ... 1.00).
    public var minimumZoomPercent: Double
    /// Maximum zoom multiplier relative to fit-to-width (200 ... 500).
    public var maximumZoomPercent: Double

    /// Immediately cancel an in-flight palm pan/pinch when Apple Pencil touches the glass.
    public var cancelGestureOnPencilDown: Bool
    /// Cooldown (seconds) after lifting Apple Pencil before 2-finger pinch is allowed (0.00 ... 0.60).
    public var postPencilPinchCooldown: Double
    /// Major-radius threshold (pt) above which a touch is treated as palm for 1-finger pan (0 = disabled).
    public var panPalmRadiusThreshold: Double
    /// Major-radius threshold (pt) above which a touch is treated as palm for 2-finger pinch (0 = disabled).
    public var pinchPalmRadiusThreshold: Double
    /// Minimum starting distance (pt) between 2 fingers for pinch-zoom (0 = disabled / instant response).
    public var minimumPinchStartSpan: Double
    /// Enable Apple Pencil hover guard against accidental pinch-zoom.
    public var hoverPalmGuardEnabled: Bool
    /// Normalized hover height threshold (`UIHoverGestureRecognizer.zOffset`, 0.0 touching ... 1.0 max hover height).
    /// Hover guard activates only when `zOffset <= hoverZOffsetThreshold`.
    public var hoverZOffsetThreshold: Double

    /// Default pressure sensitivity for new/reset presets (0.0 uniform ... 0.5 native ... 1.0 expressive).
    public var defaultPressureSensitivity: Double
    /// Default GoodNotes-style stroke stabilization (0.0 raw ... 1.0 maximum smoothing).
    public var defaultStrokeStabilization: Double

    /// Hold Apple Pencil still at stroke end (~0.38s) to snap into clean vector geometric shapes.
    public var holdToShapeEnabled: Bool
    /// Snap straight lines & arrows to 15°/45°/90° increments.
    public var shapeAngleSnapEnabled: Bool
    /// Snap geometric endpoints/corners to the 28pt paper grid.
    public var shapeGridSnapEnabled: Bool
    /// Show a live scaled brush/eraser ring while Apple Pencil hovers over the canvas.
    public var hoverPreviewRingEnabled: Bool
    /// Enable palm-gated 2-finger tap Undo and 3-finger tap Redo gestures.
    public var multiFingerTapUndoEnabled: Bool

    public init(
        scrollDecelerationRate: Double = 0.990,
        scrollDirectionMode: CanvasScrollDirectionMode = .autoHorizontalOnZoom,
        verticalBounceEnabled: Bool = true,
        minimumZoomPercent: Double = 40.0,
        maximumZoomPercent: Double = 400.0,
        cancelGestureOnPencilDown: Bool = true,
        postPencilPinchCooldown: Double = 0.14,
        panPalmRadiusThreshold: Double = 68.0,
        pinchPalmRadiusThreshold: Double = 64.0,
        minimumPinchStartSpan: Double = 0.0,
        hoverPalmGuardEnabled: Bool = false,
        hoverZOffsetThreshold: Double = 0.35,
        defaultPressureSensitivity: Double = 0.50,
        defaultStrokeStabilization: Double = 0.0,
        holdToShapeEnabled: Bool = true,
        shapeAngleSnapEnabled: Bool = true,
        shapeGridSnapEnabled: Bool = false,
        hoverPreviewRingEnabled: Bool = true,
        multiFingerTapUndoEnabled: Bool = true
    ) {
        self.scrollDecelerationRate = min(0.998, max(0.980, scrollDecelerationRate))
        self.scrollDirectionMode = scrollDirectionMode
        self.verticalBounceEnabled = verticalBounceEnabled
        self.minimumZoomPercent = min(100.0, max(40.0, minimumZoomPercent))
        self.maximumZoomPercent = min(500.0, max(200.0, maximumZoomPercent))
        self.cancelGestureOnPencilDown = cancelGestureOnPencilDown
        self.postPencilPinchCooldown = min(0.60, max(0.0, postPencilPinchCooldown))
        self.panPalmRadiusThreshold = panPalmRadiusThreshold <= 0 ? 0 : min(95.0, max(30.0, panPalmRadiusThreshold))
        self.pinchPalmRadiusThreshold = pinchPalmRadiusThreshold <= 0 ? 0 : min(95.0, max(30.0, pinchPalmRadiusThreshold))
        self.minimumPinchStartSpan = min(80.0, max(0.0, minimumPinchStartSpan))
        self.hoverPalmGuardEnabled = hoverPalmGuardEnabled
        self.hoverZOffsetThreshold = min(1.0, max(0.05, hoverZOffsetThreshold))
        self.defaultPressureSensitivity = min(1.0, max(0.0, defaultPressureSensitivity))
        self.defaultStrokeStabilization = min(1.0, max(0.0, defaultStrokeStabilization))
        self.holdToShapeEnabled = holdToShapeEnabled
        self.shapeAngleSnapEnabled = shapeAngleSnapEnabled
        self.shapeGridSnapEnabled = shapeGridSnapEnabled
        self.hoverPreviewRingEnabled = hoverPreviewRingEnabled
        self.multiFingerTapUndoEnabled = multiFingerTapUndoEnabled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            scrollDecelerationRate: try c.decodeIfPresent(Double.self, forKey: .scrollDecelerationRate) ?? 0.990,
            scrollDirectionMode: try c.decodeIfPresent(CanvasScrollDirectionMode.self, forKey: .scrollDirectionMode) ?? .autoHorizontalOnZoom,
            verticalBounceEnabled: try c.decodeIfPresent(Bool.self, forKey: .verticalBounceEnabled) ?? true,
            minimumZoomPercent: try c.decodeIfPresent(Double.self, forKey: .minimumZoomPercent) ?? 40.0,
            maximumZoomPercent: try c.decodeIfPresent(Double.self, forKey: .maximumZoomPercent) ?? 400.0,
            cancelGestureOnPencilDown: try c.decodeIfPresent(Bool.self, forKey: .cancelGestureOnPencilDown) ?? true,
            postPencilPinchCooldown: try c.decodeIfPresent(Double.self, forKey: .postPencilPinchCooldown) ?? 0.14,
            panPalmRadiusThreshold: try c.decodeIfPresent(Double.self, forKey: .panPalmRadiusThreshold) ?? 68.0,
            pinchPalmRadiusThreshold: try c.decodeIfPresent(Double.self, forKey: .pinchPalmRadiusThreshold) ?? 64.0,
            minimumPinchStartSpan: try c.decodeIfPresent(Double.self, forKey: .minimumPinchStartSpan) ?? 0.0,
            hoverPalmGuardEnabled: try c.decodeIfPresent(Bool.self, forKey: .hoverPalmGuardEnabled) ?? false,
            hoverZOffsetThreshold: try c.decodeIfPresent(Double.self, forKey: .hoverZOffsetThreshold) ?? 0.35,
            defaultPressureSensitivity: try c.decodeIfPresent(Double.self, forKey: .defaultPressureSensitivity) ?? 0.50,
            defaultStrokeStabilization: try c.decodeIfPresent(Double.self, forKey: .defaultStrokeStabilization) ?? 0.0,
            holdToShapeEnabled: try c.decodeIfPresent(Bool.self, forKey: .holdToShapeEnabled) ?? true,
            shapeAngleSnapEnabled: try c.decodeIfPresent(Bool.self, forKey: .shapeAngleSnapEnabled) ?? true,
            shapeGridSnapEnabled: try c.decodeIfPresent(Bool.self, forKey: .shapeGridSnapEnabled) ?? false,
            hoverPreviewRingEnabled: try c.decodeIfPresent(Bool.self, forKey: .hoverPreviewRingEnabled) ?? true,
            multiFingerTapUndoEnabled: try c.decodeIfPresent(Bool.self, forKey: .multiFingerTapUndoEnabled) ?? true
        )
    }

    public var shapeRecognitionConfig: ShapeRecognitionConfig {
        ShapeRecognitionConfig(
            holdToShapeEnabled: holdToShapeEnabled,
            holdDurationSeconds: 0.38,
            angleSnapEnabled: shapeAngleSnapEnabled,
            gridSnapEnabled: shapeGridSnapEnabled,
            gridSpacing: 28.0
        )
    }

    public static func preset(_ kind: CanvasFeelPresetKind) -> CanvasFeelConfig {
        switch kind {
        case .responsiveBalanced:
            return CanvasFeelConfig(
                scrollDecelerationRate: 0.990,
                scrollDirectionMode: .autoHorizontalOnZoom,
                verticalBounceEnabled: true,
                minimumZoomPercent: 40.0,
                maximumZoomPercent: 400.0,
                cancelGestureOnPencilDown: true,
                postPencilPinchCooldown: 0.14,
                panPalmRadiusThreshold: 68.0,
                pinchPalmRadiusThreshold: 64.0,
                minimumPinchStartSpan: 0.0,
                hoverPalmGuardEnabled: false,
                hoverZOffsetThreshold: 0.35,
                defaultPressureSensitivity: 0.50,
                defaultStrokeStabilization: 0.0
            )
        case .nativeFree:
            return CanvasFeelConfig(
                scrollDecelerationRate: 0.998,
                scrollDirectionMode: .freeBoth,
                verticalBounceEnabled: true,
                minimumZoomPercent: 40.0,
                maximumZoomPercent: 450.0,
                cancelGestureOnPencilDown: true,
                postPencilPinchCooldown: 0.06,
                panPalmRadiusThreshold: 78.0,
                pinchPalmRadiusThreshold: 75.0,
                minimumPinchStartSpan: 0.0,
                hoverPalmGuardEnabled: false,
                hoverZOffsetThreshold: 0.25,
                defaultPressureSensitivity: 0.50,
                defaultStrokeStabilization: 0.0
            )
        case .strictPalmGuard:
            return CanvasFeelConfig(
                scrollDecelerationRate: 0.990,
                scrollDirectionMode: .autoHorizontalOnZoom,
                verticalBounceEnabled: true,
                minimumZoomPercent: 50.0,
                maximumZoomPercent: 400.0,
                cancelGestureOnPencilDown: true,
                postPencilPinchCooldown: 0.35,
                panPalmRadiusThreshold: 62.0,
                pinchPalmRadiusThreshold: 52.0,
                minimumPinchStartSpan: 36.0,
                hoverPalmGuardEnabled: true,
                hoverZOffsetThreshold: 0.40,
                defaultPressureSensitivity: 0.50,
                defaultStrokeStabilization: 0.15
            )
        }
    }

    public var uiDecelerationRate: UIScrollView.DecelerationRate {
        UIScrollView.DecelerationRate(rawValue: CGFloat(scrollDecelerationRate))
    }

    public var minZoomMultiplier: CGFloat {
        CGFloat(minimumZoomPercent / 100.0)
    }

    public var maxZoomMultiplier: CGFloat {
        CGFloat(maximumZoomPercent / 100.0)
    }

    public func matchingPresetKind() -> CanvasFeelPresetKind? {
        for kind in CanvasFeelPresetKind.allCases {
            if self == Self.preset(kind) {
                return kind
            }
        }
        return nil
    }
}

@MainActor
@Observable
public final class CanvasFeelSettingsStore {
    public static let shared = CanvasFeelSettingsStore()
    private static let storageKey = "learningos.canvas.feel_config.v1"

    public var config: CanvasFeelConfig {
        didSet {
            if oldValue != config {
                save()
                notifyListeners()
            }
        }
    }

    private let defaults: UserDefaults
    @ObservationIgnored
    private var listeners: [UUID: @MainActor (CanvasFeelConfig) -> Void] = [:]

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode(CanvasFeelConfig.self, from: data) {
            self.config = decoded
        } else {
            self.config = .preset(.responsiveBalanced)
        }
    }

    public func applyPreset(_ kind: CanvasFeelPresetKind) {
        config = .preset(kind)
    }

    public func resetToDefault() {
        config = .preset(.responsiveBalanced)
    }

    @discardableResult
    public func addListener(_ listener: @escaping @MainActor (CanvasFeelConfig) -> Void) -> UUID {
        let token = UUID()
        listeners[token] = listener
        return token
    }

    public func removeListener(_ token: UUID) {
        listeners.removeValue(forKey: token)
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(config) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }

    private func notifyListeners() {
        let current = config
        for listener in listeners.values {
            listener(current)
        }
    }
}

// MARK: - GoodNotes-Style Pressure Sensitivity & Corner-Preserving Stroke Stabilization

/// Pure geometric post-stroke refinement engine operating on PencilKit `PKStroke` control points.
/// - `pressureSensitivity` (`0.0 ... 1.0`, `0.5` = native PencilKit):
///   - Below `0.5`: flattens force-driven width variance toward uniform ballpoint feel (`0.0` = completely uniform).
///   - Above `0.5`: amplifies dynamic pressure contrast for expressive penmanship.
/// - `stabilization` (`0.0 ... 1.0`, `0.0` = raw input):
///   - Applies corner-preserving weighted Laplacian smoothing to remove hand tremor while keeping
///     sharp math-symbol corners (`7`, `√`, `Σ`, `∠`, `>`) crisp and endpoints pinned.
public enum StrokeRefinementEngine {
    /// Returns true if refinement will meaningfully alter a stroke.
    public static func needsRefinement(pressureSensitivity: Double, stabilization: Double) -> Bool {
        abs(pressureSensitivity - 0.5) > 0.02 || stabilization > 0.02
    }

    public static func refineStroke(
        _ stroke: PKStroke,
        pressureSensitivity: Double,
        stabilization: Double
    ) -> PKStroke {
        guard needsRefinement(pressureSensitivity: pressureSensitivity, stabilization: stabilization) else {
            return stroke
        }

        let originalPoints = Array(stroke.path)
        guard originalPoints.count >= 3 else { return stroke }

        let pSens = min(1.0, max(0.0, pressureSensitivity))
        let stab = min(1.0, max(0.0, stabilization))

        // 1. Corner-preserving position smoothing (stabilization)
        var locations = originalPoints.map(\.location)
        if stab > 0.02 {
            let iterations = stab < 0.35 ? 1 : (stab < 0.72 ? 2 : 3)
            let alpha = CGFloat(min(0.46, stab * 0.46))
            // Keep sharp intentional macro corners (> ~60° turning angle over a 2-step window) intact
            // so math notation (`7`, `√`, `Σ`, `∠`) stays crisp while high-frequency tremor is damped cleanly.
            let cornerCosThreshold: CGFloat = 0.48
            for _ in 0..<iterations {
                var next = locations
                for i in 1..<(locations.count - 1) {
                    let prev = locations[i - 1]
                    let curr = locations[i]
                    let nxt = locations[i + 1]

                    let macroPrev = locations[max(0, i - 2)]
                    let macroNext = locations[min(locations.count - 1, i + 2)]
                    let v1 = CGVector(dx: curr.x - macroPrev.x, dy: curr.y - macroPrev.y)
                    let v2 = CGVector(dx: macroNext.x - curr.x, dy: macroNext.y - curr.y)
                    let len1 = hypot(v1.dx, v1.dy)
                    let len2 = hypot(v2.dx, v2.dy)
                    if len1 > 0.25 && len2 > 0.25 {
                        let dot = (v1.dx * v2.dx + v1.dy * v2.dy) / (len1 * len2)
                        if dot < cornerCosThreshold {
                            // Sharp intentional corner: skip smoothing to preserve crisp vertex!
                            continue
                        }
                    }

                    let avgX = (prev.x + nxt.x) * 0.5
                    let avgY = (prev.y + nxt.y) * 0.5
                    next[i] = CGPoint(
                        x: curr.x + (avgX - curr.x) * alpha,
                        y: curr.y + (avgY - curr.y) * alpha
                    )
                }
                locations = next
            }
        }

        // 2. Pressure sensitivity remapping (force & point size)
        let adjustPressure = abs(pSens - 0.5) > 0.02
        let avgForce: CGFloat = {
            let sum = originalPoints.reduce(CGFloat(0)) { $0 + $1.force }
            return max(0.1, sum / CGFloat(originalPoints.count))
        }()
        let avgWidth: CGFloat = {
            let sum = originalPoints.reduce(CGFloat(0)) { $0 + $1.size.width }
            return max(0.5, sum / CGFloat(originalPoints.count))
        }()
        let avgHeight: CGFloat = {
            let sum = originalPoints.reduce(CGFloat(0)) { $0 + $1.size.height }
            return max(0.5, sum / CGFloat(originalPoints.count))
        }()

        // Gain = 0.0 at pSens=0 (flat uniform), 1.0 at pSens=0.5 (native), 2.0 at pSens=1.0 (expressive).
        let pressureGain = CGFloat(pSens * 2.0)

        var refinedPoints: [PKStrokePoint] = []
        refinedPoints.reserveCapacity(originalPoints.count)

        for (i, pt) in originalPoints.enumerated() {
            var newForce = pt.force
            var newSize = pt.size
            if adjustPressure {
                let remappedForce = avgForce + (pt.force - avgForce) * pressureGain
                newForce = max(0.05, min(6.0, remappedForce))

                // Modulate point size proportionally around the stroke's mean size so pressure
                // sensitivity produces an unmistakable, smooth visual feel across all ink kinds.
                let baseW = avgWidth + (pt.size.width - avgWidth) * pressureGain
                let baseH = avgHeight + (pt.size.height - avgHeight) * pressureGain
                let forceRatio: CGFloat = {
                    guard pSens > 0.5 else { return 1.0 }
                    let extra = CGFloat((pSens - 0.5) * 0.9)
                    let normDelta = max(-0.5, min(0.8, (pt.force - avgForce) / max(0.4, avgForce)))
                    return max(0.55, min(1.75, 1.0 + normDelta * extra))
                }()
                let minDim = max(0.4, avgWidth * 0.35)
                let maxDim = max(avgWidth * 1.9, avgWidth + 8.0)
                newSize = CGSize(
                    width: max(minDim, min(maxDim, baseW * forceRatio)),
                    height: max(minDim, min(maxDim, baseH * forceRatio))
                )
            }

            let refined = PKStrokePoint(
                location: locations[i],
                timeOffset: pt.timeOffset,
                size: newSize,
                opacity: pt.opacity,
                force: newForce,
                azimuth: pt.azimuth,
                altitude: pt.altitude
            )
            refinedPoints.append(refined)
        }

        let newPath = PKStrokePath(controlPoints: refinedPoints, creationDate: stroke.path.creationDate)
        return PKStroke(ink: stroke.ink, path: newPath, transform: stroke.transform, mask: stroke.mask)
    }
}
