import CoreGraphics
import Foundation
import PencilKit
import UIKit

// MARK: - Smart Shape Tool & Recognition Types

/// Dedicated shape drawing modes available from `StudyPencilToolbar`, inheriting the active pen's color and width.
public enum ShapeToolKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case autoDetect
    case line
    case arrow
    case dashedLine
    case rightAngleWire
    case rectangle
    case ellipse
    case axes2D

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .autoDetect: return "智能识别"
        case .line: return "直线"
        case .arrow: return "箭头 / 冲激"
        case .dashedLine: return "虚线辅助"
        case .rightAngleWire: return "直角折线"
        case .rectangle: return "矩形框"
        case .ellipse: return "圆 / 椭圆"
        case .axes2D: return "二维坐标轴"
        }
    }

    public var shortTitle: String {
        switch self {
        case .autoDetect: return "智能"
        case .line: return "直线"
        case .arrow: return "箭头"
        case .dashedLine: return "虚线"
        case .rightAngleWire: return "导线"
        case .rectangle: return "矩形"
        case .ellipse: return "圆形"
        case .axes2D: return "坐标轴"
        }
    }

    public var systemImage: String {
        switch self {
        case .autoDetect: return "wand.and.stars"
        case .line: return "line.diagonal"
        case .arrow: return "arrow.up.right"
        case .dashedLine: return "line.3.horizontal.decrease"
        case .rightAngleWire: return "point.topleft.down.to.point.bottomright.curvepath"
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .axes2D: return "chart.xyaxis.line"
        }
    }
}

public enum RecognizedShape: Equatable, Sendable {
    case line(start: CGPoint, end: CGPoint)
    case arrow(start: CGPoint, end: CGPoint, doubleHeaded: Bool)
    case dashedLine(start: CGPoint, end: CGPoint)
    case rightAnglePolyline(points: [CGPoint])
    case triangle(vertices: [CGPoint])
    case rectangle(rect: CGRect, isSquare: Bool)
    case ellipse(center: CGPoint, rx: CGFloat, ry: CGFloat, rotation: CGFloat, isCircle: Bool)
    case axes2D(origin: CGPoint, xEnd: CGPoint, yEnd: CGPoint)

    public var displayName: String {
        switch self {
        case .line: return "直线"
        case .arrow(_, _, let doubleHeaded): return doubleHeaded ? "双向箭头" : "箭头"
        case .dashedLine: return "虚线"
        case .rightAnglePolyline: return "直角折线"
        case .triangle: return "三角形"
        case .rectangle(_, let isSquare): return isSquare ? "正方形" : "矩形"
        case .ellipse(_, _, _, _, let isCircle): return isCircle ? "正圆" : "椭圆"
        case .axes2D: return "二维坐标轴"
        }
    }
}

public struct ShapeRecognitionConfig: Codable, Equatable, Sendable {
    public var holdToShapeEnabled: Bool
    public var holdDurationSeconds: Double
    public var angleSnapEnabled: Bool
    public var gridSnapEnabled: Bool
    public var gridSpacing: CGFloat

    public init(
        holdToShapeEnabled: Bool = true,
        holdDurationSeconds: Double = 0.38,
        angleSnapEnabled: Bool = true,
        gridSnapEnabled: Bool = false,
        gridSpacing: CGFloat = 28.0
    ) {
        self.holdToShapeEnabled = holdToShapeEnabled
        self.holdDurationSeconds = min(0.80, max(0.20, holdDurationSeconds))
        self.angleSnapEnabled = angleSnapEnabled
        self.gridSnapEnabled = gridSnapEnabled
        self.gridSpacing = max(8.0, gridSpacing)
    }
}

// MARK: - Pure Geometric Shape Classifier & Native Vector PKStroke Builder

/// Recognizes hand-drawn mathematical & electronic-engineering geometry (lines, arrows/impulses,
/// right-angle circuit wires, triangles, rectangles, circles/ellipses, 2D coordinate axes)
/// and synthesizes crisp native `PKStroke` vector paths with sharp-corner B-spline locking.
public enum ShapeRecognitionEngine {

    // MARK: Public Classification

