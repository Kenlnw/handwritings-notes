import CoreGraphics
import Foundation
import UIKit

enum PDFExporter {
    static func exportPDF(doc: NoteDocument, fileName: String) -> URL? {
        let baseName = ((fileName as NSString).deletingPathExtension)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
        let safeName = baseName.isEmpty ? "Note" : baseName
        let outputURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(safeName).pdf")

        let images = doc.elements.filter {
            if case .image = $0 { return true }
            return false
        }
        let nonImages = doc.elements.filter {
            if case .image = $0 { return false }
            return true
        }

        if doc.pageLayout.isPaged {
            let layout = doc.pageLayout
            let count = max(1, layout.pageCount)
            let pageBounds = CGRect(x: 0, y: 0, width: layout.pageWidth, height: layout.pageHeight)
            let renderer = UIGraphicsPDFRenderer(bounds: pageBounds)

            do {
                try renderer.writePDF(to: outputURL) { pdfCtx in
                    for pageIdx in 0..<count {
                        pdfCtx.beginPage(withBounds: pageBounds, pageInfo: [:])
                        let ctx = pdfCtx.cgContext
                        let worldPageRect = layout.pageRect(for: pageIdx)

                        ctx.setFillColor(doc.bgColor.uiColor.cgColor)
                        ctx.fill(pageBounds)

                        drawGuides(in: ctx, rect: pageBounds, guide: doc.guide, bgColor: doc.bgColor)

                        ctx.saveGState()
                        ctx.clip(to: pageBounds)
                        ctx.translateBy(x: 0, y: -worldPageRect.minY)

                        for el in images where PageOperations.ownerPageIndex(for: el, in: layout) == pageIdx || el.bounds.intersects(worldPageRect) {
                            drawElement(in: ctx, element: el)
                        }
                        for el in nonImages where PageOperations.ownerPageIndex(for: el, in: layout) == pageIdx || el.bounds.intersects(worldPageRect) {
                            drawElement(in: ctx, element: el)
                        }
                        ctx.restoreGState()
                    }
                }
                return outputURL
            } catch {
                return nil
            }
        } else {
            let padding: CGFloat = 64
            let pageRect: CGRect
            if let union = Geometry.mergeBounds(doc.elements), union.width.isFinite, union.height.isFinite {
                let vx = floor(union.minX - padding)
                let vy = floor(union.minY - padding)
                let vw = max(240, ceil(union.width + padding * 2))
                let vh = max(180, ceil(union.height + padding * 2))
                pageRect = CGRect(x: vx, y: vy, width: vw, height: vh)
            } else {
                pageRect = CGRect(x: 0, y: 0, width: 1200, height: 800)
            }

            let pdfBounds = CGRect(origin: .zero, size: pageRect.size)
            let renderer = UIGraphicsPDFRenderer(bounds: pdfBounds)
            do {
                try renderer.writePDF(to: outputURL) { pdfCtx in
                    pdfCtx.beginPage(withBounds: pdfBounds, pageInfo: [:])
                    let ctx = pdfCtx.cgContext

                    ctx.setFillColor(doc.bgColor.uiColor.cgColor)
                    ctx.fill(pdfBounds)

                    ctx.saveGState()
                    ctx.translateBy(x: -pageRect.minX, y: -pageRect.minY)
                    drawGuides(in: ctx, rect: pageRect, guide: doc.guide, bgColor: doc.bgColor)

                    for el in images {
                        drawElement(in: ctx, element: el)
                    }
                    for el in nonImages {
                        drawElement(in: ctx, element: el)
                    }
                    ctx.restoreGState()
                }
                return outputURL
            } catch {
                return nil
            }
        }
    }

    static func renderPageThumbnail(doc: NoteDocument, pageIndex: Int, targetWidth: CGFloat = 220) -> UIImage {
        let layout = doc.pageLayout
        let pw = max(1, layout.pageWidth)
        let ph = max(1, layout.pageHeight)
        let scale = targetWidth / pw
        let thumbSize = CGSize(width: targetWidth, height: max(1, round(ph * scale)))
        let worldPageRect = layout.pageRect(for: pageIndex)

        let format = UIGraphicsImageRendererFormat()
        format.scale = 2.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: thumbSize, format: format)

