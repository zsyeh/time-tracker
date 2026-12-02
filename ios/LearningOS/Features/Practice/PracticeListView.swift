import SwiftUI

public struct PracticeFilterState: Equatable {
    public var query: String = ""
    public var documentId: Int? = nil
    public var topicId: Int? = nil
    public var status: String = "all" // all | unattempted | mastered | review | overdue
    public var typeGroup: String = ""
    public var examType: String = ""
    public var sourceCategory: String = ""
    public var onlyFavorite: Bool = false
    public var onlyReviewLater: Bool = false
    public var includeStructure: Bool = false
    public var sort: String = "source" // source | relevance

    public init() {}

    public func toQueryItems(page: Int) -> [URLQueryItem] {
        var items = [URLQueryItem(name: "page", value: String(page))]
        if !query.isEmpty { items.append(URLQueryItem(name: "q", value: query)) }
        if let doc = documentId { items.append(URLQueryItem(name: "document", value: String(doc))) }
        if let topic = topicId { items.append(URLQueryItem(name: "topic", value: String(topic))) }
        if status != "all" { items.append(URLQueryItem(name: "status", value: status)) }
        if !typeGroup.isEmpty { items.append(URLQueryItem(name: "type_group", value: typeGroup)) }
        if !examType.isEmpty { items.append(URLQueryItem(name: "exam_type", value: examType)) }
        if !sourceCategory.isEmpty { items.append(URLQueryItem(name: "source_category", value: sourceCategory)) }
        if onlyFavorite { items.append(URLQueryItem(name: "favorite", value: "1")) }
        if onlyReviewLater { items.append(URLQueryItem(name: "review_later", value: "1")) }
        if includeStructure { items.append(URLQueryItem(name: "include_structure", value: "1")) }
        if sort != "source" { items.append(URLQueryItem(name: "sort", value: sort)) }
        return items
    }

    public var activeFilterCount: Int {
        var c = 0
        if documentId != nil { c += 1 }
        if topicId != nil { c += 1 }
        if status != "all" { c += 1 }
        if !typeGroup.isEmpty { c += 1 }
        if !examType.isEmpty { c += 1 }
        if !sourceCategory.isEmpty { c += 1 }
        if onlyFavorite { c += 1 }
        if onlyReviewLater { c += 1 }
        return c
    }
}

public struct PracticeListView: View {
    public let workspace: LearningWorkspace
    @Bindable public var sessionStore: AppSessionStore

    @State private var catalog: DrillCatalogResponse?
    @State private var questions: [QuestionSummary] = []
    @State private var typeStats: [String: JSONValue] = [:]
    @State private var suggestions: [SearchSuggestionItem] = []
    @State private var filters = PracticeFilterState()
    @State private var page: Int = 1
    @State private var totalCount: Int = 0
    @State private var hasMore: Bool = false
    @State private var isLoading: Bool = false
    @State private var showFilters: Bool = false
    @State private var showPreview: Bool = false
    @State private var directQuestionUUID: String?
    @State private var draftPresence = DraftPresenceStore.shared
    @State private var onlyWithDraft: Bool = false

    private var practiceDraftScope: String {
        "\(APIClient.shared.cacheScopePrefix)|\(workspace.rawValue)"
    }

    private var displayedQuestions: [QuestionSummary] {
        guard onlyWithDraft else { return questions }
        let set = draftPresence.draftUUIDs(for: practiceDraftScope)
        return questions.filter { set.contains($0.uuid) }
    }
    @State private var errorMessage: String?

    public init(
        workspace: LearningWorkspace,
        sessionStore: AppSessionStore,
        initialDocumentId: Int? = nil,
        initialTopicId: Int? = nil,
        initialStatus: String = "all",
        initialTypeGroup: String = "",
        initialSourceCategory: String = ""
    ) {
        self.workspace = workspace
        self.sessionStore = sessionStore
        var f = PracticeFilterState()
        f.documentId = initialDocumentId
        f.topicId = initialTopicId
        f.status = initialStatus
        f.typeGroup = initialTypeGroup
        f.sourceCategory = initialSourceCategory
        self._filters = State(initialValue: f)
    }

    private var lastOpenedUUID: String? {
        let raw = UserDefaults.standard.string(forKey: "learning_last_opened_\(workspace.rawValue)")
        return (raw?.isEmpty == false) ? raw : nil
    }

    private var questionNavigationContext: [URLQueryItem] {
        var items = filters.toQueryItems(page: 1).filter { $0.name != "page" }
        items.append(URLQueryItem(name: "from", value: "practice"))
        return items
    }

