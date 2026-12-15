import CoreGraphics
import CoreText
import Foundation

enum Geometry {
    private static let smoothPathRegex = try? NSRegularExpression(pattern: #"([MLQTmlqt])|(-?\d*\.?\d+(?:[eE][+-]?\d+)?)"#)
    private static let basicPathRegex = try? NSRegularExpression(pattern: #"([MLQTCZmlqtcz])|(-?\d*\.?\d+(?:[eE][+-]?\d+)?)"#)
    private static let nonSmoothPathChars = CharacterSet(charactersIn: "CcSsAaZzHhVv")

    private static func fmt(_ n: CGFloat) -> String {
        let rounded = (n * 100).rounded() / 100
        if rounded == rounded.rounded() {
            return String(Int(rounded))
        }
        return String(format: "%.2f", Double(rounded))
    }

    @inline(__always)
    private static func toTenths(_ n: CGFloat) -> Int {
        Int((n * 10).rounded())
    }

    @inline(__always)
    private static func midTenths(_ a: Int, _ b: Int) -> Int {
        let sum = a + b
        return sum >= 0 ? (sum + 1) / 2 : (sum - 1) / 2
    }

    @inline(__always)
    private static func fmtTenths(_ t: Int) -> String {
        if t % 10 == 0 {
            return String(t / 10)
        }
        let sign = t < 0 ? "-" : ""
        let absT = abs(t)
        return "\(sign)\(absT / 10).\(absT % 10)"
    }

    @inline(__always)
    private static func appendPair(_ out: inout String, _ x: Int, _ y: Int, leadingSep: Bool) {
        if leadingSep && x >= 0 {
            out.append(" ")
        }
        out.append(fmtTenths(x))
        if y >= 0 {
            out.append(" ")
        }
        out.append(fmtTenths(y))
    }

    static func midPoint(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
        CGPoint(x: (a.x + b.x) * 0.5, y: (a.y + b.y) * 0.5)
    }

    /// Builds a smooth midpoint quadratic Bezier CGPath for silky finger & Apple Pencil strokes.
    static func buildSmoothCGPath(points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        if points.count == 1 {
            path.move(to: first)
            path.addLine(to: CGPoint(x: first.x + 0.1, y: first.y + 0.1))
            return path
        }

        path.move(to: first)
        if points.count == 2 {
            path.addLine(to: points[1])
            return path
        }

        for i in 1..<(points.count - 1) {
            let mid = midPoint(points[i], points[i + 1])
            path.addQuadCurve(to: mid, control: points[i])
        }
        if let last = points.last {
            path.addLine(to: last)
        }
        return path
    }

    /// Builds compact, zero-drift smooth midpoint quadratic Bezier SVG path `d` string using relative `q`/`t`/`l` in integer tenths.
    static func buildSmoothSVGPathD(points: [CGPoint]) -> String {
        guard let first = points.first else { return "" }
        let x0 = toTenths(first.x)
        let y0 = toTenths(first.y)

        if points.count == 1 {
            var out = "M"
            appendPair(&out, x0, y0, leadingSep: false)
            out.append("l0.1 0.1")
            return out
        }

        if points.count == 2 {
            let x1 = toTenths(points[1].x)
            let y1 = toTenths(points[1].y)
            var out = "M"
            appendPair(&out, x0, y0, leadingSep: false)
            out.append("l")
            appendPair(&out, x1 - x0, y1 - y0, leadingSep: false)
            return out
        }

        var out = ""
        out.reserveCapacity(points.count * 9)
        out.append("M")
        appendPair(&out, x0, y0, leadingSep: false)

        var curX = x0
        var curY = y0

        // First quadratic segment (`q`) establishes initial control point
        let c1X = toTenths(points[1].x)
        let c1Y = toTenths(points[1].y)
        let p2X = toTenths(points[2].x)
        let p2Y = toTenths(points[2].y)
        let m1X = midTenths(c1X, p2X)
        let m1Y = midTenths(c1Y, p2Y)

        out.append("q")
        appendPair(&out, c1X - curX, c1Y - curY, leadingSep: false)
        appendPair(&out, m1X - curX, m1Y - curY, leadingSep: true)

        var lastCtrlX = c1X
        var lastCtrlY = c1Y
        curX = m1X
        curY = m1Y

        // Subsequent quadratic segments (`t`) use error-compensated midpoints from the reflected control point
        if points.count > 3 {
            out.append("t")
            for i in 2..<(points.count - 1) {
                let reflCtrlX = 2 * curX - lastCtrlX
                let reflCtrlY = 2 * curY - lastCtrlY
                let nextPX = toTenths(points[i + 1].x)
                let nextPY = toTenths(points[i + 1].y)
                let midX = midTenths(reflCtrlX, nextPX)
                let midY = midTenths(reflCtrlY, nextPY)

                appendPair(&out, midX - curX, midY - curY, leadingSep: i > 2)

                lastCtrlX = reflCtrlX
                lastCtrlY = reflCtrlY
                curX = midX
                curY = midY
            }
        }

        if let last = points.last {
            let lastX = toTenths(last.x)
            let lastY = toTenths(last.y)
            out.append("l")
            appendPair(&out, lastX - curX, lastY - curY, leadingSep: false)
        }
        return out
    }

    /// Ramer-Douglas-Peucker simplification keeping tight loops smooth while trimming redundant collinear points.
    static func simplifyRDP(_ points: [CGPoint], epsilon: CGFloat = 0.4) -> [CGPoint] {
        guard points.count > 2 else { return points }

        func rdpRange(_ startIdx: Int, _ endIdx: Int, keep: inout [Bool]) {
            guard endIdx - startIdx > 1 else { return }
            let a = points[startIdx]
            let b = points[endIdx]
            var maxDist: CGFloat = -1
            var splitIdx = startIdx

            for i in (startIdx + 1)..<endIdx {
                let d = distancePointToSegment(points[i], a, b)
                if d > maxDist {
                    maxDist = d
                    splitIdx = i
                }
            }

            if maxDist > epsilon {
                keep[splitIdx] = true
                rdpRange(startIdx, splitIdx, keep: &keep)
                rdpRange(splitIdx, endIdx, keep: &keep)
            }
        }

        var keep = Array(repeating: false, count: points.count)
        keep[0] = true
        keep[points.count - 1] = true
        rdpRange(0, points.count - 1, keep: &keep)

        var result: [CGPoint] = []
        result.reserveCapacity(points.count)
        for i in 0..<points.count where keep[i] {
            result.append(points[i])
        }
        return result
    }

    /// Recovers original stroke control points from both compact (`M...q...t...l...`) and legacy (`M ... Q ... L ...`) smooth SVG `d` strings.
    static func extractPointsFromSmoothSVGPathD(_ d: String) -> [CGPoint]? {
        guard !d.isEmpty, let regex = smoothPathRegex else { return nil }
        // Bail out to rawPathD for non-quadratic/closed external path commands (C, S, A, Z, H, V)
        if d.rangeOfCharacter(from: nonSmoothPathChars) != nil {
            return nil
        }

        let ns = d as NSString
        let matches = regex.matches(in: d, range: NSRange(location: 0, length: ns.length))
        var tokens: [String] = []
        tokens.reserveCapacity(matches.count)
        for m in matches {
            tokens.append(ns.substring(with: m.range))
        }

        var i = 0
        var cmd: Character = "M"
        var cur = CGPoint.zero
        var lastQuadCtrl: CGPoint?
        var pts: [CGPoint] = []

        @inline(__always)
        func clean(_ v: CGFloat) -> CGFloat {
            (v * 1000).rounded() / 1000
        }

        func nextNum() -> CGFloat? {
            guard i < tokens.count, let v = Double(tokens[i]) else { return nil }
            i += 1
            return CGFloat(v)
        }

        while i < tokens.count {
            let tok = tokens[i]
            if tok.count == 1, let ch = tok.first, "MLQTmlqt".contains(ch) {
                cmd = ch
                i += 1
                continue
            }

            switch cmd {
            case "M", "m":
                // Multi-subpath strings are external compound paths -> preserve via rawPathD
                if !pts.isEmpty { return nil }
                guard let x = nextNum(), let y = nextNum() else { return nil }
                let pt = cmd == "m" ? CGPoint(x: clean(cur.x + x), y: clean(cur.y + y)) : CGPoint(x: x, y: y)
                pts.append(pt)
                cur = pt
                lastQuadCtrl = nil
                cmd = cmd == "m" ? "l" : "L"
            case "Q", "q":
                guard let cx = nextNum(), let cy = nextNum(),
                      let ex = nextNum(), let ey = nextNum() else { return nil }
                let ctrl = cmd == "q" ? CGPoint(x: clean(cur.x + cx), y: clean(cur.y + cy)) : CGPoint(x: cx, y: cy)
                let end = cmd == "q" ? CGPoint(x: clean(cur.x + ex), y: clean(cur.y + ey)) : CGPoint(x: ex, y: ey)
                pts.append(ctrl)
                lastQuadCtrl = ctrl
                cur = end
            case "T", "t":
                guard let ex = nextNum(), let ey = nextNum() else { return nil }
                let ctrl: CGPoint
                if let prev = lastQuadCtrl {
                    ctrl = CGPoint(x: clean(2 * cur.x - prev.x), y: clean(2 * cur.y - prev.y))
                } else {
                    ctrl = cur
                }
                let end = cmd == "t" ? CGPoint(x: clean(cur.x + ex), y: clean(cur.y + ey)) : CGPoint(x: ex, y: ey)
                pts.append(ctrl)
                lastQuadCtrl = ctrl
                cur = end
            case "L", "l":
                guard let x = nextNum(), let y = nextNum() else { return nil }
                let pt = cmd == "l" ? CGPoint(x: clean(cur.x + x), y: clean(cur.y + y)) : CGPoint(x: x, y: y)
                pts.append(pt)
                lastQuadCtrl = nil
                cur = pt
            default:
                return nil
            }
        }
        return pts.isEmpty ? nil : pts
    }

    /// Computes explicit arrowhead CGPath without string formatting overhead for rendering hot paths.
    static func buildArrowHeadCGPath(from start: CGPoint, to end: CGPoint, strokeWidth: CGFloat) -> CGPath {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let len = hypot(dx, dy)
        let path = CGMutablePath()
        guard len >= 1 else { return path }

        let headLen = max(12.0, strokeWidth * 4.2)
        let angle = atan2(dy, dx)
        let spread = CGFloat.pi / 6.5

        let left = CGPoint(
            x: end.x - headLen * cos(angle - spread),
            y: end.y - headLen * sin(angle - spread)
        )
        let right = CGPoint(
            x: end.x - headLen * cos(angle + spread),
            y: end.y - headLen * sin(angle + spread)
        )

        path.move(to: left)
        path.addLine(to: end)
        path.addLine(to: right)
        return path
    }

    /// Computes explicit arrowhead path (CGPath + SVG `d`) without SVG `<marker>`.
    static func buildArrowHeadPath(from start: CGPoint, to end: CGPoint, strokeWidth: CGFloat) -> (CGPath, String) {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let len = hypot(dx, dy)
        let path = CGMutablePath()
        guard len >= 1 else { return (path, "") }

        let headLen = max(12.0, strokeWidth * 4.2)
        let angle = atan2(dy, dx)
        let spread = CGFloat.pi / 6.5

        let left = CGPoint(
            x: end.x - headLen * cos(angle - spread),
            y: end.y - headLen * sin(angle - spread)
        )
        let right = CGPoint(
            x: end.x - headLen * cos(angle + spread),
            y: end.y - headLen * sin(angle + spread)
        )

        path.move(to: left)
        path.addLine(to: end)
        path.addLine(to: right)

        let d = "M\(fmt(left.x)) \(fmt(left.y))L\(fmt(end.x)) \(fmt(end.y))L\(fmt(right.x)) \(fmt(right.y))"
        return (path, d)
    }

    static func computeStrokeBounds(_ s: StrokeElement) -> CGRect {
        guard !s.points.isEmpty else { return s.bounds }
        var minX = CGFloat.infinity
        var minY = CGFloat.infinity
        var maxX = -CGFloat.infinity
        var maxY = -CGFloat.infinity
        for p in s.points {
            if p.x < minX { minX = p.x }
            if p.y < minY { minY = p.y }
            if p.x > maxX { maxX = p.x }
            if p.y > maxY { maxY = p.y }
        }
        let pad = s.width * 0.75
        return CGRect(x: minX - pad, y: minY - pad, width: (maxX - minX) + pad * 2, height: (maxY - minY) + pad * 2)
    }

    static func computeShapeBounds(_ s: ShapeElement) -> CGRect {
        let pad = s.shape == .arrow ? max(12, s.strokeWidth * 4.5) : s.strokeWidth
        let minX = min(s.start.x, s.end.x) - pad
        let minY = min(s.start.y, s.end.y) - pad
        let maxX = max(s.start.x, s.end.x) + pad
        let maxY = max(s.start.y, s.end.y) + pad
        return CGRect(x: minX, y: minY, width: max(1, maxX - minX), height: max(1, maxY - minY))
    }

    static func computeTextBounds(_ t: TextElement) -> CGRect {
        let lines = (t.text.isEmpty ? " " : t.text).components(separatedBy: "\n")
        let lineHeight = t.fontSize * 1.3
        let ctFont = CTFontCreateUIFontForLanguage(.system, t.fontSize, nil)
            ?? CTFontCreateWithName("Helvetica" as CFString, t.fontSize, nil)
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): ctFont
        ]
        var maxWidth: CGFloat = 0
        for line in lines {
            let measureLine = line.isEmpty ? " " : line
            let attrStr = NSAttributedString(string: measureLine, attributes: attrs)
            let ctLine = CTLineCreateWithAttributedString(attrStr)
            let w = CGFloat(CTLineGetTypographicBounds(ctLine, nil, nil, nil))
            if w > maxWidth {
                maxWidth = w
            }
        }
        let estH = CGFloat(lines.count) * lineHeight
        return CGRect(
            x: t.origin.x,
            y: t.origin.y,
            width: max(20, ceil(maxWidth) + 4),
            height: max(lineHeight, estH)
        )
    }

