import SwiftUI

// MARK: - EI 5-Subject Selected Collections

public enum EISelectedSubject: String, CaseIterable, Identifiable {
    case circuit
    case signal
    case analog
    case digital
    case communication

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .circuit: return "电路严选"
        case .signal: return "信号与系统严选"
        case .analog: return "模电严选"
        case .digital: return "数电严选"
        case .communication: return "通信原理严选"
        }
    }

    public var apiPath: String {
        "/api/drill/\(rawValue)-selected/"
    }
}

public struct EISelectedCollectionView: View {
    public let subject: EISelectedSubject
    @Bindable public var sessionStore: AppSessionStore

    @State private var data: EISelectedResponse?
    @State private var tierFilter: String = "core" // Exact Web default!
    @State private var stateFilter: String = ""
    @State private var isLoading: Bool = false
    @State private var showPreview: Bool = false
    @State private var showReviewItems: Bool = false

    public init(subject: EISelectedSubject, sessionStore: AppSessionStore) {
        self.subject = subject
        self.sessionStore = sessionStore
    }

    private var collectionNavParams: [URLQueryItem] {
        var items: [URLQueryItem] = [
            URLQueryItem(name: "collection", value: "\(subject.rawValue)_selected"),
            URLQueryItem(name: "from", value: "\(subject.rawValue)-selected"),
        ]
        if !tierFilter.isEmpty { items.append(URLQueryItem(name: "tier", value: tierFilter)) }
        if !stateFilter.isEmpty { items.append(URLQueryItem(name: "state", value: stateFilter)) }
        return items
    }

    private var primaryStartQuestionUUID: String? {
        guard let groups = data?.groups else { return nil }
        for g in groups {
            if let q = g.questions.first(where: { $0.resolvedState == "unattempted" }) {
                return q.uuid
            }
        }
        return groups.first?.questions.first?.uuid
    }

