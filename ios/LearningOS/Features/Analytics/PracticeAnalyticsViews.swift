import Charts
import SwiftUI
import UIKit

// MARK: - Practice Progress & Trends

public struct PracticeProgressTrendsView: View {
    public let workspace: LearningWorkspace
    @State private var trends: PracticeTrendsResponse?
    @State private var rangeDays: Int = 30
    @State private var isLoading: Bool = false

    public init(workspace: LearningWorkspace) {
        self.workspace = workspace
    }

    public var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                OfflineStatusBanner()
                Picker("周期", selection: $rangeDays) {
                    Text("7 天").tag(7)
                    Text("14 天").tag(14)
                    Text("30 天").tag(30)
                    Text("50 天").tag(50)
                    Text("90 天").tag(90)
                }
                .pickerStyle(.segmented)
                .onChange(of: rangeDays) { _, _ in Task { await load() } }

                if let t = trends {
                    if let goal = t.goal {
                        AdaptiveGlassCard {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text(t.projectLabel ?? (workspace == .ei ? "892 刷题目标" : "数学严选目标"))
                                        .font(.headline)
                                    Spacer()
                                    Text("\(goal.covered) / \(goal.total) 题")
                                        .font(.subheadline.monospacedDigit().bold())
                                }
                                ProgressView(value: min(1.0, goal.coveragePercent / 100.0))
                                HStack(spacing: 14) {
                                    miniMetric("覆盖率", String(format: "%.1f%%", goal.coveragePercent))
                                    miniMetric("掌握率", String(format: "%.1f%%", goal.masteryPercent))
                                    miniMetric("待复习", "\(goal.review)")
                                    miniMetric("剩余", "\(goal.remaining)")
                                }
                                if let pred = t.prediction, let req = pred.requiredDaily {
                                    Text("距目标日 \(pred.deadline ?? "--") 还剩 \(pred.daysRemainingIncludingToday ?? 0) 天 · 需日均 \(String(format: "%.1f", req)) 题")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }

                    AdaptiveGlassCard {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("每日刷题趋势（目标 \(t.dailyTarget) 题/天）").font(.headline)
                            Chart {
                                ForEach(t.points) { pt in
                                    BarMark(
                                        x: .value("日期", String(pt.date.suffix(5))),
                                        y: .value("题数", pt.value)
                                    )
                                    .foregroundStyle(pt.value >= t.dailyTarget ? Color.green : Color.accentColor.opacity(0.65))
                                    .cornerRadius(3)
                                    if let ma = pt.ma7 {
                                        LineMark(
                                            x: .value("日期", String(pt.date.suffix(5))),
                                            y: .value("7日均线", ma)
                                        )
                                        .foregroundStyle(.orange)
                                    }
                                }
                                RuleMark(y: .value("日目标", t.dailyTarget))
                                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                                    .foregroundStyle(.red)
                            }
                            .frame(height: 220)
                        }
                    }
                } else if isLoading {
                    ProgressView("加载进度与趋势…").padding(.top, 48)
                }
            }
            .padding(16)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("进度与趋势")
        .refreshable { await load() }
        .task(id: workspace) { await load() }
    }

    private func miniMetric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.subheadline.bold().monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        let scope = "\(APIClient.shared.cacheScopePrefix)|\(workspace.rawValue)"
        let key = "practice_trends_\(rangeDays)"
        if trends == nil, let cached = await SQLiteStore.shared.loadCodable(PracticeTrendsResponse.self, scope: scope, key: key) {
            trends = cached
        }
        if let fresh = try? await APIClient.shared.request(
            PracticeTrendsResponse.self,
            path: "/api/drill/practice-trends/",
            queryItems: [URLQueryItem(name: "days", value: String(rangeDays))],
            workspace: workspace
        ) {
            trends = fresh
            await SQLiteStore.shared.saveCodable(fresh, scope: scope, key: key)
        }
    }
}

// MARK: - Heatmap & Selected / Core Heatmap

