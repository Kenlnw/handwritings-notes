import CoreGraphics
import Foundation
import PDFKit
import UIKit

enum PDFCodecError: Error {
    case unreadable
    case locked
    case writeFailed
}

enum PDFAnnotationCodec {
    private static let tagPrefix = "InkSVG|"
    private static let opacityKey = PDFAnnotationKey(rawValue: "/CA")

    static func isInkSVGAnnotation(_ annotation: PDFAnnotation) -> Bool {
        annotation.userName?.hasPrefix(tagPrefix) == true
    }

    private static func makeTag(kind: String, id: String) -> String {
        "\(tagPrefix)\(kind)|\(id)"
    }

    private static func parseTag(_ userName: String?) -> (kind: String, id: String)? {
        guard let userName, userName.hasPrefix(tagPrefix) else { return nil }
        let rest = userName.dropFirst(tagPrefix.count)
        let parts = rest.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
        guard !parts.isEmpty else { return nil }
        let kind = String(parts[0])
        let rawID = parts.count > 1 ? String(parts[1]) : ""
        let id = rawID.isEmpty ? ShortID.generate() : rawID
        return (kind, id)
    }

    static func displaySize(for page: PDFPage) -> CGSize {
        let box = page.bounds(for: .cropBox)
        let rot = ((page.rotation % 360) + 360) % 360
        if rot == 90 || rot == 270 {
            return CGSize(width: max(1, box.height), height: max(1, box.width))
        }
        return CGSize(width: max(1, box.width), height: max(1, box.height))
    }

    static func pdfToWorldTransform(for page: PDFPage, pageRect: CGRect) -> CGAffineTransform {
        let disp = displaySize(for: page)
        let pageToDisplay = page.transform(for: .cropBox)
        let displayToWorld = CGAffineTransform(
            a: 1,
            b: 0,
            c: 0,
            d: -1,
            tx: pageRect.minX,
            ty: pageRect.minY + disp.height
        )
        return pageToDisplay.concatenating(displayToWorld)
    }

    static func worldToPDFTransform(for page: PDFPage, pageRect: CGRect) -> CGAffineTransform {
        pdfToWorldTransform(for: page, pageRect: pageRect).inverted()
    }

    private static func transformRectBounds(_ rect: CGRect, using t: CGAffineTransform) -> CGRect {
        let corners = [
            CGPoint(x: rect.minX, y: rect.minY).applying(t),
            CGPoint(x: rect.maxX, y: rect.minY).applying(t),
            CGPoint(x: rect.maxX, y: rect.maxY).applying(t),
            CGPoint(x: rect.minX, y: rect.maxY).applying(t)
        ]
        var minX = CGFloat.infinity
        var minY = CGFloat.infinity
        var maxX = -CGFloat.infinity
        var maxY = -CGFloat.infinity
        for p in corners {
            if p.x < minX { minX = p.x }
            if p.y < minY { minY = p.y }
            if p.x > maxX { maxX = p.x }
            if p.y > maxY { maxY = p.y }
        }
        guard minX.isFinite else { return .zero }
        return CGRect(x: minX, y: minY, width: max(1, maxX - minX), height: max(1, maxY - minY))
    }

    private static func alphaOfColor(_ color: UIColor) -> CGFloat {
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 1
        if color.getRed(&r, green: &g, blue: &b, alpha: &a) {
            return a
        }
        return color.cgColor.alpha
    }

    private static func extractVertices(from cgPath: CGPath) -> [CGPoint] {
        var pts: [CGPoint] = []
        cgPath.applyWithBlock { elementPtr in
            let el = elementPtr.pointee
            switch el.type {
            case .moveToPoint, .addLineToPoint:
                pts.append(el.points[0])
            case .addQuadCurveToPoint:
                pts.append(el.points[1])
            case .addCurveToPoint:
                pts.append(el.points[2])
            case .closeSubpath:
                break
            @unknown default:
                break
            }
        }
        return pts
    }

