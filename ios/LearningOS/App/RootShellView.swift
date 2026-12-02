import SwiftUI

public enum SidebarDestination: Hashable, Identifiable {
    // Timer
    case timerToday
    case timerTrends
    case timerSessions(String?) // optional subject filter
    case timerIssues
    case timerSearch

    // Shared Practice (Drill & EI)
    case practice(LearningWorkspace)
    case agentPush(LearningWorkspace)
    case specialPractice(LearningWorkspace)
    case progress(LearningWorkspace)
    case heatmap(LearningWorkspace, String) // "" | "selected" | "core_selected"
    case activity(LearningWorkspace)
    case diagnostics(LearningWorkspace)
    case papers(LearningWorkspace)
    case favorites(LearningWorkspace)
    case reviewLater(LearningWorkspace)
    case feel(LearningWorkspace)
    case insight(LearningWorkspace)
    case errata(LearningWorkspace)

    // EI-only
    case eiCockpit
    case eiSelected(EISelectedSubject)
    case eiSignalFormulas
    case eiPdfPages

    // Global
    case settings

    public var id: String { String(describing: self) }
}

/// Adaptive Universal Shell:
/// - iPadOS (Regular width): Native balanced NavigationSplitView with Workspace Switcher,
///   grouped Apple HIG sidebar, pointer hover, and decoupled global hardware shortcuts
/// - iOS (Compact width): Native TabView preserving navigation state across size-class transitions
public struct RootShellView: View {
    @Bindable public var sessionStore: AppSessionStore
    @State private var selectedDest: SidebarDestination? = .practice(.drill)
    @State private var compactTab: Int = 1
    @State private var showShortcutSheet: Bool = false
    @State private var showGlobalSearchSheet: Bool = false
    @State private var suppressWorkspaceAutoReset: Bool = false
    @Environment(\.horizontalSizeClass) private var hSizeClass

    public init(sessionStore: AppSessionStore) {
        self.sessionStore = sessionStore
    }

    public var body: some View {
        Group {
            if hSizeClass == .regular {
                iPadSplitShell
            } else {
                iPhoneTabShell
            }
        }
        .background {
            globalKeyboardShortcuts
        }
        .overlay {
            ShortcutCheatSheetHUD(isPresented: $showShortcutSheet)
        }
        .sheet(isPresented: $showGlobalSearchSheet) {
            NavigationStack {
                TimerGlobalSearchView(showCloseButton: true)
            }
        }
        .onChange(of: hSizeClass) { _, newClass in
            if newClass == .compact {
                syncCompactTabFromDestination(selectedDest)
            } else if newClass == .regular {
                syncDestinationFromCompactTab(compactTab)
            }
        }
        .tint(sessionStore.accent.color)
        .preferredColorScheme(sessionStore.appearance.colorScheme)
    }

    // MARK: - Decoupled Global Hardware Keyboard Shortcuts (Work even when sidebar is collapsed)

