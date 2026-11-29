import Foundation
import PencilKit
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

    @MainActor
    public static func copyToPasteboard(image: UIImage) {
        if let png = image.pngData() {
            UIPasteboard.general.setData(png, forPasteboardType: UTType.png.identifier)
        } else {
            UIPasteboard.general.image = image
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
