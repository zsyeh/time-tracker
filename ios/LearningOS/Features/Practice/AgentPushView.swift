import SwiftUI

/// Dedicated entry for Agent-pushed ordered study groups.
/// Each group opens its ordered question list, and entering any question keeps
/// prev/next navigation locked strictly to that group (online and offline).
public struct AgentPushView: View {
    public let workspace: LearningWorkspace
    @Bindable public var sessionStore: AppSessionStore

    @State private var groups: [SpecialPracticeItem] = []
    @State private var isLoading: Bool = false
    @State private var errorMessage: String?

    public init(workspace: LearningWorkspace, sessionStore: AppSessionStore) {
        self.workspace = workspace
        self.sessionStore = sessionStore
    }

    public var body: some View {
        List {
            Section {
                OfflineStatusBanner()
                    .listRowInsets(EdgeInsets())
            }

            if let errorMessage, groups.isEmpty {
                Section {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }

            if groups.isEmpty && isLoading {
                Section {
                    ProgressView("加载 Agent 推送题组…")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                }
            } else if groups.isEmpty {
                Section {
                    ContentUnavailableView(
                        "暂无 Agent 推送题组",
                        systemImage: "sparkles.rectangle.stack",
                        description: Text("让 Agent 按薄弱考点为你筛选并推送题组后，会按组展示在这里，点进每组即可连续刷题切换上下题。")
                    )
                    .padding(.vertical, 16)
                }
            } else {
                Section("共 \(groups.count) 组推送（点击进入组内连续刷题）") {
                    ForEach(groups) { group in
                        NavigationLink {
                            AgentPushGroupDetailView(
                                workspace: workspace,
                                summary: group,
                                sessionStore: sessionStore
                            )
                        } label: {
                            AgentPushGroupRow(group: group)
                        }
                    }
                }
            }
        }
        .navigationTitle("Agent 推送")
        .refreshable { await load() }
        .task(id: workspace) { await load() }
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        let scope = "\(APIClient.shared.cacheScopePrefix)|\(workspace.rawValue)"
        if groups.isEmpty,
           let cached = await SQLiteStore.shared.loadCodable(SpecialPracticeListResponse.self, scope: scope, key: "special_practice") {
            groups = cached.results
        }
        do {
            let fresh = try await APIClient.shared.request(
                SpecialPracticeListResponse.self,
                path: "/api/drill/special-practice/",
                workspace: workspace
            )
            groups = fresh.results
            await SQLiteStore.shared.saveCodable(fresh, scope: scope, key: "special_practice")
        } catch {
            if groups.isEmpty {
                errorMessage = error.localizedDescription
            }
        }
    }
}

private struct AgentPushGroupRow: View {
    let group: SpecialPracticeItem

    private var total: Int { max(group.questionCount, 1) }
    private var mastered: Int { group.masteredCount ?? 0 }
    private var review: Int { group.reviewCount ?? 0 }
    private var unattempted: Int { max(0, group.questionCount - (group.attemptedCount ?? (mastered + review))) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.subheadline)
                    .foregroundStyle(Color.accentColor)
                Text(group.title)
                    .font(.headline)
                    .lineLimit(2)
                Spacer()
                Text("\(group.questionCount) 题")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.accentColor.opacity(0.14), in: Capsule())
            }

            if let desc = group.description, !desc.isEmpty {
                Text(desc)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }

            ProgressView(value: Double(mastered), total: Double(total))
                .tint(mastered == group.questionCount && group.questionCount > 0 ? .green : Color.accentColor)

            HStack(spacing: 10) {
                Label("掌握 \(mastered)/\(group.questionCount)", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(mastered > 0 ? .green : .secondary)
                if review > 0 {
                    Label("待复习 \(review)", systemImage: "arrow.triangle.2.circlepath")
                        .foregroundStyle(.orange)
                }
                if unattempted > 0 {
                    Text("未做 \(unattempted)")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let created = group.createdAt, created.count >= 10 {
                    Text(String(created.prefix(10)))
                        .foregroundStyle(.tertiary)
                }
            }
            .font(.caption2.monospacedDigit())
        }
        .padding(.vertical, 6)
    }
}

public struct AgentPushGroupDetailView: View {
    public let workspace: LearningWorkspace
    public let summary: SpecialPracticeItem
    @Bindable public var sessionStore: AppSessionStore

