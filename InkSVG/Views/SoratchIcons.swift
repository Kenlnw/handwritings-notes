import SwiftUI

enum SoratchIconKind {
    case pen
    case highlighter
    case eraser
    case lasso
    case line
    case arrow
    case rect
    case ellipse
    case text
    case imagePlus
    case svgNote
    case pdfFile
    case folder
    case folderOpen
    case newNote
    case brandMark

    static func from(tool: ToolType) -> SoratchIconKind {
        switch tool {
        case .pen: return .pen
        case .highlighter: return .highlighter
        case .eraser: return .eraser
        case .lasso: return .lasso
        case .line: return .line
        case .arrow: return .arrow
        case .rect: return .rect
        case .ellipse: return .ellipse
        case .text: return .text
        }
    }
}

/// Custom 2.5D cel-shaded vector icons drawn on a normalized 24x24 grid.
struct SoratchIcon: View {
    @Environment(\.colorScheme) private var colorScheme

    let kind: SoratchIconKind
    var size: CGFloat = 22
    var isSelected: Bool = false
    var accentOverride: Color? = nil

    var body: some View {
        let palette = SoratchPalette(colorScheme)
        let stroke = isSelected ? Color.white : palette.ink
        let face = isSelected ? palette.accent : palette.card
        let shadowPlane = isSelected ? Color(hex: "#0F172A").opacity(0.45) : palette.ink
        let accent = accentOverride ?? (isSelected ? palette.highlighterWash : palette.accent)
        let wash = isSelected ? palette.highlighterWash.opacity(0.85) : palette.highlighterWash

        Canvas { ctx, canvasSize in
            ctx.scaleBy(x: canvasSize.width / 24.0, y: canvasSize.height / 24.0)

            let roundStyle = StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round)
            let thinStyle = StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round)

