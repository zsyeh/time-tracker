import SwiftUI

/// Uses the same curated APIs as the study screens, preserving their exact group membership.
enum OfflineCuratedSource: String, CaseIterable, Identifiable {
    case math, core, circuit, signal, analog, digital, communication

    var id: String { rawValue }
    var workspace: LearningWorkspace { self == .math ? .drill : .ei }
    var title: String {
        switch self {
        case .math: return "数学严选"
        case .core: return "892 核心严选"
        case .circuit: return "电路严选"
        case .signal: return "信号与系统严选"
        case .analog: return "模电严选"
        case .digital: return "数电严选"
        case .communication: return "通信原理严选"
        }
    }

    @MainActor
    func loadGroups() async throws -> [OfflineCuratedGroup] {
        let scope = "\(APIClient.shared.cacheScopePrefix)|\(workspace.rawValue)"
        if self == .math || self == .core {
            let collection = self == .math ? "selected" : "core_selected"
            let key = "heatmap_v2_\(collection)_questions_all__"
            let response: DrillHeatmapResponse
            do {
                response = try await APIClient.shared.request(
                    DrillHeatmapResponse.self, path: "/api/drill/heatmap/",
                    queryItems: [URLQueryItem(name: "mode", value: "questions"),
                                 URLQueryItem(name: "scope", value: "all"),
                                 URLQueryItem(name: "collection", value: collection)],
                    workspace: workspace)
                await SQLiteStore.shared.saveCodable(response, scope: scope, key: key)
            } catch {
                guard let cached = await SQLiteStore.shared.loadCodable(DrillHeatmapResponse.self, scope: scope, key: key) else { throw error }
                response = cached
            }
            return response.groups.map {
                OfflineCuratedGroup(id: $0.id, title: $0.document,
                                    questionUUIDs: Set(($0.questions ?? []).map(\.uuid)))
            }.filter { !$0.questionUUIDs.isEmpty }
        }
        let key = "selected_\(rawValue)__"
        let response: EISelectedResponse
        do {
            response = try await APIClient.shared.request(EISelectedResponse.self,
                path: "/api/drill/\(rawValue)-selected/", workspace: .ei)
            await SQLiteStore.shared.saveCodable(response, scope: scope, key: key)
        } catch {
            guard let cached = await SQLiteStore.shared.loadCodable(EISelectedResponse.self, scope: scope, key: key) else { throw error }
            response = cached
        }
        return response.groups.map {
            OfflineCuratedGroup(id: $0.key, title: $0.title,
                                questionUUIDs: Set($0.questions.map(\.uuid)))
        }.filter { !$0.questionUUIDs.isEmpty }
    }
}

struct OfflineCuratedGroup: Identifiable {
    let id: String
    let title: String
    let questionUUIDs: Set<String>

    static func selectedUUIDs(groups: [Self], selectedIDs: Set<String>) -> Set<String> {
        groups.filter { selectedIDs.contains($0.id) }.reduce(into: Set<String>()) {
            $0.formUnion($1.questionUUIDs)
        }
    }
}

struct CuratedQuestionCacheView: View {
    @State private var source: OfflineCuratedSource = .math
    @State private var groups: [OfflineCuratedGroup] = []
    @State private var selectedIDs: Set<String> = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var cacher = QuestionBankOfflineCacher.shared

    private var selectedUUIDs: Set<String> {
        OfflineCuratedGroup.selectedUUIDs(groups: groups, selectedIDs: selectedIDs)
    }

    var body: some View {
        Form {
            Section {
                Picker("严选题库", selection: $source) {
                    ForEach(OfflineCuratedSource.allCases) { Text($0.title).tag($0) }
                }
                .disabled(cacher.isCaching)
                Toggle("同时缓存答案图片", isOn: $cacher.includeAnswerAssets).disabled(cacher.isCaching)
            } footer: {
                Text("只下载勾选分组的题干和图片；重复题目自动合并，已有完整缓存会跳过。")
            }
            if isLoading {
                ProgressView("加载严选分组…")
            } else if let errorMessage {
                Section {
                    Text(errorMessage).foregroundStyle(.red)
                    Button("重新加载") { Task { await load() } }
                }
            } else if groups.isEmpty {
                ContentUnavailableView("暂无可缓存分组", systemImage: "checklist")
            } else {
                Section("选择分组") {
                    HStack {
                        Button("全选") { selectedIDs = Set(groups.map(\.id)) }
                        Spacer()
                        Button("清空") { selectedIDs.removeAll() }
                    }.disabled(cacher.isCaching)
                    ForEach(groups) { group in
                        Button {
                            if !selectedIDs.insert(group.id).inserted { selectedIDs.remove(group.id) }
                        } label: {
                            HStack {
                                Image(systemName: selectedIDs.contains(group.id) ? "checkmark.circle.fill" : "circle")
                                Text(group.title).foregroundStyle(.primary)
                                Spacer()
                                Text("\(group.questionUUIDs.count) 题").font(.caption).foregroundStyle(.secondary)
                            }
                        }.disabled(cacher.isCaching)
                    }
                }
                Section {
                    Button {
                        cacher.startCaching(targets: [OfflineCacheTarget(workspace: source.workspace,
                                                                       questionUUIDs: selectedUUIDs)])
                    } label: {
                        Label("缓存所选 \(selectedIDs.count) 个分组 · \(selectedUUIDs.count) 题", systemImage: "arrow.down.circle.fill")
                    }
                    .disabled(cacher.isCaching || selectedUUIDs.isEmpty)
                }
            }
            if cacher.isCaching {
                Section("缓存进度") {
                    Text(cacher.phaseMessage)
                    ProgressView(value: cacher.progressFraction)
                    Text("\(cacher.completedQuestions) / \(cacher.totalQuestions) 题").monospacedDigit()
                    Button("停止下载", role: .destructive) { cacher.cancel() }
                }
            }
            if let message = cacher.lastCompletedNote {
                Section { Text(message).font(.footnote) }
            }
            if let error = cacher.lastError {
                Section { Text(error).foregroundStyle(.red).font(.footnote) }
            }
        }
        .navigationTitle("严选题分组缓存")
        .task(id: source) { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        let requestedSource = source
        isLoading = true
        errorMessage = nil
        groups = []
        selectedIDs = []
        do {
            let loaded = try await requestedSource.loadGroups()
            guard !Task.isCancelled, source == requestedSource else { return }
            groups = loaded
            isLoading = false
        } catch {
            guard !Task.isCancelled, source == requestedSource else { return }
            errorMessage = "分组加载失败，请检查网络与登录状态后重试。"
            isLoading = false
        }
    }
}
