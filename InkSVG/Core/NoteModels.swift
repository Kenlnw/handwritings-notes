import Foundation
import SwiftUI
import UIKit

enum ShortID {
    private static let alphabet: [UInt8] = Array(
        "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz".utf8
    )

    static func generate(length: Int = 10) -> String {
        var rng = SystemRandomNumberGenerator()
        var chars = [UInt8](repeating: 0, count: length)
        for i in 0..<length {
            chars[i] = alphabet[Int.random(in: 0..<62, using: &rng)]
        }
        return String(decoding: chars, as: UTF8.self)
    }
}

enum PaperBg: String, CaseIterable, Codable, Hashable {
    case warm = "#FAF9F6"
    case white = "#FFFFFF"
    case charcoal = "#1C1C1E"
    case midnight = "#0F172A"

    var label: String {
        switch self {
        case .warm: return "Warm"
        case .white: return "White"
        case .charcoal: return "Charcoal"
        case .midnight: return "Midnight"
        }
    }

    var isDark: Bool {
        self == .charcoal || self == .midnight
    }

    var uiColor: UIColor {
        UIColor(hex: rawValue)
    }

    var swiftUIColor: Color {
        Color(uiColor: uiColor)
    }

    var defaultInkHex: String {
        isDark ? "#F8FAFC" : "#1E293B"
    }

    var paletteHexes: [String] {
        if isDark {
            return ["#F8FAFC", "#60A5FA", "#F87171", "#4ADE80", "#FBBF24"]
        }
        return ["#1E293B", "#2563EB", "#DC2626", "#16A34A", "#D97706"]
    }

    var deskHex: String {
        switch self {
        case .warm: return "#E5E5E0"
        case .white: return "#E5E7EB"
        case .charcoal: return "#0D0D0F"
        case .midnight: return "#060A14"
        }
    }

    var pageBorderHex: String {
        switch self {
        case .warm: return "#D6D3CD"
        case .white: return "#D1D5DB"
        case .charcoal: return "#2C2C2E"
        case .midnight: return "#1E293B"
        }
    }

    var guideHex: String {
        isDark ? "#FFFFFF" : "#0F172A"
    }

    var deskUIColor: UIColor {
        UIColor(hex: deskHex)
    }

    var pageBorderUIColor: UIColor {
        UIColor(hex: pageBorderHex)
    }
}

enum GuideType: String, CaseIterable, Codable, Hashable {
    case dots
    case grid
    case ruled
    case none

    var label: String {
        switch self {
        case .dots: return "Dots"
        case .grid: return "Grid"
        case .ruled: return "Ruled"
        case .none: return "Blank"
        }
    }
}

enum ToolType: String, CaseIterable, Identifiable {
    case pen
    case highlighter
    case eraser
    case lasso
    case line
    case arrow
    case rect
    case ellipse
    case text

    var id: String { rawValue }

    var label: String {
        switch self {
        case .pen: return "Pen"
        case .highlighter: return "Highlight"
        case .eraser: return "Eraser"
        case .lasso: return "Lasso"
        case .line: return "Line"
        case .arrow: return "Arrow"
        case .rect: return "Rect"
        case .ellipse: return "Ellipse"
        case .text: return "Text"
        }
    }

    var systemImage: String {
        switch self {
        case .pen: return "pencil.tip"
        case .highlighter: return "highlighter"
        case .eraser: return "eraser"
        case .lasso: return "lasso"
        case .line: return "line.diagonal"
        case .arrow: return "arrow.up.right"
        case .rect: return "rectangle"
        case .ellipse: return "circle"
        case .text: return "textformat"
        }
    }

    var shapeKind: ShapeKind? {
        switch self {
        case .line: return .line
        case .arrow: return .arrow
        case .rect: return .rect
        case .ellipse: return .ellipse
        default: return nil
        }
    }
}

enum ShapeKind: String, Codable, Hashable {
    case line
    case arrow
    case rect
    case ellipse
}