    static func read(from url: URL) throws -> NoteDocument {
        guard let pdfDoc = PDFDocument(url: url) else {
            throw PDFCodecError.unreadable
        }
        if pdfDoc.isLocked {
            throw PDFCodecError.locked
        }

        let count = pdfDoc.pageCount
        var sizes: [CGSize] = []
        sizes.reserveCapacity(count)
        for idx in 0..<count {
            if let page = pdfDoc.page(at: idx) {
                sizes.append(displaySize(for: page))
            }
        }
        let layout = PageLayout.fromPageSizes(sizes)
        var elements: [CanvasElement] = []

        for pageIdx in 0..<count {
            guard let page = pdfDoc.page(at: pageIdx) else { continue }
            let pageRect = layout.pageRect(for: pageIdx)
            let pdfToWorld = pdfToWorldTransform(for: page, pageRect: pageRect)

            for ann in page.annotations {
                guard let tag = parseTag(ann.userName) else { continue }
                switch tag.kind {
                case "pen", "hl":
                    let isHL = tag.kind == "hl"
                    let paths = ann.paths ?? []
                    var worldPoints: [CGPoint] = []
                    for bez in paths {
                        let localPts = extractVertices(from: bez.cgPath)
                        for p in localPts {
                            let pdfPt = CGPoint(x: p.x + ann.bounds.origin.x, y: p.y + ann.bounds.origin.y)
                            worldPoints.append(pdfPt.applying(pdfToWorld))
                        }
                    }
                    guard !worldPoints.isEmpty else { continue }
                    let colorHex = ann.color.hexString
                    let colorAlpha = alphaOfColor(ann.color)
                    let caOpacity = (ann.value(forAnnotationKey: opacityKey) as? NSNumber).map { CGFloat($0.doubleValue) }
                    var opacity = min(colorAlpha, caOpacity ?? 1.0)
                    if isHL && opacity >= 0.99 {
                        opacity = 0.36
                    }
                    let lineWidth = (ann.border?.lineWidth ?? 0) > 0
                        ? ann.border!.lineWidth
                        : (isHL ? 18 : 4)
                    var stroke = StrokeElement(
                        id: tag.id,
                        isHighlighter: isHL,
                        colorHex: colorHex,
                        width: lineWidth,
                        opacity: max(0.05, min(1.0, opacity)),
                        points: worldPoints,
                        rawPathD: nil,
                        bounds: .zero
                    )
                    stroke.bounds = Geometry.computeStrokeBounds(stroke)
                    elements.append(.stroke(stroke))

                case "line", "arrow":
                    let pdfStart = CGPoint(
                        x: ann.startPoint.x + ann.bounds.origin.x,
                        y: ann.startPoint.y + ann.bounds.origin.y
                    )
                    let pdfEnd = CGPoint(
                        x: ann.endPoint.x + ann.bounds.origin.x,
                        y: ann.endPoint.y + ann.bounds.origin.y
                    )
                    let worldStart = pdfStart.applying(pdfToWorld)
                    let worldEnd = pdfEnd.applying(pdfToWorld)
                    let sw = (ann.border?.lineWidth ?? 0) > 0 ? ann.border!.lineWidth : 3
                    let shapeKind: ShapeKind = (tag.kind == "arrow" || ann.endLineStyle == .openArrow) ? .arrow : .line
                    var shape = ShapeElement(
                        id: tag.id,
                        shape: shapeKind,
                        colorHex: ann.color.hexString,
                        strokeWidth: sw,
                        fillHex: "none",
                        start: worldStart,
                        end: worldEnd,
                        bounds: .zero
                    )
                    shape.bounds = Geometry.computeShapeBounds(shape)
                    elements.append(.shape(shape))

                case "rect", "ellipse":
                    let worldRect = transformRectBounds(ann.bounds, using: pdfToWorld)
                    let sw = (ann.border?.lineWidth ?? 0) > 0 ? ann.border!.lineWidth : 3
                    let fillHex: String
                    if let interior = ann.interiorColor, alphaOfColor(interior) > 0.01 {
                        fillHex = interior.hexString
                    } else {
                        fillHex = "none"
                    }
                    let shapeKind: ShapeKind = tag.kind == "ellipse" ? .ellipse : .rect
                    var shape = ShapeElement(
                        id: tag.id,
                        shape: shapeKind,
                        colorHex: ann.color.hexString,
                        strokeWidth: sw,
                        fillHex: fillHex,
                        start: CGPoint(x: worldRect.minX, y: worldRect.minY),
                        end: CGPoint(x: worldRect.maxX, y: worldRect.maxY),
                        bounds: .zero
                    )
                    shape.bounds = Geometry.computeShapeBounds(shape)
                    elements.append(.shape(shape))

                case "text":
                    let worldRect = transformRectBounds(ann.bounds, using: pdfToWorld)
                    let content = ann.contents ?? ""
                    guard !content.isEmpty else { continue }
                    let fontSize = max(10, ann.font?.pointSize ?? 20)
                    let textColorHex = ann.fontColor?.hexString ?? "#1E293B"
                    var textEl = TextElement(
                        id: tag.id,
                        text: content,
                        origin: CGPoint(x: worldRect.minX, y: worldRect.minY),
                        fontSize: fontSize,
                        colorHex: textColorHex,
                        bounds: .zero
                    )
                    textEl.bounds = Geometry.computeTextBounds(textEl)
                    elements.append(.text(textEl))

                default:
                    continue
                }
            }
        }

        return NoteDocument(
            elements: elements,
            bgColor: .white,
            guide: .none,
            pageLayout: layout
        )
    }

