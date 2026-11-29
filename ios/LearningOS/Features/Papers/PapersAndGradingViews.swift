import Charts
import SwiftUI
import UIKit

// MARK: - Papers History & Blueprint Generator

public struct PapersListView: View {
    public let workspace: LearningWorkspace
    @Bindable public var sessionStore: AppSessionStore

    @State private var papers: [ExamPaperSummary] = []
    @State private var blueprints: [ExamBlueprint] = []
    @State private var showNewSheet: Bool = false
    @State private var isLoading: Bool = false

    public init(workspace: LearningWorkspace, sessionStore: AppSessionStore) {
        self.workspace = workspace
        self.sessionStore = sessionStore
    }

    public var body: some View {
        List {
            if papers.isEmpty && isLoading {
                ProgressView("加载专注训练与模拟卷…").frame(maxWidth: .infinity)
            } else if papers.isEmpty {
                ContentUnavailableView("暂无试卷", systemImage: "doc.plaintext", description: Text("点击右上角新建专注训练或模拟卷"))
            } else {
                ForEach(papers) { paper in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(paper.displayName).font(.headline)
                            Spacer()
                            if let earned = paper.earnedScore, let total = paper.totalScore {
                                Text("\(String(format: "%.1f", earned))/\(String(format: "%.0f", total))")
                                    .font(.headline.weight(.heavy).monospacedDigit())
                                    .foregroundStyle(.red)
                            } else {
                                Text(paper.status == "completed" ? "已完成" : "进行中")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(paper.status == "completed" ? .green : .orange)
                            }
                        }

                        HStack(spacing: 10) {
                            NavigationLink {
                                PaperExamRunnerView(workspace: workspace, paperUUID: paper.uuid, sessionStore: sessionStore)
                            } label: {
                                Label(paper.status == "completed" ? "查看卷面" : "继续作答", systemImage: "pencil.and.list.clipboard")
                                    .font(.caption.weight(.semibold))
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)

                            if paper.status == "completed" {
                                NavigationLink {
                                    PaperReviewView(workspace: workspace, paperUUID: paper.uuid, sessionStore: sessionStore)
                                } label: {
                                    Label("批阅与回顾", systemImage: "checkmark.seal")
                                        .font(.caption)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                    .swipeActions {
                        Button(role: .destructive) {
                            Task { await deletePaper(paper.uuid) }
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
            }
        }
        .navigationTitle("专注训练与考试")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showNewSheet = true
                } label: {
                    Label("新建试卷", systemImage: "plus")
                }
            }
        }
        .refreshable { await load() }
        .task(id: workspace) { await load() }
        .sheet(isPresented: $showNewSheet) {
            PaperNewSheet(blueprints: blueprints) { code, includeMastered, excludeReview, cooldown in
                Task { await createPaper(code: code, includeMastered: includeMastered, excludeReview: excludeReview, cooldown: cooldown) }
            }
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        if let bpResp = try? await APIClient.shared.request([String: [ExamBlueprint]].self, path: "/api/drill/papers/blueprints/", workspace: workspace) {
            blueprints = bpResp["results"] ?? []
        }
        if let pResp = try? await APIClient.shared.request([String: [ExamPaperSummary]].self, path: "/api/drill/papers/", workspace: workspace) {
            papers = pResp["results"] ?? []
        } else if let direct = try? await APIClient.shared.request([ExamPaperSummary].self, path: "/api/drill/papers/", workspace: workspace) {
            papers = direct
        }
    }

    private func createPaper(code: String, includeMastered: Bool, excludeReview: Bool, cooldown: Int) async {
        _ = try? await APIClient.shared.request(
            ExamPaperSummary.self,
            method: "POST",
            path: "/api/drill/papers/",
            workspace: workspace,
            jsonBody: [
                "blueprint": code,
                "include_mastered": includeMastered,
                "exclude_review": excludeReview,
                "cooldown_days": cooldown,
            ]
        )
        await load()
    }

    private func deletePaper(_ uuid: String) async {
        _ = try? await APIClient.shared.requestEmpty(method: "DELETE", path: "/api/drill/papers/\(uuid)/", workspace: workspace)
        papers.removeAll { $0.uuid == uuid }
    }
}

private struct PaperNewSheet: View {
    let blueprints: [ExamBlueprint]
    let onCreate: (String, Bool, Bool, Int) -> Void

    @State private var selectedCode: String = ""
    @State private var includeMastered: Bool = false
    @State private var excludeReview: Bool = false
    @State private var cooldownDays: Int = 3
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("选择组卷蓝图") {
                    Picker("模板", selection: $selectedCode) {
                        ForEach(blueprints) { bp in
                            Text("\(bp.title) (\(bp.questionCount)题 · \(bp.durationMinutes)m)").tag(bp.code)
                        }
                    }
                }
                Section("选题规则") {
                    Toggle("允许包含已掌握题目", isOn: $includeMastered)
                    Toggle("排除当前待复习题目", isOn: $excludeReview)
                    Picker("重复冷却天数", selection: $cooldownDays) {
                        ForEach([0, 1, 3, 7, 14], id: \.self) { d in Text("\(d) 天").tag(d) }
                    }
                }
            }
            .navigationTitle("新建专注训练 / 模拟卷")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("生成") {
                        let code = selectedCode.isEmpty ? (blueprints.first?.code ?? "") : selectedCode
                        if !code.isEmpty { onCreate(code, includeMastered, excludeReview, cooldownDays) }
                        dismiss()
                    }
                    .disabled(blueprints.isEmpty)
                }
            }
            .onAppear { selectedCode = blueprints.first?.code ?? "" }
        }
    }
}

