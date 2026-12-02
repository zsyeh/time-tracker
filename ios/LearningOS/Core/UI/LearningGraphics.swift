import Charts
import SwiftUI

// MARK: - 1. PolygonRadarChart

public struct RadarAxisItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let label: String
    public let shortLabel: String
    public let detail: String?

    public init(id: String, label: String, shortLabel: String? = nil, detail: String? = nil) {
        self.id = id
        self.label = label
        self.shortLabel = shortLabel ?? label
        self.detail = detail
    }
}

public struct RadarSeries: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let color: Color
    public let values: [Double]

    public init(id: String? = nil, name: String, color: Color, values: [Double]) {
        self.id = id ?? name
        self.name = name
        self.color = color
        self.values = values
    }
}

/// GPU Canvas multi-series polygon radar chart with concentric 20/40/60/80/100% grid,
/// radial spokes, translucent fills, vertex dots, and tappable axis labels.
public struct PolygonRadarChart: View {
    public let axes: [RadarAxisItem]
    public let series: [RadarSeries]
    public let maxValue: Double
    public let selectedAxisIndex: Int?
    public let onSelectAxis: ((Int) -> Void)?

    @Environment(\.colorScheme) private var colorScheme

    public init(
        axes: [RadarAxisItem],
        series: [RadarSeries],
        maxValue: Double = 100,
        selectedAxisIndex: Int? = nil,
        onSelectAxis: ((Int) -> Void)? = nil
    ) {
        self.axes = axes
        self.series = series
        self.maxValue = max(1, maxValue)
        self.selectedAxisIndex = selectedAxisIndex
        self.onSelectAxis = onSelectAxis
    }

