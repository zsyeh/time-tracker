import Charts
import SwiftUI
import UIKit

public struct TimerSessionsView: View {
    @State private var sessions: [StudySession] = []
    @State private var page: Int = 1
    @State private var totalCount: Int = 0
    @State private var hasMore: Bool = false
    @State private var searchText: String = ""
    @State private var subjectFilter: String = ""
    @State private var onlyWithMarkdown: Bool = true
    @State private var isLoading: Bool = false

    public init(initialSubject: String = "") {
        self._subjectFilter = State(initialValue: initialSubject)
    }

    public var body: some View {
        List {
            Section {
                HStack {
                    Picker("科目", selection: $subjectFilter) {
                        Text("全部科目").tag("")
                        ForEach(StudySubject.allCases) { s in
                            Text(s.displayName).tag(s.rawValue)
                        }
                    }
                    .pickerStyle(.menu)
                    Spacer()
                    Toggle("仅含笔记", isOn: $onlyWithMarkdown)
                        .labelsHidden()
                    Text("仅含笔记").font(.caption).foregroundStyle(.secondary)
                }
            }

            Section("共 \(totalCount) 条记录") {
                ForEach(sessions) { session in
                    NavigationLink {
                        TimerSessionDetailView(sessionUUID: session.uuid ?? String(session.id))
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(session.displayTitle)
                                    .font(.headline)
                                    .lineLimit(2)
                                Spacer()
                                if let grade = session.efficiencyGrade {
                                    Text(grade)
                                        .font(.caption2.bold())
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                                }
                            }
                            if let preview = session.detailsPreview, !preview.isEmpty {
                                Text(preview)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            HStack(spacing: 10) {
                                Text(StudySubject(rawValue: session.subject)?.displayName ?? session.subject)
                                Text("·")
                                Text(LearningTime.formatTimestamp(session.startTime))
                                Spacer()
                                Text(LearningTime.formatMinutes(session.creditedDurationMinutes ?? session.durationMinutes ?? 0))
                                    .monospacedDigit()
                                    .fontWeight(.semibold)
                            }
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                }

                if hasMore {
                    Button("加载更多") {
                        Task { await load(reset: false) }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .searchable(text: $searchText, prompt: "搜索标题、内容或任务路径")
        .onSubmit(of: .search) { Task { await load(reset: true) } }
        .onChange(of: subjectFilter) { _, _ in Task { await load(reset: true) } }
        .onChange(of: onlyWithMarkdown) { _, _ in Task { await load(reset: true) } }
        .navigationTitle("学习记录")
        .refreshable { await load(reset: true) }
        .task { await load(reset: true) }
    }

    private func load(reset: Bool) async {
        if reset { page = 1 } else { page += 1 }
        isLoading = true
        defer { isLoading = false }

        var query = [
            URLQueryItem(name: "page", value: String(page)),
            URLQueryItem(name: "articles", value: "1"),
        ]
        if !subjectFilter.isEmpty { query.append(URLQueryItem(name: "subject", value: subjectFilter)) }
        if onlyWithMarkdown { query.append(URLQueryItem(name: "has_details", value: "1")) }
        if !searchText.isEmpty { query.append(URLQueryItem(name: "search", value: searchText)) }

        let scope = "\(APIClient.shared.cacheScopePrefix)|timer"
        let cacheKey = "sessions_\(subjectFilter)_\(onlyWithMarkdown)_\(searchText)_\(page)"

        do {
            let resp = try await APIClient.shared.request(
                PaginatedResponse<StudySession>.self,
                path: "/api/sessions/",
                queryItems: query
            )
            totalCount = resp.count
            hasMore = resp.next != nil
            if reset { sessions = resp.results } else { sessions.append(contentsOf: resp.results) }
            await SQLiteStore.shared.saveCodable(resp, scope: scope, key: cacheKey)
        } catch APIError.offline {
            if reset, let cached = await SQLiteStore.shared.loadCodable(PaginatedResponse<StudySession>.self, scope: scope, key: cacheKey) {
                totalCount = cached.count
                sessions = cached.results
                hasMore = false
            }
        } catch {
            // Keep current list
        }
    }
}

public struct TimerSessionDetailView: View {
    public let sessionUUID: String

    @State private var session: StudySession?
    @State private var reviewInfo: SessionReviewResponse?
    @State private var shareStatus: SessionShareStatus?
    @State private var isEditing: Bool = false
    @State private var draftTitle: String = ""
    @State private var draftDetails: String = ""
    @State private var shareToast: String?
    @State private var isLoading: Bool = false

    public init(sessionUUID: String) {
        self.sessionUUID = sessionUUID
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let s = session {
                    AdaptiveGlassCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(s.displayTitle).font(.title2.bold())
                            HStack(spacing: 12) {
                                Label(StudySubject(rawValue: s.subject)?.displayName ?? s.subject, systemImage: "book")
                                Label(LearningTime.formatMinutes(s.creditedDurationMinutes ?? s.durationMinutes ?? 0), systemImage: "clock")
                                if let g = s.efficiencyGrade {
                                    Label("效率 \(g)", systemImage: "gauge.medium")
                                }
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                    }

                    if isEditing {
                        AdaptiveGlassCard {
                            VStack(alignment: .leading, spacing: 10) {
                                TextField("标题", text: $draftTitle)
                                    .textFieldStyle(.roundedBorder)
                                TextEditor(text: $draftDetails)
                                    .frame(minHeight: 280)
                                HStack {
                                    Button("取消") { isEditing = false }
                                    Spacer()
                                    Button("保存修改") {
                                        Task { await saveEdits() }
                                    }
                                    .buttonStyle(.borderedProminent)
                                }
                            }
                        }
                    } else {
                        AdaptiveGlassCard {
                            KaTeXMarkdownView(markdown: s.details?.isEmpty == false ? s.details! : "_暂无正文笔记_")
                                .frame(minHeight: 280)
                        }
                    }

                    if let rev = reviewInfo {
                        AdaptiveGlassCard {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("复习轨迹（累计 \(rev.total) 次）").font(.headline)
                                Chart(rev.daily.suffix(28)) { pt in
                                    BarMark(
                                        x: .value("日", String(pt.date.suffix(5))),
                                        y: .value("次", pt.count)
                                    )
                                    .foregroundStyle(.teal)
                                }
                                .frame(height: 110)
                            }
                        }
                    }

                    shareManagementCard
                } else if isLoading {
                    ProgressView("正在加载文章…").frame(maxWidth: .infinity).padding(.top, 48)
                }
            }
            .padding(16)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("记录详情")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(isEditing ? "完成" : "编辑") {
                    if isEditing {
                        Task { await saveEdits() }
                    } else {
                        draftTitle = session?.title ?? ""
                        draftDetails = session?.details ?? ""
                        isEditing = true
                    }
                }
            }
        }
        .task { await load() }
    }

    private var shareManagementCard: some View {
        AdaptiveGlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("规范域名公开分享", systemImage: "link")
                        .font(.headline)
                    Spacer()
                    Text(shareStatus?.isActive == true ? "已开启" : "私密")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(shareStatus?.isActive == true ? .green : .secondary)
                }
                if let toast = shareToast {
                    Text(toast).font(.caption).foregroundStyle(.green)
                }
                HStack {
                    if shareStatus?.isActive == true {
                        Button("吊销分享", role: .destructive) {
                            Task { await revokeShare() }
                        }
                        .buttonStyle(.bordered)
                    } else {
                        Button("创建并复制域名分享链接") {
                            Task { await createShare() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            }
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        let scope = "\(APIClient.shared.cacheScopePrefix)|timer"
        if let cached = await SQLiteStore.shared.loadCodable(StudySession.self, scope: scope, key: "session_\(sessionUUID)") {
            session = cached
        }
        do {
            let fresh = try await APIClient.shared.request(StudySession.self, path: "/api/sessions/\(sessionUUID)/")
            session = fresh
            await SQLiteStore.shared.saveCodable(fresh, scope: scope, key: "session_\(sessionUUID)")
            if fresh.status == "completed" {
                reviewInfo = try? await APIClient.shared.request(SessionReviewResponse.self, method: "POST", path: "/api/sessions/\(sessionUUID)/reviews/")
                shareStatus = try? await APIClient.shared.request(SessionShareStatus.self, path: "/api/sessions/\(sessionUUID)/share/")
            }
        } catch {
            // Offline uses cached session
        }
    }

    private func saveEdits() async {
        do {
            if let data = try await OfflineSyncEngine.shared.executeOrEnqueue(
                method: "PATCH",
                path: "/api/sessions/\(sessionUUID)/",
                jsonBody: ["title": draftTitle, "details": draftDetails],
                summary: "编辑学习记录正文"
            ), let updated = try? JSONDecoder().decode(StudySession.self, from: data) {
                session = updated
            }
            isEditing = false
        } catch {}
    }

    private func createShare() async {
        if let created = try? await APIClient.shared.request(
            SessionShareStatus.self,
            method: "POST",
            path: "/api/sessions/\(sessionUUID)/share/",
            jsonBody: [:]
        ) {
            shareStatus = created
            if let raw = created.shareUrl {
                let canonical = APIClient.shared.canonicalShareURL(rawURL: raw, workspace: .timer)
                UIPasteboard.general.string = canonical
                shareToast = "已复制域名分享链接：\(canonical)"
            }
        }
    }

    private func revokeShare() async {
        if let revoked = try? await APIClient.shared.request(
            SessionShareStatus.self,
            method: "DELETE",
            path: "/api/sessions/\(sessionUUID)/share/"
        ) {
            shareStatus = revoked
            shareToast = "分享链接已立即失效"
        }
    }
}
