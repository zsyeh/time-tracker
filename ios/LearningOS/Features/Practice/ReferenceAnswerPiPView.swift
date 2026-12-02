import PencilKit
import SwiftUI
import UIKit

/// Display modes for viewing standard answers without interrupting Apple Pencil handwriting.
public enum ReferenceAnswerDisplayMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case floatingPiP
    case rightSplit
    case bottomSplit

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .floatingPiP: return "悬浮小窗"
        case .rightSplit: return "右侧分屏"
        case .bottomSplit: return "底部展开"
        }
    }

    public var systemImage: String {
        switch self {
        case .floatingPiP: return "pip"
        case .rightSplit: return "rectangle.split.2x1"
        case .bottomSplit: return "rectangle.split.1x2"
        }
    }
}

/// Reusable answer content surface with independent zoom scale, eye-care smart invert,
/// and pinch-zoomable KaTeX Markdown rendering (zero cramped 130pt height caps).
public struct ReferenceAnswerContentView: View {
    public let answerImages: [UIImage]
    public let answerMarkdown: String?
    public let isLoadingAnswerImages: Bool
    @Bindable public var pencilController: PencilToolController
    @Binding public var answerZoomScale: CGFloat
    @Binding public var zoomCommandRevision: Int

    @State private var selectedTab: Int = 0 // 0 = images, 1 = markdown
    @State private var measuredMarkdownHeight: CGFloat = 240
    @Environment(\.colorScheme) private var colorScheme

    public init(
        answerImages: [UIImage],
        answerMarkdown: String?,
        isLoadingAnswerImages: Bool,
        pencilController: PencilToolController,
        answerZoomScale: Binding<CGFloat>,
        zoomCommandRevision: Binding<Int>
    ) {
        self.answerImages = answerImages
        self.answerMarkdown = answerMarkdown
        self.isLoadingAnswerImages = isLoadingAnswerImages
        self.pencilController = pencilController
        self._answerZoomScale = answerZoomScale
        self._zoomCommandRevision = zoomCommandRevision
    }

