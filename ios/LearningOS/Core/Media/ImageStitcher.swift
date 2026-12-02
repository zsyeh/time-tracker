import Foundation
import PencilKit
import Photos
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Native CoreGraphics stitcher and 1x-8x scaler for pasting crisp question crops
/// (with optional Apple Pencil overlay annotations) directly into GoodNotes,
/// Notability, Freeform, or iPadOS Split View via UIPasteboard and Drag & Drop.
public enum ImageStitcher {
    public static let maxPixelArea: CGFloat = 16_777_216 // 16MP safety cap (matches web)

    public static func stitchVertically(
        images: [UIImage],
        scaleMultiplier: CGFloat = 2.0,
        spacing: CGFloat = 12,
        backgroundColor: UIColor = .white
    ) -> UIImage? {
        guard !images.isEmpty else { return nil }
        let clampedScale = max(1.0, min(scaleMultiplier, 8.0))
        let baseWidth = images.map(\.size.width).max() ?? 0
        guard baseWidth > 0 else { return nil }

        let baseHeight = images.reduce(CGFloat(0)) { $0 + $1.size.height } + spacing * CGFloat(max(0, images.count - 1))
        var targetWidth = baseWidth * clampedScale
        var targetHeight = baseHeight * clampedScale

        let area = targetWidth * targetHeight
        if area > maxPixelArea {
            let ratio = sqrt(maxPixelArea / area)
            targetWidth = floor(targetWidth * ratio)
            targetHeight = floor(targetHeight * ratio)
        }
        guard targetWidth >= 1, targetHeight >= 1 else { return nil }

        let effectiveScale = targetWidth / baseWidth
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true

        let renderer = UIGraphicsImageRenderer(size: CGSize(width: targetWidth, height: targetHeight), format: format)
        return renderer.image { ctx in
            backgroundColor.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
            var y: CGFloat = 0
            for image in images {
                let w = image.size.width * effectiveScale
                let h = image.size.height * effectiveScale
                let x = (targetWidth - w) / 2.0
                image.draw(in: CGRect(x: x, y: y, width: w, height: h))
                y += h + spacing * effectiveScale
            }
        }
    }

    /// Composites an optional PencilKit overlay drawing on top of stitched question images.
    public static func compositeWithDrawing(
        baseImage: UIImage,
        overlayDrawing: PKDrawing?,
        canvasSize: CGSize
    ) -> UIImage {
        guard let drawing = overlayDrawing, !drawing.strokes.isEmpty, canvasSize.width > 0, canvasSize.height > 0 else {
            return baseImage
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let targetSize = baseImage.size
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        return renderer.image { _ in
            baseImage.draw(in: CGRect(origin: .zero, size: targetSize))
            // Force light trait collection so canonical dark ink (#111111) renders crisp black on white paper even in iPad Dark Mode.
            var inkImage: UIImage?
            UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                inkImage = drawing.image(from: CGRect(origin: .zero, size: canvasSize), scale: max(2.0, targetSize.width / canvasSize.width))
            }
            inkImage?.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }

    /// Renders a clean, AI-ready high-res image of the question + handwritten draft (or handwriting-only),
    /// tightly cropped to actual stroke bounds on a crisp light (or optional dark eye-care) background.
    public static func renderHandwrittenDraftImage(
        questionImages: [UIImage],
        drawing: PKDrawing,
        includeQuestionImages: Bool = true,
        canonicalWidth: CGFloat = 820.0,
        renderScale: CGFloat = 2.0,
        darkEyeCare: Bool = false
    ) -> UIImage? {
        let hasStrokes = !drawing.strokes.isEmpty
        let paperColor: UIColor = darkEyeCare ? ScanEyeCareFilter.darkPaperUIColor : .white
        let inkStyle: UIUserInterfaceStyle = darkEyeCare ? .dark : .light
        if !includeQuestionImages {
            guard hasStrokes else { return nil }
            let rawBounds = drawing.bounds
            guard !rawBounds.isNull, rawBounds.width > 0.5, rawBounds.height > 0.5 else { return nil }
            let cropRect = rawBounds.insetBy(dx: -24, dy: -24)
            var targetWidth = cropRect.width * renderScale
            var targetHeight = cropRect.height * renderScale
            let area = targetWidth * targetHeight
            if area > maxPixelArea {
                let ratio = sqrt(maxPixelArea / area)
                targetWidth = floor(targetWidth * ratio)
                targetHeight = floor(targetHeight * ratio)
            }
            guard targetWidth >= 1, targetHeight >= 1 else { return nil }
            let effectiveScale = targetWidth / cropRect.width

            let format = UIGraphicsImageRendererFormat()
            format.scale = 1.0
            format.opaque = true
            let renderer = UIGraphicsImageRenderer(size: CGSize(width: targetWidth, height: targetHeight), format: format)
            return renderer.image { ctx in
                paperColor.setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
                var inkImage: UIImage?
                UITraitCollection(userInterfaceStyle: inkStyle).performAsCurrent {
                    inkImage = drawing.image(from: cropRect, scale: effectiveScale)
                }
                inkImage?.draw(in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
            }
        }

        // Composite mode: question images + handwritten strokes tightly cropped at bottom
        guard !questionImages.isEmpty || hasStrokes else { return nil }
        let width = canonicalWidth
        var questionRects: [(UIImage, CGRect)] = []
        var y: CGFloat = 0
        for img in questionImages {
            let processed = darkEyeCare ? ScanEyeCareFilter.shared.processedImage(from: img, enabled: true) : img
            let aspect = processed.size.height / max(1, processed.size.width)
            let h = max(60, width * aspect)
            questionRects.append((processed, CGRect(x: 0, y: y, width: width, height: h)))
            y += h + 16
        }
        let inkMaxY: CGFloat = (!drawing.bounds.isNull && hasStrokes) ? drawing.bounds.maxY : 0
        let contentHeight = max(200, max(y, inkMaxY) + 28)

        var targetWidth = width * renderScale
        var targetHeight = contentHeight * renderScale
        let area = targetWidth * targetHeight
        if area > maxPixelArea {
            let ratio = sqrt(maxPixelArea / area)
            targetWidth = floor(targetWidth * ratio)
            targetHeight = floor(targetHeight * ratio)
        }
        guard targetWidth >= 1, targetHeight >= 1 else { return nil }
        let effectiveScale = targetWidth / width

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: targetWidth, height: targetHeight), format: format)
        return renderer.image { ctx in
            paperColor.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))