struct StrokeElement: Identifiable, Equatable {
    let id: String
    var isHighlighter: Bool
    var colorHex: String
    var width: CGFloat
    var opacity: CGFloat
    var points: [CGPoint]
    var rawPathD: String?
    var bounds: CGRect
}

struct ShapeElement: Identifiable, Equatable {
    let id: String
    var shape: ShapeKind
    var colorHex: String
    var strokeWidth: CGFloat
    var fillHex: String
    var start: CGPoint
    var end: CGPoint
    var bounds: CGRect
}

struct TextElement: Identifiable, Equatable {
    let id: String
    var text: String
    var origin: CGPoint
    var fontSize: CGFloat
    var colorHex: String
    var bounds: CGRect
}

struct ImageElement: Identifiable, Equatable {
    let id: String
    var mimeType: String
    var base64Data: String
    var frame: CGRect
}

enum CanvasElement: Identifiable, Equatable {
    case stroke(StrokeElement)
    case shape(ShapeElement)
    case text(TextElement)
    case image(ImageElement)

    var id: String {
        switch self {
        case .stroke(let s): return s.id
        case .shape(let s): return s.id
        case .text(let t): return t.id
        case .image(let img): return img.id
        }
    }

    var bounds: CGRect {
        switch self {
        case .stroke(let s): return s.bounds
        case .shape(let s): return s.bounds
        case .text(let t): return t.bounds
        case .image(let img): return img.frame
        }
    }

    func recolored(_ hex: String) -> CanvasElement {
        switch self {
        case .stroke(var s):
            s.colorHex = hex
            return .stroke(s)
        case .shape(var s):
            s.colorHex = hex
            return .shape(s)
        case .text(var t):
            t.colorHex = hex
            return .text(t)
        case .image:
            return self
        }
    }

    func translated(dx: CGFloat, dy: CGFloat) -> CanvasElement {
        switch self {
        case .stroke(var s):
            s.points = s.points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
            if let raw = s.rawPathD, s.points.isEmpty {
                s.rawPathD = Geometry.transformSVGPathD(raw, transform: CGAffineTransform(translationX: dx, y: dy)) ?? raw
            }
            s.bounds = s.bounds.offsetBy(dx: dx, dy: dy)
            return .stroke(s)
        case .shape(var s):
            s.start = CGPoint(x: s.start.x + dx, y: s.start.y + dy)
            s.end = CGPoint(x: s.end.x + dx, y: s.end.y + dy)
            s.bounds = Geometry.computeShapeBounds(s)
            return .shape(s)
        case .text(var t):
            t.origin = CGPoint(x: t.origin.x + dx, y: t.origin.y + dy)
            t.bounds = Geometry.computeTextBounds(t)
            return .text(t)
        case .image(var img):
            img.frame = img.frame.offsetBy(dx: dx, dy: dy)
            return .image(img)
        }
    }

    func scaled(origin: CGPoint, sx: CGFloat, sy: CGFloat) -> CanvasElement {
        switch self {
        case .stroke(var s):
            let avgScale = max(0.2, (abs(sx) + abs(sy)) * 0.5)
            s.width = max(1, s.width * avgScale)
            if let raw = s.rawPathD, s.points.isEmpty {
                let t = CGAffineTransform(translationX: origin.x, y: origin.y)
                    .scaledBy(x: sx, y: sy)
                    .translatedBy(x: -origin.x, y: -origin.y)
                let transformed = Geometry.transformSVGPathD(raw, transform: t) ?? raw
                s.rawPathD = transformed
                s.bounds = Geometry.computeRawPathBounds(transformed, strokeWidth: s.width)
                return .stroke(s)
            }
            s.points = s.points.map {
                CGPoint(
                    x: origin.x + ($0.x - origin.x) * sx,
                    y: origin.y + ($0.y - origin.y) * sy
                )
            }
            s.bounds = Geometry.computeStrokeBounds(s)
            return .stroke(s)
        case .shape(var s):
            s.start = CGPoint(
                x: origin.x + (s.start.x - origin.x) * sx,
                y: origin.y + (s.start.y - origin.y) * sy
            )
            s.end = CGPoint(
                x: origin.x + (s.end.x - origin.x) * sx,
                y: origin.y + (s.end.y - origin.y) * sy
            )
            s.bounds = Geometry.computeShapeBounds(s)
            return .shape(s)
        case .text(var t):
            let avgScale = max(0.35, (abs(sx) + abs(sy)) * 0.5)
            t.origin = CGPoint(
                x: origin.x + (t.origin.x - origin.x) * sx,
                y: origin.y + (t.origin.y - origin.y) * sy
            )
            t.fontSize = max(10, round(t.fontSize * avgScale))
            t.bounds = Geometry.computeTextBounds(t)
            return .text(t)
        case .image(var img):
            let uniform = max(0.15, (abs(sx) + abs(sy)) * 0.5)
            let newCenter = CGPoint(
                x: origin.x + (img.frame.midX - origin.x) * sx,
                y: origin.y + (img.frame.midY - origin.y) * sy
            )
            let newW = max(24, img.frame.width * uniform)
            let newH = max(24, img.frame.height * uniform)
            img.frame = CGRect(
                x: newCenter.x - newW * 0.5,
                y: newCenter.y - newH * 0.5,
                width: newW,
                height: newH
            )
            return .image(img)
        }
    }

