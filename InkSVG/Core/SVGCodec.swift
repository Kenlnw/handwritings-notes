import CoreGraphics
import Foundation

enum SVGCodec {
    private static let svgNS = "http://www.w3.org/2000/svg"
    private static let textFontFamily = "-apple-system, BlinkMacSystemFont, Helvetica, Arial, sans-serif"

    private static func fmt(_ n: CGFloat) -> String {
        let r = (n * 100).rounded() / 100
        if r == r.rounded() {
            return String(Int(r))
        }
        return String(format: "%.2f", Double(r))
    }

    private static func fmt1(_ n: CGFloat) -> String {
        let t = Int((n * 10).rounded())
        if t % 10 == 0 {
            return String(t / 10)
        }
        let sign = t < 0 ? "-" : ""
        let absT = abs(t)
        return "\(sign)\(absT / 10).\(absT % 10)"
    }

    private struct StrokeStyleKey: Equatable {
        let kind: String
        let colorHex: String
        let widthStr: String
        let opacityStr: String?
    }

    private struct PendingStroke {
        let id: String
        let d: String
    }

    private static func esc(_ str: String) -> String {
        str
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    private static func decodePoints(_ raw: String?) -> [CGPoint] {
        guard let raw, !raw.isEmpty else { return [] }
        var pts: [CGPoint] = []
        for token in raw.split(separator: ";") {
            let parts = token.split(separator: ",")
            guard parts.count >= 2,
                  let x = Double(parts[0]),
                  let y = Double(parts[1]) else { continue }
            pts.append(CGPoint(x: x, y: y))
        }
        return pts
    }

    static func serialize(_ doc: NoteDocument) -> String {
        let padding: CGFloat = 64
        let union = Geometry.mergeBounds(doc.elements)

        let vx: CGFloat
        let vy: CGFloat
        let vw: CGFloat
        let vh: CGFloat

        if let b = union, b.width.isFinite, b.height.isFinite {
            vx = floor(b.minX - padding)
            vy = floor(b.minY - padding)
            vw = max(240, ceil(b.width + padding * 2))
            vh = max(180, ceil(b.height + padding * 2))
        } else {
            vx = 0
            vy = 0
            vw = 1200
            vh = 800
        }

        var lines: [String] = [
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?>",
            "<svg xmlns=\"\(svgNS)\" viewBox=\"\(fmt1(vx)) \(fmt1(vy)) \(fmt1(vw)) \(fmt1(vh))\" width=\"\(fmt1(vw))\" height=\"\(fmt1(vh))\" data-app=\"inksvg\" data-version=\"3\" data-bg=\"\(esc(doc.bgColor.rawValue))\" data-guide=\"\(esc(doc.guide.rawValue))\">",
            "  <rect data-role=\"paper\" x=\"\(fmt1(vx))\" y=\"\(fmt1(vy))\" width=\"\(fmt1(vw))\" height=\"\(fmt1(vh))\" fill=\"\(esc(doc.bgColor.rawValue))\" />"
        ]

        // Always serialize images first so external viewers render them behind ink & annotations
        let orderedElements: [CanvasElement] =
            doc.elements.filter {
                if case .image = $0 { return true }
                return false
            } + doc.elements.filter {
                if case .image = $0 { return false }
                return true
            }

        var runStyle: StrokeStyleKey?
        var runStrokes: [PendingStroke] = []

        func flushStrokeRun() {
            guard let style = runStyle, !runStrokes.isEmpty else {
                runStyle = nil
                runStrokes.removeAll(keepingCapacity: true)
                return
            }
            if runStrokes.count == 1 {
                let item = runStrokes[0]
                let opacityAttr = style.opacityStr.map { " opacity=\"\($0)\"" } ?? ""
                lines.append(
                    "  <path data-id=\"\(esc(item.id))\" data-kind=\"\(style.kind)\" d=\"\(esc(item.d))\" fill=\"none\" stroke=\"\(esc(style.colorHex))\" stroke-width=\"\(style.widthStr)\" stroke-linecap=\"round\" stroke-linejoin=\"round\"\(opacityAttr) />"
                )
            } else {
                let opacityAttr = style.opacityStr.map { " stroke-opacity=\"\($0)\"" } ?? ""
                lines.append(
                    "  <g data-kind=\"\(style.kind)\" fill=\"none\" stroke=\"\(esc(style.colorHex))\" stroke-width=\"\(style.widthStr)\" stroke-linecap=\"round\" stroke-linejoin=\"round\"\(opacityAttr)>"
                )
                for item in runStrokes {
                    lines.append("    <path data-id=\"\(esc(item.id))\" d=\"\(esc(item.d))\" />")
                }
                lines.append("  </g>")
            }
            runStyle = nil
            runStrokes.removeAll(keepingCapacity: true)
        }

        for el in orderedElements {
            switch el {
            case .stroke(let s):
                let d = s.rawPathD ?? Geometry.buildSmoothSVGPathD(points: s.points)
                guard !d.isEmpty else { continue }
                let style = StrokeStyleKey(
                    kind: s.isHighlighter ? "highlighter" : "pen",
                    colorHex: s.colorHex,
                    widthStr: fmt(s.width),
                    opacityStr: s.opacity < 0.99 ? fmt(s.opacity) : nil
                )
                if runStyle != style {
                    flushStrokeRun()
                    runStyle = style
                }
                runStrokes.append(PendingStroke(id: s.id, d: d))

            case .shape(let sh):
                flushStrokeRun()
                let x1 = fmt1(sh.start.x)
                let y1 = fmt1(sh.start.y)
                let x2 = fmt1(sh.end.x)
                let y2 = fmt1(sh.end.y)
                let sw = fmt(sh.strokeWidth)

                switch sh.shape {
                case .line:
                    lines.append(
                        "  <line data-id=\"\(esc(sh.id))\" data-kind=\"line\" x1=\"\(x1)\" y1=\"\(y1)\" x2=\"\(x2)\" y2=\"\(y2)\" stroke=\"\(esc(sh.colorHex))\" stroke-width=\"\(sw)\" stroke-linecap=\"round\" />"
                    )
                case .arrow:
                    let (_, headD) = Geometry.buildArrowHeadPath(from: sh.start, to: sh.end, strokeWidth: sh.strokeWidth)
                    lines.append(
                        "  <g data-id=\"\(esc(sh.id))\" data-kind=\"arrow\" data-x1=\"\(x1)\" data-y1=\"\(y1)\" data-x2=\"\(x2)\" data-y2=\"\(y2)\" data-color=\"\(esc(sh.colorHex))\" data-sw=\"\(sw)\">"
                    )
                    lines.append(
                        "    <line x1=\"\(x1)\" y1=\"\(y1)\" x2=\"\(x2)\" y2=\"\(y2)\" stroke=\"\(esc(sh.colorHex))\" stroke-width=\"\(sw)\" stroke-linecap=\"round\" />"
                    )
                    if !headD.isEmpty {
                        lines.append(
                            "    <path d=\"\(esc(headD))\" fill=\"none\" stroke=\"\(esc(sh.colorHex))\" stroke-width=\"\(sw)\" stroke-linecap=\"round\" stroke-linejoin=\"round\" />"
                        )
                    }
                    lines.append("  </g>")
                case .rect:
                    let rx = fmt1(min(sh.start.x, sh.end.x))
                    let ry = fmt1(min(sh.start.y, sh.end.y))
                    let rw = fmt1(abs(sh.end.x - sh.start.x))
                    let rh = fmt1(abs(sh.end.y - sh.start.y))
                    lines.append(
                        "  <rect data-id=\"\(esc(sh.id))\" data-kind=\"rect\" x=\"\(rx)\" y=\"\(ry)\" width=\"\(rw)\" height=\"\(rh)\" rx=\"6\" fill=\"\(esc(sh.fillHex))\" stroke=\"\(esc(sh.colorHex))\" stroke-width=\"\(sw)\" />"
                    )
                case .ellipse:
                    let cx = fmt1((sh.start.x + sh.end.x) * 0.5)
                    let cy = fmt1((sh.start.y + sh.end.y) * 0.5)
                    let erx = fmt1(abs(sh.end.x - sh.start.x) * 0.5)
                    let ery = fmt1(abs(sh.end.y - sh.start.y) * 0.5)
                    lines.append(
                        "  <ellipse data-id=\"\(esc(sh.id))\" data-kind=\"ellipse\" cx=\"\(cx)\" cy=\"\(cy)\" rx=\"\(erx)\" ry=\"\(ery)\" fill=\"\(esc(sh.fillHex))\" stroke=\"\(esc(sh.colorHex))\" stroke-width=\"\(sw)\" />"
                    )
                }

            case .text(let t):
                flushStrokeRun()
                let tx = fmt1(t.origin.x)
                let ty = fmt1(t.origin.y)
                let fs = fmt1(t.fontSize)
                let lineHeight = fmt1(t.fontSize * 1.3)
                let firstY = fmt1(t.origin.y + t.fontSize)
                let textLines = t.text.components(separatedBy: "\n")

                lines.append(
                    "  <text data-id=\"\(esc(t.id))\" data-kind=\"text\" x=\"\(tx)\" y=\"\(ty)\" fill=\"\(esc(t.colorHex))\" font-size=\"\(fs)\" font-family=\"\(esc(textFontFamily))\">"
                )
                for (idx, line) in textLines.enumerated() {
                    let body = line.isEmpty ? " " : esc(line)
                    if idx == 0 {
                        lines.append("    <tspan x=\"\(tx)\" y=\"\(firstY)\">\(body)</tspan>")
                    } else {
                        lines.append("    <tspan x=\"\(tx)\" dy=\"\(lineHeight)\">\(body)</tspan>")
                    }
                }
                lines.append("  </text>")

            case .image(let img):
                flushStrokeRun()
                let ix = fmt1(img.frame.origin.x)
                let iy = fmt1(img.frame.origin.y)
                let iw = fmt1(img.frame.width)
                let ih = fmt1(img.frame.height)
                lines.append(
                    "  <image data-id=\"\(esc(img.id))\" data-kind=\"image\" x=\"\(ix)\" y=\"\(iy)\" width=\"\(iw)\" height=\"\(ih)\" preserveAspectRatio=\"none\" href=\"data:\(esc(img.mimeType));base64,\(img.base64Data)\" />"
                )
            }
        }

        flushStrokeRun()
        lines.append("</svg>")
        return lines.joined(separator: "\n")
    }

    static func parse(_ svgString: String) -> NoteDocument {
        guard let data = svgString.data(using: .utf8) else {
            return .empty
        }
        let parser = XMLParser(data: data)
        let delegate = ParserDelegate()
        parser.delegate = delegate
        parser.parse()
        return NoteDocument(
            elements: delegate.elements,
            bgColor: delegate.bgColor,
            guide: delegate.guide
        )
    }

    private final class ParserDelegate: NSObject, XMLParserDelegate {
        private static let numberRegex = try? NSRegularExpression(pattern: #"-?\d+(?:\.\d+)?"#)
        private static let inheritableGroupKeys = [
            "data-kind", "fill", "stroke", "stroke-width", "data-size",
            "opacity", "stroke-opacity", "font-size", "font-family"
        ]

        var elements: [CanvasElement] = []
        var bgColor: PaperBg = .warm
        var guide: GuideType = .dots

        private var arrowGroupDepth = 0
        private var groupAttrStack: [[String: String]] = []
        private var inTextElement = false
        private var currentTextAttrs: [String: String] = [:]
        private var currentTspans: [String] = []
        private var currentChars = ""
        private var inTspan = false

        private func attr(_ key: String, in local: [String: String]) -> String? {
            local[key] ?? groupAttrStack.last?[key]
        }

        private func num(_ str: String?, fallback: CGFloat = 0) -> CGFloat {
            guard let str, let d = Double(str) else { return fallback }
            return CGFloat(d)
        }

        private func estimateRawBounds(_ d: String) -> CGRect {
            let parsedPath = Geometry.parseBasicSVGPathD(d)
            if !parsedPath.isEmpty {
                let box = parsedPath.boundingBoxOfPath
                if !box.isNull, box.minX.isFinite, box.minY.isFinite, box.width.isFinite, box.height.isFinite {
                    return CGRect(x: box.minX, y: box.minY, width: max(4, box.width), height: max(4, box.height))
                }
            }
            guard let regex = Self.numberRegex else {
                return CGRect(x: 0, y: 0, width: 100, height: 100)
            }
            let ns = d as NSString
            let matches = regex.matches(in: d, range: NSRange(location: 0, length: ns.length))
            var minX = CGFloat.infinity
            var minY = CGFloat.infinity
            var maxX = -CGFloat.infinity
            var maxY = -CGFloat.infinity
            var idx = 0
            while idx + 1 < matches.count {
                if let x = Double(ns.substring(with: matches[idx].range)),
                   let y = Double(ns.substring(with: matches[idx + 1].range)) {
                    minX = min(minX, CGFloat(x))
                    minY = min(minY, CGFloat(y))
                    maxX = max(maxX, CGFloat(x))
                    maxY = max(maxY, CGFloat(y))
                }
                idx += 2
            }
            guard minX.isFinite else { return CGRect(x: 0, y: 0, width: 100, height: 100) }
            return CGRect(x: minX, y: minY, width: max(4, maxX - minX), height: max(4, maxY - minY))
        }

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?,
            attributes attrs: [String: String]
        ) {
            let tag = elementName.lowercased()

            if tag == "svg" {
                if let bg = attrs["data-bg"], let parsed = PaperBg(rawValue: bg) {
                    bgColor = parsed
                }
                if let g = attrs["data-guide"], let parsed = GuideType(rawValue: g) {
                    guide = parsed
                }
                return
            }

            if arrowGroupDepth > 0 {
                if tag == "g" {
                    arrowGroupDepth += 1
                }
                return
            }

            if attrs["data-role"] == "paper" {
                if let fill = attrs["fill"], let parsed = PaperBg(rawValue: fill) {
                    bgColor = parsed
                }
                return
            }

            if tag == "g" {
                if attrs["data-kind"] == "arrow" {
                    arrowGroupDepth = 1
                    let id = attrs["data-id"] ?? ShortID.generate()
                    var shape = ShapeElement(
                        id: id,
                        shape: .arrow,
                        colorHex: attrs["data-color"] ?? attr("stroke", in: attrs) ?? "#1E293B",
                        strokeWidth: num(attrs["data-sw"] ?? attr("stroke-width", in: attrs), fallback: 3),
                        fillHex: "none",
                        start: CGPoint(x: num(attrs["data-x1"]), y: num(attrs["data-y1"])),
                        end: CGPoint(x: num(attrs["data-x2"]), y: num(attrs["data-y2"])),
                        bounds: .zero
                    )
                    shape.bounds = Geometry.computeShapeBounds(shape)
                    elements.append(.shape(shape))
                } else {
                    var merged = groupAttrStack.last ?? [:]
                    for key in Self.inheritableGroupKeys {
                        if let val = attrs[key] {
                            merged[key] = val
                        }
                    }
                    groupAttrStack.append(merged)
                }
                return
            }

            let id = attrs["data-id"] ?? ShortID.generate()
            let kind = attr("data-kind", in: attrs)

            if tag == "path" {
                let d = attrs["d"] ?? ""
                var pts = SVGCodec.decodePoints(attrs["data-pts"])
                if pts.isEmpty && (kind == "pen" || kind == "highlighter") {
                    pts = Geometry.extractPointsFromSmoothSVGPathD(d) ?? []
                }
                let localOpacity = attrs["opacity"] ?? attrs["stroke-opacity"]
                let inheritedOpacity = groupAttrStack.last?["stroke-opacity"] ?? groupAttrStack.last?["opacity"]
                let opacity = num(localOpacity ?? inheritedOpacity, fallback: 1.0)
                let fillColor = attr("fill", in: attrs)
                let strokeColor = attr("stroke", in: attrs)
                let isHighlighter = kind == "highlighter" || (fillColor == "none" && opacity < 0.99)
                let width = num(attr("data-size", in: attrs) ?? attr("stroke-width", in: attrs), fallback: isHighlighter ? 18 : 4)
                let colorHex: String
                if let strokeColor, strokeColor != "none" {
                    colorHex = strokeColor
                } else if let fillColor, fillColor != "none" {
                    colorHex = fillColor
                } else {
                    colorHex = "#1E293B"
                }

                var stroke = StrokeElement(
                    id: id,
                    isHighlighter: isHighlighter,
                    colorHex: colorHex,
                    width: width,
                    opacity: opacity,
                    points: pts,
                    rawPathD: pts.isEmpty ? d : nil,
                    bounds: .zero
                )
                stroke.bounds = pts.isEmpty ? estimateRawBounds(d) : Geometry.computeStrokeBounds(stroke)
                elements.append(.stroke(stroke))
                return
            }

            if tag == "line" {
                var shape = ShapeElement(
                    id: id,
                    shape: .line,
                    colorHex: attr("stroke", in: attrs) ?? "#1E293B",
                    strokeWidth: num(attr("stroke-width", in: attrs), fallback: 3),
                    fillHex: "none",
                    start: CGPoint(x: num(attrs["x1"]), y: num(attrs["y1"])),
                    end: CGPoint(x: num(attrs["x2"]), y: num(attrs["y2"])),
                    bounds: .zero
                )
                shape.bounds = Geometry.computeShapeBounds(shape)
                elements.append(.shape(shape))
                return
            }

            if tag == "rect" {
                let x = num(attrs["x"])
                let y = num(attrs["y"])
                let w = num(attrs["width"])
                let h = num(attrs["height"])
                var shape = ShapeElement(
                    id: id,
                    shape: .rect,
                    colorHex: attr("stroke", in: attrs) ?? "#1E293B",
                    strokeWidth: num(attr("stroke-width", in: attrs), fallback: 3),
                    fillHex: attr("fill", in: attrs) ?? "none",
                    start: CGPoint(x: x, y: y),
                    end: CGPoint(x: x + w, y: y + h),
                    bounds: .zero
                )
                shape.bounds = Geometry.computeShapeBounds(shape)
                elements.append(.shape(shape))
                return
            }

            if tag == "ellipse" {
                let cx = num(attrs["cx"])
                let cy = num(attrs["cy"])
                let rx = num(attrs["rx"])
                let ry = num(attrs["ry"])
                var shape = ShapeElement(
                    id: id,
                    shape: .ellipse,
                    colorHex: attr("stroke", in: attrs) ?? "#1E293B",
                    strokeWidth: num(attr("stroke-width", in: attrs), fallback: 3),
                    fillHex: attr("fill", in: attrs) ?? "none",
                    start: CGPoint(x: cx - rx, y: cy - ry),
                    end: CGPoint(x: cx + rx, y: cy + ry),
                    bounds: .zero
                )
                shape.bounds = Geometry.computeShapeBounds(shape)
                elements.append(.shape(shape))
                return
            }

            if tag == "image" {
                let href = attrs["href"] ?? attrs["xlink:href"] ?? ""
                if href.hasPrefix("data:"), let commaIdx = href.firstIndex(of: ",") {
                    let meta = String(href[href.index(href.startIndex, offsetBy: 5)..<commaIdx])
                    let mime = meta.split(separator: ";").first.map(String.init) ?? "image/jpeg"
                    let rawB64 = String(href[href.index(after: commaIdx)...])
                    let b64 = rawB64.rangeOfCharacter(from: .whitespacesAndNewlines) != nil
                        ? rawB64.components(separatedBy: .whitespacesAndNewlines).joined()
                        : rawB64
                    let x = num(attrs["x"])
                    let y = num(attrs["y"])
                    let w = num(attrs["width"])
                    let h = num(attrs["height"])
                    if !b64.isEmpty, w > 0, h > 0 {
                        let imgEl = ImageElement(
                            id: id,
                            mimeType: mime,
                            base64Data: b64,
                            frame: CGRect(x: x, y: y, width: w, height: h)
                        )
                        elements.append(.image(imgEl))
                    }
                }
                return
            }

            if tag == "text" {
                inTextElement = true
                var merged = groupAttrStack.last ?? [:]
                for (k, v) in attrs {
                    merged[k] = v
                }
                currentTextAttrs = merged
                currentTspans = []
                currentChars = ""
                return
            }

            if tag == "tspan" && inTextElement {
                inTspan = true
                currentChars = ""
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if inTextElement {
                currentChars += string
            }
        }

        func parser(
            _ parser: XMLParser,
            didEndElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?
        ) {
            let tag = elementName.lowercased()

            if tag == "g" {
                if arrowGroupDepth > 0 {
                    arrowGroupDepth -= 1
                } else if !groupAttrStack.isEmpty {
                    groupAttrStack.removeLast()
                }
                return
            }

            if tag == "tspan" && inTextElement {
                inTspan = false
                currentTspans.append(currentChars)
                currentChars = ""
                return
            }

            if tag == "text" && inTextElement {
                inTextElement = false
                let text = currentTspans.isEmpty
                    ? currentChars.trimmingCharacters(in: .whitespacesAndNewlines)
                    : currentTspans.joined(separator: "\n")
                let fontSize = num(currentTextAttrs["font-size"], fallback: 22)
                var textEl = TextElement(
                    id: currentTextAttrs["data-id"] ?? ShortID.generate(),
                    text: text,
                    origin: CGPoint(x: num(currentTextAttrs["x"]), y: num(currentTextAttrs["y"])),
                    fontSize: fontSize,
                    colorHex: currentTextAttrs["fill"] ?? "#1E293B",
                    bounds: .zero
                )
                textEl.bounds = Geometry.computeTextBounds(textEl)
                elements.append(.text(textEl))
                currentTextAttrs = [:]
                currentTspans = []
                currentChars = ""
            }
        }
    }
}
