import SwiftUI
import UIKit
import PencilKit

/// Complete Apple-Settings-grade Local Cache & Storage Manager for Learning OS.
public struct LocalCacheManagementView: View {
    @Bindable public var sessionStore: AppSessionStore
    @State private var mediaStats = MediaCacheStats(
        totalBytes: 0, fileCount: 0,
        drillBytes: 0, drillCount: 0,
        eiBytes: 0, eiCount: 0,
        maxMegabytes: 500
    )
    @State private var sqliteStats = SQLiteCacheStats(
        dbFileBytes: 0,
        apiCacheCount: 0,
        apiCacheBytes: 0,
        questionCacheCount: 0,
        questionCacheBytes: 0,
        pendingMutationCount: 0,
        conflictMutationCount: 0
    )
    @State private var draftStats = LocalDraftStats(totalBytes: 0, questionCount: 0, fileCount: 0, items: [])
    @State private var systemTempBytes: Int64 = 0
    @State private var maxMediaBudgetMB: Int = 500

    @State private var isLoading: Bool = false
    @State private var bannerMessage: String?
    @State private var showClearAllSafeConfirm: Bool = false
    @State private var showClearLocalDraftsConfirm: Bool = false
    @State private var showClearConflictsConfirm: Bool = false

    public init(sessionStore: AppSessionStore) {
        self.sessionStore = sessionStore
    }

    private var totalLocalBytes: Int64 {
        mediaStats.totalBytes + sqliteStats.dbFileBytes + draftStats.totalBytes + systemTempBytes
    }