        return renderer.image { rendererCtx in
            let ctx = rendererCtx.cgContext
            ctx.setFillColor(doc.bgColor.uiColor.cgColor)
            ctx.fill(CGRect(origin: .zero, size: thumbSize))

            ctx.saveGState()
            ctx.scaleBy(x: scale, y: scale)

            let localPageRect = CGRect(x: 0, y: 0, width: pw, height: ph)
            drawGuides(in: ctx, rect: localPageRect, guide: doc.guide, bgColor: doc.bgColor)

            ctx.clip(to: localPageRect)
            ctx.translateBy(x: 0, y: -worldPageRect.minY)

            let pageEls = PageOperations.elements(onPage: pageIndex, in: doc)
            for el in pageEls {
                if case .image = el {
                    drawElement(in: ctx, element: el)
                }
            }
            for el in pageEls {
                if case .image = el { continue }
                drawElement(in: ctx, element: el)
            }
            ctx.restoreGState()
        }
    }

    static func drawGuides(in ctx: CGContext, rect: CGRect, guide: GuideType, bgColor: PaperBg) {
        guard guide != .none else { return }

        let guideColor = bgColor.isDark
            ? UIColor(white: 1.0, alpha: 0.11).cgColor
            : UIColor(red: 15.0 / 255.0, green: 23.0 / 255.0, blue: 42.0 / 255.0, alpha: 0.11).cgColor

        ctx.saveGState()
        ctx.clip(to: rect)
        ctx.setFillColor(guideColor)
        ctx.setStrokeColor(guideColor)
        ctx.setLineWidth(1.0)

        switch guide {
        case .dots:
            let step: CGFloat = 32
            let r: CGFloat = 1.25
            let startX = rect.minX + 16
            let startY = rect.minY + 16
            var rects: [CGRect] = []
            var x = startX
            while x < rect.maxX {
                var y = startY
                while y < rect.maxY {
                    rects.append(CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
                    y += step
                }
                x += step
            }
            if !rects.isEmpty {
                ctx.fill(rects)
            }

        case .grid:
            let step: CGFloat = 32
            ctx.beginPath()
            var x = rect.minX + step
            while x < rect.maxX {
                ctx.move(to: CGPoint(x: x, y: rect.minY))
                ctx.addLine(to: CGPoint(x: x, y: rect.maxY))
                x += step
            }
            var y = rect.minY + step
            while y < rect.maxY {
                ctx.move(to: CGPoint(x: rect.minX, y: y))
                ctx.addLine(to: CGPoint(x: rect.maxX, y: y))
                y += step
            }
            ctx.strokePath()

        case .ruled:
            let step: CGFloat = 40
            ctx.beginPath()
            var y = rect.minY + step
            while y < rect.maxY {
                ctx.move(to: CGPoint(x: rect.minX, y: y))
                ctx.addLine(to: CGPoint(x: rect.maxX, y: y))
                y += step
            }
            ctx.strokePath()

        case .none:
            break
        }

        ctx.restoreGState()
    }

    static func drawElement(in ctx: CGContext, element el: CanvasElement) {
        switch el {
        case .stroke(let s):
            let cgPath = s.rawPathD.map { Geometry.parseBasicSVGPathD($0) }
                ?? Geometry.buildSmoothCGPath(points: s.points)
            ctx.saveGState()
            ctx.setAlpha(s.opacity)
            ctx.setStrokeColor(UIColor.cached(hex: s.colorHex).cgColor)
            ctx.setLineWidth(s.width)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.addPath(cgPath)
            ctx.strokePath()
            ctx.restoreGState()

        case .shape(let sh):
            ctx.saveGState()
            ctx.setStrokeColor(UIColor.cached(hex: sh.colorHex).cgColor)
            ctx.setLineWidth(sh.strokeWidth)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            switch sh.shape {
            case .line:
                ctx.beginPath()
                ctx.move(to: sh.start)
                ctx.addLine(to: sh.end)
                ctx.strokePath()
            case .arrow:
                ctx.beginPath()
                ctx.move(to: sh.start)
                ctx.addLine(to: sh.end)
                ctx.strokePath()
                ctx.addPath(Geometry.buildArrowHeadCGPath(from: sh.start, to: sh.end, strokeWidth: sh.strokeWidth))
                ctx.strokePath()
            case .rect:
                let rect = CGRect(
                    x: min(sh.start.x, sh.end.x),
                    y: min(sh.start.y, sh.end.y),
                    width: abs(sh.end.x - sh.start.x),
                    height: abs(sh.end.y - sh.start.y)
                )
                let path = UIBezierPath(roundedRect: rect, cornerRadius: 6).cgPath
                if sh.fillHex != "none" && !sh.fillHex.isEmpty {
                    ctx.setFillColor(UIColor.cached(hex: sh.fillHex).cgColor)
                    ctx.addPath(path)
                    ctx.fillPath()
                }
                ctx.addPath(path)
                ctx.strokePath()
            case .ellipse:
                let rect = CGRect(
                    x: min(sh.start.x, sh.end.x),
                    y: min(sh.start.y, sh.end.y),
                    width: max(1, abs(sh.end.x - sh.start.x)),
                    height: max(1, abs(sh.end.y - sh.start.y))
                )
                if sh.fillHex != "none" && !sh.fillHex.isEmpty {
                    ctx.setFillColor(UIColor.cached(hex: sh.fillHex).cgColor)
                    ctx.fillEllipse(in: rect)
                }
                ctx.strokeEllipse(in: rect)
            }
            ctx.restoreGState()

        case .text(let t):
            let font = UIFont.systemFont(ofSize: t.fontSize, weight: .regular)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: UIColor.cached(hex: t.colorHex)
            ]
            let lines = t.text.components(separatedBy: "\n")
            let lineHeight = t.fontSize * 1.3
            UIGraphicsPushContext(ctx)
            for (idx, line) in lines.enumerated() {
                let pt = CGPoint(x: t.origin.x, y: t.origin.y + CGFloat(idx) * lineHeight)
                (line as NSString).draw(at: pt, withAttributes: attrs)
            }
            UIGraphicsPopContext()

        case .image(let img):
            guard let uiImage = ImageProcessor.bestCachedImage(id: img.id)?.image
                    ?? ImageProcessor.decode(base64: img.base64Data) else {
                return
            }
            UIGraphicsPushContext(ctx)
            uiImage.draw(in: img.frame)
            UIGraphicsPopContext()
        }
    }
}
