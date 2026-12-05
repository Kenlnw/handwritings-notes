import CoreGraphics
import UIKit

enum ImageProcessor {
    struct ProcessedImage {
        let mimeType: String
        let base64Data: String
        let pixelSize: CGSize
    }

    static func process(
        _ rawImage: UIImage,
        maxDimension: CGFloat = 1600,
        jpegQuality: CGFloat = 0.82
    ) -> ProcessedImage? {
        let srcSize = rawImage.size
        guard srcSize.width > 0, srcSize.height > 0 else { return nil }

        let maxSide = max(srcSize.width, srcSize.height)
        let scaleFactor = maxSide > maxDimension ? (maxDimension / maxSide) : 1.0
        let targetSize = CGSize(
            width: max(1, round(srcSize.width * scaleFactor)),
            height: max(1, round(srcSize.height * scaleFactor))
        )

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        let resized = renderer.image { _ in
            rawImage.draw(in: CGRect(origin: .zero, size: targetSize))
        }

        if hasVisibleTransparency(resized), let pngData = resized.pngData() {
            return ProcessedImage(
                mimeType: "image/png",
                base64Data: pngData.base64EncodedString(),
                pixelSize: targetSize
            )
        }

        guard let jpegData = resized.jpegData(compressionQuality: jpegQuality) else {
            guard let pngData = resized.pngData() else { return nil }
            return ProcessedImage(
                mimeType: "image/png",
                base64Data: pngData.base64EncodedString(),
                pixelSize: targetSize
            )
        }

        return ProcessedImage(
            mimeType: "image/jpeg",
            base64Data: jpegData.base64EncodedString(),
            pixelSize: targetSize
        )
    }

    static func decode(base64: String) -> UIImage? {
        let cleaned = base64.components(separatedBy: .whitespacesAndNewlines).joined()
        guard let data = Data(base64Encoded: cleaned),
              let img = UIImage(data: data) else { return nil }
        return img.preparingForDisplay() ?? img
    }

    /// Distinguishes genuinely transparent PNGs from opaque iPad screenshots that carry an unused alpha channel.
    private static func hasVisibleTransparency(_ image: UIImage) -> Bool {
        guard let cg = image.cgImage else { return false }
        let alpha = cg.alphaInfo
        if alpha == .none || alpha == .noneSkipFirst || alpha == .noneSkipLast {
            return false
        }

        let sampleSize = 32
        var pixels = [UInt8](repeating: 255, count: sampleSize * sampleSize * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

        guard let ctx = CGContext(
            data: &pixels,
            width: sampleSize,
            height: sampleSize,
            bitsPerComponent: 8,
            bytesPerRow: sampleSize * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return false
        }

        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: sampleSize, height: sampleSize))
        for i in stride(from: 3, to: pixels.count, by: 4) {
            if pixels[i] < 250 {
                return true
            }
        }
        return false
    }
}
