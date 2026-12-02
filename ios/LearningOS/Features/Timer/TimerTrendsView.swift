import Charts
import SwiftUI

public struct TimerTrendsView: View {
    @State private var overview: DashboardOverview?
    @State private var rangeDays: Int = 30
    @State private var chartKind: String = "duration" // duration | start_time
    @State private var isLoading: Bool = false
    @State private var selectedDurationDate: String? = nil
    @State private var selectedStartDate: String? = nil

    public init() {}

    private struct StartTimePoint: Identifiable {
        let id: String
        let date: String
        let shortDate: String
        let firstStart: String
        let hourVal: Double
    }

    public var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                OfflineStatusBanner()

                Picker("时间范围", selection: $rangeDays) {
                    Text("7 天").tag(7)
                    Text("30 天").tag(30)
                    Text("60 天").tag(60)
                    Text("180 天").tag(180)
                }
                .pickerStyle(.segmented)
                .onChange(of: rangeDays) { _, _ in
                    selectedDurationDate = nil
                    selectedStartDate = nil
                    Haptics.selection()
                }

                if let ov = overview {
                    summaryStrip(ov)
                    chartCard(ov)
                    subjectBreakdownCard(ov)
                    weeklyMonthlyCard(ov)
                    topTagsAndTasksCard(ov)
                } else if isLoading {
                    ProgressView("正在加载趋势数据…").padding(.top, 48)
                }
            }
            .padding(16)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("学习趋势")
        .refreshable { await load() }
        .task { await load() }
        .onChange(of: selectedDurationDate) { oldVal, newVal in
            if newVal != nil, newVal != oldVal {
                Haptics.selection()
            }
        }
        .onChange(of: selectedStartDate) { oldVal, newVal in
            if newVal != nil, newVal != oldVal {
                Haptics.selection()
            }
        }
    }

    private func filteredHeatmap(_ ov: DashboardOverview) -> [TimerHeatmapCell] {
        let past = ov.heatmap.filter { $0.isFuture != true }
        return Array(past.suffix(rangeDays))
    }

    private func summaryStrip(_ ov: DashboardOverview) -> some View {
        AdaptiveGlassCard {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130))], spacing: 12) {
                statBox("总有效时长", LearningTime.formatMinutes(ov.summary.totalMinutes))
                statBox("总学习次数", "\(ov.summary.sessionCount)")
                statBox("5h 达标天数", "\(ov.summary.fiveHourDays) 天")
                statBox("平均首启", ov.summary.averageStartTime ?? "--")
            }
        }
    }

    private func statBox(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.bold().monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func chartCard(_ ov: DashboardOverview) -> some View {
        let cells = filteredHeatmap(ov)
        let selectedCell = selectedDurationDate.flatMap { key in
            cells.first(where: { String($0.date.suffix(5)) == key })
        }

        let startPoints: [StartTimePoint] = Array((ov.dailyStartTimes ?? []).suffix(rangeDays)).compactMap { s in
            guard let h = parseClockHours(s.firstStart) else { return nil }
            return StartTimePoint(
                id: s.date,
                date: s.date,
                shortDate: String(s.date.suffix(5)),
                firstStart: s.firstStart,
                hourVal: h
            )
        }
        let selectedStart = selectedStartDate.flatMap { key in
            startPoints.first(where: { $0.shortDate == key })
        }

        return AdaptiveGlassCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(chartKind == "duration" ? "每日有效时长（小时）" : "每日首次开始时间")
                        .font(.headline)
                    Spacer()
                    Picker("图表", selection: $chartKind) {
                        Text("时长").tag("duration")
                        Text("首启").tag("start_time")
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 120)
                    .onChange(of: chartKind) { _, _ in
                        selectedDurationDate = nil
                        selectedStartDate = nil
                        Haptics.selection()
                    }
                }

                if chartKind == "duration" {
                    Chart {
                        ForEach(cells) { c in
                            let label = String(c.date.suffix(5))
                            let isSelected = (selectedDurationDate == label)
                            BarMark(
                                x: .value("日期", label),
                                y: .value("小时", Double(c.minutes) / 60.0)
                            )
                            .foregroundStyle(
                                isSelected
                                    ? Color.indigo
                                    : (c.minutes >= 300 ? Color.accentColor : Color.secondary.opacity(0.45))
                            )
                            .cornerRadius(4)
                        }

                        RuleMark(y: .value("5h 目标", 5.0))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 4]))
                            .foregroundStyle(.orange)

                        if let sel = selectedCell {
                            let label = String(sel.date.suffix(5))
                            RuleMark(x: .value("日期", label))
                                .foregroundStyle(Color.accentColor.opacity(0.35))
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                                .annotation(
                                    position: .top,
                                    spacing: 4,
                                    overflowResolution: .init(x: .fit(to: .chart), y: .disabled)
                                ) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(sel.date)
                                            .font(.caption2.bold().monospacedDigit())
                                        Text("\(LearningTime.formatMinutes(sel.minutes)) · \(sel.sessions) 次")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.tint)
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
                    .chartXSelection(value: $selectedDurationDate)
                    .frame(height: 224)
                } else {
                    Chart {
                        ForEach(startPoints) { pt in
                            LineMark(
                                x: .value("日期", pt.shortDate),
                                y: .value("时间", pt.hourVal)
                            )
                            .foregroundStyle(.teal)
                            .interpolationMethod(.catmullRom)

                            PointMark(
                                x: .value("日期", pt.shortDate),
                                y: .value("时间", pt.hourVal)
                            )
                            .foregroundStyle(selectedStart?.id == pt.id ? Color.accentColor : Color.teal)
                            .symbolSize(selectedStart?.id == pt.id ? 64 : 32)
                        }

                        if let sel = selectedStart {
                            RuleMark(x: .value("日期", sel.shortDate))
                                .foregroundStyle(Color.teal.opacity(0.4))
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                                .annotation(
                                    position: .top,
                                    spacing: 4,
                                    overflowResolution: .init(x: .fit(to: .chart), y: .disabled)
                                ) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(sel.date)
                                            .font(.caption2.bold().monospacedDigit())
                                        Text("首次启动 \(sel.firstStart)")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.teal)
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
                    .chartXSelection(value: $selectedStartDate)
                    .chartYScale(domain: 5...15)
                    .frame(height: 224)
                }
            }
        }
    }

    private func subjectBreakdownCard(_ ov: DashboardOverview) -> some View {
        let total = ov.subjectTotals.reduce(0) { $0 + $1.minutes }
        let safeTotal = max(1, total)
        let segments: [MasteryBarSegment] = ov.subjectTotals.map { st in
            MasteryBarSegment(
                id: st.subject,
                label: StudySubject(rawValue: st.subject)?.displayName ?? st.subject,
                count: st.minutes,
                color: subjectColor(st.subject)
            )
        }

        return AdaptiveGlassCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("科目累计分布").font(.headline)
                    Spacer()
                    Text(LearningTime.formatMinutes(total))
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.secondary)
                }

                HStack(alignment: .center, spacing: 16) {
                    MasteryDonutView(
                        segments: segments,
                        centerTitle: LearningTime.formatMinutes(total),
                        centerSubtitle: "累计总计",
                        diameter: 104,
                        showLegend: false
                    )
                    .fixedSize()

                    VStack(spacing: 9) {
                        ForEach(ov.subjectTotals) { st in
                            let color = subjectColor(st.subject)
                            let ratio = Double(st.minutes) / Double(safeTotal)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(color)
                                        .frame(width: 7, height: 7)
                                    Text(StudySubject(rawValue: st.subject)?.displayName ?? st.subject)
                                        .font(.caption.weight(.medium))
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    Text("\(LearningTime.formatMinutes(st.minutes)) · \(Int((ratio * 100).rounded()))%")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Color.primary.opacity(0.08))
                                        Capsule()
                                            .fill(color)
                                            .frame(width: max(4, geo.size.width * ratio))
                                    }
                                }
                                .frame(height: 6)
                            }
                        }
                    }
                }
            }
        }
    }

    private func weeklyMonthlyCard(_ ov: DashboardOverview) -> some View {
        AdaptiveGlassCard {
            VStack(alignment: .leading, spacing: 14) {
                if let weekly = ov.weeklyTotals, !weekly.isEmpty {
                    let recentWeeks = Array(weekly.suffix(6))
                    Text("近 6 周汇总（小时）").font(.headline)
                    Chart(recentWeeks) { w in
                        BarMark(
                            x: .value("周始", String(w.weekStart.suffix(5))),
                            y: .value("小时", Double(w.minutes) / 60.0)
                        )
                        .foregroundStyle(Color.accentColor.gradient)
                        .cornerRadius(5)
                        .annotation(position: .top) {
                            Text(String(format: "%.1fh", Double(w.minutes) / 60.0))
                                .font(.system(size: 9.5, weight: .semibold, design: .rounded).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(height: 132)

                    ForEach(recentWeeks) { w in
                        HStack {
                            Text("周始 \(w.weekStart)").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Text(LearningTime.formatMinutes(w.minutes)).font(.caption.monospacedDigit().weight(.semibold))
                        }
                    }
                }

                if let monthly = ov.monthlyTotals, !monthly.isEmpty {
                    let recentMonths = Array(monthly.suffix(6))
                    Divider()
                    Text("近 6 月汇总（小时）").font(.headline)
                    Chart(recentMonths) { m in
                        BarMark(
                            x: .value("月份", String(m.month.suffix(5))),
                            y: .value("小时", Double(m.minutes) / 60.0)
                        )
                        .foregroundStyle(Color.indigo.gradient)
                        .cornerRadius(5)
                        .annotation(position: .top) {
                            Text(String(format: "%.0fh", Double(m.minutes) / 60.0))
                                .font(.system(size: 9.5, weight: .semibold, design: .rounded).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(height: 132)

                    ForEach(recentMonths) { m in
                        HStack {
                            Text(m.month).font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Text(LearningTime.formatMinutes(m.minutes)).font(.caption.monospacedDigit().weight(.semibold))
                        }
                    }
                }
            }
        }
    }

    private func topTagsAndTasksCard(_ ov: DashboardOverview) -> some View {
        AdaptiveGlassCard {
            VStack(alignment: .leading, spacing: 12) {
                if let tags = ov.tagTotals, !tags.isEmpty {
                    Text("高频标签 Top 10").font(.headline)
                    ForEach(tags.prefix(10)) { t in
                        HStack {
                            Text(t.name)
                            Spacer()
                            Text("\(LearningTime.formatMinutes(t.minutes)) · \(t.sessions)次")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                if let tasks = ov.taskTotals, !tasks.isEmpty {
                    Divider()
                    Text("高频任务 Top 10").font(.headline)
                    ForEach(tasks.prefix(10)) { t in
                        HStack {
                            Text(t.path).lineLimit(1)
                            Spacer()
                            Text(LearningTime.formatMinutes(t.minutes))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private func subjectColor(_ raw: String) -> Color {
        switch raw {
        case "math": return .blue
        case "major": return .indigo
        case "english": return .teal
        case "training": return .orange
        default: return .accentColor
        }
    }

    private func parseClockHours(_ hhmm: String) -> Double? {
        let parts = hhmm.split(separator: ":")
        guard parts.count >= 2, let h = Double(parts[0]), let m = Double(parts[1]) else { return nil }
        return h + m / 60.0
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        let scope = "\(APIClient.shared.cacheScopePrefix)|timer"
        if overview == nil, let cached = await SQLiteStore.shared.loadCodable(DashboardOverview.self, scope: scope, key: "overview_180") {
            overview = cached
        }
        if let fresh = try? await APIClient.shared.request(
            DashboardOverview.self,
            path: "/api/dashboard/overview/",
            queryItems: [URLQueryItem(name: "days", value: "180")]
        ) {
            overview = fresh
            await SQLiteStore.shared.saveCodable(fresh, scope: scope, key: "overview_180")
        }
    }
}
