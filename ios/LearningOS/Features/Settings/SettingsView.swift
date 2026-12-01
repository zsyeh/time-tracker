import SwiftUI
import UIKit
import UniformTypeIdentifiers

public struct SettingsView: View {
    @Bindable public var sessionStore: AppSessionStore

    @State private var deviceSessions: [MobileDeviceSession] = []
    @State private var tags: [StudyTag] = []
    @State private var presets: [TaskPreset] = []
    @State private var invites: [InviteCodeItem] = []
    @State private var launchTokens: [LaunchTokenItem] = []
    @State private var encryption: DataEncryptionResponse?
    @State private var runtimeSettings: RuntimeSettingsResponse?

    @State private var totalLocalCacheBytes: Int64 = 0
    @State private var mediaCacheMB: Double = 0
    @State private var draftCacheMB: Double = 0
    @State private var cachedQuestionCount: Int = 0
    @State private var statusMessage: String?
    @State private var errorMessage: String?
    @State private var exportedFileURL: URL?
    @State private var isExportingDraftArchive: Bool = false
    @State private var isImportingDraftArchive: Bool = false
    @State private var iCloudSync = iCloudSyncStatusStore.shared
    @State private var canvasFeelStore = CanvasFeelSettingsStore.shared

    @State private var newTagName: String = ""
    @State private var newPresetName: String = ""
    @State private var newPresetSubject: StudySubject = .math
    @State private var newInviteName: String = ""
    @State private var newTokenName: String = ""
    @State private var newTokenSubject: StudySubject = .math

    public init(sessionStore: AppSessionStore) {
        self.sessionStore = sessionStore
    }

