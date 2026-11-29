import SwiftUI

public struct TimerTodayView: View {
    @Bindable public var sessionStore: AppSessionStore

    @State private var overview: DashboardOverview?
    @State private var completionOptions: CompletionOptionsResponse?
    @State private var isLoading: Bool = false
    @State private var errorMessage: String?
    @State private var showPresetPicker: Bool = false
    @State private var showFinishSheet: Bool = false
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
                    } else {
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
        .task { await loadOverview() }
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
                if let room = ov.privateDisplay?.studyRoomCode, !room.isEmpty {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("自习室")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(room)
                            .font(.headline.monospaced())
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                }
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
                                Task { await togglePause(session: active) }
                            } label: {
                                Label(active.isPaused == true ? "继续" : "暂停", systemImage: active.isPaused == true ? "play.fill" : "pause.fill")
                            }
                            .buttonStyle(.bordered)
                        }

                        Button {
                            Task {
                                await ensureCompletionOptions()
                                showFinishSheet = true
                            }
                        } label: {
                            Label("完成并复盘", systemImage: "checkmark.circle.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)

                        Button(role: .destructive) {
                            showAbandonAlert = true
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.bordered)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("开始专注学习")
                            .font(.headline)
                        Spacer()
                        Button {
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
                    }

                    if let shortcuts = ov.taskShortcuts, !shortcuts.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(shortcuts) { sc in
                                    Button {
                                        Task { await startSession(subject: nil, presetId: sc.id) }
                                    } label: {
                                        Text(sc.label ?? sc.name)
                                            .font(.caption.weight(.medium))
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 7)
                                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        ForEach(StudySubject.allCases) { subj in
                            let tint = subjectColor(subj)
                            Button {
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
                        Text("20 天累计 \(LearningTime.formatMinutes(sp.cumulative.creditedMinutes)) / 227h")
                            .font(.caption.weight(.semibold))
                        Spacer()
                        Text("达标 \(sp.cumulative.completedDays) 天 · \(Int(sp.cumulative.completionPercent.rounded()))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    ProgressView(value: min(1.0, sp.cumulative.completionPercent / 100.0))
                        .tint(.indigo)
                }
            }
        }
    }

    private func standardProgressGrid(_ ov: DashboardOverview) -> some View {
        AdaptiveGlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("今日进度")
                        .font(.headline)
                    Spacer()
                    Text("\(LearningTime.formatMinutes(ov.today.minutes)) / \(LearningTime.formatMinutes(ov.dailyTarget.minutes))")
                        .font(.subheadline.monospacedDigit().bold())
                }
                ProgressView(value: min(1.0, Double(ov.today.minutes) / Double(max(1, ov.dailyTarget.minutes))))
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
        AdaptiveGlassCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("今日各科分布")
                    .font(.headline)
                let maxMin = max(60, ov.todaySubjectTotals.map(\.minutes).max() ?? 60)
                ForEach(ov.todaySubjectTotals) { item in
                    HStack(spacing: 10) {
                        Text(StudySubject(rawValue: item.subject)?.displayName ?? item.subject)
                            .font(.subheadline)
                            .frame(width: 90, alignment: .leading)
                        ProgressView(value: Double(item.minutes) / Double(maxMin))
                        Text(LearningTime.formatMinutes(item.minutes))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 56, alignment: .trailing)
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

    private func loadOverview() async {
        isLoading = true
        errorMessage = nil
        let scope = "\(APIClient.shared.cacheScopePrefix)|timer"
        if overview == nil, let cached = await SQLiteStore.shared.loadCodable(DashboardOverview.self, scope: scope, key: "overview_180") {
            overview = cached
            sessionStore.activeSession = cached.activeSession
        }
        defer { isLoading = false }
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
            errorMessage = error.localizedDescription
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
            _ = try await OfflineSyncEngine.shared.executeOrEnqueue(
                method: "POST",
                path: "/api/sessions/\(sessionId)/finish/",
                jsonBody: payload,
                summary: "完成学习计时"
            )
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
                Section("当日学习记录") {
                    if sessions.isEmpty {
                        Text("暂无详细记录").foregroundStyle(.secondary)
                    } else {
                        ForEach(sessions) { s in
                            NavigationLink {
                                TimerSessionDetailView(sessionUUID: s.uuid)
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
}