    public var body: some View {
        List {
            Section {
                OfflineStatusBanner()
                    .listRowInsets(EdgeInsets())

                if let resumeUUID = lastOpenedUUID {
                    NavigationLink {
                        QuestionWorkspaceView(
                            workspace: workspace,
                            questionUUID: resumeUUID,
                            sessionStore: sessionStore,
                            navigationContextParams: questionNavigationContext
                        )
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "play.circle.fill")
                                .foregroundStyle(Color.accentColor)
                            Text("继续上次做题")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Text("一键续刷")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        quickFilterChip("全部", active: filters.status == "all") { filters.status = "all" }
                        quickFilterChip("未做", active: filters.status == "unattempted") { filters.status = "unattempted" }
                        quickFilterChip("逾期", active: filters.status == "overdue") { filters.status = "overdue" }
                        quickFilterChip("待复习", active: filters.status == "review") { filters.status = "review" }
                        quickFilterChip("已掌握", active: filters.status == "mastered") { filters.status = "mastered" }
                        quickFilterChip("收藏", active: filters.onlyFavorite) { filters.onlyFavorite.toggle() }
                        let draftCount = draftPresence.draftUUIDs(for: practiceDraftScope).count
                        if draftCount > 0 {
                            quickFilterChip("有草稿 \(draftCount)", active: onlyWithDraft) {
                                Haptics.selection()
                                onlyWithDraft.toggle()
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }

                // Clickable typeStatistics chips (小题 / 大题 / 简答) matching Web ExamTypeControls
                let smallCount = typeStatCount("small")
                let largeCount = typeStatCount("large")
                let shortCount = typeStatCount("short_answer")
                if smallCount > 0 || largeCount > 0 || shortCount > 0 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            if smallCount > 0 {
                                quickFilterChip("小题 \(smallCount)", active: filters.typeGroup == "small") {
                                    filters.typeGroup = filters.typeGroup == "small" ? "" : "small"
                                    Task { await loadQuestions(reset: true) }
                                }
                            }
                            if largeCount > 0 {
                                quickFilterChip("大题 \(largeCount)", active: filters.typeGroup == "large") {
                                    filters.typeGroup = filters.typeGroup == "large" ? "" : "large"
                                    Task { await loadQuestions(reset: true) }
                                }
                            }
                            if workspace == .ei && shortCount > 0 {
                                quickFilterChip("简答 \(shortCount)", active: filters.typeGroup == "short_answer") {
                                    filters.typeGroup = filters.typeGroup == "short_answer" ? "" : "short_answer"
                                    Task { await loadQuestions(reset: true) }
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }

                if !suggestions.isEmpty && !filters.query.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(suggestions) { sug in
                                Button {
                                    applySuggestion(sug)
                                } label: {
                                    HStack(spacing: 4) {
                                        if sug.kind == "question_id" {
                                            Image(systemName: "number.circle.fill").font(.caption2)
                                        } else if sug.kind == "document" {
                                            Image(systemName: "book.closed").font(.caption2)
                                        } else if sug.kind == "topic" {
                                            Image(systemName: "tag").font(.caption2)
                                        }
                                        Text(sug.label)
                                    }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }
                    }
                }
            }

            if let errorMessage {
                Section {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.footnote)
                }
            }

            Section("共 \(onlyWithDraft ? displayedQuestions.count : totalCount) 题（按需打开缓存）") {
                if displayedQuestions.isEmpty && isLoading {
                    ProgressView("正在加载题单…").frame(maxWidth: .infinity)
                } else if displayedQuestions.isEmpty {
                    ContentUnavailableView("无匹配题目", systemImage: "doc.text.magnifyingglass", description: Text("尝试调整筛选条件或下拉刷新"))
                } else {
                    let orderedUUIDs: [String]? = onlyWithDraft ? displayedQuestions.map(\.uuid) : nil
                    ForEach(displayedQuestions) { q in
                        NavigationLink {
                            QuestionWorkspaceView(
                                workspace: workspace,
                                questionUUID: q.uuid,
                                sessionStore: sessionStore,
                                navigationContextParams: questionNavigationContext,
                                orderedQuestionUUIDs: orderedUUIDs,
                                orderedCollectionLabel: onlyWithDraft ? "含草稿" : nil
                            )
                        } label: {
                            questionRow(q)
                        }
                    }
                    if hasMore && !onlyWithDraft {
                        Button("加载下一页") {
                            Task { await loadQuestions(reset: false) }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .searchable(text: $filters.query, prompt: workspace == .ei ? "搜索 892 题目、ID编号、书目或考点" : "搜索数学题目、ID编号(如 8859)或章节")
        .onSubmit(of: .search) { Task { await loadQuestions(reset: true) } }
        .onChange(of: filters.query) { _, newVal in
            Task { await fetchSuggestions(newVal) }
        }
        .onChange(of: filters.status) { _, _ in Task { await loadQuestions(reset: true) } }
        .onChange(of: filters.onlyFavorite) { _, _ in Task { await loadQuestions(reset: true) } }
        .navigationTitle(workspace == .ei ? "892 题库练习" : "数学题库练习")
        .navigationDestination(item: $directQuestionUUID) { qUUID in
            QuestionWorkspaceView(
                workspace: workspace,
                questionUUID: qUUID,
                sessionStore: sessionStore,
                navigationContextParams: questionNavigationContext
            )
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    showPreview = true
                } label: {
                    Label("全局预览", systemImage: "rectangle.grid.1x2")
                }

                Button {
                    showFilters = true
                } label: {
                    Label("筛选", systemImage: filters.activeFilterCount > 0 ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }
            }
        }
        .refreshable { await loadQuestions(reset: true) }
        .task(id: workspace) {
            async let draftsTask: Void = draftPresence.refresh(scope: practiceDraftScope)
            await loadCatalog()
            await loadQuestions(reset: true)
            _ = await draftsTask
        }
        .sheet(isPresented: $showFilters) {
            PracticeFilterSheet(filters: $filters, catalog: catalog, workspace: workspace) {
                Task { await loadQuestions(reset: true) }
            }
        }
        .sheet(isPresented: $showPreview) {
            NavigationStack {
                CollectionPreviewView(
                    workspace: workspace,
                    source: "practice",
                    extraParams: filters.toQueryItems(page: 1).filter { $0.name != "page" },
                    sessionStore: sessionStore,
                    showCloseButton: true
                )
            }
        }
    }

    private func quickFilterChip(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(active ? Color.accentColor : Color.primary.opacity(0.07), in: Capsule())
                .foregroundStyle(active ? .white : .primary)
        }
        .buttonStyle(.plain)
        .ipadHover()
    }

    private func questionRow(_ q: QuestionSummary) -> some View {
        let hasDraft = draftPresence.hasDraft(for: q.uuid, scope: practiceDraftScope)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 6) {
                Text(q.titleText)
                    .font(.headline)
                    .lineLimit(1)
                if let qid = q.questionId {
                    Text("ID \(qid)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
                }
                if hasDraft {
                    Image(systemName: "pencil.tip.crop.circle.fill")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .help("本题已有手写草稿")
                }
                if q.isFavorite == true {
                    Image(systemName: "star.fill").font(.caption2).foregroundStyle(.yellow)
                }
                if q.reviewLater == true {
                    Image(systemName: "bookmark.fill").font(.caption2).foregroundStyle(.indigo)
                }
                Spacer()
                QuestionStateBadge(state: q.resolvedState, overdue: q.reviewOverdue == true)
            }
            HStack(spacing: 6) {
                if !q.documentName.isEmpty {
                    Text(q.documentName).lineLimit(1)
                }
                if !q.topicName.isEmpty {
                    Text("· \(q.topicName)").lineLimit(1)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            if let excerpt = q.promptExcerpt, !excerpt.isEmpty {
                Text(excerpt).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .padding(.vertical, 3)
    }

    private func loadCatalog() async {
        let scope = "\(APIClient.shared.cacheScopePrefix)|\(workspace.rawValue)"
        if let cached = await SQLiteStore.shared.loadCodable(DrillCatalogResponse.self, scope: scope, key: "catalog") {
            catalog = cached
        }
        if let fresh = try? await APIClient.shared.request(DrillCatalogResponse.self, path: "/api/drill/catalog/", workspace: workspace) {
            catalog = fresh
            await SQLiteStore.shared.saveCodable(fresh, scope: scope, key: "catalog")
        }
    }

    private func loadQuestions(reset: Bool) async {
        if reset { page = 1 } else { page += 1 }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        let scope = "\(APIClient.shared.cacheScopePrefix)|\(workspace.rawValue)"
        let queryItems = filters.toQueryItems(page: page)
        let cacheKey = "qlist_\(queryItems.map { "\($0.name)=\($0.value ?? "")" }.joined(separator: "&"))"

        do {
            let resp = try await APIClient.shared.request(
                QuestionListResponse.self,
                path: "/api/drill/questions/",
                queryItems: queryItems,
                workspace: workspace
            )
            totalCount = resp.count
            typeStats = resp.typeStatistics ?? [:]
            hasMore = resp.next != nil
            if reset { questions = resp.results } else { questions.append(contentsOf: resp.results) }
            await SQLiteStore.shared.saveCodable(resp, scope: scope, key: cacheKey)
        } catch APIError.offline {
            if reset, let cached = await SQLiteStore.shared.loadCodable(QuestionListResponse.self, scope: scope, key: cacheKey) {
                totalCount = cached.count
                typeStats = cached.typeStatistics ?? [:]
                questions = cached.results
                hasMore = false
            } else {
                errorMessage = "当前离线，仅展示已浏览缓存过的列表"
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func typeStatCount(_ key: String) -> Int {
        if let obj = typeStats[key]?.objectValue {
            return obj["total"]?.intValue ?? obj["count"]?.intValue ?? 0
        }
        return typeStats[key]?.intValue ?? 0
    }

    private func applySuggestion(_ sug: SearchSuggestionItem) {
        if sug.kind == "question_id", let qUUID = sug.filters?.questionUuid, !qUUID.isEmpty {
            suggestions = []
            directQuestionUUID = qUUID
            return
        }
        if sug.kind == "document", let docId = sug.filters?.document {
            filters.documentId = docId
            filters.topicId = nil
            filters.query = ""
        } else if sug.kind == "topic", let topicId = sug.filters?.topic {
            filters.topicId = topicId
            if let docId = sug.filters?.document { filters.documentId = docId }
            filters.query = ""
        } else {
            filters.query = sug.query ?? sug.label
        }
        suggestions = []
        Task { await loadQuestions(reset: true) }
    }

    private func fetchSuggestions(_ q: String) async {
        let trimmed = q.trimmingCharacters(in: .whitespacesAndNewlines)
        let isIdLike = !trimmed.isEmpty && (trimmed.allSatisfy(\.isNumber) || trimmed.hasPrefix("#") || trimmed.lowercased().hasPrefix("id:") || trimmed.lowercased().hasPrefix("id "))
        guard trimmed.count >= 2 || isIdLike else { suggestions = []; return }
        try? await Task.sleep(for: .milliseconds(250))
        guard trimmed == filters.query.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
        if let resp = try? await APIClient.shared.request(
            SearchSuggestionsResponse.self,
            path: "/api/drill/search/suggestions/",
            queryItems: [URLQueryItem(name: "q", value: trimmed), URLQueryItem(name: "limit", value: "6")],
            workspace: workspace
        ) {
            suggestions = resp.results
        }
    }
}

private struct PracticeFilterSheet: View {
    @Binding var filters: PracticeFilterState
    let catalog: DrillCatalogResponse?
    let workspace: LearningWorkspace
    let onApply: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("书目与章节") {
                    Picker("书目", selection: $filters.documentId) {
                        Text("全部书目").tag(Int?.none)
                        ForEach(catalog?.documents ?? []) { doc in
                            Text(doc.label).tag(Int?.some(doc.id))
                        }
                    }
                    let matchingTopics = (catalog?.topics ?? []).filter { filters.documentId == nil || $0.documentId == filters.documentId }
                    Picker("知识点 / 章节", selection: $filters.topicId) {
                        Text("全部章节").tag(Int?.none)
                        ForEach(matchingTopics.prefix(200)) { topic in
                            Text(topic.label).tag(Int?.some(topic.id))
                        }
                    }
                }

                Section("题型与来源") {
                    Picker("来源分类", selection: $filters.sourceCategory) {
                        Text("全部来源").tag("")
                        Text("历年真题").tag("past_exam")
                        Text("模拟卷").tag("mock_exam")
                        Text("习题集").tag("workbook")
                        Text("教材/讲义").tag("textbook")
                    }
                    Picker("大类", selection: $filters.typeGroup) {
                        Text("全部题型").tag("")
                        Text("小题").tag("small")
                        Text("大题").tag("large")
                        if workspace == .ei {
                            Text("简答").tag("short_answer")
                        }
                    }
                    Picker("细分题型", selection: $filters.examType) {
                        Text("不限").tag("")
                        Text("选择题").tag("choice")
                        Text("填空题").tag("fill")
                        if workspace == .ei {
                            Text("判断题").tag("judgment")
                            Text("简答题").tag("short_answer")
                        }
                        Text("解答大题").tag("large")
                    }
                    Picker("排序", selection: $filters.sort) {
                        Text("按教材顺序").tag("source")
                        Text("按搜索相关度").tag("relevance")
                    }
                }

                Section("状态标记") {
                    Toggle("仅看收藏", isOn: $filters.onlyFavorite)
                    Toggle("仅看稍后复习", isOn: $filters.onlyReviewLater)
                    Toggle("包含结构大纲题", isOn: $filters.includeStructure)
                }

                Section {
                    Button("重置全部筛选", role: .destructive) {
                        filters = PracticeFilterState()
                    }
                }
            }
            .navigationTitle("高级筛选")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("应用") {
                        onApply()
                        dismiss()
                    }
                }
            }
        }
    }
}