private struct HeatmapCellDestination: Identifiable, Hashable {
    let uuid: String
    let documentId: Int?
    var id: String { uuid }
}

private struct HeatmapTopicDestination: Identifiable, Hashable {
    let documentId: Int?
    let topicId: Int
    var id: String { "\(documentId ?? 0)-\(topicId)" }
}

public struct DrillHeatmapView: View {
    public let workspace: LearningWorkspace
    public let collection: String // "" | "selected" | "core_selected"
    @Bindable public var sessionStore: AppSessionStore

    @State private var heatmap: DrillHeatmapResponse?
    @State private var mode: String = "questions" // questions | topics
    @State private var scopeFilter: String = "all" // all | past_exam | mock_exam
    @State private var courseFilter: String = "" // for core_selected: "" | circuit | signal | analog | digital | communication
    @State private var highlightState: String = "all" // all | unattempted | review | mastered | overdue
    @State private var isLoading: Bool = false
    @State private var showLearningShares: Bool = false
    @State private var showPreview: Bool = false
    @State private var selectedCellNav: HeatmapCellDestination?
    @State private var selectedTopicNav: HeatmapTopicDestination?
    @State private var nextUnattemptedTarget: HeatmapCellDestination?

    public init(workspace: LearningWorkspace, collection: String = "", sessionStore: AppSessionStore) {
        self.workspace = workspace
        self.collection = collection
        self.sessionStore = sessionStore
    }

    private var fromContextValue: String {
        switch collection {
        case "selected": return "selected-heatmap"
        case "core_selected": return "core-heatmap"
        default: return "heatmap"
        }
    }

    private func heatmapNavParams(documentId: Int? = nil) -> [URLQueryItem] {
        var items: [URLQueryItem] = [
            URLQueryItem(name: "from", value: fromContextValue),
            URLQueryItem(name: "scope", value: scopeFilter),
        ]
        if !collection.isEmpty {
            items.append(URLQueryItem(name: "collection", value: collection))
        }
        if collection == "core_selected" && !courseFilter.isEmpty {
            items.append(URLQueryItem(name: "course", value: courseFilter))
        }
        if let docId = documentId {
            items.append(URLQueryItem(name: "document", value: String(docId)))
        }
        return items
    }

    private var previewQueryParams: [URLQueryItem] {
        var items: [URLQueryItem] = [
            URLQueryItem(name: "scope", value: scopeFilter),
        ]
        if !collection.isEmpty {
            items.append(URLQueryItem(name: "collection", value: collection))
        }
        if collection == "core_selected" && !courseFilter.isEmpty {
            items.append(URLQueryItem(name: "course", value: courseFilter))
        }
        return items
    }

