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
/// - iPadOS (Regular width): Native NavigationSplitView with Workspace Switcher & grouped Apple HIG sidebar
/// - iOS (Compact width): Native TabView with floating Active-Timer pill + hub navigation to every screen
public struct RootShellView: View {
    @Bindable public var sessionStore: AppSessionStore
    @State private var selectedDest: SidebarDestination? = .practice(.drill)
    @State private var compactTab: Int = 0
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
        .tint(sessionStore.accent.color)
        .preferredColorScheme(sessionStore.appearance.colorScheme)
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
                    .onChange(of: sessionStore.activeWorkspace) { _, newWS in
                        switch newWS {
                        case .timer: selectedDest = .timerToday
                        case .drill: selectedDest = .practice(.drill)
                        case .ei: selectedDest = .practice(.ei)
                        }
                    }
                }

                if let active = sessionStore.activeSession {
                    Section {
                        Button {
                            sessionStore.activeWorkspace = .timer
                            selectedDest = .timerToday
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
                    }
                }

                switch sessionStore.activeWorkspace {
                case .timer:
                    Section("Timer 计时与复盘") {
                        Label("今日冲刺", systemImage: "timer").tag(SidebarDestination.timerToday)
                        Label("学习趋势", systemImage: "chart.bar.xaxis").tag(SidebarDestination.timerTrends)
                        Label("学习记录", systemImage: "doc.text").tag(SidebarDestination.timerSessions(nil))
                        Label("问题本", systemImage: "exclamationmark.bubble").tag(SidebarDestination.timerIssues)
                        Label("全局搜索", systemImage: "magnifyingglass").tag(SidebarDestination.timerSearch)
                    }
                    Section("按科目看记录") {
                        ForEach(StudySubject.allCases) { subj in
                            Label(subj.displayName, systemImage: subj.systemImage)
                                .tag(SidebarDestination.timerSessions(subj.rawValue))
                        }
                    }
                case .drill:
                    // Exact Web Drill primary sidebar order: selected-heatmap, insight, progress, special-practice
                    Section("常用入口") {
                        Label("Agent 推送", systemImage: "sparkles.rectangle.stack").tag(SidebarDestination.agentPush(.drill))
                        Label("数学严选热图", systemImage: "square.grid.3x3.fill").tag(SidebarDestination.heatmap(.drill, "selected"))
                        Label("历史与笔记", systemImage: "note.text").tag(SidebarDestination.insight(.drill))
                        Label("进度与趋势", systemImage: "chart.line.uptrend.xyaxis").tag(SidebarDestination.progress(.drill))
                        Label("专练模式", systemImage: "target").tag(SidebarDestination.specialPractice(.drill))
                    }
                    Section("刷题与工具") {
                        Label("题库练习", systemImage: "pencil.and.list.clipboard").tag(SidebarDestination.practice(.drill))
                        Label("错因诊断", systemImage: "stethoscope").tag(SidebarDestination.diagnostics(.drill))
                        Label("专注训练 / 试卷", systemImage: "doc.plaintext").tag(SidebarDestination.papers(.drill))
                        Label("全库热图", systemImage: "square.grid.3x3").tag(SidebarDestination.heatmap(.drill, ""))
                        Label("刷题活跃度", systemImage: "calendar").tag(SidebarDestination.activity(.drill))
                        Label("收藏夹", systemImage: "star").tag(SidebarDestination.favorites(.drill))
                        Label("稍后复习", systemImage: "bookmark").tag(SidebarDestination.reviewLater(.drill))
                        Label("书目手感", systemImage: "flame").tag(SidebarDestination.feel(.drill))
                        Label("勘误中心", systemImage: "wrench.and.screwdriver").tag(SidebarDestination.errata(.drill))
                    }
                case .ei:
                    // Exact Web EI primary sidebar order: core-heatmap, insight, progress, cockpit, special-practice
                    Section("常用入口") {
                        Label("Agent 推送", systemImage: "sparkles.rectangle.stack").tag(SidebarDestination.agentPush(.ei))
                        Label("核心严选热图", systemImage: "square.grid.3x3.fill").tag(SidebarDestination.heatmap(.ei, "core_selected"))
                        Label("历史与笔记", systemImage: "note.text").tag(SidebarDestination.insight(.ei))
                        Label("进度与趋势", systemImage: "chart.line.uptrend.xyaxis").tag(SidebarDestination.progress(.ei))
                        Label("892 考纲驾驶舱", systemImage: "gauge.with.dots.needle.67percent").tag(SidebarDestination.eiCockpit)
                        Label("专练模式", systemImage: "target").tag(SidebarDestination.specialPractice(.ei))
                    }
                    Section("刷题与五科严选") {
                        Label("892 题库练习", systemImage: "cpu").tag(SidebarDestination.practice(.ei))
                        Label("公式闭卷背诵", systemImage: "function").tag(SidebarDestination.eiSignalFormulas)
                        Label("模拟卷与批阅", systemImage: "checkmark.seal").tag(SidebarDestination.papers(.ei))
                        ForEach(EISelectedSubject.allCases) { subj in
                            Label(subj.title, systemImage: "books.vertical").tag(SidebarDestination.eiSelected(subj))
                        }
                        Label("PDF 页码批量录入", systemImage: "doc.badge.plus").tag(SidebarDestination.eiPdfPages)
                    }
                    Section("分析与复习工具") {
                        Label("错因诊断", systemImage: "stethoscope").tag(SidebarDestination.diagnostics(.ei))
                        Label("全库热图", systemImage: "square.grid.3x3").tag(SidebarDestination.heatmap(.ei, ""))
                        Label("刷题活跃度", systemImage: "calendar").tag(SidebarDestination.activity(.ei))
                        Label("收藏夹", systemImage: "star").tag(SidebarDestination.favorites(.ei))
                        Label("稍后复习", systemImage: "bookmark").tag(SidebarDestination.reviewLater(.ei))
                        Label("书目手感", systemImage: "flame").tag(SidebarDestination.feel(.ei))
                        Label("勘误中心", systemImage: "wrench.and.screwdriver").tag(SidebarDestination.errata(.ei))
                    }
                }

                Section("系统") {
                    Label("设置与离线缓存", systemImage: "gearshape").tag(SidebarDestination.settings)
                }
            }
            .navigationTitle("Learning OS")
        } detail: {
            NavigationStack {
                destinationView(selectedDest ?? .practice(.drill))
            }
        }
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