            switch kind {
            case .pen:
                drawPen(ctx: &ctx, stroke: stroke, face: face, shadow: shadowPlane, accent: accent, round: roundStyle)
            case .highlighter:
                drawHighlighter(ctx: &ctx, stroke: stroke, face: face, shadow: shadowPlane, accent: accent, round: roundStyle)
            case .eraser:
                drawEraser(ctx: &ctx, stroke: stroke, face: face, shadow: shadowPlane, accent: accent, round: roundStyle)
            case .lasso:
                drawLasso(ctx: &ctx, stroke: stroke, face: face, shadow: shadowPlane, accent: accent, round: roundStyle)
            case .line:
                drawLine(ctx: &ctx, stroke: stroke, face: face, shadow: shadowPlane, accent: accent, round: roundStyle, thin: thinStyle)
            case .arrow:
                drawArrow(ctx: &ctx, stroke: stroke, shadow: shadowPlane, accent: accent, round: roundStyle)
            case .rect:
                drawRect(ctx: &ctx, stroke: stroke, face: face, shadow: shadowPlane, round: roundStyle)
            case .ellipse:
                drawEllipse(ctx: &ctx, stroke: stroke, face: face, shadow: shadowPlane, round: roundStyle)
            case .text:
                drawText(ctx: &ctx, stroke: stroke, shadow: shadowPlane, accent: accent, round: roundStyle)
            case .imagePlus:
                drawImagePlus(ctx: &ctx, stroke: stroke, face: face, shadow: shadowPlane, accent: accent, round: roundStyle, thin: thinStyle)
            case .svgNote:
                drawSVGNote(ctx: &ctx, stroke: stroke, face: face, shadow: shadowPlane, accent: accent, fold: palette.softFill, round: roundStyle, thin: thinStyle)
            case .pdfFile:
                let pdfColor = accentOverride ?? (isSelected ? Color(hex: "#FCA5A5") : palette.pdfAccent)
                drawPDFFile(ctx: &ctx, stroke: stroke, face: face, shadow: shadowPlane, accent: pdfColor, fold: palette.softFill, round: roundStyle, thin: thinStyle)
            case .folder:
                drawFolder(ctx: &ctx, open: false, stroke: stroke, face: face, shadow: shadowPlane, accent: accent, round: roundStyle)
            case .folderOpen:
                drawFolder(ctx: &ctx, open: true, stroke: stroke, face: face, shadow: shadowPlane, accent: accent, round: roundStyle)
            case .newNote:
                drawNewNote(ctx: &ctx, stroke: stroke, face: face, shadow: shadowPlane, accent: accent, round: roundStyle, thin: thinStyle)
            case .brandMark:
                drawBrandMark(ctx: &ctx, stroke: stroke, accent: accent, round: roundStyle)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func drawPen(
        ctx: inout GraphicsContext,
        stroke: Color,
        face: Color,
        shadow: Color,
        accent: Color,
        round: StrokeStyle
    ) {
        ctx.drawLayer { layer in
            layer.translateBy(x: 4.4, y: 19.8)
            layer.rotate(by: .degrees(42))

            // Slender 2.5D dark side plane
            var side = Path()
            side.move(to: CGPoint(x: 2.0, y: -5.5))
            side.addLine(to: CGPoint(x: 2.0, y: -19.6))
            side.addLine(to: CGPoint(x: 3.6, y: -18.8))
            side.addLine(to: CGPoint(x: 3.6, y: -4.4))
            side.addLine(to: CGPoint(x: 0.0, y: 0.0))
            side.closeSubpath()
            layer.fill(side, with: .color(shadow))
            layer.stroke(side, with: .color(stroke), style: round)

            // Rounded cap in muted sage accent
            var cap = Path()
            cap.addRoundedRect(in: CGRect(x: -2.4, y: -20.4, width: 4.4, height: 3.4), cornerSize: CGSize(width: 1.2, height: 1.2))
            layer.fill(cap, with: .color(accent))
            layer.stroke(cap, with: .color(stroke), style: round)

            // Slender body
            let body = Path(CGRect(x: -2.4, y: -17.2, width: 4.4, height: 11.7))
            layer.fill(body, with: .color(face))
            layer.stroke(body, with: .color(stroke), style: round)

            // Tapered cone + sharp nib
            var cone = Path()
            cone.move(to: CGPoint(x: -2.4, y: -5.5))
            cone.addLine(to: CGPoint(x: 2.0, y: -5.5))
            cone.addLine(to: CGPoint(x: -0.1, y: 0.0))
            cone.closeSubpath()
            layer.fill(cone, with: .color(face))
            layer.stroke(cone, with: .color(stroke), style: round)

            var nib = Path()
            nib.move(to: CGPoint(x: -1.1, y: -2.3))
            nib.addLine(to: CGPoint(x: 0.9, y: -2.3))
            nib.addLine(to: CGPoint(x: -0.1, y: 0.0))
            nib.closeSubpath()
            layer.fill(nib, with: .color(stroke))
        }
    }

    private func drawHighlighter(
        ctx: inout GraphicsContext,
        stroke: Color,
        face: Color,
        shadow: Color,
        accent: Color,
        round: StrokeStyle
    ) {
        ctx.drawLayer { layer in
            layer.translateBy(x: 5.0, y: 19.5)
            layer.rotate(by: .degrees(40))

            // Bold 2.5D dark side plane
            var side = Path()
            side.move(to: CGPoint(x: 3.0, y: -7.0))
            side.addLine(to: CGPoint(x: 3.0, y: -18.5))
            side.addLine(to: CGPoint(x: 5.0, y: -17.4))
            side.addLine(to: CGPoint(x: 5.0, y: -5.6))
            side.addLine(to: CGPoint(x: 2.2, y: -4.2))
            side.closeSubpath()
            layer.fill(side, with: .color(shadow))
            layer.stroke(side, with: .color(stroke), style: round)

            // Wide rectangular marker body
            var body = Path()
            body.addRoundedRect(in: CGRect(x: -4.0, y: -18.5, width: 7.0, height: 11.5), cornerSize: CGSize(width: 1.0, height: 1.0))
            layer.fill(body, with: .color(face))
            layer.stroke(body, with: .color(stroke), style: round)

            // Dark stepped collar
            let collar = Path(CGRect(x: -2.8, y: -7.0, width: 5.0, height: 2.8))
            layer.fill(collar, with: .color(stroke))
            layer.stroke(collar, with: .color(stroke), style: round)

            // Wide angled chisel tip
            var tip = Path()
            tip.move(to: CGPoint(x: -2.0, y: -4.2))
            tip.addLine(to: CGPoint(x: 1.8, y: -4.2))
            tip.addLine(to: CGPoint(x: 1.4, y: 0.4))
            tip.addLine(to: CGPoint(x: -2.0, y: -1.2))
            tip.closeSubpath()
            layer.fill(tip, with: .color(accent))
            layer.stroke(tip, with: .color(stroke), style: round)
        }
    }

    private func drawEraser(
        ctx: inout GraphicsContext,
        stroke: Color,
        face: Color,
        shadow: Color,
        accent: Color,
        round: StrokeStyle
    ) {
        ctx.drawLayer { layer in
            layer.translateBy(x: 11.8, y: 12.2)
            layer.rotate(by: .degrees(-28))

            // Hard 2.5D shadow block
            var blockShadow = Path()
            blockShadow.addRoundedRect(in: CGRect(x: -6.4, y: -3.0, width: 15.6, height: 9.4), cornerSize: CGSize(width: 2.0, height: 2.0))
            layer.fill(blockShadow, with: .color(shadow))

            // Big chunky block eraser
            let topRect = CGRect(x: -8.0, y: -4.8, width: 15.6, height: 9.4)
            var topPath = Path()
            topPath.addRoundedRect(in: topRect, cornerSize: CGSize(width: 2.0, height: 2.0))
            layer.fill(topPath, with: .color(face))

            var sleeve = Path()
            sleeve.addRoundedRect(in: CGRect(x: -1.0, y: -4.8, width: 8.6, height: 9.4), cornerSize: CGSize(width: 1.6, height: 1.6))
            layer.fill(sleeve, with: .color(accent))

            var divider = Path()
            divider.move(to: CGPoint(x: -1.0, y: -4.8))
            divider.addLine(to: CGPoint(x: -1.0, y: 4.6))
            layer.stroke(divider, with: .color(stroke), style: round)
            layer.stroke(topPath, with: .color(stroke), style: round)
        }
    }

    private func drawLasso(
        ctx: inout GraphicsContext,
        stroke: Color,
        face: Color,
        shadow: Color,
        accent: Color,
        round: StrokeStyle
    ) {
        var loop = Path()
        loop.move(to: CGPoint(x: 5.0, y: 10.2))
        loop.addCurve(to: CGPoint(x: 16.5, y: 7.2), control1: CGPoint(x: 3.2, y: 4.5), control2: CGPoint(x: 13.0, y: 3.4))
        loop.addCurve(to: CGPoint(x: 12.6, y: 17.6), control1: CGPoint(x: 19.6, y: 10.8), control2: CGPoint(x: 17.8, y: 17.0))
        loop.addCurve(to: CGPoint(x: 5.0, y: 10.2), control1: CGPoint(x: 7.8, y: 18.2), control2: CGPoint(x: 6.4, y: 14.8))
        ctx.stroke(loop, with: .color(stroke), style: StrokeStyle(lineWidth: 1.7, lineCap: .round, dash: [2.6, 2.8]))

        var cursorShadow = Path()
        cursorShadow.move(to: CGPoint(x: 14.4, y: 13.8))
        cursorShadow.addLine(to: CGPoint(x: 20.6, y: 16.8))
        cursorShadow.addLine(to: CGPoint(x: 17.5, y: 18.0))
        cursorShadow.addLine(to: CGPoint(x: 16.2, y: 21.0))
        cursorShadow.closeSubpath()
        ctx.fill(cursorShadow, with: .color(shadow))

        var cursor = Path()
        cursor.move(to: CGPoint(x: 13.2, y: 12.6))
        cursor.addLine(to: CGPoint(x: 19.4, y: 15.6))
        cursor.addLine(to: CGPoint(x: 16.3, y: 16.8))
        cursor.addLine(to: CGPoint(x: 15.0, y: 19.8))
        cursor.closeSubpath()
        ctx.fill(cursor, with: .color(face))
        ctx.stroke(cursor, with: .color(stroke), style: round)

        ctx.fill(Path(ellipseIn: CGRect(x: 4.1, y: 9.2, width: 2.3, height: 2.3)), with: .color(accent))
    }

    private func drawLine(
        ctx: inout GraphicsContext,
        stroke: Color,
        face: Color,
        shadow: Color,
        accent: Color,
        round: StrokeStyle,
        thin: StrokeStyle
    ) {
        var drop = Path()
        drop.move(to: CGPoint(x: 6.6, y: 19.2))
        drop.addLine(to: CGPoint(x: 19.2, y: 6.6))
        ctx.stroke(drop, with: .color(shadow.opacity(0.35)), style: round)

        var line = Path()
        line.move(to: CGPoint(x: 5.4, y: 18.0))
        line.addLine(to: CGPoint(x: 18.0, y: 5.4))
        ctx.stroke(line, with: .color(stroke), style: StrokeStyle(lineWidth: 2.0, lineCap: .round))

        for pt in [CGPoint(x: 5.4, y: 18.0), CGPoint(x: 18.0, y: 5.4)] {
            let dot = Path(ellipseIn: CGRect(x: pt.x - 2.2, y: pt.y - 2.2, width: 4.4, height: 4.4))
            ctx.fill(dot, with: .color(accent))
            ctx.stroke(dot, with: .color(stroke), style: thin)
        }
    }

    private func drawArrow(
        ctx: inout GraphicsContext,
        stroke: Color,
        shadow: Color,
        accent: Color,
        round: StrokeStyle
    ) {
        var drop = Path()
        drop.move(to: CGPoint(x: 6.4, y: 19.4))
        drop.addLine(to: CGPoint(x: 19.4, y: 6.4))
        drop.move(to: CGPoint(x: 12.6, y: 6.4))
        drop.addLine(to: CGPoint(x: 19.4, y: 6.4))
        drop.addLine(to: CGPoint(x: 19.4, y: 13.2))
        ctx.stroke(drop, with: .color(shadow.opacity(0.35)), style: round)

        var shaft = Path()
        shaft.move(to: CGPoint(x: 5.2, y: 18.2))
        shaft.addLine(to: CGPoint(x: 18.2, y: 5.2))
        ctx.stroke(shaft, with: .color(stroke), style: StrokeStyle(lineWidth: 2.0, lineCap: .round))

        var head = Path()
        head.move(to: CGPoint(x: 11.4, y: 5.2))
        head.addLine(to: CGPoint(x: 18.2, y: 5.2))
        head.addLine(to: CGPoint(x: 18.2, y: 12.0))
        ctx.stroke(head, with: .color(accent), style: StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round))
    }