    public var body: some View {
        Form {
            if let errorMessage {
                Section {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .font(.footnote)
                }
            }

            if let statusMessage {
                Section {
                    Label(statusMessage, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .font(.footnote)
                }
            }

            accountSection
            appearanceSection
            canvasFeelSection
            practicePreferencesSection
            iCloudDraftSyncSection
            offlineAndDraftCacheSection
            organizationSection
            securityAndInvitesSection
            shortcutsSection
            exportsSection
            if runtimeSettings?.writable == true {
                runtimeInstanceSection
            }
        }
        .navigationTitle("设置")
        .task { await loadAll() }
        .sheet(isPresented: Binding(get: { exportedFileURL != nil }, set: { if !$0 { exportedFileURL = nil } })) {
            if let url = exportedFileURL {
                ShareLinkSheet(activityItems: [url])
            }
        }
    }

    private func openNativeCloudFolderPicker() {
        errorMessage = nil
        NativeFolderPickerPresenter.shared.presentFolderPicker(
            onPick: { folder, bookmark in
                errorMessage = nil
                statusMessage = "已选择「\(folder.lastPathComponent)」，正在验证写入权限…"
                Task {
                    do {
                        try await iCloudSync.bindFolder(url: folder, precomputedBookmark: bookmark)
                        errorMessage = nil
                        statusMessage = "已绑定同步目录：\(folder.lastPathComponent)"
                        await refreshCacheStats()
                    } catch {
                        statusMessage = nil
                        errorMessage = "绑定目录失败：\(error.localizedDescription)"
                    }
                }
            },
            onCancel: {},
            onError: { errMsg in
                statusMessage = nil
                errorMessage = errMsg
            }
        )
    }

    private func exportDraftBackupToiCloud() {
        guard !isExportingDraftArchive else { return }
        isExportingDraftArchive = true
        errorMessage = nil
        statusMessage = "正在打包全部 Apple Pencil 手写草稿…"
        Task {
            do {
                let (archiveURL, fileCount, byteSize) = try await Task.detached(priority: .userInitiated) {
                    try await PencilDraftStore.shared.exportAllDraftsArchive()
                }.value
                isExportingDraftArchive = false
                let sizeLabel = LocalCacheManagementView.formatBytes(byteSize)
                statusMessage = "已打包 \(fileCount) 个草稿文件（\(sizeLabel)），请在弹出窗口中选择任意 iCloud Drive 文件夹保存"
                NativeFolderPickerPresenter.shared.presentExportFile(
                    url: archiveURL,
                    onExported: { destURL in
                        statusMessage = "已成功备份手写草稿至：\(destURL.lastPathComponent)（\(fileCount) 个文件，\(sizeLabel)）"
                        errorMessage = nil
                    },
                    onCancel: {
                        statusMessage = nil
                    },
                    onError: { errMsg in
                        statusMessage = nil
                        errorMessage = errMsg
                    }
                )
            } catch {
                isExportingDraftArchive = false
                statusMessage = nil
                errorMessage = "导出草稿备份失败：\(error.localizedDescription)"
            }
        }
    }

    private func importDraftBackupFromiCloud() {
        guard !isImportingDraftArchive else { return }
        errorMessage = nil
        NativeFolderPickerPresenter.shared.presentImportFile(
            onPick: { fileURL in
                isImportingDraftArchive = true
                statusMessage = "正在导入并合并手写草稿备份…"
                Task {
                    defer { isImportingDraftArchive = false }
                    do {
                        let result = try await Task.detached(priority: .userInitiated) {
                            try await PencilDraftStore.shared.importDraftsArchive(from: fileURL)
                        }.value
                        await refreshCacheStats()
                        errorMessage = nil
                        statusMessage = "已导入合并 \(result.importedFiles) 个草稿文件（保留本机较新 \(result.skippedOlderFiles) 个，备份包共 \(result.totalInArchive) 个）"
                    } catch {
                        statusMessage = nil
                        errorMessage = "导入草稿备份失败：\(error.localizedDescription)"
                    }
                }
            },
            onCancel: {},
            onError: { errMsg in
                statusMessage = nil
                errorMessage = errMsg
            }
        )
    }

    private var iCloudDraftSyncSection: some View {
        Section {
            Picker("手写草稿一键导出", selection: Binding(
                get: { PencilPresetStore.loadDraftExportDestination() },
                set: { PencilPresetStore.saveDraftExportDestination($0) }
            )) {
                Text("复制到剪贴板").tag(DraftExportDestination.clipboard)
                Text("保存到图库").tag(DraftExportDestination.photoLibrary)
            }
            .pickerStyle(.segmented)

            Toggle("导出草稿图时包含原题图", isOn: Binding(
                get: { PencilPresetStore.loadDraftExportIncludeQuestion() },
                set: { PencilPresetStore.saveDraftExportIncludeQuestion($0) }
            ))

            Button {
                exportDraftBackupToiCloud()
            } label: {
                HStack {
                    Label(
                        isExportingDraftArchive ? "正在打包草稿备份…" : "一键备份全部草稿到 iCloud Drive / 文件",
                        systemImage: "square.and.arrow.up.on.square"
                    )
                    Spacer()
                    if isExportingDraftArchive {
                        ProgressView().controlSize(.small)
                    }
                }
            }
            .disabled(isExportingDraftArchive || isImportingDraftArchive)

            Button {
                importDraftBackupFromiCloud()
            } label: {
                HStack {
                    Label(
                        isImportingDraftArchive ? "正在导入合并草稿…" : "从 iCloud Drive / 文件恢复并合并草稿",
                        systemImage: "square.and.arrow.down.on.square"
                    )
                    Spacer()
                    if isImportingDraftArchive {
                        ProgressView().controlSize(.small)
                    }
                }
            }
            .disabled(isExportingDraftArchive || isImportingDraftArchive)

            LabeledContent("自动同步模式", value: iCloudSync.mode.displayTitle)
            Toggle("自动同步 Apple Pencil 草稿至 iCloud", isOn: $iCloudSync.isSyncEnabled)

            Button {
                openNativeCloudFolderPicker()
            } label: {
                HStack {
                    Label(
                        iCloudSync.isBindingFolder ? "正在绑定所选目录…" : "绑定自动同步目录（需系统支持文件夹授权）",
                        systemImage: "icloud.and.arrow.up"
                    )
                    Spacer()
                    if iCloudSync.isBindingFolder {
                        ProgressView().controlSize(.small)
                    }
                }
            }
            .disabled(iCloudSync.isBindingFolder)

            Button {
                Task {
                    await iCloudSync.syncNow()
                    await refreshCacheStats()
                }
            } label: {
                HStack {
                    Label("立即双向同步草稿", systemImage: "arrow.triangle.2.circlepath.icloud")
                    Spacer()
                    if iCloudSync.isSyncing {
                        ProgressView().controlSize(.small)
                    }
                }
            }
            .disabled(iCloudSync.isSyncing || iCloudSync.isBindingFolder || !iCloudSync.isSyncEnabled)

            if case .userBoundFolder = iCloudSync.mode {
                Button("解绑自定义 iCloud Drive 目录", role: .destructive) {
                    Task { await iCloudSync.unbindFolder() }
                }
            }

            if let err = iCloudSync.lastSyncError {
                Label(err, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
            } else if let note = iCloudSync.lastSyncNote {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("iCloud Drive 手写草稿备份与同步")
        } footer: {
            Text("推荐直接使用上方「一键备份全部草稿到 iCloud Drive / 文件」保存 .losdrafts 备份包到任意 iCloud 空文件夹，并在另一台设备点击「恢复并合并草稿」（按时间智能合并、不覆盖较新笔迹，100% 兼容侧载与 iPadOS 26）。注：免费侧载无 iCloud 权限时，系统文件选择器可能会拦截「绑定自动同步目录」的打开按钮。")
        }
    }

    private var accountSection: some View {
        Section("账号与连接") {
            LabeledContent("当前账号", value: sessionStore.user?.username ?? "--")
            LabeledContent("主库地址", value: APIClient.shared.baseURLString)
            LabeledContent("分享域名", value: APIClient.shared.shareOrigins.drill)

            if !deviceSessions.isEmpty {
                DisclosureGroup("已授权原生设备 (\(deviceSessions.count))") {
                    ForEach(deviceSessions) { dev in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(dev.deviceName + (dev.isCurrent ? "（本机）" : ""))
                                    .font(.subheadline)
                                Text("\(dev.platform) · \(dev.tokenPrefix)…")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if !dev.isCurrent {
                                Button("吊销", role: .destructive) {
                                    Task { await revokeDevice(dev.id) }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }
                    }
                }
            }

            Button("退出登录", role: .destructive) {
                Task { await sessionStore.logout() }
            }
        }
    }

    private var appearanceSection: some View {
        Section("外观与账号偏好同步") {
            Picker("深浅模式", selection: $sessionStore.appearance) {
                ForEach(LearningAppearance.allCases) { a in Text(a.label).tag(a) }
            }
            .onChange(of: sessionStore.appearance) { _, val in
                Task { await sessionStore.updatePreference(key: "appearance", value: val.rawValue) }
            }

            Picker("主题强调色", selection: $sessionStore.accent) {
                ForEach(LearningAccent.allCases) { ac in Text(ac.label).tag(ac) }
            }
            .onChange(of: sessionStore.accent) { _, val in
                Task { await sessionStore.updatePreference(key: "accent", value: val.rawValue) }
            }
        }
    }

    private var canvasFeelSection: some View {
        Section {
            NavigationLink {
                CanvasFeelSettingsView()
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "hand.draw.fill")
                        .font(.title3)
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 28)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("画板预设、防误触与笔触手感")
                            .font(.subheadline.weight(.semibold))
                        let presetName = canvasFeelStore.config.matchingPresetKind()?.title ?? "自定义"
                        let dirName = canvasFeelStore.config.scrollDirectionMode.title
                        Text("预设：\(presetName) · 阻尼 \(String(format: "%.3f", canvasFeelStore.config.scrollDecelerationRate)) · \(dirName)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("画板与 Apple Pencil 手感")
        } footer: {
            Text("可自由调节滑动阻尼、允许滑动方向、落笔/掌触半径阈值、悬停高度阈值，以及 GoodNotes 风格压力灵敏度与笔画稳定性。")
        }
    }

    private var practicePreferencesSection: some View {
        Section("刷题、复制倍率与计时提醒") {
            Stepper(
                "复制题图倍率：\(String(format: "%.0f×", sessionStore.copyImageScale))",
                value: $sessionStore.copyImageScale,
                in: 1...8,
                step: 1
            )
            .onChange(of: sessionStore.copyImageScale) { _, val in
                Task { await sessionStore.updatePreference(key: "practice.image_copy_scale", value: val) }
            }

            Picker("数学翻题自动复制", selection: $sessionStore.drillCopyMode) {
                Text("关闭").tag("off")
                Text("复制链接").tag("link")
                Text("复制高清题图").tag("image")
            }
            .onChange(of: sessionStore.drillCopyMode) { _, val in
                Task { await sessionStore.setCopyMode(val, for: .drill) }
            }

            Picker("892 翻题自动复制", selection: $sessionStore.eiCopyMode) {
                Text("关闭").tag("off")
                Text("复制链接").tag("link")
                Text("复制高清题图").tag("image")
            }
            .onChange(of: sessionStore.eiCopyMode) { _, val in
                Task { await sessionStore.setCopyMode(val, for: .ei) }
            }

            Picker("数学作答前学习计时", selection: $sessionStore.drillStudyTimerMode) {
                Text("弹窗提醒").tag("remind")
                Text("自动开启计时").tag("auto_start")
                Text("关闭").tag("off")
            }
            .onChange(of: sessionStore.drillStudyTimerMode) { _, val in
                Task { await sessionStore.setStudyTimerMode(val, for: .drill) }
            }

            Picker("892 作答前学习计时", selection: $sessionStore.eiStudyTimerMode) {
                Text("弹窗提醒").tag("remind")
                Text("自动开启计时").tag("auto_start")
                Text("关闭").tag("off")
            }
            .onChange(of: sessionStore.eiStudyTimerMode) { _, val in
                Task { await sessionStore.setStudyTimerMode(val, for: .ei) }
            }

            Picker("下一题跳转策略", selection: $sessionStore.nextQuestionMode) {
                Text("顺序下一题").tag("sequential")
                Text("优先红色到期复习").tag("overdue")
                Text("优先黄色待复习").tag("review")
                Text("优先未做题").tag("unattempted")
            }
            .onChange(of: sessionStore.nextQuestionMode) { _, val in
                Task { await sessionStore.updatePreference(key: "practice.next_mode", value: val) }
            }

            Toggle("标记已掌握后自动跳下一题", isOn: $sessionStore.autoNextOnMastered)
                .onChange(of: sessionStore.autoNextOnMastered) { _, val in
                    Task { await sessionStore.updatePreference(key: "practice.mastered_auto_next", value: val) }
                }

            Toggle("标记待复习后自动跳下一题", isOn: $sessionStore.autoNextOnReview)
                .onChange(of: sessionStore.autoNextOnReview) { _, val in
                    Task { await sessionStore.updatePreference(key: "practice.review_auto_next", value: val) }
                }
        }
    }

    private var offlineAndDraftCacheSection: some View {
        Section("本地缓存管理与离线题库") {
            NavigationLink {
                OfflineQuestionBankCacheView()
                    .onDisappear {
                        Task { await refreshCacheStats() }
                    }
            } label: {
                HStack {
                    Label("主动缓存题库到本地（离线刷题）", systemImage: "arrow.down.circle")
                    Spacer()
                    if QuestionBankOfflineCacher.shared.isCaching {
                        let c = QuestionBankOfflineCacher.shared
                        Text(c.totalQuestions > 0 ? "\(c.completedQuestions)/\(c.totalQuestions)" : "准备中…")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                    } else {
                        Text("\(cachedQuestionCount) 题")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }

            NavigationLink {
                LocalCacheManagementView(sessionStore: sessionStore)
                    .onDisappear {
                        Task { await refreshCacheStats() }
                    }
            } label: {
                HStack {
                    Label("本地缓存与存储管理", systemImage: "internaldrive")
                    Spacer()
                    Text(LocalCacheManagementView.formatBytes(totalLocalCacheBytes))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            LabeledContent("已缓存题目 / 题图", value: "\(cachedQuestionCount) 题 · \(String(format: "%.1f MB", mediaCacheMB))")
            LabeledContent("本地 Apple Pencil 草稿", value: String(format: "%.1f MB", draftCacheMB))
            LabeledContent("待同步离线操作", value: "\(OfflineSyncEngine.shared.pendingCount) 条")

            if OfflineSyncEngine.shared.pendingCount > 0 || OfflineSyncEngine.shared.conflictCount > 0 {
                Button("立即同步离线队列") {
                    Task {
                        await OfflineSyncEngine.shared.flushOutbox()
                        await refreshCacheStats()
                    }
                }
            }
        }
    }

    private var organizationSection: some View {
        Section("标签与任务预设") {
            HStack {
                TextField("新标签名称", text: $newTagName)
                Button("添加") {
                    Task { await createTag() }
                }
                .disabled(newTagName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if !tags.isEmpty {
                DisclosureGroup("已有标签 (\(tags.count))") {
                    ForEach(tags) { t in
                        HStack {
                            Text(t.name)
                            Spacer()
                            Button("删除", role: .destructive) { Task { await deleteTag(t.id) } }
                                .font(.caption)
                        }
                    }
                }
            }
            HStack {
                Picker("", selection: $newPresetSubject) {
                    ForEach(StudySubject.allCases) { s in Text(s.displayName).tag(s) }
                }.labelsHidden()
                TextField("新任务预设名称", text: $newPresetName)
                Button("添加") { Task { await createPreset() } }
                    .disabled(newPresetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if !presets.isEmpty {
                DisclosureGroup("已有任务预设 (\(presets.count))") {
                    ForEach(presets) { p in
                        HStack {
                            Text(p.path ?? p.name).font(.caption)
                            Spacer()
                            Button("归档/删", role: .destructive) { Task { await deletePreset(p.id) } }
                                .font(.caption2)
                        }
                    }
                }
            }
        }
    }

    private var securityAndInvitesSection: some View {
        Section("安全加密与邀请码") {
            if let enc = encryption {
                Toggle("服务端 AES-256-GCM 静态加密", isOn: Binding(
                    get: { enc.enabled },
                    set: { newVal in Task { await toggleEncryption(newVal) } }
                ))
                .disabled(!enc.available)
            }
            HStack {
                TextField("邀请码备注", text: $newInviteName)
                Button("生成邀请码") { Task { await createInvite() } }
            }
            ForEach(invites.prefix(8)) { inv in
                HStack {
                    VStack(alignment: .leading) {
                        Text(inv.name ?? "邀请码 #\(inv.id)").font(.subheadline)
                        Text("已用 \(inv.usedCount ?? 0)/\(inv.maxUses) · \(inv.isActive ? "有效" : "已停用")")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if inv.isActive {
                        Button("吊销", role: .destructive) { Task { await revokeInvite(inv.id) } }
                            .font(.caption)
                    }
                }
            }
        }
    }

    private var shortcutsSection: some View {
        Section("iOS 快捷指令 / 自动化令牌") {
            HStack {
                Picker("", selection: $newTokenSubject) {
                    ForEach(StudySubject.allCases) { s in Text(s.displayName).tag(s) }
                }.labelsHidden()
                TextField("快捷指令名称", text: $newTokenName)
                Button("创建") { Task { await createLaunchToken() } }
                    .disabled(newTokenName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            ForEach(launchTokens) { tok in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(tok.name).font(.subheadline.weight(.semibold))
                        Spacer()
                        Text(tok.isPaused ? "已暂停" : (tok.isActive ? "启用" : "已吊销"))
                            .font(.caption2)
                            .foregroundStyle(tok.isActive && !tok.isPaused ? .green : .secondary)
                    }
                    HStack {
                        Button(tok.isPaused ? "恢复" : "暂停") {
                            Task { await launchTokenAction(tok.id, action: tok.isPaused ? "resume" : "pause") }
                        }.font(.caption)
                        Button("轮换启动密钥") {
                            Task { await launchTokenAction(tok.id, action: "regenerate") }
                        }.font(.caption)
                        Button("删除", role: .destructive) {
                            Task { await launchTokenAction(tok.id, action: "delete") }
                        }.font(.caption)
                    }
                }
            }
        }
    }

    private var exportsSection: some View {
        Section("学习数据导出") {
            Button("导出 CSV") { Task { await downloadExport(path: "/api/export/csv/", filename: "learning-sessions.csv") } }
            Button("导出 JSON") { Task { await downloadExport(path: "/api/export/json/", filename: "learning-sessions.json") } }
            Button("导出 Markdown") { Task { await downloadExport(path: "/api/export/markdown/", filename: "learning-sessions.md") } }
        }
    }

    private var runtimeInstanceSection: some View {
        Section("实例运行时配置（超管）") {
            if let vals = runtimeSettings?.values {
                LabeledContent("考试日期", value: vals["exam_date"] ?? "--")
                LabeledContent("倒计时标题", value: vals["countdown_label"] ?? "--")
            }
        }
    }

    // MARK: - Actions

    private func loadAll() async {
        await refreshCacheStats()
        if let devResp = try? await APIClient.shared.request([String: [MobileDeviceSession]].self, path: "/api/mobile/auth/sessions/") {
            deviceSessions = devResp["results"] ?? []
        }
        tags = (try? await APIClient.shared.request([StudyTag].self, path: "/api/study-tags/")) ?? []
        presets = (try? await APIClient.shared.request([TaskPreset].self, path: "/api/task-presets/")) ?? []
        invites = (try? await APIClient.shared.request([InviteCodeItem].self, path: "/api/invite-codes/")) ?? []
        launchTokens = (try? await APIClient.shared.request([LaunchTokenItem].self, path: "/api/launch-tokens/")) ?? []
        encryption = try? await APIClient.shared.request(DataEncryptionResponse.self, path: "/api/settings/data-encryption/")
        runtimeSettings = try? await APIClient.shared.request(RuntimeSettingsResponse.self, path: "/api/settings/runtime/")
    }

    private func refreshCacheStats() async {
        let mediaBytes = await MediaDiskCache.shared.diskUsageBytes()
        let draftBytes = await PencilDraftStore.shared.totalDraftBytes()
        let dbBytes = await SQLiteStore.shared.databaseFileBytes()
        let tempBytes = await LocalCacheManagementView.computeSystemTempAndURLCacheBytes()
        mediaCacheMB = Double(mediaBytes) / (1024 * 1024)
        draftCacheMB = Double(draftBytes) / (1024 * 1024)
        totalLocalCacheBytes = mediaBytes + draftBytes + dbBytes + tempBytes
        cachedQuestionCount = await SQLiteStore.shared.cachedQuestionCount(scopePrefix: APIClient.shared.cacheScopePrefix)
    }

    private func revokeDevice(_ id: Int) async {
        _ = try? await APIClient.shared.requestEmpty(method: "POST", path: "/api/mobile/auth/sessions/\(id)/revoke/")
        deviceSessions.removeAll { $0.id == id }
    }

    private func createTag() async {
        let name = newTagName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        if let created = try? await APIClient.shared.request(StudyTag.self, method: "POST", path: "/api/study-tags/", jsonBody: ["name": name, "color": "blue"]) {
            tags.append(created)
            newTagName = ""
        }
    }

    private func deleteTag(_ id: Int) async {
        _ = try? await APIClient.shared.requestEmpty(method: "DELETE", path: "/api/study-tags/\(id)/")
        tags.removeAll { $0.id == id }
    }

    private func createPreset() async {
        let name = newPresetName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        if let created = try? await APIClient.shared.request(TaskPreset.self, method: "POST", path: "/api/task-presets/", jsonBody: ["name": name, "subject": newPresetSubject.rawValue, "is_home_shortcut": true]) {
            presets.append(created)
            newPresetName = ""
        }
    }

    private func deletePreset(_ id: Int) async {
        _ = try? await APIClient.shared.requestEmpty(method: "DELETE", path: "/api/task-presets/\(id)/")
        presets = (try? await APIClient.shared.request([TaskPreset].self, path: "/api/task-presets/")) ?? presets
    }

    private func toggleEncryption(_ enabled: Bool) async {
        if let updated = try? await APIClient.shared.request(DataEncryptionResponse.self, method: "PUT", path: "/api/settings/data-encryption/", jsonBody: ["enabled": enabled]) {
            encryption = updated
            statusMessage = enabled ? "已开启服务端静态加密" : "已关闭服务端静态加密"
        }
    }

    private func createInvite() async {
        if let inv = try? await APIClient.shared.request(InviteCodeItem.self, method: "POST", path: "/api/invite-codes/", jsonBody: ["name": newInviteName.isEmpty ? "iOS Invite" : newInviteName]) {
            invites.insert(inv, at: 0)
            newInviteName = ""
            if let code = inv.rawCode {
                UIPasteboard.general.string = code
                statusMessage = "已生成并复制邀请码：\(code)"
            }
        }
    }

    private func revokeInvite(_ id: Int) async {
        _ = try? await APIClient.shared.requestEmpty(method: "POST", path: "/api/invite-codes/\(id)/revoke/")
        invites = (try? await APIClient.shared.request([InviteCodeItem].self, path: "/api/invite-codes/")) ?? invites
    }

    private func createLaunchToken() async {
        let name = newTokenName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        if let tok = try? await APIClient.shared.request(LaunchTokenItem.self, method: "POST", path: "/api/launch-tokens/", jsonBody: ["name": name, "subject": newTokenSubject.rawValue]) {
            launchTokens.insert(tok, at: 0)
            newTokenName = ""
            if let url = tok.shortcutStartUrl {
                UIPasteboard.general.string = url
                statusMessage = "已创建快捷指令令牌并复制 POST 启动 URL"
            }
        }
    }

    private func launchTokenAction(_ id: Int, action: String) async {
        if let tok = try? await APIClient.shared.request(LaunchTokenItem.self, method: "POST", path: "/api/launch-tokens/\(id)/\(action)/") {
            if let url = tok.shortcutStartUrl {
                UIPasteboard.general.string = url
                statusMessage = "已轮换并复制新启动 URL"
            }
        }
        launchTokens = (try? await APIClient.shared.request([LaunchTokenItem].self, path: "/api/launch-tokens/")) ?? launchTokens
    }

    private func downloadExport(path: String, filename: String) async {
        if let (data, _) = try? await APIClient.shared.requestRaw(method: "GET", path: path) {
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
            try? data.write(to: tmp, options: .atomic)
            exportedFileURL = tmp
        }
    }
}

public struct ShareLinkSheet: UIViewControllerRepresentable {
    public let activityItems: [Any]
    public init(activityItems: [Any]) { self.activityItems = activityItems }
    public func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }
    public func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

/// Direct UIKit presenter for `UIDocumentPickerViewController` supporting:
/// 1. Folder selection (`forOpeningContentTypes: [.folder]`) with synchronous security-scoped bookmark capture
/// 2. Portable backup export (`forExporting: [url], asCopy: true`) — works 100% on ANY empty iCloud Drive folder even when sideloaded
/// 3. Portable backup import (`forOpeningContentTypes: [.data, .item], asCopy: true`)
@MainActor
public final class NativeFolderPickerPresenter: NSObject, UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
    public static let shared = NativeFolderPickerPresenter()

    private enum Mode {
        case folder(onPick: (URL, Data?) -> Void)
        case exportFile(onExported: (URL) -> Void)
        case importFile(onPick: (URL) -> Void)
    }

    private var activeMode: Mode?
    private var onCancel: (() -> Void)?
    private weak var activePicker: UIDocumentPickerViewController?

    public func presentFolderPicker(
        onPick: @escaping (URL, Data?) -> Void,
        onCancel: @escaping () -> Void = {},
        onError: @escaping (String) -> Void = { _ in }
    ) {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
        picker.allowsMultipleSelection = false
        picker.shouldShowFileExtensions = true
        present(picker: picker, mode: .folder(onPick: onPick), onCancel: onCancel, onError: onError)
    }

    public func presentExportFile(
        url: URL,
        onExported: @escaping (URL) -> Void,
        onCancel: @escaping () -> Void = {},
        onError: @escaping (String) -> Void = { _ in }
    ) {
        let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
        picker.shouldShowFileExtensions = true
        present(picker: picker, mode: .exportFile(onExported: onExported), onCancel: onCancel, onError: onError)
    }

    public func presentImportFile(
        onPick: @escaping (URL) -> Void,
        onCancel: @escaping () -> Void = {},
        onError: @escaping (String) -> Void = { _ in }
    ) {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.data, .item], asCopy: true)
        picker.allowsMultipleSelection = false
        picker.shouldShowFileExtensions = true
        present(picker: picker, mode: .importFile(onPick: onPick), onCancel: onCancel, onError: onError)
    }

    private func present(
        picker: UIDocumentPickerViewController,
        mode: Mode,
        onCancel: @escaping () -> Void,
        onError: @escaping (String) -> Void
    ) {
        guard let presenterVC = Self.topmostViewController() else {
            onError("未能定位当前窗口，请重试")
            return
        }

        if let existing = activePicker, existing.presentingViewController != nil {
            existing.dismiss(animated: false)
        }

        picker.modalPresentationStyle = .formSheet
        picker.delegate = self
        picker.presentationController?.delegate = self

        self.activeMode = mode
        self.onCancel = onCancel
        self.activePicker = picker

        presenterVC.present(picker, animated: true)
    }

    public func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        let mode = activeMode
        let cancelHandler = onCancel
        activeMode = nil
        onCancel = nil
        activePicker = nil

        guard let url = urls.first else {
            if controller.presentingViewController != nil {
                controller.dismiss(animated: true)
            }
            cancelHandler?()
            return
        }

        switch mode {
        case .folder(let onPick):
            let granted = url.startAccessingSecurityScopedResource()
            defer { if granted { url.stopAccessingSecurityScopedResource() } }
            let bookmark = (try? url.bookmarkData(
                options: [],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )) ?? (try? url.bookmarkData(
                options: .minimalBookmark,
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            ))
            if controller.presentingViewController != nil {
                controller.dismiss(animated: true) {
                    onPick(url, bookmark)
                }
            } else {
                onPick(url, bookmark)
            }
        case .exportFile(let onExported):
            if controller.presentingViewController != nil {
                controller.dismiss(animated: true) {
                    onExported(url)
                }
            } else {
                onExported(url)
            }
        case .importFile(let onPick):
            if controller.presentingViewController != nil {
                controller.dismiss(animated: true) {
                    onPick(url)
                }
            } else {
                onPick(url)
            }
        case .none:
            if controller.presentingViewController != nil {
                controller.dismiss(animated: true)
            }
        }
    }

    public func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        let cancelHandler = onCancel
        activeMode = nil
        onCancel = nil
        activePicker = nil
        if controller.presentingViewController != nil {
            controller.dismiss(animated: true) {
                cancelHandler?()
            }
        } else {
            cancelHandler?()
        }
    }

    public func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        let cancelHandler = onCancel
        activeMode = nil
        onCancel = nil
        activePicker = nil
        cancelHandler?()
    }

    private static func topmostViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .sorted { ($0.activationState == .foregroundActive ? 0 : 1) < ($1.activationState == .foregroundActive ? 0 : 1) }

        let keyWindow = scenes
            .flatMap(\.windows)
            .first(where: { $0.isKeyWindow }) ?? scenes.flatMap(\.windows).first

        var top = keyWindow?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }
}