// MARK: - Paper Exam Runner (Strict Answer Lock + Apple Pencil Scratchpad + Item Replace + PDF)

public struct PaperExamRunnerView: View {
    public let workspace: LearningWorkspace
    public let paperUUID: String
    @Bindable public var sessionStore: AppSessionStore

    @State private var paper: ExamPaperSummary?
    @State private var selectedPos: Int = 1
    @State private var itemImages: [UIImage] = []
    @State private var answerImages: [UIImage] = []
    @State private var isLoadingItem: Bool = false
    @State private var loadError: String?
    @State private var userAnswerDraft: String = ""
    @State private var showAnswer: Bool = false
    @State private var showPencilPad: Bool = false
    @State private var pencilController = PencilToolController()
    @State private var showEndExamConfirm: Bool = false
    @State private var exportedPDFURL: URL?
    @State private var statusMessage: String?

    public init(workspace: LearningWorkspace, paperUUID: String, sessionStore: AppSessionStore) {
        self.workspace = workspace
        self.paperUUID = paperUUID
        self.sessionStore = sessionStore
    }

    private var currentItem: ExamPaperItemPayload? {
        paper?.items?.first(where: { $0.position == selectedPos }) ?? paper?.items?.first
    }

    private var isCompleted: Bool { paper?.status == "completed" }

