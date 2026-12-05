import SwiftUI
import UIKit

struct InkCanvasRepresentable: UIViewRepresentable {
    var elements: [CanvasElement]
    var elementsVersion: Int
    @Binding var camera: CameraState
    var bgColor: PaperBg
    var guide: GuideType
    var tool: ToolType
    var colorHex: String
    var strokeSize: CGFloat
    var pencilOnly: Bool
    var isReadMode: Bool
    @Binding var selectedIDs: Set<String>
    var onCommitElements: ([CanvasElement]) -> Void
    var onPencilDoubleTap: () -> Void

    func makeUIView(context: Context) -> InkCanvasUIView {
        let view = InkCanvasUIView()
        view.coordinator = context.coordinator
        return view
    }

    func updateUIView(_ uiView: InkCanvasUIView, context: Context) {
        context.coordinator.parent = self
        uiView.syncFromSwiftUI(
            elements: elements,
            elementsVersion: elementsVersion,
            camera: camera,
            bgColor: bgColor,
            guide: guide,
            tool: tool,
            colorHex: colorHex,
            strokeSize: strokeSize,
            pencilOnly: pencilOnly,
            isReadMode: isReadMode,
            selectedIDs: selectedIDs
        )
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    final class Coordinator {
        var parent: InkCanvasRepresentable

        init(parent: InkCanvasRepresentable) {
            self.parent = parent
        }
    }
}

private final class CallbackDrawView: UIView {
    var onDraw: ((CGContext, CGRect) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isOpaque = false
        backgroundColor = .clear
        contentMode = .redraw
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        onDraw?(ctx, bounds)
    }
}

final class InkCanvasUIView: UIView, UIPencilInteractionDelegate, UITextViewDelegate {
    weak var coordinator: InkCanvasRepresentable.Coordinator?

    private var elements: [CanvasElement] = []
    private var elementsVersion: Int = -1
    private var camera = CameraState()
    private var bgColor: PaperBg = .warm
    private var guide: GuideType = .dots
    private var tool: ToolType = .pen
    private var colorHex: String = "#1E293B"
    private var strokeSize: CGFloat = 4.5
    private var pencilOnly: Bool = true
    private var isReadMode: Bool = false
    private var selectedIDs: Set<String> = []

    private enum Mode {
        case idle
        case pan(lastScreen: CGPoint)
        case pinch(lastMid: CGPoint, lastDist: CGFloat)
        case drawStroke(touch: UITouch, startedAt: TimeInterval, draft: StrokeElement, lastRaw: CGPoint)
        case drawShape(touch: UITouch, startedAt: TimeInterval, draft: ShapeElement)
        case erase(touch: UITouch, lastWorld: CGPoint, working: [CanvasElement], changed: Bool)
        case lassoDraw(touch: UITouch, points: [CGPoint])
        case selectionMove(touch: UITouch, startWorld: CGPoint, baseElements: [CanvasElement], working: [CanvasElement])
        case selectionScale(touch: UITouch, origin: CGPoint, startSize: CGSize, corner: Corner, baseElements: [CanvasElement], working: [CanvasElement])
    }

    private enum Corner {
        case nw, ne, se, sw
    }

    private var mode: Mode = .idle
    private var activeTouches: [UITouch: CGPoint] = [:]
    private var draftElement: CanvasElement?
    private var workingElements: [CanvasElement]?
    private var lassoPoints: [CGPoint] = []
    private var eraserCursor: CGPoint?
    private var pathCache: [String: (key: String, path: CGPath)] = [:]
    private var imageCache: [String: UIImage] = [:]
    private var imageLayers: [String: CALayer] = [:]

    // GPU-composited layer stack (bottom -> top): paper bg -> guidesView -> imageContainerLayer -> inkView -> liveStrokeLayer
    private let guidesView = CallbackDrawView()
    private let imageContainerLayer = CALayer()
    private let inkView = CallbackDrawView()
    private let liveStrokeLayer = CAShapeLayer()

    // Inline text editor
    private var textView: UITextView?
    private var editingTextID: String?
    private var editingTextWorldOrigin: CGPoint = .zero
    private var editingTextFontSize: CGFloat = 20
    private var editingTextColorHex: String = "#1E293B"

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        isMultipleTouchEnabled = true
        isOpaque = true
        backgroundColor = bgColor.uiColor

        guidesView.onDraw = { [weak self] ctx, _ in
            self?.drawGuidesLayer(ctx)
        }
        addSubview(guidesView)

        imageContainerLayer.anchorPoint = .zero
        imageContainerLayer.position = .zero
        layer.addSublayer(imageContainerLayer)

        inkView.onDraw = { [weak self] ctx, _ in
            self?.drawInkLayer(ctx)
        }
        addSubview(inkView)

        liveStrokeLayer.anchorPoint = .zero
        liveStrokeLayer.position = .zero
        liveStrokeLayer.lineCap = .round
        liveStrokeLayer.lineJoin = .round
        liveStrokeLayer.fillColor = nil
        layer.addSublayer(liveStrokeLayer)

