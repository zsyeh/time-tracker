import SwiftUI

// MARK: - Shanghai Calendar & Formatters

public enum LearningTime {
    public static let shanghai = TimeZone(identifier: "Asia/Shanghai") ?? .current

    public static func formatMinutes(_ minutes: Int) -> String {
        let clamped = max(0, minutes)
        let h = clamped / 60
        let m = clamped % 60
        if h > 0 && m > 0 { return "\(h)h \(m)m" }
        if h > 0 { return "\(h)h" }
        return "\(m)m"
    }

    public static func todayShanghaiISO() -> String {
        let f = DateFormatter()
        f.timeZone = shanghai
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }

    public static func formatTimestamp(_ iso: String?) -> String {
        guard let iso, let date = ISO8601DateParser.parse(iso) else { return iso ?? "--" }
        let f = DateFormatter()
        f.timeZone = shanghai
        f.dateFormat = "MM-dd HH:mm"
        return f.string(from: date)
    }

    public static func formatTimeOnly(_ iso: String?) -> String {
        guard let iso, let date = ISO8601DateParser.parse(iso) else { return "--:--" }
        let f = DateFormatter()
        f.timeZone = shanghai
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }
}

// MARK: - Accent Palette & Appearance

public enum LearningAccent: String, CaseIterable, Identifiable {
    case blue, indigo, purple, pink, red, orange, amber, green, teal, graphite

    public var id: String { rawValue }

    public var color: Color {
        switch self {
        case .blue: return .blue
        case .indigo: return .indigo
        case .purple: return .purple
        case .pink: return .pink
        case .red: return .red
        case .orange: return .orange
        case .amber: return Color(red: 0.90, green: 0.62, blue: 0.05)
        case .green: return .green
        case .teal: return .teal
        case .graphite: return .secondary
        }
    }

    public var label: String {
        switch self {
        case .blue: return "经典蓝"
        case .indigo: return "靛蓝"
        case .purple: return "紫罗兰"
        case .pink: return "洋红"
        case .red: return "朱红"
        case .orange: return "活力橙"
        case .amber: return "琥珀金"
        case .green: return "翡翠绿"
        case .teal: return "青碧"
        case .graphite: return "石墨灰"
        }
    }
}

public enum LearningAppearance: String, CaseIterable, Identifiable {
    case system, light, dark
    public var id: String { rawValue }

    public var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    public var label: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }
}

// MARK: - iOS 26 Liquid Glass / Translucent Surface Helper

public struct AdaptiveGlassCard<Content: View>: View {
    let cornerRadius: CGFloat
    let content: Content

    public init(cornerRadius: CGFloat = 18, @ViewBuilder content: () -> Content) {
        self.cornerRadius = cornerRadius
        self.content = content()
    }

    public var body: some View {
        content
            .padding(16)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
            )
    }
}

// MARK: - Status & Diagnosis Helpers

public struct QuestionStateBadge: View {
    public let state: String
    public let overdue: Bool

    public init(state: String, overdue: Bool = false) {
        self.state = state
        self.overdue = overdue
    }

    public var body: some View {
        let (title, color): (String, Color) = {
            if overdue { return ("逾期复习", .orange) }
            switch state {
            case "mastered", "correct", "done": return ("已掌握", .green)
            case "review": return ("待复习", .red)
            default: return ("未做", .secondary)
            }
        }()

        Text(title)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.14), in: Capsule())
            .foregroundStyle(color)
    }
}

public struct OfflineStatusBanner: View {
    let syncEngine: OfflineSyncEngine

    public init(syncEngine: OfflineSyncEngine = .shared) {
        self.syncEngine = syncEngine
    }

    public var body: some View {
        if !syncEngine.isOnline || syncEngine.pendingCount > 0 || syncEngine.conflictCount > 0 {
            HStack(spacing: 8) {
                Image(systemName: !syncEngine.isOnline ? "wifi.slash" : (syncEngine.conflictCount > 0 ? "exclamationmark.triangle.fill" : "arrow.triangle.2.circlepath"))
                    .foregroundStyle(!syncEngine.isOnline ? .orange : (syncEngine.conflictCount > 0 ? .red : .blue))
                if !syncEngine.isOnline {
                    Text("离线模式 · 已缓存内容可继续学习与手写")
                        .font(.caption.weight(.medium))
                } else if syncEngine.conflictCount > 0 {
                    Text("有 \(syncEngine.conflictCount) 条同步冲突需处理")
                        .font(.caption.weight(.medium))
                } else {
                    Text("待同步 \(syncEngine.pendingCount) 条本地修改")
                        .font(.caption.weight(.medium))
                }
                Spacer()
                if syncEngine.isOnline && syncEngine.pendingCount > 0 {
                    Button("立即同步") {
                        Task { await syncEngine.flushOutbox() }
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial)
        }
    }
}
