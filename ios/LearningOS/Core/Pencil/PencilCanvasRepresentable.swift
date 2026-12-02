import Observation
import PencilKit
import SwiftUI
import UIKit

// MARK: - Pen Ink Types & Custom Presets

public enum PenInkKind: String, CaseIterable, Codable, Identifiable {
    case pen
    case monoline
    case fountainPen
    case marker
    case pencil

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .pen: return "中性笔"
        case .monoline: return "单线笔"
        case .fountainPen: return "钢笔"
        case .marker: return "荧光"
        case .pencil: return "铅笔"
        }
    }

    public var feelDescription: String {
        switch self {
        case .pen: return "中性笔：硬朗跟手、转折利落，适合日常公式推导"
        case .monoline: return "单线笔：等宽圆头，系统会自动做平滑圆角"
        case .fountainPen: return "钢笔：随压感与倾角产生笔锋粗细变化"
        case .marker: return "荧光笔：半透明高亮标注"
        case .pencil: return "铅笔：模拟石墨颗粒与侧锋阴影"
        }
    }

    public var systemImage: String {
        switch self {
        case .pen: return "pencil.tip"
        case .monoline: return "pencil.and.outline"
        case .fountainPen: return "scribble"
        case .marker: return "highlighter"
        case .pencil: return "pencil"
        }
    }

    public var defaultOpacity: Double {
        self == .marker ? 0.42 : 1.0
    }

    public var widthRange: ClosedRange<Double> {
        switch self {
        case .marker: return 7.5...36.0
        case .pencil: return 2.4...16.0
        default: return 0.8...16.0
        }
    }

    public var quickWidthStops: [Double] {
        switch self {
        case .marker: return [10.0, 16.0, 22.0, 28.0, 34.0]
        case .pencil: return [2.4, 4.0, 6.0, 9.0, 12.0]
        default: return [1.0, 1.8, 2.6, 3.8, 6.0]
        }
    }

    public var pkInkType: PKInkingTool.InkType {
        switch self {
        case .pen: return .pen
        case .monoline: return .monoline
        case .fountainPen:
            if #available(iOS 17.0, *) {
                return .fountainPen
            }
            return .pen
        case .marker: return .marker
        case .pencil: return .pencil
        }
    }
}

public struct CustomPenPreset: Codable, Identifiable, Equatable, Hashable {
    public let id: String
    public var name: String
    public var inkKind: PenInkKind
    public var colorHex: String
    public var width: Double
    public var opacity: Double
    public var adaptsToDarkPaper: Bool
    /// GoodNotes-style pressure sensitivity: 0.0 (flat uniform) ... 0.5 (native PencilKit) ... 1.0 (expressive).
    public var pressureSensitivity: Double
    /// GoodNotes-style stroke stabilization: 0.0 (raw responsive) ... 1.0 (strong corner-preserving smoothing).
    public var strokeStabilization: Double

    enum CodingKeys: String, CodingKey {
        case id, name, inkKind, colorHex, width, opacity, adaptsToDarkPaper, pressureSensitivity, strokeStabilization
    }

    public init(
        id: String = UUID().uuidString,
        name: String,
        inkKind: PenInkKind,
        colorHex: String,
        width: Double,
        opacity: Double? = nil,
        adaptsToDarkPaper: Bool = false,
        pressureSensitivity: Double = 0.50,
        strokeStabilization: Double = 0.0
    ) {
        self.id = id
        self.name = name
        self.inkKind = inkKind
        self.colorHex = CustomPenPreset.normalizeHex(colorHex)
        let range = inkKind.widthRange
        self.width = min(range.upperBound, max(range.lowerBound, width))
        self.opacity = min(1.0, max(0.15, opacity ?? inkKind.defaultOpacity))
        self.adaptsToDarkPaper = adaptsToDarkPaper
        self.pressureSensitivity = min(1.0, max(0.0, pressureSensitivity))
        self.strokeStabilization = min(1.0, max(0.0, strokeStabilization))
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = try c.decode(String.self, forKey: .id)
        let name = try c.decode(String.self, forKey: .name)
        let inkKind = try c.decode(PenInkKind.self, forKey: .inkKind)
        let colorHex = try c.decode(String.self, forKey: .colorHex)
        let width = try c.decode(Double.self, forKey: .width)
        let opacity = try c.decodeIfPresent(Double.self, forKey: .opacity)
        let adapts = try c.decodeIfPresent(Bool.self, forKey: .adaptsToDarkPaper) ?? false
        let pressure = try c.decodeIfPresent(Double.self, forKey: .pressureSensitivity) ?? 0.50
        let stab = try c.decodeIfPresent(Double.self, forKey: .strokeStabilization) ?? 0.0
        self.init(
            id: id,
            name: name,
            inkKind: inkKind,
            colorHex: colorHex,
            width: width,
            opacity: opacity,
            adaptsToDarkPaper: adapts,
            pressureSensitivity: pressure,
            strokeStabilization: stab
        )
    }

    public static let defaultPresets: [CustomPenPreset] = [
        CustomPenPreset(
            id: "preset-black-fine",
            name: "黑细推导",
            inkKind: .pen,
            colorHex: "#111111",
            width: 1.8,
            opacity: 1.0,
            adaptsToDarkPaper: true
        ),
        CustomPenPreset(
            id: "preset-blue-note",
            name: "蓝笔批注",
            inkKind: .pen,
            colorHex: "#007AFF",
            width: 2.4,
            opacity: 1.0,
            adaptsToDarkPaper: false
        ),
        CustomPenPreset(
            id: "preset-red-correction",
            name: "红笔订正",
            inkKind: .pen,
            colorHex: "#FF3B30",
            width: 2.8,
            opacity: 1.0,
            adaptsToDarkPaper: false
        ),
        CustomPenPreset(
            id: "preset-yellow-highlighter",
            name: "荧光笔",
            inkKind: .marker,
            colorHex: "#FACC15",
            width: 20.0,
            opacity: 0.42,
            adaptsToDarkPaper: false
        ),
    ]

    public var uiColor: UIColor {
        CustomPenPreset.uiColor(fromHex: colorHex)
    }

    public var swatchColor: Color {
        if adaptsToDarkPaper {
            return .primary
        }
        return Color(uiColor: uiColor)
    }

    public var formattedWidth: String {
        width >= 10 ? "\(Int(width.rounded()))" : String(format: "%.1f", width)
    }

    public var previewDotDiameter: CGFloat {
        if inkKind == .marker {
            let norm = (width - 6.0) / 30.0
            return CGFloat(5.5 + max(0, min(1, norm)) * 5.5)
        }
        let norm = (width - 0.8) / 15.2
        return CGFloat(3.0 + max(0, min(1, norm)) * 6.5)
    }

    public func makePKTool(isDarkPaper: Bool = false) -> PKTool {
        // Keep canonical dark ink (`#111111`) for `adaptsToDarkPaper` presets instead of writing
        // literal `.white` into `PKStroke` data. `GoodNotesPKCanvasView` explicitly sets
        // `overrideUserInterfaceStyle = isEffectiveDark ? .dark : .light` so PencilKit renders
        // `#111111` cleanly as white on dark paper while light-background PNG exports stay crisp black.
        _ = isDarkPaper
        let baseColor = uiColor
        let finalColor = opacity < 0.99 ? baseColor.withAlphaComponent(CGFloat(opacity)) : baseColor
        let inkType = inkKind.pkInkType
        let validRange = inkType.validWidthRange
        let clampedWidth = min(validRange.upperBound, max(validRange.lowerBound, CGFloat(width)))
        return PKInkingTool(inkType, color: finalColor, width: clampedWidth)
    }

    public static func normalizeHex(_ raw: String) -> String {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
            .uppercased()
        if cleaned.count == 6, UInt32(cleaned, radix: 16) != nil {
            return "#\(cleaned)"
        }
        return "#111111"
    }

    public static func uiColor(fromHex hex: String) -> UIColor {
        let cleaned = normalizeHex(hex).replacingOccurrences(of: "#", with: "")
        var rgb: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&rgb)
        let r = CGFloat((rgb >> 16) & 0xFF) / 255.0
        let g = CGFloat((rgb >> 8) & 0xFF) / 255.0
        let b = CGFloat(rgb & 0xFF) / 255.0
        return UIColor(red: r, green: g, blue: b, alpha: 1.0)
    }

    public static func hexString(from color: Color) -> String {
        let ui = UIColor(color)
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        if ui.getRed(&r, green: &g, blue: &b, alpha: &a) {
            return String(
                format: "#%02X%02X%02X",
                Int((max(0, min(1, r)) * 255).rounded()),
                Int((max(0, min(1, g)) * 255).rounded()),
                Int((max(0, min(1, b)) * 255).rounded())
            )
        }
        return "#111111"
    }
}

public enum DraftExportDestination: String, CaseIterable, Codable, Identifiable {
    case clipboard
    case photoLibrary

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .clipboard: return "复制到剪贴板"
        case .photoLibrary: return "保存到图库"
        }
    }

    public var shortLabel: String {
        switch self {
        case .clipboard: return "复制草稿"
        case .photoLibrary: return "存至图库"
        }
    }

    public var systemImage: String {
        switch self {
        case .clipboard: return "doc.on.clipboard"
        case .photoLibrary: return "photo.badge.arrow.down"
        }
    }
}

public enum ActivePencilTool: Equatable, Hashable, Codable {
    case preset(String)
    case vectorEraser
    case bitmapEraser
    case lasso

    public var isEraser: Bool {
        self == .vectorEraser || self == .bitmapEraser
    }

    public var presetId: String? {
        if case .preset(let id) = self { return id }
        return nil
    }

    public var isInkPreset: Bool {
        presetId != nil
    }
}

public extension Notification.Name {
    static let learningOSPencilPresetsDidChange = Notification.Name("learningos.pencil.presetsDidChange")
}

public enum PencilToolbarDockPosition: String, CaseIterable, Codable, Identifiable, Sendable {
    case bottom
    case top
    case leading
    case trailing

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .bottom: return "停靠底部"
        case .top: return "停靠顶部"
        case .leading: return "停靠左侧"
        case .trailing: return "停靠右侧"
        }
    }

    public var systemImage: String {
        switch self {
        case .bottom: return "dock.arrow.down.rectangle"
        case .top: return "dock.arrow.up.rectangle"
        case .leading: return "sidebar.left"
        case .trailing: return "sidebar.right"
        }
    }

    public var isVertical: Bool {
        self == .leading || self == .trailing
    }
}

/// Non-modal floating inspector panels anchored above `StudyPencilToolbar`.
/// Using an in-view floating card instead of a modal UIKit `.popover` avoids
/// `UIPopoverPresentationController` dimming overlays and responder-chain hijacking
/// over `PKCanvasView`, so Apple Pencil can write immediately after picking pen width.
public enum PencilFloatingPanel: Equatable, Hashable {
    case editPreset(String)
    case addPreset
    case bitmapEraserSize
    case exportOptions
    case shapePicker
    case squeezePalette
}

// MARK: - Persistent Custom Pen Preset Store