    public var body: some View {
        ScrollView {
            LazyVStack(spacing: 14) {
                HStack(spacing: 8) {
                    if collection.isEmpty {
                        Picker("模式", selection: $mode) {
                            Text("按题").tag("questions")
                            Text("按章节").tag("topics")
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 146)
                    } else if collection == "core_selected" {
                        Picker("科目", selection: $courseFilter) {
                            Text("全部科目").tag("")
                            Text("电路").tag("circuit")
                            Text("信号").tag("signal")
                            Text("模电").tag("analog")
                            Text("数电").tag("digital")
                            Text("通信").tag("communication")
                        }
                        .pickerStyle(.menu)
                    }
                    Spacer()
                    Picker("范围", selection: $scopeFilter) {
                        Text("全部").tag("all")
                        Text("真题").tag("past_exam")
                        Text("模拟").tag("mock_exam")
                    }
                    .pickerStyle(.menu)
                }

                // Quick State Highlight Bar + "全局题单滚动" + "下一未做题" (1:1 Web HeatmapView parity)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Button {
                            showPreview = true
                        } label: {
                            Label("全局题单滚动", systemImage: "rectangle.grid.1x2")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(Color.indigo, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled((heatmap?.questionCount ?? 0) == 0)

                        if let target = nextUnattemptedTarget {
                            Button {
                                selectedCellNav = target
                            } label: {
                                Label("下一未做题", systemImage: "arrow.right.circle.fill")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 6)
                                    .background(Color.accentColor, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }

                        highlightChip("全部", key: "all")
                        highlightChip("未做", key: "unattempted")
                        highlightChip("待复习", key: "review")
                        highlightChip("已掌握", key: "mastered")
                        highlightChip("逾期", key: "overdue")
                    }
                }

                if let hm = heatmap {
                    if let st = hm.statistics {
                        heatmapStatsBanner(st, totalOverride: hm.questionCount)
                    }

                    ForEach(hm.groups) { group in
                        HeatmapGroupSectionCard(
                            group: group,
                            highlightState: highlightState,
                            onSelectQuestion: { uuid in
                                selectedCellNav = HeatmapCellDestination(uuid: uuid, documentId: group.documentId)
                            },
                            onSelectTopic: { topicId in
                                selectedTopicNav = HeatmapTopicDestination(documentId: group.documentId, topicId: topicId)
                            }
                        )
                    }
                } else if isLoading {
                    ProgressView("正在加载热图…").padding(.top, 48)
                }
            }
            .padding(16)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(collection == "selected" ? "数学严选热图" : (collection == "core_selected" ? "892 核心严选热图" : "知识热图"))
        .navigationDestination(item: $selectedCellNav) { dest in
            QuestionWorkspaceView(
                workspace: workspace,
                questionUUID: dest.uuid,
                sessionStore: sessionStore,
                navigationContextParams: heatmapNavParams(documentId: dest.documentId),
                collectionPreviewSource: "heatmap",
                collectionPreviewParams: previewQueryParams
            )
        }
        .navigationDestination(item: $selectedTopicNav) { dest in
            PracticeListView(
                workspace: workspace,
                sessionStore: sessionStore,
                initialDocumentId: dest.documentId,
                initialTopicId: dest.topicId
            )
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    showPreview = true
                } label: {
                    Label("全局滚动", systemImage: "rectangle.grid.1x2")
                }

                Button {
                    showLearningShares = true
                } label: {
                    Label("AI 分享", systemImage: "square.and.arrow.up")
                }
            }
        }
        .onChange(of: mode) { _, _ in Task { await load() } }
        .onChange(of: scopeFilter) { _, _ in Task { await load() } }
        .onChange(of: courseFilter) { _, _ in Task { await load() } }
        .refreshable { await load() }
        .task(id: "\(workspace.rawValue)-\(collection)") { await load() }
        .sheet(isPresented: $showLearningShares) {
            NavigationStack {
                LearningSharesManagerView(workspace: workspace)
            }
        }
        .sheet(isPresented: $showPreview) {
            NavigationStack {
                CollectionPreviewView(
                    workspace: workspace,
                    source: "heatmap",
                    extraParams: previewQueryParams,
                    sessionStore: sessionStore,
                    showCloseButton: true
                )
            }
        }
    }

    private func highlightChip(_ title: String, key: String) -> some View {
        let active = highlightState == key
        return Button {
            highlightState = key
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(active ? Color.accentColor : Color.primary.opacity(0.07), in: Capsule())
                .foregroundStyle(active ? .white : .primary)
        }
        .buttonStyle(.plain)
    }

    private func heatmapStatsBanner(_ st: HeatmapStats, totalOverride: Int = 0) -> some View {
        let total = max(1, st.total ?? (totalOverride > 0 ? totalOverride : 1))
        let attempted = st.resolvedAttempted
        let mastered = st.resolvedMastered
        let review = st.resolvedReview
        let unattempted = st.unattempted ?? max(0, total - attempted)
        return AdaptiveGlassCard {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120))], spacing: 10) {
                countTile("已做", "\(attempted)/\(total)", "\(Int(Double(attempted) * 100 / Double(total)))%", .blue)
                countTile("已掌握", "\(mastered)/\(total)", "\(Int(Double(mastered) * 100 / Double(total)))%", .green)
                countTile("未做", "\(unattempted)/\(total)", "\(Int(Double(unattempted) * 100 / Double(total)))%", .secondary)
                countTile("待复习", "\(review)/\(total)", "\(Int(Double(review) * 100 / Double(total)))%", Color(red: 0.85, green: 0.56, blue: 0.04))
            }
        }
    }

    private func countTile(_ title: String, _ ratio: String, _ pct: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(ratio).font(.subheadline.bold().monospacedDigit()).foregroundStyle(color)
            Text(pct).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func updateNextUnattempted(from hm: DrillHeatmapResponse?) {
        guard let groups = hm?.groups else {
            nextUnattemptedTarget = nil
            return
        }
        for group in groups {
            if let cell = (group.questions ?? []).first(where: { ($0.state ?? "unattempted") == "unattempted" }) {
                nextUnattemptedTarget = HeatmapCellDestination(uuid: cell.uuid, documentId: group.documentId)
                return
            }
        }
        nextUnattemptedTarget = nil
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        var q = [
            URLQueryItem(name: "mode", value: collection.isEmpty ? mode : "questions"),
            URLQueryItem(name: "scope", value: scopeFilter),
        ]
        if !collection.isEmpty { q.append(URLQueryItem(name: "collection", value: collection)) }
        if collection == "core_selected" && !courseFilter.isEmpty {
            q.append(URLQueryItem(name: "course", value: courseFilter))
        }
        let scope = "\(APIClient.shared.cacheScopePrefix)|\(workspace.rawValue)"
        let key = "heatmap_\(collection)_\(mode)_\(scopeFilter)_\(courseFilter)"
        if heatmap == nil, let cached = await SQLiteStore.shared.loadCodable(DrillHeatmapResponse.self, scope: scope, key: key) {
            heatmap = cached
            updateNextUnattempted(from: cached)
        }
        if let fresh = try? await APIClient.shared.request(DrillHeatmapResponse.self, path: "/api/drill/heatmap/", queryItems: q, workspace: workspace) {
            heatmap = fresh
            updateNextUnattempted(from: fresh)
            await SQLiteStore.shared.saveCodable(fresh, scope: scope, key: key)
        }
    }
}