    public var body: some View {
        VStack(spacing: 10) {
            if axes.count >= 3 {
                GeometryReader { geo in
                    let side = min(geo.size.width, geo.size.height)
                    let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
                    let radius = max(44, side * 0.34)
                    let labelRadius = radius + 28
                    let count = axes.count

                    ZStack {
                        Canvas { ctx, _ in
                            let gridColor = Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.10)
                            let spokeColor = Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.12)
                            let levels: [Double] = [0.2, 0.4, 0.6, 0.8, 1.0]

                            // Concentric polygon grid
                            for level in levels {
                                var poly = Path()
                                for i in 0..<count {
                                    let pt = vertexPoint(center: center, radius: radius * level, index: i, total: count)
                                    if i == 0 { poly.move(to: pt) } else { poly.addLine(to: pt) }
                                }
                                poly.closeSubpath()
                                ctx.stroke(
                                    poly,
                                    with: .color(gridColor),
                                    style: StrokeStyle(lineWidth: level == 1.0 ? 1.1 : 0.75, dash: level == 1.0 ? [] : [3, 3])
                                )
                            }

                            // Radial spokes
                            for i in 0..<count {
                                let outer = vertexPoint(center: center, radius: radius, index: i, total: count)
                                var spoke = Path()
                                spoke.move(to: center)
                                spoke.addLine(to: outer)
                                let isSelected = selectedAxisIndex == i
                                ctx.stroke(
                                    spoke,
                                    with: .color(isSelected ? Color.accentColor.opacity(0.65) : spokeColor),
                                    lineWidth: isSelected ? 1.5 : 0.8
                                )
                            }

                            // Series polygons & vertices
                            let dotInnerFill = colorScheme == .dark ? Color(uiColor: .secondarySystemGroupedBackground) : Color.white
                            for s in series {
                                guard !s.values.isEmpty else { continue }
                                var poly = Path()
                                var points: [CGPoint] = []
                                for i in 0..<count {
                                    let raw = i < s.values.count ? s.values[i] : 0
                                    let ratio = max(0, min(1, raw / maxValue))
                                    let pt = vertexPoint(center: center, radius: radius * ratio, index: i, total: count)
                                    points.append(pt)
                                    if i == 0 { poly.move(to: pt) } else { poly.addLine(to: pt) }
                                }
                                poly.closeSubpath()
                                ctx.fill(poly, with: .color(s.color.opacity(colorScheme == .dark ? 0.24 : 0.18)))
                                ctx.stroke(poly, with: .color(s.color), style: StrokeStyle(lineWidth: 2.0, lineJoin: .round))

                                for (i, pt) in points.enumerated() {
                                    let dotRadius: CGFloat = (selectedAxisIndex == i) ? 4.5 : 3.4
                                    let dotRect = CGRect(x: pt.x - dotRadius, y: pt.y - dotRadius, width: dotRadius * 2, height: dotRadius * 2)
                                    ctx.fill(Path(ellipseIn: dotRect), with: .color(dotInnerFill))
                                    ctx.stroke(Path(ellipseIn: dotRect), with: .color(s.color), lineWidth: 2.0)
                                }
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture(coordinateSpace: .local) { location in
                            guard let onSelectAxis else { return }
                            let dx = location.x - center.x
                            let dy = location.y - center.y
                            let dist = hypot(dx, dy)
                            guard dist >= 10, dist <= labelRadius + 28 else { return }
                            var angle = atan2(dy, dx) + (.pi / 2)
                            if angle < 0 { angle += 2 * .pi }
                            let sector = (2 * .pi) / Double(count)
                            let idx = Int(((angle + sector / 2).truncatingRemainder(dividingBy: 2 * .pi)) / sector) % count
                            Haptics.selection()
                            onSelectAxis(idx)
                        }

                        // Subtle ring scale markers along top axis
                        ForEach([40, 80, 100], id: \.self) { pct in
                            Text("\(pct)%")
                                .font(.system(size: 8.5, weight: .medium, design: .rounded))
                                .foregroundStyle(.tertiary)
                                .position(x: center.x + 14, y: center.y - radius * (Double(pct) / 100.0))
                                .allowsHitTesting(false)
                        }

                        // Interactive axis labels positioned cleanly around perimeter
                        ForEach(Array(axes.enumerated()), id: \.element.id) { idx, axis in
                            let pt = vertexPoint(center: center, radius: labelRadius, index: idx, total: count)
                            let isSelected = selectedAxisIndex == idx
                            let valueSummary = formattedAxisValueSummary(at: idx)
                            Button {
                                guard let onSelectAxis else { return }
                                Haptics.selection()
                                onSelectAxis(idx)
                            } label: {
                                VStack(spacing: 1) {
                                    Text(axis.shortLabel)
                                        .font(.caption2.weight(isSelected ? .bold : .semibold))
                                        .foregroundStyle(isSelected ? Color.accentColor : .primary)
                                        .lineLimit(1)
                                    if !valueSummary.isEmpty {
                                        Text(valueSummary)
                                            .font(.system(size: 10, weight: .medium, design: .rounded).monospacedDigit())
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(
                                    isSelected ? Color.accentColor.opacity(0.14) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                )
                            }
                            .buttonStyle(.plain)
                            .disabled(onSelectAxis == nil)
                            .ipadHover()
                            .position(x: clampX(pt.x, width: geo.size.width), y: clampY(pt.y, height: geo.size.height))
                        }
                    }
                }
                .frame(height: 256)

                // Legend row
                if !series.isEmpty {
                    HStack(spacing: 14) {
                        ForEach(series) { s in
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(s.color)
                                    .frame(width: 8, height: 8)
                                Text(s.name)
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        if onSelectAxis != nil {
                            Spacer()
                            Text("点击科目定位")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            }
        }
    }

    private func vertexPoint(center: CGPoint, radius: CGFloat, index: Int, total: Int) -> CGPoint {
        let angle = -Double.pi / 2.0 + (2.0 * Double.pi * Double(index)) / Double(total)
        return CGPoint(
            x: center.x + CGFloat(cos(angle)) * radius,
            y: center.y + CGFloat(sin(angle)) * radius
        )
    }

    private func clampX(_ x: CGFloat, width: CGFloat) -> CGFloat {
        min(max(36, x), max(36, width - 36))
    }

    private func clampY(_ y: CGFloat, height: CGFloat) -> CGFloat {
        min(max(18, y), max(18, height - 18))
    }

    private func formattedAxisValueSummary(at index: Int) -> String {
        let parts = series.compactMap { s -> String? in
            guard index < s.values.count else { return nil }
            let pct = Int((s.values[index] / maxValue * 100.0).rounded())
            return "\(max(0, min(100, pct)))%"
        }
        return parts.joined(separator: " / ")
    }
}

// MARK: - 2. StackedMasteryBar

public struct MasteryBarSegment: Identifiable, Hashable {
    public let id: String
    public let label: String
    public let count: Int
    public let color: Color

    public init(id: String? = nil, label: String, count: Int, color: Color) {
        self.id = id ?? label
        self.label = label
        self.count = max(0, count)
        self.color = color
    }
}

/// Reusable rounded multi-segment horizontal bar with smooth transitions and optional legend.
public struct StackedMasteryBar: View {
    public let segments: [MasteryBarSegment]
    public var height: CGFloat = 10
    public var showLegend: Bool = true
    public var showPercentages: Bool = true

    public init(
        segments: [MasteryBarSegment],
        height: CGFloat = 10,
        showLegend: Bool = true,
        showPercentages: Bool = true
    ) {
        self.segments = segments
        self.height = height
        self.showLegend = showLegend
        self.showPercentages = showPercentages
    }

    private var totalCount: Int {
        segments.reduce(0) { $0 + $1.count }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                let nonZero = segments.filter { $0.count > 0 }
                let total = max(1, totalCount)
                let gap: CGFloat = nonZero.count > 1 ? 1.5 : 0
                let usableWidth = max(0, geo.size.width - gap * CGFloat(max(0, nonZero.count - 1)))

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.08))

                    if totalCount > 0 {
                        HStack(spacing: gap) {
                            ForEach(nonZero) { seg in
                                let width = usableWidth * CGFloat(seg.count) / CGFloat(total)
                                Rectangle()
                                    .fill(seg.color)
                                    .frame(width: max(2, width))
                            }
                        }
                        .clipShape(Capsule())
                        .animation(.snappy, value: segments.map(\.count))
                    }
                }
            }
            .frame(height: height)

            if showLegend {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(segments) { seg in
                            let pct = totalCount > 0 ? Int((Double(seg.count) / Double(totalCount) * 100.0).rounded()) : 0
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(seg.color)
                                    .frame(width: 7, height: 7)
                                Text(seg.label)
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.secondary)
                                Text(showPercentages ? "\(seg.count) (\(pct)%)" : "\(seg.count)")
                                    .font(.caption2.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(.primary)
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - 3. MasteryDonutView

/// Native Swift Charts SectorMark donut with centered KPI metric and compact legend.
public struct MasteryDonutView: View {
    public let segments: [MasteryBarSegment]
    public let centerTitle: String
    public let centerSubtitle: String?
    public var diameter: CGFloat = 128
    public var showLegend: Bool = true

    public init(
        segments: [MasteryBarSegment],
        centerTitle: String,
        centerSubtitle: String? = nil,
        diameter: CGFloat = 128,
        showLegend: Bool = true
    ) {
        self.segments = segments
        self.centerTitle = centerTitle
        self.centerSubtitle = centerSubtitle
        self.diameter = diameter
        self.showLegend = showLegend
    }

    private var totalCount: Int {
        segments.reduce(0) { $0 + $1.count }
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 16) {
            ZStack {
                let nonZero = segments.filter { $0.count > 0 }
                if nonZero.isEmpty {
                    Circle()
                        .stroke(Color.primary.opacity(0.10), lineWidth: diameter * 0.16)
                        .padding(diameter * 0.08)
                } else {
                    Chart(nonZero) { seg in
                        SectorMark(
                            angle: .value("数量", seg.count),
                            innerRadius: .ratio(0.64),
                            angularInset: 2
                        )
                        .foregroundStyle(seg.color)
                        .cornerRadius(4)
                    }
                    .chartLegend(.hidden)
                }

                VStack(spacing: 1) {
                    Text(centerTitle)
                        .font(.system(size: max(13, diameter * 0.15), weight: .bold, design: .rounded).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    if let centerSubtitle, !centerSubtitle.isEmpty {
                        Text(centerSubtitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 10)
            }
            .frame(width: diameter, height: diameter)

            if showLegend {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(segments) { seg in
                        let pct = totalCount > 0 ? Int((Double(seg.count) / Double(totalCount) * 100.0).rounded()) : 0
                        HStack(spacing: 7) {
                            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                .fill(seg.color)
                                .frame(width: 9, height: 9)
                            Text(seg.label)
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text("\(seg.count)")
                                .font(.caption.monospacedDigit().weight(.semibold))
                            Text("\(pct)%")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 32, alignment: .trailing)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

// MARK: - 4. SprintBurndownAndStackedChart

/// Dual-mode Sprint 20 visualization:
/// - Burndown curve (ideal linear remaining hours vs actual remaining net hours + ahead/behind badge)
/// - 20-Day subject-stacked bar chart with target RuleMark and interactive chartXSelection callout.
public struct SprintBurndownAndStackedChart: View {
    public let days: [SprintDayPayload]
    public let totalGoalMinutes: Double
    public let dailyTargetMinutes: Double
    public let currentDayIndex: Int?

    @State private var chartMode: String = "burndown" // burndown | stacked
    @State private var selectedDayNum: Int? = nil

    public init(
        days: [SprintDayPayload],
        totalGoalMinutes: Double,
        dailyTargetMinutes: Double = 681,
        currentDayIndex: Int? = nil
    ) {
        self.days = days
        self.totalGoalMinutes = max(1, totalGoalMinutes)
        self.dailyTargetMinutes = max(1, dailyTargetMinutes)
        self.currentDayIndex = currentDayIndex
    }

    private struct NormalizedDay: Identifiable {
        let dayNum: Int
        let payload: SprintDayPayload
        var id: Int { dayNum }
    }

    private struct BurndownPoint: Identifiable {
        let id: String
        let dayNum: Int
        let hours: Double
        let dateLabel: String
        let creditedMinutes: Double
        let cumulativeMinutes: Double
    }

    private struct StackedBarItem: Identifiable {
        let id: String
        let dayNum: Int
        let category: String
        let minutes: Double
    }

    private var normalizedDays: [NormalizedDay] {
        days.enumerated().map { idx, payload in
            NormalizedDay(dayNum: payload.dayNumber ?? (idx + 1), payload: payload)
        }
        .sorted { $0.dayNum < $1.dayNum }
    }

    private var activeCutoffDay: Int {
        if let idx = currentDayIndex, idx > 0 {
            return min(idx, normalizedDays.last?.dayNum ?? idx)
        }
        let todayISO = LearningTime.todayShanghaiISO()
        if let matched = normalizedDays.last(where: { ($0.payload.date ?? "") <= todayISO }) {
            return matched.dayNum
        }
        return normalizedDays.last(where: { $0.payload.creditedMinutes > 0 || $0.payload.actualMinutes > 0 })?.dayNum ?? 1
    }

    private var burndownSeries: (ideal: [BurndownPoint], actual: [BurndownPoint], deltaMinutes: Double) {
        let sorted = normalizedDays
        let totalDays = max(1, sorted.last?.dayNum ?? sorted.count)
        let goalHours = totalGoalMinutes / 60.0

        var ideal: [BurndownPoint] = [
            BurndownPoint(id: "ideal-0", dayNum: 0, hours: goalHours, dateLabel: "起点", creditedMinutes: 0, cumulativeMinutes: 0)
        ]
        for d in 1...totalDays {
            let rem = max(0, totalGoalMinutes - Double(d) * dailyTargetMinutes)
            let dateStr = sorted.first(where: { $0.dayNum == d })?.payload.date ?? "D\(d)"
            ideal.append(BurndownPoint(
                id: "ideal-\(d)",
                dayNum: d,
                hours: rem / 60.0,
                dateLabel: dateStr,
                creditedMinutes: dailyTargetMinutes,
                cumulativeMinutes: Double(d) * dailyTargetMinutes
            ))
        }

        var actual: [BurndownPoint] = [
            BurndownPoint(id: "actual-0", dayNum: 0, hours: goalHours, dateLabel: "起点", creditedMinutes: 0, cumulativeMinutes: 0)
        ]
        var running: Double = 0
        let cutoff = activeCutoffDay
        for item in sorted where item.dayNum <= cutoff {
            running += item.payload.creditedMinutes
            let rem = max(0, totalGoalMinutes - running)
            actual.append(BurndownPoint(
                id: "actual-\(item.dayNum)",
                dayNum: item.dayNum,
                hours: rem / 60.0,
                dateLabel: item.payload.date ?? "D\(item.dayNum)",
                creditedMinutes: item.payload.creditedMinutes,
                cumulativeMinutes: running
            ))
        }

        let idealAtCutoff = Double(cutoff) * dailyTargetMinutes
        let deltaMinutes = running - idealAtCutoff
        return (ideal, actual, deltaMinutes)
    }

    private var stackedBars: [StackedBarItem] {
        var result: [StackedBarItem] = []
        for item in normalizedDays {
            let p = item.payload
            if let subjects = p.subjects, !subjects.isEmpty {
                for s in subjects where s.baseMinutes > 0.01 {
                    let cat = canonicalSubjectCategory(s.subject)
                    result.append(StackedBarItem(
                        id: "\(item.dayNum)-\(s.subject)",
                        dayNum: item.dayNum,
                        category: cat,
                        minutes: s.baseMinutes
                    ))
                }
                if p.extraMinutes > 0.01 {
                    result.append(StackedBarItem(
                        id: "\(item.dayNum)-extra",
                        dayNum: item.dayNum,
                        category: "额外计时",
                        minutes: p.extraMinutes
                    ))
                }
            } else {
                let base = max(0, p.creditedMinutes - p.extraMinutes)
                if base > 0.01 {
                    result.append(StackedBarItem(
                        id: "\(item.dayNum)-base",
                        dayNum: item.dayNum,
                        category: "基础净学",
                        minutes: base
                    ))
                }
                if p.extraMinutes > 0.01 {
                    result.append(StackedBarItem(
                        id: "\(item.dayNum)-extra",
                        dayNum: item.dayNum,
                        category: "额外计时",
                        minutes: p.extraMinutes
                    ))
                }
            }
        }
        return result
    }

    private func canonicalSubjectCategory(_ raw: String) -> String {
        switch raw {
        case "math": return "数学"
        case "major": return "892 专业课"
        case "english": return "英语"
        case "training": return "政治/训练"
        default: return "其他"
        }
    }

    public var body: some View {
        let bd = burndownSeries
        let deltaHours = bd.deltaMinutes / 60.0
        let isAhead = bd.deltaMinutes >= 0

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Picker("图表视角", selection: $chartMode) {
                    Text("燃尽曲线").tag("burndown")
                    Text("20日分科堆叠").tag("stacked")
                }
                .pickerStyle(.segmented)
                .onChange(of: chartMode) { _, _ in
                    selectedDayNum = nil
                    Haptics.selection()
                }

                Spacer(minLength: 4)

                Text(String(format: "%@ %+.1fh", isAhead ? "领先" : "落后", deltaHours))
                    .font(.caption2.bold().monospacedDigit())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background((isAhead ? Color.green : Color.orange).opacity(0.15), in: Capsule())
                    .foregroundStyle(isAhead ? .green : .orange)
            }

            if chartMode == "burndown" {
                burndownChartView(ideal: bd.ideal, actual: bd.actual)
            } else {
                stackedChartView()
            }
        }
        .onChange(of: selectedDayNum) { oldVal, newVal in
            if newVal != nil, newVal != oldVal {
                Haptics.selection()
            }
        }
    }

    private func burndownChartView(ideal: [BurndownPoint], actual: [BurndownPoint]) -> some View {
        let selectedActual = selectedDayNum.flatMap { d in actual.first(where: { $0.dayNum == d }) }
        let selectedIdeal = selectedDayNum.flatMap { d in ideal.first(where: { $0.dayNum == d }) }
        let maxDay = max(1, normalizedDays.last?.dayNum ?? 20)

        return Chart {
            ForEach(ideal) { pt in
                LineMark(
                    x: .value("天数", pt.dayNum),
                    y: .value("剩余小时", pt.hours),
                    series: .value("曲线", "理想燃尽")
                )
                .foregroundStyle(Color.secondary.opacity(0.55))
                .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            }

            ForEach(actual) { pt in
                AreaMark(
                    x: .value("天数", pt.dayNum),
                    yStart: .value("基线", 0.0),
                    yEnd: .value("剩余小时", pt.hours)
                )
                .foregroundStyle(
                    LinearGradient(
                        colors: [Color.accentColor.opacity(0.24), Color.accentColor.opacity(0.02)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

                LineMark(
                    x: .value("天数", pt.dayNum),
                    y: .value("剩余小时", pt.hours),
                    series: .value("曲线", "实际剩余")
                )
                .foregroundStyle(Color.accentColor)
                .lineStyle(StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
            }

            if let last = actual.last {
                PointMark(
                    x: .value("天数", last.dayNum),
                    y: .value("剩余小时", last.hours)
                )
                .foregroundStyle(Color.accentColor)
                .symbolSize(48)
            }

            if let sel = selectedDayNum, let ref = selectedActual ?? selectedIdeal {
                RuleMark(x: .value("天数", sel))
                    .foregroundStyle(Color.accentColor.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .annotation(
                        position: .top,
                        spacing: 4,
                        overflowResolution: .init(x: .fit(to: .chart), y: .disabled)
                    ) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("第 \(sel) 天 · \(ref.dateLabel)")
                                .font(.caption2.bold())
                            if let act = selectedActual {
                                Text("实际剩余 \(String(format: "%.1fh", act.hours)) · 当日 \(LearningTime.formatMinutes(act.creditedMinutes))")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.primary)
                            }
                            if let idl = selectedIdeal {
                                Text("理想剩余 \(String(format: "%.1fh", idl.hours))")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5)
                        )
                    }
            }
        }
        .chartXScale(domain: 0...maxDay)
        .chartXSelection(value: $selectedDayNum)
        .chartYAxisLabel("剩余小时")
        .chartXAxis {
            let xTicks = Array(stride(from: 0, through: maxDay, by: max(1, maxDay / 5)))
            AxisMarks(values: xTicks) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let v = value.as(Int.self) {
                        Text(v == 0 ? "起" : "D\(v)").font(.caption2)
                    }
                }
            }
        }
        .frame(height: 196)
    }

    @ViewBuilder
    private func stackedCallout(sel: Int, day: SprintDayPayload) -> some View {
        let creditedText: String = LearningTime.formatMinutes(day.creditedMinutes)
        let actualText: String = LearningTime.formatMinutes(day.actualMinutes)
        let extraText: String = LearningTime.formatMinutes(day.extraMinutes)
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text("D\(sel) · \(day.date ?? "")")
                    .font(.caption2.bold())
                if day.complete {
                    Text("达标")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.green)
                }
            }
            Text("净学 \(creditedText) · 实际 \(actualText)")
                .font(.caption2.monospacedDigit())
            if day.extraMinutes > 0 {
                Text("含额外计时 +\(extraText)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.orange)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5)
        )
    }

    private func stackedChartView() -> some View {
        let items = stackedBars
        let maxDay = max(1, normalizedDays.last?.dayNum ?? 20)
        let selectedPayload = selectedDayNum.flatMap { num in normalizedDays.first(where: { $0.dayNum == num })?.payload }

        return Chart {
            ForEach(items) { bar in
                BarMark(
                    x: .value("天数", bar.dayNum),
                    y: .value("净学分钟", bar.minutes)
                )
                .foregroundStyle(by: .value("科目", bar.category))
                .cornerRadius(2.5)
            }

            RuleMark(y: .value("日目标", dailyTargetMinutes))
                .foregroundStyle(.orange)
                .lineStyle(StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
                .annotation(position: .top, alignment: .trailing) {
                    Text("目标 \(Int(dailyTargetMinutes.rounded()))m")
                        .font(.system(size: 9.5, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.orange)
                }

            if let sel = selectedDayNum, let day = selectedPayload {
                RuleMark(x: .value("天数", sel))
                    .foregroundStyle(Color.accentColor.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .annotation(
                        position: .top,
                        spacing: 4,
                        overflowResolution: .init(x: .fit(to: .chart), y: .disabled)
                    ) {
                        stackedCallout(sel: sel, day: day)
                    }
            }
        }
        .chartForegroundStyleScale([
            "数学": Color.blue,
            "892 专业课": Color.indigo,
            "英语": Color.teal,
            "政治/训练": Color.purple,
            "基础净学": Color.accentColor,
            "额外计时": Color.orange,
            "其他": Color.cyan,
        ])
        .chartXScale(domain: 1...maxDay)
        .chartXSelection(value: $selectedDayNum)
        .chartXAxis {
            let xTicks = Array(stride(from: 1, through: maxDay, by: max(1, maxDay / 5)))
            AxisMarks(values: xTicks) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let v = value.as(Int.self) {
                        Text("D\(v)").font(.caption2)
                    }
                }
            }
        }
        .frame(height: 196)
    }
}

// MARK: - 5. ErrorParetoChart & KMERingsView

public struct ErrorParetoItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let code: String
    public let label: String
    public let count: Int

    public init(code: String, label: String, count: Int) {
        self.id = code
        self.code = code
        self.label = label
        self.count = max(0, count)
    }
}

/// Normalized horizontal Pareto chart for diagnosis error codes with cumulative ratio annotation
/// and tap-to-filter support.
public struct ErrorParetoChart: View {
    public let items: [ErrorParetoItem]
    public let selectedCode: String?
    public let onSelectCode: ((String) -> Void)?

    public init(
        items: [ErrorParetoItem],
        selectedCode: String? = nil,
        onSelectCode: ((String) -> Void)? = nil
    ) {
        self.items = items
        self.selectedCode = selectedCode
        self.onSelectCode = onSelectCode
    }

    private struct RankedRow: Identifiable {
        let item: ErrorParetoItem
        let sharePct: Double
        let cumulativePct: Double
        let barRatio: Double
        var id: String { item.id }
    }

    private var rankedRows: [RankedRow] {
        let sorted = items.sorted { $0.count > $1.count }
        let total = max(1, sorted.reduce(0) { $0 + $1.count })
        let peak = max(1, sorted.first?.count ?? 1)
        var running = 0
        return sorted.map { item in
            running += item.count
            return RankedRow(
                item: item,
                sharePct: Double(item.count) / Double(total) * 100.0,
                cumulativePct: Double(running) / Double(total) * 100.0,
                barRatio: Double(item.count) / Double(peak)
            )
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if rankedRows.isEmpty {
                Text("暂无错因统计数据")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(rankedRows.enumerated()), id: \.element.id) { idx, row in
                    let isSelected = selectedCode == row.item.code
                    let gradient = barGradient(index: idx, isVitalFew: row.cumulativePct <= 80.5 || idx == 0)

                    Button {
                        guard let onSelectCode else { return }
                        Haptics.selection()
                        onSelectCode(row.item.code)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(row.item.code)
                                    .font(.caption2.bold().monospaced())
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background((isSelected ? Color.accentColor : Color.red).opacity(0.14), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                                    .foregroundStyle(isSelected ? Color.accentColor : .red)

                                Text(row.item.label)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)

                                Spacer(minLength: 4)

                                Text("\(row.item.count)次 · \(Int(row.sharePct.rounded()))%")
                                    .font(.caption2.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(.primary)

                                Text("累计 \(Int(row.cumulativePct.rounded()))%")
                                    .font(.system(size: 10, weight: .medium, design: .rounded).monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .frame(width: 54, alignment: .trailing)
                            }

                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(Color.primary.opacity(0.07))
                                    Capsule()
                                        .fill(gradient)
                                        .frame(width: max(6, geo.size.width * row.barRatio))
                                        .animation(.snappy, value: row.barRatio)
                                }
                            }
                            .frame(height: 8)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(
                            isSelected ? Color.accentColor.opacity(0.10) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(isSelected ? Color.accentColor.opacity(0.45) : .clear, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(onSelectCode == nil)
                    .ipadHover()
                }
            }
        }
    }

    private func barGradient(index: Int, isVitalFew: Bool) -> LinearGradient {
        if index == 0 {
            return LinearGradient(colors: [.red, .orange], startPoint: .leading, endPoint: .trailing)
        } else if isVitalFew {
            return LinearGradient(colors: [.orange, Color(red: 0.94, green: 0.65, blue: 0.12)], startPoint: .leading, endPoint: .trailing)
        } else {
            return LinearGradient(colors: [.indigo, .blue], startPoint: .leading, endPoint: .trailing)
        }
    }
}

/// 3-ring compact radial gauge for Knowledge / Method / Execution scores.
/// Accepts either normalized ratios (`0...1`) or percentage values (`0...100`); values > 1 are automatically divided by 100.
public struct KMERingsView: View {
    public let knowledge: Double
    public let method: Double
    public let execution: Double
    public var size: CGFloat = 108
    public var showLabels: Bool = true

    public init(
        knowledge: Double,
        method: Double,
        execution: Double,
        size: CGFloat = 108,
        showLabels: Bool = true
    ) {
        self.knowledge = knowledge
        self.method = method
        self.execution = execution
        self.size = size
        self.showLabels = showLabels
    }

    private var normK: Double { normalize(knowledge) }
    private var normM: Double { normalize(method) }
    private var normE: Double { normalize(execution) }

    private func normalize(_ value: Double) -> Double {
        let ratio = value > 1.0 ? value / 100.0 : value
        return max(0, min(1, ratio))
    }

    public var body: some View {
        HStack(spacing: 16) {
            let stroke = max(7, size * 0.105)
            let gap = stroke + 4

            ZStack {
                ringLayer(progress: normK, color: .blue, lineWidth: stroke, inset: 0)
                ringLayer(progress: normM, color: .indigo, lineWidth: stroke, inset: gap)
                ringLayer(progress: normE, color: .green, lineWidth: stroke, inset: gap * 2)
            }
            .frame(width: size, height: size)

            if showLabels {
                VStack(alignment: .leading, spacing: 8) {
                    legendRow(code: "K", title: "知识掌握", ratio: normK, color: .blue)
                    legendRow(code: "M", title: "方法迁移", ratio: normM, color: .indigo)
                    legendRow(code: "E", title: "执行准确", ratio: normE, color: .green)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func ringLayer(progress: Double, color: Color, lineWidth: CGFloat, inset: CGFloat) -> some View {
        ZStack {
            Circle()
                .stroke(color.opacity(0.16), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.snappy, value: progress)
        }
        .padding(inset + lineWidth / 2)
    }

    private func legendRow(code: String, title: String, ratio: Double, color: Color) -> some View {
        HStack(spacing: 8) {
            Text(code)
                .font(.caption2.bold().monospaced())
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(color, in: Circle())
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Text("\(Int((ratio * 100).rounded()))%")
                .font(.subheadline.bold().monospacedDigit())
                .foregroundStyle(.primary)
        }
    }
}

// MARK: - 6. GPUActivityCalendarView

public struct ActivityCalendarDay: Identifiable, Hashable, Sendable {
    public var id: String { date }
    public let date: String
    public let count: Int
    public let level: Int
    public let unitLabel: String

    public init(date: String, count: Int, level: Int, unitLabel: String = "次") {
        self.date = date
        self.count = count
        self.level = level
        self.unitLabel = unitLabel
    }
}

/// High-performance single-Canvas GitHub-style contribution heatmap with month headers,
/// Mon/Wed/Fri weekday axis labels, intensity legend, and tap-to-inspect callout.
public struct GPUActivityCalendarView: View {
    public let days: [ActivityCalendarDay]
    public var accentColor: Color = .green
    public var onSelectDay: ((ActivityCalendarDay) -> Void)?

    @State private var selectedDay: ActivityCalendarDay?
    @Environment(\.colorScheme) private var colorScheme

    private let cellSize: CGFloat = 13
    private let cellGap: CGFloat = 3
    private var pitch: CGFloat { cellSize + cellGap }

    public init(
        days: [ActivityCalendarDay],
        accentColor: Color = .green,
        onSelectDay: ((ActivityCalendarDay) -> Void)? = nil
    ) {
        self.days = days
        self.accentColor = accentColor
        self.onSelectDay = onSelectDay
    }

    public init(
        activityDays: [ActivityDayCell],
        accentColor: Color = .green,
        onSelectDay: ((ActivityCalendarDay) -> Void)? = nil
    ) {
        self.days = activityDays.map {
            ActivityCalendarDay(date: $0.date, count: $0.count, level: $0.level, unitLabel: "次")
        }
        self.accentColor = accentColor
        self.onSelectDay = onSelectDay
    }

    private struct GridPlacement {
        let col: Int
        let row: Int // 0 = Mon ... 6 = Sun
        let day: ActivityCalendarDay
    }

    private struct MonthMarker: Identifiable {
        let id: String
        let col: Int
        let title: String
    }

    private var layoutData: (placements: [GridPlacement], lookup: [Int: ActivityCalendarDay], weeks: Int, months: [MonthMarker]) {
        guard !days.isEmpty else { return ([], [:], 0, []) }
        let df = DateFormatter()
        df.timeZone = LearningTime.shanghai
        df.dateFormat = "yyyy-MM-dd"
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = LearningTime.shanghai

        let firstDate = df.date(from: days[0].date) ?? Date()
        let firstWeekday = mondayBasedWeekday(cal.component(.weekday, from: firstDate))

        var placements: [GridPlacement] = []
        var lookup: [Int: ActivityCalendarDay] = [:]
        var months: [MonthMarker] = []
        var lastMonthKey: String = ""
        var maxCol = 0

        for (idx, day) in days.enumerated() {
            let offset: Int
            let parsedDate = df.date(from: day.date)
            if let parsedDate {
                let dayDiff = cal.dateComponents([.day], from: firstDate, to: parsedDate).day ?? idx
                offset = max(0, dayDiff) + firstWeekday
            } else {
                offset = idx + firstWeekday
            }
            let col = offset / 7
            let row = offset % 7
            maxCol = max(maxCol, col)
            placements.append(GridPlacement(col: col, row: row, day: day))
            lookup[col * 7 + row] = day

            if let parsedDate {
                let comps = cal.dateComponents([.year, .month], from: parsedDate)
                let key = "\(comps.year ?? 0)-\(comps.month ?? 0)"
                if key != lastMonthKey {
                    lastMonthKey = key
                    if let m = comps.month {
                        if months.last.map({ col - $0.col >= 2 }) ?? true {
                            months.append(MonthMarker(id: key, col: col, title: "\(m)月"))
                        }
                    }
                }
            }
        }
        return (placements, lookup, maxCol + 1, months)
    }

    private func mondayBasedWeekday(_ gregorianWeekday: Int) -> Int {
        // Gregorian: 1=Sun, 2=Mon, ..., 7=Sat -> Monday=0 ... Sunday=6
        (gregorianWeekday + 5) % 7
    }

    public var body: some View {
        let layout = layoutData
        let gridWidth = max(120, CGFloat(layout.weeks) * pitch - cellGap)
        let gridHeight = CGFloat(7) * pitch - cellGap

        VStack(alignment: .leading, spacing: 10) {
            if let sel = selectedDay {
                HStack(spacing: 8) {
                    Circle()
                        .fill(cellColor(level: sel.level))
                        .frame(width: 9, height: 9)
                    Text(sel.date)
                        .font(.caption.bold().monospacedDigit())
                    Text("·")
                        .foregroundStyle(.secondary)
                    Text("\(sel.count) \(sel.unitLabel)")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.tint)
                    Spacer()
                    Button {
                        withAnimation(.snappy) { selectedDay = nil }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            HStack(alignment: .top, spacing: 6) {
                // Mon / Wed / Fri weekday axis labels
                VStack(alignment: .trailing, spacing: 0) {
                    Spacer().frame(height: 16)
                    ZStack(alignment: .topTrailing) {
                        Color.clear.frame(width: 16, height: gridHeight)
                        Text("一").font(.system(size: 9.5)).foregroundStyle(.secondary)
                            .offset(y: 0)
                        Text("三").font(.system(size: 9.5)).foregroundStyle(.secondary)
                            .offset(y: pitch * 2)
                        Text("五").font(.system(size: 9.5)).foregroundStyle(.secondary)
                            .offset(y: pitch * 4)
                    }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 4) {
                        // Month header strip
                        ZStack(alignment: .topLeading) {
                            Color.clear.frame(width: gridWidth, height: 12)
                            ForEach(layout.months) { m in
                                Text(m.title)
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .offset(x: CGFloat(m.col) * pitch)
                            }
                        }

                        // Single GPU Canvas for all day cells
                        Canvas(opaque: false, rendersAsynchronously: false) { ctx, _ in
                            for p in layout.placements {
                                let rect = CGRect(
                                    x: CGFloat(p.col) * pitch,
                                    y: CGFloat(p.row) * pitch,
                                    width: cellSize,
                                    height: cellSize
                                )
                                let rounded = Path(roundedRect: rect, cornerRadius: 3)
                                ctx.fill(rounded, with: .color(cellColor(level: p.day.level)))
                                if selectedDay?.date == p.day.date {
                                    ctx.stroke(
                                        Path(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 3),
                                        with: .color(Color.primary),
                                        lineWidth: 1.4
                                    )
                                }
                            }
                        }
                        .frame(width: gridWidth, height: gridHeight)
                        .contentShape(Rectangle())
                        .onTapGesture(coordinateSpace: .local) { location in
                            let col = Int(location.x / pitch)
                            let row = Int(location.y / pitch)
                            guard col >= 0, col < layout.weeks, row >= 0, row < 7 else { return }
                            if let tapped = layout.lookup[col * 7 + row] {
                                Haptics.selection()
                                withAnimation(.snappy) {
                                    selectedDay = tapped
                                }
                                onSelectDay?(tapped)
                            }
                        }
                    }
                }
                .defaultScrollAnchor(.trailing)
            }

            // Intensity legend
            HStack(spacing: 4) {
                Spacer()
                Text("少")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                ForEach(0..<5, id: \.self) { lvl in
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .fill(cellColor(level: lvl))
                        .frame(width: 11, height: 11)
                }
                Text("多")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func cellColor(level: Int) -> Color {
        if level <= 0 {
            return colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06)
        }
        switch level {
        case 1: return accentColor.opacity(0.28)
        case 2: return accentColor.opacity(0.50)
        case 3: return accentColor.opacity(0.75)
        default: return accentColor
        }
    }
}

// MARK: - 7. QuickQuestionScrubberBar

public struct ScrubberQuestionItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let index: Int
    public let label: String
    public let statusColor: Color
    public let hasDraft: Bool

    public init(id: String, index: Int, label: String, statusColor: Color, hasDraft: Bool = false) {
        self.id = id
        self.index = index
        self.label = label
        self.statusColor = statusColor
        self.hasDraft = hasDraft
    }
}

/// Interactive horizontal dot/pill progress strip for Practice Workspace & Fullscreen.
/// Supports tap and drag scrubbing with live tooltip bubble, haptic detents, and commit jump on release.
public struct QuickQuestionScrubberBar: View {
    public let items: [ScrubberQuestionItem]
    public let currentIndex: Int
    public let onSelectIndex: (Int) -> Void

    @State private var scrubbingIndex: Int? = nil
    @State private var scrubXRatio: CGFloat = 0

    public init(
        items: [ScrubberQuestionItem],
        currentIndex: Int,
        onSelectIndex: @escaping (Int) -> Void
    ) {
        self.items = items
        self.currentIndex = currentIndex
        self.onSelectIndex = onSelectIndex
    }

    private var activeIndex: Int {
        scrubbingIndex ?? currentIndex
    }

    public var body: some View {
        if items.isEmpty {
            EmptyView()
        } else {
            GeometryReader { geo in
                let width = max(40, geo.size.width)
                let count = items.count
                let tooltipItem: ScrubberQuestionItem? = scrubbingIndex.flatMap { idx in
                    (idx >= 0 && idx < count) ? items[idx] : nil
                }

                ZStack(alignment: .leading) {
                    Canvas(opaque: false, rendersAsynchronously: false) { ctx, size in
                        let horizontalPad: CGFloat = 6
                        let trackW = max(10, size.width - horizontalPad * 2)
                        let step = trackW / CGFloat(count)
                        let pillGap: CGFloat = count > 60 ? 1 : (count > 25 ? 2 : 3)
                        let baseW = max(2.5, min(18, step - pillGap))
                        let midY = size.height / 2

                        for i in 0..<count {
                            let item = items[i]
                            let isCurrent = (i == activeIndex)
                            let cx = horizontalPad + step * (CGFloat(i) + 0.5)
                            let w = isCurrent ? max(baseW + 3, min(22, step + 2)) : baseW
                            let h: CGFloat = isCurrent ? 12 : 7
                            let rect = CGRect(x: cx - w / 2, y: midY - h / 2, width: w, height: h)
                            let pill = Path(roundedRect: rect, cornerRadius: h / 2)

                            ctx.fill(pill, with: .color(isCurrent ? item.statusColor : item.statusColor.opacity(0.68)))
                            if isCurrent {
                                ctx.stroke(
                                    Path(roundedRect: rect.insetBy(dx: -1.5, dy: -1.5), cornerRadius: (h + 3) / 2),
                                    with: .color(Color.accentColor),
                                    lineWidth: 1.6
                                )
                            }

                            if item.hasDraft && step >= 5 {
                                let dotRect = CGRect(x: cx - 2, y: midY - h / 2 - 5, width: 4, height: 4)
                                ctx.fill(Path(ellipseIn: dotRect), with: .color(.orange))
                            }
                        }
                    }
                    .frame(height: 28)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .local)
                            .onChanged { value in
                                let clampedX = min(max(0, value.location.x), width)
                                let ratio = clampedX / width
                                let idx = min(count - 1, max(0, Int(floor(ratio * CGFloat(count)))))
                                scrubXRatio = ratio
                                if scrubbingIndex != idx {
                                    scrubbingIndex = idx
                                    Haptics.selection()
                                }
                            }
                            .onEnded { value in
                                let clampedX = min(max(0, value.location.x), width)
                                let ratio = clampedX / width
                                let idx = min(count - 1, max(0, Int(floor(ratio * CGFloat(count)))))
                                scrubbingIndex = nil
                                if idx != currentIndex {
                                    Haptics.light()
                                }
                                onSelectIndex(idx)
                            }
                    )

                    if let tip = tooltipItem {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(tip.statusColor)
                                .frame(width: 7, height: 7)
                            Text("#\(tip.index + 1) · \(tip.label)")
                                .font(.caption2.bold().monospacedDigit())
                                .lineLimit(1)
                            if tip.hasDraft {
                                Image(systemName: "pencil.tip")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.orange)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.6))
                        .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
                        .fixedSize()
                        .position(
                            x: min(max(76, scrubXRatio * width), max(76, width - 76)),
                            y: -14
                        )
                        .allowsHitTesting(false)
                        .transition(.opacity)
                    }
                }
            }
            .frame(height: 28)
        }
    }
}

// MARK: - 8. ShortcutCheatSheetHUD

/// Translucent glass overlay displaying iPadOS hardware keyboard shortcuts grouped into 3 columns.
/// Dismissible via Esc, Close button, or tapping outside.
public struct ShortcutCheatSheetHUD: View {
    @Binding public var isPresented: Bool
    @Environment(\.horizontalSizeClass) private var hSizeClass

    public init(isPresented: Binding<Bool>) {
        self._isPresented = isPresented
    }

    private struct ShortcutRow: Identifiable {
        let id = UUID()
        let keys: String
        let title: String
    }

    private let navShortcuts: [ShortcutRow] = [
        ShortcutRow(keys: "⌘ 1", title: "Timer 计时工作区"),
        ShortcutRow(keys: "⌘ 2", title: "数学 Drill 工作区"),
        ShortcutRow(keys: "⌘ 3", title: "892 专业课工作区"),
        ShortcutRow(keys: "⌘ K", title: "全局搜索"),
        ShortcutRow(keys: "⌘ ,", title: "系统设置与缓存"),
        ShortcutRow(keys: "← / →", title: "上一题 / 下一题"),
        ShortcutRow(keys: "M / N", title: "标记掌握 / 待复习"),
        ShortcutRow(keys: "U / F", title: "撤销判题 / 收藏题目"),
    ]

    private let pencilShortcuts: [ShortcutRow] = [
        ShortcutRow(keys: "双击笔身", title: "切换画笔 / 橡皮擦"),
        ShortcutRow(keys: "挤压 (Pro)", title: "呼出快速工具盘"),
        ShortcutRow(keys: "P", title: "切换手写层 / 草稿纸"),
        ShortcutRow(keys: "Z / ⇧Z", title: "撤销 / 重做笔迹"),
        ShortcutRow(keys: "长按笔画", title: "智能几何图形吸附"),
        ShortcutRow(keys: "双指捏合", title: "缩放题面与公式"),
    ]

    private let viewShortcuts: [ShortcutRow] = [
        ShortcutRow(keys: "⌘ /", title: "显示 / 隐藏本速查表"),
        ShortcutRow(keys: "Space / A", title: "展开或收起标准解析"),
        ShortcutRow(keys: "Q", title: "当前题单滚动预览"),
        ShortcutRow(keys: "Esc", title: "关闭弹层 / 退出全屏"),
        ShortcutRow(keys: "分屏窗口", title: "独立窗口并排对照题目"),
    ]

    public var body: some View {
        if isPresented {
            ZStack {
                Color.black.opacity(0.32)
                    .ignoresSafeArea()
                    .onTapGesture {
                        dismissHUD()
                    }

                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        HStack(spacing: 8) {
                            IconBadgeView(systemImage: "command", color: .accentColor, size: 30)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("快捷键与手写速查")
                                    .font(.headline)
                                Text("iPadOS 外接键盘 & Apple Pencil")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Button {
                            dismissHUD()
                        } label: {
                            Label("关闭", systemImage: "xmark")
                                .labelStyle(.iconOnly)
                                .font(.subheadline.weight(.semibold))
                                .padding(8)
                                .background(Color.primary.opacity(0.08), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut(.escape, modifiers: [])
                        .ipadHover()
                    }

                    let columns: [GridItem] = hSizeClass == .regular
                        ? [GridItem(.flexible(), spacing: 20), GridItem(.flexible(), spacing: 20), GridItem(.flexible(), spacing: 20)]
                        : [GridItem(.flexible())]

                    ScrollView {
                        LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
                            shortcutColumn(title: "导航与判题", icon: "arrow.left.arrow.right", color: .blue, rows: navShortcuts)
                            shortcutColumn(title: "手写与图形", icon: "pencil.tip.crop.circle", color: .orange, rows: pencilShortcuts)
                            shortcutColumn(title: "视图与多任务", icon: "rectangle.split.2x1", color: .indigo, rows: viewShortcuts)
                        }
                    }
                    .frame(maxHeight: hSizeClass == .regular ? 360 : 440)
                }
                .padding(22)
                .frame(maxWidth: hSizeClass == .regular ? 820 : 380)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.8)
                )
                .shadow(color: .black.opacity(0.22), radius: 24, y: 10)
                .padding(24)
                .transition(.scale(scale: 0.96).combined(with: .opacity))
            }
            .zIndex(999)
        }
    }

    private func dismissHUD() {
        Haptics.light()
        withAnimation(.snappy) {
            isPresented = false
        }
    }

    private func shortcutColumn(title: String, icon: String, color: Color, rows: [ShortcutRow]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(color)
                Text(title)
                    .font(.subheadline.weight(.semibold))
            }
            Divider()
            ForEach(rows) { row in
                HStack(spacing: 8) {
                    Text(row.title)
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(row.keys)
                        .font(.caption2.weight(.semibold).monospaced())
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}