            for (img, rect) in questionRects {
                let scaled = CGRect(
                    x: rect.minX * effectiveScale,
                    y: rect.minY * effectiveScale,
                    width: rect.width * effectiveScale,
                    height: rect.height * effectiveScale
                )
                img.draw(in: scaled)
            }

            if hasStrokes {
                var inkImage: UIImage?
                UITraitCollection(userInterfaceStyle: inkStyle).performAsCurrent {
                    inkImage = drawing.image(from: CGRect(x: 0, y: 0, width: width, height: contentHeight), scale: effectiveScale)
                }
                inkImage?.draw(in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
            }
        }
    }

    /// Creates an asynchronous iPadOS Drag & Drop `NSItemProvider` for dragging an annotated
    /// question composite (with optional scratchpad pages) or clean question image straight into
    /// GoodNotes / Notes / Freeform via Split View.
    public static func makeQuestionDragItemProvider(
        questionImages: [UIImage],
        overlayDrawing: PKDrawing? = nil,
        scratchpadDrawings: [PKDrawing] = [],
        questionLabel: String = "question",
        includeOverlay: Bool = true,
        darkEyeCare: Bool = false,
        scaleMultiplier: CGFloat = 2.0
    ) -> NSItemProvider {
        let provider = NSItemProvider()
        let safeName = questionLabel
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: " ", with: "_")
        let nonEmptyScratchpads = scratchpadDrawings.filter { !$0.strokes.isEmpty }
        let hasAnyInk = (overlayDrawing?.strokes.isEmpty == false) || !nonEmptyScratchpads.isEmpty
        let suffix = (includeOverlay && hasAnyInk) ? "annotated" : "clean"
        provider.suggestedName = "\(safeName)-\(suffix)"
        let drawingSnapshot = overlayDrawing ?? PKDrawing()
        provider.registerDataRepresentation(forTypeIdentifier: UTType.png.identifier, visibility: .all) { completion in
            DispatchQueue.global(qos: .userInitiated).async {
                let clampedScale = max(1.0, min(4.0, scaleMultiplier))
                let bgColor: UIColor = darkEyeCare ? ScanEyeCareFilter.darkPaperUIColor : .white
                var pages: [UIImage] = []

                if includeOverlay && (!drawingSnapshot.strokes.isEmpty || !questionImages.isEmpty) {
                    if let primary = Self.renderHandwrittenDraftImage(
                        questionImages: questionImages,
                        drawing: drawingSnapshot,
                        includeQuestionImages: !questionImages.isEmpty,
                        canonicalWidth: 820.0,
                        renderScale: clampedScale,
                        darkEyeCare: darkEyeCare
                    ) {
                        pages.append(primary)
                    }
                    for sp in nonEmptyScratchpads {
                        if let spImg = Self.renderHandwrittenDraftImage(
                            questionImages: [],
                            drawing: sp,
                            includeQuestionImages: false,
                            canonicalWidth: 820.0,
                            renderScale: clampedScale,
                            darkEyeCare: darkEyeCare
                        ) {
                            pages.append(spImg)
                        }
                    }
                } else {
                    let sourceImages = darkEyeCare
                        ? questionImages.map { ScanEyeCareFilter.shared.processedImage(from: $0, enabled: true) }
                        : questionImages
                    if let stitched = Self.stitchVertically(images: sourceImages, scaleMultiplier: scaleMultiplier, backgroundColor: bgColor) {
                        pages.append(stitched)
                    }
                }

                let finalImage: UIImage?
                if pages.count <= 1 {
                    finalImage = pages.first
                } else {
                    finalImage = Self.stitchVertically(images: pages, scaleMultiplier: 1.0, spacing: 18, backgroundColor: bgColor)
                }
                completion(finalImage?.pngData(), nil)
            }
            return nil
        }
        return provider
    }

    /// Convenience overload accepting `scale:` parameter label.
    public static func makeQuestionDragItemProvider(
        questionImages: [UIImage],
        overlayDrawing: PKDrawing? = nil,
        scratchpadDrawings: [PKDrawing] = [],
        questionLabel: String = "question",
        includeOverlay: Bool = true,
        darkEyeCare: Bool = false,
        scale: CGFloat
    ) -> NSItemProvider {
        makeQuestionDragItemProvider(
            questionImages: questionImages,
            overlayDrawing: overlayDrawing,
            scratchpadDrawings: scratchpadDrawings,
            questionLabel: questionLabel,
            includeOverlay: includeOverlay,
            darkEyeCare: darkEyeCare,
            scaleMultiplier: scale
        )
    }

    @MainActor
    public static func copyToPasteboard(image: UIImage) {
        if let png = image.pngData() {
            UIPasteboard.general.setData(png, forPasteboardType: UTType.png.identifier)
        } else {
            UIPasteboard.general.image = image
        }
    }

    public enum PhotoExportError: LocalizedError {
        case permissionDenied

        public var errorDescription: String? {
            switch self {
            case .permissionDenied:
                return "未授予相册写入权限，请在系统设置中允许 Learning OS 添加照片"
            }
        }
    }

    public static func saveToPhotoLibrary(image: UIImage) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw PhotoExportError.permissionDenied
        }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAsset(from: image)
        }
    }
}