    public var body: some View {
        VStack(spacing: 0) {
            if let p = paper {
                // Question Navigator Ribbon
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(p.items ?? []) { item in
                            Button("\(item.position)") {
                                selectedPos = item.position
                            }
                            .buttonStyle(.bordered)
                            .tint(item.position == selectedPos ? .accentColor : (item.userAnswer?.isEmpty == false ? .green : .secondary))
                            .controlSize(.small)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
                .background(.bar)

                if let item = currentItem {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("第 \(item.position) 题 · \(item.resolvedLabel)").font(.headline)
                                    if !item.resolvedDocument.isEmpty {
                                        Text("\(item.resolvedDocument)\(item.resolvedTopic.isEmpty ? "" : " · \(item.resolvedTopic)")")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                if let score = item.score {
                                    Text("\(String(format: "%.0f", score)) 分")
                                        .font(.caption.bold())
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                                        .foregroundStyle(.tint)
                                }
                            }

                            if let statusMessage {
                                Text(statusMessage).font(.caption).foregroundStyle(.green)
                            }

                            if isLoadingItem && itemImages.isEmpty {
                                ProgressView("正在加载题图…")
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 40)
                            } else if !itemImages.isEmpty {
                                ForEach(Array(itemImages.enumerated()), id: \.offset) { _, img in
                                    Image(uiImage: img)
                                        .resizable()
                                        .aspectRatio(contentMode: .fit)
                                        .background(Color.white)
                                        .clipShape(RoundedRectangle(cornerRadius: 10))
                                }
                            } else if !item.resolvedPromptText.isEmpty {
                                AdaptiveGlassCard {
                                    KaTeXMarkdownView(markdown: item.resolvedPromptText).frame(minHeight: 160)
                                }
                            }

                            if showPencilPad {
                                MultiPageScratchpadView(
                                    scope: "\(APIClient.shared.cacheScopePrefix)|paper_\(paperUUID)",
                                    questionUUID: item.resolvedQuestionUUID,
                                    controller: pencilController
                                )
                                .frame(height: 360)
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                            }

                            AdaptiveGlassCard {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("本题作答 / 备注").font(.subheadline.weight(.semibold))
                                    TextEditor(text: $userAnswerDraft)
                                        .frame(minHeight: 90)
                                    HStack {
                                        Button("保存作答") { Task { await saveItemAnswer(item) } }
                                            .buttonStyle(.borderedProminent).controlSize(.small)
                                        Spacer()
                                        if !isCompleted {
                                            Button("更换此题") { Task { await replaceItem(item) } }
                                                .buttonStyle(.bordered).controlSize(.small)
                                        }
                                    }
                                }
                            }

                            // Strict Exam Answer Lock!
                            if isCompleted {
                                Button(showAnswer ? "隐藏标准答案" : "查看标准答案") {
                                    showAnswer.toggle()
                                    if showAnswer && answerImages.isEmpty {
                                        Task { await loadAnswerImages(for: item) }
                                    }
                                }
                                .buttonStyle(.borderedProminent)

                                if showAnswer {
                                    ForEach(Array(answerImages.enumerated()), id: \.offset) { _, img in
                                        Image(uiImage: img).resizable().aspectRatio(contentMode: .fit)
                                            .background(Color.white).clipShape(RoundedRectangle(cornerRadius: 10))
                                    }
                                    if !item.resolvedAnswerMarkdown.isEmpty {
                                        KaTeXMarkdownView(markdown: item.resolvedAnswerMarkdown).frame(minHeight: 160)
                                    }
                                }
                            } else {
                                Label("考试未结束：标准答案已锁定（交卷后解锁）", systemImage: "lock.fill")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            }
                        }
                        .padding(16)
                    }
                }
            } else if let loadError {
                ContentUnavailableView("试卷加载失败", systemImage: "exclamationmark.triangle", description: Text(loadError))
                    .padding(.top, 40)
            } else {
                ProgressView("加载试卷…").padding(.top, 60)
            }
        }
        .navigationTitle(paper?.displayName ?? "考试进行中")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { showPencilPad.toggle() } label: {
                    Label("草稿纸", systemImage: "pencil.tip.crop.circle")
                }
                Button { Task { await exportPDF(kind: "questions") } } label: {
                    Label("导出PDF", systemImage: "doc.richtext")
                }
                if !isCompleted {
                    Button("结束交卷") { showEndExamConfirm = true }
                        .tint(.red)
                }
            }
        }
        .alert("确定结束考试并解锁答案？", isPresented: $showEndExamConfirm) {
            Button("取消", role: .cancel) {}
            Button("确认交卷", role: .destructive) { Task { await completePaper() } }
        }
        .sheet(isPresented: Binding(get: { exportedPDFURL != nil }, set: { if !$0 { exportedPDFURL = nil } })) {
            if let url = exportedPDFURL { ShareLinkSheet(activityItems: [url]) }
        }
        .task { await loadPaper() }
        .onChange(of: selectedPos) { _, _ in Task { await syncSelectedItem() } }
    }

    private func loadPaper() async {
        loadError = nil
        do {
            let loaded = try await APIClient.shared.request(
                ExamPaperSummary.self,
                path: "/api/drill/papers/\(paperUUID)/",
                workspace: workspace
            )
            paper = loaded
            if loaded.status == "completed",
               let rev = try? await APIClient.shared.request(ExamPaperSummary.self, path: "/api/drill/papers/\(paperUUID)/review/", workspace: workspace) {
                paper = rev
            }
            if let firstPos = paper?.items?.first?.position, paper?.items?.contains(where: { $0.position == selectedPos }) != true {
                selectedPos = firstPos
            }
            await syncSelectedItem()
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func syncSelectedItem() async {
        showAnswer = false
        answerImages = []
        guard let item = currentItem else { return }
        userAnswerDraft = item.userAnswer ?? ""
        isLoadingItem = true
        itemImages = await MediaDiskCache.shared.loadImagesParallel(assets: item.resolvedQuestionAssets, workspace: workspace)
        isLoadingItem = false
    }

    private func loadAnswerImages(for item: ExamPaperItemPayload) async {
        answerImages = await MediaDiskCache.shared.loadImagesParallel(assets: item.resolvedAnswerAssets, workspace: workspace)
    }

    private func saveItemAnswer(_ item: ExamPaperItemPayload) async {
        _ = try? await OfflineSyncEngine.shared.executeOrEnqueue(
            method: "PATCH",
            path: "/api/drill/papers/\(paperUUID)/items/\(item.position)/",
            workspace: workspace,
            jsonBody: [
                "expected_question_uuid": item.resolvedQuestionUUID,
                "user_answer": userAnswerDraft,
            ],
            summary: "保存试卷第 \(item.position) 题作答"
        )
        statusMessage = "第 \(item.position) 题作答已保存"
    }

    private func replaceItem(_ item: ExamPaperItemPayload) async {
        if let updated = try? await APIClient.shared.request(
            ExamPaperSummary.self,
            method: "POST",
            path: "/api/drill/papers/\(paperUUID)/items/\(item.position)/replace/",
            workspace: workspace,
            jsonBody: ["expected_question_uuid": item.resolvedQuestionUUID]
        ) {
            paper = updated
            statusMessage = "已替换第 \(item.position) 题"
            await syncSelectedItem()
        }
    }

    private func completePaper() async {
        _ = try? await APIClient.shared.request(
            ExamPaperSummary.self,
            method: "PATCH",
            path: "/api/drill/papers/\(paperUUID)/",
            workspace: workspace,
            jsonBody: ["action": "complete"]
        )
        await loadPaper()
        statusMessage = "已交卷并解锁标准答案"
    }

    private func exportPDF(kind: String) async {
        if let (data, _) = try? await APIClient.shared.requestRaw(
            method: "GET",
            path: "/api/drill/papers/\(paperUUID)/pdf/\(kind)/",
            workspace: workspace
        ) {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("paper-\(paperUUID.prefix(8))-\(kind).pdf")
            try? data.write(to: url, options: .atomic)
            exportedPDFURL = url
        }
    }
}

// MARK: - Paper Review (AI Grading Report + 5-Field Optimistic Editor + Self Eval + Full Paper)

public struct PaperReviewView: View {
    public let workspace: LearningWorkspace
    public let paperUUID: String
    @Bindable public var sessionStore: AppSessionStore

    @State private var paper: ExamPaperSummary?
    @State private var mode: String = "grading" // grading | self | all
    @State private var selectedPos: Int = 1
    @State private var editUserAnswer: String = ""
    @State private var editReference: String = ""
    @State private var editNote: String = ""
    @State private var editPriority: String = ""
    @State private var editVerification: String = ""
    @State private var origValues: [String: String] = [:]
    @State private var feedback: String?

    public init(workspace: LearningWorkspace, paperUUID: String, sessionStore: AppSessionStore) {
        self.workspace = workspace
        self.paperUUID = paperUUID
        self.sessionStore = sessionStore
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Picker("模式", selection: $mode) {
                    Text("批阅报告").tag("grading")
                    Text("自评分").tag("self")
                    Text("整卷回顾").tag("all")
                }
                .pickerStyle(.segmented)

                if let p = paper {
                    // Unified Bold Red Score Header
                    AdaptiveGlassCard {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(p.displayName).font(.headline)
                                Text("共 \(p.items?.count ?? 0) 题").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let earned = p.earnedScore, let total = p.totalScore {
                                Text("\(String(format: "%.1f", earned)) / \(String(format: "%.0f", total))")
                                    .font(.system(size: 28, weight: .heavy, design: .rounded))
                                    .foregroundStyle(.red)
                            }
                        }
                    }

                    if let feedback {
                        Text(feedback).font(.footnote).foregroundStyle(.green)
                    }

                    if mode == "grading" {
                        gradingReportSection(p)
                    } else if mode == "self" {
                        selfEvalSection(p)
                    } else {
                        fullPaperReviewSection(p)
                    }
                } else {
                    ProgressView("加载批阅数据…").frame(maxWidth: .infinity).padding(.top, 48)
                }
            }
            .padding(16)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("批阅与回顾")
        .task { await loadReview() }
    }

    @ViewBuilder
    private func gradingReportSection(_ p: ExamPaperSummary) -> some View {
        if let summary = p.grading?["summary"]?.stringValue, !summary.isEmpty {
            AdaptiveGlassCard {
                KaTeXMarkdownView(markdown: summary).frame(minHeight: 160)
            }
        }
        if let weaknessesObj = p.grading?["weaknesses"]?.objectValue, !weaknessesObj.isEmpty {
            AdaptiveGlassCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text("五科薄弱点诊断").font(.headline)
                    ForEach(weaknessesObj.keys.sorted(), id: \.self) { subj in
                        if let text = weaknessesObj[subj]?.stringValue, !text.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(subj).font(.subheadline.bold()).foregroundStyle(.tint)
                                Text(text).font(.footnote).foregroundStyle(.secondary)
                            }
                            Divider()
                        }
                    }
                }
            }
        } else if let weaknesses = p.grading?["weaknesses"]?.stringValue, !weaknesses.isEmpty {
            AdaptiveGlassCard {
                VStack(alignment: .leading, spacing: 6) {
                    Text("分科漏洞与复习策略").font(.headline)
                    KaTeXMarkdownView(markdown: weaknesses).frame(minHeight: 180)
                }
            }
        }

        if let items = p.items, !items.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(items) { item in
                        Button("Q\(item.position)") {
                            selectedPos = item.position
                            loadGradingItemFields(p, pos: item.position)
                        }
                        .buttonStyle(.bordered)
                        .tint(item.position == selectedPos ? .accentColor : .secondary)
                        .controlSize(.small)
                    }
                }
            }

            if let item = items.first(where: { $0.position == selectedPos }) {
                AdaptiveGlassCard {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("第 \(item.position) 题批阅表编辑").font(.headline)
                            Spacer()
                            NavigationLink("去刷此题") {
                                QuestionWorkspaceView(workspace: workspace, questionUUID: item.resolvedQuestionUUID, sessionStore: sessionStore)
                            }
                            .font(.caption.weight(.semibold))
                        }

                        TextField("我的作答", text: $editUserAnswer).textFieldStyle(.roundedBorder)
                        TextField("标准参考", text: $editReference).textFieldStyle(.roundedBorder)
                        TextField("批阅短评 / Note", text: $editNote).textFieldStyle(.roundedBorder)
                        TextField("优先级", text: $editPriority).textFieldStyle(.roundedBorder)
                        TextField("复核结论", text: $editVerification).textFieldStyle(.roundedBorder)

                        Button("乐观锁保存五项批阅") {
                            Task { await saveGradingItem(item) }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            }
        }
    }

    private func selfEvalSection(_ p: ExamPaperSummary) -> some View {
        VStack(spacing: 10) {
            ForEach(p.items ?? []) { item in
                AdaptiveGlassCard(cornerRadius: 14) {
                    HStack {
                        VStack(alignment: .leading) {
                            Text("第 \(item.position) 题 · \(item.resolvedLabel)").font(.subheadline.weight(.semibold))
                            Text("满分 \(String(format: "%.0f", item.score ?? 0)) 分 · 当前 \(String(format: "%.1f", item.selfScore ?? 0)) 分")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("满分") {
                            Task { await setSelfScore(item, score: item.score ?? 0, result: "correct") }
                        }
                        .buttonStyle(.borderedProminent).tint(.green).controlSize(.mini)
                        Button("0 分") {
                            Task { await setSelfScore(item, score: 0, result: "review") }
                        }
                        .buttonStyle(.borderedProminent).tint(.red).controlSize(.mini)
                    }
                }
            }
        }
    }

    private func fullPaperReviewSection(_ p: ExamPaperSummary) -> some View {
        VStack(spacing: 12) {
            ForEach(p.items ?? []) { item in
                NavigationLink {
                    QuestionWorkspaceView(workspace: workspace, questionUUID: item.resolvedQuestionUUID, sessionStore: sessionStore)
                } label: {
                    AdaptiveGlassCard(cornerRadius: 14) {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Q\(item.position) · \(item.resolvedLabel)").font(.headline)
                                Text(item.resolvedDocument).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            QuestionStateBadge(state: item.resolvedMasteryState)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func loadReview() async {
        if let loaded = try? await APIClient.shared.request(ExamPaperSummary.self, path: "/api/drill/papers/\(paperUUID)/review/", workspace: workspace) {
            paper = loaded
            loadGradingItemFields(loaded, pos: selectedPos)
        }
    }

    private func loadGradingItemFields(_ p: ExamPaperSummary, pos: Int) {
        let itemsArr = p.grading?["items"]?.arrayValue ?? []
        let row = itemsArr.first(where: { $0.objectValue?["position"]?.intValue == pos })?.objectValue
        editUserAnswer = row?["user_answer"]?.stringValue ?? ""
        editReference = row?["reference"]?.stringValue ?? ""
        editNote = row?["note"]?.stringValue ?? ""
        editPriority = row?["priority"]?.stringValue ?? ""
        editVerification = row?["verification"]?.stringValue ?? ""
        origValues = [
            "user_answer": editUserAnswer,
            "reference": editReference,
            "note": editNote,
            "priority": editPriority,
            "verification": editVerification,
        ]
    }

    private func saveGradingItem(_ item: ExamPaperItemPayload) async {
        let current: [String: String] = [
            "user_answer": editUserAnswer,
            "reference": editReference,
            "note": editNote,
            "priority": editPriority,
            "verification": editVerification,
        ]
        var changes: [String: String] = [:]
        var expected: [String: String] = [:]
        for (k, v) in current where origValues[k] != v {
            changes[k] = v
            expected[k] = origValues[k] ?? ""
        }
        guard !changes.isEmpty else {
            feedback = "无字段改动"
            return
        }
        do {
            _ = try await APIClient.shared.requestRaw(
                method: "PATCH",
                path: "/api/drill/papers/\(paperUUID)/items/\(item.position)/grading/",
                workspace: workspace,
                body: try JSONSerialization.data(withJSONObject: [
                    "expected_question_uuid": item.resolvedQuestionUUID,
                    "changes": changes,
                    "expected": expected,
                ])
            )
            origValues = current
            feedback = "第 \(item.position) 题批阅已保存"
        } catch {
            feedback = "保存失败：\(error.localizedDescription)"
        }
    }

    private func setSelfScore(_ item: ExamPaperItemPayload, score: Double, result: String) async {
        _ = try? await OfflineSyncEngine.shared.executeOrEnqueue(
            method: "PATCH",
            path: "/api/drill/papers/\(paperUUID)/items/\(item.position)/",
            workspace: workspace,
            jsonBody: [
                "expected_question_uuid": item.resolvedQuestionUUID,
                "self_score": score,
                "result": result,
            ],
            summary: "保存自评分 Q\(item.position)"
        )
        await loadReview()
    }
}