    public static func classify(
        points rawPoints: [CGPoint],
        config: ShapeRecognitionConfig = ShapeRecognitionConfig()
    ) -> RecognizedShape? {
        let cleaned = deduplicate(rawPoints, minDistance: 0.75)
        guard cleaned.count >= 4 else { return nil }

        let totalLength = pathLength(cleaned)
        guard totalLength >= 22.0 else { return nil }

        let resampled = resample(cleaned, spacing: max(2.5, min(5.0, totalLength / 48.0)))
        guard resampled.count >= 4,
              let first = resampled.first,
              let last = resampled.last else { return nil }

        let chord = distance(first, last)
        let box = boundingBox(of: resampled)
        let diag = hypot(box.width, box.height)
        guard diag >= 16.0 else { return nil }

        // 1. Check arrow (straight main shaft with a sharp reverse hook at the end, e.g. -> or Dirac delta)
        if let arrow = detectArrow(resampled: resampled, totalLength: totalLength, config: config) {
            return arrow
        }

        // 2. Straight line check
        let straightness = chord / max(0.001, totalLength)
        let maxDev = maxPerpendicularDistance(points: resampled, from: first, to: last)
        if straightness >= 0.94 && maxDev <= max(6.5, totalLength * 0.048) {
            let snapped = snapLineEndpoints(start: first, end: last, config: config)
            return .line(start: snapped.0, end: snapped.1)
        }

        // 3. Closed shapes (circle/ellipse, triangle, rectangle)
        let closureThreshold = max(28.0, min(diag * 0.32, totalLength * 0.20))
        if chord <= closureThreshold && totalLength >= 48.0 {
            if let closed = classifyClosedShape(resampled: resampled, box: box, diag: diag, config: config) {
                return closed
            }
        }

        // 4. Open orthogonal polylines & L-shaped 2D axes (very common in Math & 892 Signals/Circuits)
        let rdpEps = max(5.5, diag * 0.045)
        let simplified = rdpSimplify(resampled, epsilon: rdpEps)
        if simplified.count == 3 {
            let a = simplified[0]
            let corner = simplified[1]
            let b = simplified[2]
            let seg1 = distance(a, corner)
            let seg2 = distance(corner, b)
            if seg1 >= 22 && seg2 >= 22 {
                let angleDeg = interiorAngleDegrees(a, corner, b)
                if abs(angleDeg - 90.0) <= 18.0 {
                    // Check if it looks like standard 2D coordinate axes (either top->origin->right or right->origin->top)
                    let v1 = CGVector(dx: a.x - corner.x, dy: a.y - corner.y)
                    let v2 = CGVector(dx: b.x - corner.x, dy: b.y - corner.y)
                    let v1Vertical = abs(v1.dx) <= abs(v1.dy) * 0.28
                    let v2Horizontal = abs(v2.dy) <= abs(v2.dx) * 0.28
                    if v1Vertical && v2Horizontal && a.y < corner.y && b.x > corner.x {
                        let origin = snapPointIfNeeded(corner, config: config)
                        let yEnd = snapPointIfNeeded(CGPoint(x: origin.x, y: a.y), config: config)
                        let xEnd = snapPointIfNeeded(CGPoint(x: b.x, y: origin.y), config: config)
                        return .axes2D(origin: origin, xEnd: xEnd, yEnd: yEnd)
                    }
                    let v1Horizontal = abs(v1.dy) <= abs(v1.dx) * 0.28
                    let v2Vertical = abs(v2.dx) <= abs(v2.dy) * 0.28
                    if v1Horizontal && v2Vertical && a.x > corner.x && b.y < corner.y {
                        let origin = snapPointIfNeeded(corner, config: config)
                        let xEnd = snapPointIfNeeded(CGPoint(x: a.x, y: origin.y), config: config)
                        let yEnd = snapPointIfNeeded(CGPoint(x: origin.x, y: b.y), config: config)
                        return .axes2D(origin: origin, xEnd: xEnd, yEnd: yEnd)
                    }
                    let snapped = orthogonalizePolyline(simplified, config: config)
                    return .rightAnglePolyline(points: snapped)
                }
            }
        }

        if simplified.count >= 3 && simplified.count <= 7 {
            if isMostlyOrthogonal(simplified, toleranceDegrees: 16.0) {
                let snapped = orthogonalizePolyline(simplified, config: config)
                return .rightAnglePolyline(points: snapped)
            }
        }

        return nil
    }

