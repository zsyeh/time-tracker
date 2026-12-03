import Charts
import SwiftUI

public struct TimerTrendsView: View {
    @State private var overview: DashboardOverview?
    @State private var rangeDays: Int = 30
    @State private var chartKind: String = "duration" // duration | start_time
    @State private var isLoading: Bool = false

    public init() {}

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
                }

                if chartKind == "duration" {
                    Chart {
                        ForEach(cells) { c in
                            BarMark(
                                x: .value("日期", String(c.date.suffix(5))),
                                y: .value("小时", Double(c.minutes) / 60.0)
                            )
                            .foregroundStyle(c.minutes >= 300 ? Color.accentColor : Color.secondary.opacity(0.45))
                            .cornerRadius(4)
                        }
                        RuleMark(y: .value("5h 目标", 5.0))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 4]))
                            .foregroundStyle(.orange)
                    }
                    .frame(height: 220)
                } else {
                    let starts = (ov.dailyStartTimes ?? []).suffix(rangeDays)
                    Chart(Array(starts)) { s in
                        if let hourVal = parseClockHours(s.firstStart) {
                            LineMark(
                                x: .value("日期", String(s.date.suffix(5))),
                                y: .value("时间", hourVal)
                            )
                            .foregroundStyle(.teal)
                            .interpolationMethod(.catmullRom)
                            PointMark(
                                x: .value("日期", String(s.date.suffix(5))),
                                y: .value("时间", hourVal)
                            )
                            .foregroundStyle(.teal)
                        }
                    }
                    .chartYScale(domain: 5...15)
                    .frame(height: 220)
                }
            }
        }
    }

    private func subjectBreakdownCard(_ ov: DashboardOverview) -> some View {
        AdaptiveGlassCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("科目累计分布").font(.headline)
                let total = max(1, ov.subjectTotals.reduce(0) { $0 + $1.minutes })
                ForEach(ov.subjectTotals) { st in
                    HStack {
                        Text(StudySubject(rawValue: st.subject)?.displayName ?? st.subject)
                            .frame(width: 96, alignment: .leading)
                        ProgressView(value: Double(st.minutes) / Double(total))
                        Text(LearningTime.formatMinutes(st.minutes))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 64, alignment: .trailing)
                    }
                }
            }
        }
    }

    private func weeklyMonthlyCard(_ ov: DashboardOverview) -> some View {
        AdaptiveGlassCard {
            VStack(alignment: .leading, spacing: 12) {
                if let weekly = ov.weeklyTotals, !weekly.isEmpty {
                    Text("近 6 周汇总").font(.headline)
                    ForEach(weekly.suffix(6)) { w in
                        HStack {
                            Text("周始 \(w.weekStart)").font(.subheadline)
                            Spacer()
                            Text(LearningTime.formatMinutes(w.minutes)).font(.subheadline.monospacedDigit())
                        }
                    }
                }
                if let monthly = ov.monthlyTotals, !monthly.isEmpty {
                    Divider()
                    Text("近 6 月汇总").font(.headline)
                    ForEach(monthly.suffix(6)) { m in
                        HStack {
                            Text(m.month).font(.subheadline)
                            Spacer()
                            Text(LearningTime.formatMinutes(m.minutes)).font(.subheadline.monospacedDigit())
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