    private func drawRect(
        ctx: inout GraphicsContext,
        stroke: Color,
        face: Color,
        shadow: Color,
        round: StrokeStyle
    ) {
        var back = Path()
        back.addRoundedRect(in: CGRect(x: 5.6, y: 6.8, width: 14.6, height: 12.6), cornerSize: CGSize(width: 2.2, height: 2.2))
        ctx.fill(back, with: .color(shadow))

        var front = Path()
        front.addRoundedRect(in: CGRect(x: 4.0, y: 5.2, width: 14.6, height: 12.6), cornerSize: CGSize(width: 2.2, height: 2.2))
        ctx.fill(front, with: .color(face))
        ctx.stroke(front, with: .color(stroke), style: round)
    }

    private func drawEllipse(
        ctx: inout GraphicsContext,
        stroke: Color,
        face: Color,
        shadow: Color,
        round: StrokeStyle
    ) {
        let back = Path(ellipseIn: CGRect(x: 5.4, y: 5.6, width: 14.8, height: 14.8))
        ctx.fill(back, with: .color(shadow))

        let front = Path(ellipseIn: CGRect(x: 3.8, y: 4.0, width: 14.8, height: 14.8))
        ctx.fill(front, with: .color(face))
        ctx.stroke(front, with: .color(stroke), style: round)
    }