    /// Updates a previously snapped shape while the user continues dragging the pencil tip after holding.
    public static func adjustedShape(
        _ base: RecognizedShape,
        to currentEnd: CGPoint,
        config: ShapeRecognitionConfig
    ) -> RecognizedShape {
        switch base {
        case .line(let start, _):
            let (s, e) = snapLineEndpoints(start: start, end: currentEnd, config: config)
            return .line(start: s, end: e)
        case .arrow(let start, _, let doubleHeaded):
            let (s, e) = snapLineEndpoints(start: start, end: currentEnd, config: config)
            return .arrow(start: s, end: e, doubleHeaded: doubleHeaded)
        case .dashedLine(let start, _):
            let (s, e) = snapLineEndpoints(start: start, end: currentEnd, config: config)
            return .dashedLine(start: s, end: e)
        case .rectangle(let rect, let isSquare):
            let origin = rect.origin
            var target = snapPointIfNeeded(currentEnd, config: config)
            if isSquare {
                let dx = target.x - origin.x
                let dy = target.y - origin.y
                let side = max(abs(dx), abs(dy))
                target = CGPoint(x: origin.x + (dx >= 0 ? side : -side), y: origin.y + (dy >= 0 ? side : -side))
            }
            let newRect = CGRect(
                x: min(origin.x, target.x),
                y: min(origin.y, target.y),
                width: max(8, abs(target.x - origin.x)),
                height: max(8, abs(target.y - origin.y))
            )
            return .rectangle(rect: newRect, isSquare: isSquare)
        case .ellipse(let center, _, _, let rotation, let isCircle):
            let p = snapPointIfNeeded(currentEnd, config: config)
            let dx = abs(p.x - center.x)
            let dy = abs(p.y - center.y)
            if isCircle {
                let r = max(8, hypot(dx, dy))
                return .ellipse(center: center, rx: r, ry: r, rotation: 0, isCircle: true)
            }
            return .ellipse(center: center, rx: max(8, dx), ry: max(8, dy), rotation: rotation, isCircle: false)
        case .axes2D(let origin, _, let yEnd):
            let p = snapPointIfNeeded(currentEnd, config: config)
            let newXEnd = CGPoint(x: max(origin.x + 24, p.x), y: origin.y)
            return .axes2D(origin: origin, xEnd: newXEnd, yEnd: yEnd)
        case .rightAnglePolyline(var pts):
            guard pts.count >= 2 else { return base }
            let prev = pts[pts.count - 2]
            let p = snapPointIfNeeded(currentEnd, config: config)
            if abs(p.x - prev.x) >= abs(p.y - prev.y) {
                pts[pts.count - 1] = CGPoint(x: p.x, y: prev.y)
            } else {
                pts[pts.count - 1] = CGPoint(x: prev.x, y: p.y)
            }
            return .rightAnglePolyline(points: pts)
        case .triangle:
            return base
        }
    }

    /// Deterministic drag-to-draw constructor for dedicated Shape Tool Mode.
    public static func makeShape(
        kind: ShapeToolKind,
        from rawStart: CGPoint,
        to rawEnd: CGPoint,
        config: ShapeRecognitionConfig = ShapeRecognitionConfig()
    ) -> RecognizedShape {
        let start = snapPointIfNeeded(rawStart, config: config)
        let end = snapPointIfNeeded(rawEnd, config: config)
        switch kind {
        case .autoDetect, .line:
            let (s, e) = snapLineEndpoints(start: start, end: end, config: config)
            return .line(start: s, end: e)
        case .arrow:
            let (s, e) = snapLineEndpoints(start: start, end: end, config: config)
            return .arrow(start: s, end: e, doubleHeaded: false)
        case .dashedLine:
            let (s, e) = snapLineEndpoints(start: start, end: end, config: config)
            return .dashedLine(start: s, end: e)
        case .rightAngleWire:
            let dx = end.x - start.x
            let dy = end.y - start.y
            let mid = abs(dx) >= abs(dy)
                ? CGPoint(x: end.x, y: start.y)
                : CGPoint(x: start.x, y: end.y)
            return .rightAnglePolyline(points: [start, mid, end])
        case .rectangle:
            let dx = abs(end.x - start.x)
            let dy = abs(end.y - start.y)
            let isSquare = config.angleSnapEnabled && max(dx, dy) > 12 && abs(dx - dy) / max(dx, dy) < 0.08
            let w = isSquare ? max(dx, dy) : max(6, dx)
            let h = isSquare ? max(dx, dy) : max(6, dy)
            let rect = CGRect(
                x: end.x >= start.x ? start.x : start.x - w,
                y: end.y >= start.y ? start.y : start.y - h,
                width: w,
                height: h
            )
            return .rectangle(rect: rect, isSquare: isSquare)
        case .ellipse:
            let center = CGPoint(x: (start.x + end.x) * 0.5, y: (start.y + end.y) * 0.5)
            let rx = max(6, abs(end.x - start.x) * 0.5)
            let ry = max(6, abs(end.y - start.y) * 0.5)
            let isCircle = config.angleSnapEnabled && max(rx, ry) > 10 && abs(rx - ry) / max(rx, ry) < 0.10
            let r = max(rx, ry)
            return .ellipse(
                center: center,
                rx: isCircle ? r : rx,
                ry: isCircle ? r : ry,
                rotation: 0,
                isCircle: isCircle
            )
        case .axes2D:
            let minX = min(start.x, end.x)
            let maxX = max(start.x, end.x)
            let minY = min(start.y, end.y)
            let maxY = max(start.y, end.y)
            let origin = CGPoint(x: minX, y: maxY)
            let xEnd = CGPoint(x: max(minX + 36, maxX), y: maxY)
            let yEnd = CGPoint(x: minX, y: min(maxY - 36, minY))
            return .axes2D(origin: origin, xEnd: xEnd, yEnd: yEnd)
        }
    }

    // MARK: - Live Ghost Preview Path (`CAShapeLayer`)