/// Lightweight, 120fps-friendly heatmap group card: zero per-cell NavigationLink closures,
/// zero heavy glass shadows, minimal view hierarchy per cell so 2,000+ cells scroll smoothly.
private struct HeatmapGroupSectionCard: View {
    let group: HeatmapGroup
    let highlightState: String
    let onSelectQuestion: (String) -> Void
    let onSelectTopic: (Int) -> Void

    private static let cellColumns = [GridItem(.adaptive(minimum: 30, maximum: 44), spacing: 5)]
    private static let reviewAmber = Color(red: 0.85, green: 0.56, blue: 0.04)
    private static let unattemptedFill = Color.primary.opacity(0.10)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(group.document)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                if let gs = group.statistics {
                    let tot = max(1, gs.total ?? group.questions?.count ?? 1)
                    let done = gs.resolvedAttempted
                    Text("已做 \(done)/\(tot) (\(Int(Double(done) * 100 / Double(tot)))%)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            if let qs = group.questions, !qs.isEmpty {
                LazyVGrid(columns: Self.cellColumns, spacing: 5) {
                    ForEach(qs) { cell in
                        let matches = matchesHighlight(cell)
                        let bg = cellColor(state: cell.state, overdue: cell.reviewOverdue == true)
                        Button {
                            onSelectQuestion(cell.uuid)
                        } label: {
                            Text(cell.state == "unattempted" || cell.state == nil ? "" : String((cell.label ?? "").suffix(3)))
                                .font(.system(size: 8, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 24)
                                .background(bg, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                                .opacity(matches ? 1.0 : 0.20)
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else if let topics = group.topics, !topics.isEmpty {
                VStack(spacing: 6) {
                    ForEach(topics) { t in
                        Button {
                            onSelectTopic(t.topicId)
                        } label: {
                            HStack {
                                Text(t.title).font(.subheadline).foregroundStyle(.primary).lineLimit(1)
                                Spacer()
                                Text("\(t.masteredCount ?? 0)/\(t.questionCount ?? 0)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Image(systemName: "chevron.right")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 3)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(14)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func matchesHighlight(_ cell: HeatmapQuestionCell) -> Bool {
        switch highlightState {
        case "unattempted": return (cell.state ?? "unattempted") == "unattempted"
        case "review": return cell.state == "review" && cell.reviewOverdue != true
        case "mastered": return cell.state == "mastered" || cell.state == "correct" || cell.state == "done"
        case "overdue": return cell.reviewOverdue == true
        default: return true
        }
    }

    private func cellColor(state: String?, overdue: Bool) -> Color {
        if overdue { return .red }
        switch state {
        case "mastered", "correct", "done": return .green
        case "review": return Self.reviewAmber
        default: return Self.unattemptedFill
        }
    }
}

// MARK: - Activity Calendar (Overall & Per-Book)

public struct DrillActivityView: View {
    public let workspace: LearningWorkspace
    @State private var activity: ActivityHeatmapResponse?
    @State private var showBooks: Bool = false

    public init(workspace: LearningWorkspace) {
        self.workspace = workspace
    }

    public var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Picker("视角", selection: $showBooks) {
                    Text("全站活跃").tag(false)
                    Text("分书活跃").tag(true)
                }
                .pickerStyle(.segmented)

                if let act = activity {
                    if !showBooks {
                        calendarCard(title: "刷题活跃度 (\(act.startDate) ~ \(act.endDate))", block: act.overall)
                    } else {
                        ForEach(act.books) { book in
                            calendarCard(title: book.document ?? "书目", block: book)
                        }
                    }
                } else {
                    ProgressView("加载活跃日历…").padding(.top, 48)
                }
            }
            .padding(16)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("刷题活跃度")
        .task(id: workspace) {
            activity = try? await APIClient.shared.request(ActivityHeatmapResponse.self, path: "/api/drill/heatmap/activity/", workspace: workspace)
        }
    }

    private func calendarCard(title: String, block: ActivityCalendarBlock) -> some View {
        AdaptiveGlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(title).font(.headline)
                    Spacer()
                    Text("累计 \(block.totalAttempts) 次 · 活跃 \(block.activeDays) 天")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 14), spacing: 3) {
                    ForEach(block.days) { d in
                        RoundedRectangle(cornerRadius: 3)
                            .fill(d.level == 0 ? Color.primary.opacity(0.07) : Color.green.opacity(min(1.0, 0.2 + Double(d.level) * 0.1)))
                            .frame(height: 15)
                    }
                }
            }
        }
    }
}

// MARK: - Diagnostics Dashboard & Queue

public struct DiagnosticsDashboardView: View {
    public let workspace: LearningWorkspace
    @Bindable public var sessionStore: AppSessionStore

    @State private var rawJSON: JSONValue?
    @State private var dueQuestions: [QuestionSummary] = []
    @State private var days: Int = 30

    public init(workspace: LearningWorkspace, sessionStore: AppSessionStore) {
        self.workspace = workspace
        self.sessionStore = sessionStore
    }

    public var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Picker("诊断周期", selection: $days) {
                    Text("7天").tag(7)
                    Text("14天").tag(14)
                    Text("30天").tag(30)
                    Text("90天").tag(90)
                }
                .pickerStyle(.segmented)
                .onChange(of: days) { _, _ in Task { await load() } }

                if let obj = rawJSON?.objectValue {
                    if let metrics = obj["metrics"]?.objectValue {
                        AdaptiveGlassCard {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("解题能力指标").font(.headline)
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130))], spacing: 10) {
                                    kpi("首轮独立率", pct(metrics["first_independent_accuracy"]))
                                    kpi("二刷独立率", pct(metrics["second_independent_accuracy"]))
                                    kpi("方法卡壳率", pct(metrics["method_start_failure_rate"]))
                                    kpi("错误复发率", pct(metrics["error_recurrence_rate"]))
                                    kpi("待重做题数", "\(metrics["pending_redo_count"]?.intValue ?? 0)")
                                }
                            }
                        }
                    }

                    if let errors = obj["error_distribution"]?.arrayValue, !errors.isEmpty {
                        AdaptiveGlassCard {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("错误码分布").font(.headline)
                                ForEach(Array(errors.enumerated()), id: \.offset) { _, item in
                                    let o = item.objectValue
                                    HStack {
                                        Text("\(o?["code"]?.stringValue ?? "") · \(o?["label"]?.stringValue ?? "")")
                                            .font(.subheadline)
                                        Spacer()
                                        Text("\(o?["count"]?.intValue ?? 0)")
                                            .font(.subheadline.bold().monospacedDigit())
                                    }
                                }
                            }
                        }
                    }
                }

