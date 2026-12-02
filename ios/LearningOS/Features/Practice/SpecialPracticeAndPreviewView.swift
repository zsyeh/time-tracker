import SwiftUI
import UIKit

public struct SpecialPracticeView: View {
    public let workspace: LearningWorkspace
    @Bindable public var sessionStore: AppSessionStore

    @State private var items: [SpecialPracticeItem] = []
    @State private var isLoading: Bool = false
    @State private var statusBanner: String?
    @State private var cachingPaperUUID: String?

    public init(workspace: LearningWorkspace, sessionStore: AppSessionStore) {
        self.workspace = workspace
        self.sessionStore = sessionStore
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

            if items.isEmpty && isLoading {
                ProgressView("加载专练题单…").frame(maxWidth: .infinity)
            } else if items.isEmpty {
                ContentUnavailableView("暂无专练题单", systemImage: "target", description: Text("由 Agent 推送的定向复习专练会展示在这里"))
            } else {
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(item.title).font(.headline)
                            Spacer()
                            Text("\(item.questionCount) 题")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.accentColor.opacity(0.14), in: Capsule())
                        }
                        if let desc = item.description, !desc.isEmpty {
                            Text(desc).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                        }
                        HStack(spacing: 8) {
                            if let first = item.firstQuestion {
                                NavigationLink {
                                    QuestionWorkspaceView(
                                        workspace: workspace,
                                        questionUUID: first,
                                        sessionStore: sessionStore,
                                        specialPracticeBanner: "专练 · 第 1 / \(item.questionCount) 题",
                                        navigationContextParams: [
                                            URLQueryItem(name: "from", value: "paper"),
                                            URLQueryItem(name: "paper", value: item.uuid),
                                        ],
                                        collectionPreviewSource: "paper",
                                        collectionPreviewParams: [
                                            URLQueryItem(name: "paper", value: item.uuid),
                                        ]
                                    )
                                } label: {
                                    Label("开始刷题", systemImage: "play.fill")
                                        .font(.caption.weight(.semibold))
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            }

                            NavigationLink {
                                CollectionPreviewView(
                                    workspace: workspace,
                                    source: "paper",
                                    extraParams: [URLQueryItem(name: "paper", value: item.uuid)],
                                    sessionStore: sessionStore
                                )
                            } label: {
                                Label("预览", systemImage: "rectangle.grid.1x2")
                                    .font(.caption)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Button {
                                Task { await shareSpecialSet(item) }
                            } label: {
                                Label("域名分享", systemImage: "link").font(.caption)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Button {
                                Task { await downloadSetForOffline(item) }
                            } label: {
                                if cachingPaperUUID == item.uuid {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Label("离线缓存", systemImage: "arrow.down.circle").font(.caption)
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
        }
        .navigationTitle("专练模式")
        .refreshable { await load() }
        .task(id: workspace) { await load() }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        let scope = "\(APIClient.shared.cacheScopePrefix)|\(workspace.rawValue)"
        if items.isEmpty, let cached = await SQLiteStore.shared.loadCodable(SpecialPracticeListResponse.self, scope: scope, key: "special_practice") {
            items = cached.results
        }
        if let fresh = try? await APIClient.shared.request(SpecialPracticeListResponse.self, path: "/api/drill/special-practice/", workspace: workspace) {
            items = fresh.results
            await SQLiteStore.shared.saveCodable(fresh, scope: scope, key: "special_practice")
        }
    }

    private func shareSpecialSet(_ item: SpecialPracticeItem) async {
        if let resp = try? await APIClient.shared.request(
            DrillContentShareResponse.self,
            method: "POST",
            path: "/api/drill/papers/\(item.uuid)/share/",
            workspace: workspace
        ) {
            let canonical = APIClient.shared.canonicalShareURL(rawURL: resp.shareUrl, workspace: workspace)
            UIPasteboard.general.string = canonical
            statusBanner = "已复制整单规范域名分享：\(canonical)"
        }
    }

    /// Explicit opt-in offline download for a specific chosen Special Practice set.
    private func downloadSetForOffline(_ item: SpecialPracticeItem) async {
        cachingPaperUUID = item.uuid
        defer { cachingPaperUUID = nil }
        let scope = "\(APIClient.shared.cacheScopePrefix)|\(workspace.rawValue)"
        guard let preview = try? await APIClient.shared.request(
            CollectionPreviewResponse.self,
            path: "/api/drill/collection-preview/",
            queryItems: [
                URLQueryItem(name: "source", value: "paper"),
                URLQueryItem(name: "paper", value: item.uuid),
                URLQueryItem(name: "limit", value: "50"),
                URLQueryItem(name: "offset", value: "0"),
            ],
            workspace: workspace
        ) else { return }

        var cachedCount = 0
        for entry in preview.results {
            if let (rawData, _) = try? await APIClient.shared.requestRaw(
                method: "GET",
                path: "/api/drill/questions/\(entry.questionUuid)/",
                workspace: workspace
            ), let detail = try? JSONDecoder().decode(QuestionDetail.self, from: rawData) {
                await SQLiteStore.shared.saveOpenedQuestion(scope: scope, uuid: entry.questionUuid, detailData: rawData)
                for asset in (detail.questionAssets ?? []) + (detail.answerAssets ?? []) {
                    _ = try? await MediaDiskCache.shared.loadImage(asset: asset, workspace: workspace)
                }
                cachedCount += 1
            }
        }
        statusBanner = "已离线缓存「\(item.title)」共 \(cachedCount) 题及高清题图"
    }
}

public struct CollectionPreviewView: View {
    public let workspace: LearningWorkspace
    public let source: String
    public let extraParams: [URLQueryItem]
    @Bindable public var sessionStore: AppSessionStore
    public var showCloseButton: Bool
    public var locateUUID: String?
    public var onSelectQuestion: ((String) -> Void)?

    @State private var entries: [CollectionPreviewEntry] = []
    @State private var totalCount: Int = 0
    @State private var minLoadedOffset: Int = 0
    @State private var maxLoadedEndOffset: Int = 0
    @State private var hasMore: Bool = false
    @State private var collectionVersion: String?
    @State private var visibleIndex: Int = 0
    @State private var jumpText: String = ""
    @State private var noticeMessage: String?
    @State private var errorMessage: String?
    @State private var isLoading: Bool = false
    @State private var isLoadingMore: Bool = false
    @State private var isLoadingPrevious: Bool = false
    @State private var selectedEntryForNav: CollectionPreviewEntry?
    @State private var zoomedEntry: CollectionPreviewEntry?
    @Environment(\.dismiss) private var dismiss

    public init(
        workspace: LearningWorkspace,
        source: String,
        extraParams: [URLQueryItem] = [],
        sessionStore: AppSessionStore,
        showCloseButton: Bool = false,
        locateUUID: String? = nil,
        onSelectQuestion: ((String) -> Void)? = nil
    ) {
        self.workspace = workspace
        self.source = source
        self.extraParams = extraParams
        self.sessionStore = sessionStore
        self.showCloseButton = showCloseButton
        self.locateUUID = locateUUID
        self.onSelectQuestion = onSelectQuestion
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Sticky Global Scroll Position & Jump Header (1:1 Web PreviewView parity)
            HStack(spacing: 8) {
                Text("第 \(min(max(1, visibleIndex + 1), max(1, totalCount))) / \(totalCount) 题")
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                Spacer()
                TextField("跳至题号", text: $jumpText)
                    .keyboardType(.numberPad)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 82)
                Button("定位") {
                    if let idx = Int(jumpText), idx >= 1 {
                        let clamped = min(max(0, idx - 1), max(0, totalCount - 1))
                        Task { await loadChunk(newOffset: clamped, mode: .reset, locate: nil) }
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.bar)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 14) {
                        if let notice = noticeMessage, !notice.isEmpty {
                            Text(notice)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 16)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        // Bi-directional scroll: automatically load earlier questions when jumped into middle
                        if minLoadedOffset > 0 {
                            Button {
                                Task { await loadPreviousChunkIfNeeded() }
                            } label: {
                                if isLoadingPrevious {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Label("加载更早题目（#\(max(1, minLoadedOffset - 49)) ~ #\(minLoadedOffset)）", systemImage: "arrow.up.circle")
                                        .font(.caption.weight(.medium))
                                }
                            }
                            .buttonStyle(.bordered)
                            .padding(.top, 4)
                            .onAppear {
                                Task { await loadPreviousChunkIfNeeded() }
                            }
                        }

                        if isLoading && entries.isEmpty {
                            ProgressView("加载全局题单…")
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 60)
                        } else if let errorMessage, entries.isEmpty {
                            VStack(spacing: 12) {
                                ContentUnavailableView("加载失败", systemImage: "exclamationmark.triangle", description: Text(errorMessage))
                                Button("重试") {
                                    Task { await loadChunk(newOffset: 0, mode: .reset, locate: locateUUID) }
                                }
                                .buttonStyle(.borderedProminent)
                            }
                            .padding(.vertical, 36)
                        } else if !isLoading && entries.isEmpty {
                            ContentUnavailableView("当前筛选下没有题目", systemImage: "rectangle.grid.1x2")
                                .padding(.vertical, 48)
                        }

                        ForEach(entries) { entry in
                            PreviewEntryCard(
                                entry: entry,
                                workspace: workspace,
                                isHighlighted: entry.questionUuid == locateUUID,
                                onOpen: {
                                    if let onSelectQuestion {
                                        onSelectQuestion(entry.questionUuid)
                                        dismiss()
                                    } else {
                                        selectedEntryForNav = entry
                                    }
                                },
                                onZoom: {
                                    zoomedEntry = entry
                                }
                            )
                            .id(entry.id)
                            .padding(.horizontal, 14)
                            .onAppear {
                                visibleIndex = entry.index
                                // Seamless infinite scroll: prefetch next 50 when within 8 items of bottom
                                if hasMore && !isLoadingMore && entry.index >= maxLoadedEndOffset - 8 {
                                    Task { await loadNextChunkIfNeeded() }
                                }
                            }
                        }

                        if hasMore {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("自动加载后续题目…").font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                            .onAppear {
                                Task { await loadNextChunkIfNeeded() }
                            }
                        } else if !entries.isEmpty {
                            Text("已到底部 · 共 \(totalCount) 题")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 16)
                        }
                    }
                    .padding(.vertical, 12)
                }
                .onChange(of: entries.first?.id) { _, _ in
                    if let target = locateUUID,
                       let found = entries.first(where: { $0.questionUuid == target }) {
                        proxy.scrollTo(found.id, anchor: .top)
                    }
                }
            }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("全局题单滚动")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $selectedEntryForNav) { entry in
            QuestionWorkspaceView(
                workspace: workspace,
                questionUUID: entry.questionUuid,
                sessionStore: sessionStore,
                specialPracticeBanner: "\(source == "paper" ? "专练 · " : "")第 \(entry.index + 1) / \(max(1, totalCount)) 题",
                navigationContextParams: extraParams,
                collectionPreviewSource: source,
                collectionPreviewParams: extraParams
            )
        }
        .sheet(item: $zoomedEntry) { entry in
            PreviewZoomSheet(entry: entry, workspace: workspace)
        }
        .toolbar {
            if showCloseButton {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .task {
            await DraftPresenceStore.shared.refresh(scopeKey: "\(APIClient.shared.cacheScopePrefix)|\(workspace.rawValue)")
            await loadChunk(newOffset: 0, mode: .reset, locate: locateUUID)
        }
    }

    private enum ChunkMode {
        case reset, append, prepend
    }

    private func loadNextChunkIfNeeded() async {
        guard hasMore, !isLoadingMore, !isLoading else { return }
        await loadChunk(newOffset: maxLoadedEndOffset, mode: .append, locate: nil)
    }

    private func loadPreviousChunkIfNeeded() async {
        guard minLoadedOffset > 0, !isLoadingPrevious, !isLoading else { return }
        let prevOffset = max(0, minLoadedOffset - 50)
        await loadChunk(newOffset: prevOffset, mode: .prepend, locate: nil)
    }

    private func loadChunk(newOffset: Int, mode: ChunkMode, locate: String?) async {
        switch mode {
        case .reset: isLoading = true
        case .append: isLoadingMore = true
        case .prepend: isLoadingPrevious = true
        }
        defer {
            switch mode {
            case .reset: isLoading = false
            case .append: isLoadingMore = false
            case .prepend: isLoadingPrevious = false
            }
        }

        // Backend /api/drill/collection-preview/ strictly enforces limit == 50!
        errorMessage = nil
        var items = extraParams.filter { !["source", "limit", "offset", "collection_version", "locate_uuid"].contains($0.name) } + [
            URLQueryItem(name: "source", value: source),
            URLQueryItem(name: "limit", value: "50"),
            URLQueryItem(name: "offset", value: String(max(0, newOffset))),
        ]
        if let locate, !locate.isEmpty {
            items.append(URLQueryItem(name: "locate_uuid", value: locate))
        }
        if mode != .reset, let ver = collectionVersion {
            items.append(URLQueryItem(name: "collection_version", value: ver))
        }
        do {
            let resp = try await APIClient.shared.request(
                CollectionPreviewResponse.self,
                path: "/api/drill/collection-preview/",
                queryItems: items,
                workspace: workspace
            )
            totalCount = resp.count
            collectionVersion = resp.collectionVersion
            noticeMessage = resp.notice

            switch mode {
            case .reset:
                entries = resp.results
                minLoadedOffset = resp.offset
                maxLoadedEndOffset = resp.offset + resp.results.count
                hasMore = resp.hasMore
                if let located = resp.located {
                    visibleIndex = located.index
                    jumpText = "\(located.index + 1)"
                } else if let first = resp.results.first {
                    visibleIndex = first.index
                    jumpText = "\(first.index + 1)"
                }
            case .append:
                let existingIds = Set(entries.map(\.id))
                let fresh = resp.results.filter { !existingIds.contains($0.id) }
                entries.append(contentsOf: fresh)
                maxLoadedEndOffset = max(maxLoadedEndOffset, resp.offset + resp.results.count)
                hasMore = resp.hasMore
            case .prepend:
                let existingIds = Set(entries.map(\.id))
                let fresh = resp.results.filter { !existingIds.contains($0.id) }
                entries.insert(contentsOf: fresh, at: 0)
                minLoadedOffset = min(minLoadedOffset, resp.offset)
            }
        } catch APIError.conflict {
            collectionVersion = nil
            await loadChunk(newOffset: newOffset, mode: .reset, locate: locate)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct PreviewEntryCard: View {
    let entry: CollectionPreviewEntry
    let workspace: LearningWorkspace
    var isHighlighted: Bool = false
    let onOpen: () -> Void
    let onZoom: () -> Void

    @State private var images: [UIImage] = []
    @State private var isLoadingImages: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("#\(entry.index + 1) · \(entry.displayLabel)")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                if isHighlighted {
                    Text("当前")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.accentColor, in: Capsule())
                }
                if DraftPresenceStore.shared.hasDraft(for: entry.questionUuid, scope: "\(APIClient.shared.cacheScopePrefix)|\(workspace.rawValue)") {
                    Image(systemName: "pencil.tip.crop.circle.fill")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
                Spacer()
                QuestionStateBadge(state: entry.state ?? "unattempted", overdue: entry.reviewOverdue == true)
                Button {
                    onZoom()
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(6)
                        .background(Color.primary.opacity(0.06), in: Circle())
                }
                .buttonStyle(.plain)
            }

            if let doc = entry.document, !doc.isEmpty {
                Text("\(doc)\((entry.topic?.isEmpty == false) ? " · \(entry.topic!)" : "")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Button {
                onOpen()
            } label: {
                VStack(alignment: .leading, spacing: 8) {
                    if !images.isEmpty {
                        ForEach(Array(images.enumerated()), id: \.offset) { _, img in
                            Image(uiImage: img)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(maxWidth: .infinity)
                                .background(Color.white)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    } else if isLoadingImages {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .frame(height: 110)
                    } else if let md = entry.preview?.questionMarkdown, !md.isEmpty {
                        Text(md)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .lineLimit(6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    if let note = entry.noteExcerpt, !note.isEmpty {
                        Text("笔记：\(note)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(isHighlighted ? Color.accentColor : Color.clear, lineWidth: 1.5)
        )
        .task(id: entry.id) {
            guard images.isEmpty, let assets = entry.preview?.assets, !assets.isEmpty else { return }
            isLoadingImages = true
            images = await MediaDiskCache.shared.loadImagesParallel(assets: assets, workspace: workspace)
            isLoadingImages = false
        }
    }
}

private struct PreviewZoomSheet: View {
    let entry: CollectionPreviewEntry
    let workspace: LearningWorkspace
    @State private var images: [UIImage] = []
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    ForEach(Array(images.enumerated()), id: \.offset) { _, img in
                        Image(uiImage: img)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .background(Color.white)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    if images.isEmpty, let md = entry.preview?.questionMarkdown, !md.isEmpty {
                        KaTeXMarkdownView(markdown: md).frame(minHeight: 280)
                    }
                }
                .padding(14)
            }
            .navigationTitle("#\(entry.index + 1) · \(entry.displayLabel)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .task {
                if let assets = entry.preview?.assets, !assets.isEmpty {
                    images = await MediaDiskCache.shared.loadImagesParallel(assets: assets, workspace: workspace)
                }
            }
        }
    }
}