    public static func cgPath(for shape: RecognizedShape, lineWidth: CGFloat = 2.0) -> CGPath {
        let path = CGMutablePath()
        switch shape {
        case .line(let start, let end):
            path.move(to: start)
            path.addLine(to: end)

        case .dashedLine(let start, let end):
            let total = distance(start, end)
            let dashLen = max(8.0, lineWidth * 4.0)
            let gapLen = max(6.0, lineWidth * 3.0)
            let step = dashLen + gapLen
            guard total > 0.5 else { break }
            let ux = (end.x - start.x) / total
            let uy = (end.y - start.y) / total
            var d: CGFloat = 0
            while d < total {
                let segEnd = min(total, d + dashLen)
                path.move(to: CGPoint(x: start.x + ux * d, y: start.y + uy * d))
                path.addLine(to: CGPoint(x: start.x + ux * segEnd, y: start.y + uy * segEnd))
                d += step
            }

        case .arrow(let start, let end, let doubleHeaded):
            path.move(to: start)
            path.addLine(to: end)
            addArrowHead(to: path, tip: end, from: start, lineWidth: lineWidth)
            if doubleHeaded {
                addArrowHead(to: path, tip: start, from: end, lineWidth: lineWidth)
            }

        case .rightAnglePolyline(let pts):
            guard let first = pts.first else { break }
            path.move(to: first)
            for p in pts.dropFirst() {
                path.addLine(to: p)
            }

        case .triangle(let verts):
            guard verts.count == 3 else { break }
            path.move(to: verts[0])
            path.addLine(to: verts[1])
            path.addLine(to: verts[2])
            path.closeSubpath()

        case .rectangle(let rect, _):
            path.addRect(rect)

        case .ellipse(let center, let rx, let ry, let rotation, _):
            let pts = sampleEllipsePoints(center: center, rx: rx, ry: ry, rotation: rotation, count: 64)
            if let first = pts.first {
                path.move(to: first)
                for p in pts.dropFirst() {
                    path.addLine(to: p)
                }
                path.closeSubpath()
            }

        case .axes2D(let origin, let xEnd, let yEnd):
            // Slight negative extension past origin for textbook Math / Signals axes look
            let ext: CGFloat = 14.0
            let yStart = CGPoint(x: origin.x, y: origin.y + ext)
            let xStart = CGPoint(x: origin.x - ext, y: origin.y)
            path.move(to: yStart)
            path.addLine(to: yEnd)
            addArrowHead(to: path, tip: yEnd, from: yStart, lineWidth: lineWidth)
            path.move(to: xStart)
            path.addLine(to: xEnd)
            addArrowHead(to: path, tip: xEnd, from: xStart, lineWidth: lineWidth)
        }
        return path
    }

    // MARK: - Native Vector `PKStroke` Synthesis (3-Point Sharp-Corner B-Spline Lock)

    public static func buildPKStrokes(
        for shape: RecognizedShape,
        ink: PKInk,
        width: CGFloat,
        opacity: CGFloat = 1.0
    ) -> [PKStroke] {
        let clampedW = max(1.0, width)
        let clampedOpacity = max(0.05, min(1.0, opacity))

        switch shape {
        case .line(let start, let end):
            return [buildPolylineStroke(vertices: [start, end], closed: false, ink: ink, width: clampedW, opacity: clampedOpacity)]

        case .dashedLine(let start, let end):
            let total = distance(start, end)
            guard total > 0.5 else { return [] }
            let dashLen = max(8.0, clampedW * 4.0)
            let gapLen = max(6.0, clampedW * 3.0)
            let step = dashLen + gapLen
            let ux = (end.x - start.x) / total
            let uy = (end.y - start.y) / total
            var strokes: [PKStroke] = []
            var d: CGFloat = 0
            while d < total {
                let segEnd = min(total, d + dashLen)
                let p0 = CGPoint(x: start.x + ux * d, y: start.y + uy * d)
                let p1 = CGPoint(x: start.x + ux * segEnd, y: start.y + uy * segEnd)
                strokes.append(buildPolylineStroke(vertices: [p0, p1], closed: false, ink: ink, width: clampedW, opacity: clampedOpacity))
                d += step
            }
            return strokes

        case .arrow(let start, let end, let doubleHeaded):
            // Build single atomic stroke for shaft + wings so object eraser erases the arrow in 1 swipe!
            let (w1, w2) = arrowWingPoints(tip: end, from: start, lineWidth: clampedW)
            var vertices: [CGPoint] = [start, end, w1, end, w2]
            if doubleHeaded {
                let (sw1, sw2) = arrowWingPoints(tip: start, from: end, lineWidth: clampedW)
                vertices = [sw1, start, sw2, start, end, w1, end, w2]
            }
            return [buildPolylineStroke(vertices: vertices, closed: false, ink: ink, width: clampedW, opacity: clampedOpacity)]

        case .rightAnglePolyline(let pts):
            guard pts.count >= 2 else { return [] }
            return [buildPolylineStroke(vertices: pts, closed: false, ink: ink, width: clampedW, opacity: clampedOpacity)]

        case .triangle(let verts):
            guard verts.count == 3 else { return [] }
            return [buildPolylineStroke(vertices: verts, closed: true, ink: ink, width: clampedW, opacity: clampedOpacity)]

        case .rectangle(let rect, _):
            let verts = [
                CGPoint(x: rect.minX, y: rect.minY),
                CGPoint(x: rect.maxX, y: rect.minY),
                CGPoint(x: rect.maxX, y: rect.maxY),
                CGPoint(x: rect.minX, y: rect.maxY)
            ]
            return [buildPolylineStroke(vertices: verts, closed: true, ink: ink, width: clampedW, opacity: clampedOpacity)]

        case .ellipse(let center, let rx, let ry, let rotation, _):
            let pts = sampleEllipsePoints(center: center, rx: rx, ry: ry, rotation: rotation, count: 64)
            guard !pts.isEmpty else { return [] }
            // Smooth closed spline (no sharp corner repetition)
            let closedPts = pts + [pts[0], pts[1]]
            return [buildSmoothCurveStroke(points: closedPts, ink: ink, width: clampedW, opacity: clampedOpacity)]

        case .axes2D(let origin, let xEnd, let yEnd):
            let ext: CGFloat = 14.0
            let yStart = CGPoint(x: origin.x, y: origin.y + ext)
            let xStart = CGPoint(x: origin.x - ext, y: origin.y)
            let (yw1, yw2) = arrowWingPoints(tip: yEnd, from: yStart, lineWidth: clampedW)
            let (xw1, xw2) = arrowWingPoints(tip: xEnd, from: xStart, lineWidth: clampedW)
            let yAxis = buildPolylineStroke(vertices: [yStart, yEnd, yw1, yEnd, yw2], closed: false, ink: ink, width: clampedW, opacity: clampedOpacity)
            let xAxis = buildPolylineStroke(vertices: [xStart, xEnd, xw1, xEnd, xw2], closed: false, ink: ink, width: clampedW, opacity: clampedOpacity)
            return [yAxis, xAxis]
        }
    }