                AdaptiveGlassCard {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("到期 / 待重做队列 (\(dueQuestions.count))").font(.headline)
                            Spacer()
                        }
                        if dueQuestions.isEmpty {
                            Text("当前没有逾期或待重做题目").font(.footnote).foregroundStyle(.secondary)
                        } else {
                            ForEach(dueQuestions.prefix(40)) { q in
                                NavigationLink {
                                    QuestionWorkspaceView(
                                        workspace: workspace,
                                        questionUUID: q.uuid,
                                        sessionStore: sessionStore,
                                        navigationContextParams: [URLQueryItem(name: "from", value: "diagnostics")]
                                    )
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading) {
                                            Text(q.titleText).font(.subheadline.weight(.medium))
                                            Text(q.documentName).font(.caption2).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                                    }
                                    .padding(.vertical, 4)
                                }
                                .buttonStyle(.plain)
                                Divider()
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("错因诊断与队列")
        .refreshable { await load() }
        .task(id: workspace) { await load() }
    }

    private func kpi(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.title3.bold().monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func pct(_ v: JSONValue?) -> String {
        guard let d = v?.doubleValue else { return "--" }
        return String(format: "%.1f%%", d <= 1.0 ? d * 100.0 : d)
    }

    private func load() async {
        rawJSON = try? await APIClient.shared.requestJSON(
            path: "/api/drill/diagnostics/",
            queryItems: [URLQueryItem(name: "days", value: String(days))],
            workspace: workspace
        )
        if let qResp = try? await APIClient.shared.request(
            [String: JSONValue].self,
            path: "/api/drill/diagnostics/questions/",
            queryItems: [URLQueryItem(name: "queue", value: "due")],
            workspace: workspace
        ), let arr = qResp["results"],
           let data = try? JSONEncoder().encode(arr),
           let decoded = try? JSONDecoder().decode([QuestionSummary].self, from: data) {
            dueQuestions = decoded
        }
    }
}

// MARK: - Collections (Favorites / Review Later), Feel, Insight, Errata, AI Learning Shares

public struct SavedCollectionView: View {
    public let workspace: LearningWorkspace
    public let kind: String // favorite | review_later
    @Bindable public var sessionStore: AppSessionStore