    static func write(_ doc: NoteDocument, to url: URL) -> Bool {
        guard let pdfDoc = PDFDocument(url: url), !pdfDoc.isLocked else {
            return false
        }

        let count = pdfDoc.pageCount
        for idx in 0..<count {
            guard let page = pdfDoc.page(at: idx) else { continue }
            for ann in page.annotations where isInkSVGAnnotation(ann) {
                page.removeAnnotation(ann)
            }
        }

        var byPage: [Int: [CanvasElement]] = [:]
        for el in doc.elements {
            if case .image = el { continue }
            let ownerIdx = PageOperations.ownerPageIndex(for: el, in: doc.pageLayout)
            byPage[ownerIdx, default: []].append(el)
        }

        for pageIdx in 0..<count {
            guard let page = pdfDoc.page(at: pageIdx),
                  let pageElements = byPage[pageIdx],
                  !pageElements.isEmpty else { continue }
            let pageRect = doc.pageLayout.pageRect(for: pageIdx)
            let worldToPDF = worldToPDFTransform(for: page, pageRect: pageRect)

            for el in pageElements {
                switch el {
                case .stroke(let s):
                    var worldPts = s.points
                    if worldPts.isEmpty, let rawD = s.rawPathD {
                        worldPts = extractVertices(from: Geometry.parseBasicSVGPathD(rawD))
                    }
                    guard !worldPts.isEmpty else { continue }
                    if worldPts.count == 1, let first = worldPts.first {
                        worldPts.append(CGPoint(x: first.x + 0.2, y: first.y + 0.2))
                    }

                    let pdfPts = worldPts.map { $0.applying(worldToPDF) }
                    var minX = CGFloat.infinity
                    var minY = CGFloat.infinity
                    var maxX = -CGFloat.infinity
                    var maxY = -CGFloat.infinity
                    for p in pdfPts {
                        if p.x < minX { minX = p.x }
                        if p.y < minY { minY = p.y }
                        if p.x > maxX { maxX = p.x }
                        if p.y > maxY { maxY = p.y }
                    }
                    guard minX.isFinite else { continue }

                    let pad = max(2.0, s.width * 1.5)
                    let pdfBounds = CGRect(
                        x: minX - pad,
                        y: minY - pad,
                        width: max(4, (maxX - minX) + pad * 2),
                        height: max(4, (maxY - minY) + pad * 2)
                    )

                    let localPath = UIBezierPath()
                    localPath.move(to: CGPoint(x: pdfPts[0].x - pdfBounds.origin.x, y: pdfPts[0].y - pdfBounds.origin.y))
                    for p in pdfPts.dropFirst() {
                        localPath.addLine(to: CGPoint(x: p.x - pdfBounds.origin.x, y: p.y - pdfBounds.origin.y))
                    }

                    let ann = PDFAnnotation(bounds: pdfBounds, forType: .ink, withProperties: nil)
                    ann.color = UIColor(hex: s.colorHex).withAlphaComponent(s.opacity)
                    if s.opacity < 0.99 {
                        ann.setValue(NSNumber(value: Double(s.opacity)), forAnnotationKey: opacityKey)
                    }
                    let border = PDFBorder()
                    border.lineWidth = s.width
                    ann.border = border
                    ann.add(localPath)
                    ann.userName = makeTag(kind: s.isHighlighter ? "hl" : "pen", id: s.id)
                    page.addAnnotation(ann)

                case .shape(let sh):
                    switch sh.shape {
                    case .line, .arrow:
                        let p1 = sh.start.applying(worldToPDF)
                        let p2 = sh.end.applying(worldToPDF)
                        let pad = sh.shape == .arrow
                            ? max(14.0, sh.strokeWidth * 4.5)
                            : max(4.0, sh.strokeWidth * 2.0)
                        let pdfBounds = CGRect(
                            x: min(p1.x, p2.x) - pad,
                            y: min(p1.y, p2.y) - pad,
                            width: max(4, abs(p2.x - p1.x) + pad * 2),
                            height: max(4, abs(p2.y - p1.y) + pad * 2)
                        )
                        let ann = PDFAnnotation(bounds: pdfBounds, forType: .line, withProperties: nil)
                        ann.startPoint = CGPoint(x: p1.x - pdfBounds.origin.x, y: p1.y - pdfBounds.origin.y)
                        ann.endPoint = CGPoint(x: p2.x - pdfBounds.origin.x, y: p2.y - pdfBounds.origin.y)
                        if sh.shape == .arrow {
                            ann.endLineStyle = .openArrow
                        }
                        ann.color = UIColor(hex: sh.colorHex)
                        let border = PDFBorder()
                        border.lineWidth = sh.strokeWidth
                        ann.border = border
                        ann.userName = makeTag(kind: sh.shape == .arrow ? "arrow" : "line", id: sh.id)
                        page.addAnnotation(ann)

                    case .rect, .ellipse:
                        let worldRect = CGRect(
                            x: min(sh.start.x, sh.end.x),
                            y: min(sh.start.y, sh.end.y),
                            width: max(1, abs(sh.end.x - sh.start.x)),
                            height: max(1, abs(sh.end.y - sh.start.y))
                        )
                        let pdfBounds = transformRectBounds(worldRect, using: worldToPDF)
                        let subtype: PDFAnnotationSubtype = sh.shape == .ellipse ? .circle : .square
                        let ann = PDFAnnotation(bounds: pdfBounds, forType: subtype, withProperties: nil)
                        ann.color = UIColor(hex: sh.colorHex)
                        let border = PDFBorder()
                        border.lineWidth = sh.strokeWidth
                        ann.border = border
                        if sh.fillHex != "none" && !sh.fillHex.isEmpty {
                            ann.interiorColor = UIColor(hex: sh.fillHex)
                        }
                        ann.userName = makeTag(kind: sh.shape == .ellipse ? "ellipse" : "rect", id: sh.id)
                        page.addAnnotation(ann)
                    }

                case .text(let t):
                    let b = Geometry.computeTextBounds(t)
                    let paddedWorld = CGRect(
                        x: b.minX,
                        y: b.minY,
                        width: b.width + 8,
                        height: b.height + 6
                    )
                    let pdfBounds = transformRectBounds(paddedWorld, using: worldToPDF)
                    let ann = PDFAnnotation(bounds: pdfBounds, forType: .freeText, withProperties: nil)
                    ann.contents = t.text
                    ann.font = UIFont.systemFont(ofSize: t.fontSize)
                    ann.fontColor = UIColor(hex: t.colorHex)
                    ann.color = .clear
                    let border = PDFBorder()
                    border.lineWidth = 0
                    ann.border = border
                    ann.userName = makeTag(kind: "text", id: t.id)
                    page.addAnnotation(ann)

                case .image:
                    break
                }
            }
        }

        let dir = url.deletingLastPathComponent()
        let tempURL = dir.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp.pdf")
        defer {
            if FileManager.default.fileExists(atPath: tempURL.path) {
                try? FileManager.default.removeItem(at: tempURL)
            }
        }

        guard pdfDoc.write(to: tempURL) else {
            return false
        }
        do {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: tempURL)
            return true
        } catch {
            return false
        }
    }
}