public enum PencilPresetStore {
    private static let presetsKey = "learningos.pencil.custom_presets.v1"
    private static let crispPenMigrationKey = "learningos.pencil.migrated_crisp_pen_v1"
    private static let activePresetKey = "learningos.pencil.active_preset_id.v1"
    private static let bitmapEraserWidthKey = "learningos.pencil.bitmap_eraser_width.v1"
    private static let paperStyleKey = "learningos.pencil.paper_style.v1"
    private static let exportDestinationKey = "learningos.pencil.draft_export_destination.v1"
    private static let exportIncludeQuestionKey = "learningos.pencil.draft_export_include_question.v1"
    private static let exportDarkEyeCareKey = "learningos.pencil.draft_export_dark_eyecare.v1"
    private static let zoomLockedKey = "learningos.pencil.zoom_locked.v1"
    private static let scanEyeCareKey = "learningos.pencil.scan_eyecare_mode.v1"
    private static let toolbarDockKey = "learningos.pencil.toolbar_dock.v1"
    private static let toolbarCollapsedKey = "learningos.pencil.toolbar_collapsed.v1"
    private static let lastShapeKindKey = "learningos.pencil.last_shape_kind.v1"

    public static func loadPresets(defaults: UserDefaults = .standard) -> [CustomPenPreset] {
        guard let data = defaults.data(forKey: presetsKey),
              var decoded = try? JSONDecoder().decode([CustomPenPreset].self, from: data),
              !decoded.isEmpty else {
            return CustomPenPreset.defaultPresets
        }
        // One-time migration: switch the legacy untouched default black pen from Apple's
        // soft, corner-rounding `.monoline` (2.2pt) to crisp, responsive `.pen` (1.8pt).
        if !defaults.bool(forKey: crispPenMigrationKey) {
            defaults.set(true, forKey: crispPenMigrationKey)
            if let idx = decoded.firstIndex(where: {
                $0.id == "preset-black-fine"
                    && $0.inkKind == .monoline
                    && $0.name == "黑细推导"
                    && abs($0.width - 2.2) < 0.05
            }) {
                decoded[idx].inkKind = .pen
                decoded[idx].width = 1.8
                savePresets(decoded, defaults: defaults)
            }
        }
        return decoded
    }

    public static func savePresets(_ presets: [CustomPenPreset], defaults: UserDefaults = .standard) {
        guard !presets.isEmpty, let data = try? JSONEncoder().encode(presets) else { return }
        defaults.set(data, forKey: presetsKey)
    }

    public static func loadActivePresetId(defaults: UserDefaults = .standard) -> String? {
        defaults.string(forKey: activePresetKey)
    }

    public static func saveActivePresetId(_ id: String, defaults: UserDefaults = .standard) {
        defaults.set(id, forKey: activePresetKey)
    }

    public static func loadBitmapEraserWidth(defaults: UserDefaults = .standard) -> Double {
        let val = defaults.double(forKey: bitmapEraserWidthKey)
        return val >= 4.0 ? min(48.0, val) : 18.0
    }

    public static func saveBitmapEraserWidth(_ width: Double, defaults: UserDefaults = .standard) {
        defaults.set(min(48.0, max(4.0, width)), forKey: bitmapEraserWidthKey)
    }

    public static func loadPaperStyle(defaults: UserDefaults = .standard) -> ScratchpadPaperStyle {
        if let raw = defaults.string(forKey: paperStyleKey),
           let style = ScratchpadPaperStyle(rawValue: raw) {
            return style
        }
        return .grid
    }

    public static func savePaperStyle(_ style: ScratchpadPaperStyle, defaults: UserDefaults = .standard) {
        defaults.set(style.rawValue, forKey: paperStyleKey)
    }

    public static func loadDraftExportDestination(defaults: UserDefaults = .standard) -> DraftExportDestination {
        if let raw = defaults.string(forKey: exportDestinationKey),
           let dest = DraftExportDestination(rawValue: raw) {
            return dest
        }
        return .clipboard
    }

    public static func saveDraftExportDestination(_ destination: DraftExportDestination, defaults: UserDefaults = .standard) {
        defaults.set(destination.rawValue, forKey: exportDestinationKey)
    }

    public static func loadDraftExportIncludeQuestion(defaults: UserDefaults = .standard) -> Bool {
        if defaults.object(forKey: exportIncludeQuestionKey) == nil {
            return true
        }
        return defaults.bool(forKey: exportIncludeQuestionKey)
    }

    public static func saveDraftExportIncludeQuestion(_ include: Bool, defaults: UserDefaults = .standard) {
        defaults.set(include, forKey: exportIncludeQuestionKey)
    }

    public static func loadZoomLocked(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: zoomLockedKey)
    }

    public static func saveZoomLocked(_ locked: Bool, defaults: UserDefaults = .standard) {
        defaults.set(locked, forKey: zoomLockedKey)
    }

    public static func loadScanEyeCareMode(defaults: UserDefaults = .standard) -> ScanEyeCareMode {
        if let raw = defaults.string(forKey: scanEyeCareKey),
           let mode = ScanEyeCareMode(rawValue: raw) {
            return mode
        }
        return .autoDark
    }

    public static func saveScanEyeCareMode(_ mode: ScanEyeCareMode, defaults: UserDefaults = .standard) {
        defaults.set(mode.rawValue, forKey: scanEyeCareKey)
    }

    public static func loadDraftExportDarkEyeCare(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: exportDarkEyeCareKey)
    }

    public static func saveDraftExportDarkEyeCare(_ dark: Bool, defaults: UserDefaults = .standard) {
        defaults.set(dark, forKey: exportDarkEyeCareKey)
    }

    public static func loadToolbarDock(defaults: UserDefaults = .standard) -> PencilToolbarDockPosition {
        if let raw = defaults.string(forKey: toolbarDockKey),
           let dock = PencilToolbarDockPosition(rawValue: raw) {
            return dock
        }
        return .bottom
    }

    public static func saveToolbarDock(_ dock: PencilToolbarDockPosition, defaults: UserDefaults = .standard) {
        defaults.set(dock.rawValue, forKey: toolbarDockKey)
    }

    public static func loadToolbarCollapsed(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: toolbarCollapsedKey)
    }

    public static func saveToolbarCollapsed(_ collapsed: Bool, defaults: UserDefaults = .standard) {
        defaults.set(collapsed, forKey: toolbarCollapsedKey)
    }

    public static func loadLastShapeKind(defaults: UserDefaults = .standard) -> ShapeToolKind {
        if let raw = defaults.string(forKey: lastShapeKindKey),
           let kind = ShapeToolKind(rawValue: raw) {
            return kind
        }
        return .autoDetect
    }

    public static func saveLastShapeKind(_ kind: ShapeToolKind, defaults: UserDefaults = .standard) {
        defaults.set(kind.rawValue, forKey: lastShapeKindKey)
    }
}

// MARK: - Unified Pencil Tool Controller

private final class NotificationObserverBox: @unchecked Sendable {
    private let token: NSObjectProtocol

    init(token: NSObjectProtocol) {
        self.token = token
    }

    deinit {
        NotificationCenter.default.removeObserver(token)
    }
}

@MainActor
@Observable
public final class PencilToolController {
    public var presets: [CustomPenPreset]
    public var activeTool: ActivePencilTool
    public var lastInkPresetId: String
    public var lastEraserTool: ActivePencilTool = .vectorEraser
    public var previousTool: ActivePencilTool = .vectorEraser
    public var bitmapEraserWidth: Double
    public var allowFingerDrawing: Bool = false {
        didSet {
            if oldValue != allowFingerDrawing {
                notifyCanvasListeners()
            }
        }
    }
    public var isZoomLocked: Bool
    public var showSystemToolPicker: Bool = false
    public var showOverlayInk: Bool = true {
        didSet {
            if oldValue != showOverlayInk {
                notifyCanvasListeners()
            }
        }
    }
    public var paperStyle: ScratchpadPaperStyle
    public var draftExportDestination: DraftExportDestination
    public var draftExportIncludeQuestion: Bool
    public var draftExportDarkEyeCare: Bool
    public var scanEyeCareMode: ScanEyeCareMode
    public var toolbarDock: PencilToolbarDockPosition
    public var isToolbarCollapsed: Bool {
        didSet {
            if oldValue != isToolbarCollapsed {
                PencilPresetStore.saveToolbarCollapsed(isToolbarCollapsed, defaults: defaults)
            }
        }
    }
    /// Alias for `toolbarDock` for ergonomic cross-module access.
    public var toolbarDockPosition: PencilToolbarDockPosition {
        get { toolbarDock }
        set { setToolbarDock(newValue) }
    }
    /// When non-nil, Apple Pencil draws deterministic or instant-snap vector shapes inheriting the active pen's color & width.
    public var activeShapeMode: ShapeToolKind? = nil {
        didSet {
            if oldValue != activeShapeMode {
                toolRevision += 1
                notifyCanvasListeners()
            }
        }
    }
    public var lastShapeKind: ShapeToolKind
    public var activeCanvasID: String = "overlay" {
        didSet {
            if oldValue != activeCanvasID, let state = undoStateByCanvasID[activeCanvasID] {
                if activeCanUndo != state.canUndo { activeCanUndo = state.canUndo }
                if activeCanRedo != state.canRedo { activeCanRedo = state.canRedo }
            }
        }
    }
    public var activeCanUndo: Bool = false
    public var activeCanRedo: Bool = false
    public private(set) var hasReportedUndoState: Bool = false
    public var toolRevision: Int = 0
    public var toolSwitchFeedback: String? = nil
    public var activeFloatingPanel: PencilFloatingPanel? = nil

    private let defaults: UserDefaults
    private var lastDoubleTapTimestamp: CFAbsoluteTime = 0
    private var lastSqueezeTimestamp: CFAbsoluteTime = 0
    private var feedbackDismissTask: Task<Void, Never>?
    @ObservationIgnored
    private var presetsNotificationBox: NotificationObserverBox?
    @ObservationIgnored
    private var undoStateByCanvasID: [String: (canUndo: Bool, canRedo: Bool)] = [:]
    @ObservationIgnored
    private var canvasSyncListeners: [UUID: @MainActor () -> Void] = [:]
    @ObservationIgnored
    private var canvasReactivationListeners: [UUID: @MainActor () -> Void] = [:]

    @discardableResult
    public func addCanvasSyncListener(_ listener: @escaping @MainActor () -> Void) -> UUID {
        let token = UUID()
        canvasSyncListeners[token] = listener
        return token
    }

    public func removeCanvasSyncListener(_ token: UUID) {
        canvasSyncListeners.removeValue(forKey: token)
    }

    @discardableResult
    public func addCanvasReactivationListener(_ listener: @escaping @MainActor () -> Void) -> UUID {
        let token = UUID()
        canvasReactivationListeners[token] = listener
        return token
    }

    public func removeCanvasReactivationListener(_ token: UUID) {
        canvasReactivationListeners.removeValue(forKey: token)
    }

    public func notifyCanvasListeners() {
        for listener in canvasSyncListeners.values {
            listener()
        }
    }

    /// Re-activates mounted canvases immediately when a tool/width panel closes so Apple Pencil drawing,
    /// eraser switching, and finger scrolling resume cleanly without interrupting an in-flight stroke.
    public func reactivateCanvasesAfterPopover() {
        for listener in canvasReactivationListeners.values {
            listener()
        }
    }

    public func toggleFloatingPanel(_ panel: PencilFloatingPanel) {
        if activeFloatingPanel == panel {
            dismissFloatingPanel(reactivateCanvas: true)
        } else {
            activeFloatingPanel = panel
        }
    }