    @State private var items: [QuestionSummary] = []

    public init(workspace: LearningWorkspace, kind: String, sessionStore: AppSessionStore) {
        self.workspace = workspace
        self.kind = kind
        self.sessionStore = sessionStore
    }

    public var body: some View {
        List(items) { q in
            NavigationLink {
                QuestionWorkspaceView(
                    workspace: workspace,
                    questionUUID: q.uuid,
                    sessionStore: sessionStore,
                    navigationContextParams: [
                        URLQueryItem(name: "from", value: kind == "favorite" ? "favorites" : "review-later"),
                        URLQueryItem(name: kind == "favorite" ? "favorite" : "review_later", value: "1"),
                    ]
                )
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(q.titleText).font(.headline)
                    Text(q.documentName).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(kind == "favorite" ? "收藏夹" : "稍后复习")
        .task(id: "\(workspace.rawValue)-\(kind)") {
            if let resp = try? await APIClient.shared.request(
                QuestionListResponse.self,
                path: "/api/drill/collections/",
                queryItems: [URLQueryItem(name: "kind", value: kind)],
                workspace: workspace
            ) {
                items = resp.results
            }
        }
    }
}

public struct BookFeelView: View {
    public let workspace: LearningWorkspace
    @Bindable public var sessionStore: AppSessionStore
    @State private var books: [BookFeelItem] = []

    public init(workspace: LearningWorkspace, sessionStore: AppSessionStore) {
        self.workspace = workspace
        self.sessionStore = sessionStore
    }

    public var body: some View {
        List(books) { book in
            NavigationLink {
                PracticeListView(workspace: workspace, sessionStore: sessionStore, initialDocumentId: book.documentId)
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(book.document).font(.headline)
                        Text("近 7 天作答 \(book.recentAttempts) 次 · 共 \(book.questionCount) 题")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let idle = book.daysIdle {
                        Text("\(idle)天未刷")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(idle >= 7 ? .orange : .green)
                    }
                }
            }
        }
        .navigationTitle("书目手感")
        .task(id: workspace) {
            if let resp = try? await APIClient.shared.request(BookFeelResponse.self, path: "/api/drill/feel/", workspace: workspace) {
                books = resp.books
            }
        }
    }
}

public struct InsightHistoryNotesView: View {
    public let workspace: LearningWorkspace
    @Bindable public var sessionStore: AppSessionStore