final class PDFPageBackgroundProvider {
    let url: URL
    private let pdfDocument: PDFDocument?
    private let lock = NSLock()
    private let cache = NSCache<NSString, CGImage>()

    static let renderQueue = DispatchQueue(label: "com.inksvg.pdf-page-render", qos: .userInitiated)
    private static let buckets = [1024, 1536, 2048, 3072]

    init(url: URL) {
        self.url = url
        self.cache.totalCostLimit = 80 * 1024 * 1024
        if let doc = PDFDocument(url: url), !doc.isLocked {
            // Strip InkSVG-owned annotations in memory so the background doesn't double-draw under inkLayer
            for idx in 0..<doc.pageCount {
                guard let page = doc.page(at: idx) else { continue }
                for ann in page.annotations where PDFAnnotationCodec.isInkSVGAnnotation(ann) {
                    page.removeAnnotation(ann)
                }
            }
            self.pdfDocument = doc
        } else {
            self.pdfDocument = nil
        }
    }

    var pageCount: Int {
        pdfDocument?.pageCount ?? 0
    }

    static func bucket(forScreenMaxPixels px: CGFloat) -> Int {
        for b in buckets where CGFloat(b) >= px {
            return b
        }
        return buckets.last ?? 3072
    }

    private func cacheKey(pageIndex: Int, bucket: Int) -> NSString {
        "\(pageIndex)@\(bucket)" as NSString
    }