    public var body: some View {
        Form {
            if let bannerMessage {
                Section {
                    Label(bannerMessage, systemImage: "checkmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(.green)
                }
            }

            overviewSection
            offlinePreloadSection
            quickCleanupSection
            mediaCacheSection
            databaseCacheSection
            pencilDraftsSection
            offlineOutboxSection
            systemTempSection
        }
        .navigationTitle("本地缓存管理")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await reloadAll() }
                } label: {
                    if isLoading {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(isLoading)
            }
        }
        .refreshable {
            await reloadAll()
        }
        .task {
            await reloadAll()
        }
        .confirmationDialog("一键安全清理缓存？", isPresented: $showClearAllSafeConfirm, titleVisibility: .visible) {
            Button("确认清理（保留手写草稿与离线队列）", role: .destructive) {
                Task { await performSafeCleanup() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将清空题图磁盘缓存、题目与接口缓存、系统临时文件并压缩数据库。您的 Apple Pencil 手写草稿与待同步操作完好保留。")
        }
        .confirmationDialog("清空本机 Apple Pencil 草稿缓存？", isPresented: $showClearLocalDraftsConfirm, titleVisibility: .visible) {
            Button("仅清空本机手写草稿", role: .destructive) {
                Task {
                    await PencilDraftStore.shared.clearAllLocalDrafts()
                    await reloadAll()
                    showBanner("已清空本机手写草稿缓存（若已绑定 iCloud，云端副本未受影响）")
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("若尚未开启或完成 iCloud Drive 同步，本机清空后将无法恢复未备份的手写笔迹。")
        }
        .confirmationDialog("清理所有冲突的离线记录？", isPresented: $showClearConflictsConfirm, titleVisibility: .visible) {
            Button("丢弃冲突记录", role: .destructive) {
                Task {
                    await OfflineSyncEngine.shared.clearMutations(onlyConflicts: true)
                    await reloadAll()
                    showBanner("已清理冲突的离线记录")
                }
            }
            Button("取消", role: .cancel) {}
        }
    }

    // MARK: - Sections

    private var overviewSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text("已占用本机空间")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(Self.formatBytes(totalLocalBytes))
                        .font(.title2.bold().monospacedDigit())
                }

                StorageBreakdownBar(segments: [
                    StorageSegment(label: "题图", bytes: mediaStats.totalBytes, color: .blue),
                    StorageSegment(label: "数据库", bytes: sqliteStats.dbFileBytes, color: .purple),
                    StorageSegment(label: "手写草稿", bytes: draftStats.totalBytes, color: .orange),
                    StorageSegment(label: "临时与网络", bytes: systemTempBytes, color: .gray),
                ])

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 6) {
                    legendDot(color: .blue, title: "题图与解析", value: Self.formatBytes(mediaStats.totalBytes))
                    legendDot(color: .purple, title: "题目与接口库", value: Self.formatBytes(sqliteStats.dbFileBytes))
                    legendDot(color: .orange, title: "手写草稿", value: Self.formatBytes(draftStats.totalBytes))
                    legendDot(color: .gray, title: "临时与网络", value: Self.formatBytes(systemTempBytes))
                }
            }
            .padding(.vertical, 4)
        } header: {
            Text("存储概览")
        } footer: {
            Text("默认按需缓存您打开过的题目与图片；如需离线整库刷题，可在下方进入「主动缓存题库到本地」按学科或书目提前下载。")
        }
    }

    private var offlinePreloadSection: some View {
        Section("离线题库预下载") {
            NavigationLink {
                OfflineQuestionBankCacheView()
                    .onDisappear {
                        Task { await reloadAll() }
                    }
            } label: {
                HStack {
                    Label("主动缓存题库（学科 / 书目 / 严选分组）", systemImage: "arrow.down.circle.fill")
                    Spacer()
                    if QuestionBankOfflineCacher.shared.isCaching {
                        let c = QuestionBankOfflineCacher.shared
                        Text(c.totalQuestions > 0 ? "\(c.completedQuestions)/\(c.totalQuestions)" : "下载中…")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                    }
                }
            }
        }
    }

    private var quickCleanupSection: some View {
        Section("快速释放空间") {
            Button(role: .destructive) {
                showClearAllSafeConfirm = true
            } label: {
                Label("一键安全清理缓存（保留手写草稿）", systemImage: "sparkles")
            }

            Button {
                Task {
                    await MediaDiskCache.shared.clearMemoryCache()
                    showBanner("已释放内存中的图片解码缓存")
                }
            } label: {
                Label("释放内存图片缓存（不删磁盘文件）", systemImage: "memorychip")
            }
        }
    }

    private var mediaCacheSection: some View {
        Section {
            LabeledContent("题图总占用", value: "\(Self.formatBytes(mediaStats.totalBytes))（\(mediaStats.fileCount) 张）")
            LabeledContent("数学 Drill 题图", value: "\(Self.formatBytes(mediaStats.drillBytes))（\(mediaStats.drillCount) 张）")
            LabeledContent("892 专业课题图", value: "\(Self.formatBytes(mediaStats.eiBytes))（\(mediaStats.eiCount) 张）")

            Picker("磁盘缓存上限（LRU 自动淘汰）", selection: $maxMediaBudgetMB) {
                Text("100 MB").tag(100)
                Text("200 MB").tag(200)
                Text("500 MB").tag(500)
                Text("1 GB").tag(1024)
                Text("2 GB").tag(2048)
                Text("4 GB").tag(4096)
                Text("无上限").tag(0)
            }
            .onChange(of: maxMediaBudgetMB) { _, newVal in
                Task {
                    await MediaDiskCache.shared.setMaxMegabytes(newVal)
                    await reloadAll()
                    let label = newVal == 0 ? "无上限" : (newVal >= 1024 ? "\(newVal / 1024) GB" : "\(newVal) MB")
                    showBanner("题图缓存上限已调整为 \(label)")
                }
            }

            Button("清理 30 天未访问的题图") {
                Task {
                    let removed = await MediaDiskCache.shared.pruneOlderThan(days: 30)
                    await reloadAll()
                    showBanner(removed > 0 ? "已清理 \(removed) 张超过 30 天未访问的题图" : "没有超过 30 天未访问的题图")
                }
            }

            if mediaStats.drillCount > 0 {
                Button("仅清理数学 Drill 题图缓存", role: .destructive) {
                    Task {
                        await MediaDiskCache.shared.clearWorkspace(.drill)
                        await reloadAll()
                        showBanner("已清理数学 Drill 题图缓存")
                    }
                }
            }

            if mediaStats.eiCount > 0 {
                Button("仅清理 892 专业课题图缓存", role: .destructive) {
                    Task {
                        await MediaDiskCache.shared.clearWorkspace(.ei)
                        await reloadAll()
                        showBanner("已清理 892 专业课题图缓存")
                    }
                }
            }

            Button("清空全部题图缓存", role: .destructive) {
                Task {
                    await MediaDiskCache.shared.clearAll()
                    await reloadAll()
                    showBanner("已清空全部题图磁盘缓存")
                }
            }
            .disabled(mediaStats.totalBytes == 0)
        } header: {
            Text("题图与答案解析缓存")
        }
    }

    private var databaseCacheSection: some View {
        Section {
            LabeledContent("SQLite 数据库占用", value: Self.formatBytes(sqliteStats.dbFileBytes))
            LabeledContent("已缓存打开过的题目", value: "\(sqliteStats.questionCacheCount) 题（\(Self.formatBytes(sqliteStats.questionCacheBytes))）")
            LabeledContent("接口列表与热图缓存", value: "\(sqliteStats.apiCacheCount) 条（\(Self.formatBytes(sqliteStats.apiCacheBytes))）")

            NavigationLink {
                CachedQuestionsListView {
                    await reloadAll()
                }
            } label: {
                Label("查看 / 管理已缓存题目明细", systemImage: "list.bullet.rectangle")
            }

            Button("仅清理接口列表与热图缓存") {
                Task {
                    await SQLiteStore.shared.clearAPIResponsesOnly(scopePrefix: APIClient.shared.cacheScopePrefix)
                    await SQLiteStore.shared.vacuum()
                    await reloadAll()
                    showBanner("已清理接口缓存，下次进入页面自动拉取最新数据")
                }
            }

            Button("清空已打开题目元数据缓存", role: .destructive) {
                Task {
                    await SQLiteStore.shared.clearOpenedQuestions(scopePrefix: APIClient.shared.cacheScopePrefix)
                    await SQLiteStore.shared.vacuum()
                    await reloadAll()
                    showBanner("已清空已打开题目元数据缓存")
                }
            }
            .disabled(sqliteStats.questionCacheCount == 0)

            Button("整理并压缩数据库（VACUUM）") {
                Task {
                    await SQLiteStore.shared.vacuum()
                    await reloadAll()
                    showBanner("数据库空间已整理压缩")
                }
            }
        } header: {
            Text("题目与接口缓存（SQLite）")
        }
    }

    private var pencilDraftsSection: some View {
        Section {
            LabeledContent("本地手写草稿占用", value: Self.formatBytes(draftStats.totalBytes))
            LabeledContent("含笔迹题目数", value: "\(draftStats.questionCount) 题（\(draftStats.fileCount) 个文件）")

            NavigationLink {
                LocalDraftsListView(sessionStore: sessionStore) {
                    await reloadAll()
                }
            } label: {
                Label("管理本地手写草稿明细", systemImage: "pencil.tip.crop.circle")
            }

            Button("清空本机手写草稿缓存", role: .destructive) {
                showClearLocalDraftsConfirm = true
            }
            .disabled(draftStats.totalBytes == 0)
        } header: {
            Text("Apple Pencil 手写草稿")
        } footer: {
            Text("清理本机手写草稿不会删除已同步至 iCloud Drive 目录的云端文件；若未开启 iCloud 同步请谨慎操作。")
        }
    }

    private var offlineOutboxSection: some View {
        Section("离线待同步队列") {
            LabeledContent("待上传操作", value: "\(OfflineSyncEngine.shared.pendingCount) 条")
            LabeledContent("同步冲突记录", value: "\(OfflineSyncEngine.shared.conflictCount) 条")

            if OfflineSyncEngine.shared.pendingCount > 0 || OfflineSyncEngine.shared.conflictCount > 0 {
                Button {
                    Task {
                        await OfflineSyncEngine.shared.flushOutbox()
                        await reloadAll()
                        showBanner("已完成离线队列同步检查")
                    }
                } label: {
                    HStack {
                        Label("立即同步离线队列", systemImage: "arrow.triangle.2.circlepath")
                        Spacer()
                        if OfflineSyncEngine.shared.isSyncing {
                            ProgressView().controlSize(.small)
                        }
                    }
                }
                .disabled(OfflineSyncEngine.shared.isSyncing)

                ForEach(OfflineSyncEngine.shared.pendingMutations) { m in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(m.summary).font(.subheadline)
                            Text("\(m.status == "conflict" ? "冲突" : "待同步") · \(m.lastError ?? m.path)")
                                .font(.caption2)
                                .foregroundStyle(m.status == "conflict" ? .red : .secondary)
                        }
                        Spacer()
                        Button("重传") {
                            Task {
                                await OfflineSyncEngine.shared.retryMutation(id: m.id)
                                await reloadAll()
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)

                        Button("丢弃", role: .destructive) {
                            Task {
                                await OfflineSyncEngine.shared.discardMutation(id: m.id)
                                await reloadAll()
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }

                if OfflineSyncEngine.shared.conflictCount > 0 {
                    Button("清空全部冲突记录", role: .destructive) {
                        showClearConflictsConfirm = true
                    }
                }
            }
        }
    }

    private var systemTempSection: some View {
        Section("系统网络与临时导出缓存") {
            LabeledContent("URLCache 与临时导出文件", value: Self.formatBytes(systemTempBytes))
            Button("清理网络与临时缓存") {
                Task {
                    await clearSystemTempAndURLCache()
                    await reloadAll()
                    showBanner("已清理系统网络缓存与临时导出文件")
                }
            }
            .disabled(systemTempBytes == 0)
        }
    }

    // MARK: - Helpers

    private func legendDot(color: Color, title: String, value: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 2)
            Text(value)
                .font(.caption.monospacedDigit().weight(.medium))
        }
    }

    private func reloadAll() async {
        isLoading = true
        defer { isLoading = false }
        let scopePrefix = APIClient.shared.cacheScopePrefix
        async let media = MediaDiskCache.shared.stats()
        async let sqlite = SQLiteStore.shared.cacheStats(scopePrefix: scopePrefix)
        async let drafts = PencilDraftStore.shared.localDraftStats()
        async let tempSize = Self.computeSystemTempAndURLCacheBytes()
        await OfflineSyncEngine.shared.reloadPending()

        mediaStats = await media
        sqliteStats = await sqlite
        draftStats = await drafts
        systemTempBytes = await tempSize
        maxMediaBudgetMB = mediaStats.maxMegabytes
    }

    private func performSafeCleanup() async {
        isLoading = true
        defer { isLoading = false }
        await MediaDiskCache.shared.clearAll()
        await SQLiteStore.shared.clearAPICache(scopePrefix: APIClient.shared.cacheScopePrefix)
        await clearSystemTempAndURLCache()
        await reloadAll()
        showBanner("已完成一键安全清理，手写草稿与离线队列完好保留")
    }

    private func clearSystemTempAndURLCache() async {
        URLCache.shared.removeAllCachedResponses()
        await Task.detached(priority: .utility) {
            let fm = FileManager.default
            let tmp = fm.temporaryDirectory
            if let urls = try? fm.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil) {
                for url in urls {
                    try? fm.removeItem(at: url)
                }
            }
        }.value
    }

    private func showBanner(_ msg: String) {
        withAnimation { bannerMessage = msg }
    }

    public static func computeSystemTempAndURLCacheBytes() async -> Int64 {
        let urlCacheBytes = Int64(URLCache.shared.currentDiskUsage)
        let tmpBytes: Int64 = await Task.detached(priority: .utility) {
            let fm = FileManager.default
            let tmp = fm.temporaryDirectory
            guard let enumerator = fm.enumerator(at: tmp, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) else {
                return 0
            }
            var total: Int64 = 0
            for case let url as URL in enumerator {
                let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                if vals?.isRegularFile == true {
                    total += Int64(vals?.fileSize ?? 0)
                }
            }
            return total
        }.value
        return urlCacheBytes + tmpBytes
    }

    public static func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
    }
}

