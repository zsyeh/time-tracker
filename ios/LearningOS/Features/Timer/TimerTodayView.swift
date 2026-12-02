import Charts
import SwiftUI

public struct TimerTodayView: View {
    @Bindable public var sessionStore: AppSessionStore

    @State private var overview: DashboardOverview?
    @State private var completionOptions: CompletionOptionsResponse?
    @State private var isLoading: Bool = false
    @State private var errorMessage: String?
    @State private var showPresetPicker: Bool = false
    @State private var showFinishSheet: Bool = false
    @State private var showDiscardPrecheckAlert: Bool = false
    @State private var discardPrecheckMessage: String = ""
    @State private var discardNoticeMessage: String?
    @State private var showAbandonAlert: Bool = false
    @State private var selectedHeatmapDay: TimerHeatmapCell?
    @State private var daySessions: [StudySession] = []
    @State private var showGlobalSearch: Bool = false

    public init(sessionStore: AppSessionStore) {
        self.sessionStore = sessionStore
    }

    public var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                OfflineStatusBanner()

                if let discardNoticeMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "info.circle.fill").foregroundStyle(.orange)
                        Text(discardNoticeMessage).font(.footnote)
                        Spacer()
                        Button { self.discardNoticeMessage = nil } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                    }
                    .padding(12)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                }

                if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                if let overview {
                    countdownBanner(overview)
                    activeSessionCard(overview)
                    if overview.sprintAvailable == true {
                        sprintPanel(overview)
                    }
                    if overview.sprintProgress == nil {
                        standardProgressGrid(overview)
                    }
                    todaySubjectsCard(overview)
                    activityHeatmapCard(overview)
                } else if isLoading {
                    ProgressView("正在加载今日仪表盘…")
                        .padding(.top, 64)
                } else {
                    ContentUnavailableView("暂无数据", systemImage: "timer", description: Text("下拉刷新以连接主库同步今日学习数据"))
                }
            }
            .padding(16)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("今日计时")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    showGlobalSearch = true
                } label: {
                    Image(systemName: "magnifyingglass")
                }
                .keyboardShortcut("k", modifiers: .command)

                Button {
                    Task { await loadOverview() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
            }
        }
        .refreshable { await loadOverview() }
        .task {
            await loadOverview()
            // Exact Web parity: silent 30s auto-refresh while on Today dashboard
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard !Task.isCancelled else { break }
                await loadOverview(silent: true)
            }
        }
        .sheet(isPresented: $showPresetPicker) {
            TaskPresetPickerSheet(presets: completionOptions?.presets ?? []) { preset in
                Task { await startSession(subject: nil, presetId: preset.id) }
            }
        }
        .sheet(isPresented: $showFinishSheet) {
            if let active = overview?.activeSession ?? sessionStore.activeSession {
                FinishSessionSheet(
                    session: active,
                    options: completionOptions,
                    sprintMode: overview?.sprintProgress != nil
                ) { payload in
                    Task { await finishSession(sessionId: active.id, payload: payload) }
                }
            }
        }
        .sheet(item: $selectedHeatmapDay) { cell in
            DayTimelineSheet(day: cell, sessions: daySessions)
        }
        .sheet(isPresented: $showGlobalSearch) {
            NavigationStack {
                TimerGlobalSearchView(showCloseButton: true)
            }
        }
        .alert("标准模式时长校验提醒", isPresented: $showDiscardPrecheckAlert) {
            Button("继续计时", role: .cancel) {}
            Button("仍然提交（将作废）", role: .destructive) {
                if let active = overview?.activeSession ?? sessionStore.activeSession {
                    Task {
                        await finishSession(sessionId: active.id, payload: ["efficiency_grade": "A", "title": "", "details": ""])
                    }
                }
            }
        } message: {
            Text(discardPrecheckMessage)
        }
        .alert("确定放弃当前计时？", isPresented: $showAbandonAlert) {
            Button("取消", role: .cancel) {}
            Button("放弃并删除", role: .destructive) {
                if let active = overview?.activeSession ?? sessionStore.activeSession {
                    Task { await abandonSession(sessionId: active.id) }
                }
            }
        } message: {
            Text("该进行中的学习记录将被永久删除，不会计入今日时长。")
        }
    }

    // MARK: - Sections

    private func countdownBanner(_ ov: DashboardOverview) -> some View {
        AdaptiveGlassCard {
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(ov.privateDisplay?.countdownLabel ?? "考研冲刺倒计时")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(ov.calendar.daysUntilExam)")
                            .font(.system(size: 36, weight: .bold, design: .rounded))
                            .foregroundStyle(.tint)
                        Text("天 · 考试日 \(ov.calendar.examDate)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    if let content = ov.privateDisplay?.homepageContent, !content.isEmpty {
                        Text(content)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
        }
    }

    private func activeSessionCard(_ ov: DashboardOverview) -> some View {
        let active = ov.activeSession ?? sessionStore.activeSession
        return AdaptiveGlassCard {
            if let active {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Label(active.isPaused == true ? "已暂停" : "专注计时中", systemImage: active.isPaused == true ? "pause.circle.fill" : "record.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(active.isPaused == true ? .orange : .green)
                        Spacer()
                        if let d = active.disturbanceCount, d > 0 {
                            Label("干扰 \(d)", systemImage: "bolt.slash")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.orange)
                        }
                    }

                    Text(active.displayTitle)
                        .font(.title3.bold())

                    HStack(spacing: 12) {
                        Label("开始于 \(LearningTime.formatTimeOnly(active.startTime))", systemImage: "clock")
                        Text("· 实时计时已隐藏（完成后显示）")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)

                    HStack(spacing: 10) {
                        if ov.sprintProgress != nil {
                            Button {
                                Haptics.light()
                                Task { await togglePause(session: active) }
                            } label: {
                                Label(active.isPaused == true ? "继续" : "暂停", systemImage: active.isPaused == true ? "play.fill" : "pause.fill")
                            }
                            .buttonStyle(.bordered)
                            .ipadHover()
                        }

                        Button {
                            Haptics.light()
                            handleFinishButtonTap(active: active, isSprintMode: ov.sprintProgress != nil)
                        } label: {
                            Label("完成并复盘", systemImage: "checkmark.circle.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .ipadHover()

                        Button(role: .destructive) {
                            Haptics.warning()
                            showAbandonAlert = true
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.bordered)
                        .ipadHover()
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("开始专注学习")
                            .font(.headline)
                        Spacer()
                        Button {
                            Haptics.light()
                            Task {
                                await ensureCompletionOptions()
                                showPresetPicker = true
                            }
                        } label: {
                            Label("选择任务树", systemImage: "list.bullet.indent")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .ipadHover()
                    }

                    if let shortcuts = ov.taskShortcuts, !shortcuts.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(shortcuts) { sc in
                                    Button {
                                        Haptics.medium()
                                        Task { await startSession(subject: nil, presetId: sc.id) }
                                    } label: {
                                        Text(sc.label ?? sc.name)
                                            .font(.caption.weight(.medium))
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 7)
                                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                    .ipadHover()
                                }
                            }
                        }
                    }

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        ForEach(StudySubject.allCases) { subj in
                            let tint = subjectColor(subj)
                            Button {
                                Haptics.medium()
                                Task { await startSession(subject: subj.rawValue, presetId: nil) }
                            } label: {
                                HStack(spacing: 10) {
                                    IconBadgeView(systemImage: subj.systemImage, color: tint, size: 32)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(subj.displayName)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Text("点击开始")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(10)
                                .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .ipadLiftHover()
                        }
                    }
                }
            }
        }
    }

    private func sprintPanel(_ ov: DashboardOverview) -> some View {
        let isSprint = ov.sprintProgress != nil
        return AdaptiveGlassCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ov.sprintProgress?.name ?? "最后 20 天冲刺目标")
                            .font(.headline)
                        if let sp = ov.sprintProgress {
                            Text("第 \(sp.dayIndex)/\(sp.days) 天 · 每日 681m · 累计目标 227h")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Picker("计划", selection: Binding(
                        get: { isSprint ? "sprint20" : "standard" },
                        set: { newMode in
                            Task {
                                await sessionStore.updatePreference(
                                    key: "timer.goal_plan",
                                    value: ["mode": newMode, "start_date": sessionStore.sprintStartDate]
                                )
                                await loadOverview()
                            }
                        }
                    )) {
                        Text("标准").tag("standard")
                        Text("20天冲刺").tag("sprint20")
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 150)
                }

                if let sp = ov.sprintProgress {
                    let todayPct = sp.today.completionPercent ?? 0
                    HStack(spacing: 16) {
                        ZStack {
                            ProgressRingView(progress: todayPct / 100.0, tint: sp.today.complete ? .green : .accentColor, lineWidth: 9)
                            Text("\(Int(todayPct.rounded()))%")
                                .font(.caption.bold().monospacedDigit())
                        }
                        .frame(width: 64, height: 64)

                        VStack(alignment: .leading, spacing: 4) {
                            Text("今日净学习 \(LearningTime.formatMinutes(sp.today.creditedMinutes))")
                                .font(.subheadline.weight(.semibold))
                            Text("目标 \(LearningTime.formatMinutes(sp.dailyTargetMinutes)) · 剩余 \(LearningTime.formatMinutes(sp.today.remainingMinutes ?? 0))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if sp.today.extraMinutes > 0 {
                                Text("额外计时（作文/错题订正）：+\(LearningTime.formatMinutes(sp.today.extraMinutes))")
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                            }
                        }
                        Spacer(minLength: 0)
                    }

                    if let subjects = sp.today.subjects {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                            ForEach(subjects) { s in
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text(s.label).font(.caption.weight(.semibold))
                                        Spacer()
                                        Text("\(Int(s.baseMinutes.rounded()))/\(Int(s.targetMinutes.rounded()))m")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                    ProgressView(value: min(1.0, s.completionPercent / 100.0))
                                        .tint(s.remainingMinutes <= 0.1 ? .green : .accentColor)
                                    if let task = s.task, !task.isEmpty {
                                        Text(task).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                }
                                .padding(10)
                                .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
                            }
                        }
                    }

                    Divider()

                    HStack {
                        Text("冲刺起始日")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        DatePicker(
                            "",
                            selection: Binding(
                                get: { parseISODate(sessionStore.sprintStartDate) ?? Date() },
                                set: { newDate in
                                    let iso = formatISODate(newDate)
                                    sessionStore.sprintStartDate = iso
                                    Task {
                                        await sessionStore.updatePreference(
                                            key: "timer.goal_plan",
                                            value: ["mode": "sprint20", "start_date": iso]
                                        )
                                        await loadOverview()
                                    }
                                }
                            ),
                            displayedComponents: .date
                        )
                        .labelsHidden()
                        .controlSize(.small)
                    }

                    HStack {
                        Text("20 天累计 \(LearningTime.formatMinutes(sp.cumulative.creditedMinutes)) / 227h")
                            .font(.caption.weight(.semibold))
                        Spacer()
                        Text("达标 \(sp.cumulative.completedDays) 天 · \(Int(sp.cumulative.completionPercent.rounded()))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    ProgressView(value: min(1.0, sp.cumulative.completionPercent / 100.0))
                        .tint(.indigo)

                    if let calendar = sp.calendar, !calendar.isEmpty {
                        Divider()
                        SprintBurndownAndStackedChart(
                            days: calendar,
                            totalGoalMinutes: sp.cumulative.targetMinutes > 0
                                ? sp.cumulative.targetMinutes
                                : Double(max(1, sp.days) * max(1, sp.dailyTargetMinutes)),
                            dailyTargetMinutes: Double(sp.dailyTargetMinutes),
                            currentDayIndex: sp.dayIndex
                        )
                    }
                }
            }
        }
    }

    private func standardProgressGrid(_ ov: DashboardOverview) -> some View {
        let mathMinutes = ov.todaySubjectTotals.first(where: { $0.subject == "math" })?.minutes ?? 0
        return AdaptiveGlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("今日进度")
                        .font(.headline)
                    Spacer()
                    Text("\(LearningTime.formatMinutes(ov.today.minutes)) / \(LearningTime.formatMinutes(ov.dailyTarget.minutes))")
                        .font(.subheadline.monospacedDigit().bold())
                }
                ProgressView(value: min(1.0, Double(ov.today.minutes) / max(1.0, ov.dailyTarget.minutes)))

                // Math >= 4h (240m) daily minimum bar (Web parity)
                HStack {
                    Text("数学保底 (≥4h)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(LearningTime.formatMinutes(mathMinutes)) / 4h")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(mathMinutes >= 240 ? .green : .blue)
                }
                ProgressView(value: min(1.0, Double(mathMinutes) / 240.0))
                    .tint(mathMinutes >= 240 ? .green : .blue)

                HStack(spacing: 16) {
                    metricPill("今日次数", "\(ov.today.sessions)")
                    metricPill("首次开始", ov.today.firstStart ?? "--")
                    metricPill("连续天数", "\(ov.summary.currentStreak)d")
                    metricPill("5h达标", "\(ov.summary.fiveHourDays)d")
                }
            }
        }
    }

    private func metricPill(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.subheadline.weight(.semibold).monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func todaySubjectsCard(_ ov: DashboardOverview) -> some View {
        let totalToday = ov.todaySubjectTotals.reduce(0) { $0 + $1.minutes }
        let donutSegments: [MasteryBarSegment] = ov.todaySubjectTotals.map { item in
            let subj = StudySubject(rawValue: item.subject)
            return MasteryBarSegment(
                id: item.subject,
                label: subj?.displayName ?? item.subject,
                count: item.minutes,
                color: subj.map(subjectColor) ?? .accentColor
            )
        }
        return AdaptiveGlassCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("今日各科分布")
                        .font(.headline)
                    Spacer()
                    Text(LearningTime.formatMinutes(totalToday))
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.secondary)
                }

                HStack(alignment: .center, spacing: 16) {
                    ZStack {
                        let nonZero = donutSegments.filter { $0.count > 0 }
                        if nonZero.isEmpty {
                            Circle()
                                .stroke(Color.primary.opacity(0.10), lineWidth: 14)
                                .padding(7)
                        } else {
                            Chart(nonZero) { seg in
                                SectorMark(
                                    angle: .value("分钟", seg.count),
                                    innerRadius: .ratio(0.64),
                                    angularInset: 2
                                )
                                .foregroundStyle(seg.color)
                                .cornerRadius(4)
                            }
                            .chartLegend(.hidden)
                        }
                        VStack(spacing: 1) {
                            Text(LearningTime.formatMinutes(totalToday))
                                .font(.caption.bold().monospacedDigit())
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                            Text("今日净学")
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 8)
                    }
                    .frame(width: 96, height: 96)

                    VStack(spacing: 9) {
                        let maxMin = max(60, ov.todaySubjectTotals.map(\.minutes).max() ?? 60)
                        ForEach(ov.todaySubjectTotals) { item in
                            let subj = StudySubject(rawValue: item.subject)
                            let tint = subj.map(subjectColor) ?? .accentColor
                            let pct = totalToday > 0 ? Int((Double(item.minutes) / Double(totalToday) * 100.0).rounded()) : 0
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(tint)
                                        .frame(width: 7, height: 7)
                                    Text(subj?.displayName ?? item.subject)
                                        .font(.caption.weight(.medium))
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    Text("\(LearningTime.formatMinutes(item.minutes)) (\(pct)%)")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                ProgressView(value: Double(item.minutes) / Double(maxMin))
                                    .tint(tint)
                            }
                        }
                    }
                }
            }
        }
    }

    private func activityHeatmapCard(_ ov: DashboardOverview) -> some View {
        let cells = Array(ov.heatmap.suffix(112))
        return AdaptiveGlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("学习热图（点击日期查看 24h 时间轴）")
                        .font(.headline)
                    Spacer()
                    Text("近 \(cells.count) 天")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 14), spacing: 4) {
                    ForEach(cells) { cell in
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(heatmapColor(for: cell))
                            .frame(height: 18)
                            .overlay(
                                RoundedRectangle(cornerRadius: 4)
                                    .strokeBorder(cell.isExamDay == true ? Color.red : .clear, lineWidth: 1.5)
                            )
                            .onTapGesture {
                                guard cell.isFuture != true else { return }
                                Task { await openDayTimeline(cell) }
                            }
                    }
                }
            }
        }
    }

    private func subjectColor(_ subj: StudySubject) -> Color {
        switch subj {
        case .math: return .blue
        case .major: return .indigo
        case .english: return .teal
        case .training: return .orange
        }
    }

    private func heatmapColor(for cell: TimerHeatmapCell) -> Color {
        if cell.isFuture == true { return Color.primary.opacity(0.03) }
        if cell.minutes >= 600 { return Color.indigo }
        if cell.minutes >= 480 { return Color.green }
        switch cell.level {
        case 4: return Color.green.opacity(0.82)
        case 2: return Color.green.opacity(0.48)
        case 1: return Color.green.opacity(0.24)
        default: return Color.primary.opacity(0.07)
        }
    }

    // MARK: - Data Actions

    private func handleFinishButtonTap(active: StudySession, isSprintMode: Bool) {
        if !isSprintMode, let startDate = ISO8601DateParser.parse(active.startTime) {
            let elapsedSeconds = Date().timeIntervalSince(startDate)
            if elapsedSeconds < 25 * 60 {
                let mins = max(0, Int(elapsedSeconds / 60))
                discardPrecheckMessage = "本次已计时约 \(mins) 分钟，未满标准模式最低 25 分钟阈值；直接提交将自动作废且不计入今日有效时长。"
                showDiscardPrecheckAlert = true
                return
            }
            if elapsedSeconds > 12 * 3600 {
                discardPrecheckMessage = "本次计时已超过 12 小时上限；标准模式下提交将自动作废，建议确认后再提交。"
                showDiscardPrecheckAlert = true
                return
            }
        }
        Task {
            await ensureCompletionOptions()
            showFinishSheet = true
        }
    }

    private func parseISODate(_ raw: String) -> Date? {
        let f = DateFormatter()
        f.timeZone = LearningTime.shanghai
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: raw)
    }

    private func formatISODate(_ date: Date) -> String {
        let f = DateFormatter()
        f.timeZone = LearningTime.shanghai
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    private func loadOverview(silent: Bool = false) async {
        if !silent {
            isLoading = true
            errorMessage = nil
        }
        let scope = "\(APIClient.shared.cacheScopePrefix)|timer"
        if overview == nil, let cached = await SQLiteStore.shared.loadCodable(DashboardOverview.self, scope: scope, key: "overview_180") {
            overview = cached
            sessionStore.activeSession = cached.activeSession
        }
        defer { if !silent { isLoading = false } }
        do {
            let fresh = try await APIClient.shared.request(
                DashboardOverview.self,
                path: "/api/dashboard/overview/",
                queryItems: [URLQueryItem(name: "days", value: "180")]
            )
            overview = fresh
            sessionStore.activeSession = fresh.activeSession
            await SQLiteStore.shared.saveCodable(fresh, scope: scope, key: "overview_180")
        } catch APIError.offline {
            // Keep cached overview
        } catch {
            if !silent { errorMessage = error.localizedDescription }
        }
    }

    private func ensureCompletionOptions() async {
        if completionOptions != nil { return }
        let scope = "\(APIClient.shared.cacheScopePrefix)|timer"
        if let cached = await SQLiteStore.shared.loadCodable(CompletionOptionsResponse.self, scope: scope, key: "completion_options") {
            completionOptions = cached
        }
        if let fresh = try? await APIClient.shared.request(CompletionOptionsResponse.self, path: "/api/completion-options/") {
            completionOptions = fresh
            await SQLiteStore.shared.saveCodable(fresh, scope: scope, key: "completion_options")
        }
    }

    private func startSession(subject: String?, presetId: Int?) async {
        var body: [String: Any] = [:]
        if let presetId { body["task_preset"] = presetId }
        else if let subject { body["subject"] = subject }
        do {
            if let data = try await OfflineSyncEngine.shared.executeOrEnqueue(
                method: "POST",
                path: "/api/sessions/",
                jsonBody: body,
                summary: "开始学习计时"
            ), let resp = try? JSONDecoder().decode(StartSessionResponse.self, from: data) {
                sessionStore.activeSession = resp.session
            }
            await loadOverview()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func togglePause(session: StudySession) async {
        let action = session.isPaused == true ? "resume" : "pause"
        do {
            _ = try await OfflineSyncEngine.shared.executeOrEnqueue(
                method: "POST",
                path: "/api/sessions/\(session.id)/pause/",
                jsonBody: ["action": action],
                summary: action == "pause" ? "暂停计时" : "继续计时"
            )
            await loadOverview()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func finishSession(sessionId: Int, payload: [String: Any]) async {
        do {
            let data = try await OfflineSyncEngine.shared.executeOrEnqueue(
                method: "POST",
                path: "/api/sessions/\(sessionId)/finish/",
                jsonBody: payload,
                summary: "完成学习计时"
            )
            if let data,
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let discarded = (obj["discarded"] as? Bool) == true
                if discarded {
                    let reason = (obj["discard_reason"] as? String) ?? "本次计时未满足有效条件，已作废"
                    discardNoticeMessage = reason
                    Haptics.warning()
                } else {
                    Haptics.success()
                }
            } else {
                Haptics.success()
            }
            sessionStore.activeSession = nil
            await loadOverview()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func abandonSession(sessionId: Int) async {
        do {
            _ = try await OfflineSyncEngine.shared.executeOrEnqueue(
                method: "POST",
                path: "/api/sessions/\(sessionId)/abandon/",
                jsonBody: [:],
                summary: "放弃进行中计时"
            )
            sessionStore.activeSession = nil
            await loadOverview()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func openDayTimeline(_ cell: TimerHeatmapCell) async {
        selectedHeatmapDay = cell
        daySessions = []
        if let resp = try? await APIClient.shared.request(
            PaginatedResponse<StudySession>.self,
            path: "/api/sessions/",
            queryItems: [
                URLQueryItem(name: "date_from", value: cell.date),
                URLQueryItem(name: "date_to", value: cell.date),
            ]
        ) {
            daySessions = resp.results
        }
    }
}

// MARK: - Task Preset Picker & Finish Session Sheet & Day Timeline Sheet

private struct TaskPresetPickerSheet: View {
    let presets: [TaskPreset]
    let onSelect: (TaskPreset) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(StudySubject.allCases) { subj in
                    let items = presets.filter { $0.subject == subj.rawValue }
                    if !items.isEmpty {
                        Section(subj.displayName) {
                            ForEach(items) { p in
                                Button {
                                    onSelect(p)
                                    dismiss()
                                } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(p.path ?? p.name).font(.body)
                                        if let tags = p.tags, !tags.isEmpty {
                                            Text(tags.map(\.name).joined(separator: " · "))
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("选择任务预设")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
        }
    }
}

private struct FinishSessionSheet: View {
    let session: StudySession
    let options: CompletionOptionsResponse?
    let sprintMode: Bool
    let onConfirm: ([String: Any]) -> Void

    @State private var efficiency: String = "A"
    @State private var title: String = ""
    @State private var details: String = ""
    @State private var selectedTagIds: Set<Int> = []
    @State private var previewMarkdown: Bool = false
    @Environment(\.dismiss) private var dismiss

    private let grades = [("A", "1.00"), ("B", "0.95"), ("C", "0.90"), ("D", "0.85"), ("E", "0.80"), ("F", "0.75")]

    var body: some View {
        NavigationStack {
            Form {
                Section("效率等级") {
                    Picker("效率系数", selection: $efficiency) {
                        ForEach(grades, id: \.0) { g in
                            Text("\(g.0) (\(g.1))").tag(g.0)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section("标题（可留空自动取任务名）") {
                    TextField("本次学习主题", text: $title)
                    if let recents = options?.recentTitles, !recents.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack {
                                ForEach(recents, id: \.self) { t in
                                    Button(t) { title = t }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                }
                            }
                        }
                    }
                }

                if let tags = options?.tags, !tags.isEmpty {
                    Section("标签") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack {
                                ForEach(tags) { tag in
                                    let active = selectedTagIds.contains(tag.id)
                                    Button {
                                        if active { selectedTagIds.remove(tag.id) }
                                        else { selectedTagIds.insert(tag.id) }
                                    } label: {
                                        Text(tag.name)
                                            .font(.caption.weight(.medium))
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                            .background(active ? Color.accentColor : Color.primary.opacity(0.08), in: Capsule())
                                            .foregroundStyle(active ? .white : .primary)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }

                Section {
                    Toggle("预览 Markdown / LaTeX", isOn: $previewMarkdown)
                    if previewMarkdown {
                        KaTeXMarkdownView(markdown: details)
                            .frame(minHeight: 160)
                    } else {
                        TextEditor(text: $details)
                            .frame(minHeight: 140)
                    }
                } header: {
                    Text("复盘笔记（支持 Markdown & KaTeX）")
                }
            }
            .navigationTitle("完成学习复盘")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("提交") {
                        var payload: [String: Any] = [
                            "efficiency_grade": efficiency,
                            "title": title,
                            "details": details,
                        ]
                        if !selectedTagIds.isEmpty {
                            payload["tag_ids"] = Array(selectedTagIds)
                        }
                        onConfirm(payload)
                        dismiss()
                    }
                }
            }
            .onAppear {
                if let tags = session.tags {
                    selectedTagIds = Set(tags.map(\.id))
                }
            }
        }
    }
}

private struct DayTimelineSheet: View {
    let day: TimerHeatmapCell
    let sessions: [StudySession]
    @Environment(\.dismiss) private var dismiss

    private var completedSessions: [StudySession] {
        sessions.filter { $0.status == "completed" }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("当日概览") {
                    LabeledContent("日期", value: day.date)
                    LabeledContent("有效时长", value: LearningTime.formatMinutes(day.minutes))
                    LabeledContent("学习次数", value: "\(day.sessions)")
                    if let first = day.firstStart {
                        LabeledContent("首次启动", value: first)
                    }
                }

                // 24-Hour Visual Timeline Bar (00:00 - 24:00, subject-colored blocks, Web parity!)
                Section("24 小时学习时间轴") {
                    VStack(alignment: .leading, spacing: 8) {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color.primary.opacity(0.06))
                                ForEach(completedSessions) { s in
                                    if let range = dayFractionRange(for: s) {
                                        let x = geo.size.width * range.start
                                        let w = max(3, geo.size.width * max(0.005, range.end - range.start))
                                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                                            .fill(timelineSubjectColor(s.subject))
                                            .frame(width: w, height: 26)
                                            .offset(x: x)
                                    }
                                }
                            }
                        }
                        .frame(height: 26)

                        HStack {
                            Text("00:00")
                            Spacer()
                            Text("06:00")
                            Spacer()
                            Text("12:00")
                            Spacer()
                            Text("18:00")
                            Spacer()
                            Text("24:00")
                        }
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)

                        HStack(spacing: 12) {
                            timelineLegend("数学", .blue)
                            timelineLegend("892", .indigo)
                            timelineLegend("英语", .teal)
                            timelineLegend("专项", .orange)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("当日已完成学习记录 (\(completedSessions.count))") {
                    if completedSessions.isEmpty {
                        Text("暂无已完成记录").foregroundStyle(.secondary)
                    } else {
                        ForEach(completedSessions) { s in
                            NavigationLink {
                                TimerSessionDetailView(sessionUUID: s.uuid ?? String(s.id))
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(s.displayTitle).font(.headline)
                                    HStack {
                                        Text("\(LearningTime.formatTimeOnly(s.startTime)) - \(LearningTime.formatTimeOnly(s.endTime))")
                                        Spacer()
                                        Text(LearningTime.formatMinutes(s.creditedDurationMinutes ?? s.durationMinutes ?? 0))
                                            .monospacedDigit()
                                    }
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(day.date)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
        }
    }

    private func timelineLegend(_ label: String, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func timelineSubjectColor(_ subject: String) -> Color {
        switch subject {
        case "math": return .blue
        case "major": return .indigo
        case "english": return .teal
        case "training": return .orange
        default: return .accentColor
        }
    }

    private func dayFractionRange(for session: StudySession) -> (start: Double, end: Double)? {
        guard let sDate = ISO8601DateParser.parse(session.startTime) else { return nil }
        let eDate = session.endTime.flatMap { ISO8601DateParser.parse($0) } ?? sDate.addingTimeInterval(Double((session.durationMinutes ?? 25) * 60))
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = LearningTime.shanghai
        let sComps = cal.dateComponents([.hour, .minute], from: sDate)
        let eComps = cal.dateComponents([.hour, .minute], from: eDate)
        let startMin = Double((sComps.hour ?? 0) * 60 + (sComps.minute ?? 0))
        let endMin = Double((eComps.hour ?? 0) * 60 + (eComps.minute ?? 0))
        let clampedStart = max(0, min(1440, startMin)) / 1440.0
        let clampedEnd = max(clampedStart + 0.005, min(1440, endMin < startMin ? 1440 : endMin) / 1440.0)
        return (clampedStart, clampedEnd)
    }
}