    // MARK: - Internal Stroke Construction Helpers

    private static func buildPolylineStroke(
        vertices: [CGPoint],
        closed: Bool,
        ink: PKInk,
        width: CGFloat,
        opacity: CGFloat
    ) -> PKStroke {
        let chain = closed ? (vertices + [vertices[0]]) : vertices
        var controlPoints: [PKStrokePoint] = []
        let size = CGSize(width: width, height: width)
        var t: TimeInterval = 0
        let dt: TimeInterval = 0.004

        func appendPoint(_ pt: CGPoint, repeatCount: Int = 1) {
            for _ in 0..<repeatCount {
                controlPoints.append(
                    PKStrokePoint(
                        location: pt,
                        timeOffset: t,
                        size: size,
                        opacity: opacity,
                        force: 1.0,
                        azimuth: 0,
                        altitude: .pi / 2.0
                    )
                )
                t += dt
            }
        }

        for i in 0..<(chain.count - 1) {
            let p0 = chain[i]
            let p1 = chain[i + 1]
            let segLen = distance(p0, p1)
            let steps = max(2, Int(ceil(segLen / 4.0)))
            // Triple-lock sharp corner vertices so PencilKit's cubic B-spline never rounds corners.
            appendPoint(p0, repeatCount: i == 0 ? 2 : 3)
            if steps > 1 {
                for s in 1..<steps {
                    let u = CGFloat(s) / CGFloat(steps)
                    let pt = CGPoint(x: p0.x + (p1.x - p0.x) * u, y: p0.y + (p1.y - p0.y) * u)
                    appendPoint(pt, repeatCount: 1)
                }
            }
            if i == chain.count - 2 {
                appendPoint(p1, repeatCount: 2)
            }
        }

        let path = PKStrokePath(controlPoints: controlPoints, creationDate: Date())
        return PKStroke(ink: ink, path: path, transform: .identity, mask: nil)
    }

    private static func buildSmoothCurveStroke(
        points: [CGPoint],
        ink: PKInk,
        width: CGFloat,
        opacity: CGFloat
    ) -> PKStroke {
        let size = CGSize(width: width, height: width)
        var controlPoints: [PKStrokePoint] = []
        controlPoints.reserveCapacity(points.count)
        var t: TimeInterval = 0
        for pt in points {
            controlPoints.append(
                PKStrokePoint(
                    location: pt,
                    timeOffset: t,
                    size: size,
                    opacity: opacity,
                    force: 1.0,
                    azimuth: 0,
                    altitude: .pi / 2.0
                )
            )
            t += 0.004
        }
        let path = PKStrokePath(controlPoints: controlPoints, creationDate: Date())
        return PKStroke(ink: ink, path: path, transform: .identity, mask: nil)
    }

    private static func arrowWingPoints(tip: CGPoint, from tail: CGPoint, lineWidth: CGFloat) -> (CGPoint, CGPoint) {
        let angle = atan2(tip.y - tail.y, tip.x - tail.x)
        let wingLen = min(22.0, max(11.0, lineWidth * 4.8))
        let spread: CGFloat = 28.0 * .pi / 180.0
        let w1 = CGPoint(
            x: tip.x - cos(angle - spread) * wingLen,
            y: tip.y - sin(angle - spread) * wingLen
        )
        let w2 = CGPoint(
            x: tip.x - cos(angle + spread) * wingLen,
            y: tip.y - sin(angle + spread) * wingLen
        )
        return (w1, w2)
    }