// MARK: - Stacked Storage Breakdown Bar

private struct StorageSegment: Identifiable {
    let id = UUID()
    let label: String
    let bytes: Int64
    let color: Color
}

private struct StorageBreakdownBar: View {
    let segments: [StorageSegment]

    var body: some View {
        let total = max(Int64(1), segments.reduce(0) { $0 + max(0, $1.bytes) })
        GeometryReader { geo in
            HStack(spacing: 2) {
                let nonZero = segments.filter { $0.bytes > 0 }
                if nonZero.isEmpty {
                    Capsule().fill(Color.primary.opacity(0.08))
                } else {
                    ForEach(nonZero) { seg in
                        let fraction = CGFloat(seg.bytes) / CGFloat(total)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(seg.color)
                            .frame(width: max(6, (geo.size.width - CGFloat(max(0, nonZero.count - 1)) * 2) * fraction))
                    }
                }
            }
        }
        .frame(height: 12)
        .clipShape(Capsule())
    }
}

// MARK: - Cached Questions Detail List

private struct CachedQuestionsListView: View {
    let onChanged: () async -> Void
    @State private var entries: [CachedQuestionEntry] = []
    @State private var query: String = ""
    @State private var isLoading: Bool = true

    private var filtered: [CachedQuestionEntry] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return entries }
        return entries.filter {
            $0.title.localizedCaseInsensitiveContains(q)
                || $0.documentTitle.localizedCaseInsensitiveContains(q)
                || $0.questionUUID.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        Group {
            if isLoading {
                ProgressView("读取缓存题目…")
            } else if filtered.isEmpty {
                ContentUnavailableView(
                    query.isEmpty ? "暂无已缓存题目" : "没有匹配的缓存题目",
                    systemImage: "doc.text.magnifyingglass"
                )
            } else {
                List {
                    ForEach(filtered) { item in
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.title)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                HStack(spacing: 6) {
                                    Text(item.workspaceLabel)
                                        .font(.caption2.weight(.medium))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                                    if !item.documentTitle.isEmpty {
                                        Text(item.documentTitle)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(LocalCacheManagementView.formatBytes(item.sizeBytes))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Text(item.lastAccessedAt, style: .relative)
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                    .onDelete { offsets in
                        let targets = offsets.map { filtered[$0] }
                        Task {
                            for t in targets {
                                await SQLiteStore.shared.deleteCachedQuestion(scope: t.scope, uuid: t.questionUUID)
                            }
                            await load()
                            await onChanged()
                        }
                    }
                }
            }
        }
        .searchable(text: $query, prompt: "搜索题号、书名或 UUID")
        .navigationTitle("已缓存题目 (\(entries.count))")
        .task { await load() }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        entries = await SQLiteStore.shared.listCachedQuestions(scopePrefix: APIClient.shared.cacheScopePrefix, limit: 300)
    }
}

// MARK: - Local Drafts Detail List

private struct LocalDraftsListView: View {
    @Bindable var sessionStore: AppSessionStore
    @State private var items: [LocalDraftItem] = []
    @State private var titles: [String: String] = [:]
    @State private var query = ""
    @State private var pendingDelete: LocalDraftItem?
    let onChanged: () async -> Void

    private var filtered: [LocalDraftItem] {
        items.filter { query.isEmpty || (titles[$0.id] ?? "").localizedCaseInsensitiveContains(query)
            || $0.questionUUID.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        List {
            if items.isEmpty {
                ContentUnavailableView("暂无本地手写草稿", systemImage: "pencil.slash")
            } else {
                ForEach(filtered) { item in
                    if let workspace = item.workspace(for: APIClient.shared.cacheScopePrefix) {
                        NavigationLink {
                            LocalDraftDetailView(item: item, title: titles[item.id] ?? "手写草稿",
                                                 workspace: workspace, sessionStore: sessionStore)
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(titles[item.id] ?? item.questionUUID).font(.subheadline.weight(.medium))
                                Text("\(workspace.shortTitle) · \(item.fileCount) 个文件 · \(LocalCacheManagementView.formatBytes(item.bytes))")
                                    .font(.caption).foregroundStyle(.secondary)
                                Text(item.updatedAt, style: .relative).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        .swipeActions {
                            Button("删除", role: .destructive) { pendingDelete = item }
                        }
                    }
                }
            }
        }
        .searchable(text: $query, prompt: "搜索题号、书名或 UUID")
        .navigationTitle("本地手写草稿 (\(items.count))")
        .task { await reload() }
        .refreshable { await reload() }
        .confirmationDialog("删除这道题的本机草稿？", isPresented: Binding(
            get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
        ), titleVisibility: .visible) {
            Button("删除本机草稿", role: .destructive) {
                guard let item = pendingDelete else { return }
                pendingDelete = nil
                Task {
                    await PencilDraftStore.shared.deleteLocalDraft(scopeKey: item.scopeKey, questionUUID: item.questionUUID)
                    await reload()
                    await onChanged()
                }
            }
        } message: {
            Text("未备份的笔迹删除后无法恢复；iCloud 中已有的副本会保留。")
        }
    }

    private func reload() async {
        let prefix = APIClient.shared.cacheScopePrefix
        let stats = await PencilDraftStore.shared.localDraftStats()
        items = stats.items.filter { $0.workspace(for: prefix) != nil }
        var resolved: [String: String] = [:]
        for item in items {
            guard let workspace = item.workspace(for: prefix) else { continue }
            if let detail = await SQLiteStore.shared.loadOpenedQuestion(
                scope: "\(prefix)|\(workspace.rawValue)", uuid: item.questionUUID
            ) {
                let document = detail.documentTitle ?? detail.document ?? ""
                resolved[item.id] = document.isEmpty ? detail.titleText : "\(document) · \(detail.titleText)"
            }
        }
        titles = resolved
    }
}

private struct LocalDraftDetailView: View {
    let item: LocalDraftItem
    let title: String
    let workspace: LearningWorkspace
    @Bindable var sessionStore: AppSessionStore
    @State private var previews: [DraftPagePreview] = []
    @State private var isLoading = true

    var body: some View {
        List {
            Section {
                NavigationLink {
                    QuestionWorkspaceView(workspace: workspace, questionUUID: item.questionUUID, sessionStore: sessionStore)
                } label: {
                    Label("打开题目并继续书写", systemImage: "pencil.and.outline")
                }
                Text("\(workspace.shortTitle) · \(title)").font(.footnote).foregroundStyle(.secondary)
            }
            if isLoading {
                ProgressView("读取草稿…")
            } else if previews.isEmpty {
                Text("这道题仅有草稿设置，暂无手写笔迹。")
                    .foregroundStyle(.secondary)
            }
            ForEach(previews) { page in
                Section(page.title) {
                    Image(uiImage: page.image).resizable().scaledToFit()
                        .frame(maxWidth: .infinity)
                        .padding(8).background(.white)
                        .accessibilityLabel(page.title)
                }
            }
        }
        .navigationTitle("草稿预览")
        .task {
            isLoading = true
            let scope = "\(APIClient.shared.cacheScopePrefix)|\(workspace.rawValue)"
            let store = PencilDraftStore.shared
            let overlay = await store.loadOverlayDrawing(scope: scope, questionUUID: item.questionUUID)
            var pages: [DraftPagePreview] = []
            if let image = Self.preview(overlay) {
                pages.append(DraftPagePreview(id: "overlay", title: "题面手写笔迹", image: image))
            }
            let meta = await store.loadPortableMeta(scope: scope, questionUUID: item.questionUUID)
            for index in 0..<max(1, meta?.pageCount ?? 1) {
                let drawing = await store.loadScratchpadPage(scope: scope, questionUUID: item.questionUUID, pageIndex: index)
                if let image = Self.preview(drawing) {
                    pages.append(DraftPagePreview(id: "page-\(index)", title: "草稿纸 · 第 \(index + 1) 页", image: image))
                }
            }
            previews = pages
            isLoading = false
        }
    }

    private static func preview(_ drawing: PKDrawing) -> UIImage? {
        guard !drawing.strokes.isEmpty else { return nil }
        let bounds = drawing.bounds.insetBy(dx: -16, dy: -16)
        guard !bounds.isNull, !bounds.isInfinite, bounds.width > 0, bounds.height > 0 else { return nil }
        return drawing.image(from: bounds, scale: min(2, 1600 / max(bounds.width, bounds.height)))
    }
}

private struct DraftPagePreview: Identifiable {
    let id: String
    let title: String
    let image: UIImage
}