    static func computeRawPathBounds(_ d: String, strokeWidth: CGFloat) -> CGRect {
        let path = parseBasicSVGPathD(d)
        if !path.isEmpty {
            let box = path.boundingBoxOfPath
            if !box.isNull, box.minX.isFinite, box.minY.isFinite, box.width.isFinite, box.height.isFinite {
                let pad = strokeWidth * 0.75
                return CGRect(
                    x: box.minX - pad,
                    y: box.minY - pad,
                    width: max(4, box.width + pad * 2),
                    height: max(4, box.height + pad * 2)
                )
            }
        }
        return CGRect(x: 0, y: 0, width: 100, height: 100)
    }

    static func transformSVGPathD(_ d: String, transform: CGAffineTransform) -> String? {
        let basePath = parseBasicSVGPathD(d)
        guard !basePath.isEmpty else { return nil }
        var t = transform
        guard let transformed = basePath.copy(using: &t) else { return nil }
        var out = ""
        out.reserveCapacity(d.count + 16)
        transformed.applyWithBlock { elementPtr in
            let el = elementPtr.pointee
            let pts = el.points
            switch el.type {
            case .moveToPoint:
                out.append("M\(fmt(pts[0].x)) \(fmt(pts[0].y))")
            case .addLineToPoint:
                out.append("L\(fmt(pts[0].x)) \(fmt(pts[0].y))")
            case .addQuadCurveToPoint:
                out.append("Q\(fmt(pts[0].x)) \(fmt(pts[0].y)) \(fmt(pts[1].x)) \(fmt(pts[1].y))")
            case .addCurveToPoint:
                out.append("C\(fmt(pts[0].x)) \(fmt(pts[0].y)) \(fmt(pts[1].x)) \(fmt(pts[1].y)) \(fmt(pts[2].x)) \(fmt(pts[2].y))")
            case .closeSubpath:
                out.append("Z")
            @unknown default:
                break
            }
        }
        return out.isEmpty ? nil : out
    }