    private static func addArrowHead(to path: CGMutablePath, tip: CGPoint, from tail: CGPoint, lineWidth: CGFloat) {
        let (w1, w2) = arrowWingPoints(tip: tip, from: tail, lineWidth: lineWidth)
        path.move(to: w1)
        path.addLine(to: tip)
        path.addLine(to: w2)
    }

    // MARK: - Closed Shape & Arrow Detectors

    private static func detectArrow(
        resampled: [CGPoint],
        totalLength: CGFloat,
        config: ShapeRecognitionConfig
    ) -> RecognizedShape? {
        guard resampled.count >= 8, totalLength >= 36.0 else { return nil }
        // Find point farthest from start in the final 40% of the stroke — that's the arrow tip before the reverse barb.
        let start = resampled[0]
        let searchStart = max(2, Int(Double(resampled.count) * 0.55))
        let searchEnd = resampled.count - 2
        guard searchStart < searchEnd else { return nil }

        var tipIdx = searchStart
        var bestDist: CGFloat = -1
        for i in searchStart...searchEnd {
            let d = distance(start, resampled[i])
            if d > bestDist {
                bestDist = d
                tipIdx = i
            }
        }
        guard bestDist >= 26.0 else { return nil }
        // Reject closed shapes (e.g. acute triangles returning near start) from arrow classification.
        if let endPt = resampled.last, distance(start, endPt) < max(18.0, bestDist * 0.35) {
            return nil
        }

        let shaftSlice = Array(resampled[0...tipIdx])
        let barbSlice = Array(resampled[tipIdx..<resampled.count])
        let shaftLen = pathLength(shaftSlice)
        let barbLen = pathLength(barbSlice)
        guard shaftLen > 0.001, barbLen >= 7.0, barbLen <= shaftLen * 0.72 else { return nil }

        let shaftStraightness = bestDist / shaftLen
        let shaftMaxDev = maxPerpendicularDistance(points: shaftSlice, from: start, to: resampled[tipIdx])
        guard shaftStraightness >= 0.92, shaftMaxDev <= max(7.0, shaftLen * 0.055) else { return nil }

        // Check reverse bend angle at the tip (should turn back sharply by 115...172 deg)
        let tip = resampled[tipIdx]
        let beforeTip = resampled[max(0, tipIdx - 2)]
        let afterTip = barbSlice.last ?? resampled[min(resampled.count - 1, tipIdx + 2)]
        let turnAngle = interiorAngleDegrees(beforeTip, tip, afterTip)
        guard turnAngle >= 10.0 && turnAngle <= 68.0 else { return nil }

        let (s, e) = snapLineEndpoints(start: start, end: tip, config: config)
        return .arrow(start: s, end: e, doubleHeaded: false)
    }

    private static func classifyClosedShape(
        resampled: [CGPoint],
        box: CGRect,
        diag: CGFloat,
        config: ShapeRecognitionConfig
    ) -> RecognizedShape? {
        guard box.width >= 14.0 && box.height >= 14.0 else { return nil }

        // Simplify closed contour via RDP to count dominant sharp vertices
        let closedRing = resampled + [resampled[0]]
        let eps = max(5.0, diag * 0.042)
        var simplified = rdpSimplify(closedRing, epsilon: eps)
        if simplified.count > 1, distance(simplified.first!, simplified.last!) < max(14.0, diag * 0.14) {
            simplified.removeLast()
        }
        let corners = filterSharpCorners(vertices: simplified, maxInteriorAngleDeg: 145.0)

        // Triangle: 3 sharp corners
        if corners.count == 3 {
            var verts = corners.map { snapPointIfNeeded($0, config: config) }
            // Level near-horizontal base
            if config.angleSnapEnabled {
                for i in 0..<3 {
                    let j = (i + 1) % 3
                    let dy = abs(verts[j].y - verts[i].y)
                    let dx = abs(verts[j].x - verts[i].x)
                    if dx > 20 && atan2(dy, dx) < 5.0 * .pi / 180.0 {
                        let midY = (verts[i].y + verts[j].y) * 0.5
                        verts[i].y = midY
                        verts[j].y = midY
                        break
                    }
                }
            }
            return .triangle(vertices: verts)
        }

        // Rectangle / Square: 4 sharp corners with roughly right angles
        if corners.count == 4 {
            let rightAngleCount = (0..<4).filter { idx in
                let prev = corners[(idx + 3) % 4]
                let curr = corners[idx]
                let next = corners[(idx + 1) % 4]
                return abs(interiorAngleDegrees(prev, curr, next) - 90.0) <= 26.0
            }.count
            if rightAngleCount >= 3 {
                var rect = box
                let isSquare = abs(rect.width - rect.height) / max(rect.width, rect.height) < 0.12
                if isSquare {
                    let side = (rect.width + rect.height) * 0.5
                    rect = CGRect(x: rect.midX - side * 0.5, y: rect.midY - side * 0.5, width: side, height: side)
                }
                if config.gridSnapEnabled {
                    let origin = snapPointIfNeeded(rect.origin, config: config)
                    let end = snapPointIfNeeded(CGPoint(x: rect.maxX, y: rect.maxY), config: config)
                    rect = CGRect(x: origin.x, y: origin.y, width: max(12, end.x - origin.x), height: max(12, end.y - origin.y))
                }
                return .rectangle(rect: rect, isSquare: isSquare)
            }
        }

        // Ellipse / Circle fit via algebraic radial residual relative to bounding-box center
        let center = CGPoint(x: box.midX, y: box.midY)
        let rx = max(6.0, box.width * 0.5)
        let ry = max(6.0, box.height * 0.5)
        var sqErrSum: CGFloat = 0
        for p in resampled {
            let nx = (p.x - center.x) / rx
            let ny = (p.y - center.y) / ry
            let r = hypot(nx, ny)
            let err = r - 1.0
            sqErrSum += err * err
        }
        let rmse = sqrt(sqErrSum / CGFloat(resampled.count))
        if rmse <= 0.16 {
            let isCircle = abs(rx - ry) / max(rx, ry) < 0.14
            let finalR = (rx + ry) * 0.5
            let snappedCenter = snapPointIfNeeded(center, config: config)
            return .ellipse(
                center: snappedCenter,
                rx: isCircle ? finalR : rx,
                ry: isCircle ? finalR : ry,
                rotation: 0,
                isCircle: isCircle
            )
        }

        return nil
    }