        applyCameraTransformToGPULayers()

        let pencilInteraction = UIPencilInteraction()
        pencilInteraction.delegate = self
        addInteraction(pencilInteraction)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guidesView.frame = bounds
        inkView.frame = bounds
        guidesView.setNeedsDisplay()
        inkView.setNeedsDisplay()
    }

    func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
        guard !isReadMode else { return }
        coordinator?.parent.onPencilDoubleTap()
    }

    func syncFromSwiftUI(
        elements: [CanvasElement],
        elementsVersion: Int,
        camera: CameraState,
        bgColor: PaperBg,
        guide: GuideType,
        tool: ToolType,
        colorHex: String,
        strokeSize: CGFloat,
        pencilOnly: Bool,
        isReadMode: Bool,
        selectedIDs: Set<String>
    ) {
        let elementsChanged = self.elementsVersion != elementsVersion
        let bgChanged = self.bgColor != bgColor
        let guideChanged = self.guide != guide
        let selectionChanged = self.selectedIDs != selectedIDs
        var cameraChanged = false

        self.elements = elements
        self.elementsVersion = elementsVersion

        switch mode {
        case .pan, .pinch:
            break
        default:
            if self.camera != camera {
                self.camera = camera
                cameraChanged = true
            }
        }

        self.bgColor = bgColor
        self.guide = guide
        self.tool = tool
        self.colorHex = colorHex
        self.strokeSize = strokeSize
        self.pencilOnly = pencilOnly
        self.isReadMode = isReadMode
        self.selectedIDs = selectedIDs

        if bgChanged {
            backgroundColor = bgColor.uiColor
        }
        if cameraChanged {
            applyCameraTransformToGPULayers()
        }
        if bgChanged || guideChanged || cameraChanged {
            guidesView.setNeedsDisplay()
        }
        if elementsChanged {
            let validIDs = Set(elements.map { $0.id })
            pathCache = pathCache.filter { validIDs.contains($0.key) }
            imageCache = imageCache.filter { validIDs.contains($0.key) }
            syncImageLayers(from: elements)
        }
        if elementsChanged || selectionChanged || cameraChanged || bgChanged {
            inkView.setNeedsDisplay()
        }
    }

    // MARK: - Coordinate Helpers

    private func screenToWorld(_ pt: CGPoint) -> CGPoint {
        CGPoint(
            x: (pt.x - camera.offset.x) / camera.zoom,
            y: (pt.y - camera.offset.y) / camera.zoom
        )
    }

    private func clampZoom(_ z: CGFloat) -> CGFloat {
        min(4.0, max(0.1, z))
    }

    private func applyCameraTransformToGPULayers() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let t = CGAffineTransform(translationX: camera.offset.x, y: camera.offset.y)
            .scaledBy(x: camera.zoom, y: camera.zoom)
        imageContainerLayer.setAffineTransform(t)
        liveStrokeLayer.setAffineTransform(t)
        CATransaction.commit()
    }

    private func syncImageLayers(from list: [CanvasElement]) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        var seen = Set<String>()
        for el in list {
            guard case .image(let img) = el else { continue }
            seen.insert(img.id)

            if let existing = imageLayers[img.id] {
                if existing.frame != img.frame {
                    existing.frame = img.frame
                }
            } else {
                let uiImage: UIImage?
                if let cached = imageCache[img.id] {
                    uiImage = cached
                } else if let decoded = ImageProcessor.decode(base64: img.base64Data) {
                    imageCache[img.id] = decoded
                    uiImage = decoded
                } else {
                    uiImage = nil
                }

                let layer = CALayer()
                layer.frame = img.frame
                layer.contents = uiImage?.cgImage
                layer.contentsGravity = .resize
                layer.minificationFilter = .trilinear
                imageContainerLayer.addSublayer(layer)
                imageLayers[img.id] = layer
            }
        }

        for (id, layer) in imageLayers where !seen.contains(id) {
            layer.removeFromSuperlayer()
            imageLayers.removeValue(forKey: id)
        }

        CATransaction.commit()
    }

    private func updateLiveStrokeLayer() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        guard let draftElement else {
            liveStrokeLayer.path = nil
            CATransaction.commit()
            return
        }

        switch draftElement {
        case .stroke(let s):
            liveStrokeLayer.path = Geometry.buildSmoothCGPath(points: s.points)
            liveStrokeLayer.strokeColor = UIColor(hex: s.colorHex).cgColor
            liveStrokeLayer.lineWidth = s.width
            liveStrokeLayer.opacity = Float(s.opacity)
            liveStrokeLayer.fillColor = nil

        case .shape(let sh):
            let path = CGMutablePath()
            switch sh.shape {
            case .line:
                path.move(to: sh.start)
                path.addLine(to: sh.end)
            case .arrow:
                path.move(to: sh.start)
                path.addLine(to: sh.end)
                let (headPath, _) = Geometry.buildArrowHeadPath(from: sh.start, to: sh.end, strokeWidth: sh.strokeWidth)
                path.addPath(headPath)
            case .rect:
                let rect = CGRect(
                    x: min(sh.start.x, sh.end.x),
                    y: min(sh.start.y, sh.end.y),
                    width: abs(sh.end.x - sh.start.x),
                    height: abs(sh.end.y - sh.start.y)
                )
                path.addPath(UIBezierPath(roundedRect: rect, cornerRadius: 6).cgPath)
            case .ellipse:
                let rect = CGRect(
                    x: min(sh.start.x, sh.end.x),
                    y: min(sh.start.y, sh.end.y),
                    width: max(1, abs(sh.end.x - sh.start.x)),
                    height: max(1, abs(sh.end.y - sh.start.y))
                )
                path.addEllipse(in: rect)
            }
            liveStrokeLayer.path = path
            liveStrokeLayer.strokeColor = UIColor(hex: sh.colorHex).cgColor
            liveStrokeLayer.lineWidth = sh.strokeWidth
            liveStrokeLayer.opacity = 1.0
            liveStrokeLayer.fillColor = nil

        case .text, .image:
            liveStrokeLayer.path = nil
        }

        CATransaction.commit()
    }

    private func pushCameraToSwiftUI() {
        coordinator?.parent.camera = camera
    }

    // MARK: - Inline Text Editor

    private func beginTextEditing(id: String?, origin: CGPoint, initialText: String, fontSize: CGFloat, colorHex: String) {
        commitTextEditorIfActive()

        let tv = UITextView()
        let screenOrigin = CGPoint(
            x: origin.x * camera.zoom + camera.offset.x,
            y: origin.y * camera.zoom + camera.offset.y
        )
        let scaledSize = max(12, fontSize * camera.zoom)
        tv.frame = CGRect(x: screenOrigin.x, y: screenOrigin.y, width: 280, height: max(56, scaledSize * 2.2))
        tv.font = UIFont.systemFont(ofSize: scaledSize, weight: .regular)
        tv.textColor = UIColor(hex: colorHex)
        tv.backgroundColor = bgColor.isDark
            ? UIColor(white: 0.12, alpha: 0.85)
            : UIColor(white: 1.0, alpha: 0.90)
        tv.layer.cornerRadius = 8
        tv.layer.borderWidth = 1.5
        tv.layer.borderColor = UIColor.systemBlue.cgColor
        tv.textContainerInset = UIEdgeInsets(top: 6, left: 6, bottom: 6, right: 6)
        tv.text = initialText
        tv.delegate = self
        tv.returnKeyType = .default

        let toolbar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
        let flex = UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil)
        let done = UIBarButtonItem(barButtonSystemItem: .done, target: self, action: #selector(handleTextDoneTap))
        toolbar.items = [flex, done]
        tv.inputAccessoryView = toolbar

        addSubview(tv)
        tv.becomeFirstResponder()

        self.textView = tv
        self.editingTextID = id
        self.editingTextWorldOrigin = origin
        self.editingTextFontSize = fontSize
        self.editingTextColorHex = colorHex
        inkView.setNeedsDisplay()
    }

    @objc private func handleTextDoneTap() {
        commitTextEditorIfActive()
    }

    func textViewDidChange(_ textView: UITextView) {
        let fitting = textView.sizeThatFits(CGSize(width: 420, height: CGFloat.greatestFiniteMagnitude))
        var frame = textView.frame
        frame.size.width = max(220, min(420, fitting.width + 20))
        frame.size.height = max(56, fitting.height + 12)
        textView.frame = frame
    }

    func textViewDidEndEditing(_ textView: UITextView) {
        commitTextEditorIfActive()
    }

    private func commitTextEditorIfActive() {
        guard let tv = textView else { return }
        textView = nil
        let editingID = editingTextID
        editingTextID = nil

        let trimmed = tv.text.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
        tv.removeFromSuperview()

        var next = elements
        if trimmed.isEmpty {
            if let editingID {
                next.removeAll { $0.id == editingID }
                coordinator?.parent.onCommitElements(next)
            }
        } else if let editingID {
            next = next.map { el in
                guard el.id == editingID, case .text(var t) = el else { return el }
                t.text = trimmed
                t.origin = editingTextWorldOrigin
                t.fontSize = editingTextFontSize
                t.colorHex = editingTextColorHex
                t.bounds = Geometry.computeTextBounds(t)
                return .text(t)
            }
            coordinator?.parent.onCommitElements(next)
        } else {
            var newText = TextElement(
                id: UUID().uuidString,
                text: trimmed,
                origin: editingTextWorldOrigin,
                fontSize: editingTextFontSize,
                colorHex: editingTextColorHex,
                bounds: .zero
            )
            newText.bounds = Geometry.computeTextBounds(newText)
            next.append(.text(newText))
            coordinator?.parent.onCommitElements(next)
        }
        inkView.setNeedsDisplay()
    }

    // MARK: - Touch Handling (240Hz Coalesced Apple Pencil + 2-Finger Pinch/Pan)

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if textView != nil {
            commitTextEditorIfActive()
            return
        }

        for t in touches {
            activeTouches[t] = t.location(in: self)
        }

        let fingerTouches = activeTouches.keys.filter { $0.type == .direct }
        if fingerTouches.count >= 2 {
            // Cancel accidental stray 1-finger stroke start (<140ms) when pinching
            switch mode {
            case .drawStroke(_, let startedAt, _, _), .drawShape(_, let startedAt, _):
                if CACurrentMediaTime() - startedAt < 0.14 {
                    draftElement = nil
                    updateLiveStrokeLayer()
                }
            default:
                break
            }
            if workingElements != nil {
                workingElements = nil
                syncImageLayers(from: elements)
            }
            lassoPoints = []
            eraserCursor = nil

            let t1 = fingerTouches[0]
            let t2 = fingerTouches[1]
            let p1 = t1.location(in: self)
            let p2 = t2.location(in: self)
            let mid = Geometry.midPoint(p1, p2)
            let dist = max(10, hypot(p2.x - p1.x, p2.y - p1.y))
            mode = .pinch(lastMid: mid, lastDist: dist)
            inkView.setNeedsDisplay()
            return
        }

        guard let primary = touches.first else { return }

        // Read Mode or native palm rejection: pan/zoom only
        if isReadMode || (pencilOnly && primary.type != .pencil) {
            mode = .pan(lastScreen: primary.location(in: self))
            return
        }

        let screenPt = primary.location(in: self)
        let worldPt = screenToWorld(screenPt)

        if tool == .text {
            if let hit = elements.reversed().first(where: { el in
                if case .text = el {
                    return Geometry.hitTestSegment(element: el, a: worldPt, b: worldPt, radius: 12 / camera.zoom)
                }
                return false
            }), case .text(let t) = hit {
                beginTextEditing(id: t.id, origin: t.origin, initialText: t.text, fontSize: t.fontSize, colorHex: t.colorHex)
            } else {
                beginTextEditing(id: nil, origin: worldPt, initialText: "", fontSize: max(18, round(strokeSize * 4.2)), colorHex: colorHex)
            }
            return
        }

        if tool == .lasso {
            if !selectedIDs.isEmpty {
                let selectedEls = elements.filter { selectedIDs.contains($0.id) }
                if let b = Geometry.mergeBounds(selectedEls) {
                    if let corner = hitTestCorner(worldPt, bounds: b) {
                        let pad = 8 / camera.zoom
                        let box = b.insetBy(dx: -pad, dy: -pad)
                        let origin = CGPoint(
                            x: (corner == .nw || corner == .sw) ? box.maxX : box.minX,
                            y: (corner == .nw || corner == .ne) ? box.maxY : box.minY
                        )
                        workingElements = elements
                        mode = .selectionScale(
                            touch: primary,
                            origin: origin,
                            startSize: CGSize(width: max(10, box.width), height: max(10, box.height)),
                            corner: corner,
                            baseElements: elements,
                            working: elements
                        )
                        return
                    }

                    let pad = 8 / camera.zoom
                    if b.insetBy(dx: -pad, dy: -pad).contains(worldPt) {
                        workingElements = elements
                        mode = .selectionMove(
                            touch: primary,
                            startWorld: worldPt,
                            baseElements: elements,
                            working: elements
                        )
                        return
                    }
                }
            }

            selectedIDs = []
            coordinator?.parent.selectedIDs = []
            lassoPoints = [worldPt]
            mode = .lassoDraw(touch: primary, points: [worldPt])
            inkView.setNeedsDisplay()
            return
        }

        if !selectedIDs.isEmpty {
            selectedIDs = []
            coordinator?.parent.selectedIDs = []
        }

        if tool == .eraser {
            let radius = max(10, strokeSize * 3) / camera.zoom
            eraserCursor = worldPt
            let filtered = elements.filter { el in
                if case .image = el { return true }
                return !Geometry.hitTestSegment(element: el, a: worldPt, b: worldPt, radius: radius)
            }
            let changed = filtered.count != elements.count
            workingElements = filtered
            mode = .erase(touch: primary, lastWorld: worldPt, working: filtered, changed: changed)
            inkView.setNeedsDisplay()
            return
        }

        if tool == .pen || tool == .highlighter {
            let isHL = (tool == .highlighter)
            let width = isHL ? strokeSize * 4.5 : strokeSize
            let opacity: CGFloat = isHL ? 0.36 : 1.0
            var draft = StrokeElement(
                id: UUID().uuidString,
                isHighlighter: isHL,
                colorHex: colorHex,
                width: width,
                opacity: opacity,
                points: [worldPt],
                rawPathD: nil,
                bounds: CGRect(origin: worldPt, size: .zero)
            )
            draft.bounds = Geometry.computeStrokeBounds(draft)
            draftElement = .stroke(draft)
            mode = .drawStroke(touch: primary, startedAt: CACurrentMediaTime(), draft: draft, lastRaw: worldPt)
            updateLiveStrokeLayer()
            return
        }

        if let shapeKind = tool.shapeKind {
            var draft = ShapeElement(
                id: UUID().uuidString,
                shape: shapeKind,
                colorHex: colorHex,
                strokeWidth: max(2, strokeSize * 0.75),
                fillHex: "none",
                start: worldPt,
                end: worldPt,
                bounds: CGRect(origin: worldPt, size: .zero)
            )
            draft.bounds = Geometry.computeShapeBounds(draft)
            draftElement = .shape(draft)
            mode = .drawShape(touch: primary, startedAt: CACurrentMediaTime(), draft: draft)
            updateLiveStrokeLayer()
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            activeTouches[t] = t.location(in: self)
        }

        switch mode {
        case .pinch(let lastMid, let lastDist):
            let fingerTouches = activeTouches.keys.filter { $0.type == .direct }
            guard fingerTouches.count >= 2 else { return }
            let p1 = fingerTouches[0].location(in: self)
            let p2 = fingerTouches[1].location(in: self)
            let mid = Geometry.midPoint(p1, p2)
            let dist = max(10, hypot(p2.x - p1.x, p2.y - p1.y))

            let scaleFactor = dist / lastDist
            let nextZoom = clampZoom(camera.zoom * scaleFactor)
            let worldAtMid = CGPoint(
                x: (mid.x - camera.offset.x) / camera.zoom,
                y: (mid.y - camera.offset.y) / camera.zoom
            )
            let dx = mid.x - lastMid.x
            let dy = mid.y - lastMid.y

            camera = CameraState(
                offset: CGPoint(
                    x: mid.x - worldAtMid.x * nextZoom + dx,
                    y: mid.y - worldAtMid.y * nextZoom + dy
                ),
                zoom: nextZoom
            )
            mode = .pinch(lastMid: mid, lastDist: dist)
            applyCameraTransformToGPULayers()
            guidesView.setNeedsDisplay()
            inkView.setNeedsDisplay()

        case .pan(let lastScreen):
            guard let t = touches.first else { return }
            let cur = t.location(in: self)
            camera.offset.x += cur.x - lastScreen.x
            camera.offset.y += cur.y - lastScreen.y
            mode = .pan(lastScreen: cur)
            applyCameraTransformToGPULayers()
            guidesView.setNeedsDisplay()
            inkView.setNeedsDisplay()

        case .drawStroke(let targetTouch, let startedAt, var draft, var lastRaw):
            guard touches.contains(targetTouch) else { return }
            let coalesced = event?.coalescedTouches(for: targetTouch) ?? [targetTouch]
            let minDist = 1.5 / camera.zoom
            let smoothFactor: CGFloat = 0.55

            for ct in coalesced {
                let raw = screenToWorld(ct.location(in: self))
                // EMA streamline smoothing so 240Hz Apple Pencil feels silky like finger strokes
                let smoothed = CGPoint(
                    x: lastRaw.x * (1 - smoothFactor) + raw.x * smoothFactor,
                    y: lastRaw.y * (1 - smoothFactor) + raw.y * smoothFactor
                )
                lastRaw = smoothed
                if let prev = draft.points.last {
                    if hypot(smoothed.x - prev.x, smoothed.y - prev.y) >= minDist {
                        draft.points.append(smoothed)
                    }
                } else {
                    draft.points.append(smoothed)
                }
            }
            draft.bounds = Geometry.computeStrokeBounds(draft)
            draftElement = .stroke(draft)
            mode = .drawStroke(touch: targetTouch, startedAt: startedAt, draft: draft, lastRaw: lastRaw)
            updateLiveStrokeLayer()

        case .drawShape(let targetTouch, let startedAt, var draft):
            guard touches.contains(targetTouch) else { return }
            draft.end = screenToWorld(targetTouch.location(in: self))
            draft.bounds = Geometry.computeShapeBounds(draft)
            draftElement = .shape(draft)
            mode = .drawShape(touch: targetTouch, startedAt: startedAt, draft: draft)
            updateLiveStrokeLayer()

        case .erase(let targetTouch, let lastWorld, var working, var changed):
            guard touches.contains(targetTouch) else { return }
            let w = screenToWorld(targetTouch.location(in: self))
            let radius = max(10, strokeSize * 3) / camera.zoom
            eraserCursor = w
            let next = working.filter { el in
                if case .image = el { return true }
                return !Geometry.hitTestSegment(element: el, a: lastWorld, b: w, radius: radius)
            }
            if next.count != working.count {
                working = next
                changed = true
                workingElements = next
            }
            mode = .erase(touch: targetTouch, lastWorld: w, working: working, changed: changed)
            inkView.setNeedsDisplay()

        case .lassoDraw(let targetTouch, var pts):
            guard touches.contains(targetTouch) else { return }
            let w = screenToWorld(targetTouch.location(in: self))
            if let last = pts.last, hypot(w.x - last.x, w.y - last.y) >= 4 / camera.zoom {
                pts.append(w)
                lassoPoints = pts
                mode = .lassoDraw(touch: targetTouch, points: pts)
                inkView.setNeedsDisplay()
            }

        case .selectionMove(let targetTouch, let startWorld, let baseElements, _):
            guard touches.contains(targetTouch) else { return }
            let w = screenToWorld(targetTouch.location(in: self))
            let dx = w.x - startWorld.x
            let dy = w.y - startWorld.y
            let next = baseElements.map { el in
                selectedIDs.contains(el.id) ? el.translated(dx: dx, dy: dy) : el
            }
            workingElements = next
            mode = .selectionMove(touch: targetTouch, startWorld: startWorld, baseElements: baseElements, working: next)
            syncImageLayers(from: next)
            inkView.setNeedsDisplay()

        case .selectionScale(let targetTouch, let origin, let startSize, let corner, let baseElements, _):
            guard touches.contains(targetTouch) else { return }
            let w = screenToWorld(targetTouch.location(in: self))
            let rawDx = w.x - origin.x
            let rawDy = w.y - origin.y
            let sx = (corner == .ne || corner == .se)
                ? max(0.15, rawDx / startSize.width)
                : max(0.15, -rawDx / startSize.width)
            let sy = (corner == .se || corner == .sw)
                ? max(0.15, rawDy / startSize.height)
                : max(0.15, -rawDy / startSize.height)
            let next = baseElements.map { el in
                selectedIDs.contains(el.id) ? el.scaled(origin: origin, sx: sx, sy: sy) : el
            }
            workingElements = next
            mode = .selectionScale(touch: targetTouch, origin: origin, startSize: startSize, corner: corner, baseElements: baseElements, working: next)
            syncImageLayers(from: next)
            inkView.setNeedsDisplay()

        case .idle:
            break
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        finishTouches(touches)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches { activeTouches.removeValue(forKey: t) }
        let wasPanOrPinch: Bool
        switch mode {
        case .pan, .pinch: wasPanOrPinch = true
        default: wasPanOrPinch = false
        }
        draftElement = nil
        workingElements = nil
        lassoPoints = []
        eraserCursor = nil
        mode = .idle
        updateLiveStrokeLayer()
        syncImageLayers(from: elements)
        inkView.setNeedsDisplay()
        if wasPanOrPinch {
            pushCameraToSwiftUI()
        }
    }

    private func finishTouches(_ touches: Set<UITouch>) {
        for t in touches {
            activeTouches.removeValue(forKey: t)
        }

        switch mode {
        case .pinch:
            let fingersLeft = activeTouches.keys.filter { $0.type == .direct }.count
            if fingersLeft < 2 {
                mode = .idle
                pushCameraToSwiftUI()
            }

        case .pan:
            if activeTouches.isEmpty {
                mode = .idle
                pushCameraToSwiftUI()
            }

        case .drawStroke(let targetTouch, _, var draft, _):
            guard touches.contains(targetTouch) else { return }
            draftElement = nil
            mode = .idle
            updateLiveStrokeLayer()
            if draft.points.count == 1, let p = draft.points.first {
                draft.points.append(CGPoint(x: p.x + 0.2, y: p.y + 0.2))
            } else if draft.points.count > 2 {
                draft.points = Geometry.simplifyRDP(draft.points, epsilon: 0.4)
            }
            draft.bounds = Geometry.computeStrokeBounds(draft)
            var next = elements
            next.append(.stroke(draft))
            coordinator?.parent.onCommitElements(next)
            inkView.setNeedsDisplay()

        case .drawShape(let targetTouch, _, var draft):
            guard touches.contains(targetTouch) else { return }
            draftElement = nil
            mode = .idle
            updateLiveStrokeLayer()
            if hypot(draft.end.x - draft.start.x, draft.end.y - draft.start.y) >= 4 {
                draft.bounds = Geometry.computeShapeBounds(draft)
                var next = elements
                next.append(.shape(draft))
                coordinator?.parent.onCommitElements(next)
            }
            inkView.setNeedsDisplay()

        case .erase(let targetTouch, _, let working, let changed):
            guard touches.contains(targetTouch) else { return }
            eraserCursor = nil
            workingElements = nil
            mode = .idle
            if changed {
                coordinator?.parent.onCommitElements(working)
            }
            inkView.setNeedsDisplay()

        case .lassoDraw(let targetTouch, let poly):
            guard touches.contains(targetTouch) else { return }
            lassoPoints = []
            mode = .idle
            if poly.count >= 3 {
                var matched = Set<String>()
                for el in elements where Geometry.isElementInLasso(el, polygon: poly) {
                    matched.insert(el.id)
                }
                selectedIDs = matched
                coordinator?.parent.selectedIDs = matched
            } else if let pt = poly.first {
                // Prioritize annotations over background images on single tap
                let tapRadius = 10 / camera.zoom
                let hitNonImage = elements.reversed().first { el in
                    if case .image = el { return false }
                    return Geometry.hitTestSegment(element: el, a: pt, b: pt, radius: tapRadius)
                }
                let hit = hitNonImage ?? elements.reversed().first { el in
                    if case .image = el {
                        return Geometry.hitTestSegment(element: el, a: pt, b: pt, radius: tapRadius)
                    }
                    return false
                }
                let matched: Set<String> = hit.map { [$0.id] } ?? []
                selectedIDs = matched
                coordinator?.parent.selectedIDs = matched
            }
            inkView.setNeedsDisplay()

        case .selectionMove(let targetTouch, _, _, let working):
            guard touches.contains(targetTouch) else { return }
            workingElements = nil
            mode = .idle
            coordinator?.parent.onCommitElements(working)
            inkView.setNeedsDisplay()

        case .selectionScale(let targetTouch, _, _, _, _, let working):
            guard touches.contains(targetTouch) else { return }
            workingElements = nil
            mode = .idle
            coordinator?.parent.onCommitElements(working)
            inkView.setNeedsDisplay()

        case .idle:
            break
        }
    }

    private func hitTestCorner(_ worldPt: CGPoint, bounds b: CGRect) -> Corner? {
        let pad = 8 / camera.zoom
        let box = b.insetBy(dx: -pad, dy: -pad)
        let hitR = 18 / camera.zoom
        let corners: [(Corner, CGPoint)] = [
            (.nw, CGPoint(x: box.minX, y: box.minY)),
            (.ne, CGPoint(x: box.maxX, y: box.minY)),
            (.se, CGPoint(x: box.maxX, y: box.maxY)),
            (.sw, CGPoint(x: box.minX, y: box.maxY))
        ]
        for (c, pt) in corners {
            if hypot(worldPt.x - pt.x, worldPt.y - pt.y) <= hitR {
                return c
            }
        }
        return nil
    }

    // MARK: - CoreGraphics Drawing (Split into Guides + Ink layers; Images & Live Stroke run on GPU CALayers)

    private func drawGuidesLayer(_ ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: camera.offset.x, y: camera.offset.y)
        ctx.scaleBy(x: camera.zoom, y: camera.zoom)
        drawGuides(ctx)
        ctx.restoreGState()
    }

    private func drawInkLayer(_ ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: camera.offset.x, y: camera.offset.y)
        ctx.scaleBy(x: camera.zoom, y: camera.zoom)

        let viewWorld = CGRect(
            x: -camera.offset.x / camera.zoom,
            y: -camera.offset.y / camera.zoom,
            width: bounds.width / camera.zoom,
            height: bounds.height / camera.zoom
        ).insetBy(dx: -24, dy: -24)

        let activeList = workingElements ?? elements
        for el in activeList {
            if case .image = el { continue }
            if el.id == editingTextID { continue }
            guard el.bounds.intersects(viewWorld) else { continue }
            drawElement(ctx, el)
        }

        // 4. Active lasso
        if lassoPoints.count > 1 {
            ctx.saveGState()
            ctx.setStrokeColor(UIColor.systemBlue.cgColor)
            ctx.setFillColor(UIColor.systemBlue.withAlphaComponent(0.08).cgColor)
            ctx.setLineWidth(1.75 / camera.zoom)
            ctx.setLineDash(phase: 0, lengths: [6 / camera.zoom, 4 / camera.zoom])
            ctx.beginPath()
            ctx.move(to: lassoPoints[0])
            for pt in lassoPoints.dropFirst() {
                ctx.addLine(to: pt)
            }
            ctx.closePath()
            ctx.drawPath(using: .fillStroke)
            ctx.restoreGState()
        }

        // 5. Selection bounding box
        if !selectedIDs.isEmpty {
            let selEls = activeList.filter { selectedIDs.contains($0.id) }
            if let b = Geometry.mergeBounds(selEls) {
                let pad = 8 / camera.zoom
                let box = b.insetBy(dx: -pad, dy: -pad)

                ctx.saveGState()
                ctx.setStrokeColor(UIColor.systemBlue.cgColor)
                ctx.setLineWidth(1.5 / camera.zoom)
                ctx.setLineDash(phase: 0, lengths: [5 / camera.zoom, 4 / camera.zoom])
                ctx.stroke(box)
                ctx.setLineDash(phase: 0, lengths: [])

                let r = 6 / camera.zoom
                let corners = [
                    CGPoint(x: box.minX, y: box.minY),
                    CGPoint(x: box.maxX, y: box.minY),
                    CGPoint(x: box.maxX, y: box.maxY),
                    CGPoint(x: box.minX, y: box.maxY)
                ]
                for c in corners {
                    let hr = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
                    ctx.setFillColor(UIColor.white.cgColor)
                    ctx.fillEllipse(in: hr)
                    ctx.setStrokeColor(UIColor.systemBlue.cgColor)
                    ctx.setLineWidth(2 / camera.zoom)
                    ctx.strokeEllipse(in: hr)
                }
                ctx.restoreGState()
            }
        }

        // 6. Eraser cursor
        if let eraserCursor {
            let r = max(10, strokeSize * 3) / camera.zoom
            let er = CGRect(x: eraserCursor.x - r, y: eraserCursor.y - r, width: r * 2, height: r * 2)
            ctx.saveGState()
            let ringColor = bgColor.isDark
                ? UIColor(white: 1.0, alpha: 0.55)
                : UIColor(white: 0.1, alpha: 0.45)
            ctx.setStrokeColor(ringColor.cgColor)
            ctx.setLineWidth(1.5 / camera.zoom)
            ctx.strokeEllipse(in: er)
            ctx.restoreGState()
        }

        ctx.restoreGState()
    }

    private func drawGuides(_ ctx: CGContext) {
        guard guide != .none else { return }

        let guideColor = bgColor.isDark
            ? UIColor(white: 1.0, alpha: 0.11).cgColor
            : UIColor(red: 15/255, green: 23/255, blue: 42/255, alpha: 0.11).cgColor

        var step: CGFloat = (guide == .ruled) ? 40 : 32
        while step * camera.zoom < 14 {
            step *= 2
        }

        let worldLeft = -camera.offset.x / camera.zoom
        let worldTop = -camera.offset.y / camera.zoom
        let worldRight = (bounds.width - camera.offset.x) / camera.zoom
        let worldBottom = (bounds.height - camera.offset.y) / camera.zoom

        let startX = floor(worldLeft / step) * step
        let startY = floor(worldTop / step) * step

        ctx.saveGState()
        ctx.setFillColor(guideColor)
        ctx.setStrokeColor(guideColor)
        ctx.setLineWidth(1 / camera.zoom)

        switch guide {
        case .dots:
            let r = max(1.1 / camera.zoom, 1.3)
            var x = startX
            while x <= worldRight {
                var y = startY
                while y <= worldBottom {
                    ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
                    y += step
                }
                x += step
            }
        case .grid:
            ctx.beginPath()
            var x = startX
            while x <= worldRight {
                ctx.move(to: CGPoint(x: x, y: worldTop))
                ctx.addLine(to: CGPoint(x: x, y: worldBottom))
                x += step
            }
            var y = startY
            while y <= worldBottom {
                ctx.move(to: CGPoint(x: worldLeft, y: y))
                ctx.addLine(to: CGPoint(x: worldRight, y: y))
                y += step
            }
            ctx.strokePath()
        case .ruled:
            ctx.beginPath()
            var y = startY
            while y <= worldBottom {
                ctx.move(to: CGPoint(x: worldLeft, y: y))
                ctx.addLine(to: CGPoint(x: worldRight, y: y))
                y += step
            }
            ctx.strokePath()
        case .none:
            break
        }

        ctx.restoreGState()
    }

    private func cachedPath(for stroke: StrokeElement) -> CGPath {
        let key = stroke.rawPathD
            ?? "\(stroke.points.count)|\(stroke.bounds.minX)|\(stroke.bounds.minY)|\(stroke.bounds.width)|\(stroke.bounds.height)"
        if let cached = pathCache[stroke.id], cached.key == key {
            return cached.path
        }
        let cgPath = stroke.rawPathD.map { Geometry.parseBasicSVGPathD($0) }
            ?? Geometry.buildSmoothCGPath(points: stroke.points)
        pathCache[stroke.id] = (key, cgPath)
        return cgPath
    }

    private func drawElement(_ ctx: CGContext, _ el: CanvasElement) {
        switch el {
        case .stroke(let s):
            let cgPath = cachedPath(for: s)
            ctx.saveGState()
            ctx.setAlpha(s.opacity)
            ctx.setStrokeColor(UIColor(hex: s.colorHex).cgColor)
            ctx.setLineWidth(s.width)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.addPath(cgPath)
            ctx.strokePath()
            ctx.restoreGState()

        case .shape(let sh):
            ctx.saveGState()
            ctx.setStrokeColor(UIColor(hex: sh.colorHex).cgColor)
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
                let (headPath, _) = Geometry.buildArrowHeadPath(from: sh.start, to: sh.end, strokeWidth: sh.strokeWidth)
                ctx.addPath(headPath)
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
                    ctx.setFillColor(UIColor(hex: sh.fillHex).cgColor)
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
                    ctx.setFillColor(UIColor(hex: sh.fillHex).cgColor)
                    ctx.fillEllipse(in: rect)
                }
                ctx.strokeEllipse(in: rect)
            }
            ctx.restoreGState()

        case .text(let t):
            let font = UIFont.systemFont(ofSize: t.fontSize, weight: .regular)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: UIColor(hex: t.colorHex)
            ]
            let lines = t.text.components(separatedBy: "\n")
            let lineHeight = t.fontSize * 1.3
            UIGraphicsPushContext(ctx)
            for (idx, line) in lines.enumerated() {
                let pt = CGPoint(x: t.origin.x, y: t.origin.y + CGFloat(idx) * lineHeight)
                (line as NSString).draw(at: pt, withAttributes: attrs)
            }
            UIGraphicsPopContext()

        case .image:
            break
        }
    }
}