    public func openFloatingPanel(_ panel: PencilFloatingPanel) {
        activeFloatingPanel = panel
    }

    public func dismissFloatingPanel(reactivateCanvas: Bool = true) {
        guard activeFloatingPanel != nil else { return }
        activeFloatingPanel = nil
        if reactivateCanvas {
            reactivateCanvasesAfterPopover()
        }
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let loaded = PencilPresetStore.loadPresets(defaults: defaults)
        self.presets = loaded
        let savedActiveId = PencilPresetStore.loadActivePresetId(defaults: defaults)
        let resolvedId = (savedActiveId.flatMap { id in loaded.contains(where: { $0.id == id }) ? id : nil })
            ?? loaded.first?.id
            ?? CustomPenPreset.defaultPresets[0].id
        self.activeTool = .preset(resolvedId)
        self.lastInkPresetId = resolvedId
        self.bitmapEraserWidth = PencilPresetStore.loadBitmapEraserWidth(defaults: defaults)
        self.paperStyle = PencilPresetStore.loadPaperStyle(defaults: defaults)
        self.draftExportDestination = PencilPresetStore.loadDraftExportDestination(defaults: defaults)
        self.draftExportIncludeQuestion = PencilPresetStore.loadDraftExportIncludeQuestion(defaults: defaults)
        self.draftExportDarkEyeCare = PencilPresetStore.loadDraftExportDarkEyeCare(defaults: defaults)
        self.scanEyeCareMode = PencilPresetStore.loadScanEyeCareMode(defaults: defaults)
        self.toolbarDock = PencilPresetStore.loadToolbarDock(defaults: defaults)
        self.isToolbarCollapsed = PencilPresetStore.loadToolbarCollapsed(defaults: defaults)
        self.lastShapeKind = PencilPresetStore.loadLastShapeKind(defaults: defaults)
        self.isZoomLocked = PencilPresetStore.loadZoomLocked(defaults: defaults)

        if defaults === UserDefaults.standard {
            let token = NotificationCenter.default.addObserver(
                forName: .learningOSPencilPresetsDidChange,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.reloadPresetsFromStore()
                }
            }
            self.presetsNotificationBox = NotificationObserverBox(token: token)
        }
    }

    public func reloadPresetsFromStore() {
        let reloaded = PencilPresetStore.loadPresets(defaults: defaults)
        guard !reloaded.isEmpty else { return }
        presets = reloaded
        if !reloaded.contains(where: { $0.id == lastInkPresetId }), let firstId = reloaded.first?.id {
            lastInkPresetId = firstId
        }
        if case .preset(let activeId) = activeTool, !reloaded.contains(where: { $0.id == activeId }), let firstId = reloaded.first?.id {
            activeTool = .preset(firstId)
        }
        toolRevision += 1
        notifyCanvasListeners()
    }

    public func updateUndoState(canvasID: String, canUndo: Bool, canRedo: Bool) {
        undoStateByCanvasID[canvasID] = (canUndo: canUndo, canRedo: canRedo)
        hasReportedUndoState = true
        if canvasID == activeCanvasID || activeCanvasID.isEmpty || undoStateByCanvasID.count == 1 {
            if activeCanUndo != canUndo { activeCanUndo = canUndo }
            if activeCanRedo != canRedo { activeCanRedo = canRedo }
        }
    }

    /// Returns the active ink color and canonical width for live hover rings and geometric shape synthesis.
    public func currentInkVisualStyle(isEffectiveDark: Bool) -> (color: UIColor, width: CGFloat, inkType: PKInkingTool.InkType, opacity: CGFloat) {
        let preset = activePreset
            ?? presets.first(where: { $0.id == lastInkPresetId })
            ?? presets.first
            ?? CustomPenPreset.defaultPresets[0]
        let baseColor: UIColor = (preset.adaptsToDarkPaper && isEffectiveDark) ? .white : preset.uiColor
        let validRange = preset.inkKind.pkInkType.validWidthRange
        let clampedWidth = min(validRange.upperBound, max(validRange.lowerBound, CGFloat(preset.width)))
        return (baseColor, clampedWidth, preset.inkKind.pkInkType, CGFloat(preset.opacity))
    }

    public func currentShapePKInk() -> (ink: PKInk, width: CGFloat, opacity: CGFloat) {
        let preset = activePreset
            ?? presets.first(where: { $0.id == lastInkPresetId })
            ?? presets.first
            ?? CustomPenPreset.defaultPresets[0]
        let inkType = preset.inkKind.pkInkType
        let validRange = inkType.validWidthRange
        let clampedWidth = min(validRange.upperBound, max(validRange.lowerBound, CGFloat(preset.width)))
        let finalColor = preset.opacity < 0.99 ? preset.uiColor.withAlphaComponent(CGFloat(preset.opacity)) : preset.uiColor
        return (PKInk(inkType, color: finalColor), clampedWidth, CGFloat(preset.opacity))
    }

    public var activePreset: CustomPenPreset? {
        guard case .preset(let id) = activeTool else { return nil }
        return presets.first(where: { $0.id == id }) ?? presets.first
    }

    public var activeToolTitle: String {
        switch activeTool {
        case .preset(let id):
            return presets.first(where: { $0.id == id })?.name ?? "画笔"
        case .vectorEraser:
            return "整笔橡皮"
        case .bitmapEraser:
            return "像素橡皮"
        case .lasso:
            return "套索"
        }
    }

    public func currentPKTool(isDarkPaper: Bool = false) -> PKTool {
        switch activeTool {
        case .preset(let id):
            let preset = presets.first(where: { $0.id == id }) ?? presets.first ?? CustomPenPreset.defaultPresets[0]
            return preset.makePKTool(isDarkPaper: isDarkPaper)
        case .vectorEraser:
            return PKEraserTool(.vector)
        case .bitmapEraser:
            if #available(iOS 16.4, *) {
                return PKEraserTool(.bitmap, width: CGFloat(bitmapEraserWidth))
            }
            return PKEraserTool(.bitmap)
        case .lasso:
            return PKLassoTool()
        }
    }

    public func selectPreset(id: String) {
        guard presets.contains(where: { $0.id == id }) else { return }
        selectTool(.preset(id))
    }

    public func selectTool(_ tool: ActivePencilTool) {
        if tool != activeTool {
            previousTool = activeTool
        }
        switch tool {
        case .preset(let id):
            lastInkPresetId = id
            PencilPresetStore.saveActivePresetId(id, defaults: defaults)
        case .vectorEraser, .bitmapEraser:
            lastEraserTool = tool
            activeShapeMode = nil
        case .lasso:
            activeShapeMode = nil
        }
        activeFloatingPanel = nil
        showSystemToolPicker = false
        activeTool = tool
        toolRevision += 1
        notifyCanvasListeners()
    }

    public func selectPresetByIndex(_ index: Int) {
        guard presets.indices.contains(index) else { return }
        activeShapeMode = nil
        selectPreset(id: presets[index].id)
        emitToolSwitchFeedback("画笔：\(presets[index].name)")
    }

    public func toggleShapeMode() {
        if activeShapeMode != nil {
            activeShapeMode = nil
            emitToolSwitchFeedback("已切回自由手写")
        } else {
            if !activeTool.isInkPreset {
                selectTool(.preset(resolvedLastInkPresetId()))
            }
            activeShapeMode = lastShapeKind
            emitToolSwitchFeedback("图形模式：\(lastShapeKind.title)")
        }
    }

    public func selectShapeKind(_ kind: ShapeToolKind) {
        lastShapeKind = kind
        PencilPresetStore.saveLastShapeKind(kind, defaults: defaults)
        if !activeTool.isInkPreset {
            selectTool(.preset(resolvedLastInkPresetId()))
        }
        activeShapeMode = kind
        emitToolSwitchFeedback("图形工具：\(kind.title)")
    }

    public func selectShapeMode(_ kind: ShapeToolKind?) {
        if let kind {
            selectShapeKind(kind)
        } else if activeShapeMode != nil {
            activeShapeMode = nil
            emitToolSwitchFeedback("已切回自由手写")
        }
    }

    public func setScanEyeCareMode(_ mode: ScanEyeCareMode) {
        guard scanEyeCareMode != mode else { return }
        scanEyeCareMode = mode
        PencilPresetStore.saveScanEyeCareMode(mode, defaults: defaults)
        toolRevision += 1
        notifyCanvasListeners()
        emitToolSwitchFeedback("题图显示：\(mode.title)")
    }

    public func cycleScanEyeCareMode() {
        let all = ScanEyeCareMode.allCases
        let idx = all.firstIndex(of: scanEyeCareMode) ?? 0
        setScanEyeCareMode(all[(idx + 1) % all.count])
    }

    public func setDraftExportDarkEyeCare(_ dark: Bool) {
        draftExportDarkEyeCare = dark
        PencilPresetStore.saveDraftExportDarkEyeCare(dark, defaults: defaults)
    }

    public func setToolbarDock(_ dock: PencilToolbarDockPosition) {
        toolbarDock = dock
        PencilPresetStore.saveToolbarDock(dock, defaults: defaults)
        emitToolSwitchFeedback(dock.title)
    }

    public func setToolbarDockPosition(_ dock: PencilToolbarDockPosition) {
        setToolbarDock(dock)
    }

    public func setToolbarCollapsed(_ collapsed: Bool) {
        if collapsed {
            dismissFloatingPanel(reactivateCanvas: true)
        }
        isToolbarCollapsed = collapsed
    }

    public func toggleToolbarCollapsed() {
        setToolbarCollapsed(!isToolbarCollapsed)
    }

    public func emitShapeFeedback(_ message: String) {
        emitToolSwitchFeedback(message)
    }

    public func updatePreset(_ updated: CustomPenPreset, persist: Bool = true) {
        guard let idx = presets.firstIndex(where: { $0.id == updated.id }) else { return }
        let didChange = presets[idx] != updated
        if didChange {
            presets[idx] = updated
        }
        if persist {
            PencilPresetStore.savePresets(presets, defaults: defaults)
        }
        if activeTool == .preset(updated.id) && (didChange || showSystemToolPicker) {
            showSystemToolPicker = false
            toolRevision += 1
            notifyCanvasListeners()
        }
    }

    public func persistPresets() {
        PencilPresetStore.savePresets(presets, defaults: defaults)
    }

    @discardableResult
    public func addPreset(_ preset: CustomPenPreset) -> CustomPenPreset {
        presets.append(preset)
        PencilPresetStore.savePresets(presets, defaults: defaults)
        selectPreset(id: preset.id)
        emitToolSwitchFeedback("已保存预设：\(preset.name)")
        return preset
    }

    public func deletePreset(id: String) {
        guard presets.count > 1 else { return }
        presets.removeAll { $0.id == id }
        PencilPresetStore.savePresets(presets, defaults: defaults)
        if lastInkPresetId == id, let first = presets.first {
            lastInkPresetId = first.id
        }
        if activeTool == .preset(id), let first = presets.first {
            selectPreset(id: first.id)
        } else {
            toolRevision += 1
            notifyCanvasListeners()
        }
    }

    public func resetDefaultPresets() {
        let defaultsConfig = CanvasFeelSettingsStore.shared.config
        presets = CustomPenPreset.defaultPresets.map { base in
            var copy = base
            copy.pressureSensitivity = defaultsConfig.defaultPressureSensitivity
            copy.strokeStabilization = defaultsConfig.defaultStrokeStabilization
            return copy
        }
        PencilPresetStore.savePresets(presets, defaults: defaults)
        if let first = presets.first {
            selectPreset(id: first.id)
        }
        emitToolSwitchFeedback("已恢复默认笔刷预设")
    }

    public func setBitmapEraserWidth(_ width: Double) {
        let clamped = min(48.0, max(4.0, width))
        bitmapEraserWidth = clamped
        PencilPresetStore.saveBitmapEraserWidth(clamped, defaults: defaults)
        if activeTool == .bitmapEraser {
            toolRevision += 1
            notifyCanvasListeners()
        }
    }

    public func setPaperStyle(_ style: ScratchpadPaperStyle) {
        paperStyle = style
        PencilPresetStore.savePaperStyle(style, defaults: defaults)
        emitToolSwitchFeedback("背景纸：\(style.title)")
    }

    public func setDraftExportDestination(_ destination: DraftExportDestination) {
        draftExportDestination = destination
        PencilPresetStore.saveDraftExportDestination(destination, defaults: defaults)
        emitToolSwitchFeedback("草稿导出：\(destination.title)")
    }

    public func setDraftExportIncludeQuestion(_ include: Bool) {
        draftExportIncludeQuestion = include
        PencilPresetStore.saveDraftExportIncludeQuestion(include, defaults: defaults)
    }

    public func setZoomLocked(_ locked: Bool) {
        guard isZoomLocked != locked else { return }
        isZoomLocked = locked
        PencilPresetStore.saveZoomLocked(locked, defaults: defaults)
        notifyCanvasListeners()
        emitToolSwitchFeedback(locked ? "已锁定画布缩放（防误触）" : "已解锁画布缩放")
    }

    public func toggleZoomLocked() {
        setZoomLocked(!isZoomLocked)
    }

    /// Invoked by the single workspace-level UIPencilInteraction (Apple Pencil 2 / Pro Double-Tap).
    /// Includes a 180ms timestamp guard so legacy + modern UIKit delegate hooks can never double-toggle.
    public func handlePencilDoubleTap(
        actionOverride: UIPencilPreferredAction? = nil,
        bypassDebounce: Bool = false
    ) {
        let now = CFAbsoluteTimeGetCurrent()
        if !bypassDebounce && (now - lastDoubleTapTimestamp) < 0.18 {
            return
        }
        lastDoubleTapTimestamp = now

        let action = actionOverride ?? UIPencilInteraction.preferredTapAction
        switch action {
        case .ignore, .runSystemShortcut:
            return
        case .switchEraser:
            toggleEraser()
        case .switchPrevious:
            let fallback: ActivePencilTool = activeTool.isEraser ? .preset(resolvedLastInkPresetId()) : lastEraserTool
            let target = (previousTool != activeTool) ? previousTool : fallback
            selectTool(target)
            emitToolSwitchFeedback("已切换：\(activeToolTitle)")
        case .showColorPalette, .showInkAttributes:
            toggleSystemToolPicker()
        case .showContextualPalette:
            toggleFloatingPanel(.squeezePalette)
        @unknown default:
            toggleEraser()
        }
    }

    private func resolvedLastInkPresetId() -> String {
        if presets.contains(where: { $0.id == lastInkPresetId }) {
            return lastInkPresetId
        }
        return presets.first?.id ?? CustomPenPreset.defaultPresets[0].id
    }

    private func toggleEraser() {
        let target: ActivePencilTool
        if activeTool.isEraser {
            target = previousTool.isEraser ? .preset(resolvedLastInkPresetId()) : previousTool
        } else {
            target = lastEraserTool
        }
        selectTool(target)
        emitToolSwitchFeedback("已切换：\(activeToolTitle)")
    }

    /// Toggles the native iOS PKToolPicker cleanly without fighting custom tool revisions.
    public func toggleSystemToolPicker() {
        activeFloatingPanel = nil
        showSystemToolPicker.toggle()
        if !showSystemToolPicker {
            toolRevision += 1
        }
        notifyCanvasListeners()
        emitToolSwitchFeedback(showSystemToolPicker ? "已打开系统工具板" : "已关闭系统工具板")
    }

    /// Invoked by Apple Pencil Pro Squeeze gesture, honoring system `UIPencilInteraction.preferredSqueezeAction`.
    public func handlePencilProSqueeze(
        actionOverride: UIPencilPreferredAction? = nil,
        bypassDebounce: Bool = false
    ) {
        let now = CFAbsoluteTimeGetCurrent()
        if !bypassDebounce && (now - lastSqueezeTimestamp) < 0.18 {
            return
        }
        lastSqueezeTimestamp = now

        let action: UIPencilPreferredAction
        if let override = actionOverride {
            action = override
        } else if #available(iOS 17.5, *) {
            action = UIPencilInteraction.preferredSqueezeAction
        } else {
            action = .showColorPalette
        }

        switch action {
        case .ignore, .runSystemShortcut:
            return
        case .switchEraser:
            toggleEraser()
        case .switchPrevious:
            let fallback: ActivePencilTool = activeTool.isEraser ? .preset(resolvedLastInkPresetId()) : lastEraserTool
            let target = (previousTool != activeTool) ? previousTool : fallback
            selectTool(target)
            emitToolSwitchFeedback("已切换：\(activeToolTitle)")
        case .showContextualPalette, .showColorPalette, .showInkAttributes:
            toggleFloatingPanel(.squeezePalette)
        @unknown default:
            toggleFloatingPanel(.squeezePalette)
        }
    }

    private func emitToolSwitchFeedback(_ message: String) {
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.impactOccurred()
        toolSwitchFeedback = message
        feedbackDismissTask?.cancel()
        feedbackDismissTask = Task {
            try? await Task.sleep(for: .milliseconds(1100))
            guard !Task.isCancelled else { return }
            if toolSwitchFeedback == message {
                toolSwitchFeedback = nil
            }
        }
    }
}

