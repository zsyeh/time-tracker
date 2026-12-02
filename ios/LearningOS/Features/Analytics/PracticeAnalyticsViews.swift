import Charts
import SwiftUI
import UIKit

// MARK: - Practice Progress & Trends

public struct PracticeProgressTrendsView: View {
    public let workspace: LearningWorkspace
    @State private var trends: PracticeTrendsResponse?
    @State private var rangeDays: Int = 30
    @State private var selectedDateLabel: String? = nil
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
                        let masteredCount = max(0, goal.covered - goal.review)
                        let segments: [MasteryBarSegment] = [
                            MasteryBarSegment(id: "mastered", label: "已掌握", count: masteredCount, color: Color(red: 0.20, green: 0.66, blue: 0.38)),
                            MasteryBarSegment(id: "review", label: "待复习", count: goal.review, color: Color(red: 0.85, green: 0.56, blue: 0.04)),
                            MasteryBarSegment(id: "remaining", label: "未做", count: goal.remaining, color: Color.secondary.opacity(0.32)),
                        ]
                        AdaptiveGlassCard {
                            VStack(alignment: .leading, spacing: 12) {
                                HStack {
                                    Text(t.projectLabel ?? (workspace == .ei ? "892 刷题目标" : "数学严选目标"))
                                        .font(.headline)
                                    Spacer()
                                    Text("\(goal.covered) / \(goal.total) 题")
                                        .font(.subheadline.monospacedDigit().bold())
                                }
                                MasteryDonutView(
                                    segments: segments,
                                    centerTitle: String(format: "%.0f%%", goal.coveragePercent),
                                    centerSubtitle: "覆盖率",
                                    diameter: 108,
                                    showLegend: true
                                )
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
                            HStack {
                                Text("每日刷题趋势（目标 \(t.dailyTarget) 题/天）").font(.headline)
                                Spacer()
                                if let sel = selectedDateLabel,
                                   let pt = t.points.first(where: { String($0.date.suffix(5)) == sel }) {
                                    HStack(spacing: 6) {
                                        Text(pt.date).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                                        Text("\(pt.value) 题")
                                            .font(.caption.bold().monospacedDigit())
                                            .foregroundStyle(pt.value >= t.dailyTarget ? .green : Color.accentColor)
                                        if let ma = pt.ma7 {
                                            Text(String(format: "MA7 %.1f", ma))
                                                .font(.caption2.monospacedDigit())
                                                .foregroundStyle(.orange)
                                        }
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.accentColor.opacity(0.10), in: Capsule())
                                }
                            }
                            Chart {
                                ForEach(t.points) { pt in
                                    let lbl = String(pt.date.suffix(5))
                                    BarMark(
                                        x: .value("日期", lbl),
                                        y: .value("题数", pt.value)
                                    )
                                    .foregroundStyle(
                                        selectedDateLabel == lbl
                                            ? Color.indigo
                                            : (pt.value >= t.dailyTarget ? Color.green : Color.accentColor.opacity(0.65))
                                    )
                                    .cornerRadius(3)
                                    if let ma = pt.ma7 {
                                        LineMark(
                                            x: .value("日期", lbl),
                                            y: .value("7日均线", ma)
                                        )
                                        .foregroundStyle(.orange)
                                        .interpolationMethod(.catmullRom)
                                    }
                                }
                                RuleMark(y: .value("日目标", t.dailyTarget))
                                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                                    .foregroundStyle(.red)
                            }
                            .chartXSelection(value: $selectedDateLabel)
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
    let topicId: Int?
    let typeGroup: String
    let sourceCategory: String
    var id: String { "\(documentId ?? 0)-\(topicId ?? 0)-\(typeGroup)-\(sourceCategory)" }
}

private struct HeatmapSelectedPreview: Equatable {
    let documentId: Int?
    let document: String
    let cell: HeatmapQuestionCell
}

public struct DrillHeatmapView: View {
    public let workspace: LearningWorkspace
    public let collection: String // "" | "selected" | "core_selected"
    @Bindable public var sessionStore: AppSessionStore

    @State private var heatmap: DrillHeatmapResponse?
    @State private var mode: String = "questions" // questions | topics
    @State private var scopeFilter: String = "all" // all | past_exam | mock_exam
    @State private var typeGroupFilter: String = "" // "" | "small" | "large" | "short_answer"
    @State private var showFormatColors: Bool = false
    @State private var courseFilter: String = "" // for core_selected: "" | circuit | signal | analog | digital | communication
    @State private var highlightState: String = "all" // all | unattempted | review | mastered | overdue
    @State private var hasOverdueCells: Bool = false
    @State private var isLoading: Bool = false
    @State private var showLearningShares: Bool = false
    @State private var showPreview: Bool = false
    @State private var selectedPreview: HeatmapSelectedPreview?
    @State private var selectedCellNav: HeatmapCellDestination?
    @State private var selectedTopicNav: HeatmapTopicDestination?
    @State private var nextUnattemptedTarget: HeatmapCellDestination?
    @State private var containerWidth: CGFloat = 820
    @State private var draftPresence = DraftPresenceStore.shared
    @State private var loadTask: Task<Void, Never>?

    private var heatmapDraftScope: String {
        "\(APIClient.shared.cacheScopePrefix)|\(workspace.rawValue)"
    }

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

    private var availableTypeGroups: [(String, String)] {
        if workspace == .ei {
            return [("", "全部题型"), ("small", "小题"), ("short_answer", "简答"), ("large", "大题")]
        }
        return [("", "全部题型"), ("small", "小题"), ("large", "大题")]
    }

    private func heatmapNavParams(documentId: Int? = nil) -> [URLQueryItem] {
        var items: [URLQueryItem] = [
            URLQueryItem(name: "from", value: fromContextValue),
            URLQueryItem(name: "scope", value: scopeFilter),
            URLQueryItem(name: "heat_scope", value: scopeFilter),
        ]
        if scopeFilter != "all" {
            items.append(URLQueryItem(name: "source_category", value: scopeFilter))
        }
        if !typeGroupFilter.isEmpty {
            items.append(URLQueryItem(name: "type_group", value: typeGroupFilter))
        }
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
        if !typeGroupFilter.isEmpty {
            items.append(URLQueryItem(name: "type_group", value: typeGroupFilter))
        }
        if !collection.isEmpty {
            items.append(URLQueryItem(name: "collection", value: collection))
        }
        if collection == "core_selected" && !courseFilter.isEmpty {
            items.append(URLQueryItem(name: "course", value: courseFilter))
        }
        return items
    }

    public var body: some View {
        let gridWidth = max(220, containerWidth - 60)
        ScrollView {
            LazyVStack(spacing: 12) {
                // Row 1: Mode / Course / Scope controls + Web status legend
                HStack(spacing: 8) {
                    if collection.isEmpty {
                        Picker("模式", selection: $mode) {
                            Text("题目").tag("questions")
                            Text("考点").tag("topics")
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 132)
                    } else if collection == "core_selected" {
                        Picker("科目", selection: $courseFilter) {
                            Text("全部五科").tag("")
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
                        Text("历年题").tag("past_exam")
                        Text("模拟题").tag("mock_exam")
                    }
                    .pickerStyle(.menu)
                }

                // Row 2: 大题/小题筛选 + 小题专练 + 题型分色 (1:1 Web ExamTypeControls)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(availableTypeGroups, id: \.0) { key, title in
                            let active = typeGroupFilter == key
                            let bucketCount = key.isEmpty ? nil : heatmap?.typeStatistics?[key]?.total
                            Button {
                                typeGroupFilter = key
                            } label: {
                                HStack(spacing: 4) {
                                    Text(title)
                                    if let c = bucketCount {
                                        Text("\(c)")
                                            .font(.caption2.monospacedDigit())
                                            .opacity(active ? 0.9 : 0.65)
                                    }
                                }
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(active ? Color.accentColor : Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
                                .foregroundStyle(active ? .white : .primary)
                            }
                            .buttonStyle(.plain)
                        }

                        Button {
                            selectedTopicNav = HeatmapTopicDestination(
                                documentId: nil,
                                topicId: nil,
                                typeGroup: "small",
                                sourceCategory: scopeFilter == "all" ? "" : scopeFilter
                            )
                        } label: {
                            Label("小题专练", systemImage: "arrow.right")
                                .labelStyle(.titleAndIcon)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color.accentColor.opacity(0.10), in: Capsule())
                        }
                        .buttonStyle(.plain)

                        Button {
                            showFormatColors.toggle()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: showFormatColors ? "checkmark.circle.fill" : "circle")
                                Text("题型分色")
                            }
                            .font(.caption.weight(.medium))
                            .foregroundStyle(showFormatColors ? .primary : .secondary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }

                // Row 3: Quick State Highlight Bar + "全局题单滚动" + "下一未做题"
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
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
                        if hasOverdueCells {
                            highlightChip("逾期", key: "overdue")
                        }
                        if !draftPresence.draftUUIDs(for: heatmapDraftScope).isEmpty {
                            highlightChip("含草稿", key: "has_draft")
                        }
                    }
                }

                if let hm = heatmap {
                    let draftSet = draftPresence.draftUUIDs(for: heatmapDraftScope)
                    if let st = hm.statistics {
                        heatmapStatsBanner(st, totalOverride: hm.questionCount)
                    }

                    if hm.groups.isEmpty {
                        ContentUnavailableView(
                            "当前筛选范围暂无题目",
                            systemImage: "square.grid.3x3",
                            description: Text("可调整来源或大题/小题筛选条件")
                        )
                        .padding(.top, 32)
                    } else {
                        ForEach(hm.groups) { group in
                            HeatmapGroupSectionCard(
                                group: group,
                                workspace: workspace,
                                availableWidth: gridWidth,
                                highlightState: highlightState,
                                showFormatColors: showFormatColors,
                                draftUUIDs: draftSet,
                                selectedPreview: selectedPreview?.documentId == group.documentId ? selectedPreview : nil,
                                onTapCell: { cell in
                                    handleTapCell(cell, in: group)
                                },
                                onOpenQuestion: { uuid in
                                    selectedCellNav = HeatmapCellDestination(uuid: uuid, documentId: group.documentId)
                                },
                                onDismissPreview: {
                                    selectedPreview = nil
                                },
                                onSelectTopic: { topicId in
                                    selectedTopicNav = HeatmapTopicDestination(
                                        documentId: group.documentId,
                                        topicId: topicId,
                                        typeGroup: typeGroupFilter,
                                        sourceCategory: scopeFilter == "all" ? "" : scopeFilter
                                    )
                                }
                            )
                        }
                    }
                } else if isLoading {
                    ProgressView("正在加载热图…").padding(.top, 48)
                }
            }
            .padding(16)
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { newWidth in
            if newWidth > 100, abs(newWidth - containerWidth) > 2 {
                containerWidth = newWidth
            }
        }
        .task(id: heatmapDraftScope) {
            await draftPresence.refresh(scope: heatmapDraftScope)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(collection == "selected" ? "数学严选热图" : (collection == "core_selected" ? "892 核心严选热图" : "知识热图"))
        .navigationDestination(item: $selectedCellNav) { dest in
            QuestionWorkspaceView(
                workspace: workspace,
                questionUUID: dest.uuid,
                sessionStore: sessionStore,
                navigationContextParams: heatmapNavParams(documentId: dest.documentId)
            )
        }
        .navigationDestination(item: $selectedTopicNav) { dest in
            PracticeListView(
                workspace: workspace,
                sessionStore: sessionStore,
                initialDocumentId: dest.documentId,
                initialTopicId: dest.topicId,
                initialTypeGroup: dest.typeGroup,
                initialSourceCategory: dest.sourceCategory
            )
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if isLoading && heatmap != nil {
                    ProgressView().controlSize(.small)
                }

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
        .onChange(of: mode) { _, _ in triggerLoad() }
        .onChange(of: scopeFilter) { _, _ in triggerLoad() }
        .onChange(of: typeGroupFilter) { _, _ in triggerLoad() }
        .onChange(of: courseFilter) { _, _ in triggerLoad() }
        .refreshable { await load() }
        .task(id: "\(workspace.rawValue)-\(collection)") {
            await load()
        }
        .onDisappear {
            loadTask?.cancel()
        }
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
                    showCloseButton: true,
                    locateUUID: selectedPreview?.cell.uuid
                )
            }
        }
    }

    private func handleTapCell(_ cell: HeatmapQuestionCell, in group: HeatmapGroup) {
        // Exact Web parity: source-indexed or second tap on already-selected cell opens directly
        if cell.sourceIndexed == true || selectedPreview?.cell.uuid == cell.uuid {
            selectedCellNav = HeatmapCellDestination(uuid: cell.uuid, documentId: group.documentId)
            return
        }
        selectedPreview = HeatmapSelectedPreview(documentId: group.documentId, document: group.document, cell: cell)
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
        let segments: [MasteryBarSegment] = [
            MasteryBarSegment(id: "mastered", label: "已掌握", count: mastered, color: Color(red: 0.20, green: 0.66, blue: 0.38)),
            MasteryBarSegment(id: "review", label: "待复习", count: review, color: Color(red: 0.85, green: 0.56, blue: 0.04)),
            MasteryBarSegment(id: "unattempted", label: "未做", count: unattempted, color: Color.secondary.opacity(0.32)),
        ]
        return VStack(spacing: 10) {
            HStack(spacing: 14) {
                MasteryDonutView(
                    segments: segments,
                    centerTitle: "\(Int(Double(mastered) * 100 / Double(total)))%",
                    centerSubtitle: "掌握",
                    diameter: 76,
                    showLegend: false
                )
                .frame(width: 78)

                HStack(spacing: 8) {
                    countTile("已做", "\(attempted)/\(total)", "\(Int(Double(attempted) * 100 / Double(total)))%", .blue)
                    countTile("已掌握", "\(mastered)/\(total)", "\(Int(Double(mastered) * 100 / Double(total)))%", Color(red: 0.20, green: 0.66, blue: 0.38))
                    countTile("未做", "\(unattempted)/\(total)", "\(Int(Double(unattempted) * 100 / Double(total)))%", .secondary)
                    countTile("待复习", "\(review)/\(total)", "\(Int(Double(review) * 100 / Double(total)))%", Color(red: 0.85, green: 0.56, blue: 0.04))
                }
            }
            StackedMasteryBar(segments: segments, height: 7, showLegend: false)
        }
        .padding(12)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func countTile(_ title: String, _ ratio: String, _ pct: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(ratio).font(.caption.bold().monospacedDigit()).foregroundStyle(color).lineLimit(1)
            Text(pct).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func applyHeatmapDerivedState(_ hm: DrillHeatmapResponse?) {
        guard let groups = hm?.groups else {
            nextUnattemptedTarget = nil
            hasOverdueCells = false
            return
        }
        var foundUnattempted: HeatmapCellDestination?
        var foundOverdue = false
        for group in groups {
            for cell in (group.questions ?? []) {
                if foundUnattempted == nil && (cell.state ?? "unattempted") == "unattempted" {
                    foundUnattempted = HeatmapCellDestination(uuid: cell.uuid, documentId: group.documentId)
                }
                if cell.reviewOverdue == true {
                    foundOverdue = true
                }
                if foundUnattempted != nil && foundOverdue { break }
            }
            if foundUnattempted != nil && foundOverdue { break }
        }
        nextUnattemptedTarget = foundUnattempted
        hasOverdueCells = foundOverdue
    }

    private func triggerLoad() {
        selectedPreview = nil
        loadTask?.cancel()
        loadTask = Task { await load() }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        let requestedMode = collection.isEmpty ? mode : "questions"
        var q = [
            URLQueryItem(name: "mode", value: requestedMode),
            URLQueryItem(name: "scope", value: scopeFilter),
        ]
        if !typeGroupFilter.isEmpty {
            q.append(URLQueryItem(name: "type_group", value: typeGroupFilter))
        }
        if !collection.isEmpty { q.append(URLQueryItem(name: "collection", value: collection)) }
        if collection == "core_selected" && !courseFilter.isEmpty {
            q.append(URLQueryItem(name: "course", value: courseFilter))
        }
        let scope = "\(APIClient.shared.cacheScopePrefix)|\(workspace.rawValue)"
        let key = "heatmap_v2_\(collection)_\(requestedMode)_\(scopeFilter)_\(typeGroupFilter)_\(courseFilter)"
        if let cached = await SQLiteStore.shared.loadCodable(DrillHeatmapResponse.self, scope: scope, key: key) {
            guard !Task.isCancelled else { return }
            heatmap = cached
            applyHeatmapDerivedState(cached)
        }
        if let fresh = try? await APIClient.shared.request(DrillHeatmapResponse.self, path: "/api/drill/heatmap/", queryItems: q, workspace: workspace) {
            guard !Task.isCancelled else { return }
            heatmap = fresh
            applyHeatmapDerivedState(fresh)
            await SQLiteStore.shared.saveCodable(fresh, scope: scope, key: key)
        }
    }
}

/// 120fps GPU Canvas heatmap section card matching Web `HeatmapView.vue`:
/// - Clean textless `26×26` colored squares drawn in ONE SwiftUI `Canvas` per book (zero per-cell view nodes!)
/// - O(1) coordinate hit-testing on tap + Web-exact inline question preview card
private struct HeatmapGroupSectionCard: View {
    let group: HeatmapGroup
    let workspace: LearningWorkspace
    let availableWidth: CGFloat
    let highlightState: String
    let showFormatColors: Bool
    let draftUUIDs: Set<String>
    let selectedPreview: HeatmapSelectedPreview?
    let onTapCell: (HeatmapQuestionCell) -> Void
    let onOpenQuestion: (String) -> Void
    let onDismissPreview: () -> Void
    let onSelectTopic: (Int?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(group.document)
                    .font(.subheadline.weight(.bold))
                    .lineLimit(1)
                Spacer(minLength: 8)
                if let gs = group.statistics {
                    let tot = max(1, gs.total ?? group.questions?.count ?? 1)
                    let done = gs.resolvedAttempted
                    Text("已做 \(done)/\(tot) (\(Int(Double(done) * 100 / Double(tot)))%)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else if let qs = group.questions {
                    Text("\(qs.count) 题")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            if let qs = group.questions, !qs.isEmpty {
                HeatmapCanvasMatrix(
                    cells: qs,
                    availableWidth: availableWidth,
                    highlightState: highlightState,
                    showFormatColors: showFormatColors,
                    draftUUIDs: draftUUIDs,
                    selectedUUID: selectedPreview?.cell.uuid,
                    onTapCell: onTapCell
                )

                if let preview = selectedPreview {
                    inlineQuestionPreviewCard(preview.cell)
                }
            } else if let topics = group.topics, !topics.isEmpty {
                VStack(spacing: 6) {
                    ForEach(topics) { t in
                        Button {
                            onSelectTopic(t.topicId)
                        } label: {
                            HStack {
                                Text(t.displayTitle).font(.subheadline).foregroundStyle(.primary).lineLimit(1)
                                Spacer()
                                Text("\(t.resolvedMastered)/\(t.questionCount ?? 0)")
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
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func inlineQuestionPreviewCard(_ cell: HeatmapQuestionCell) -> some View {
        let stateText: String = cell.reviewOverdue == true ? "逾期"
            : (cell.state == "mastered" || cell.state == "correct" || cell.state == "done") ? "已掌握"
            : cell.state == "review" ? "待复习" : "未做"
        let typeText: String? = {
            switch cell.typeGroup {
            case "small": return "小题"
            case "large": return "大题"
            case "short_answer": return "简答"
            default: return nil
            }
        }()
        let hasDraft = draftUUIDs.contains(cell.uuid)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(cell.label ?? (cell.order.map { "第 \($0) 题" } ?? "题目"))
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        if hasDraft {
                            Label("含草稿", systemImage: "pencil.tip.crop.circle.fill")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.orange)
                        }
                        if let typeText {
                            Text(typeText)
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.14), in: Capsule())
                                .foregroundStyle(Color.accentColor)
                        }
                        Text(stateText)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    let subtitle = [cell.coreTopic ?? cell.topic, cell.year.map { "\($0)\(cell.variant.map { " \($0)" } ?? "")" }, cell.attemptCount.map { "\($0) 次作答" }]
                        .compactMap { $0 }
                        .filter { !$0.isEmpty }
                        .joined(separator: " · ")
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                Button("关闭", action: onDismissPreview)
                    .font(.caption.weight(.medium))
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Button {
                    onOpenQuestion(cell.uuid)
                } label: {
                    Text("打开题目 →")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .ipadHover()
            }

            HeatmapCachedQuestionThumbnail(workspace: workspace, questionUUID: cell.uuid)
        }
        .padding(10)
        .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

private struct HeatmapCachedQuestionThumbnail: View {
    let workspace: LearningWorkspace
    let questionUUID: String
    @State private var previewImage: UIImage? = nil

    var body: some View {
        Group {
            if let img = previewImage {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 140, alignment: .leading)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 8))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.6))
            }
        }
        .task(id: questionUUID) {
            previewImage = nil
            let scope = "\(APIClient.shared.cacheScopePrefix)|\(workspace.rawValue)"
            guard let detail = await SQLiteStore.shared.loadOpenedQuestion(scope: scope, uuid: questionUUID),
                  let firstAsset = detail.questionAssets?.first,
                  let uiImg = await MediaDiskCache.shared.cachedImage(assetID: firstAsset.id, workspace: workspace) else { return }
            previewImage = uiImg
        }
    }
}

/// Pure GPU-rendered textless heatmap grid (`1 SwiftUI Canvas` per book, O(1) tap hit-testing + draft corner dots).
private struct HeatmapCanvasMatrix: View {
    let cells: [HeatmapQuestionCell]
    let availableWidth: CGFloat
    let highlightState: String
    let showFormatColors: Bool
    let draftUUIDs: Set<String>
    let selectedUUID: String?
    let onTapCell: (HeatmapQuestionCell) -> Void

    @Environment(\.colorScheme) private var colorScheme

    private let cellSize: CGFloat = 26
    private let spacing: CGFloat = 4
    private var pitch: CGFloat { cellSize + spacing }

    private static let masteredGreen = Color(red: 0.20, green: 0.66, blue: 0.38)
    private static let reviewAmber = Color(red: 0.85, green: 0.56, blue: 0.04)
    private static let overdueRed = Color(red: 0.86, green: 0.24, blue: 0.24)
    private static let formatSmallBlue = Color(red: 0.15, green: 0.45, blue: 0.92)
    private static let formatLargePurple = Color(red: 0.58, green: 0.28, blue: 0.88)
    private static let formatShortTeal = Color(red: 0.06, green: 0.62, blue: 0.58)

    private var columnCount: Int {
        max(1, Int(floor((availableWidth + spacing) / pitch)))
    }

    private var rowCount: Int {
        max(1, (cells.count + columnCount - 1) / columnCount)
    }

    private var gridHeight: CGFloat {
        CGFloat(rowCount) * cellSize + CGFloat(max(0, rowCount - 1)) * spacing
    }

    var body: some View {
        let cols = columnCount
        let unattemptedFill = colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.055)
        let unattemptedBorder = colorScheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.13)

        Canvas(opaque: false, rendersAsynchronously: false) { ctx, _ in
            for idx in cells.indices {
                let cell = cells[idx]
                let col = idx % cols
                let row = idx / cols
                let rect = CGRect(
                    x: CGFloat(col) * pitch,
                    y: CGFloat(row) * pitch,
                    width: cellSize,
                    height: cellSize
                )

                let isSelected = (cell.uuid == selectedUUID)
                let dimmed = !isSelected && !matchesHighlight(cell)
                let alpha: Double = dimmed ? 0.24 : 1.0
                let rounded = Path(roundedRect: rect, cornerRadius: 4)

                let fill: Color
                let isUnattempted: Bool
                if cell.reviewOverdue == true {
                    fill = Self.overdueRed
                    isUnattempted = false
                } else {
                    switch cell.state {
                    case "mastered", "correct", "done":
                        fill = Self.masteredGreen
                        isUnattempted = false
                    case "review":
                        fill = Self.reviewAmber
                        isUnattempted = false
                    default:
                        fill = unattemptedFill
                        isUnattempted = true
                    }
                }

                ctx.fill(rounded, with: .color(fill.opacity(alpha)))
                if isUnattempted {
                    ctx.stroke(rounded, with: .color(unattemptedBorder.opacity(alpha)), lineWidth: 0.75)
                }

                if showFormatColors, let stripeColor = formatStripeColor(cell.typeGroup) {
                    let stripeRect = CGRect(x: rect.minX + 1, y: rect.maxY - 3.5, width: rect.width - 2, height: 3)
                    ctx.fill(Path(roundedRect: stripeRect, cornerRadius: 1.5), with: .color(stripeColor.opacity(alpha)))
                }

                // Draw crisp 4.5pt orange corner indicator dot for questions that hold handwritten drafts
                if draftUUIDs.contains(cell.uuid) {
                    let dotRect = CGRect(x: rect.maxX - 6.0, y: rect.minY + 1.5, width: 4.5, height: 4.5)
                    ctx.fill(Path(ellipseIn: dotRect), with: .color(Color.orange.opacity(alpha)))
                }

                if isSelected {
                    let outline = Path(roundedRect: rect.insetBy(dx: 0.75, dy: 0.75), cornerRadius: 4)
                    ctx.stroke(outline, with: .color(Color.accentColor), lineWidth: 2.2)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: gridHeight)
        .contentShape(Rectangle())
        .onTapGesture(coordinateSpace: .local) { location in
            let col = Int(location.x / pitch)
            let row = Int(location.y / pitch)
            guard col >= 0, col < cols, row >= 0 else { return }
            let localX = location.x - CGFloat(col) * pitch
            let localY = location.y - CGFloat(row) * pitch
            guard localX <= cellSize + 2, localY <= cellSize + 2 else { return }
            let idx = row * cols + col
            guard idx >= 0, idx < cells.count else { return }
            Haptics.selection()
            onTapCell(cells[idx])
        }
    }

    private func matchesHighlight(_ cell: HeatmapQuestionCell) -> Bool {
        switch highlightState {
        case "unattempted": return (cell.state ?? "unattempted") == "unattempted"
        case "review": return cell.state == "review" && cell.reviewOverdue != true
        case "mastered": return cell.state == "mastered" || cell.state == "correct" || cell.state == "done"
        case "overdue": return cell.reviewOverdue == true
        case "has_draft": return draftUUIDs.contains(cell.uuid)
        default: return true
        }
    }

    private func formatStripeColor(_ typeGroup: String?) -> Color? {
        switch typeGroup {
        case "small": return Self.formatSmallBlue
        case "large": return Self.formatLargePurple
        case "short_answer": return Self.formatShortTeal
        default: return nil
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
                GPUActivityCalendarView(activityDays: block.days, accentColor: .green)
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
    @State private var selectedErrorCode: String? = nil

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
                        let normRate: (String) -> Double = { key in
                            let raw = metrics[key]?.doubleValue ?? 0
                            return raw > 1.0 ? raw / 100.0 : raw
                        }
                        let firstAcc = normRate("first_independent_accuracy")
                        let secondAcc = normRate("second_independent_accuracy")
                        let methodStartPass = max(0, 1.0 - normRate("method_start_failure_rate"))
                        let execStable = max(0, 1.0 - normRate("error_recurrence_rate"))

                        AdaptiveGlassCard {
                            VStack(alignment: .leading, spacing: 14) {
                                Text("K / M / E 三维能力仪与核心指标").font(.headline)
                                KMERingsView(
                                    knowledge: max(firstAcc, secondAcc),
                                    method: methodStartPass,
                                    execution: execStable,
                                    size: 102,
                                    showLabels: true
                                )
                                Divider()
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
                        let paretoItems: [ErrorParetoItem] = errors.compactMap { item in
                            guard let o = item.objectValue,
                                  let code = o["code"]?.stringValue else { return nil }
                            return ErrorParetoItem(
                                code: code,
                                label: o["label"]?.stringValue ?? code,
                                count: o["count"]?.intValue ?? 0
                            )
                        }
                        AdaptiveGlassCard {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text("错因分布帕累托图").font(.headline)
                                    Spacer()
                                    if let sel = selectedErrorCode {
                                        Button("清除筛选 (\(sel))") {
                                            selectedErrorCode = nil
                                        }
                                        .font(.caption2.weight(.semibold))
                                    }
                                }
                                ErrorParetoChart(
                                    items: paretoItems,
                                    selectedCode: selectedErrorCode,
                                    onSelectCode: { code in
                                        selectedErrorCode = (selectedErrorCode == code) ? nil : code
                                    }
                                )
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
