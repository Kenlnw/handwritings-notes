import CoreGraphics
import ImageIO
import UIKit

enum ImageProcessor {
    struct ProcessedImage {
        let mimeType: String
        let base64Data: String
        let pixelSize: CGSize
        let previewImage: UIImage
    }

    static let decodeQueue = DispatchQueue(label: "com.inksvg.imageDecode", qos: .userInitiated)
    static let lodBuckets = [384, 800, 1600]

    private static let imageCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 120 * 1024 * 1024
        cache.countLimit = 64
        return cache
    }()

    static func bucket(forScreenMaxPixels px: CGFloat) -> Int {
        if px <= 384 { return 384 }
        if px <= 800 { return 800 }
        return 1600
    }

    static func cachedImage(id: String, bucket: Int) -> UIImage? {
        imageCache.object(forKey: "\(id)@\(bucket)" as NSString)
    }

    static func bestCachedImage(id: String) -> (image: UIImage, bucket: Int)? {
        for b in lodBuckets.reversed() {
            if let img = cachedImage(id: id, bucket: b) {
                return (img, b)
            }
        }
        return nil
    }

    static func storeImage(_ image: UIImage, id: String, bucket: Int) {
        let pxW = max(1, Int(image.size.width * image.scale))
        let pxH = max(1, Int(image.size.height * image.scale))
        let cost = pxW * pxH * 4
        imageCache.setObject(image, forKey: "\(id)@\(bucket)" as NSString, cost: cost)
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
                pixelSize: targetSize,
                previewImage: resized
            )
        }

        guard let jpegData = resized.jpegData(compressionQuality: jpegQuality) else {
            guard let pngData = resized.pngData() else { return nil }
            return ProcessedImage(
                mimeType: "image/png",
                base64Data: pngData.base64EncodedString(),
                pixelSize: targetSize,
                previewImage: resized
            )
        }

        return ProcessedImage(
            mimeType: "image/jpeg",
            base64Data: jpegData.base64EncodedString(),
            pixelSize: targetSize,
            previewImage: resized
        )
    }

    static func decodeThumbnail(base64: String, maxPixelSize: Int) -> UIImage? {
        let cleaned = base64.rangeOfCharacter(from: .whitespacesAndNewlines) != nil
            ? base64.components(separatedBy: .whitespacesAndNewlines).joined()
            : base64
        guard let data = Data(base64Encoded: cleaned) else { return nil }

        if let source = CGImageSourceCreateWithData(data as CFData, nil) {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
            ]
            if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                return UIImage(cgImage: cgImage)
            }
        }

        guard let img = UIImage(data: data) else { return nil }
        return img.preparingForDisplay() ?? img
    }

    static func decode(base64: String) -> UIImage? {
        let cleaned = base64.rangeOfCharacter(from: .whitespacesAndNewlines) != nil
            ? base64.components(separatedBy: .whitespacesAndNewlines).joined()
            : base64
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
