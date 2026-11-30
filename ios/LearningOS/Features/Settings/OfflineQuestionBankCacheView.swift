import SwiftUI

/// Settings sub-screen allowing the user to proactively pre-cache full or per-book
/// question banks (metadata + question images + optional answer images) for 100% offline study.
public struct OfflineQuestionBankCacheView: View {
    @State private var cacher = QuestionBankOfflineCacher.shared
    @State private var selectedWorkspace: LearningWorkspace = .drill
    @State private var drillBooks: [CatalogDocument] = []
    @State private var eiBooks: [CatalogDocument] = []
    @State private var selectedDrillBookIDs: Set<Int> = []
    @State private var selectedEIBookIDs: Set<Int> = []
    @State private var isLoadingBooks: Bool = false
    @State private var cachedQuestionCount: Int = 0
    @State private var mediaUsageBytes: Int64 = 0

    public init() {}

    private var currentBooks: [CatalogDocument] {
        selectedWorkspace == .ei ? eiBooks : drillBooks
    }

    private var currentSelection: Binding<Set<Int>> {
        selectedWorkspace == .ei ? $selectedEIBookIDs : $selectedDrillBookIDs
    }

    public var body: some View {
        Form {
            if cacher.isCaching {
                activeProgressSection
            }

            if let err = cacher.lastError {
                Section {
                    Label(err, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }

            if let note = cacher.lastCompletedNote {
                Section {
                    Label(note, systemImage: "checkmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(.green)
                }
            }

            currentStatusSection
            quickBatchCacheSection
            optionsSection
            Section("按严选题分组缓存") {
                NavigationLink {
                    CuratedQuestionCacheView()
                } label: {
                    Label("选择严选题与分组", systemImage: "checklist")
                }
                Text("按数学严选、892 核心严选或五科严选分组下载，只缓存勾选分组中的题目。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            perBookSelectionSection
        }
        .navigationTitle("离线题库缓存")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await loadBooksAndStats()
        }
        .onChange(of: cacher.isCaching) { wasCaching, nowCaching in
            if wasCaching && !nowCaching {
                Task { await refreshStats() }
            }
        }
    }

    // MARK: - Sections

    private var activeProgressSection: some View {
        Section("正在下载离线题库") {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(cacher.phaseMessage.isEmpty ? "正在缓存…" : cacher.phaseMessage)
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    if cacher.totalQuestions > 0 {
                        Text("\(cacher.completedQuestions) / \(cacher.totalQuestions)")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }

                if cacher.totalQuestions > 0 {
                    ProgressView(value: cacher.progressFraction)
                        .tint(.accentColor)
                } else {
                    ProgressView()
                }

                if !cacher.currentItemTitle.isEmpty {
                    Text(cacher.currentItemTitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                HStack(spacing: 12) {
                    Text("跳过已有 \(cacher.skippedQuestions)")
                    Text("新下题图 \(cacher.downloadedAssets) 张（\(LocalCacheManagementView.formatBytes(cacher.downloadedBytes))）")
                    if cacher.failedQuestions > 0 {
                        Text("失败 \(cacher.failedQuestions)")
                            .foregroundStyle(.orange)
                    }
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)

                Button(role: .destructive) {
                    cacher.cancel()
                } label: {
                    Label("停止缓存（已下载部分保留）", systemImage: "stop.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            .padding(.vertical, 4)
        }
    }

    private var currentStatusSection: some View {
        Section {
            LabeledContent("本地已缓存题目", value: "\(cachedQuestionCount) 题")
            LabeledContent("本地题图磁盘占用", value: LocalCacheManagementView.formatBytes(mediaUsageBytes))
        } header: {
            Text("当前离线储备")
        } footer: {
            Text("缓存后的题目、题图与答案解析在无网络环境下可直接打开刷题，作答记录会写入离线队列并在恢复联网后自动同步。")
        }
    }

    private var quickBatchCacheSection: some View {
        Section("一键整库缓存") {
            Button {
                cacher.startCaching(targets: [OfflineCacheTarget(workspace: .drill)])
            } label: {
                HStack {
                    Label("缓存数学 Drill 全部题库", systemImage: "function")
                    Spacer()
                    let total = drillBooks.reduce(0) { $0 + ($1.questionCount ?? 0) }
                    if total > 0 {
                        Text("\(total) 题")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .disabled(cacher.isCaching)

            Button {
                cacher.startCaching(targets: [OfflineCacheTarget(workspace: .ei)])
            } label: {
                HStack {
                    Label("缓存 892 专业课全部题库", systemImage: "cpu")
                    Spacer()
                    let total = eiBooks.reduce(0) { $0 + ($1.questionCount ?? 0) }
                    if total > 0 {
                        Text("\(total) 题")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .disabled(cacher.isCaching)

            Button {
                cacher.startCaching(targets: [
                    OfflineCacheTarget(workspace: .drill),
                    OfflineCacheTarget(workspace: .ei),
                ])
            } label: {
                Label("一键缓存全部双题库（数学 + 892）", systemImage: "arrow.down.circle.fill")
                    .font(.subheadline.weight(.semibold))
            }
            .disabled(cacher.isCaching)
        }
    }

    private var optionsSection: some View {
        Section("缓存选项") {
            Toggle("同时缓存答案解析图片", isOn: $cacher.includeAnswerAssets)
                .disabled(cacher.isCaching)
            Toggle("跳过本地已完整缓存的题目（增量更新）", isOn: $cacher.skipAlreadyCached)
                .disabled(cacher.isCaching)
            Toggle("开始前自动放宽题图上限为「无上限」", isOn: $cacher.autoExpandBudgetIfNeeded)
                .disabled(cacher.isCaching)
        }
    }

    private var perBookSelectionSection: some View {
        Section {
            Picker("选择学科", selection: $selectedWorkspace) {
                Text("数学 Drill (\(drillBooks.count))").tag(LearningWorkspace.drill)
                Text("892 专业课 (\(eiBooks.count))").tag(LearningWorkspace.ei)
            }
            .pickerStyle(.segmented)

            if isLoadingBooks && currentBooks.isEmpty {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("加载书目列表…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else if currentBooks.isEmpty {
                Text("暂无可加载书目，请检查网络连接后下拉重试")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                HStack {
                    Button("全选本书目") {
                        currentSelection.wrappedValue = Set(currentBooks.map(\.id))
                    }
                    .font(.caption.weight(.medium))
                    .disabled(cacher.isCaching)

                    Spacer()

                    Button("清空勾选") {
                        currentSelection.wrappedValue.removeAll()
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .disabled(cacher.isCaching || currentSelection.wrappedValue.isEmpty)
                }

                ForEach(currentBooks) { book in
                    let isSelected = currentSelection.wrappedValue.contains(book.id)
                    Button {
                        if isSelected {
                            currentSelection.wrappedValue.remove(book.id)
                        } else {
                            currentSelection.wrappedValue.insert(book.id)
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                            Text(book.label)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer()
                            if let count = book.questionCount {
                                Text("\(count) 题")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(cacher.isCaching)
                }

                Button {
                    let chosen = currentSelection.wrappedValue
                    guard !chosen.isEmpty else { return }
                    cacher.startCaching(targets: [
                        OfflineCacheTarget(workspace: selectedWorkspace, documentIDs: chosen)
                    ])
                } label: {
                    let selectedCount = currentSelection.wrappedValue.count
                    let qSum = currentBooks
                        .filter { currentSelection.wrappedValue.contains($0.id) }
                        .reduce(0) { $0 + ($1.questionCount ?? 0) }
                    Label(
                        selectedCount == 0
                            ? "请先勾选要缓存的书目"
                            : "缓存已勾选的 \(selectedCount) 本书（约 \(qSum) 题）",
                        systemImage: "arrow.down.doc.fill"
                    )
                    .font(.subheadline.weight(.semibold))
                }
                .disabled(cacher.isCaching || currentSelection.wrappedValue.isEmpty)
            }
        } header: {
            Text("按书目选择缓存")
        }
    }

    // MARK: - Helpers

    private func loadBooksAndStats() async {
        isLoadingBooks = true
        defer { isLoadingBooks = false }
        async let dBooks = cacher.loadCatalogBooks(for: .drill)
        async let eBooks = cacher.loadCatalogBooks(for: .ei)
        await refreshStats()
        drillBooks = await dBooks
        eiBooks = await eBooks
    }

    private func refreshStats() async {
        cachedQuestionCount = await SQLiteStore.shared.cachedQuestionCount(scopePrefix: APIClient.shared.cacheScopePrefix)
        mediaUsageBytes = await MediaDiskCache.shared.diskUsageBytes()
    }
}