    @State private var detail: AgentPushGroupDetail?
    @State private var isLoading: Bool = false
    @State private var statusBanner: String?
    @State private var errorMessage: String?
    @State private var cachingProgressText: String?
    @State private var activeStartUUID: String?
    @State private var showGroupPreview: Bool = false

    public init(
        workspace: LearningWorkspace,
        summary: SpecialPracticeItem,
        sessionStore: AppSessionStore
    ) {
        self.workspace = workspace
        self.summary = summary
        self.sessionStore = sessionStore
    }

    private var orderedUUIDs: [String] {
        detail?.items.map(\.questionUuid) ?? []
    }

    private var startQuestionUUID: String? {
        detail?.nextUnmasteredQuestion
            ?? detail?.firstQuestion
            ?? summary.nextUnmasteredQuestion
            ?? summary.firstQuestion
    }

    private var groupTitle: String {
        detail?.title ?? summary.title
    }

    private var groupDescription: String? {
        let raw = detail?.description ?? summary.description
        return (raw?.isEmpty == false) ? raw : nil
    }

    private var totalCount: Int {
        detail?.questionCount ?? summary.questionCount
    }

    private var masteredCount: Int {
        detail?.masteredCount ?? summary.masteredCount ?? 0
    }

    private var reviewCount: Int {
        detail?.reviewCount ?? summary.reviewCount ?? 0
    }

    private var attemptedCount: Int {
        detail?.attemptedCount ?? summary.attemptedCount ?? 0
    }

