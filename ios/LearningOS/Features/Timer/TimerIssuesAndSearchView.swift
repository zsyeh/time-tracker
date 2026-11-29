import SwiftUI

public struct TimerIssuesView: View {
    @State private var issues: [LearningIssue] = []
    @State private var statusFilter: String = "active" // active | resolved | all
    @State private var searchText: String = ""
    @State private var showCreateSheet: Bool = false

    private let issueTypes: [(String, String)] = [
        ("concept_error", "概念漏洞"),
        ("calculation_error", "计算失误"),
        ("recognition_error", "题型识别"),
        ("memory_error", "公式记忆"),
        ("speed_problem", "速度偏慢"),
        ("careless_error", "审题粗心"),
        ("strategy_problem", "策略失当"),
    ]

    public init() {}

    public var body: some View {
        List {
            Section {
                Picker("状态", selection: $statusFilter) {
                    Text("待解决").tag("active")
                    Text("已解决").tag("resolved")
                    Text("全部").tag("all")
                }
                .pickerStyle(.segmented)
            }

            ForEach(filteredIssues) { issue in
                HStack(alignment: .top, spacing: 12) {
                    Button {
                        Task { await toggleResolved(issue) }
                    } label: {
                        Image(systemName: issue.resolved ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(issue.resolved ? .green : .secondary)
                    }
                    .buttonStyle(.plain)

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(StudySubject(rawValue: issue.subject)?.displayName ?? issue.subject)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tint)
                            Text("·")
                            Text(labelForType(issue.issueType))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if let topic = issue.topic, !topic.isEmpty {
                                Text("· \(topic)").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Text(issue.description).font(.body)
                        if let sol = issue.solution, !sol.isEmpty {
                            Text("解法：\(sol)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .swipeActions {
                    Button(role: .destructive) {
                        Task { await deleteIssue(issue) }
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                }
            }
        }
        .searchable(text: $searchText, prompt: "筛选问题本")
        .navigationTitle("问题本")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showCreateSheet = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .refreshable { await load() }
        .task { await load() }
        .sheet(isPresented: $showCreateSheet) {
            CreateIssueSheet(issueTypes: issueTypes) { body in
                Task { await createIssue(body) }
            }
        }
    }

    private var filteredIssues: [LearningIssue] {
        issues.filter { item in
            if statusFilter == "active" && item.resolved { return false }
            if statusFilter == "resolved" && !item.resolved { return false }
            if !searchText.isEmpty {
                let q = searchText.lowercased()
                return item.description.lowercased().contains(q)
                    || (item.topic?.lowercased().contains(q) ?? false)
                    || (item.solution?.lowercased().contains(q) ?? false)
            }
            return true
        }
    }

    private func labelForType(_ raw: String) -> String {
        issueTypes.first(where: { $0.0 == raw })?.1 ?? raw
    }

    private func load() async {
        let scope = "\(APIClient.shared.cacheScopePrefix)|timer"
        if issues.isEmpty, let cached = await SQLiteStore.shared.loadCodable(PaginatedResponse<LearningIssue>.self, scope: scope, key: "issues_p1") {
            issues = cached.results
        }
        if let fresh = try? await APIClient.shared.request(PaginatedResponse<LearningIssue>.self, path: "/api/issues/") {
            issues = fresh.results
            await SQLiteStore.shared.saveCodable(fresh, scope: scope, key: "issues_p1")
        }
    }

    private func createIssue(_ body: [String: Any]) async {
        _ = try? await OfflineSyncEngine.shared.executeOrEnqueue(
            method: "POST",
            path: "/api/issues/",
            jsonBody: body,
            summary: "新增问题记录"
        )
        await load()
    }

    private func toggleResolved(_ issue: LearningIssue) async {
        _ = try? await OfflineSyncEngine.shared.executeOrEnqueue(
            method: "PATCH",
            path: "/api/issues/\(issue.id)/",
            jsonBody: ["resolved": !issue.resolved],
            summary: "切换问题解决状态"
        )
        await load()
    }

    private func deleteIssue(_ issue: LearningIssue) async {
        _ = try? await OfflineSyncEngine.shared.executeOrEnqueue(
            method: "DELETE",
            path: "/api/issues/\(issue.id)/",
            jsonBody: [:],
            summary: "删除问题记录"
        )
        issues.removeAll { $0.id == issue.id }
    }
}

private struct CreateIssueSheet: View {
    let issueTypes: [(String, String)]
    let onCreate: ([String: Any]) -> Void

    @State private var subject: StudySubject = .math
    @State private var issueType: String = "concept_error"
    @State private var topic: String = ""
    @State private var description: String = ""
    @State private var solution: String = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Picker("科目", selection: $subject) {
                    ForEach(StudySubject.allCases) { s in Text(s.displayName).tag(s) }
                }
                Picker("问题类型", selection: $issueType) {
                    ForEach(issueTypes, id: \.0) { t in Text(t.1).tag(t.0) }
                }
                TextField("主题 / 章节（可选）", text: $topic)
                Section("问题描述") {
                    TextEditor(text: $description).frame(minHeight: 100)
                }
                Section("解决策略（可选）") {
                    TextEditor(text: $solution).frame(minHeight: 80)
                }
            }
            .navigationTitle("新增学习问题")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        onCreate([
                            "subject": subject.rawValue,
                            "issue_type": issueType,
                            "topic": topic,
                            "description": description,
                            "solution": solution,
                        ])
                        dismiss()
                    }
                    .disabled(description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

public struct TimerGlobalSearchView: View {
    public var showCloseButton: Bool
    @State private var query: String = ""
    @State private var results: [GlobalSearchItem] = []
    @State private var isSearching: Bool = false
    @Environment(\.dismiss) private var dismiss

    public init(showCloseButton: Bool = false) {
        self.showCloseButton = showCloseButton
    }

    public var body: some View {
        List {
            if isSearching {
                ProgressView("搜索中…")
            } else if results.isEmpty && !query.isEmpty {
                ContentUnavailableView.search(text: query)
            } else {
                ForEach(results) { item in
                    if item.kind == "session", let uuid = item.sessionUuid {
                        NavigationLink {
                            TimerSessionDetailView(sessionUUID: uuid)
                        } label: {
                            resultRow(item)
                        }
                    } else {
                        resultRow(item)
                    }
                }
            }
        }
        .searchable(text: $query, prompt: "全局搜索 Session 笔记与问题本")
        .onChange(of: query) { _, newValue in
            Task { await performSearch(newValue) }
        }
        .navigationTitle("全局搜索")
        .toolbar {
            if showCloseButton {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
        }
    }

    private func resultRow(_ item: GlobalSearchItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label(item.kind == "session" ? "记录" : "问题", systemImage: item.kind == "session" ? "doc.text" : "exclamationmark.bubble")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tint)
                Spacer()
                if let t = item.occurredAt {
                    Text(LearningTime.formatTimestamp(t)).font(.caption2).foregroundStyle(.secondary)
                }
            }
            Text(item.title).font(.headline)
            if let snippet = item.snippet, !snippet.isEmpty {
                Text(snippet).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
    }

    private func performSearch(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { results = []; return }
        try? await Task.sleep(for: .milliseconds(250))
        guard trimmed == query.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
        isSearching = true
        defer { isSearching = false }
        if let resp = try? await APIClient.shared.request(
            GlobalSearchResponse.self,
            path: "/api/search/",
            queryItems: [URLQueryItem(name: "q", value: trimmed), URLQueryItem(name: "limit", value: "18")]
        ) {
            results = resp.results
        }
    }
}