    func clonedWithNewID() -> CanvasElement {
        let newID = ShortID.generate()
        switch self {
        case .stroke(let s):
            return .stroke(StrokeElement(
                id: newID,
                isHighlighter: s.isHighlighter,
                colorHex: s.colorHex,
                width: s.width,
                opacity: s.opacity,
                points: s.points,
                rawPathD: s.rawPathD,
                bounds: s.bounds
            ))
        case .shape(let s):
            return .shape(ShapeElement(
                id: newID,
                shape: s.shape,
                colorHex: s.colorHex,
                strokeWidth: s.strokeWidth,
                fillHex: s.fillHex,
                start: s.start,
                end: s.end,
                bounds: s.bounds
            ))
        case .text(let t):
            return .text(TextElement(
                id: newID,
                text: t.text,
                origin: t.origin,
                fontSize: t.fontSize,
                colorHex: t.colorHex,
                bounds: t.bounds
            ))
        case .image(let img):
            return .image(ImageElement(
                id: newID,
                mimeType: img.mimeType,
                base64Data: img.base64Data,
                frame: img.frame
            ))
        }
    }
}

enum PaperMode: String, Codable, Hashable, CaseIterable {
    case infinite
    case paged
}

enum PagePreset: String, Codable, Hashable, CaseIterable, Identifiable {
    case a4
    case letter
    case b5
    case slide16x9

    var id: String { rawValue }

    var label: String {
        switch self {
        case .a4: return "A4"
        case .letter: return "Letter"
        case .b5: return "B5"
        case .slide16x9: return "16:9"
        }
    }

    var portraitSize: CGSize {
        switch self {
        case .a4: return CGSize(width: 794, height: 1123)
        case .letter: return CGSize(width: 816, height: 1056)
        case .b5: return CGSize(width: 665, height: 945)
        case .slide16x9: return CGSize(width: 720, height: 1280)
        }
    }

    var defaultOrientation: PageOrientation {
        self == .slide16x9 ? .landscape : .portrait
    }
}

enum PageOrientation: String, Codable, Hashable, CaseIterable {
    case portrait
    case landscape

    var label: String {
        switch self {
        case .portrait: return "Portrait"
        case .landscape: return "Landscape"
        }
    }
}

extension URL {
    var isPDFDocument: Bool {
        pathExtension.lowercased() == "pdf"
    }
}

struct PageLayout: Equatable, Hashable {
    var mode: PaperMode
    var preset: PagePreset
    var orientation: PageOrientation
    var pageWidth: CGFloat
    var pageHeight: CGFloat
    var pageGap: CGFloat
    var pageCount: Int
    var pageRects: [CGRect]? = nil

    static let infinite = PageLayout(
        mode: .infinite,
        preset: .a4,
        orientation: .portrait,
        pageWidth: 794,
        pageHeight: 1123,
        pageGap: 48,
        pageCount: 1,
        pageRects: nil
    )

