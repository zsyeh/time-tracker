import Observation
import PencilKit
import SwiftUI
import UIKit

public enum StudyPenPreset: String, CaseIterable, Identifiable {
    case blackFine
    case blueNote
    case redCorrection
    case yellowHighlighter
    case vectorEraser
    case bitmapEraser
    case lasso

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .blackFine: return "黑细推导"
        case .blueNote: return "蓝笔批注"
        case .redCorrection: return "红笔订正"
        case .yellowHighlighter: return "荧光笔"
        case .vectorEraser: return "整笔橡皮"
        case .bitmapEraser: return "像素橡皮"
        case .lasso: return "套索"
        }
    }

    public var systemImage: String {
        switch self {
        case .blackFine: return "pencil.tip"
        case .blueNote: return "pencil.and.outline"
        case .redCorrection: return "highlighter"
        case .yellowHighlighter: return "scribble.variable"
        case .vectorEraser: return "eraser.fill"
        case .bitmapEraser: return "eraser"
        case .lasso: return "lasso"
        }
    }

    public var swatchColor: Color {
        switch self {
        case .blackFine: return .primary
        case .blueNote: return .blue
        case .redCorrection: return .red
        case .yellowHighlighter: return Color(red: 0.90, green: 0.72, blue: 0.04)
        case .vectorEraser, .bitmapEraser: return .pink
        case .lasso: return .indigo
        }
    }

    public func makePKTool(isDarkPaper: Bool = false) -> PKTool {
        switch self {
        case .blackFine:
            return PKInkingTool(.monoline, color: isDarkPaper ? .white : .black, width: 2.4)
        case .blueNote:
            return PKInkingTool(.pen, color: UIColor.systemBlue, width: 3.4)
        case .redCorrection:
            return PKInkingTool(.pen, color: UIColor.systemRed, width: 4.0)
        case .yellowHighlighter:
            return PKInkingTool(.marker, color: UIColor.systemYellow.withAlphaComponent(0.45), width: 20.0)
        case .vectorEraser:
            return PKEraserTool(.vector)
        case .bitmapEraser:
            return PKEraserTool(.bitmap)
        case .lasso:
            return PKLassoTool()
        }
    }

    public var isEraser: Bool {
        self == .vectorEraser || self == .bitmapEraser
    }
}

@MainActor
@Observable
public final class PencilToolController {
    public var activePreset: StudyPenPreset = .blackFine
    public var lastInkPreset: StudyPenPreset = .blackFine
    public var lastEraserPreset: StudyPenPreset = .vectorEraser
    public var previousPreset: StudyPenPreset = .vectorEraser
    public var allowFingerDrawing: Bool = false
    public var showSystemToolPicker: Bool = false
    public var showOverlayInk: Bool = true
    public var paperStyle: ScratchpadPaperStyle = .grid
    public var activeCanvasID: String = "overlay"
    public var toolRevision: Int = 0
    public var toolSwitchFeedback: String? = nil

    private var lastDoubleTapTimestamp: CFAbsoluteTime = 0
    private var feedbackDismissTask: Task<Void, Never>?

    public init() {}