/// Lazy Transferable wrapper so stitching/PNG encoding ONLY executes when a user
/// actually begins an iPadOS Drag & Drop gesture (never during SwiftUI body layout!).
public struct DraggableQuestionImage: Transferable {
    private let renderProvider: @Sendable () -> Data

    public init(image: UIImage) {
        self.renderProvider = { image.pngData() ?? Data() }
    }

    public init(
        images: [UIImage],
        overlayDrawing: PKDrawing? = nil,
        includeOverlay: Bool = true,
        darkEyeCare: Bool = false,
        scaleMultiplier: CGFloat
    ) {
        let drawingSnapshot = overlayDrawing ?? PKDrawing()
        self.renderProvider = {
            let rendered: UIImage?
            if includeOverlay && !drawingSnapshot.strokes.isEmpty {
                rendered = ImageStitcher.renderHandwrittenDraftImage(
                    questionImages: images,
                    drawing: drawingSnapshot,
                    includeQuestionImages: !images.isEmpty,
                    canonicalWidth: 820.0,
                    renderScale: max(1.0, min(4.0, scaleMultiplier)),
                    darkEyeCare: darkEyeCare
                )
            } else {
                rendered = ImageStitcher.stitchVertically(images: images, scaleMultiplier: scaleMultiplier)
            }
            return rendered?.pngData() ?? Data()
        }
    }

    public static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { item in
            item.renderProvider()
        }
    }
}