    @State private var query: String = ""
    @State private var tab: String = "questions" // questions | notes
    @State private var recentQuestions: [[String: JSONValue]] = []
    @State private var recentNotes: [[String: JSONValue]] = []

    public init(workspace: LearningWorkspace, sessionStore: AppSessionStore) {
        self.workspace = workspace
        self.sessionStore = sessionStore
    }

    public var body: some View {
        List {
            Picker("列表", selection: $tab) {
                Text("近期作答 (\(recentQuestions.count))").tag("questions")
                Text("题目笔记 (\(recentNotes.count))").tag("notes")
            }
            .pickerStyle(.segmented)

            let rows = tab == "questions" ? recentQuestions : recentNotes
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                if let uuid = row["question_uuid"]?.stringValue ?? row["uuid"]?.stringValue {
                    NavigationLink {
                        QuestionWorkspaceView(
                            workspace: workspace,
                            questionUUID: uuid,
                            sessionStore: sessionStore,
                            navigationContextParams: [URLQueryItem(name: "from", value: "insight")]
                        )
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(row["label"]?.stringValue ?? row["question_label"]?.stringValue ?? uuid)
                                .font(.headline)
                            if let doc = row["document"]?.stringValue {
                                Text(doc).font(.caption).foregroundStyle(.secondary)
                            }
                            if let note = row["note"]?.stringValue, !note.isEmpty {
                                Text(note).font(.caption).foregroundStyle(.primary).lineLimit(3)
                            }
                        }
                    }
                }
            }
        }
        .searchable(text: $query, prompt: "筛选作答历史与笔记")
        .onSubmit(of: .search) { Task { await load() } }
        .navigationTitle("历史与笔记洞察")
        .refreshable { await load() }
        .task(id: workspace) { await load() }
    }

    private func load() async {
        var q: [URLQueryItem] = []
        if !query.isEmpty { q.append(URLQueryItem(name: "q", value: query)) }
        if let json = try? await APIClient.shared.requestJSON(path: "/api/drill/insight/", queryItems: q, workspace: workspace),
           let obj = json.objectValue {
            recentQuestions = (obj["recent_questions"]?.objectValue?["results"]?.arrayValue ?? []).compactMap(\.objectValue)
            recentNotes = (obj["recent_notes"]?.objectValue?["results"]?.arrayValue ?? []).compactMap(\.objectValue)
        }
    }
}