    static func mergeBounds(_ elements: [CanvasElement]) -> CGRect? {
        guard let first = elements.first else { return nil }
        var union = first.bounds
        for el in elements.dropFirst() {
            union = union.union(el.bounds)
        }
        return union
    }

    static func computeFitCamera(elements: [CanvasElement], viewportSize: CGSize, padding: CGFloat = 80) -> CameraState {
        guard let bbox = mergeBounds(elements), viewportSize.width > 0, viewportSize.height > 0 else {
            return CameraState(offset: .zero, zoom: 1.0)
        }

        let contentW = max(1, bbox.width)
        let contentH = max(1, bbox.height)
        let availW = max(40, viewportSize.width - padding * 2)
        let availH = max(40, viewportSize.height - padding * 2)

        let zoom = min(2.0, max(0.1, min(availW / contentW, availH / contentH)))
        let center = CGPoint(x: bbox.midX, y: bbox.midY)
        return CameraState(
            offset: CGPoint(
                x: viewportSize.width * 0.5 - center.x * zoom,
                y: viewportSize.height * 0.5 - center.y * zoom
            ),
            zoom: zoom
        )
    }

    static func computeFitPageCamera(
        pageRect: CGRect,
        viewportSize: CGSize,
        horizontalPadding: CGFloat = 44,
        topInset: CGFloat = 78,
        bottomInset: CGFloat = 104
    ) -> CameraState {
        guard viewportSize.width > 0, viewportSize.height > 0 else {
            return CameraState(offset: .zero, zoom: 1.0)
        }
        let availW = max(80, viewportSize.width - horizontalPadding * 2)
        let availH = max(80, viewportSize.height - topInset - bottomInset)
        let widthZoom = availW / max(1, pageRect.width)
        let heightZoom = availH / max(1, pageRect.height)
        let rawZoom = pageRect.width > pageRect.height
            ? min(widthZoom, heightZoom)
            : min(widthZoom, heightZoom * 1.35)
        let zoom = min(1.25, max(0.25, rawZoom))

        let scaledH = pageRect.height * zoom
        let offsetX = viewportSize.width * 0.5 - pageRect.midX * zoom
        let offsetY: CGFloat
        if scaledH <= availH {
            let bandCenterY = topInset + availH * 0.5
            offsetY = bandCenterY - pageRect.midY * zoom
        } else {
            offsetY = topInset - pageRect.minY * zoom
        }
        return CameraState(offset: CGPoint(x: offsetX, y: offsetY), zoom: zoom)
    }