// MARK: - Single Workspace-Wide UIPencilInteraction Bridge

/// Mounts a single workspace-level `UIPencilInteraction` so Apple Pencil 2 Double-Tap and
/// Apple Pencil Pro Squeeze work reliably across both left question canvas and right scratchpad
/// without duplicate sibling interactions cancelling each other out.
public struct PencilHardwareInteractionBridge: UIViewRepresentable {
    public let controller: PencilToolController

    public init(controller: PencilToolController) {
        self.controller = controller
    }

    public func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.backgroundColor = .clear
        view.isOpaque = false
        view.isUserInteractionEnabled = true

        let interaction = UIPencilInteraction()
        interaction.delegate = context.coordinator
        interaction.isEnabled = true
        view.addInteraction(interaction)
        context.coordinator.interaction = interaction
        return view
    }

    public func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.controller = controller
        context.coordinator.interaction?.isEnabled = true
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller)
    }

    public final class Coordinator: NSObject, UIPencilInteractionDelegate {
        var controller: PencilToolController
        weak var interaction: UIPencilInteraction?

        init(controller: PencilToolController) {
            self.controller = controller
        }

        @available(iOS 17.5, *)
        public func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
            Task { @MainActor in
                controller.handlePencilDoubleTap()
            }
        }

        public func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
            Task { @MainActor in
                controller.handlePencilDoubleTap()
            }
        }

        @available(iOS 17.5, *)
        public func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
            guard squeeze.phase == .ended else { return }
            Task { @MainActor in
                controller.handlePencilProSqueeze()
            }
        }
    }
}

public extension View {
    /// Installs a single workspace-wide Apple Pencil double-tap & squeeze listener.
    func pencilHardwareInteraction(controller: PencilToolController) -> some View {
        self.background(PencilHardwareInteractionBridge(controller: controller))
    }
}

// MARK: - Single Window-Safe Native PKToolPicker Manager

/// Coordinates ONE shared system `PKToolPicker` across the entire app so normal workspace,
/// fullscreen reader, and scratchpad canvases never fight over first-responder ownership.
/// Guarantees 0ms pen/color switching via `PKToolPickerObserver`.
@MainActor
public final class PencilToolPickerManager: NSObject, PKToolPickerObserver {
    public static let shared = PencilToolPickerManager()

    private lazy var picker = PKToolPicker()
    private weak var activeCanvas: PKCanvasView?
    private weak var activeController: PencilToolController?
    private var hasUserSelectedSystemTool: Bool = false
    private var isTransitioning: Bool = false
    private var transitionResetTask: Task<Void, Never>?

    private override init() {
        super.init()
    }

    public func attach(canvas: PKCanvasView, controller: PencilToolController) {
        if let prev = activeCanvas, prev !== canvas {
            picker.setVisible(false, forFirstResponder: prev)
            picker.removeObserver(prev)
        }
        activeCanvas = canvas
        activeController = controller

        // Avoid transient visibility callbacks while presenting the floating palette
        isTransitioning = true
        transitionResetTask?.cancel()
        transitionResetTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            self?.isTransitioning = false
        }

        picker.addObserver(self)
        picker.addObserver(canvas)

        if hasUserSelectedSystemTool {
            canvas.tool = picker.selectedTool
        } else {
            picker.selectedTool = canvas.tool
        }

        // Present asynchronously after SwiftUI button touch-up finishes so SwiftUI never steals first responder
        DispatchQueue.main.async { [weak self, weak canvas] in
            guard let self, let canvas, self.activeCanvas === canvas, canvas.window != nil else { return }
            self.picker.setVisible(true, forFirstResponder: canvas)
            _ = canvas.becomeFirstResponder()
            if let gnCanvas = canvas as? GoodNotesPKCanvasView {
                gnCanvas.applyTool(self.picker.selectedTool)
            } else if !GoodNotesPKCanvasView.toolsAreEquivalent(canvas.tool, self.picker.selectedTool) {
                canvas.tool = self.picker.selectedTool
            }

            // Safety retry if SwiftUI transition momentarily delayed firstResponder acceptance
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self, weak canvas] in
                guard let self, let canvas, self.activeCanvas === canvas, canvas.window != nil else { return }
                if !canvas.isFirstResponder {
                    _ = canvas.becomeFirstResponder()
                }
                self.picker.setVisible(true, forFirstResponder: canvas)
                if let gnCanvas = canvas as? GoodNotesPKCanvasView {
                    gnCanvas.applyTool(self.picker.selectedTool)
                } else if !GoodNotesPKCanvasView.toolsAreEquivalent(canvas.tool, self.picker.selectedTool) {
                    canvas.tool = self.picker.selectedTool
                }
            }
        }
    }

    public func detach(canvas: PKCanvasView, restoreTool: PKTool? = nil) {
        picker.setVisible(false, forFirstResponder: canvas)
        picker.removeObserver(canvas)
        if activeCanvas === canvas {
            picker.removeObserver(self)
            activeCanvas = nil
            activeController = nil
        }
        if let restoreTool {
            if let gnCanvas = canvas as? GoodNotesPKCanvasView {
                gnCanvas.applyTool(restoreTool)
            } else {
                canvas.tool = restoreTool
            }
        } else if let gnCanvas = canvas as? GoodNotesPKCanvasView {
            gnCanvas.enforceScrollAndGesturePolicy()
        }
    }

    public func toolPickerSelectedToolDidChange(_ toolPicker: PKToolPicker) {
        hasUserSelectedSystemTool = true
        guard let canvas = activeCanvas else { return }
        if let gnCanvas = canvas as? GoodNotesPKCanvasView {
            gnCanvas.applyTool(toolPicker.selectedTool)
        } else {
            canvas.tool = toolPicker.selectedTool
        }
    }

    public func toolPickerVisibilityDidChange(_ toolPicker: PKToolPicker) {
        guard !isTransitioning else { return }
        if !toolPicker.isVisible, let ctrl = activeController, ctrl.showSystemToolPicker {
            ctrl.showSystemToolPicker = false
            ctrl.toolRevision += 1
            ctrl.notifyCanvasListeners()
        }
    }
}