    private func drawText(
        ctx: inout GraphicsContext,
        stroke: Color,
        shadow: Color,
        accent: Color,
        round: StrokeStyle
    ) {
        var drop = Path()
        drop.move(to: CGPoint(x: 6.2, y: 6.6))
        drop.addLine(to: CGPoint(x: 19.2, y: 6.6))
        drop.move(to: CGPoint(x: 12.7, y: 6.6))
        drop.addLine(to: CGPoint(x: 12.7, y: 19.8))
        ctx.stroke(drop, with: .color(shadow.opacity(0.35)), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))

        var main = Path()
        main.move(to: CGPoint(x: 5.0, y: 5.4))
        main.addLine(to: CGPoint(x: 18.0, y: 5.4))
        main.move(to: CGPoint(x: 11.5, y: 5.4))
        main.addLine(to: CGPoint(x: 11.5, y: 18.6))
        ctx.stroke(main, with: .color(stroke), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))

        var serif = Path()
        serif.move(to: CGPoint(x: 8.6, y: 18.8))
        serif.addLine(to: CGPoint(x: 14.4, y: 18.8))
        ctx.stroke(serif, with: .color(accent), style: round)
    }

    private func drawImagePlus(
        ctx: inout GraphicsContext,
        stroke: Color,
        face: Color,
        shadow: Color,
        accent: Color,
        round: StrokeStyle,
        thin: StrokeStyle
    ) {
        var back = Path()
        back.addRoundedRect(in: CGRect(x: 4.8, y: 5.4, width: 15.2, height: 13.6), cornerSize: CGSize(width: 2.0, height: 2.0))
        ctx.fill(back, with: .color(shadow))

        var front = Path()
        front.addRoundedRect(in: CGRect(x: 3.4, y: 4.0, width: 15.2, height: 13.6), cornerSize: CGSize(width: 2.0, height: 2.0))
        ctx.fill(front, with: .color(face))
        ctx.stroke(front, with: .color(stroke), style: round)

        var hill = Path()
        hill.move(to: CGPoint(x: 4.6, y: 15.6))
        hill.addLine(to: CGPoint(x: 8.8, y: 11.2))
        hill.addLine(to: CGPoint(x: 12.2, y: 14.2))
        hill.addLine(to: CGPoint(x: 14.2, y: 12.2))
        hill.addLine(to: CGPoint(x: 17.2, y: 15.6))
        ctx.stroke(hill, with: .color(stroke), style: thin)

        ctx.fill(Path(ellipseIn: CGRect(x: 12.6, y: 6.4, width: 2.6, height: 2.6)), with: .color(accent))

        let badgeBack = Path(ellipseIn: CGRect(x: 15.0, y: 14.4, width: 7.4, height: 7.4))
        ctx.fill(badgeBack, with: .color(shadow))

        let badge = Path(ellipseIn: CGRect(x: 14.2, y: 13.6, width: 7.4, height: 7.4))
        ctx.fill(badge, with: .color(accent))
        ctx.stroke(badge, with: .color(stroke), style: thin)

        var plus = Path()
        plus.move(to: CGPoint(x: 16.2, y: 17.3))
        plus.addLine(to: CGPoint(x: 19.6, y: 17.3))
        plus.move(to: CGPoint(x: 17.9, y: 15.6))
        plus.addLine(to: CGPoint(x: 17.9, y: 19.0))
        ctx.stroke(plus, with: .color(.white), style: thin)
    }

    private func drawPageBase(
        ctx: inout GraphicsContext,
        stroke: Color,
        face: Color,
        shadow: Color,
        fold: Color,
        round: StrokeStyle
    ) {
        var back = Path()
        back.move(to: CGPoint(x: 6.2, y: 4.4))
        back.addLine(to: CGPoint(x: 15.2, y: 4.4))
        back.addLine(to: CGPoint(x: 19.4, y: 8.6))
        back.addLine(to: CGPoint(x: 19.4, y: 21.2))
        back.addLine(to: CGPoint(x: 6.2, y: 21.2))
        back.closeSubpath()
        ctx.fill(back, with: .color(shadow))

        var front = Path()
        front.move(to: CGPoint(x: 4.8, y: 3.0))
        front.addLine(to: CGPoint(x: 13.8, y: 3.0))
        front.addLine(to: CGPoint(x: 18.0, y: 7.2))
        front.addLine(to: CGPoint(x: 18.0, y: 19.8))
        front.addLine(to: CGPoint(x: 4.8, y: 19.8))
        front.closeSubpath()
        ctx.fill(front, with: .color(face))
        ctx.stroke(front, with: .color(stroke), style: round)

        var corner = Path()
        corner.move(to: CGPoint(x: 13.8, y: 3.0))
        corner.addLine(to: CGPoint(x: 13.8, y: 7.2))
        corner.addLine(to: CGPoint(x: 18.0, y: 7.2))
        corner.closeSubpath()
        ctx.fill(corner, with: .color(fold))
        ctx.stroke(corner, with: .color(stroke), style: round)
    }

    private func drawSVGNote(
        ctx: inout GraphicsContext,
        stroke: Color,
        face: Color,
        shadow: Color,
        accent: Color,
        fold: Color,
        round: StrokeStyle,
        thin: StrokeStyle
    ) {
        drawPageBase(ctx: &ctx, stroke: stroke, face: face, shadow: shadow, fold: fold, round: round)

        var miniS = Path()
        miniS.move(to: CGPoint(x: 10.6, y: 9.2))
        miniS.addCurve(to: CGPoint(x: 9.4, y: 11.4), control1: CGPoint(x: 8.4, y: 8.6), control2: CGPoint(x: 7.8, y: 10.6))
        miniS.addCurve(to: CGPoint(x: 8.6, y: 13.8), control1: CGPoint(x: 11.2, y: 12.2), control2: CGPoint(x: 10.8, y: 14.0))
        ctx.stroke(miniS, with: .color(stroke), style: round)

        var wave = Path()
        wave.move(to: CGPoint(x: 7.8, y: 16.4))
        wave.addQuadCurve(to: CGPoint(x: 11.2, y: 16.4), control: CGPoint(x: 9.5, y: 15.0))
        wave.addQuadCurve(to: CGPoint(x: 14.6, y: 16.4), control: CGPoint(x: 12.9, y: 17.8))
        ctx.stroke(wave, with: .color(accent), style: thin)
    }

    private func drawPDFFile(
        ctx: inout GraphicsContext,
        stroke: Color,
        face: Color,
        shadow: Color,
        accent: Color,
        fold: Color,
        round: StrokeStyle,
        thin: StrokeStyle
    ) {
        drawPageBase(ctx: &ctx, stroke: stroke, face: face, shadow: shadow, fold: fold, round: round)

        var pill = Path()
        pill.addRoundedRect(in: CGRect(x: 7.2, y: 9.2, width: 7.2, height: 3.0), cornerSize: CGSize(width: 1.0, height: 1.0))
        ctx.fill(pill, with: .color(accent))

        var lines = Path()
        lines.move(to: CGPoint(x: 7.4, y: 14.4))
        lines.addLine(to: CGPoint(x: 15.0, y: 14.4))
        lines.move(to: CGPoint(x: 7.4, y: 16.8))
        lines.addLine(to: CGPoint(x: 12.6, y: 16.8))
        ctx.stroke(lines, with: .color(stroke), style: thin)
    }

    private func drawFolder(
        ctx: inout GraphicsContext,
        open: Bool,
        stroke: Color,
        face: Color,
        shadow: Color,
        accent: Color,
        round: StrokeStyle
    ) {
        var back = Path()
        back.move(to: CGPoint(x: 4.4, y: 6.4))
        back.addLine(to: CGPoint(x: 10.2, y: 6.4))
        back.addLine(to: CGPoint(x: 12.0, y: 8.6))
        back.addLine(to: CGPoint(x: 20.6, y: 8.6))
        back.addLine(to: CGPoint(x: 20.6, y: 19.8))
        back.addLine(to: CGPoint(x: 4.4, y: 19.8))
        back.closeSubpath()
        ctx.fill(back, with: .color(shadow))

        var folder = Path()
        folder.move(to: CGPoint(x: 3.0, y: 5.0))
        folder.addLine(to: CGPoint(x: 8.8, y: 5.0))
        folder.addLine(to: CGPoint(x: 10.6, y: 7.2))
        folder.addLine(to: CGPoint(x: 19.2, y: 7.2))
        folder.addLine(to: CGPoint(x: 19.2, y: 18.4))
        folder.addLine(to: CGPoint(x: 3.0, y: 18.4))
        folder.closeSubpath()
        ctx.fill(folder, with: .color(face))
        ctx.stroke(folder, with: .color(stroke), style: round)

        if open {
            var flap = Path()
            flap.move(to: CGPoint(x: 3.0, y: 18.4))
            flap.addLine(to: CGPoint(x: 5.4, y: 11.2))
            flap.addLine(to: CGPoint(x: 21.0, y: 11.2))
            flap.addLine(to: CGPoint(x: 19.2, y: 18.4))
            flap.closeSubpath()
            ctx.fill(flap, with: .color(face))
            ctx.stroke(flap, with: .color(stroke), style: round)
        } else {
            var bar = Path()
            bar.move(to: CGPoint(x: 6.2, y: 10.4))
            bar.addLine(to: CGPoint(x: 16.0, y: 10.4))
            ctx.stroke(bar, with: .color(accent), style: round)
        }
    }

    private func drawNewNote(
        ctx: inout GraphicsContext,
        stroke: Color,
        face: Color,
        shadow: Color,
        accent: Color,
        round: StrokeStyle,
        thin: StrokeStyle
    ) {
        let back = Path(CGRect(x: 6.0, y: 4.4, width: 11.4, height: 15.6))
        ctx.fill(back, with: .color(shadow))

        let sheet = Path(CGRect(x: 4.6, y: 3.0, width: 11.4, height: 15.6))
        ctx.fill(sheet, with: .color(face))
        ctx.stroke(sheet, with: .color(stroke), style: round)

        let badgeBack = Path(ellipseIn: CGRect(x: 13.4, y: 13.4, width: 8.2, height: 8.2))
        ctx.fill(badgeBack, with: .color(shadow))

        let badge = Path(ellipseIn: CGRect(x: 12.6, y: 12.6, width: 8.2, height: 8.2))
        ctx.fill(badge, with: .color(accent))
        ctx.stroke(badge, with: .color(stroke), style: thin)

        var plus = Path()
        plus.move(to: CGPoint(x: 14.8, y: 16.7))
        plus.addLine(to: CGPoint(x: 18.6, y: 16.7))
        plus.move(to: CGPoint(x: 16.7, y: 14.8))
        plus.addLine(to: CGPoint(x: 16.7, y: 18.6))
        ctx.stroke(plus, with: .color(.white), style: thin)
    }

    private func drawBrandMark(
        ctx: inout GraphicsContext,
        stroke: Color,
        accent: Color,
        round: StrokeStyle
    ) {
        var s = Path()
        s.move(to: CGPoint(x: 9.8, y: 6.8))
        s.addCurve(to: CGPoint(x: 7.4, y: 10.0), control1: CGPoint(x: 7.0, y: 5.4), control2: CGPoint(x: 4.6, y: 8.2))
        s.addCurve(to: CGPoint(x: 4.6, y: 14.0), control1: CGPoint(x: 10.0, y: 11.4), control2: CGPoint(x: 9.2, y: 15.0))
        ctx.stroke(s, with: .color(stroke), style: StrokeStyle(lineWidth: 2.0, lineCap: .round))

        var tail = Path()
        tail.move(to: CGPoint(x: 10.8, y: 13.4))
        tail.addCurve(to: CGPoint(x: 14.4, y: 11.4), control1: CGPoint(x: 12.0, y: 11.6), control2: CGPoint(x: 13.2, y: 14.2))
        tail.addCurve(to: CGPoint(x: 18.8, y: 11.4), control1: CGPoint(x: 15.6, y: 14.4), control2: CGPoint(x: 17.8, y: 13.6))
        ctx.stroke(tail, with: .color(stroke), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))

        ctx.fill(Path(ellipseIn: CGRect(x: 18.6, y: 14.8, width: 2.4, height: 2.4)), with: .color(stroke))

        var wave = Path()
        wave.move(to: CGPoint(x: 6.4, y: 18.4))
        wave.addQuadCurve(to: CGPoint(x: 10.4, y: 18.4), control: CGPoint(x: 8.4, y: 16.8))
        wave.addQuadCurve(to: CGPoint(x: 14.4, y: 18.4), control: CGPoint(x: 12.4, y: 20.0))
        ctx.stroke(wave, with: .color(accent), style: round)
    }
}