public struct ErrataListView: View {
    public let workspace: LearningWorkspace
    @Bindable public var sessionStore: AppSessionStore
    @State private var items: [DrillErratumItem] = []

    public init(workspace: LearningWorkspace, sessionStore: AppSessionStore) {
        self.workspace = workspace
        self.sessionStore = sessionStore
    }

    public var body: some View {
        List(items) { e in
            NavigationLink {
                QuestionWorkspaceView(workspace: workspace, questionUUID: e.questionUuid, sessionStore: sessionStore)
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(e.questionLabel).font(.headline)
                        Spacer()
                        Text(e.status).font(.caption2.weight(.semibold))
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Color.orange.opacity(0.14), in: Capsule())
                    }
                    Text("\(e.document) · \(e.kindLabel)").font(.caption).foregroundStyle(.secondary)
                    Text(e.description).font(.subheadline)
                    if let res = e.resolution, !res.isEmpty {
                        Text("处理结果：\(res)").font(.caption).foregroundStyle(.green)
                    }
                }
            }
        }
        .navigationTitle("勘误中心")
        .task(id: workspace) {
            if let resp = try? await APIClient.shared.request(PaginatedResponse<DrillErratumItem>.self, path: "/api/drill/errata/", workspace: workspace) {
                items = resp.results
            }
        }
    }
}

public struct LearningSharesManagerView: View {
    public let workspace: LearningWorkspace
    @State private var shares: [LearningShareItem] = []
    @State private var kind: String = "weekly"
    @State private var includeNotes: Bool = true
    @State private var notice: String?
    @Environment(\.dismiss) private var dismiss

    public var body: some View {
        Form {
            Section("创建规范域名 AI 学习分享（7 天有效）") {
                Picker("范围", selection: $kind) {
                    Text("近 7 天周报").tag("weekly")
                    Text("当日日报").tag("daily")
                    Text("知识热图").tag("heatmap")
                    Text("全量摘要").tag("global")
                }
                Toggle("包含个人笔记", isOn: $includeNotes)
                Button("生成并复制分享链接") {
                    Task { await createShare() }
                }
                .buttonStyle(.borderedProminent)
                if let notice {
                    Text(notice).font(.caption).foregroundStyle(.green)
                }
            }
            Section("生效中的分享 (\(shares.count))") {
                ForEach(shares) { s in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(s.kind).font(.subheadline.weight(.semibold))
                            Text("到期 \(LearningTime.formatTimestamp(s.expiresAt))").font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("吊销", role: .destructive) {
                            Task { await revoke(s.id) }
                        }.font(.caption)
                    }
                }
            }
        }
        .navigationTitle("AI 学习分享")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
        }
        .task { await load() }
    }

    private func load() async {
        if let resp = try? await APIClient.shared.request([String: [LearningShareItem]].self, path: "/api/drill/learning-shares/", workspace: workspace) {
            shares = resp["shares"] ?? []
        }
    }

    private func createShare() async {
        var body: [String: Any] = ["kind": kind, "include_notes": includeNotes, "scope": [:]]
        if kind == "weekly" { body["scope"] = ["period": "last7"] }
        if let created = try? await APIClient.shared.request(LearningShareItem.self, method: "POST", path: "/api/drill/learning-shares/", workspace: workspace, jsonBody: body) {
            if let url = created.url {
                let canonical = APIClient.shared.canonicalShareURL(rawURL: url, workspace: workspace)
                UIPasteboard.general.string = canonical
                notice = "已复制：\(canonical)"
            }
            await load()
        }
    }

    private func revoke(_ id: Int) async {
        _ = try? await APIClient.shared.requestEmpty(method: "DELETE", path: "/api/drill/learning-shares/\(id)/", workspace: workspace)
        shares.removeAll { $0.id == id }
    }
}