// MARK: - Standalone PKCanvasView Representable

public struct PencilCanvasRepresentable: UIViewRepresentable {
    @Binding public var drawing: PKDrawing
    public var drawingRevision: Int
    public let controller: PencilToolController
    public var canvasID: String = "overlay"
    public var isDarkPaper: Bool = false
    public var isInteractive: Bool = true
    public var onDrawingChanged: ((PKDrawing) -> Void)?
    public var onCanvasReady: ((PKCanvasView) -> Void)?
    private let observedToolRevision: Int
    private let observedAllowFingerDrawing: Bool
    private let observedShowSystemToolPicker: Bool

    public init(
        drawing: Binding<PKDrawing>,
        drawingRevision: Int = 0,
        controller: PencilToolController,
        canvasID: String = "overlay",
        isDarkPaper: Bool = false,
        isInteractive: Bool = true,
        onDrawingChanged: ((PKDrawing) -> Void)? = nil,
        onCanvasReady: ((PKCanvasView) -> Void)? = nil
    ) {
        self._drawing = drawing
        self.drawingRevision = drawingRevision
        self.controller = controller
        self.canvasID = canvasID
        self.isDarkPaper = isDarkPaper
        self.isInteractive = isInteractive
        self.onDrawingChanged = onDrawingChanged
        self.onCanvasReady = onCanvasReady
        // Read @Observable properties inside init so SwiftUI's parent View.body always tracks changes.
        self.observedToolRevision = controller.toolRevision
        self.observedAllowFingerDrawing = controller.allowFingerDrawing
        self.observedShowSystemToolPicker = controller.showSystemToolPicker
    }

    public func makeUIView(context: Context) -> PKCanvasView {
        let canvas = PKCanvasView()
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.overrideUserInterfaceStyle = isDarkPaper ? .dark : .light
        canvas.drawing = drawing
        canvas.delegate = context.coordinator
        canvas.drawingPolicy = controller.allowFingerDrawing ? .anyInput : .pencilOnly
        canvas.tool = controller.currentPKTool(isDarkPaper: isDarkPaper)
        canvas.isUserInteractionEnabled = isInteractive
        canvas.alwaysBounceVertical = false
        canvas.showsVerticalScrollIndicator = false
        canvas.showsHorizontalScrollIndicator = false
        canvas.isScrollEnabled = false

        context.coordinator.canvasView = canvas
        context.coordinator.lastDrawingRevision = drawingRevision
        context.coordinator.lastToolRevision = controller.toolRevision
        context.coordinator.lastDarkPaper = isDarkPaper
        context.coordinator.lastAllowFinger = controller.allowFingerDrawing
        context.coordinator.lastToolPickerVisible = controller.showSystemToolPicker
        context.coordinator.registerLiveControllerSync()
        DispatchQueue.main.async { onCanvasReady?(canvas) }
        return canvas
    }

    public static func dismantleUIView(_ uiView: PKCanvasView, coordinator: Coordinator) {
        coordinator.unregisterLiveControllerSync()
    }

    public func updateUIView(_ canvas: PKCanvasView, context: Context) {
        let coord = context.coordinator
        coord.parent = self
        coord.syncLiveControllerState()

        if coord.lastDrawingRevision != drawingRevision {
            coord.lastDrawingRevision = drawingRevision
            coord.suppressDelegate = true
            canvas.drawing = drawing
            coord.suppressDelegate = false
        }
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    public final class Coordinator: NSObject, PKCanvasViewDelegate {
        var parent: PencilCanvasRepresentable
        weak var canvasView: PKCanvasView?
        var toolPicker: PKToolPicker?
        var suppressDelegate = false
        var lastDrawingRevision: Int = -1
        var lastToolRevision: Int = -1
        var lastDarkPaper: Bool = false
        var lastAllowFinger: Bool = false
        var lastToolPickerVisible: Bool = false
        private var controllerSyncToken: UUID?

        init(parent: PencilCanvasRepresentable) {
            self.parent = parent
        }

        @MainActor
        func registerLiveControllerSync() {
            unregisterLiveControllerSync()
            controllerSyncToken = parent.controller.addCanvasSyncListener { [weak self] in
                self?.syncLiveControllerState()
            }
        }

        @MainActor
        func unregisterLiveControllerSync() {
            if let token = controllerSyncToken {
                parent.controller.removeCanvasSyncListener(token)
                controllerSyncToken = nil
            }
        }

        @MainActor
        func syncLiveControllerState() {
            guard let canvas = canvasView else { return }
            let controller = parent.controller
            if canvas.isUserInteractionEnabled != parent.isInteractive {
                canvas.isUserInteractionEnabled = parent.isInteractive
            }
            if lastAllowFinger != controller.allowFingerDrawing {
                lastAllowFinger = controller.allowFingerDrawing
                canvas.drawingPolicy = controller.allowFingerDrawing ? .anyInput : .pencilOnly
            }
            if !controller.showSystemToolPicker && (lastToolRevision != controller.toolRevision || lastDarkPaper != parent.isDarkPaper) {
                let nextTool = controller.currentPKTool(isDarkPaper: parent.isDarkPaper)
                let drawingState = canvas.drawingGestureRecognizer.state
                if drawingState != .began && drawingState != .changed {
                    lastToolRevision = controller.toolRevision
                    lastDarkPaper = parent.isDarkPaper
                    canvas.overrideUserInterfaceStyle = parent.isDarkPaper ? .dark : .light
                    if !GoodNotesPKCanvasView.toolsAreEquivalent(canvas.tool, nextTool) {
                        canvas.tool = nextTool
                    }
                }
            }
            if lastToolPickerVisible != controller.showSystemToolPicker {
                lastToolPickerVisible = controller.showSystemToolPicker
                syncToolPicker(visible: controller.showSystemToolPicker, for: canvas)
            }
        }

        public func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
            let cid = parent.canvasID
            Task { @MainActor in
                if parent.controller.activeCanvasID != cid {
                    parent.controller.activeCanvasID = cid
                }
            }
        }

        public func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
            Task { @MainActor [weak self] in
                self?.syncLiveControllerState()
            }
        }

        public func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            guard !suppressDelegate else { return }
            let updated = canvasView.drawing
            parent.drawing = updated
            parent.onDrawingChanged?(updated)
        }

        @MainActor
        func syncToolPicker(visible: Bool, for canvas: PKCanvasView) {
            if visible {
                PencilToolPickerManager.shared.attach(canvas: canvas, controller: parent.controller)
            } else {
                PencilToolPickerManager.shared.detach(
                    canvas: canvas,
                    restoreTool: parent.controller.currentPKTool(isDarkPaper: parent.isDarkPaper)
                )
            }
        }
    }
}

// MARK: - SwiftUI Paper Background Preview

public struct ScratchpadPaperBackground: View {
    public let style: ScratchpadPaperStyle
    @Environment(\.colorScheme) private var colorScheme

    public init(style: ScratchpadPaperStyle) {
        self.style = style
    }

    public var body: some View {
        let baseColor = colorScheme == .dark ? Color(white: 0.11) : Color(red: 0.992, green: 0.990, blue: 0.978)
        let lineColor = colorScheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.08)

        ZStack {
            baseColor
            if style != .blank {
                Canvas { ctx, size in
                    let step: CGFloat = 28
                    switch style {
                    case .grid:
                        var path = Path()
                        var x: CGFloat = step
                        while x < size.width {
                            path.move(to: CGPoint(x: x, y: 0))
                            path.addLine(to: CGPoint(x: x, y: size.height))
                            x += step
                        }
                        var y: CGFloat = step
                        while y < size.height {
                            path.move(to: CGPoint(x: 0, y: y))
                            path.addLine(to: CGPoint(x: size.width, y: y))
                            y += step
                        }
                        ctx.stroke(path, with: .color(lineColor), lineWidth: 0.75)
                    case .ruled:
                        var path = Path()
                        var y: CGFloat = step * 1.3
                        while y < size.height {
                            path.move(to: CGPoint(x: 0, y: y))
                            path.addLine(to: CGPoint(x: size.width, y: y))
                            y += step * 1.15
                        }
                        ctx.stroke(path, with: .color(lineColor), lineWidth: 0.85)
                    case .dot:
                        var x: CGFloat = step
                        while x < size.width {
                            var y: CGFloat = step
                            while y < size.height {
                                let rect = CGRect(x: x - 1, y: y - 1, width: 2, height: 2)
                                ctx.fill(Path(ellipseIn: rect), with: .color(lineColor.opacity(1.6)))
                                y += step
                            }
                            x += step
                        }
                    case .blank:
                        break
                    }
                }
            }
        }
    }
}

// MARK: - GoodNotes-Style Floating Pen Toolbar with Customizable Presets & Thickness

public struct StudyPencilToolbar: View {
    @Bindable public var controller: PencilToolController
    public var canUndo: Bool
    public var canRedo: Bool
    public var onUndo: () -> Void
    public var onRedo: () -> Void
    public var onClear: () -> Void
    public var onClearSecondary: (() -> Void)? = nil
    public var onExportDraft: (() -> Void)? = nil
    public var dragItemProvider: (() -> NSItemProvider)? = nil
    public var primaryClearTitle: String = "清空题面批注"
    public var secondaryClearTitle: String = "清空当前草稿页"
    public var showPaperPicker: Bool = false
    public var showFullscreenPaperPicker: Bool = false
    public var allowDockingControls: Bool = false

    @Environment(\.colorScheme) private var colorScheme

    public init(
        controller: PencilToolController,
        canUndo: Bool = true,
        canRedo: Bool = true,
        onUndo: @escaping () -> Void,
        onRedo: @escaping () -> Void,
        onClear: @escaping () -> Void,
        onClearSecondary: (() -> Void)? = nil,
        onExportDraft: (() -> Void)? = nil,
        dragItemProvider: (() -> NSItemProvider)? = nil,
        primaryClearTitle: String = "清空题面批注",
        secondaryClearTitle: String = "清空当前草稿页",
        showPaperPicker: Bool = false,
        showFullscreenPaperPicker: Bool = false,
        allowDockingControls: Bool = false
    ) {
        self.controller = controller
        self.canUndo = canUndo
        self.canRedo = canRedo
        self.onUndo = onUndo
        self.onRedo = onRedo
        self.onClear = onClear
        self.onClearSecondary = onClearSecondary
        self.onExportDraft = onExportDraft
        self.dragItemProvider = dragItemProvider
        self.primaryClearTitle = primaryClearTitle
        self.secondaryClearTitle = secondaryClearTitle
        self.showPaperPicker = showPaperPicker
        self.showFullscreenPaperPicker = showFullscreenPaperPicker
        self.allowDockingControls = allowDockingControls
    }

