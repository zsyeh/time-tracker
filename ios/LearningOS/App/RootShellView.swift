import SwiftUI

public enum SidebarDestination: Hashable, Identifiable {
    // Timer
    case timerToday
    case timerTrends
    case timerSessions
    case timerIssues
    case timerSearch

    // Shared Practice (Drill & EI)
    case practice(LearningWorkspace)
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
                        Label("学习记录", systemImage: "doc.text").tag(SidebarDestination.timerSessions)
                        Label("问题本", systemImage: "exclamationmark.bubble").tag(SidebarDestination.timerIssues)
                        Label("全局搜索", systemImage: "magnifyingglass").tag(SidebarDestination.timerSearch)
                    }
                case .drill:
                    Section("数学核心刷题") {
                        Label("题库练习", systemImage: "pencil.and.list.clipboard").tag(SidebarDestination.practice(.drill))
                        Label("专练模式", systemImage: "target").tag(SidebarDestination.specialPractice(.drill))
                        Label("数学严选热图", systemImage: "square.grid.3x3.fill").tag(SidebarDestination.heatmap(.drill, "selected"))
                        Label("专注训练 / 试卷", systemImage: "doc.plaintext").tag(SidebarDestination.papers(.drill))
                    }
                    Section("分析与复习工具") {
                        Label("进度与趋势", systemImage: "chart.line.uptrend.xyaxis").tag(SidebarDestination.progress(.drill))
                        Label("全库热图", systemImage: "square.grid.3x3").tag(SidebarDestination.heatmap(.drill, ""))
                        Label("错因诊断", systemImage: "stethoscope").tag(SidebarDestination.diagnostics(.drill))
                        Label("刷题活跃度", systemImage: "calendar").tag(SidebarDestination.activity(.drill))
                        Label("历史与笔记", systemImage: "note.text").tag(SidebarDestination.insight(.drill))
                        Label("收藏夹", systemImage: "star").tag(SidebarDestination.favorites(.drill))
                        Label("稍后复习", systemImage: "bookmark").tag(SidebarDestination.reviewLater(.drill))
                        Label("书目手感", systemImage: "flame").tag(SidebarDestination.feel(.drill))
                        Label("勘误中心", systemImage: "wrench.and.screwdriver").tag(SidebarDestination.errata(.drill))
                    }
                case .ei:
                    Section("892 专业课核心") {
                        Label("892 题库练习", systemImage: "cpu").tag(SidebarDestination.practice(.ei))
                        Label("专练模式", systemImage: "target").tag(SidebarDestination.specialPractice(.ei))
                        Label("892 考纲驾驶舱", systemImage: "gauge.with.dots.needle.67percent").tag(SidebarDestination.eiCockpit)
                        Label("公式闭卷背诵", systemImage: "function").tag(SidebarDestination.eiSignalFormulas)
                        Label("核心严选热图", systemImage: "square.grid.3x3.fill").tag(SidebarDestination.heatmap(.ei, "core_selected"))
                        Label("模拟卷与批阅", systemImage: "checkmark.seal").tag(SidebarDestination.papers(.ei))
                    }
                    Section("五科严选") {
                        ForEach(EISelectedSubject.allCases) { subj in
                            Label(subj.title, systemImage: "books.vertical").tag(SidebarDestination.eiSelected(subj))
                        }
                        Label("PDF 页码批量录入", systemImage: "doc.badge.plus").tag(SidebarDestination.eiPdfPages)
                    }
                    Section("分析与复习工具") {
                        Label("进度与趋势", systemImage: "chart.line.uptrend.xyaxis").tag(SidebarDestination.progress(.ei))
                        Label("全库热图", systemImage: "square.grid.3x3").tag(SidebarDestination.heatmap(.ei, ""))
                        Label("错因诊断", systemImage: "stethoscope").tag(SidebarDestination.diagnostics(.ei))
                        Label("刷题活跃度", systemImage: "calendar").tag(SidebarDestination.activity(.ei))
                        Label("历史与笔记", systemImage: "note.text").tag(SidebarDestination.insight(.ei))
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
            .tabItem { Label("今日计时", systemImage: "timer") }
            .tag(0)

            NavigationStack {
                WorkspaceHubView(workspace: .drill, sessionStore: sessionStore)
            }
            .tabItem { Label("数学 Drill", systemImage: "function") }
            .tag(1)

            NavigationStack {
                WorkspaceHubView(workspace: .ei, sessionStore: sessionStore)
            }
            .tabItem { Label("892 EI", systemImage: "cpu") }
            .tag(2)

            NavigationStack {
                List {
                    Section("Timer 复盘") {
                        NavigationLink("学习趋势") { TimerTrendsView() }
                        NavigationLink("学习记录") { TimerSessionsView() }
                        NavigationLink("问题本") { TimerIssuesView() }
                        NavigationLink("全局搜索") { TimerGlobalSearchView() }
                    }
                    Section("数据诊断") {
                        NavigationLink("数学错因诊断") { DiagnosticsDashboardView(workspace: .drill, sessionStore: sessionStore) }
                        NavigationLink("892 错因诊断") { DiagnosticsDashboardView(workspace: .ei, sessionStore: sessionStore) }
                    }
                }
                .navigationTitle("趋势与洞察")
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
        case .timerSessions: TimerSessionsView()
        case .timerIssues: TimerIssuesView()
        case .timerSearch: TimerGlobalSearchView()
        case .practice(let ws): PracticeListView(workspace: ws, sessionStore: sessionStore)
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
                NavigationLink { PracticeListView(workspace: workspace, sessionStore: sessionStore) } label: {
                    Label("题库练习", systemImage: "pencil.and.list.clipboard")
                }
                NavigationLink { SpecialPracticeView(workspace: workspace, sessionStore: sessionStore) } label: {
                    Label("专练模式", systemImage: "target")
                }
                NavigationLink {
                    DrillHeatmapView(workspace: workspace, collection: workspace == .ei ? "core_selected" : "selected", sessionStore: sessionStore)
                } label: {
                    Label(workspace == .ei ? "892 核心严选热图" : "数学严选热图", systemImage: "square.grid.3x3.fill")
                }
                NavigationLink { PapersListView(workspace: workspace, sessionStore: sessionStore) } label: {
                    Label("专注训练 / 模拟卷", systemImage: "doc.plaintext")
                }
            }

            if workspace == .ei {
                Section("892 专属模块") {
                    NavigationLink { EICockpitView() } label: { Label("892 考纲驾驶舱", systemImage: "gauge.medium") }
                    NavigationLink { SignalFormulaReviewView(sessionStore: sessionStore) } label: { Label("公式闭卷背诵", systemImage: "function") }
                    ForEach(EISelectedSubject.allCases) { subj in
                        NavigationLink { EISelectedCollectionView(subject: subj, sessionStore: sessionStore) } label: {
                            Label(subj.title, systemImage: "books.vertical")
                        }
                    }
                    NavigationLink { PdfPageStatusView() } label: { Label("PDF 页码批量录入", systemImage: "doc.badge.plus") }
                }
            }

            Section("复习与分析") {
                NavigationLink { PracticeProgressTrendsView(workspace: workspace) } label: { Label("进度与趋势", systemImage: "chart.line.uptrend.xyaxis") }
                NavigationLink { DrillHeatmapView(workspace: workspace, collection: "", sessionStore: sessionStore) } label: { Label("全库热图", systemImage: "square.grid.3x3") }
                NavigationLink { DrillActivityView(workspace: workspace) } label: { Label("刷题活跃度", systemImage: "calendar") }
                NavigationLink { InsightHistoryNotesView(workspace: workspace, sessionStore: sessionStore) } label: { Label("历史与笔记", systemImage: "note.text") }
                NavigationLink { SavedCollectionView(workspace: workspace, kind: "favorite", sessionStore: sessionStore) } label: { Label("收藏夹", systemImage: "star") }
                NavigationLink { SavedCollectionView(workspace: workspace, kind: "review_later", sessionStore: sessionStore) } label: { Label("稍后复习", systemImage: "bookmark") }
                NavigationLink { BookFeelView(workspace: workspace, sessionStore: sessionStore) } label: { Label("书目手感", systemImage: "flame") }
                NavigationLink { ErrataListView(workspace: workspace, sessionStore: sessionStore) } label: { Label("勘误中心", systemImage: "wrench.and.screwdriver") }
            }
        }
        .navigationTitle(workspace == .ei ? "EI 892 专业课" : "Drill 数学")
    }
}