    public var body: some View {
        List {
            Section {
                HStack {
                    Picker("层级", selection: $tierFilter) {
                        Text("核心 Core").tag("core")
                        Text("全部层级").tag("")
                        Text("进阶 Advanced").tag("advanced")
                        Text("基础 Foundation").tag("foundation")
                    }
                    .pickerStyle(.menu)
                    Spacer()
                    Picker("状态", selection: $stateFilter) {
                        Text("全部状态").tag("")
                        Text("未做").tag("unattempted")
                        Text("待复习").tag("review")
                        Text("已掌握").tag("mastered")
                    }
                    .pickerStyle(.menu)
                }

                if let startUUID = primaryStartQuestionUUID {
                    NavigationLink {
                        QuestionWorkspaceView(
                            workspace: .ei,
                            questionUUID: startUUID,
                            sessionStore: sessionStore,
                            navigationContextParams: collectionNavParams
                        )
                    } label: {
                        HStack {
                            Image(systemName: "play.fill")
                            Text("开始 / 继续刷题")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            if let ready = data?.readyCount, let total = data?.selectedCount, total > 0 {
                                Text("已就绪 \(ready)/\(total)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.white.opacity(0.9))
                            }
                            Image(systemName: "arrow.right")
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                }
            }

            if let d = data {
                if let basis = d.basis, !basis.isEmpty {
                    Section("严选口径") {
                        Text(basis).font(.caption).foregroundStyle(.secondary)
                    }
                }
                ForEach(d.groups) { group in
                    Section {
                        ForEach(group.questions) { q in
                            NavigationLink {
                                QuestionWorkspaceView(
                                    workspace: .ei,
                                    questionUUID: q.uuid,
                                    sessionStore: sessionStore,
                                    navigationContextParams: collectionNavParams
                                )
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(q.titleText).font(.subheadline.weight(.medium))
                                        Text(q.documentName).font(.caption2).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    QuestionStateBadge(state: q.resolvedState, overdue: q.reviewOverdue == true)
                                }
                            }
                        }
                    } header: {
                        HStack {
                            Text("\(group.title) (\(group.questions.count) 题)")
                            Spacer()
                            if let groupStart = group.questions.first(where: { $0.resolvedState == "unattempted" }) ?? group.questions.first {
                                NavigationLink {
                                    QuestionWorkspaceView(
                                        workspace: .ei,
                                        questionUUID: groupStart.uuid,
                                        sessionStore: sessionStore,
                                        navigationContextParams: collectionNavParams
                                    )
                                } label: {
                                    Text("刷这一组 →")
                                        .font(.caption.weight(.semibold))
                                        .textCase(nil)
                                }
                            }
                        }
                    }
                }

                if let reviewItems = d.reviewItems, !reviewItems.isEmpty {
                    Section {
                        DisclosureGroup("待核对条目 (\(reviewItems.count))", isExpanded: $showReviewItems) {
                            ForEach(Array(reviewItems.enumerated()), id: \.offset) { _, item in
                                let obj = item.objectValue
                                let label = obj?["label"]?.stringValue ?? obj?["title"]?.stringValue ?? obj?["source_label"]?.stringValue ?? "条目"
                                let reason = obj?["reason"]?.stringValue ?? obj?["note"]?.stringValue ?? ""
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(label).font(.caption.weight(.medium))
                                    if !reason.isEmpty {
                                        Text(reason).font(.caption2).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
            } else if isLoading {
                ProgressView("加载\(subject.title)…").frame(maxWidth: .infinity)
            }
        }
        .navigationTitle(subject.title)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showPreview = true
                } label: {
                    Label("全局预览", systemImage: "rectangle.grid.1x2")
                }
            }
        }
        .onChange(of: tierFilter) { _, _ in Task { await load() } }
        .onChange(of: stateFilter) { _, _ in Task { await load() } }
        .refreshable { await load() }
        .task(id: subject) { await load() }
        .sheet(isPresented: $showPreview) {
            NavigationStack {
                CollectionPreviewView(
                    workspace: .ei,
                    source: "selected",
                    extraParams: collectionNavParams.filter { $0.name != "from" },
                    sessionStore: sessionStore,
                    showCloseButton: true
                )
            }
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        var q: [URLQueryItem] = []
        if !tierFilter.isEmpty { q.append(URLQueryItem(name: "tier", value: tierFilter)) }
        if !stateFilter.isEmpty { q.append(URLQueryItem(name: "state", value: stateFilter)) }
        let scope = "\(APIClient.shared.cacheScopePrefix)|ei"
        let key = "selected_\(subject.rawValue)_\(tierFilter)_\(stateFilter)"
        if data == nil, let cached = await SQLiteStore.shared.loadCodable(EISelectedResponse.self, scope: scope, key: key) {
            data = cached
        }
        if let fresh = try? await APIClient.shared.request(EISelectedResponse.self, path: subject.apiPath, queryItems: q, workspace: .ei) {
            data = fresh
            await SQLiteStore.shared.saveCodable(fresh, scope: scope, key: key)
        }
    }
}

// MARK: - Signal & Four-Subject Formula 4-Day Closed-Book Review

public struct SignalFormulaReviewView: View {
    @Bindable public var sessionStore: AppSessionStore
    @State private var track: String = "signal" // signal | four
    @State private var payload: SignalFormulaResponse?
    @State private var revealedKeys: Set<String> = []
    @State private var recallInputs: [String: String] = [:]

    public init(sessionStore: AppSessionStore) {
        self.sessionStore = sessionStore
    }

    public var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Picker("背诵轨道", selection: $track) {
                    Text("信号与系统公式").tag("signal")
                    Text("其余四科公式").tag("four")
                }
                .pickerStyle(.segmented)
                .onChange(of: track) { _, _ in Task { await load() } }

                if let p = payload {
                    AdaptiveGlassCard {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(p.title).font(.headline)
                            Text("日期 \(p.date) · 第 \(p.cycleDay ?? 1) 天循环 · 预计 \(p.durationMinutes ?? 15) 分钟")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    ForEach(p.recall) { item in
                        formulaRecallCard(item)
                    }

                    if !p.core.isEmpty {
                        AdaptiveGlassCard {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("今日核心公式速览").font(.headline)
                                ForEach(p.core) { item in
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(item.title).font(.subheadline.weight(.semibold))
                                        KaTeXMarkdownView(markdown: item.resolvedFormula)
                                            .frame(minHeight: 72)
                                    }
                                    Divider()
                                }
                            }
                        }
                    }

                    if let apps = p.applications, !apps.isEmpty {
                        AdaptiveGlassCard {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("配套应用真题").font(.headline)
                                ForEach(apps) { q in
                                    NavigationLink {
                                        QuestionWorkspaceView(workspace: .ei, questionUUID: q.uuid, sessionStore: sessionStore)
                                    } label: {
                                        HStack {
                                            Text(q.titleText).font(.subheadline.weight(.medium))
                                            Spacer()
                                            Image(systemName: "chevron.right").font(.caption)
                                        }
                                        .padding(.vertical, 4)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                } else {
                    ProgressView("加载今日公式背诵计划…").padding(.top, 48)
                }
            }
            .padding(16)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("公式闭卷背诵")
        .task { await load() }
    }

    private func formulaRecallCard(_ item: SignalFormulaItem) -> some View {
        let key = item.resolvedKey
        let revealed = revealedKeys.contains(key)
        return AdaptiveGlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(item.title).font(.headline)
                    Spacer()
                    if let g = item.resolvedGrade {
                        Text("评级 \(g)").font(.caption.bold()).foregroundStyle(.tint)
                    }
                }
                if let prompt = item.prompt, !prompt.isEmpty {
                    Text(prompt).font(.subheadline).foregroundStyle(.secondary)
                }
                TextField("默写核心表达式或推导要点…", text: Binding(
                    get: { recallInputs[key] ?? "" },
                    set: { recallInputs[key] = $0 }
                ))
                .textFieldStyle(.roundedBorder)

                HStack {
                    Button(revealed ? "收起公式" : "核对标准公式") {
                        if revealed { revealedKeys.remove(key) } else { revealedKeys.insert(key) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Spacer()

                    ForEach(["A", "B", "C"], id: \.self) { grade in
                        Button(grade) {
                            Task { await gradeFormula(key: key, grade: grade) }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(grade == "A" ? .green : (grade == "B" ? .orange : .red))
                        .controlSize(.small)
                    }
                }

                if revealed {
                    KaTeXMarkdownView(markdown: item.resolvedFormula)
                        .frame(minHeight: 80)
                }
            }
        }
    }

    private func load() async {
        payload = try? await APIClient.shared.request(
            SignalFormulaResponse.self,
            path: "/api/drill/signal-formulas/",
            queryItems: [URLQueryItem(name: "track", value: track)],
            workspace: .ei
        )
    }

    private func gradeFormula(key: String, grade: String) async {
        _ = try? await OfflineSyncEngine.shared.executeOrEnqueue(
            method: "POST",
            path: "/api/drill/signal-formulas/",
            workspace: .ei,
            jsonBody: ["formula_key": key, "grade": grade],
            summary: "公式评级 \(grade)"
        )
        await load()
    }
}

// MARK: - EI 892 Cockpit

public struct EICockpitView: View {
    @State private var cockpit: EICockpitResponse?
    @State private var selectedCourseIndex: Int? = nil

    public init() {}

    public var body: some View {
        ScrollViewReader { proxy in
            List {
                if let cp = cockpit {
                    Section("892 考纲总览") {
                        LabeledContent("整体覆盖率", value: String(format: "%.1f%%", cp.coveragePercent))
                        LabeledContent("到期复习知识点", value: "\(cp.dueCount)")
                        HStack {
                            gradeBadge("A", cp.counts["A"] ?? 0, .green)
                            gradeBadge("B", cp.counts["B"] ?? 0, .blue)
                            gradeBadge("C", cp.counts["C"] ?? 0, .orange)
                            gradeBadge("D", cp.counts["D"] ?? 0, .red)
                        }

                        StackedMasteryBar(
                            segments: gradeSegments(counts: cp.counts, totalTopics: nil),
                            height: 10,
                            showLegend: true,
                            showPercentages: true
                        )
                        .padding(.vertical, 4)

                        if cp.courses.count >= 3 {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("五科考纲雷达（覆盖率 vs A+B 掌握）")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                PolygonRadarChart(
                                    axes: cp.courses.map { course in
                                        RadarAxisItem(
                                            id: course.code,
                                            label: course.label,
                                            shortLabel: shortCourseName(course.label),
                                            detail: "覆盖 \(Int(course.coveragePercent.rounded()))%"
                                        )
                                    },
                                    series: [
                                        RadarSeries(
                                            name: "覆盖率",
                                            color: .blue,
                                            values: cp.courses.map(\.coveragePercent)
                                        ),
                                        RadarSeries(
                                            name: "A+B 掌握",
                                            color: .green,
                                            values: cp.courses.map { courseABMasteryPercent($0) }
                                        ),
                                    ],
                                    maxValue: 100,
                                    selectedAxisIndex: selectedCourseIndex,
                                    onSelectAxis: { idx in
                                        guard idx >= 0, idx < cp.courses.count else { return }
                                        selectedCourseIndex = idx
                                        let targetId = "course-\(cp.courses[idx].code)"
                                        withAnimation(.snappy) {
                                            proxy.scrollTo(targetId, anchor: .top)
                                        }
                                    }
                                )
                            }
                            .padding(.vertical, 4)
                        }
                    }

                    ForEach(Array(cp.courses.enumerated()), id: \.element.id) { cIdx, course in
                        let abPct = Int(courseABMasteryPercent(course).rounded())
                        Section("\(course.label) · 覆盖 \(Int(course.coveragePercent.rounded()))% · A+B \(abPct)%") {
                            StackedMasteryBar(
                                segments: gradeSegments(counts: course.counts, totalTopics: course.topics.count),
                                height: 9,
                                showLegend: true,
                                showPercentages: false
                            )
                            .padding(.vertical, 4)
                            .id("course-\(course.code)")
                            .listRowBackground(
                                selectedCourseIndex == cIdx
                                    ? Color.accentColor.opacity(0.08)
                                    : Color(uiColor: .secondarySystemGroupedBackground)
                            )

                            ForEach(course.topics) { topic in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(topic.title).font(.subheadline)
                                        HStack(spacing: 8) {
                                            if let qc = topic.questionCount {
                                                Text("\(qc) 题").font(.caption2).foregroundStyle(.secondary)
                                            }
                                            if topic.due == true {
                                                Text("到期复习")
                                                    .font(.caption2.weight(.semibold))
                                                    .foregroundStyle(.orange)
                                            }
                                        }
                                    }
                                    Spacer()
                                    if let tid = topic.resolvedTopicId {
                                        Menu(topic.grade ?? "未评") {
                                            ForEach(["A", "B", "C", "D"], id: \.self) { g in
                                                Button("评为 \(g)") {
                                                    Haptics.success()
                                                    Task { await updateTopicGrade(topicId: tid, grade: g) }
                                                }
                                            }
                                        }
                                        .buttonStyle(.bordered)
                                        .tint(gradeTint(topic.grade))
                                        .controlSize(.mini)
                                        .ipadHover()
                                    }
                                }
                                .ipadHover()
                            }
                        }
                    }
                } else {
                    ProgressView("加载 892 考纲驾驶舱…").frame(maxWidth: .infinity)
                }
            }
            .navigationTitle("892 驾驶舱")
            .refreshable { await load() }
            .task { await load() }
        }
    }

    private func shortCourseName(_ label: String) -> String {
        if label.contains("电路") { return "电路" }
        if label.contains("信号") { return "信号" }
        if label.contains("模拟") || label.contains("模电") { return "模电" }
        if label.contains("数字") || label.contains("数电") { return "数电" }
        if label.contains("通信") { return "通信" }
        return String(label.prefix(4))
    }

    private func courseABMasteryPercent(_ course: EICockpitCourse) -> Double {
        let a = course.counts["A"] ?? 0
        let b = course.counts["B"] ?? 0
        let c = course.counts["C"] ?? 0
        let d = course.counts["D"] ?? 0
        let denom = max(1, max(course.topics.count, a + b + c + d))
        return Double(a + b) / Double(denom) * 100.0
    }

    private func gradeSegments(counts: [String: Int], totalTopics: Int?) -> [MasteryBarSegment] {
        let a = counts["A"] ?? 0
        let b = counts["B"] ?? 0
        let c = counts["C"] ?? 0
        let d = counts["D"] ?? 0
        var segs = [
            MasteryBarSegment(id: "A", label: "A", count: a, color: .green),
            MasteryBarSegment(id: "B", label: "B", count: b, color: .blue),
            MasteryBarSegment(id: "C", label: "C", count: c, color: .orange),
            MasteryBarSegment(id: "D", label: "D", count: d, color: .red),
        ]
        if let totalTopics {
            let unrated = max(0, totalTopics - (a + b + c + d))
            if unrated > 0 {
                segs.append(MasteryBarSegment(id: "U", label: "未评", count: unrated, color: .secondary.opacity(0.35)))
            }
        }
        return segs
    }

    private func gradeTint(_ grade: String?) -> Color {
        switch grade {
        case "A": return .green
        case "B": return .blue
        case "C": return .orange
        case "D": return .red
        default: return .secondary
        }
    }

    private func gradeBadge(_ g: String, _ count: Int, _ color: Color) -> some View {
        VStack {
            Text(g).font(.caption.bold()).foregroundStyle(color)
            Text("\(count)").font(.subheadline.monospacedDigit())
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(color.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
    }

    private func load() async {
        cockpit = try? await APIClient.shared.request(EICockpitResponse.self, path: "/api/drill/cockpit/", workspace: .ei)
    }

    private func updateTopicGrade(topicId: Int, grade: String) async {
        _ = try? await OfflineSyncEngine.shared.executeOrEnqueue(
            method: "PATCH",
            path: "/api/drill/cockpit/topics/\(topicId)/",
            workspace: .ei,
            jsonBody: ["grade": grade, "reviewed": true],
            summary: "更新892考点评级 \(grade)"
        )
        await load()
    }
}

// MARK: - EI Batch PDF Page Status Entry

public struct PdfPageStatusView: View {
    @State private var course: String = "circuit"
    @State private var questionPages: String = ""
    @State private var pairedPages: String = ""
    @State private var result: String = "correct"
    @State private var note: String = ""
    @State private var previewSummary: String?
    @State private var isSubmitting: Bool = false

    public init() {}

    public var body: some View {
        Form {
            Section("按原书 PDF 页码批量录入状态") {
                Picker("科目", selection: $course) {
                    Text("电路").tag("circuit")
                    Text("信号").tag("signal")
                    Text("模电").tag("analog")
                    Text("数电").tag("digital")
                    Text("通信").tag("communication")
                }
                TextField("题册页码（如 12-15,18）", text: $questionPages)
                TextField("配套答案册页码（可选）", text: $pairedPages)
                Picker("录入结果", selection: $result) {
                    Text("已掌握").tag("correct")
                    Text("待复习").tag("review")
                }
                .pickerStyle(.segmented)
                TextField("批量追加笔记（可选）", text: $note)
            }

            if let previewSummary {
                Section("匹配预览") {
                    Text(previewSummary).font(.footnote)
                }
            }

            Section {
                Button("先预览匹配题目") { Task { await submit(action: "preview") } }
                    .disabled(isSubmitting || questionPages.isEmpty)
                Button("确认批量写入") { Task { await submit(action: "apply") } }
                    .buttonStyle(.borderedProminent)
                    .disabled(isSubmitting || questionPages.isEmpty)
            }
        }
        .navigationTitle("PDF 页码批量录入")
    }

    private func submit(action: String) async {
        isSubmitting = true
        defer { isSubmitting = false }
        let body: [String: Any] = [
            "action": action,
            "course": course,
            "question_pages": questionPages,
            "paired_pages": pairedPages,
            "result": result,
            "note": note,
        ]
        if let json = try? await APIClient.shared.requestJSON(method: "POST", path: "/api/drill/pdf-page-status/", workspace: .ei, jsonBody: body),
           let obj = json.objectValue {
            let count = obj["matched_count"]?.intValue ?? obj["updated_count"]?.intValue ?? 0
            previewSummary = action == "preview" ? "预计匹配 \(count) 题，请确认后点击「确认批量写入」。" : "已成功批量写入 \(count) 题！"
        } else {
            previewSummary = "提交失败，请检查页码格式或网络连接。"
        }
    }
}