    static func distancePointToSegment(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let lenSq = dx * dx + dy * dy
        if lenSq == 0 { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lenSq))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    private static func segmentsIntersect(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint) -> Bool {
        func ccw(_ p1: CGPoint, _ p2: CGPoint, _ p3: CGPoint) -> Bool {
            (p3.y - p1.y) * (p2.x - p1.x) > (p2.y - p1.y) * (p3.x - p1.x)
        }
        return ccw(a, c, d) != ccw(b, c, d) && ccw(a, b, c) != ccw(a, b, d)
    }

    static func distanceSegmentToSegment(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint) -> CGFloat {
        if segmentsIntersect(a, b, c, d) { return 0 }
        return min(
            distancePointToSegment(a, c, d),
            distancePointToSegment(b, c, d),
            distancePointToSegment(c, a, b),
            distancePointToSegment(d, a, b)
        )
    }

    static func hitTestSegment(element: CanvasElement, a: CGPoint, b: CGPoint, radius: CGFloat) -> Bool {
        let segBox = CGRect(
            x: min(a.x, b.x) - radius,
            y: min(a.y, b.y) - radius,
            width: abs(b.x - a.x) + radius * 2,
            height: abs(b.y - a.y) + radius * 2
        )
        guard element.bounds.intersects(segBox) else { return false }

        switch element {
        case .stroke(let s):
            let threshold = radius + s.width * 0.45
            if s.points.isEmpty { return true }
            if s.points.count == 1 {
                return distancePointToSegment(s.points[0], a, b) <= threshold
            }
            for i in 0..<(s.points.count - 1) {
                if distanceSegmentToSegment(a, b, s.points[i], s.points[i + 1]) <= threshold {
                    return true
                }
            }
            return false

        case .shape(let s):
            let threshold = radius + s.strokeWidth * 0.5
            switch s.shape {
            case .line, .arrow:
                return distanceSegmentToSegment(a, b, s.start, s.end) <= threshold
            case .rect:
                let minX = min(s.start.x, s.end.x)
                let minY = min(s.start.y, s.end.y)
                let maxX = max(s.start.x, s.end.x)
                let maxY = max(s.start.y, s.end.y)
                let tl = CGPoint(x: minX, y: minY)
                let tr = CGPoint(x: maxX, y: minY)
                let br = CGPoint(x: maxX, y: maxY)
                let bl = CGPoint(x: minX, y: maxY)
                return distanceSegmentToSegment(a, b, tl, tr) <= threshold
                    || distanceSegmentToSegment(a, b, tr, br) <= threshold
                    || distanceSegmentToSegment(a, b, br, bl) <= threshold
                    || distanceSegmentToSegment(a, b, bl, tl) <= threshold
            case .ellipse:
                let cx = (s.start.x + s.end.x) * 0.5
                let cy = (s.start.y + s.end.y) * 0.5
                let rx = max(1, abs(s.end.x - s.start.x) * 0.5)
                let ry = max(1, abs(s.end.y - s.start.y) * 0.5)
                let steps = 28
                for i in 0..<steps {
                    let t1 = (CGFloat(i) / CGFloat(steps)) * .pi * 2
                    let t2 = (CGFloat(i + 1) / CGFloat(steps)) * .pi * 2
                    let p1 = CGPoint(x: cx + rx * cos(t1), y: cy + ry * sin(t1))
                    let p2 = CGPoint(x: cx + rx * cos(t2), y: cy + ry * sin(t2))
                    if distanceSegmentToSegment(a, b, p1, p2) <= threshold {
                        return true
                    }
                }
                return false
            }

        case .text(let t):
            return segmentIntersectsRect(a, b, rect: t.bounds.insetBy(dx: -radius, dy: -radius))

        case .image(let img):
            return segmentIntersectsRect(a, b, rect: img.frame.insetBy(dx: -radius, dy: -radius))
        }
    }