    public var body: some View {
        if allowDockingControls && controller.isToolbarCollapsed {
            collapsedPillButton
        } else if allowDockingControls && controller.toolbarDock.isVertical {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 6) {
                    toolbarItems(isVertical: true)
                }
                .padding(.vertical, 10)
                .padding(.horizontal, 5)
            }
            .frame(width: 48)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.8)
            )
            .shadow(color: Color.black.opacity(0.14), radius: 10, x: 0, y: 4)
            .padding(8)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    toolbarItems(isVertical: false)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .background {
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .ignoresSafeArea(edges: controller.toolbarDock == .top ? .top : .bottom)
            }
            .overlay(alignment: controller.toolbarDock == .top ? .bottom : .top) {
                Divider()
            }
        }
    }

    private var collapsedPillButton: some View {
        let swatch = controller.activePreset?.swatchColor ?? Color.accentColor
        return Button {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.82)) {
                controller.isToolbarCollapsed = false
            }
        } label: {
            ZStack {
                Circle()
                    .fill(.ultraThinMaterial)
                    .frame(width: 42, height: 42)
                Circle()
                    .strokeBorder(swatch, lineWidth: 2.5)
                    .frame(width: 42, height: 42)
                Image(systemName: controller.activeShapeMode?.systemImage ?? controller.activePreset?.inkKind.systemImage ?? "pencil.tip")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(swatch)
            }
            .shadow(color: Color.black.opacity(0.18), radius: 8, x: 0, y: 4)
        }
        .buttonStyle(.plain)
        .hoverEffect(.lift)
        .contextMenu {
            ForEach(PencilToolbarDockPosition.allCases) { pos in
                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        controller.setToolbarDock(pos)
                        controller.isToolbarCollapsed = false
                    }
                } label: {
                    Label(pos.title, systemImage: pos.systemImage)
                }
            }
        }
        .padding(12)
        .help("展开手写工具栏")
    }

    @ViewBuilder
    private func toolbarItems(isVertical: Bool) -> some View {
        // Saved customizable pen presets
        ForEach(controller.presets) { preset in
            let selected = controller.activeTool == .preset(preset.id) && !controller.showSystemToolPicker && controller.activeShapeMode == nil
            let isEditingThisPreset = controller.activeFloatingPanel == .editPreset(preset.id)
            let selectedFg: Color = (preset.adaptsToDarkPaper && colorScheme == .dark) ? .black : .white

            Button {
                if selected {
                    controller.toggleFloatingPanel(.editPreset(preset.id))
                } else {
                    controller.activeShapeMode = nil
                    controller.selectPreset(id: preset.id)
                }
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: preset.inkKind.systemImage)
                        .font(.system(size: 13, weight: .semibold))
                    Circle()
                        .fill(selected ? selectedFg : preset.swatchColor)
                        .frame(width: preset.previewDotDiameter, height: preset.previewDotDiameter)
                }
                .foregroundStyle(selected ? selectedFg : preset.swatchColor)
                .frame(width: 36, height: 34)
                .background(
                    selected ? AnyShapeStyle(preset.swatchColor) : AnyShapeStyle(Color.primary.opacity(0.06)),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: isEditingThisPreset ? 2 : 0)
                )
            }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.4).onEnded { _ in
                    controller.activeShapeMode = nil
                    controller.selectPreset(id: preset.id)
                    controller.openFloatingPanel(.editPreset(preset.id))
                }
            )
            .help("\(preset.name)（\(preset.formattedWidth)pt · 再次点击调粗细与颜色）")
        }

        // Quick add new custom pen preset
        let isAddingPreset = controller.activeFloatingPanel == .addPreset
        Button {
            controller.toggleFloatingPanel(.addPreset)
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(isAddingPreset ? .white : .secondary)
                .frame(width: isVertical ? 36 : 28, height: 34)
                .background(
                    isAddingPreset ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color.primary.opacity(0.06)),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .help("新增并保存笔刷预设")

        toolbarDivider(isVertical: isVertical)

        // Smart Shapes & Engineering Diagram Tool (inherits active pen color & width)
        let shapeSelected = controller.activeShapeMode != nil && !controller.showSystemToolPicker
        let isPickingShape = controller.activeFloatingPanel == .shapePicker
        Button {
            if shapeSelected {
                controller.toggleFloatingPanel(.shapePicker)
            } else {
                controller.toggleShapeMode()
            }
        } label: {
            Image(systemName: (controller.activeShapeMode ?? controller.lastShapeKind).systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(shapeSelected ? .white : Color.teal)
                .frame(width: 34, height: 34)
                .background(
                    shapeSelected ? AnyShapeStyle(Color.teal) : AnyShapeStyle(Color.primary.opacity(0.06)),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: isPickingShape ? 2 : 0)
                )
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.35).onEnded { _ in
                controller.openFloatingPanel(.shapePicker)
            }
        )
        .help("几何图形工具（\((controller.activeShapeMode ?? controller.lastShapeKind).title) · 再次点击或长按切换图形）")

        // Vector Eraser
        toolIconButton(
            systemImage: "eraser.fill",
            tint: .pink,
            selected: controller.activeTool == .vectorEraser && !controller.showSystemToolPicker,
            help: "整笔橡皮"
        ) {
            controller.selectTool(.vectorEraser)
        }

        // Bitmap Eraser (tap again to adjust size)
        let bitmapSelected = controller.activeTool == .bitmapEraser && !controller.showSystemToolPicker
        let isEditingEraser = controller.activeFloatingPanel == .bitmapEraserSize
        Button {
            if bitmapSelected {
                controller.toggleFloatingPanel(.bitmapEraserSize)
            } else {
                controller.selectTool(.bitmapEraser)
            }
        } label: {
            Image(systemName: "eraser")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(bitmapSelected ? .white : .pink)
                .frame(width: 34, height: 34)
                .background(
                    bitmapSelected ? AnyShapeStyle(Color.pink) : AnyShapeStyle(Color.primary.opacity(0.06)),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: isEditingEraser ? 2 : 0)
                )
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .help("像素橡皮（再次点击调节橡皮大小）")

        // Lasso
        toolIconButton(
            systemImage: "lasso",
            tint: .indigo,
            selected: controller.activeTool == .lasso && !controller.showSystemToolPicker,
            help: "套索移动"
        ) {
            controller.selectTool(.lasso)
        }

        toolbarDivider(isVertical: isVertical)

        Button {
            controller.toggleSystemToolPicker()
        } label: {
            Image(systemName: "paintpalette")
                .font(.subheadline)
                .foregroundStyle(controller.showSystemToolPicker ? .white : .primary)
                .frame(width: 34, height: 34)
                .background(
                    controller.showSystemToolPicker ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color.primary.opacity(0.06)),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .help("系统完整 Apple Pencil 工具板")

        Button {
            controller.allowFingerDrawing.toggle()
        } label: {
            Image(systemName: controller.allowFingerDrawing ? "hand.draw.fill" : "applepencil.tip")
                .font(.subheadline)
                .foregroundStyle(controller.allowFingerDrawing ? .white : .primary)
                .frame(width: 34, height: 34)
                .background(
                    controller.allowFingerDrawing ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color.primary.opacity(0.06)),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .help(controller.allowFingerDrawing ? "当前：单指书写、双指滑动缩放" : "当前：Apple Pencil 书写、单指滑动、双指缩放")

        if showPaperPicker || showFullscreenPaperPicker {
            Menu {
                Section("演算纸背景") {
                    ForEach(ScratchpadPaperStyle.allCases) { style in
                        Button {
                            controller.setPaperStyle(style)
                        } label: {
                            if controller.paperStyle == style {
                                Label("\(style.title)（当前）", systemImage: "checkmark")
                            } else {
                                Label(style.title, systemImage: style.systemImage)
                            }
                        }
                    }
                }
                Section("题图深色护眼反色") {
                    ForEach(ScanEyeCareMode.allCases) { mode in
                        Button {
                            controller.setScanEyeCareMode(mode)
                        } label: {
                            if controller.scanEyeCareMode == mode {
                                Label("\(mode.title)（当前）", systemImage: "checkmark")
                            } else {
                                Label(mode.title, systemImage: mode.systemImage)
                            }
                        }
                    }
                }
            } label: {
                Image(systemName: controller.scanEyeCareMode == .alwaysDark ? "moon.stars.fill" : controller.paperStyle.systemImage)
                    .font(.subheadline)
                    .foregroundStyle(controller.scanEyeCareMode == .alwaysDark ? Color.indigo : .primary)
                    .frame(width: 34, height: 34)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .hoverEffect(.highlight)
            .help("切换背景纸与暗色护眼反色")
        } else {
            Menu {
                Section("题图深色护眼反色") {
                    ForEach(ScanEyeCareMode.allCases) { mode in
                        Button {
                            controller.setScanEyeCareMode(mode)
                        } label: {
                            if controller.scanEyeCareMode == mode {
                                Label("\(mode.title)（当前）", systemImage: "checkmark")
                            } else {
                                Label(mode.title, systemImage: mode.systemImage)
                            }
                        }
                    }
                }
            } label: {
                Image(systemName: controller.scanEyeCareMode.systemImage)
                    .font(.subheadline)
                    .foregroundStyle(controller.scanEyeCareMode == .off ? .primary : Color.indigo)
                    .frame(width: 34, height: 34)
                    .background(
                        controller.scanEyeCareMode == .off
                            ? AnyShapeStyle(Color.primary.opacity(0.06))
                            : AnyShapeStyle(Color.indigo.opacity(0.14)),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
            }
            .hoverEffect(.highlight)
            .help("切换题图深色护眼反色（\(controller.scanEyeCareMode.title)）")
        }

        if let onExportDraft {
            let exportPill = HStack(spacing: 0) {
                Button(action: onExportDraft) {
                    HStack(spacing: 4) {
                        Image(systemName: controller.draftExportDestination.systemImage)
                            .font(.caption.weight(.semibold))
                        if !isVertical {
                            Text(controller.draftExportDestination.shortLabel)
                                .font(.caption2.weight(.semibold))
                        }
                    }
                    .foregroundStyle(Color.accentColor)
                    .padding(.leading, isVertical ? 8 : 9)
                    .padding(.trailing, isVertical ? 8 : 5)
                    .frame(height: 34)
                }
                .buttonStyle(.plain)
                .help("一键\(controller.draftExportDestination.title)（长按可直接拖至分屏 GoodNotes / 备忘录）")

                if !isVertical {
                    Divider().frame(height: 16)

                    Button {
                        controller.toggleFloatingPanel(.exportOptions)
                    } label: {
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(controller.activeFloatingPanel == .exportOptions ? Color.accentColor : .secondary)
                            .frame(width: 22, height: 34)
                    }
                    .buttonStyle(.plain)
                    .help("切换：复制到剪贴板 / 保存到图库 / 护眼导出")
                }
            }
            .background(Color.accentColor.opacity(0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .hoverEffect(.highlight)

            if let dragItemProvider {
                exportPill.onDrag { dragItemProvider() }
            } else {
                exportPill
            }
        }

        toolbarDivider(isVertical: isVertical)

        let effectiveCanUndo = controller.hasReportedUndoState ? controller.activeCanUndo : canUndo
        let effectiveCanRedo = controller.hasReportedUndoState ? controller.activeCanRedo : canRedo

        Button(action: onUndo) {
            Image(systemName: "arrow.uturn.backward")
                .frame(width: 32, height: 34)
        }
        .hoverEffect(.highlight)
        .disabled(!effectiveCanUndo)

        Button(action: onRedo) {
            Image(systemName: "arrow.uturn.forward")
                .frame(width: 32, height: 34)
        }
        .hoverEffect(.highlight)
        .disabled(!effectiveCanRedo)

        if let onClearSecondary {
            Menu {
                Button(role: .destructive, action: onClear) {
                    Label(primaryClearTitle, systemImage: "doc.text")
                }
                Button(role: .destructive, action: onClearSecondary) {
                    Label(secondaryClearTitle, systemImage: "square.and.pencil")
                }
            } label: {
                Image(systemName: "trash")
                    .foregroundStyle(.red)
                    .frame(width: 32, height: 34)
            }
            .hoverEffect(.highlight)
            .help("清空笔迹")
        } else {
            Menu {
                Button(role: .destructive, action: onClear) {
                    Label("确认清空当前页笔迹", systemImage: "trash")
                }
            } label: {
                Image(systemName: "trash")
                    .foregroundStyle(.red)
                    .frame(width: 32, height: 34)
            }
            .hoverEffect(.highlight)
            .help("清空当前页笔迹")
        }

        if allowDockingControls {
            toolbarDivider(isVertical: isVertical)
            Menu {
                Section("工具栏停靠位置") {
                    ForEach(PencilToolbarDockPosition.allCases) { pos in
                        Button {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                controller.setToolbarDock(pos)
                            }
                        } label: {
                            if controller.toolbarDock == pos {
                                Label("\(pos.title)（当前）", systemImage: "checkmark")
                            } else {
                                Label(pos.title, systemImage: pos.systemImage)
                            }
                        }
                    }
                }
                Divider()
                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        controller.dismissFloatingPanel(reactivateCanvas: true)
                        controller.isToolbarCollapsed = true
                    }
                } label: {
                    Label("收起为悬浮笔尖圆钮", systemImage: "arrow.down.right.and.arrow.up.left")
                }
            } label: {
                Image(systemName: controller.toolbarDock.systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 34)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .hoverEffect(.highlight)
            .help("停靠位置与收起工具栏")
        }
    }

    @ViewBuilder
    private func toolbarDivider(isVertical: Bool) -> some View {
        if isVertical {
            Divider().frame(width: 22)
        } else {
            Divider().frame(height: 20)
        }
    }

    private func toolIconButton(
        systemImage: String,
        tint: Color,
        selected: Bool,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(selected ? .white : tint)
                .frame(width: 34, height: 34)
                .background(
                    selected ? AnyShapeStyle(tint) : AnyShapeStyle(Color.primary.opacity(0.06)),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

// MARK: - Non-Modal Floating Inspector Overlay (Zero UIPopoverPresentationController / Zero Dimming View)

/// Renders pen thickness/color, preset creation, eraser size, and export settings as a lightweight
/// in-view floating card directly above `StudyPencilToolbar`.
///
/// Because it is NOT a modal UIKit `.popover`:
/// - There is zero `_UIPopoverDimmingView` blocking Apple Pencil touches on the canvas.
/// - Opening/closing never hijacks `PKCanvasView` first-responder focus or runs a 300ms modal teardown.
/// - After picking pen thickness, putting Apple Pencil directly on the paper immediately draws Stroke #1
///   while passively dismissing the floating card.
public struct PencilFloatingPanelOverlay: View {
    @Bindable public var controller: PencilToolController
    public var bottomPadding: CGFloat

    public init(controller: PencilToolController, bottomPadding: CGFloat = 10) {
        self.controller = controller
        self.bottomPadding = bottomPadding
    }

    public var body: some View {
        if let panel = controller.activeFloatingPanel {
            panelContent(for: panel)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(.regularMaterial)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.8)
                )
                .shadow(color: Color.black.opacity(0.16), radius: 18, x: 0, y: 6)
                .padding(.horizontal, 12)
                .padding(.bottom, bottomPadding)
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .bottom)))
        }
    }

    @ViewBuilder
    private func panelContent(for panel: PencilFloatingPanel) -> some View {
        switch panel {
        case .editPreset(let presetId):
            if let preset = controller.presets.first(where: { $0.id == presetId }) {
                PenPresetEditorPopover(
                    preset: preset,
                    canDelete: controller.presets.count > 1,
                    onLiveUpdate: { updated, persist in
                        controller.updatePreset(updated, persist: persist)
                    },
                    onPersist: {
                        controller.persistPresets()
                    },
                    onDismissPopover: {
                        controller.dismissFloatingPanel(reactivateCanvas: true)
                    },
                    onSaveAsNew: { newPreset in
                        controller.addPreset(newPreset)
                        controller.dismissFloatingPanel(reactivateCanvas: true)
                    },
                    onDelete: {
                        controller.deletePreset(id: preset.id)
                        controller.dismissFloatingPanel(reactivateCanvas: true)
                    },
                    onResetDefaults: {
                        controller.resetDefaultPresets()
                        controller.dismissFloatingPanel(reactivateCanvas: true)
                    }
                )
                .id("edit-\(preset.id)")
            }

        case .addPreset:
            let seed = controller.activePreset ?? CustomPenPreset.defaultPresets[0]
            PenPresetEditorPopover(
                preset: CustomPenPreset(
                    name: "自定义笔 \(controller.presets.count + 1)",
                    inkKind: seed.inkKind,
                    colorHex: seed.colorHex,
                    width: seed.width,
                    opacity: seed.opacity,
                    adaptsToDarkPaper: false,
                    pressureSensitivity: seed.pressureSensitivity,
                    strokeStabilization: seed.strokeStabilization
                ),
                isCreatingNew: true,
                canDelete: false,
                onLiveUpdate: { _, _ in },
                onPersist: {},
                onDismissPopover: {
                    controller.dismissFloatingPanel(reactivateCanvas: true)
                },
                onSaveAsNew: { created in
                    controller.addPreset(created)
                    controller.dismissFloatingPanel(reactivateCanvas: true)
                },
                onDelete: {},
                onResetDefaults: {
                    controller.resetDefaultPresets()
                    controller.dismissFloatingPanel(reactivateCanvas: true)
                }
            )
            .id("add-preset")

        case .bitmapEraserSize:
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("像素橡皮大小")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("\(Int(controller.bitmapEraserWidth.rounded())) pt")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.secondary)
                    Button("完成") {
                        controller.dismissFloatingPanel(reactivateCanvas: true)
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                }
                Slider(
                    value: Binding(
                        get: { controller.bitmapEraserWidth },
                        set: { controller.setBitmapEraserWidth($0) }
                    ),
                    in: 6...48,
                    step: 1
                )
                HStack(spacing: 8) {
                    ForEach([8.0, 16.0, 26.0, 38.0], id: \.self) { stop in
                        Button {
                            controller.setBitmapEraserWidth(stop)
                        } label: {
                            Text("\(Int(stop))")
                                .font(.caption.monospacedDigit().weight(.medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5)
                                .background(
                                    abs(controller.bitmapEraserWidth - stop) < 1.5
                                        ? AnyShapeStyle(Color.pink.opacity(0.18))
                                        : AnyShapeStyle(Color.primary.opacity(0.06)),
                                    in: RoundedRectangle(cornerRadius: 8)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(14)
            .frame(width: 260)

        case .exportOptions:
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("手写草稿导出设置")
                        .font(.subheadline.weight(.bold))
                    Spacer()
                    Button("完成") {
                        controller.dismissFloatingPanel(reactivateCanvas: true)
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                }

                Picker("导出方式", selection: Binding(
                    get: { controller.draftExportDestination },
                    set: { controller.setDraftExportDestination($0) }
                )) {
                    Text("复制到剪贴板").tag(DraftExportDestination.clipboard)
                    Text("保存到图库").tag(DraftExportDestination.photoLibrary)
                }
                .pickerStyle(.segmented)

                Toggle("导出时包含原题图", isOn: Binding(
                    get: { controller.draftExportIncludeQuestion },
                    set: { controller.setDraftExportIncludeQuestion($0) }
                ))
                .font(.caption)

                Toggle("使用深色护眼纸底导出", isOn: Binding(
                    get: { controller.draftExportDarkEyeCare },
                    set: { controller.setDraftExportDarkEyeCare($0) }
                ))
                .font(.caption)

                Text("默认白底黑字方便 AI 批改识别；开启深色护眼底则导出夜间观感图。长按导出胶囊可直接拖入分屏 GoodNotes / 备忘录。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(14)
            .frame(width: 290)

        case .shapePicker:
            let feelStore = CanvasFeelSettingsStore.shared
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("几何图形与学科制图", systemImage: "shapes")
                        .font(.subheadline.weight(.bold))
                    Spacer()
                    if controller.activeShapeMode != nil {
                        Button("退回手写") {
                            controller.activeShapeMode = nil
                            controller.dismissFloatingPanel(reactivateCanvas: true)
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    }
                    Button("完成") {
                        controller.dismissFloatingPanel(reactivateCanvas: true)
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                }

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                    ForEach(ShapeToolKind.allCases) { kind in
                        let isSelected = controller.activeShapeMode == kind
                        Button {
                            controller.selectShapeKind(kind)
                        } label: {
                            VStack(spacing: 4) {
                                Image(systemName: kind.systemImage)
                                    .font(.system(size: 16, weight: .semibold))
                                Text(kind.shortTitle)
                                    .font(.caption2.weight(.medium))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(isSelected ? .white : .primary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(
                                isSelected ? AnyShapeStyle(Color.teal) : AnyShapeStyle(Color.primary.opacity(0.06)),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)
                        .hoverEffect(.highlight)
                    }
                }

                Divider()

                Toggle("15° / 45° / 90° 角度吸附", isOn: Binding(
                    get: { feelStore.config.shapeAngleSnapEnabled },
                    set: { feelStore.config.shapeAngleSnapEnabled = $0 }
                ))
                .font(.caption)

                Toggle("吸附 28pt 方格纸网格", isOn: Binding(
                    get: { feelStore.config.shapeGridSnapEnabled },
                    set: { feelStore.config.shapeGridSnapEnabled = $0 }
                ))
                .font(.caption)

                Toggle("自由手写停顿 0.38s 自动成形", isOn: Binding(
                    get: { feelStore.config.holdToShapeEnabled },
                    set: { feelStore.config.holdToShapeEnabled = $0 }
                ))
                .font(.caption)
            }
            .padding(14)
            .frame(width: 310)

        case .squeezePalette:
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Apple Pencil 快捷盘", systemImage: "applepencil.gen2")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("关闭") {
                        controller.dismissFloatingPanel(reactivateCanvas: true)
                    }
                    .font(.caption2.weight(.semibold))
                }

                HStack(spacing: 8) {
                    ForEach(controller.presets.prefix(5)) { preset in
                        let active = controller.activeTool == .preset(preset.id) && controller.activeShapeMode == nil
                        Button {
                            controller.activeShapeMode = nil
                            controller.selectPreset(id: preset.id)
                            controller.dismissFloatingPanel(reactivateCanvas: true)
                        } label: {
                            VStack(spacing: 3) {
                                Circle()
                                    .fill(preset.swatchColor)
                                    .frame(width: 22, height: 22)
                                    .overlay(
                                        Circle().strokeBorder(active ? Color.accentColor : Color.clear, lineWidth: 2.5)
                                    )
                                Text(preset.name.prefix(2))
                                    .font(.caption2)
                                    .foregroundStyle(.primary)
                            }
                            .frame(width: 44, height: 44)
                            .background(active ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }
                }

                HStack(spacing: 8) {
                    Button {
                        controller.toggleShapeMode()
                        controller.dismissFloatingPanel(reactivateCanvas: true)
                    } label: {
                        Label("图形", systemImage: "shapes")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(controller.activeShapeMode != nil ? Color.teal.opacity(0.22) : Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
                    }
                    .buttonStyle(.plain)

                    Button {
                        controller.selectTool(.vectorEraser)
                        controller.dismissFloatingPanel(reactivateCanvas: true)
                    } label: {
                        Label("整笔擦", systemImage: "eraser.fill")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(controller.activeTool == .vectorEraser ? Color.pink.opacity(0.22) : Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
                    }
                    .buttonStyle(.plain)

                    Button {
                        controller.selectTool(.lasso)
                        controller.dismissFloatingPanel(reactivateCanvas: true)
                    } label: {
                        Label("套索", systemImage: "lasso")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(controller.activeTool == .lasso ? Color.indigo.opacity(0.22) : Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
                    }
                    .buttonStyle(.plain)

                    Button {
                        controller.cycleScanEyeCareMode()
                    } label: {
                        Label(controller.scanEyeCareMode.shortTitle, systemImage: controller.scanEyeCareMode.systemImage)
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(12)
            .frame(width: 300)
        }
    }
}

// MARK: - GoodNotes-Style Pen Preset Editor Popover

private struct PenPresetEditorPopover: View {
    @State private var draft: CustomPenPreset
    @State private var pickerColor: Color
    @State private var didTerminateAction: Bool = false
    let isCreatingNew: Bool
    let canDelete: Bool
    let onLiveUpdate: (CustomPenPreset, Bool) -> Void
    let onPersist: () -> Void
    let onDismissPopover: () -> Void
    let onSaveAsNew: (CustomPenPreset) -> Void
    let onDelete: () -> Void
    let onResetDefaults: () -> Void

    private let paletteHexes: [String] = [
        "#111111", "#1E3A8A", "#007AFF", "#0891B2", "#16A34A",
        "#FF3B30", "#EA580C", "#9333EA", "#EC4899", "#FACC15",
    ]

    init(
        preset: CustomPenPreset,
        isCreatingNew: Bool = false,
        canDelete: Bool,
        onLiveUpdate: @escaping (CustomPenPreset, Bool) -> Void,
        onPersist: @escaping () -> Void = {},
        onDismissPopover: @escaping () -> Void = {},
        onSaveAsNew: @escaping (CustomPenPreset) -> Void,
        onDelete: @escaping () -> Void,
        onResetDefaults: @escaping () -> Void
    ) {
        self._draft = State(initialValue: preset)
        self._pickerColor = State(initialValue: Color(uiColor: preset.uiColor))
        self.isCreatingNew = isCreatingNew
        self.canDelete = canDelete
        self.onLiveUpdate = onLiveUpdate
        self.onPersist = onPersist
        self.onDismissPopover = onDismissPopover
        self.onSaveAsNew = onSaveAsNew
        self.onDelete = onDelete
        self.onResetDefaults = onResetDefaults
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 11) {
                HStack {
                    Text(isCreatingNew ? "新建笔刷预设" : "自定义笔刷与手感")
                        .font(.subheadline.weight(.bold))
                    Spacer()
                    Text("\(draft.formattedWidth) pt")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.07), in: Capsule())
                    Button("完成") {
                        if !isCreatingNew && !didTerminateAction {
                            onLiveUpdate(draft, true)
                        }
                        didTerminateAction = true
                        onDismissPopover()
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                }

            // Live stroke preview
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(uiColor: .secondarySystemGroupedBackground))
                StrokePreviewWave(
                    color: Color(uiColor: draft.uiColor).opacity(draft.opacity),
                    lineWidth: CGFloat(min(26, draft.width))
                )
                .padding(.horizontal, 18)
            }
            .frame(height: 46)

            // Ink kind picker
            VStack(alignment: .leading, spacing: 5) {
                Picker("笔型", selection: $draft.inkKind) {
                    ForEach(PenInkKind.allCases) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: draft.inkKind) { _, newKind in
                    let range = newKind.widthRange
                    if !range.contains(draft.width) {
                        switch newKind {
                        case .marker: draft.width = 18.0
                        case .pencil: draft.width = 4.0
                        default: draft.width = 1.8
                        }
                    }
                    draft.opacity = newKind.defaultOpacity
                    commitLiveIfEditing()
                }

                Text(draft.inkKind.feelDescription)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // Width slider + quick stops
            VStack(alignment: .leading, spacing: 6) {
                Slider(
                    value: $draft.width,
                    in: draft.inkKind.widthRange,
                    step: draft.inkKind == .marker ? 1.0 : 0.2,
                    onEditingChanged: { editing in
                        if !editing {
                            commitLiveIfEditing(persist: true)
                        }
                    }
                )
                .onChange(of: draft.width) { _, _ in
                    commitLiveIfEditing(persist: false)
                }

                HStack(spacing: 6) {
                    ForEach(draft.inkKind.quickWidthStops, id: \.self) { stop in
                        let isClose = abs(draft.width - stop) < (draft.inkKind == .marker ? 1.2 : 0.25)
                        Button {
                            draft.width = stop
                            commitLiveIfEditing()
                        } label: {
                            Text(stop >= 10 ? "\(Int(stop))" : String(format: "%.1f", stop))
                                .font(.caption2.monospacedDigit().weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5)
                                .background(
                                    isClose ? AnyShapeStyle(Color.accentColor.opacity(0.18)) : AnyShapeStyle(Color.primary.opacity(0.06)),
                                    in: RoundedRectangle(cornerRadius: 7)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // Color swatches + system color picker
            VStack(alignment: .leading, spacing: 8) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 5), spacing: 6) {
                    ForEach(paletteHexes, id: \.self) { hex in
                        let selected = draft.colorHex == hex
                        Button {
                            draft.colorHex = hex
                            draft.adaptsToDarkPaper = (hex == "#111111")
                            pickerColor = Color(uiColor: CustomPenPreset.uiColor(fromHex: hex))
                            commitLiveIfEditing()
                        } label: {
                            Circle()
                                .fill(Color(uiColor: CustomPenPreset.uiColor(fromHex: hex)))
                                .frame(width: 24, height: 24)
                                .overlay(
                                    Circle()
                                        .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.15), lineWidth: selected ? 2.5 : 1)
                                        .padding(-3)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                ColorPicker("自定义颜色", selection: $pickerColor, supportsOpacity: false)
                    .font(.caption.weight(.medium))
                    .onChange(of: pickerColor) { _, newColor in
                        draft.colorHex = CustomPenPreset.hexString(from: newColor)
                        draft.adaptsToDarkPaper = false
                        commitLiveIfEditing()
                    }
            }

            // GoodNotes-style Pressure Sensitivity & Stroke Stabilization
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text("压力灵敏度")
                            .font(.caption.weight(.medium))
                        Spacer()
                        Text("\(Int((draft.pressureSensitivity * 100).rounded()))%")
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: $draft.pressureSensitivity,
                        in: 0.0...1.0,
                        step: 0.05,
                        onEditingChanged: { editing in
                            if !editing {
                                commitLiveIfEditing(persist: true)
                            }
                        }
                    )
                    .onChange(of: draft.pressureSensitivity) { _, _ in
                        commitLiveIfEditing(persist: false)
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text("笔画稳定性（防抖平滑）")
                            .font(.caption.weight(.medium))
                        Spacer()
                        Text("\(Int((draft.strokeStabilization * 100).rounded()))%")
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: $draft.strokeStabilization,
                        in: 0.0...1.0,
                        step: 0.05,
                        onEditingChanged: { editing in
                            if !editing {
                                commitLiveIfEditing(persist: true)
                            }
                        }
                    )
                    .onChange(of: draft.strokeStabilization) { _, _ in
                        commitLiveIfEditing(persist: false)
                    }
                }
            }
            .padding(9)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

            // Preset Name
            TextField("预设名称（如：0.5蓝细、大号红笔）", text: $draft.name)
                .textFieldStyle(.roundedBorder)
                .font(.caption)
                .autocorrectionDisabled()
                .onChange(of: draft.name) { _, _ in
                    commitLiveIfEditing()
                }

            Divider()

            // Action row
            HStack(spacing: 8) {
                if isCreatingNew {
                    Button {
                        let finalName = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
                        let created = CustomPenPreset(
                            name: finalName.isEmpty ? "\(draft.inkKind.title) \(draft.formattedWidth)" : finalName,
                            inkKind: draft.inkKind,
                            colorHex: draft.colorHex,
                            width: draft.width,
                            opacity: draft.opacity,
                            adaptsToDarkPaper: draft.adaptsToDarkPaper,
                            pressureSensitivity: draft.pressureSensitivity,
                            strokeStabilization: draft.strokeStabilization
                        )
                        didTerminateAction = true
                        onSaveAsNew(created)
                    } label: {
                        Text("保存为新预设")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        let baseName = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
                        let copy = CustomPenPreset(
                            name: baseName.isEmpty ? "\(draft.inkKind.title) \(draft.formattedWidth)" : "\(baseName) 副本",
                            inkKind: draft.inkKind,
                            colorHex: draft.colorHex,
                            width: draft.width,
                            opacity: draft.opacity,
                            adaptsToDarkPaper: draft.adaptsToDarkPaper,
                            pressureSensitivity: draft.pressureSensitivity,
                            strokeStabilization: draft.strokeStabilization
                        )
                        didTerminateAction = true
                        onSaveAsNew(copy)
                    } label: {
                        Label("另存预设", systemImage: "plus.square.on.square")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    if canDelete {
                        Button(role: .destructive) {
                            didTerminateAction = true
                            onDelete()
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("删除此预设")
                    }
                }
            }

            HStack {
                Spacer()
                Button("恢复默认 4 支笔刷") {
                    didTerminateAction = true
                    onResetDefaults()
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            }
            .padding(14)
        }
        .frame(width: 296)
        .frame(maxHeight: 480)
        .onDisappear {
            // Only persist final draft state without re-triggering canvas reactivation or tool
            // resets (~300ms after popover close, when the user is already writing their first stroke!).
            if !isCreatingNew && !didTerminateAction {
                onLiveUpdate(draft, true)
                onPersist()
            }
        }
    }

    private func commitLiveIfEditing(persist: Bool = true) {
        guard !isCreatingNew && !didTerminateAction else { return }
        onLiveUpdate(draft, persist)
    }
}

private struct StrokePreviewWave: View {
    let color: Color
    let lineWidth: CGFloat

    var body: some View {
        Canvas { ctx, size in
            var path = Path()
            let midY = size.height / 2
            let amp = min(10.0, size.height * 0.28)
            path.move(to: CGPoint(x: 0, y: midY))
            path.addCurve(
                to: CGPoint(x: size.width, y: midY),
                control1: CGPoint(x: size.width * 0.33, y: midY - amp * 1.6),
                control2: CGPoint(x: size.width * 0.67, y: midY + amp * 1.6)
            )
            ctx.stroke(
                path,
                with: .color(color),
                style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
            )
        }
    }
}
