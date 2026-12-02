import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import SwiftUI
import UIKit

/// Display filter mode for white-background scanned question & answer sheets.
public enum ScanEyeCareMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case off
    case autoDark
    case alwaysDark

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .off: return "原图白底"
        case .autoDark: return "跟随深色护眼"
        case .alwaysDark: return "始终深色护眼"
        }
    }

    public var shortTitle: String {
        switch self {
        case .off: return "原图"
        case .autoDark: return "自动护眼"
        case .alwaysDark: return "深色纸"
        }
    }

    public var systemImage: String {
        switch self {
        case .off: return "sun.max"
        case .autoDark: return "circle.lefthalf.filled"
        case .alwaysDark: return "moon.stars.fill"
        }
    }

    public func isDarkPaperEffective(systemIsDark: Bool) -> Bool {
        switch self {
        case .off: return false
        case .autoDark: return systemIsDark
        case .alwaysDark: return true
        }
    }

    public func isEnabled(for colorScheme: ColorScheme) -> Bool {
        isDarkPaperEffective(systemIsDark: colorScheme == .dark)
    }
}

/// GPU-accelerated CoreImage smart invert filter for scanned question papers.
/// Turns glaring white scan paper into soft dark slate (`#1C1C1E`) and crisp `#EDF0F5` text,
/// while applying a 180-degree hue rotation so red/blue/green annotations retain their true hues.
public final class ScanEyeCareFilter: @unchecked Sendable {
    public static let shared = ScanEyeCareFilter()

    /// Matching dark slate card surface (`#1C1C1E`) for seamless edges around filtered scans.
    public static let darkPaperUIColor = UIColor(red: 28.0 / 255.0, green: 28.0 / 255.0, blue: 30.0 / 255.0, alpha: 1.0)

    private let context: CIContext
    private let cache: NSCache<NSString, UIImage>

    private init() {
        self.context = CIContext(options: [
            .useSoftwareRenderer: false,
            .cacheIntermediates: false
        ])
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 48
        cache.totalCostLimit = 96 * 1024 * 1024
        self.cache = cache
    }

    public func processedImage(from image: UIImage, enabled: Bool) -> UIImage {
        guard enabled else { return image }
        let key = cacheKey(for: image)
        if let cached = cache.object(forKey: key) {
            return cached
        }
        guard let output = applySmartDarkInvert(to: image) else {
            return image
        }
        let cost = Int(output.size.width * output.size.height * output.scale * output.scale * 4)
        cache.setObject(output, forKey: key, cost: max(1, cost))
        return output
    }

    public func clearCache() {
        cache.removeAllObjects()
    }

    private func cacheKey(for image: UIImage) -> NSString {
        let ptr = Unmanaged.passUnretained(image).toOpaque()
        let cgPtr = image.cgImage.map { "\(Unmanaged.passUnretained($0).toOpaque())" } ?? "nocg"
        let w = Int(image.size.width * image.scale)
        let h = Int(image.size.height * image.scale)
        return "\(ptr)-\(cgPtr)-\(w)x\(h)-\(image.imageOrientation.rawValue)" as NSString
    }

    private func applySmartDarkInvert(to image: UIImage) -> UIImage? {
        guard let ciInput = CIImage(image: image) else { return nil }

        // 1. Invert luminance (white paper -> dark, black ink -> light)
        let invert = CIFilter.colorInvert()
        invert.inputImage = ciInput
        guard let inverted = invert.outputImage else { return nil }

        // 2. Rotate hue by pi so red/blue/green ink keeps its natural hue after RGB inversion
        let hue = CIFilter.hueAdjust()
        hue.inputImage = inverted
        hue.angle = Float.pi
        guard let hueRestored = hue.outputImage else { return nil }

        // 3. Soften pure black paper (#000 -> #1C1C1E ~ 0.11) and pure white text (#FFF -> #EDF0F5 ~ 0.93)
        let matrix = CIFilter.colorMatrix()
        matrix.inputImage = hueRestored
        matrix.rVector = CIVector(x: 0.82, y: 0, z: 0, w: 0)
        matrix.gVector = CIVector(x: 0, y: 0.82, z: 0, w: 0)
        matrix.bVector = CIVector(x: 0, y: 0, z: 0.83, w: 0)
        matrix.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
        matrix.biasVector = CIVector(x: 0.11, y: 0.11, z: 0.118, w: 0)

        guard let finalCI = matrix.outputImage,
              let cgImage = context.createCGImage(finalCI, from: ciInput.extent) else {
            return nil
        }
        return UIImage(cgImage: cgImage, scale: image.scale, orientation: image.imageOrientation)
    }
}