    private var globalKeyboardShortcuts: some View {
        ZStack {
            Button("Timer 工作区") {
                switchWorkspace(.timer, destination: .timerToday, tab: 0)
            }
            .keyboardShortcut("1", modifiers: .command)

            Button("数学 Drill 工作区") {
                switchWorkspace(.drill, destination: .practice(.drill), tab: 1)
            }
            .keyboardShortcut("2", modifiers: .command)

            Button("892 专业课工作区") {
                switchWorkspace(.ei, destination: .practice(.ei), tab: 2)
            }
            .keyboardShortcut("3", modifiers: .command)

            Button("全局搜索") {
                Haptics.light()
                showGlobalSearchSheet = true
            }
            .keyboardShortcut("k", modifiers: .command)

            Button("设置") {
                Haptics.selection()
                selectedDest = .settings
                compactTab = 4
            }
            .keyboardShortcut(",", modifiers: .command)

            Button("快捷键速查表") {
                Haptics.light()
                withAnimation(.snappy) {
                    showShortcutSheet.toggle()
                }
            }
            .keyboardShortcut("/", modifiers: .command)
        }
        .frame(width: 0, height: 0)
        .opacity(0.001)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func switchWorkspace(_ ws: LearningWorkspace, destination: SidebarDestination, tab: Int) {
        Haptics.selection()
        suppressWorkspaceAutoReset = true
        sessionStore.activeWorkspace = ws
        selectedDest = destination
        compactTab = tab
        Task { @MainActor in
            suppressWorkspaceAutoReset = false
        }
    }

    // MARK: - Size Class State Preservation

    private func syncCompactTabFromDestination(_ dest: SidebarDestination?) {
        switch dest {
        case .timerToday:
            compactTab = 0
        case .timerTrends, .timerSessions, .timerIssues, .timerSearch, .diagnostics:
            compactTab = 3
        case .settings:
            compactTab = 4
        case .practice(let ws), .agentPush(let ws), .specialPractice(let ws), .progress(let ws),
             .heatmap(let ws, _), .activity(let ws), .papers(let ws), .favorites(let ws),
             .reviewLater(let ws), .feel(let ws), .insight(let ws), .errata(let ws):
            compactTab = (ws == .ei) ? 2 : 1
        case .eiCockpit, .eiSelected, .eiSignalFormulas, .eiPdfPages:
            compactTab = 2
        case .none:
            break
        }
    }

    private func syncDestinationFromCompactTab(_ tab: Int) {
        suppressWorkspaceAutoReset = true
        defer {
            Task { @MainActor in suppressWorkspaceAutoReset = false }
        }
        switch tab {
        case 0:
            sessionStore.activeWorkspace = .timer
            if !isTimerDestination(selectedDest) {
                selectedDest = .timerToday
            }
        case 1:
            sessionStore.activeWorkspace = .drill
            if !isDrillDestination(selectedDest) {
                selectedDest = .practice(.drill)
            }
        case 2:
            sessionStore.activeWorkspace = .ei
            if !isEIDestination(selectedDest) {
                selectedDest = .practice(.ei)
            }
        case 3:
            if !isInsightDestination(selectedDest) {
                sessionStore.activeWorkspace = .timer
                selectedDest = .timerTrends
            }
        case 4:
            selectedDest = .settings
        default:
            break
        }
    }

    private func isTimerDestination(_ dest: SidebarDestination?) -> Bool {
        switch dest {
        case .timerToday, .timerTrends, .timerSessions, .timerIssues, .timerSearch:
            return true
        default:
            return false
        }
    }

    private func isDrillDestination(_ dest: SidebarDestination?) -> Bool {
        switch dest {
        case .practice(.drill), .agentPush(.drill), .specialPractice(.drill), .progress(.drill),
             .heatmap(.drill, _), .activity(.drill), .diagnostics(.drill), .papers(.drill),
             .favorites(.drill), .reviewLater(.drill), .feel(.drill), .insight(.drill), .errata(.drill):
            return true
        default:
            return false
        }
    }

    private func isEIDestination(_ dest: SidebarDestination?) -> Bool {
        switch dest {
        case .practice(.ei), .agentPush(.ei), .specialPractice(.ei), .progress(.ei),
             .heatmap(.ei, _), .activity(.ei), .diagnostics(.ei), .papers(.ei),
             .favorites(.ei), .reviewLater(.ei), .feel(.ei), .insight(.ei), .errata(.ei),
             .eiCockpit, .eiSelected, .eiSignalFormulas, .eiPdfPages:
            return true
        default:
            return false
        }
    }

    private func isInsightDestination(_ dest: SidebarDestination?) -> Bool {
        switch dest {
        case .timerTrends, .timerSessions, .timerIssues, .timerSearch, .diagnostics:
            return true
        default:
            return false
        }
    }

    // MARK: - iPadOS NavigationSplitView

    private var iPadSplitShell: some View {
        NavigationSplitView {
            List(selection: $selectedDest) {
                Section {
                    Picker("工作区", selection: $sessionStore.activeWorkspace) {
                        ForEach(LearningWorkspace.allCases) { ws in
                            Text(ws.shortTitle).tag(ws)
                        }
                    }
                    .pickerStyle(.segmented)
                    .ipadHover()
                    .onChange(of: sessionStore.activeWorkspace) { _, newWS in
                        guard !suppressWorkspaceAutoReset else { return }
                        Haptics.selection()
                        switch newWS {
                        case .timer:
                            selectedDest = .timerToday
                            compactTab = 0
                        case .drill:
                            selectedDest = .practice(.drill)
                            compactTab = 1
                        case .ei:
                            selectedDest = .practice(.ei)
                            compactTab = 2
                        }
                    }
                }

                if let active = sessionStore.activeSession {
                    Section {
                        Button {
                            switchWorkspace(.timer, destination: .timerToday, tab: 0)
                        } label: {
                            HStack {
                                Image(systemName: active.isPaused == true ? "pause.circle.fill" : "record.circle.fill")
                                    .foregroundStyle(active.isPaused == true ? .orange : .green)
                                VStack(alignment: .leading) {
                                    Text(active.displayTitle).font(.caption.weight(.semibold)).lineLimit(1)
                                    Text(active.isPaused == true ? "计时已暂停" : "计时进行中").font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .ipadHover()
                    }
                }

                switch sessionStore.activeWorkspace {
                case .timer:
                    Section("Timer 计时与复盘") {
                        sidebarItem("今日冲刺", icon: "timer", dest: .timerToday)
                        sidebarItem("学习趋势", icon: "chart.bar.xaxis", dest: .timerTrends)
                        sidebarItem("学习记录", icon: "doc.text", dest: .timerSessions(nil))
                        sidebarItem("问题本", icon: "exclamationmark.bubble", dest: .timerIssues)
                        sidebarItem("全局搜索", icon: "magnifyingglass", dest: .timerSearch)
                    }
                    Section("按科目看记录") {
                        ForEach(StudySubject.allCases) { subj in
                            sidebarItem(subj.displayName, icon: subj.systemImage, dest: .timerSessions(subj.rawValue))
                        }
                    }
                case .drill:
                    // Exact Web Drill primary sidebar order: selected-heatmap, insight, progress, special-practice
                    Section("常用入口") {
                        sidebarItem("Agent 推送", icon: "sparkles.rectangle.stack", dest: .agentPush(.drill))
                        sidebarItem("数学严选热图", icon: "square.grid.3x3.fill", dest: .heatmap(.drill, "selected"))
                        sidebarItem("历史与笔记", icon: "note.text", dest: .insight(.drill))
                        sidebarItem("进度与趋势", icon: "chart.line.uptrend.xyaxis", dest: .progress(.drill))
                        sidebarItem("专练模式", icon: "target", dest: .specialPractice(.drill))
                    }
                    Section("刷题与工具") {
                        sidebarItem("题库练习", icon: "pencil.and.list.clipboard", dest: .practice(.drill))
                        sidebarItem("错因诊断", icon: "stethoscope", dest: .diagnostics(.drill))
                        sidebarItem("专注训练 / 试卷", icon: "doc.plaintext", dest: .papers(.drill))
                        sidebarItem("全库热图", icon: "square.grid.3x3", dest: .heatmap(.drill, ""))
                        sidebarItem("刷题活跃度", icon: "calendar", dest: .activity(.drill))
                        sidebarItem("收藏夹", icon: "star", dest: .favorites(.drill))
                        sidebarItem("稍后复习", icon: "bookmark", dest: .reviewLater(.drill))
                        sidebarItem("书目手感", icon: "flame", dest: .feel(.drill))
                        sidebarItem("勘误中心", icon: "wrench.and.screwdriver", dest: .errata(.drill))
                    }
                case .ei:
                    // Exact Web EI primary sidebar order: core-heatmap, insight, progress, cockpit, special-practice
                    Section("常用入口") {
                        sidebarItem("Agent 推送", icon: "sparkles.rectangle.stack", dest: .agentPush(.ei))
                        sidebarItem("核心严选热图", icon: "square.grid.3x3.fill", dest: .heatmap(.ei, "core_selected"))
                        sidebarItem("历史与笔记", icon: "note.text", dest: .insight(.ei))
                        sidebarItem("进度与趋势", icon: "chart.line.uptrend.xyaxis", dest: .progress(.ei))
                        sidebarItem("892 考纲驾驶舱", icon: "gauge.with.dots.needle.67percent", dest: .eiCockpit)
                        sidebarItem("专练模式", icon: "target", dest: .specialPractice(.ei))
                    }
                    Section("刷题与五科严选") {
                        sidebarItem("892 题库练习", icon: "cpu", dest: .practice(.ei))
                        sidebarItem("公式闭卷背诵", icon: "function", dest: .eiSignalFormulas)
                        sidebarItem("模拟卷与批阅", icon: "checkmark.seal", dest: .papers(.ei))
                        ForEach(EISelectedSubject.allCases) { subj in
                            sidebarItem(subj.title, icon: "books.vertical", dest: .eiSelected(subj))
                        }
                        sidebarItem("PDF 页码批量录入", icon: "doc.badge.plus", dest: .eiPdfPages)
                    }
                    Section("分析与复习工具") {
                        sidebarItem("错因诊断", icon: "stethoscope", dest: .diagnostics(.ei))
                        sidebarItem("全库热图", icon: "square.grid.3x3", dest: .heatmap(.ei, ""))
                        sidebarItem("刷题活跃度", icon: "calendar", dest: .activity(.ei))
                        sidebarItem("收藏夹", icon: "star", dest: .favorites(.ei))
                        sidebarItem("稍后复习", icon: "bookmark", dest: .reviewLater(.ei))
                        sidebarItem("书目手感", icon: "flame", dest: .feel(.ei))
                        sidebarItem("勘误中心", icon: "wrench.and.screwdriver", dest: .errata(.ei))
                    }
                }

                Section("系统") {
                    sidebarItem("设置与离线缓存", icon: "gearshape", dest: .settings)
                    Button {
                        Haptics.light()
                        withAnimation(.snappy) {
                            showShortcutSheet = true
                        }
                    } label: {
                        HStack {
                            Label("快捷键速查", systemImage: "command")
                            Spacer()
                            Text("⌘/")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .buttonStyle(.plain)
                    .ipadHover()
                }
            }
            .navigationTitle("Learning OS")
        } detail: {
            NavigationStack {
                destinationView(selectedDest ?? .practice(.drill))
            }
        }
        .navigationSplitViewStyle(.balanced)
    }

    private func sidebarItem(_ title: String, icon: String, dest: SidebarDestination) -> some View {
        Label(title, systemImage: icon)
            .ipadHover()
            .tag(dest)
    }

    // MARK: - iPhone Adaptive TabView

    private var iPhoneTabShell: some View {
        TabView(selection: $compactTab) {
            NavigationStack {
                TimerTodayView(sessionStore: sessionStore)
            }
            .tabItem { Label("今日", systemImage: "timer") }
            .tag(0)

            NavigationStack {
                WorkspaceHubView(workspace: .drill, sessionStore: sessionStore)
            }
            .tabItem { Label("数学", systemImage: "function") }
            .tag(1)

            NavigationStack {
                WorkspaceHubView(workspace: .ei, sessionStore: sessionStore)
            }
            .tabItem { Label("892", systemImage: "cpu") }
            .tag(2)

            NavigationStack {
                List {
                    Section("Timer 复盘") {
                        NavigationLink { TimerTrendsView() } label: {
                            HStack(spacing: 12) { IconBadgeView(systemImage: "chart.bar.xaxis", color: .blue); Text("学习趋势") }
                        }
                        NavigationLink { TimerSessionsView() } label: {
                            HStack(spacing: 12) { IconBadgeView(systemImage: "doc.text", color: .teal); Text("学习记录") }
                        }
                        NavigationLink { TimerIssuesView() } label: {
                            HStack(spacing: 12) { IconBadgeView(systemImage: "exclamationmark.bubble", color: .orange); Text("问题本") }
                        }
                        NavigationLink { TimerGlobalSearchView() } label: {
                            HStack(spacing: 12) { IconBadgeView(systemImage: "magnifyingglass", color: .indigo); Text("全局搜索") }
                        }
                    }
                    Section("错因诊断") {
                        NavigationLink { DiagnosticsDashboardView(workspace: .drill, sessionStore: sessionStore) } label: {
                            HStack(spacing: 12) { IconBadgeView(systemImage: "stethoscope", color: .red); Text("数学错因诊断") }
                        }
                        NavigationLink { DiagnosticsDashboardView(workspace: .ei, sessionStore: sessionStore) } label: {
                            HStack(spacing: 12) { IconBadgeView(systemImage: "waveform.path.ecg", color: .purple); Text("892 错因诊断") }
                        }
                    }
                }
                .navigationTitle("洞察与复盘")
            }
            .tabItem { Label("洞察", systemImage: "chart.bar.xaxis") }
            .tag(3)

            NavigationStack {
                SettingsView(sessionStore: sessionStore)
            }
            .tabItem { Label("设置", systemImage: "gearshape") }
            .tag(4)
        }
    }

    @ViewBuilder
    private func destinationView(_ dest: SidebarDestination) -> some View {
        switch dest {
        case .timerToday: TimerTodayView(sessionStore: sessionStore)
        case .timerTrends: TimerTrendsView()
        case .timerSessions(let subj): TimerSessionsView(initialSubject: subj ?? "")
        case .timerIssues: TimerIssuesView()
        case .timerSearch: TimerGlobalSearchView()
        case .practice(let ws): PracticeListView(workspace: ws, sessionStore: sessionStore)
        case .agentPush(let ws): AgentPushView(workspace: ws, sessionStore: sessionStore)
        case .specialPractice(let ws): SpecialPracticeView(workspace: ws, sessionStore: sessionStore)
        case .progress(let ws): PracticeProgressTrendsView(workspace: ws)
        case .heatmap(let ws, let col): DrillHeatmapView(workspace: ws, collection: col, sessionStore: sessionStore)
        case .activity(let ws): DrillActivityView(workspace: ws)
        case .diagnostics(let ws): DiagnosticsDashboardView(workspace: ws, sessionStore: sessionStore)
        case .papers(let ws): PapersListView(workspace: ws, sessionStore: sessionStore)
        case .favorites(let ws): SavedCollectionView(workspace: ws, kind: "favorite", sessionStore: sessionStore)
        case .reviewLater(let ws): SavedCollectionView(workspace: ws, kind: "review_later", sessionStore: sessionStore)
        case .feel(let ws): BookFeelView(workspace: ws, sessionStore: sessionStore)
        case .insight(let ws): InsightHistoryNotesView(workspace: ws, sessionStore: sessionStore)
        case .errata(let ws): ErrataListView(workspace: ws, sessionStore: sessionStore)
        case .eiCockpit: EICockpitView()
        case .eiSelected(let subj): EISelectedCollectionView(subject: subj, sessionStore: sessionStore)
        case .eiSignalFormulas: SignalFormulaReviewView(sessionStore: sessionStore)
        case .eiPdfPages: PdfPageStatusView()
        case .settings: SettingsView(sessionStore: sessionStore)
        }
    }
}

private struct WorkspaceHubView: View {
    let workspace: LearningWorkspace
    @Bindable var sessionStore: AppSessionStore

    var body: some View {
        List {
            Section("高频入口") {
                hubRow("Agent 推送", icon: "sparkles.rectangle.stack", color: .indigo) {
                    AgentPushView(workspace: workspace, sessionStore: sessionStore)
                }
                hubRow("题库练习", icon: "pencil.and.list.clipboard", color: .blue) {
                    PracticeListView(workspace: workspace, sessionStore: sessionStore)
                }
                hubRow("专练模式", icon: "target", color: .red) {
                    SpecialPracticeView(workspace: workspace, sessionStore: sessionStore)
                }
                hubRow(workspace == .ei ? "892 核心严选热图" : "数学严选热图", icon: "square.grid.3x3.fill", color: .green) {
                    DrillHeatmapView(workspace: workspace, collection: workspace == .ei ? "core_selected" : "selected", sessionStore: sessionStore)
                }
                hubRow("专注训练 / 模拟卷", icon: "doc.plaintext", color: .indigo) {
                    PapersListView(workspace: workspace, sessionStore: sessionStore)
                }
            }

            if workspace == .ei {
                Section("892 专属模块") {
                    hubRow("892 考纲驾驶舱", icon: "gauge.medium", color: .purple) { EICockpitView() }
                    hubRow("公式闭卷背诵", icon: "function", color: .teal) { SignalFormulaReviewView(sessionStore: sessionStore) }
                    ForEach(EISelectedSubject.allCases) { subj in
                        hubRow(subj.title, icon: "books.vertical", color: .blue) {
                            EISelectedCollectionView(subject: subj, sessionStore: sessionStore)
                        }
                    }
                    hubRow("PDF 页码批量录入", icon: "doc.badge.plus", color: .orange) { PdfPageStatusView() }
                }
            }

            Section("复习与分析") {
                hubRow("进度与趋势", icon: "chart.line.uptrend.xyaxis", color: .cyan) { PracticeProgressTrendsView(workspace: workspace) }
                hubRow("全库热图", icon: "square.grid.3x3", color: .mint) { DrillHeatmapView(workspace: workspace, collection: "", sessionStore: sessionStore) }
                hubRow("刷题活跃度", icon: "calendar", color: .green) { DrillActivityView(workspace: workspace) }
                hubRow("历史与笔记", icon: "note.text", color: .indigo) { InsightHistoryNotesView(workspace: workspace, sessionStore: sessionStore) }
                hubRow("收藏夹", icon: "star.fill", color: .yellow) { SavedCollectionView(workspace: workspace, kind: "favorite", sessionStore: sessionStore) }
                hubRow("稍后复习", icon: "bookmark.fill", color: .purple) { SavedCollectionView(workspace: workspace, kind: "review_later", sessionStore: sessionStore) }
                hubRow("书目手感", icon: "flame.fill", color: .orange) { BookFeelView(workspace: workspace, sessionStore: sessionStore) }
                hubRow("勘误中心", icon: "wrench.and.screwdriver", color: .gray) { ErrataListView(workspace: workspace, sessionStore: sessionStore) }
            }
        }
        .navigationTitle(workspace == .ei ? "892 专业课" : "数学 Drill")
    }

    private func hubRow<Dest: View>(_ title: String, icon: String, color: Color, @ViewBuilder destination: () -> Dest) -> some View {
        NavigationLink(destination: destination) {
            HStack(spacing: 12) {
                IconBadgeView(systemImage: icon, color: color)
                Text(title).font(.body)
            }
        }
    }
}