    public var body: some View {
        List {
            if let statusBanner {
                Section {
                    Label(statusBanner, systemImage: "checkmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(.green)
                }
            }

            if let errorMessage, detail == nil {
                Section {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }

            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Text(groupTitle)
                        .font(.title3.weight(.bold))

                    if let desc = groupDescription {
                        Text(desc)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    ProgressView(value: Double(masteredCount), total: Double(max(1, totalCount)))
                        .tint(masteredCount == totalCount && totalCount > 0 ? .green : Color.accentColor)

                    HStack(spacing: 12) {
                        Text("已掌握 \(masteredCount)/\(totalCount)")
                            .foregroundStyle(.green)
                        Text("待复习 \(reviewCount)")
                            .foregroundStyle(reviewCount > 0 ? .orange : .secondary)
                        Text("未做 \(max(0, totalCount - attemptedCount))")
                            .foregroundStyle(.secondary)
                    }
                    .font(.caption.weight(.medium).monospacedDigit())

                    HStack(spacing: 8) {
                        if let startUUID = startQuestionUUID {
                            Button {
                                activeStartUUID = startUUID
                            } label: {
                                Label(attemptedCount > 0 && masteredCount < totalCount ? "继续刷题" : "开始刷题", systemImage: "play.fill")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.regular)
                        }

                        Button {
                            showGroupPreview = true
                        } label: {
                            Label("整组预览", systemImage: "rectangle.grid.1x2")
                                .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)

                        Button {
                            Task { await downloadGroupForOffline() }
                        } label: {
                            if let progress = cachingProgressText {
                                HStack(spacing: 4) {
                                    ProgressView().controlSize(.mini)
                                    Text(progress).font(.caption)
                                }
                            } else {
                                Label("离线缓存", systemImage: "arrow.down.circle")
                                    .font(.caption.weight(.medium))
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                        .disabled(cachingProgressText != nil || orderedUUIDs.isEmpty)
                    }
                }
                .padding(.vertical, 6)
            }

            Section("本组题目（共 \(totalCount) 题 · 组内支持上一题 / 下一题切换）") {
                if isLoading && (detail?.items.isEmpty ?? true) {
                    ProgressView("正在加载本组题目…")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 20)
                } else if let items = detail?.items, !items.isEmpty {
                    ForEach(items) { item in
                        NavigationLink {
                            workspaceView(startingAt: item.questionUuid)
                        } label: {
                            HStack(alignment: .center, spacing: 10) {
                                Text("\(item.position)")
                                    .font(.caption.weight(.bold).monospacedDigit())
                                    .foregroundStyle(Color.accentColor)
                                    .frame(width: 26, height: 26)
                                    .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Text(item.label)
                                            .font(.subheadline.weight(.semibold))
                                            .lineLimit(1)
                                        Text("ID \(item.questionId)")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
                                        if DraftPresenceStore.shared.hasDraft(for: item.questionUuid, scope: "\(APIClient.shared.cacheScopePrefix)|\(workspace.rawValue)") {
                                            Image(systemName: "pencil.tip.crop.circle.fill")
                                                .font(.caption2)
                                                .foregroundStyle(.orange)
                                        }
                                        if item.isFavorite == true {
                                            Image(systemName: "star.fill").font(.caption2).foregroundStyle(.yellow)
                                        }
                                        if item.reviewLater == true {
                                            Image(systemName: "bookmark.fill").font(.caption2).foregroundStyle(.indigo)
                                        }
                                    }
                                    HStack(spacing: 4) {
                                        Text(item.document).lineLimit(1)
                                        if let topic = item.topic, !topic.isEmpty {
                                            Text("· \(topic)").lineLimit(1)
                                        }
                                    }
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                }

                                Spacer()

                                QuestionStateBadge(state: item.state, overdue: item.reviewOverdue == true)
                            }
                            .padding(.vertical, 3)
                        }
                    }
                } else {
                    ContentUnavailableView("本组暂无题目", systemImage: "tray")
                }
            }
        }
        .navigationTitle("Agent 推送")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $activeStartUUID) { startUUID in
            workspaceView(startingAt: startUUID)
        }
        .sheet(isPresented: $showGroupPreview) {
            NavigationStack {
                CollectionPreviewView(
                    workspace: workspace,
                    source: "paper",
                    extraParams: [URLQueryItem(name: "paper", value: summary.uuid)],
                    sessionStore: sessionStore,
                    showCloseButton: true
                )
            }
        }
        .refreshable { await load() }
        .task(id: summary.uuid) {
            await DraftPresenceStore.shared.refresh(scopeKey: "\(APIClient.shared.cacheScopePrefix)|\(workspace.rawValue)")
            await load()
        }
        .onAppear {
            if detail != nil {
                Task { await load() }
            }
        }
    }

    @ViewBuilder
    private func workspaceView(startingAt questionUUID: String) -> some View {
        QuestionWorkspaceView(
            workspace: workspace,
            questionUUID: questionUUID,
            sessionStore: sessionStore,
            specialPracticeBanner: "Agent 推送 · 第 1 / \(max(1, totalCount)) 题",
            navigationContextParams: [
                URLQueryItem(name: "from", value: "paper"),
                URLQueryItem(name: "paper", value: summary.uuid),
            ],
            collectionPreviewSource: "paper",
            collectionPreviewParams: [
                URLQueryItem(name: "paper", value: summary.uuid),
            ],
            orderedQuestionUUIDs: orderedUUIDs.isEmpty ? nil : orderedUUIDs,
            orderedCollectionLabel: groupTitle
        )
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        let scope = "\(APIClient.shared.cacheScopePrefix)|\(workspace.rawValue)"
        let cacheKey = "agent_push_detail_\(summary.uuid)"
        if detail == nil,
           let cached = await SQLiteStore.shared.loadCodable(AgentPushGroupDetail.self, scope: scope, key: cacheKey) {
            detail = cached
        }
        do {
            let fresh = try await APIClient.shared.request(
                AgentPushGroupDetail.self,
                path: "/api/drill/special-practice/\(summary.uuid)/",
                workspace: workspace
            )
            detail = fresh
            await SQLiteStore.shared.saveCodable(fresh, scope: scope, key: cacheKey)
        } catch {
            if detail == nil {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func downloadGroupForOffline() async {
        let uuids = orderedUUIDs
        guard !uuids.isEmpty else { return }
        let scope = "\(APIClient.shared.cacheScopePrefix)|\(workspace.rawValue)"
        var cachedCount = 0
        for (idx, qUUID) in uuids.enumerated() {
            cachingProgressText = "\(idx + 1)/\(uuids.count)"
            if let (rawData, _) = try? await APIClient.shared.requestRaw(
                method: "GET",
                path: "/api/drill/questions/\(qUUID)/",
                workspace: workspace
            ), let qDetail = try? JSONDecoder().decode(QuestionDetail.self, from: rawData) {
                await SQLiteStore.shared.saveOpenedQuestion(scope: scope, uuid: qUUID, detailData: rawData)
                for asset in (qDetail.questionAssets ?? []) + (qDetail.answerAssets ?? []) {
                    _ = try? await MediaDiskCache.shared.loadImage(asset: asset, workspace: workspace)
                }
                cachedCount += 1
            }
        }
        cachingProgressText = nil
        statusBanner = "已离线缓存「\(groupTitle)」共 \(cachedCount)/\(uuids.count) 题及高清题图"
    }
}