    static func paged(
        preset: PagePreset = .a4,
        orientation: PageOrientation? = nil,
        pageCount: Int = 1,
        pageGap: CGFloat = 48
    ) -> PageLayout {
        let resolvedOrientation = orientation ?? preset.defaultOrientation
        let base = preset.portraitSize
        let size: CGSize = resolvedOrientation == .portrait
            ? base
            : CGSize(width: base.height, height: base.width)
        return PageLayout(
            mode: .paged,
            preset: preset,
            orientation: resolvedOrientation,
            pageWidth: size.width,
            pageHeight: size.height,
            pageGap: max(0, pageGap),
            pageCount: max(1, pageCount),
            pageRects: nil
        )
    }

    static func fromPageSizes(_ sizes: [CGSize], pageGap: CGFloat = 32) -> PageLayout {
        let gap = max(0, pageGap)
        guard !sizes.isEmpty else {
            return .paged(preset: .a4, orientation: .portrait, pageCount: 1, pageGap: gap)
        }
        let maxWidth = max(120, sizes.map { max(1, $0.width) }.max() ?? 794)
        var rects: [CGRect] = []
        rects.reserveCapacity(sizes.count)
        var runningY: CGFloat = 0
        for size in sizes {
            let w = max(1, size.width)
            let h = max(1, size.height)
            let x = (maxWidth - w) * 0.5
            rects.append(CGRect(x: x, y: runningY, width: w, height: h))
            runningY += h + gap
        }
        let first = sizes[0]
        let (preset, orientation) = inferPresetAndOrientation(width: max(1, first.width), height: max(1, first.height))
        return PageLayout(
            mode: .paged,
            preset: preset,
            orientation: orientation,
            pageWidth: maxWidth,
            pageHeight: max(1, first.height),
            pageGap: gap,
            pageCount: rects.count,
            pageRects: rects
        )
    }

    var isPaged: Bool {
        mode == .paged
    }

    var stride: CGFloat {
        pageHeight + pageGap
    }

    var totalHeight: CGFloat {
        if let rects = pageRects, !rects.isEmpty {
            return rects.last?.maxY ?? 0
        }
        let count = max(1, pageCount)
        return CGFloat(count) * pageHeight + CGFloat(max(0, count - 1)) * pageGap
    }

    var contentBounds: CGRect {
        CGRect(x: 0, y: 0, width: pageWidth, height: totalHeight)
    }

    func pageOriginY(for index: Int) -> CGFloat {
        if let rects = pageRects, !rects.isEmpty {
            let clamped = min(rects.count - 1, max(0, index))
            return rects[clamped].minY
        }
        return CGFloat(max(0, index)) * stride
    }

    func pageRect(for index: Int) -> CGRect {
        if let rects = pageRects, !rects.isEmpty {
            let clamped = min(rects.count - 1, max(0, index))
            return rects[clamped]
        }
        return CGRect(x: 0, y: pageOriginY(for: index), width: pageWidth, height: pageHeight)
    }

    func pageIndex(containing point: CGPoint) -> Int? {
        guard isPaged else { return nil }
        if let rects = pageRects, !rects.isEmpty {
            var lo = 0
            var hi = rects.count - 1
            while lo <= hi {
                let mid = (lo + hi) / 2
                let r = rects[mid]
                if point.y < r.minY {
                    hi = mid - 1
                } else if point.y > r.maxY {
                    lo = mid + 1
                } else {
                    return r.contains(point) ? mid : nil
                }
            }
            return nil
        }
        guard point.x >= 0, point.x <= pageWidth, point.y >= 0 else { return nil }
        let idx = Int(floor(point.y / max(1, stride)))
        guard idx >= 0, idx < max(1, pageCount) else { return nil }
        let localY = point.y - pageOriginY(for: idx)
        guard localY >= 0, localY <= pageHeight else { return nil }
        return idx
    }