    private var hasMarkdown: Bool {
        !(answerMarkdown?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    private var hasBoth: Bool {
        !answerImages.isEmpty && hasMarkdown
    }

    public var body: some View {
        VStack(spacing: 0) {
            if hasBoth {
                Picker("解析内容", selection: $selectedTab) {
                    Text("解析图 (\(answerImages.count))").tag(0)
                    Text("文字推导").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                Divider()
            }

            if isLoadingAnswerImages && answerImages.isEmpty && !hasMarkdown {
                ProgressView("加载答案解析…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !answerImages.isEmpty && (!hasBoth || selectedTab == 0) {
                AnnotatedQuestionCanvas(
                    images: answerImages,
                    overlayDrawing: .constant(PKDrawing()),
                    drawingRevision: 0,
                    controller: pencilController,
                    externalZoomMultiplier: answerZoomScale,
                    externalZoomCommandRevision: zoomCommandRevision,
                    minimumZoomMultiplier: 0.5,
                    bottomContentInset: 24,
                    allowDrawing: false,
                    isActiveSurface: false,
                    infiniteVerticalWriting: false,
                    isDarkBackground: colorScheme == .dark,
                    onZoomMultiplierChanged: { mult in
                        answerZoomScale = max(0.5, min(3.5, mult))
                    },
                    onOverlayChanged: { _ in }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let md = answerMarkdown, hasMarkdown {
                ScrollView {
                    KaTeXMarkdownView(
                        markdown: md,
                        fontSize: 15,
                        zoomScale: answerZoomScale,
                        enablePinchZoom: true,
                        onContentHeightChange: { h in
                            if h > 40 {
                                measuredMarkdownHeight = h
                            }
                        }
                    )
                    .frame(minHeight: max(220, measuredMarkdownHeight))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
            } else {
                ContentUnavailableView(
                    "暂无答案解析",
                    systemImage: "doc.text.magnifyingglass",
                    description: Text("本题暂未收录解析图片或文字推导。")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

/// Non-modal floating PiP Reference Answer window for iPadOS.
/// - Draggable header with safe-area clamping
/// - Resizable bottom-right corner handle (280x220 ... 640x740) + S / M / L / Collapsed pill
/// - Translucent opacity toggle (100% / 78%)
/// - 1-tap "红笔订正" shortcut switching active pen to red while keeping the main PKCanvasView focused!
public struct ReferenceAnswerPiPView: View {
    public let containerSize: CGSize
    public let answerImages: [UIImage]
    public let answerMarkdown: String?
    public let isLoadingAnswerImages: Bool
    @Bindable public var pencilController: PencilToolController
    @Binding public var displayMode: ReferenceAnswerDisplayMode
    public let onClose: () -> Void

    @State private var cardSize: CGSize = CGSize(width: 400, height: 340)
    @State private var positionOffset: CGSize = .zero
    @State private var dragBaseOffset: CGSize = .zero
    @State private var resizeBaseSize: CGSize = CGSize(width: 400, height: 340)
    @State private var isCollapsedPill: Bool = false
    @State private var isTranslucent: Bool = false
    @State private var answerZoomScale: CGFloat = 1.0
    @State private var zoomCommandRevision: Int = 0

    public init(
        containerSize: CGSize,
        answerImages: [UIImage],
        answerMarkdown: String?,
        isLoadingAnswerImages: Bool,
        pencilController: PencilToolController,
        displayMode: Binding<ReferenceAnswerDisplayMode>,
        onClose: @escaping () -> Void
    ) {
        self.containerSize = containerSize
        self.answerImages = answerImages
        self.answerMarkdown = answerMarkdown
        self.isLoadingAnswerImages = isLoadingAnswerImages
        self.pencilController = pencilController
        self._displayMode = displayMode
        self.onClose = onClose
    }

    private var clampedSize: CGSize {
        let maxW = max(280, min(640, containerSize.width - 28))
        let maxH = max(220, min(740, containerSize.height - 96))
        return CGSize(
            width: min(maxW, max(280, cardSize.width)),
            height: min(maxH, max(220, cardSize.height))
        )
    }

    public var body: some View {
        Group {
            if isCollapsedPill {
                collapsedPill
            } else {
                floatingCard
            }
        }
        .offset(positionOffset)
        .onAppear {
            if positionOffset == .zero {
                let defaultW = min(440, max(300, containerSize.width * 0.42))
                let defaultH = min(400, max(260, containerSize.height * 0.48))
                cardSize = CGSize(width: defaultW, height: defaultH)
                resizeBaseSize = cardSize
            }
        }
    }

    private var collapsedPill: some View {
        HStack(spacing: 8) {
            Button {
                Haptics.light()
                withAnimation(.spring(response: 0.25, dampingFraction: 0.84)) {
                    isCollapsedPill = false
                }
            } label: {
                Label("展开参考答案", systemImage: "lightbulb.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
            }
            .buttonStyle(.plain)

            Divider().frame(height: 14)

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.8))
        .shadow(color: Color.black.opacity(0.18), radius: 12, y: 4)
        .gesture(dragGesture)
        .ipadHover(.lift)
    }

    private var floatingCard: some View {
        let size = clampedSize
        return VStack(spacing: 0) {
            // Draggable Title Bar
            HStack(spacing: 6) {
                Image(systemName: "line.3.horizontal")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)

                Label("参考答案", systemImage: "lightbulb.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                // 1-tap Red Correction Pen button
                Button {
                    activateRedCorrectionPen()
                } label: {
                    HStack(spacing: 3) {
                        Circle().fill(Color.red).frame(width: 7, height: 7)
                        Text("红笔订正")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(.red)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.red.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .ipadHover()
                .help("一键切换红笔在原题草稿上订正")

                // Independent zoom controls
                HStack(spacing: 2) {
                    Button {
                        adjustZoom(by: -0.15)
                    } label: {
                        Image(systemName: "minus")
                            .font(.system(size: 10, weight: .bold))
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.plain)
                    Text("\(Int((answerZoomScale * 100).rounded()))%")
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 30)
                    Button {
                        adjustZoom(by: 0.15)
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 10, weight: .bold))
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.plain)
                }
                .background(Color.primary.opacity(0.06), in: Capsule())

                // Layout & Opacity menu
                Menu {
                    Section("对照布局") {
                        ForEach(ReferenceAnswerDisplayMode.allCases) { mode in
                            Button {
                                Haptics.selection()
                                withAnimation(.snappy(duration: 0.22)) {
                                    displayMode = mode
                                }
                            } label: {
                                if displayMode == mode {
                                    Label("\(mode.title)（当前）", systemImage: "checkmark")
                                } else {
                                    Label(mode.title, systemImage: mode.systemImage)
                                }
                            }
                        }
                    }
                    Section("窗口尺寸") {
                        Button("小窗 (S)") { setPresetSize(width: 320, height: 260) }
                        Button("标准 (M)") { setPresetSize(width: 440, height: 380) }
                        Button("大窗 (L)") { setPresetSize(width: 580, height: 520) }
                    }
                    Divider()
                    Button {
                        isTranslucent.toggle()
                    } label: {
                        Label(isTranslucent ? "恢复不透明背景" : "半透明防遮挡 (78%)", systemImage: "circle.lefthalf.filled")
                    }
                    Button {
                        withAnimation(.snappy) { isCollapsedPill = true }
                    } label: {
                        Label("收起为悬浮胶囊", systemImage: "arrow.down.right.and.arrow.up.left")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                }
                .ipadHover()

                Button {
                    Haptics.light()
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(Color.primary.opacity(0.07), in: Circle())
                }
                .buttonStyle(.plain)
                .ipadHover()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(.bar)
            .contentShape(Rectangle())
            .gesture(dragGesture)

            Divider()

            ReferenceAnswerContentView(
                answerImages: answerImages,
                answerMarkdown: answerMarkdown,
                isLoadingAnswerImages: isLoadingAnswerImages,
                pencilController: pencilController,
                answerZoomScale: $answerZoomScale,
                zoomCommandRevision: $zoomCommandRevision
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: size.width, height: size.height)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.9)
        )
        .overlay(alignment: .bottomTrailing) {
            // Corner resize grip
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.secondary)
                .frame(width: 26, height: 26)
                .background(.ultraThinMaterial, in: Circle())
                .padding(6)
                .gesture(resizeGesture)
        }
        .opacity(isTranslucent ? 0.78 : 1.0)
        .shadow(color: Color.black.opacity(0.22), radius: 20, x: 0, y: 8)
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                let proposedX = dragBaseOffset.width + value.translation.width
                let proposedY = dragBaseOffset.height + value.translation.height
                let halfW = max(80, (containerSize.width - clampedSize.width) * 0.5 + 36)
                let halfH = max(80, (containerSize.height - clampedSize.height) * 0.5 + 24)
                positionOffset = CGSize(
                    width: min(halfW, max(-halfW, proposedX)),
                    height: min(halfH, max(-halfH, proposedY))
                )
            }
            .onEnded { _ in
                dragBaseOffset = positionOffset
            }
    }

    private var resizeGesture: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                let w = resizeBaseSize.width + value.translation.width
                let h = resizeBaseSize.height + value.translation.height
                cardSize = CGSize(
                    width: min(640, max(280, w)),
                    height: min(740, max(220, h))
                )
            }
            .onEnded { _ in
                resizeBaseSize = clampedSize
            }
    }

    private func setPresetSize(width: CGFloat, height: CGFloat) {
        Haptics.selection()
        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
            cardSize = CGSize(width: width, height: height)
            resizeBaseSize = cardSize
        }
    }

    private func adjustZoom(by delta: CGFloat) {
        answerZoomScale = max(0.5, min(3.5, (answerZoomScale + delta)))
        zoomCommandRevision += 1
        Haptics.selection()
    }

    private func activateRedCorrectionPen() {
        if pencilController.presets.contains(where: { $0.id == "preset-red-correction" }) {
            pencilController.activeShapeMode = nil
            pencilController.selectPreset(id: "preset-red-correction")
        } else if let redPreset = pencilController.presets.first(where: {
            $0.colorHex.uppercased().hasPrefix("#D") || $0.colorHex.uppercased().hasPrefix("#E") || $0.colorHex.uppercased().hasPrefix("#F")
        }) {
            pencilController.activeShapeMode = nil
            pencilController.selectPreset(id: redPreset.id)
        }
        pencilController.emitShapeFeedback("已切至红笔订正")
        Haptics.selection()
    }
}