    public func select(_ preset: StudyPenPreset) {
        if preset != activePreset {
            previousPreset = activePreset
        }
        if preset.isEraser {
            lastEraserPreset = preset
        } else if preset != .lasso {
            lastInkPreset = preset
        }
        showSystemToolPicker = false
        activePreset = preset
        toolRevision += 1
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
        case .ignore:
            return
        case .switchEraser:
            toggleEraser()
        case .switchPrevious:
            let target = (previousPreset != activePreset)
                ? previousPreset
                : (activePreset.isEraser ? lastInkPreset : lastEraserPreset)
            select(target)
            emitToolSwitchFeedback("已切换：\(activePreset.title)")
        case .showColorPalette, .showInkAttributes:
            showSystemToolPicker.toggle()
            toolRevision += 1
            emitToolSwitchFeedback(showSystemToolPicker ? "已打开系统工具板" : "已关闭系统工具板")
        default:
            toggleEraser()
        }
    }

    private func toggleEraser() {
        let target: StudyPenPreset = activePreset.isEraser ? lastInkPreset : lastEraserPreset
        select(target)
        emitToolSwitchFeedback("已切换：\(activePreset.title)")
    }

    /// Invoked by Apple Pencil Pro Squeeze gesture.
    public func handlePencilProSqueeze() {
        showSystemToolPicker.toggle()
        toolRevision += 1
        emitToolSwitchFeedback(showSystemToolPicker ? "已打开系统工具板" : "已关闭系统工具板")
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

/// High-frequency 120Hz PencilKit canvas with palm rejection and Pencil-only drawing policy.
/// Uses an explicit `drawingRevision` token instead of serializing `PKDrawing.dataRepresentation()`
/// on every SwiftUI update, eliminating main-thread stuttering while writing.
public struct PencilCanvasRepresentable: UIViewRepresentable {
    @Binding public var drawing: PKDrawing
    public var drawingRevision: Int
    public let controller: PencilToolController
    public var canvasID: String = "overlay"
    public var isDarkPaper: Bool = false
    public var isInteractive: Bool = true
    public var onDrawingChanged: ((PKDrawing) -> Void)?
    public var onCanvasReady: ((PKCanvasView) -> Void)?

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
    }

    public func makeUIView(context: Context) -> PKCanvasView {
        let canvas = PKCanvasView()
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.drawing = drawing
        canvas.delegate = context.coordinator
        canvas.drawingPolicy = controller.allowFingerDrawing ? .anyInput : .pencilOnly
        canvas.tool = controller.activePreset.makePKTool(isDarkPaper: isDarkPaper)
        canvas.isUserInteractionEnabled = isInteractive
        canvas.alwaysBounceVertical = false
        canvas.showsVerticalScrollIndicator = false
        canvas.showsHorizontalScrollIndicator = false
        canvas.isScrollEnabled = false

        context.coordinator.canvasView = canvas
        context.coordinator.lastDrawingRevision = drawingRevision
        context.coordinator.lastToolRevision = controller.toolRevision
        context.coordinator.lastPreset = controller.activePreset
        context.coordinator.lastDarkPaper = isDarkPaper
        context.coordinator.lastAllowFinger = controller.allowFingerDrawing
        context.coordinator.lastToolPickerVisible = controller.showSystemToolPicker
        DispatchQueue.main.async { onCanvasReady?(canvas) }
        return canvas
    }

    public func updateUIView(_ canvas: PKCanvasView, context: Context) {
        let coord = context.coordinator
        coord.parent = self

        if canvas.isUserInteractionEnabled != isInteractive {
            canvas.isUserInteractionEnabled = isInteractive
        }

        if coord.lastAllowFinger != controller.allowFingerDrawing {
            coord.lastAllowFinger = controller.allowFingerDrawing
            canvas.drawingPolicy = controller.allowFingerDrawing ? .anyInput : .pencilOnly
        }

        if !controller.showSystemToolPicker && (coord.lastPreset != controller.activePreset || coord.lastDarkPaper != isDarkPaper || coord.lastToolRevision != controller.toolRevision) {
            coord.lastPreset = controller.activePreset
            coord.lastDarkPaper = isDarkPaper
            coord.lastToolRevision = controller.toolRevision
            canvas.tool = controller.activePreset.makePKTool(isDarkPaper: isDarkPaper)
        }

        if coord.lastDrawingRevision != drawingRevision {
            coord.lastDrawingRevision = drawingRevision
            coord.suppressDelegate = true
            canvas.drawing = drawing
            coord.suppressDelegate = false
        }

        if coord.lastToolPickerVisible != controller.showSystemToolPicker {
            coord.lastToolPickerVisible = controller.showSystemToolPicker
            coord.syncToolPicker(visible: controller.showSystemToolPicker, for: canvas)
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
        var lastPreset: StudyPenPreset?
        var lastDarkPaper: Bool = false
        var lastAllowFinger: Bool = false
        var lastToolPickerVisible: Bool = false

        init(parent: PencilCanvasRepresentable) {
            self.parent = parent
        }

        public func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
            let cid = parent.canvasID
            Task { @MainActor in
                parent.controller.activeCanvasID = cid
            }
        }

        public func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            guard !suppressDelegate else { return }
            let updated = canvasView.drawing
            parent.drawing = updated
            parent.onDrawingChanged?(updated)
        }

        func syncToolPicker(visible: Bool, for canvas: PKCanvasView) {
            if visible {
                if toolPicker == nil {
                    toolPicker = PKToolPicker()
                }
                toolPicker?.addObserver(canvas)
                toolPicker?.setVisible(true, forFirstResponder: canvas)
                if !canvas.isFirstResponder {
                    canvas.becomeFirstResponder()
                }
            } else if let picker = toolPicker {
                picker.setVisible(false, forFirstResponder: canvas)
                picker.removeObserver(canvas)
            }
        }
    }
}