    // MARK: - Geometric Math Primitives

    private static func snapPointIfNeeded(_ pt: CGPoint, config: ShapeRecognitionConfig) -> CGPoint {
        guard config.gridSnapEnabled else { return pt }
        let g = config.gridSpacing
        return CGPoint(x: round(pt.x / g) * g, y: round(pt.y / g) * g)
    }

    private static func snapLineEndpoints(
        start rawStart: CGPoint,
        end rawEnd: CGPoint,
        config: ShapeRecognitionConfig
    ) -> (CGPoint, CGPoint) {
        let start = snapPointIfNeeded(rawStart, config: config)
        var end = snapPointIfNeeded(rawEnd, config: config)
        let dx = end.x - start.x
        let dy = end.y - start.y
        let len = hypot(dx, dy)
        guard len > 1.0 else { return (start, end) }

        let angle = atan2(dy, dx)
        let deg = angle * 180.0 / .pi

        // Always gently snap within ±3.5° of horizontal/vertical; if angleSnapEnabled snap to 15° increments.
        let increment: CGFloat = config.angleSnapEnabled ? 15.0 : 90.0
        let tolerance: CGFloat = config.angleSnapEnabled ? 5.5 : 3.5
        let nearest = round(deg / increment) * increment
        if abs(deg - nearest) <= tolerance {
            let rad = nearest * .pi / 180.0
            end = CGPoint(x: start.x + cos(rad) * len, y: start.y + sin(rad) * len)
        }
        return (start, end)
    }

    private static func isMostlyOrthogonal(_ pts: [CGPoint], toleranceDegrees: CGFloat) -> Bool {
        guard pts.count >= 3 else { return false }
        for i in 0..<(pts.count - 1) {
            let dx = pts[i + 1].x - pts[i].x
            let dy = pts[i + 1].y - pts[i].y
            if hypot(dx, dy) < 12.0 { return false }
            let deg = abs(atan2(dy, dx) * 180.0 / .pi)
            let mod90 = deg.truncatingRemainder(dividingBy: 90.0)
            let distToAxis = min(mod90, 90.0 - mod90)
            if distToAxis > toleranceDegrees {
                return false
            }
        }
        return true
    }

    private static func orthogonalizePolyline(_ pts: [CGPoint], config: ShapeRecognitionConfig) -> [CGPoint] {
        guard var curr = pts.first else { return pts }
        curr = snapPointIfNeeded(curr, config: config)
        var out: [CGPoint] = [curr]
        for nextRaw in pts.dropFirst() {
            let next = snapPointIfNeeded(nextRaw, config: config)
            let dx = next.x - curr.x
            let dy = next.y - curr.y
            let snappedNext: CGPoint
            if abs(dx) >= abs(dy) {
                snappedNext = CGPoint(x: next.x, y: curr.y)
            } else {
                snappedNext = CGPoint(x: curr.x, y: next.y)
            }
            if distance(curr, snappedNext) >= 4.0 {
                out.append(snappedNext)
                curr = snappedNext
            }
        }
        return out
    }

