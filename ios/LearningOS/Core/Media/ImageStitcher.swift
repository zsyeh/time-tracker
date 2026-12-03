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
            let inkImage = drawing.image(from: CGRect(origin: .zero, size: canvasSize), scale: max(2.0, targetSize.width / canvasSize.width))
            inkImage.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }

    /// Renders a clean, AI-ready high-res image of the question + handwritten draft (or handwriting-only),
    /// tightly cropped to actual stroke bounds on a crisp light background.
    public static func renderHandwrittenDraftImage(
        questionImages: [UIImage],
        drawing: PKDrawing,
        includeQuestionImages: Bool = true,
        canonicalWidth: CGFloat = 820.0,
        renderScale: CGFloat = 2.0
    ) -> UIImage? {
        let hasStrokes = !drawing.strokes.isEmpty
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
                UIColor.white.setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
                var inkImage: UIImage?
                UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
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
            let aspect = img.size.height / max(1, img.size.width)
            let h = max(60, width * aspect)
            questionRects.append((img, CGRect(x: 0, y: y, width: width, height: h)))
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
            UIColor.white.setFill()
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
                UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                    inkImage = drawing.image(from: CGRect(x: 0, y: 0, width: width, height: contentHeight), scale: effectiveScale)
                }
                inkImage?.draw(in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
            }
        }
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

    public init(images: [UIImage], scaleMultiplier: CGFloat) {
        self.renderProvider = {
            guard let stitched = ImageStitcher.stitchVertically(images: images, scaleMultiplier: scaleMultiplier) else {
                return Data()
            }
            return stitched.pngData() ?? Data()
        }
    }

    public static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { item in
            item.renderProvider()
        }
    }
}