/// Crisp GoodNotes-style paper background (Grid / Dot / Ruled / Blank) for SwiftUI previews.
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

/// Floating Apple HIG study pen toolbar optimized for Apple Pencil + iPadOS.
public struct StudyPencilToolbar: View {
    @Bindable public var controller: PencilToolController
    public var canUndo: Bool
    public var canRedo: Bool
    public var onUndo: () -> Void
    public var onRedo: () -> Void
    public var onClear: () -> Void
    public var onClearSecondary: (() -> Void)? = nil
    public var primaryClearTitle: String = "清空题面批注"
    public var secondaryClearTitle: String = "清空当前草稿页"
    public var showPaperPicker: Bool = false

    @Environment(\.colorScheme) private var colorScheme

    public init(
        controller: PencilToolController,
        canUndo: Bool = true,
        canRedo: Bool = true,
        onUndo: @escaping () -> Void,
        onRedo: @escaping () -> Void,
        onClear: @escaping () -> Void,
        onClearSecondary: (() -> Void)? = nil,
        primaryClearTitle: String = "清空题面批注",
        secondaryClearTitle: String = "清空当前草稿页",
        showPaperPicker: Bool = false
    ) {
        self.controller = controller
        self.canUndo = canUndo
        self.canRedo = canRedo
        self.onUndo = onUndo
        self.onRedo = onRedo
        self.onClear = onClear
        self.onClearSecondary = onClearSecondary
        self.primaryClearTitle = primaryClearTitle
        self.secondaryClearTitle = secondaryClearTitle
        self.showPaperPicker = showPaperPicker
    }

    public var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(StudyPenPreset.allCases) { preset in
                    let selected = controller.activePreset == preset && !controller.showSystemToolPicker
                    let selectedFg: Color = (preset == .blackFine && colorScheme == .dark) ? .black : .white
                    Button {
                        controller.select(preset)
                    } label: {
                        Image(systemName: preset.systemImage)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(selected ? selectedFg : preset.swatchColor)
                            .frame(width: 34, height: 32)
                            .background(
                                selected ? AnyShapeStyle(preset.swatchColor) : AnyShapeStyle(Color.primary.opacity(0.06)),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                    .help(preset.title)
                }

                Divider().frame(height: 20)

                Button {
                    controller.showSystemToolPicker.toggle()
                    controller.toolRevision += 1
                } label: {
                    Image(systemName: "paintpalette")
                        .font(.subheadline)
                        .foregroundStyle(controller.showSystemToolPicker ? .white : .primary)
                        .frame(width: 34, height: 32)
                        .background(
                            controller.showSystemToolPicker ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color.primary.opacity(0.06)),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .help("系统完整 Apple Pencil 工具板")

                Button {
                    controller.allowFingerDrawing.toggle()
                } label: {
                    Image(systemName: controller.allowFingerDrawing ? "hand.draw.fill" : "applepencil.tip")
                        .font(.subheadline)
                        .foregroundStyle(controller.allowFingerDrawing ? .white : .primary)
                        .frame(width: 34, height: 32)
                        .background(
                            controller.allowFingerDrawing ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color.primary.opacity(0.06)),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .help(controller.allowFingerDrawing ? "当前：单指书写、双指滑动缩放" : "当前：Apple Pencil 书写、单指滑动、双指缩放")

                if showPaperPicker {
                    Menu {
                        ForEach(ScratchpadPaperStyle.allCases) { style in
                            Button {
                                controller.paperStyle = style
                            } label: {
                                Label(style.title, systemImage: style.systemImage)
                            }
                        }
                    } label: {
                        Image(systemName: controller.paperStyle.systemImage)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .frame(width: 34, height: 32)
                            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .help("切换草稿纸样式")
                }

                Divider().frame(height: 20)

                Button(action: onUndo) {
                    Image(systemName: "arrow.uturn.backward")
                        .frame(width: 32, height: 32)
                }
                .disabled(!canUndo)

                Button(action: onRedo) {
                    Image(systemName: "arrow.uturn.forward")
                        .frame(width: 32, height: 32)
                }
                .disabled(!canRedo)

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
                            .frame(width: 32, height: 32)
                    }
                    .help("清空笔迹")
                } else {
                    Button(role: .destructive, action: onClear) {
                        Image(systemName: "trash")
                            .frame(width: 32, height: 32)
                    }
                    .help("清空当前页笔迹")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.75))
        .shadow(color: .black.opacity(0.10), radius: 8, y: 3)
    }
}