    func nearestPageIndex(forWorldY y: CGFloat) -> Int {
        if let rects = pageRects, !rects.isEmpty {
            if rects.count == 1 || y <= rects[0].maxY {
                return 0
            }
            if y >= rects[rects.count - 1].minY {
                return rects.count - 1
            }
            var lo = 0
            var hi = rects.count - 1
            while lo < hi {
                let mid = (lo + hi) / 2
                let splitY = (rects[mid].maxY + rects[mid + 1].minY) * 0.5
                if y < splitY {
                    hi = mid
                } else {
                    lo = mid + 1
                }
            }
            return lo
        }
        let count = max(1, pageCount)
        if y <= 0 { return 0 }
        let idx = Int(floor((y + pageGap * 0.5) / max(1, stride)))
        return min(count - 1, max(0, idx))
    }

    func visiblePageRange(inWorldY range: ClosedRange<CGFloat>) -> ClosedRange<Int> {
        let count = max(1, pageCount)
        let minIdx = max(0, nearestPageIndex(forWorldY: range.lowerBound) - 1)
        let maxIdx = min(count - 1, nearestPageIndex(forWorldY: range.upperBound) + 1)
        return minIdx...max(minIdx, maxIdx)
    }

    static func inferPresetAndOrientation(width: CGFloat, height: CGFloat) -> (PagePreset, PageOrientation) {
        let orientation: PageOrientation = width > height ? .landscape : .portrait
        let normW = min(width, height)
        let normH = max(width, height)

        var bestPreset: PagePreset = .a4
        var bestDist = CGFloat.infinity
        for candidate in PagePreset.allCases {
            let s = candidate.portraitSize
            let dist = abs(s.width - normW) + abs(s.height - normH)
            if dist < bestDist {
                bestDist = dist
                bestPreset = candidate
            }
        }
        return (bestPreset, orientation)
    }
}

struct CameraState: Equatable {
    var offset: CGPoint = .zero
    var zoom: CGFloat = 1.0
}

struct NoteDocument: Equatable {
    var elements: [CanvasElement]
    var bgColor: PaperBg
    var guide: GuideType
    var pageLayout: PageLayout = .infinite

    static let empty = NoteDocument(elements: [], bgColor: .warm, guide: .dots, pageLayout: .infinite)
}

extension UIColor {
    private static let hexCacheLock = NSLock()
    private static var hexCache: [String: UIColor] = [:]

    static func cached(hex: String) -> UIColor {
        hexCacheLock.lock()
        if let existing = hexCache[hex] {
            hexCacheLock.unlock()
            return existing
        }
        hexCacheLock.unlock()

        let color = UIColor(hex: hex)
        hexCacheLock.lock()
        if hexCache.count > 256 {
            hexCache.removeAll(keepingCapacity: true)
        }
        hexCache[hex] = color
        hexCacheLock.unlock()
        return color
    }

    convenience init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b, a: UInt64
        switch cleaned.count {
        case 3:
            (a, r, g, b) = (255, (int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6:
            (a, r, g, b) = (255, int >> 16, int >> 8 & 0xFF, int & 0xFF)
        case 8:
            (r, g, b, a) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default:
            (a, r, g, b) = (255, 30, 41, 59)
        }
        self.init(
            red: CGFloat(r) / 255.0,
            green: CGFloat(g) / 255.0,
            blue: CGFloat(b) / 255.0,
            alpha: CGFloat(a) / 255.0
        )
    }

    var hexString: String {
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        if !getRed(&r, green: &g, blue: &b, alpha: &a) {
            if let srgb = CGColorSpace(name: CGColorSpace.sRGB),
               let converted = cgColor.converted(to: srgb, intent: .defaultIntent, options: nil),
               let comps = converted.components,
               comps.count >= 3 {
                r = comps[0]
                g = comps[1]
                b = comps[2]
            }
        }
        let cr = min(1, max(0, r))
        let cg = min(1, max(0, g))
        let cb = min(1, max(0, b))
        return String(
            format: "#%02X%02X%02X",
            Int(round(cr * 255)),
            Int(round(cg * 255)),
            Int(round(cb * 255))
        )
    }
}

extension Color {
    init(hex: String) {
        self.init(uiColor: UIColor(hex: hex))
    }
}