    static func segmentIntersectsRect(_ a: CGPoint, _ b: CGPoint, rect: CGRect) -> Bool {
        if rect.contains(a) || rect.contains(b) { return true }
        let tl = CGPoint(x: rect.minX, y: rect.minY)
        let tr = CGPoint(x: rect.maxX, y: rect.minY)
        let br = CGPoint(x: rect.maxX, y: rect.maxY)
        let bl = CGPoint(x: rect.minX, y: rect.maxY)
        return segmentsIntersect(a, b, tl, tr)
            || segmentsIntersect(a, b, tr, br)
            || segmentsIntersect(a, b, br, bl)
            || segmentsIntersect(a, b, bl, tl)
    }

    static func pointInPolygon(_ p: CGPoint, polygon: [CGPoint]) -> Bool {
        guard polygon.count >= 3 else { return false }
        var inside = false
        var j = polygon.count - 1
        for i in 0..<polygon.count {
            let pi = polygon[i]
            let pj = polygon[j]
            if (pi.y > p.y) != (pj.y > p.y),
               p.x < (pj.x - pi.x) * (p.y - pi.y) / (pj.y - pi.y + 1e-9) + pi.x {
                inside.toggle()
            }
            j = i
        }
        return inside
    }

    static func polygonBounds(_ polygon: [CGPoint]) -> CGRect {
        guard let first = polygon.first else { return .null }
        var minX = first.x
        var minY = first.y
        var maxX = first.x
        var maxY = first.y
        for p in polygon.dropFirst() {
            if p.x < minX { minX = p.x }
            if p.y < minY { minY = p.y }
            if p.x > maxX { maxX = p.x }
            if p.y > maxY { maxY = p.y }
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    static func isElementInLasso(_ el: CanvasElement, polygon: [CGPoint], polygonBounds: CGRect? = nil) -> Bool {
        guard polygon.count >= 3 else { return false }
        let polyBox = polygonBounds ?? Self.polygonBounds(polygon)
        guard el.bounds.intersects(polyBox) else { return false }
        if case .stroke(let s) = el, !s.points.isEmpty {
            let step = max(1, s.points.count / 20)
            var sampled = 0
            var insideCount = 0
            var idx = 0
            while idx < s.points.count {
                sampled += 1
                if pointInPolygon(s.points[idx], polygon: polygon) {
                    insideCount += 1
                }
                idx += step
            }
            return Double(insideCount) > Double(sampled) * 0.45
        }
        if case .image(let img) = el {
            let f = img.frame
            return pointInPolygon(CGPoint(x: f.midX, y: f.midY), polygon: polygon)
                || pointInPolygon(CGPoint(x: f.minX, y: f.minY), polygon: polygon)
                || pointInPolygon(CGPoint(x: f.maxX, y: f.minY), polygon: polygon)
                || pointInPolygon(CGPoint(x: f.maxX, y: f.maxY), polygon: polygon)
                || pointInPolygon(CGPoint(x: f.minX, y: f.maxY), polygon: polygon)
                || f.contains(polygon[0])
        }
        let b = el.bounds
        return pointInPolygon(CGPoint(x: b.midX, y: b.midY), polygon: polygon)
            || pointInPolygon(CGPoint(x: b.minX, y: b.minY), polygon: polygon)
            || pointInPolygon(CGPoint(x: b.maxX, y: b.maxY), polygon: polygon)
    }

    /// Parses basic M / L / Q / T / C / Z SVG path commands for externally imported SVG `<path>` elements.
    static func parseBasicSVGPathD(_ d: String) -> CGPath {
        let path = CGMutablePath()
        guard let regex = basicPathRegex else { return path }
        let ns = d as NSString
        let matches = regex.matches(in: d, range: NSRange(location: 0, length: ns.length))

        var tokens: [String] = []
        tokens.reserveCapacity(matches.count)
        for m in matches {
            tokens.append(ns.substring(with: m.range))
        }

        var i = 0
        var cmd: Character = "M"
        var current = CGPoint.zero
        var lastQuadCtrl: CGPoint?

        func nextNum() -> CGFloat? {
            guard i < tokens.count, let val = Double(tokens[i]) else { return nil }
            i += 1
            return CGFloat(val)
        }

        while i < tokens.count {
            let tok = tokens[i]
            if tok.count == 1, let ch = tok.first, "MLQTCZmlqtcz".contains(ch) {
                cmd = ch
                i += 1
                if cmd == "Z" || cmd == "z" {
                    path.closeSubpath()
                    lastQuadCtrl = nil
                }
                continue
            }

            switch cmd {
            case "M", "m":
                guard let x = nextNum(), let y = nextNum() else { i += 1; continue }
                let pt = cmd == "m" ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                path.move(to: pt)
                current = pt
                lastQuadCtrl = nil
                cmd = cmd == "m" ? "l" : "L"
            case "L", "l":
                guard let x = nextNum(), let y = nextNum() else { i += 1; continue }
                let pt = cmd == "l" ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                path.addLine(to: pt)
                current = pt
                lastQuadCtrl = nil
            case "Q", "q":
                guard let cx = nextNum(), let cy = nextNum(), let x = nextNum(), let y = nextNum() else {
                    i += 1; continue
                }
                let ctrl = cmd == "q" ? CGPoint(x: current.x + cx, y: current.y + cy) : CGPoint(x: cx, y: cy)
                let pt = cmd == "q" ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                path.addQuadCurve(to: pt, control: ctrl)
                lastQuadCtrl = ctrl
                current = pt
            case "T", "t":
                guard let x = nextNum(), let y = nextNum() else {
                    i += 1; continue
                }
                let ctrl = lastQuadCtrl.map { CGPoint(x: 2 * current.x - $0.x, y: 2 * current.y - $0.y) } ?? current
                let pt = cmd == "t" ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                path.addQuadCurve(to: pt, control: ctrl)
                lastQuadCtrl = ctrl
                current = pt
            case "C", "c":
                guard let c1x = nextNum(), let c1y = nextNum(),
                      let c2x = nextNum(), let c2y = nextNum(),
                      let x = nextNum(), let y = nextNum() else {
                    i += 1; continue
                }
                let c1 = cmd == "c" ? CGPoint(x: current.x + c1x, y: current.y + c1y) : CGPoint(x: c1x, y: c1y)
                let c2 = cmd == "c" ? CGPoint(x: current.x + c2x, y: current.y + c2y) : CGPoint(x: c2x, y: c2y)
                let pt = cmd == "c" ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                path.addCurve(to: pt, control1: c1, control2: c2)
                lastQuadCtrl = nil
                current = pt
            default:
                i += 1
            }
        }
        return path
    }
}