    func cachedImage(pageIndex: Int, bucket: Int) -> CGImage? {
        cache.object(forKey: cacheKey(pageIndex: pageIndex, bucket: bucket))
    }

    func bestCachedImage(pageIndex: Int) -> CGImage? {
        for b in Self.buckets.reversed() {
            if let img = cache.object(forKey: cacheKey(pageIndex: pageIndex, bucket: b)) {
                return img
            }
        }
        return nil
    }

    func clearCache() {
        cache.removeAllObjects()
    }

    func renderPageSync(pageIndex: Int, maxPixelSize: Int) -> CGImage? {
        let key = cacheKey(pageIndex: pageIndex, bucket: maxPixelSize)
        if let existing = cache.object(forKey: key) {
            return existing
        }

        lock.lock()
        defer { lock.unlock() }

        if let existing = cache.object(forKey: key) {
            return existing
        }

        guard let doc = pdfDocument,
              pageIndex >= 0,
              pageIndex < doc.pageCount,
              let page = doc.page(at: pageIndex) else {
            return nil
        }

        let disp = PDFAnnotationCodec.displaySize(for: page)
        let maxDim = max(1, max(disp.width, disp.height))
        let scale = CGFloat(maxPixelSize) / maxDim
        let pixelW = max(1, Int(ceil(disp.width * scale)))
        let pixelH = max(1, Int(ceil(disp.height * scale)))

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: pixelW,
            height: pixelH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: pixelW, height: pixelH))
        ctx.saveGState()
        ctx.scaleBy(x: scale, y: scale)
        page.draw(with: .cropBox, to: ctx)
        ctx.restoreGState()

        guard let img = ctx.makeImage() else { return nil }
        cache.setObject(img, forKey: key, cost: pixelW * pixelH * 4)
        return img
    }

    func renderPageAsync(pageIndex: Int, bucket: Int, completion: @escaping (CGImage?) -> Void) {
        Self.renderQueue.async { [weak self] in
            let img = self?.renderPageSync(pageIndex: pageIndex, maxPixelSize: bucket)
            DispatchQueue.main.async {
                completion(img)
            }
        }
    }

    func renderTileSync(
        tileWorldRect: CGRect,
        pageLayout: PageLayout,
        tilePoints: CGFloat,
        lodZoom: CGFloat,
        screenScale: CGFloat
    ) -> CGImage? {
        guard pageLayout.isPaged else { return nil }
        let range = pageLayout.visiblePageRange(inWorldY: tileWorldRect.minY...tileWorldRect.maxY)

        let intersectingPages = range.filter { idx in
            idx >= 0 && idx < pageLayout.pageCount && pageLayout.pageRect(for: idx).intersects(tileWorldRect)
        }
        guard !intersectingPages.isEmpty else { return nil }

        let pixelSize = max(1, Int(ceil(tilePoints * screenScale)))
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: pixelSize,
            height: pixelSize,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        ctx.clear(CGRect(x: 0, y: 0, width: pixelSize, height: pixelSize))
        ctx.scaleBy(x: screenScale, y: screenScale)

        lock.lock()
        defer { lock.unlock() }
        guard let doc = pdfDocument else { return nil }

        var drewAny = false
        for pageIndex in intersectingPages {
            guard pageIndex >= 0, pageIndex < doc.pageCount, let page = doc.page(at: pageIndex) else {
                continue
            }
            let pageRect = pageLayout.pageRect(for: pageIndex)
            let pageTileRect = CGRect(
                x: (pageRect.minX - tileWorldRect.minX) * lodZoom,
                y: (tileWorldRect.maxY - pageRect.maxY) * lodZoom,
                width: pageRect.width * lodZoom,
                height: pageRect.height * lodZoom
            )
            ctx.saveGState()
            let corner = max(0, min(4.0 * lodZoom, min(pageTileRect.width, pageTileRect.height) * 0.499))
            let clipPath = CGPath(
                roundedRect: pageTileRect,
                cornerWidth: corner,
                cornerHeight: corner,
                transform: nil
            )
            ctx.addPath(clipPath)
            ctx.clip()
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fill(pageTileRect)
            ctx.translateBy(x: pageTileRect.minX, y: pageTileRect.minY)
            ctx.scaleBy(x: lodZoom, y: lodZoom)
            page.draw(with: .cropBox, to: ctx)
            ctx.restoreGState()
            drewAny = true
        }

        return drewAny ? ctx.makeImage() : nil
    }

    func renderTileAsync(
        tileWorldRect: CGRect,
        pageLayout: PageLayout,
        tilePoints: CGFloat,
        lodZoom: CGFloat,
        screenScale: CGFloat,
        completion: @escaping (CGImage?) -> Void
    ) {
        Self.renderQueue.async { [weak self] in
            let img = self?.renderTileSync(
                tileWorldRect: tileWorldRect,
                pageLayout: pageLayout,
                tilePoints: tilePoints,
                lodZoom: lodZoom,
                screenScale: screenScale
            )
            DispatchQueue.main.async {
                completion(img)
            }
        }
    }
}