    private static func sampleEllipsePoints(
        center: CGPoint,
        rx: CGFloat,
        ry: CGFloat,
        rotation: CGFloat,
        count: Int
    ) -> [CGPoint] {
        let cosR = cos(rotation)
        let sinR = sin(rotation)
        var pts: [CGPoint] = []
        pts.reserveCapacity(count)
        for i in 0..<count {
            let theta = (CGFloat(i) / CGFloat(count)) * 2.0 * .pi
            let lx = rx * cos(theta)
            let ly = ry * sin(theta)
            let x = center.x + lx * cosR - ly * sinR
            let y = center.y + lx * sinR + ly * cosR
            pts.append(CGPoint(x: x, y: y))
        }
        return pts
    }

    private static func filterSharpCorners(vertices: [CGPoint], maxInteriorAngleDeg: CGFloat) -> [CGPoint] {
        guard vertices.count >= 3 else { return vertices }
        var result: [CGPoint] = []
        for i in 0..<vertices.count {
            let prev = vertices[(i + vertices.count - 1) % vertices.count]
            let curr = vertices[i]
            let next = vertices[(i + 1) % vertices.count]
            if interiorAngleDegrees(prev, curr, next) <= maxInteriorAngleDeg {
                result.append(curr)
            }
        }
        return result
    }

    private static func interiorAngleDegrees(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> CGFloat {
        let v1 = CGVector(dx: a.x - b.x, dy: a.y - b.y)
        let v2 = CGVector(dx: c.x - b.x, dy: c.y - b.y)
        let l1 = hypot(v1.dx, v1.dy)
        let l2 = hypot(v2.dx, v2.dy)
        guard l1 > 0.001, l2 > 0.001 else { return 180.0 }
        let cosVal = max(-1.0, min(1.0, (v1.dx * v2.dx + v1.dy * v2.dy) / (l1 * l2)))
        return acos(cosVal) * 180.0 / .pi
    }

    private static func deduplicate(_ pts: [CGPoint], minDistance: CGFloat) -> [CGPoint] {
        guard let first = pts.first else { return [] }
        var out: [CGPoint] = [first]
        for p in pts.dropFirst() {
            if distance(out[out.count - 1], p) >= minDistance {
                out.append(p)
            }
        }
        return out
    }

    private static func resample(_ pts: [CGPoint], spacing: CGFloat) -> [CGPoint] {
        guard let first = pts.first, pts.count >= 2 else { return pts }
        var out: [CGPoint] = [first]
        var carry: CGFloat = 0
        var prev = first

        for i in 1..<pts.count {
            let curr = pts[i]
            var d = distance(prev, curr)
            while carry + d >= spacing && d > 0.0001 {
                let t = (spacing - carry) / d
                let nx = prev.x + (curr.x - prev.x) * t
                let ny = prev.y + (curr.y - prev.y) * t
                let newPt = CGPoint(x: nx, y: ny)
                out.append(newPt)
                prev = newPt
                d = distance(prev, curr)
                carry = 0
            }
            carry += d
            prev = curr
        }
        if let last = pts.last, distance(out[out.count - 1], last) > 0.5 {
            out.append(last)
        }
        return out
    }

    private static func rdpSimplify(_ pts: [CGPoint], epsilon: CGFloat) -> [CGPoint] {
        guard pts.count >= 3 else { return pts }
        let start = pts[0]
        let end = pts[pts.count - 1]
        var maxDist: CGFloat = -1
        var index = 0
        for i in 1..<(pts.count - 1) {
            let d = perpendicularDistance(point: pts[i], lineStart: start, lineEnd: end)
            if d > maxDist {
                maxDist = d
                index = i
            }
        }
        if maxDist > epsilon {
            let left = rdpSimplify(Array(pts[0...index]), epsilon: epsilon)
            let right = rdpSimplify(Array(pts[index..<pts.count]), epsilon: epsilon)
            return Array(left.dropLast()) + right
        } else {
            return [start, end]
        }
    }

    private static func maxPerpendicularDistance(points: [CGPoint], from a: CGPoint, to b: CGPoint) -> CGFloat {
        var maxD: CGFloat = 0
        for p in points {
            maxD = max(maxD, perpendicularDistance(point: p, lineStart: a, lineEnd: b))
        }
        return maxD
    }

    private static func perpendicularDistance(point p: CGPoint, lineStart a: CGPoint, lineEnd b: CGPoint) -> CGFloat {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let denom = hypot(dx, dy)
        guard denom > 0.0001 else { return distance(p, a) }
        return abs(dy * p.x - dx * p.y + b.x * a.y - b.y * a.x) / denom
    }

    private static func pathLength(_ pts: [CGPoint]) -> CGFloat {
        guard pts.count >= 2 else { return 0 }
        var total: CGFloat = 0
        for i in 1..<pts.count {
            total += distance(pts[i - 1], pts[i])
        }
        return total
    }

    private static func boundingBox(of pts: [CGPoint]) -> CGRect {
        guard let first = pts.first else { return .zero }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in pts.dropFirst() {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(b.x - a.x, b.y - a.y)
    }
}
