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
        case selectionMove(touch: UITouch, startWorld: CGPoint, lastDelta: CGPoint, baseSelectionBounds: CGRect, baseElements: [CanvasElement])
        case selectionScale(touch: UITouch, origin: CGPoint, startSize: CGSize, corner: Corner, lastScale: CGSize, baseSelectionBounds: CGRect, baseElements: [CanvasElement])
    }

    private enum Corner {
        case nw, ne, se, sw
    }

    private struct PathCacheKey: Equatable {
        let pointCount: Int
        let bounds: CGRect
        let rawPathD: String?
    }

    private var mode: Mode = .idle
    private var activeTouches: [UITouch: CGPoint] = [:]
    private var draftElement: CanvasElement?
    private var workingElements: [CanvasElement]?
    private var lassoPoints: [CGPoint] = []
    private var eraserCursor: CGPoint?
    private var pathCache: [String: (key: PathCacheKey, path: CGPath)] = [:]

    // Image layer pool (viewport-culled, LOD-bucketed, async-decoded)
    private var imageElements: [ImageElement] = []
    private var imageLayers: [String: CALayer] = [:]
    private var imageLayerBuckets: [String: Int] = [:]
    private var inflightImageDecodes: Set<String> = []

    // Overscanned GPU-transformed ink + periodic GPU-transformed guides
    private var lastLayoutSize: CGSize = .zero
    private var inkOrigin: CGPoint = .zero
    private var inkRenderedCamera = CameraState()
    private var hiddenInkIDs: Set<String> = []
    private var guidesRenderedZoom: CGFloat = 1.0
    private var guidesTileSize: CGFloat = 32.0
    private var guidesRenderedCamera = CameraState()

    // Live stroke incremental path cache
    private var liveStrokePrefixPath: CGMutablePath?
    private var liveStrokePrefixPointCount: Int = 0

    // Fast selection drag/scale preview state
    private var selectionPreviewBaseRect: CGRect = .zero
    private var selectedImageBaseFrames: [String: CGRect] = [:]
    private var selectedNonImageBaseBounds: CGRect?

    // GPU-composited layer stack (bottom -> top):
    // paper bg -> guidesView -> imageContainerLayer -> inkView -> selectionPreviewLayer -> liveStrokeLayer -> overlays
    private let guidesView = CallbackDrawView()
    private let imageContainerLayer = CALayer()
    private let inkView = CallbackDrawView()
    private let selectionPreviewLayer = CALayer()
    private let liveStrokeLayer = CAShapeLayer()
    private let lassoOverlayLayer = CAShapeLayer()
    private let selectionBoxLayer = CAShapeLayer()
    private let selectionHandlesLayer = CAShapeLayer()
    private let eraserCursorLayer = CAShapeLayer()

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
        clipsToBounds = true
        backgroundColor = bgColor.uiColor

        guidesView.layer.anchorPoint = .zero
        guidesView.layer.position = .zero
        guidesView.onDraw = { [weak self] ctx, _ in
            self?.drawGuidesLayer(ctx)
        }
        addSubview(guidesView)

        imageContainerLayer.anchorPoint = .zero
        imageContainerLayer.position = .zero
        layer.addSublayer(imageContainerLayer)

        inkView.layer.anchorPoint = .zero
        inkView.layer.position = .zero
        inkView.onDraw = { [weak self] ctx, _ in
            self?.drawInkLayer(ctx)
        }
        addSubview(inkView)

        selectionPreviewLayer.anchorPoint = .zero
        selectionPreviewLayer.position = .zero
        selectionPreviewLayer.isHidden = true
        layer.addSublayer(selectionPreviewLayer)

        liveStrokeLayer.anchorPoint = .zero
        liveStrokeLayer.position = .zero
        liveStrokeLayer.lineCap = .round
        liveStrokeLayer.lineJoin = .round
        liveStrokeLayer.fillColor = nil
        layer.addSublayer(liveStrokeLayer)

        lassoOverlayLayer.strokeColor = UIColor.systemBlue.cgColor
        lassoOverlayLayer.fillColor = UIColor.systemBlue.withAlphaComponent(0.08).cgColor
        lassoOverlayLayer.lineWidth = 1.75
        lassoOverlayLayer.lineDashPattern = [6, 4]
        layer.addSublayer(lassoOverlayLayer)

        selectionBoxLayer.strokeColor = UIColor.systemBlue.cgColor
        selectionBoxLayer.fillColor = nil
        selectionBoxLayer.lineWidth = 1.5
        selectionBoxLayer.lineDashPattern = [5, 4]
        layer.addSublayer(selectionBoxLayer)

        selectionHandlesLayer.strokeColor = UIColor.systemBlue.cgColor
        selectionHandlesLayer.fillColor = UIColor.white.cgColor
        selectionHandlesLayer.lineWidth = 2.0
        layer.addSublayer(selectionHandlesLayer)

        eraserCursorLayer.fillColor = nil
        eraserCursorLayer.lineWidth = 1.5
        layer.addSublayer(eraserCursorLayer)

        applyCameraTransformToGPULayers()

        let pencilInteraction = UIPencilInteraction()
        pencilInteraction.delegate = self
        addInteraction(pencilInteraction)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }

        let scale = max(1.0, window?.screen.scale ?? traitCollection.displayScale)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        liveStrokeLayer.contentsScale = scale
        lassoOverlayLayer.contentsScale = scale
        selectionBoxLayer.contentsScale = scale
        selectionHandlesLayer.contentsScale = scale
        eraserCursorLayer.contentsScale = scale
        CATransaction.commit()

        guard bounds.size != lastLayoutSize else { return }
        lastLayoutSize = bounds.size
        rerenderGuidesView()
        rerenderInkView()
        updateVisibleImageLayers()
        updateSelectionOverlay()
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
            rerenderGuidesView()
        }
        if elementsChanged {
            let validIDs = Set(elements.map { $0.id })
            pathCache = pathCache.filter { validIDs.contains($0.key) }
            imageElements = elements.compactMap { el in
                if case .image(let img) = el { return img }
                return nil
            }
            updateVisibleImageLayers()
            rerenderInkView()
            updateSelectionOverlay()
        } else if bgChanged || selectionChanged || cameraChanged {
            if bgChanged || cameraChanged {
                rerenderInkView()
            }
            if cameraChanged {
                updateVisibleImageLayers()
            }
            updateSelectionOverlay()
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
        applyInkCameraTransform(allowOverscanRerender: true)
        applyGuidesTransform()
    }

    private func positiveMod(_ a: CGFloat, _ m: CGFloat) -> CGFloat {
        guard m > 0 else { return 0 }
        let r = a.truncatingRemainder(dividingBy: m)
        return r < 0 ? r + m : r
    }

    private func rerenderGuidesView() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        if guide == .none {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            guidesView.isHidden = true
            CATransaction.commit()
            return
        }

        var step: CGFloat = (guide == .ruled) ? 40 : 32
        while step * camera.zoom < 14 {
            step *= 2
        }
        let tileSize = step * camera.zoom

        guidesRenderedZoom = camera.zoom
        guidesTileSize = tileSize
        guidesRenderedCamera = camera

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        guidesView.isHidden = false
        guidesView.layer.setAffineTransform(.identity)
        guidesView.layer.bounds = CGRect(
            x: 0,
            y: 0,
            width: bounds.width + tileSize * 2,
            height: bounds.height + tileSize * 2
        )
        guidesView.layer.position = .zero
        CATransaction.commit()

        applyGuidesTransform()
        guidesView.setNeedsDisplay()
    }

    private func applyGuidesTransform() {
        guard guide != .none, guidesTileSize > 0, bounds.width > 0, bounds.height > 0 else { return }

        if abs(camera.zoom - guidesRenderedZoom) < 0.0001 {
            let modX = positiveMod(camera.offset.x, guidesTileSize)
            let modY = positiveMod(camera.offset.y, guidesTileSize)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            guidesView.layer.setAffineTransform(
                CGAffineTransform(translationX: modX - guidesTileSize, y: modY - guidesTileSize)
            )
            CATransaction.commit()
            return
        }

        let scale = camera.zoom / guidesRenderedZoom
        let baseModX = positiveMod(guidesRenderedCamera.offset.x, guidesTileSize) - guidesTileSize
        let baseModY = positiveMod(guidesRenderedCamera.offset.y, guidesTileSize) - guidesTileSize
        let tx = camera.offset.x - (guidesRenderedCamera.offset.x - baseModX) * scale
        let ty = camera.offset.y - (guidesRenderedCamera.offset.y - baseModY) * scale
        let covered = CGRect(
            x: tx,
            y: ty,
            width: guidesView.bounds.width * scale,
            height: guidesView.bounds.height * scale
        )

        if scale < 0.65 || scale > 1.5 || !covered.contains(bounds) {
            rerenderGuidesView()
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            guidesView.layer.setAffineTransform(
                CGAffineTransform(translationX: tx, y: ty).scaledBy(x: scale, y: scale)
            )
            CATransaction.commit()
        }
    }

    private func rerenderInkView() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let padX = ceil(bounds.width * 0.20)
        let padY = ceil(bounds.height * 0.20)
        inkOrigin = CGPoint(x: -padX, y: -padY)
        inkRenderedCamera = camera

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        inkView.layer.setAffineTransform(.identity)
        inkView.layer.bounds = CGRect(
            x: 0,
            y: 0,
            width: bounds.width + padX * 2,
            height: bounds.height + padY * 2
        )
        inkView.layer.position = inkOrigin
        CATransaction.commit()

        inkView.setNeedsDisplay()
    }

    private func applyInkCameraTransform(allowOverscanRerender: Bool) {
        guard bounds.width > 0, bounds.height > 0,
              inkView.bounds.width > 0, inkView.bounds.height > 0 else { return }

        let scale = camera.zoom / inkRenderedCamera.zoom
        let tx = camera.offset.x - inkOrigin.x - (inkRenderedCamera.offset.x - inkOrigin.x) * scale
        let ty = camera.offset.y - inkOrigin.y - (inkRenderedCamera.offset.y - inkOrigin.y) * scale
        let coveredRect = CGRect(
            x: inkOrigin.x + tx,
            y: inkOrigin.y + ty,
            width: inkView.bounds.width * scale,
            height: inkView.bounds.height * scale
        )

        if allowOverscanRerender && (scale > 1.75 || scale < 0.55 || !coveredRect.contains(bounds)) {
            rerenderInkView()
            updateVisibleImageLayers()
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            inkView.layer.setAffineTransform(
                CGAffineTransform(translationX: tx, y: ty).scaledBy(x: scale, y: scale)
            )
            CATransaction.commit()
        }
    }

    private func updateVisibleImageLayers() {
        guard bounds.width > 0, bounds.height > 0 else { return }

        let overscanX = bounds.width * 0.30
        let overscanY = bounds.height * 0.30
        let visibleWorld = CGRect(
            x: (-overscanX - camera.offset.x) / camera.zoom,
            y: (-overscanY - camera.offset.y) / camera.zoom,
            width: (bounds.width + overscanX * 2) / camera.zoom,
            height: (bounds.height + overscanY * 2) / camera.zoom
        )
        let screenScale = max(1.0, window?.screen.scale ?? traitCollection.displayScale)
        let placeholderCG = (bgColor.isDark ? UIColor(white: 1.0, alpha: 0.06) : UIColor(white: 0.0, alpha: 0.04)).cgColor

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        var activeIDs = Set<String>()
        for img in imageElements {
            guard img.frame.intersects(visibleWorld) else { continue }
            activeIDs.insert(img.id)

            let screenMaxPx = max(img.frame.width, img.frame.height) * camera.zoom * screenScale
            let desiredBucket = ImageProcessor.bucket(forScreenMaxPixels: screenMaxPx)

            let layer: CALayer
            if let existing = imageLayers[img.id] {
                layer = existing
                if layer.frame != img.frame {
                    layer.frame = img.frame
                }
            } else {
                let created = CALayer()
                created.frame = img.frame
                created.contentsGravity = .resize
                created.minificationFilter = .linear
                created.magnificationFilter = .linear
                created.backgroundColor = placeholderCG
                imageContainerLayer.addSublayer(created)
                imageLayers[img.id] = created
                layer = created
            }

            if imageLayerBuckets[img.id] == desiredBucket, layer.contents != nil {
                continue
            }

            if let cached = ImageProcessor.cachedImage(id: img.id, bucket: desiredBucket) {
                layer.contents = cached.cgImage
                layer.backgroundColor = nil
                imageLayerBuckets[img.id] = desiredBucket
            } else {
                if layer.contents == nil, let fallback = ImageProcessor.bestCachedImage(id: img.id) {
                    layer.contents = fallback.image.cgImage
                    layer.backgroundColor = nil
                    imageLayerBuckets[img.id] = fallback.bucket
                }

                let jobKey = "\(img.id)@\(desiredBucket)"
                if !inflightImageDecodes.contains(jobKey) {
                    inflightImageDecodes.insert(jobKey)
                    let imgID = img.id
                    let b64 = img.base64Data
                    ImageProcessor.decodeQueue.async { [weak self] in
                        let decoded = ImageProcessor.decodeThumbnail(base64: b64, maxPixelSize: desiredBucket)
                        if let decoded {
                            ImageProcessor.storeImage(decoded, id: imgID, bucket: desiredBucket)
                        }
                        DispatchQueue.main.async {
                            guard let self else { return }
                            self.inflightImageDecodes.remove(jobKey)
                            guard let targetLayer = self.imageLayers[imgID], let decoded else { return }
                            let currentScreenPx = max(targetLayer.frame.width, targetLayer.frame.height) * self.camera.zoom * max(1.0, self.window?.screen.scale ?? self.traitCollection.displayScale)
                            let currentDesired = ImageProcessor.bucket(forScreenMaxPixels: currentScreenPx)
                            if currentDesired == desiredBucket || targetLayer.contents == nil {
                                CATransaction.begin()
                                CATransaction.setDisableActions(true)
                                targetLayer.contents = decoded.cgImage
                                targetLayer.backgroundColor = nil
                                CATransaction.commit()
                                self.imageLayerBuckets[imgID] = desiredBucket
                            }
                        }
                    }
                }
            }
        }

        for (id, layer) in imageLayers where !activeIDs.contains(id) {
            layer.contents = nil
            layer.removeFromSuperlayer()
            imageLayers.removeValue(forKey: id)
            imageLayerBuckets.removeValue(forKey: id)
        }

        CATransaction.commit()
    }

    private func updateLiveStrokeLayer() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        guard let draftElement else {
            liveStrokePrefixPath = nil
            liveStrokePrefixPointCount = 0
            liveStrokeLayer.path = nil
            CATransaction.commit()
            return
        }

        switch draftElement {
        case .stroke(let s):
            let pts = s.points
            let n = pts.count
            let displayPath: CGPath
            if n == 0 {
                liveStrokePrefixPath = nil
                liveStrokePrefixPointCount = 0
                displayPath = CGMutablePath()
            } else if n == 1 {
                let prefix = CGMutablePath()
                prefix.move(to: pts[0])
                liveStrokePrefixPath = prefix
                liveStrokePrefixPointCount = 1
                let tail = prefix.mutableCopy() ?? CGMutablePath()
                tail.addLine(to: CGPoint(x: pts[0].x + 0.1, y: pts[0].y + 0.1))
                displayPath = tail
            } else if n == 2 {
                let prefix = CGMutablePath()
                prefix.move(to: pts[0])
                liveStrokePrefixPath = prefix
                liveStrokePrefixPointCount = 2
                let tail = prefix.mutableCopy() ?? CGMutablePath()
                tail.addLine(to: pts[1])
                displayPath = tail
            } else {
                let prefix: CGMutablePath
                let startIndex: Int
                if let existing = liveStrokePrefixPath, liveStrokePrefixPointCount <= n {
                    prefix = existing
                    startIndex = max(1, liveStrokePrefixPointCount - 1)
                } else {
                    prefix = CGMutablePath()
                    prefix.move(to: pts[0])
                    startIndex = 1
                }
                for i in startIndex..<(n - 1) {
                    let mid = Geometry.midPoint(pts[i], pts[i + 1])
                    prefix.addQuadCurve(to: mid, control: pts[i])
                }
                liveStrokePrefixPath = prefix
                liveStrokePrefixPointCount = n
                let tail = prefix.mutableCopy() ?? CGMutablePath()
                tail.addLine(to: pts[n - 1])
                displayPath = tail
            }

            liveStrokeLayer.path = displayPath
            liveStrokeLayer.strokeColor = UIColor.cached(hex: s.colorHex).cgColor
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
                path.addPath(Geometry.buildArrowHeadCGPath(from: sh.start, to: sh.end, strokeWidth: sh.strokeWidth))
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
            liveStrokeLayer.strokeColor = UIColor.cached(hex: sh.colorHex).cgColor
            liveStrokeLayer.lineWidth = sh.strokeWidth
            liveStrokeLayer.opacity = 1.0
            liveStrokeLayer.fillColor = nil

        case .text, .image:
            liveStrokeLayer.path = nil
        }

        CATransaction.commit()
    }

    private func updateLassoOverlay() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        guard lassoPoints.count > 1 else {
            lassoOverlayLayer.path = nil
            CATransaction.commit()
            return
        }
        let path = CGMutablePath()
        let first = CGPoint(
            x: lassoPoints[0].x * camera.zoom + camera.offset.x,
            y: lassoPoints[0].y * camera.zoom + camera.offset.y
        )
        path.move(to: first)
        for pt in lassoPoints.dropFirst() {
            path.addLine(to: CGPoint(
                x: pt.x * camera.zoom + camera.offset.x,
                y: pt.y * camera.zoom + camera.offset.y
            ))
        }
        path.closeSubpath()
        lassoOverlayLayer.path = path
        CATransaction.commit()
    }

    private func updateEraserOverlay() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        guard let eraserCursor else {
            eraserCursorLayer.path = nil
            CATransaction.commit()
            return
        }
        let r = max(10, strokeSize * 3)
        let sx = eraserCursor.x * camera.zoom + camera.offset.x
        let sy = eraserCursor.y * camera.zoom + camera.offset.y
        let ringColor = bgColor.isDark
            ? UIColor(white: 1.0, alpha: 0.55)
            : UIColor(white: 0.1, alpha: 0.45)
        eraserCursorLayer.strokeColor = ringColor.cgColor
        eraserCursorLayer.path = CGPath(ellipseIn: CGRect(x: sx - r, y: sy - r, width: r * 2, height: r * 2), transform: nil)
        CATransaction.commit()
    }

    private func updateSelectionOverlay(overrideWorldBounds: CGRect? = nil) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        let worldBounds: CGRect?
        if let overrideWorldBounds {
            worldBounds = overrideWorldBounds
        } else if !selectedIDs.isEmpty {
            let activeList = workingElements ?? elements
            let selEls = activeList.filter { selectedIDs.contains($0.id) }
            worldBounds = Geometry.mergeBounds(selEls)
        } else {
            worldBounds = nil
        }

        guard let b = worldBounds else {
            selectionBoxLayer.path = nil
            selectionHandlesLayer.path = nil
            CATransaction.commit()
            return
        }

        let box = CGRect(
            x: b.minX * camera.zoom + camera.offset.x - 8,
            y: b.minY * camera.zoom + camera.offset.y - 8,
            width: b.width * camera.zoom + 16,
            height: b.height * camera.zoom + 16
        )
        selectionBoxLayer.path = CGPath(rect: box, transform: nil)

        let r: CGFloat = 6
        let handles = CGMutablePath()
        let corners = [
            CGPoint(x: box.minX, y: box.minY),
            CGPoint(x: box.maxX, y: box.minY),
            CGPoint(x: box.maxX, y: box.maxY),
            CGPoint(x: box.minX, y: box.maxY)
        ]
        for c in corners {
            handles.addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
        }
        selectionHandlesLayer.path = handles
        CATransaction.commit()
    }

    private func beginSelectionPreview(for selectedIDs: Set<String>, in list: [CanvasElement]) {
        selectedImageBaseFrames = [:]
        var nonImages: [CanvasElement] = []
        for el in list where selectedIDs.contains(el.id) {
            if case .image(let img) = el {
                selectedImageBaseFrames[img.id] = img.frame
            } else {
                nonImages.append(el)
            }
        }
        selectedNonImageBaseBounds = Geometry.mergeBounds(nonImages)

        guard !nonImages.isEmpty, let worldB = selectedNonImageBaseBounds,
              bounds.width > 0, bounds.height > 0 else {
            selectionPreviewBaseRect = .zero
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            selectionPreviewLayer.isHidden = true
            selectionPreviewLayer.contents = nil
            selectionPreviewLayer.setAffineTransform(.identity)
            CATransaction.commit()
            return
        }

        let padScreen: CGFloat = 20
        let rawScreenRect = CGRect(
            x: worldB.minX * camera.zoom + camera.offset.x - padScreen,
            y: worldB.minY * camera.zoom + camera.offset.y - padScreen,
            width: worldB.width * camera.zoom + padScreen * 2,
            height: worldB.height * camera.zoom + padScreen * 2
        )
        let clamped = rawScreenRect.intersection(bounds.insetBy(dx: -80, dy: -80)).integral
        guard clamped.width >= 1, clamped.height >= 1 else {
            selectionPreviewBaseRect = .zero
            return
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = max(1.0, window?.screen.scale ?? traitCollection.displayScale)
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: clamped.size, format: format)
        let img = renderer.image { rendererCtx in
            let ctx = rendererCtx.cgContext
            ctx.translateBy(x: camera.offset.x - clamped.minX, y: camera.offset.y - clamped.minY)
            ctx.scaleBy(x: camera.zoom, y: camera.zoom)
            for el in nonImages {
                drawElement(ctx, el)
            }
        }

        selectionPreviewBaseRect = clamped
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        selectionPreviewLayer.setAffineTransform(.identity)
        selectionPreviewLayer.bounds = CGRect(origin: .zero, size: clamped.size)
        selectionPreviewLayer.position = clamped.origin
        selectionPreviewLayer.contents = img.cgImage
        selectionPreviewLayer.isHidden = false
        CATransaction.commit()

        hiddenInkIDs = selectedIDs
        rerenderInkView()
    }

    private func clearSelectionPreview() {
        let hadHidden = !hiddenInkIDs.isEmpty
        hiddenInkIDs = []
        selectedImageBaseFrames = [:]
        selectedNonImageBaseBounds = nil
        selectionPreviewBaseRect = .zero
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        selectionPreviewLayer.isHidden = true
        selectionPreviewLayer.contents = nil
        selectionPreviewLayer.setAffineTransform(.identity)
        CATransaction.commit()
        if hadHidden {
            rerenderInkView()
        }
    }

    private func scaledSelectionWorldBounds(origin: CGPoint, sx: CGFloat, sy: CGFloat) -> CGRect? {
        var union: CGRect?
        if let nb = selectedNonImageBaseBounds {
            let minX = origin.x + (nb.minX - origin.x) * sx
            let minY = origin.y + (nb.minY - origin.y) * sy
            let maxX = origin.x + (nb.maxX - origin.x) * sx
            let maxY = origin.y + (nb.maxY - origin.y) * sy
            union = CGRect(
                x: min(minX, maxX),
                y: min(minY, maxY),
                width: abs(maxX - minX),
                height: abs(maxY - minY)
            )
        }
        if !selectedImageBaseFrames.isEmpty {
            let uniform = max(0.15, (abs(sx) + abs(sy)) * 0.5)
            for (_, f) in selectedImageBaseFrames {
                let scaled = CGRect(
                    x: origin.x + (f.origin.x - origin.x) * uniform,
                    y: origin.y + (f.origin.y - origin.y) * uniform,
                    width: max(24, f.width * uniform),
                    height: max(24, f.height * uniform)
                )
                union = union?.union(scaled) ?? scaled
            }
        }
        return union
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
        rerenderInkView()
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
        self.elements = next
        rerenderInkView()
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
            let hadWorking = workingElements != nil
            workingElements = nil
            clearSelectionPreview()
            if hadWorking {
                updateVisibleImageLayers()
                rerenderInkView()
            }
            lassoPoints = []
            eraserCursor = nil
            updateLassoOverlay()
            updateEraserOverlay()

            let t1 = fingerTouches[0]
            let t2 = fingerTouches[1]
            let p1 = t1.location(in: self)
            let p2 = t2.location(in: self)
            let mid = Geometry.midPoint(p1, p2)
            let dist = max(10, hypot(p2.x - p1.x, p2.y - p1.y))
            mode = .pinch(lastMid: mid, lastDist: dist)
            updateSelectionOverlay()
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
                        beginSelectionPreview(for: selectedIDs, in: elements)
                        mode = .selectionScale(
                            touch: primary,
                            origin: origin,
                            startSize: CGSize(width: max(10, box.width), height: max(10, box.height)),
                            corner: corner,
                            lastScale: CGSize(width: 1, height: 1),
                            baseSelectionBounds: b,
                            baseElements: elements
                        )
                        return
                    }

                    let pad = 8 / camera.zoom
                    if b.insetBy(dx: -pad, dy: -pad).contains(worldPt) {
                        beginSelectionPreview(for: selectedIDs, in: elements)
                        mode = .selectionMove(
                            touch: primary,
                            startWorld: worldPt,
                            lastDelta: .zero,
                            baseSelectionBounds: b,
                            baseElements: elements
                        )
                        return
                    }
                }
            }

            selectedIDs = []
            coordinator?.parent.selectedIDs = []
            lassoPoints = [worldPt]
            mode = .lassoDraw(touch: primary, points: [worldPt])
            updateSelectionOverlay()
            updateLassoOverlay()
            return
        }

        if !selectedIDs.isEmpty {
            selectedIDs = []
            coordinator?.parent.selectedIDs = []
            updateSelectionOverlay()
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
            updateEraserOverlay()
            if changed {
                rerenderInkView()
            }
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
            liveStrokePrefixPath = nil
            liveStrokePrefixPointCount = 0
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
            updateSelectionOverlay()

        case .pan(let lastScreen):
            guard let t = touches.first else { return }
            let cur = t.location(in: self)
            camera.offset.x += cur.x - lastScreen.x
            camera.offset.y += cur.y - lastScreen.y
            mode = .pan(lastScreen: cur)
            applyCameraTransformToGPULayers()
            updateSelectionOverlay()

        case .drawStroke(let targetTouch, let startedAt, var draft, var lastRaw):
            guard touches.contains(targetTouch) else { return }
            let coalesced = event?.coalescedTouches(for: targetTouch) ?? [targetTouch]
            let minDist = max(0.5, 1.5 / camera.zoom)
            let smoothFactor: CGFloat = 0.55
            let pad = draft.width * 0.75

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
                        let ptRect = CGRect(x: smoothed.x - pad, y: smoothed.y - pad, width: pad * 2, height: pad * 2)
                        draft.bounds = draft.bounds.union(ptRect)
                    }
                } else {
                    draft.points.append(smoothed)
                    draft.bounds = CGRect(x: smoothed.x - pad, y: smoothed.y - pad, width: pad * 2, height: pad * 2)
                }
            }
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
            let erasedNow = next.count != working.count
            if erasedNow {
                working = next
                changed = true
                workingElements = next
            }
            mode = .erase(touch: targetTouch, lastWorld: w, working: working, changed: changed)
            updateEraserOverlay()
            if erasedNow {
                rerenderInkView()
            }

        case .lassoDraw(let targetTouch, var pts):
            guard touches.contains(targetTouch) else { return }
            let w = screenToWorld(targetTouch.location(in: self))
            if let last = pts.last, hypot(w.x - last.x, w.y - last.y) >= 4 / camera.zoom {
                pts.append(w)
                lassoPoints = pts
                mode = .lassoDraw(touch: targetTouch, points: pts)
                updateLassoOverlay()
            }

        case .selectionMove(let targetTouch, let startWorld, _, let baseBounds, let baseElements):
            guard touches.contains(targetTouch) else { return }
            let w = screenToWorld(targetTouch.location(in: self))
            let dx = w.x - startWorld.x
            let dy = w.y - startWorld.y
            mode = .selectionMove(
                touch: targetTouch,
                startWorld: startWorld,
                lastDelta: CGPoint(x: dx, y: dy),
                baseSelectionBounds: baseBounds,
                baseElements: baseElements
            )
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if !selectionPreviewLayer.isHidden {
                selectionPreviewLayer.setAffineTransform(
                    CGAffineTransform(translationX: dx * camera.zoom, y: dy * camera.zoom)
                )
            }
            for (id, baseFrame) in selectedImageBaseFrames {
                imageLayers[id]?.frame = baseFrame.offsetBy(dx: dx, dy: dy)
            }
            CATransaction.commit()
            updateSelectionOverlay(overrideWorldBounds: baseBounds.offsetBy(dx: dx, dy: dy))

        case .selectionScale(let targetTouch, let origin, let startSize, let corner, _, let baseBounds, let baseElements):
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
            mode = .selectionScale(
                touch: targetTouch,
                origin: origin,
                startSize: startSize,
                corner: corner,
                lastScale: CGSize(width: sx, height: sy),
                baseSelectionBounds: baseBounds,
                baseElements: baseElements
            )
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if !selectionPreviewLayer.isHidden {
                let screenOriginX = origin.x * camera.zoom + camera.offset.x
                let screenOriginY = origin.y * camera.zoom + camera.offset.y
                let relX = screenOriginX - selectionPreviewBaseRect.minX
                let relY = screenOriginY - selectionPreviewBaseRect.minY
                let tx = relX * (1 - sx)
                let ty = relY * (1 - sy)
                selectionPreviewLayer.setAffineTransform(
                    CGAffineTransform(translationX: tx, y: ty).scaledBy(x: sx, y: sy)
                )
            }
            if !selectedImageBaseFrames.isEmpty {
                let uniform = max(0.15, (abs(sx) + abs(sy)) * 0.5)
                for (id, baseFrame) in selectedImageBaseFrames {
                    imageLayers[id]?.frame = CGRect(
                        x: origin.x + (baseFrame.origin.x - origin.x) * uniform,
                        y: origin.y + (baseFrame.origin.y - origin.y) * uniform,
                        width: max(24, baseFrame.width * uniform),
                        height: max(24, baseFrame.height * uniform)
                    )
                }
            }
            CATransaction.commit()
            updateSelectionOverlay(overrideWorldBounds: scaledSelectionWorldBounds(origin: origin, sx: sx, sy: sy))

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
        let hadWorking = workingElements != nil
        draftElement = nil
        workingElements = nil
        lassoPoints = []
        eraserCursor = nil
        mode = .idle
        updateLiveStrokeLayer()
        updateLassoOverlay()
        updateEraserOverlay()
        clearSelectionPreview()
        updateVisibleImageLayers()
        if wasPanOrPinch {
            if inkRenderedCamera != camera {
                rerenderInkView()
            }
            if guide != .none && abs(camera.zoom - guidesRenderedZoom) >= 0.0001 {
                rerenderGuidesView()
            }
            pushCameraToSwiftUI()
        } else if hadWorking {
            rerenderInkView()
        }
        updateSelectionOverlay()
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
                if inkRenderedCamera != camera {
                    rerenderInkView()
                }
                if guide != .none && abs(camera.zoom - guidesRenderedZoom) >= 0.0001 {
                    rerenderGuidesView()
                }
                updateVisibleImageLayers()
                updateSelectionOverlay()
                pushCameraToSwiftUI()
            }

        case .pan:
            if activeTouches.isEmpty {
                mode = .idle
                if inkRenderedCamera != camera {
                    rerenderInkView()
                }
                updateVisibleImageLayers()
                updateSelectionOverlay()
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
            self.elements = next
            coordinator?.parent.onCommitElements(next)
            rerenderInkView()

        case .drawShape(let targetTouch, _, var draft):
            guard touches.contains(targetTouch) else { return }
            draftElement = nil
            mode = .idle
            updateLiveStrokeLayer()
            if hypot(draft.end.x - draft.start.x, draft.end.y - draft.start.y) >= 4 {
                draft.bounds = Geometry.computeShapeBounds(draft)
                var next = elements
                next.append(.shape(draft))
                self.elements = next
                coordinator?.parent.onCommitElements(next)
                rerenderInkView()
            }

        case .erase(let targetTouch, _, let working, let changed):
            guard touches.contains(targetTouch) else { return }
            eraserCursor = nil
            workingElements = nil
            mode = .idle
            updateEraserOverlay()
            if changed {
                self.elements = working
                coordinator?.parent.onCommitElements(working)
                rerenderInkView()
            }

        case .lassoDraw(let targetTouch, let poly):
            guard touches.contains(targetTouch) else { return }
            lassoPoints = []
            mode = .idle
            updateLassoOverlay()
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
            updateSelectionOverlay()

        case .selectionMove(let targetTouch, _, let lastDelta, _, let baseElements):
            guard touches.contains(targetTouch) else { return }
            mode = .idle
            let next = baseElements.map { el in
                selectedIDs.contains(el.id) ? el.translated(dx: lastDelta.x, dy: lastDelta.y) : el
            }
            hiddenInkIDs = []
            selectedImageBaseFrames = [:]
            selectedNonImageBaseBounds = nil
            selectionPreviewBaseRect = .zero
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            selectionPreviewLayer.isHidden = true
            selectionPreviewLayer.contents = nil
            selectionPreviewLayer.setAffineTransform(.identity)
            CATransaction.commit()
            self.elements = next
            self.imageElements = next.compactMap { el in
                if case .image(let img) = el { return img }
                return nil
            }
            coordinator?.parent.onCommitElements(next)
            updateVisibleImageLayers()
            rerenderInkView()
            updateSelectionOverlay()

        case .selectionScale(let targetTouch, let origin, _, _, let lastScale, _, let baseElements):
            guard touches.contains(targetTouch) else { return }
            mode = .idle
            let next = baseElements.map { el in
                selectedIDs.contains(el.id) ? el.scaled(origin: origin, sx: lastScale.width, sy: lastScale.height) : el
            }
            hiddenInkIDs = []
            selectedImageBaseFrames = [:]
            selectedNonImageBaseBounds = nil
            selectionPreviewBaseRect = .zero
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            selectionPreviewLayer.isHidden = true
            selectionPreviewLayer.contents = nil
            selectionPreviewLayer.setAffineTransform(.identity)
            CATransaction.commit()
            self.elements = next
            self.imageElements = next.compactMap { el in
                if case .image(let img) = el { return img }
                return nil
            }
            coordinator?.parent.onCommitElements(next)
            updateVisibleImageLayers()
            rerenderInkView()
            updateSelectionOverlay()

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

    // MARK: - CoreGraphics Drawing (Periodic Guides + Overscanned Ink + GPU Overlays/Images)

    private func drawGuidesLayer(_ ctx: CGContext) {
        drawGuides(ctx)
    }

    private func drawInkLayer(_ ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: inkRenderedCamera.offset.x - inkOrigin.x, y: inkRenderedCamera.offset.y - inkOrigin.y)
        ctx.scaleBy(x: inkRenderedCamera.zoom, y: inkRenderedCamera.zoom)

        let viewWorld = CGRect(
            x: (inkOrigin.x - inkRenderedCamera.offset.x) / inkRenderedCamera.zoom,
            y: (inkOrigin.y - inkRenderedCamera.offset.y) / inkRenderedCamera.zoom,
            width: inkView.bounds.width / inkRenderedCamera.zoom,
            height: inkView.bounds.height / inkRenderedCamera.zoom
        ).insetBy(dx: -24, dy: -24)

        let activeList = workingElements ?? elements
        for el in activeList {
            if case .image = el { continue }
            if el.id == editingTextID { continue }
            if hiddenInkIDs.contains(el.id) { continue }
            guard el.bounds.intersects(viewWorld) else { continue }
            drawElement(ctx, el)
        }

        ctx.restoreGState()
    }

    private func drawGuides(_ ctx: CGContext) {
        guard guide != .none, guidesTileSize > 0 else { return }

        let guideColor = bgColor.isDark
            ? UIColor(white: 1.0, alpha: 0.11).cgColor
            : UIColor(red: 15/255, green: 23/255, blue: 42/255, alpha: 0.11).cgColor

        let step = guidesTileSize
        let maxX = guidesView.bounds.width
        let maxY = guidesView.bounds.height

        ctx.saveGState()
        ctx.setFillColor(guideColor)
        ctx.setStrokeColor(guideColor)
        ctx.setLineWidth(1.0)

        switch guide {
        case .dots:
            let r = max(1.1, 1.3 * guidesRenderedZoom)
            let dotsPath = CGMutablePath()
            var x: CGFloat = 0
            while x <= maxX {
                var y: CGFloat = 0
                while y <= maxY {
                    dotsPath.addEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
                    y += step
                }
                x += step
            }
            ctx.addPath(dotsPath)
            ctx.fillPath()
        case .grid:
            ctx.beginPath()
            var x: CGFloat = 0
            while x <= maxX {
                ctx.move(to: CGPoint(x: x, y: 0))
                ctx.addLine(to: CGPoint(x: x, y: maxY))
                x += step
            }
            var y: CGFloat = 0
            while y <= maxY {
                ctx.move(to: CGPoint(x: 0, y: y))
                ctx.addLine(to: CGPoint(x: maxX, y: y))
                y += step
            }
            ctx.strokePath()
        case .ruled:
            ctx.beginPath()
            var y: CGFloat = 0
            while y <= maxY {
                ctx.move(to: CGPoint(x: 0, y: y))
                ctx.addLine(to: CGPoint(x: maxX, y: y))
                y += step
            }
            ctx.strokePath()
        case .none:
            break
        }

        ctx.restoreGState()
    }

    private func cachedPath(for stroke: StrokeElement) -> CGPath {
        let key = PathCacheKey(pointCount: stroke.points.count, bounds: stroke.bounds, rawPathD: stroke.rawPathD)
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

        case .image:
            break
        }
    }
}
