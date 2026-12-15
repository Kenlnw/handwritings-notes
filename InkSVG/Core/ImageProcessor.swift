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

    static func cacheID(for id: String, base64: String) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        @inline(__always)
        func mix(_ byte: UInt8) {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        let utf8 = base64.utf8
        let count = utf8.count
        withUnsafeBytes(of: UInt64(count)) { raw in
            for b in raw { mix(b) }
        }
        let handled = utf8.withContiguousStorageIfAvailable { buf -> Bool in
            let n = buf.count
            guard n > 0 else { return true }
            let sampleLen = min(64, n)
            for i in 0..<sampleLen { mix(buf[i]) }
            let midStart = max(0, (n - sampleLen) / 2)
            for i in midStart..<min(n, midStart + sampleLen) { mix(buf[i]) }
            let tailStart = max(0, n - sampleLen)
            for i in tailStart..<n { mix(buf[i]) }
            return true
        } ?? false
        if !handled {
            for b in utf8.prefix(64) { mix(b) }
            for b in utf8.suffix(64) { mix(b) }
        }
        return "\(id)#\(String(hash, radix: 16))"
    }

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
        let srcPointSize = rawImage.size
        guard srcPointSize.width > 0, srcPointSize.height > 0 else { return nil }
        let srcScale = max(1.0, rawImage.scale)
        let srcSize = CGSize(width: srcPointSize.width * srcScale, height: srcPointSize.height * srcScale)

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
        guard let data = Data(base64Encoded: base64, options: .ignoreUnknownCharacters) else { return nil }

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
        guard let data = Data(base64Encoded: base64, options: .ignoreUnknownCharacters),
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
