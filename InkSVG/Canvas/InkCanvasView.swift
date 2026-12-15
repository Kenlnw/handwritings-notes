import SwiftUI
import UIKit

struct InkCanvasRepresentable: UIViewRepresentable {
    var documentURL: URL?
    var elements: [CanvasElement]
    var elementsVersion: Int
    @Binding var camera: CameraState
    var bgColor: PaperBg
    var guide: GuideType
    var pageLayout: PageLayout
    var tool: ToolType
    var colorHex: String
    var strokeSize: CGFloat
    var pencilOnly: Bool
    var isReadMode: Bool
    @Binding var selectedIDs: Set<String>
    var onCommitElements: ([CanvasElement]) -> Void
    var onPencilDoubleTap: () -> Void
    var onAddPage: () -> Void

    func makeUIView(context: Context) -> InkCanvasUIView {
        let view = InkCanvasUIView()
        view.coordinator = context.coordinator
        return view
    }

    func updateUIView(_ uiView: InkCanvasUIView, context: Context) {
        context.coordinator.parent = self
        uiView.syncFromSwiftUI(
            documentURL: documentURL,
            elements: elements,
            elementsVersion: elementsVersion,
            camera: camera,
            bgColor: bgColor,
            guide: guide,
            pageLayout: pageLayout,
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

internal struct InkTileGrid {
    let origin: CGPoint
    let size: CGSize
    let tileSize: CGFloat
    let cols: Int
    let rows: Int

    init(origin: CGPoint, size: CGSize, tileSize: CGFloat = 384) {
        self.origin = origin
        self.size = size
        self.tileSize = max(64, tileSize)
        if size.width > 0, size.height > 0 {
            self.cols = max(1, Int(ceil(size.width / self.tileSize)))
            self.rows = max(1, Int(ceil(size.height / self.tileSize)))
        } else {
            self.cols = 0
            self.rows = 0
        }
    }

    func localRect(col: Int, row: Int) -> CGRect {
        let x = CGFloat(col) * tileSize
        let y = CGFloat(row) * tileSize
        let w = min(tileSize, max(0, size.width - x))
        let h = min(tileSize, max(0, size.height - y))
        return CGRect(x: x, y: y, width: w, height: h)
    }

    func worldRect(col: Int, row: Int, camera: CameraState) -> CGRect {
        let local = localRect(col: col, row: row)
        let zoom = max(0.05, camera.zoom)
        return CGRect(
            x: (origin.x + local.minX - camera.offset.x) / zoom,
            y: (origin.y + local.minY - camera.offset.y) / zoom,
            width: local.width / zoom,
            height: local.height / zoom
        )
    }

    func tileRange(
        forWorldRect worldRect: CGRect,
        camera: CameraState,
        padScreen: CGFloat = 2
    ) -> (cols: ClosedRange<Int>, rows: ClosedRange<Int>)? {
        guard cols > 0, rows > 0, !worldRect.isNull, !worldRect.isEmpty else { return nil }
        let zoom = max(0.05, camera.zoom)
        let localMinX = worldRect.minX * zoom + camera.offset.x - origin.x - padScreen
        let localMinY = worldRect.minY * zoom + camera.offset.y - origin.y - padScreen
        let localMaxX = worldRect.maxX * zoom + camera.offset.x - origin.x + padScreen
        let localMaxY = worldRect.maxY * zoom + camera.offset.y - origin.y + padScreen

        if localMaxX < 0 || localMaxY < 0 || localMinX > size.width || localMinY > size.height {
            return nil
        }

        let minCol = max(0, min(cols - 1, Int(floor(localMinX / tileSize))))
        let maxCol = max(0, min(cols - 1, Int(floor(localMaxX / tileSize))))
        let minRow = max(0, min(rows - 1, Int(floor(localMinY / tileSize))))
        let maxRow = max(0, min(rows - 1, Int(floor(localMaxY / tileSize))))
        guard minCol <= maxCol, minRow <= maxRow else { return nil }
        return (minCol...maxCol, minRow...maxRow)
    }
}

final class InkCanvasUIView: UIView, UIPencilInteractionDelegate, UITextViewDelegate {
    weak var coordinator: InkCanvasRepresentable.Coordinator?

    private var documentURL: URL?
    private var elements: [CanvasElement] = []
    private var elementsVersion: Int = -1
    private var camera = CameraState()
    private var bgColor: PaperBg = .warm
    private var guide: GuideType = .dots
    private var pageLayout: PageLayout = .infinite
    private var tool: ToolType = .pen
    private var colorHex: String = "#1E293B"
    private var strokeSize: CGFloat = 4.5
    private var pencilOnly: Bool = true
    private var isReadMode: Bool = false
    private var selectedIDs: Set<String> = []

    private enum Mode {
        case idle
        case pan(touch: UITouch, lastScreen: CGPoint)
        case pinch(t1: UITouch, t2: UITouch, lastMid: CGPoint, lastDist: CGFloat)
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
    private var activeDrawPageIndex: Int?
    private var lassoPoints: [CGPoint] = []
    private var eraserCursor: CGPoint?
    private var pathCache: [String: (key: PathCacheKey, path: CGPath)] = [:]

    // Image layer pool (viewport-culled, LOD-bucketed, async-decoded)
    private var imageElements: [ImageElement] = []
    private var imageLayers: [String: CALayer] = [:]
    private var imageLayerBuckets: [String: Int] = [:]
    private var imageLayerCacheIDs: [String: String] = [:]
    private var inflightImageDecodes: Set<String> = []

    // Overscanned GPU-transformed ink (tiled) & guides bitmap layers
    private var lastLayoutSize: CGSize = .zero
    private var inkOrigin: CGPoint = .zero
    private var inkOverscanSize: CGSize = .zero
    private var inkRenderedCamera = CameraState()
    private var inkTileGrid = InkTileGrid(origin: .zero, size: .zero, tileSize: 384)
    private var inkTileLayers: [CALayer] = []
    private var inkTileScratchContext: CGContext?
    private var inkTileScratchPixelSize: (width: Int, height: Int) = (0, 0)
    private var hiddenInkIDs: Set<String> = []
    private var pendingLocalCommitCount: Int = 0

    private var guidesOrigin: CGPoint = .zero
    private var guidesOverscanSize: CGSize = .zero
    private var guidesRenderedCamera = CameraState()

    internal var populatedInkTileCount: Int {
        inkTileLayers.filter { $0.contents != nil }.count
    }

    internal var totalInkTileCount: Int {
        inkTileLayers.count
    }

    // Live stroke incremental path cache
    private var liveStrokePrefixPath: CGMutablePath?
    private var liveStrokePrefixPointCount: Int = 0

    // Fast selection drag/scale preview state
    private var selectionPreviewBaseRect: CGRect = .zero
    private var selectedImageBaseFrames: [String: CGRect] = [:]
    private var selectedNonImageBaseBounds: CGRect?

    // GPU-composited layer stack (bottom -> top):
    // paper bg -> guidesLayer -> imageContainerLayer -> inkLayer -> selectionPreviewLayer -> liveStrokeLayer -> overlays
    private let guidesLayer = CALayer()
    private let guidesReplicatorX = CAReplicatorLayer()
    private let guidesReplicatorY = CAReplicatorLayer()
    private let guidesTileLayer = CALayer()
    private let imageContainerLayer = CALayer()
    private let imagePagesMaskLayer = CAShapeLayer()
    private let inkLayer = CALayer()
    private let selectionPreviewLayer = CALayer()
    private let liveStrokeLayer = CAShapeLayer()
    private let liveStrokeMaskLayer = CAShapeLayer()
    private let lassoOverlayLayer = CAShapeLayer()
    private let selectionBoxLayer = CAShapeLayer()
    private let selectionHandlesLayer = CAShapeLayer()
    private let eraserCursorLayer = CAShapeLayer()
    private let addPageButton = UIButton(type: .system)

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
        backgroundColor = pageLayout.isPaged ? bgColor.deskUIColor : bgColor.uiColor

        guidesLayer.anchorPoint = .zero
        guidesLayer.position = .zero
        guidesLayer.contentsGravity = .resize
        guidesReplicatorX.anchorPoint = .zero
        guidesReplicatorX.position = .zero
        guidesReplicatorX.isHidden = true
        guidesReplicatorY.anchorPoint = .zero
        guidesReplicatorY.position = .zero
        guidesTileLayer.anchorPoint = .zero
        guidesTileLayer.contentsGravity = .resize
        guidesReplicatorY.addSublayer(guidesTileLayer)
        guidesReplicatorX.addSublayer(guidesReplicatorY)
        guidesLayer.addSublayer(guidesReplicatorX)
        layer.addSublayer(guidesLayer)

        imagePagesMaskLayer.anchorPoint = .zero
        imagePagesMaskLayer.position = .zero
        imagePagesMaskLayer.fillColor = UIColor.black.cgColor
        imagePagesMaskLayer.strokeColor = nil

        imageContainerLayer.anchorPoint = .zero
        imageContainerLayer.position = .zero
        layer.addSublayer(imageContainerLayer)

        inkLayer.anchorPoint = .zero
        inkLayer.position = .zero
        inkLayer.contentsGravity = .resize
        layer.addSublayer(inkLayer)

        selectionPreviewLayer.anchorPoint = .zero
        selectionPreviewLayer.position = .zero
        selectionPreviewLayer.isHidden = true
        layer.addSublayer(selectionPreviewLayer)

        liveStrokeMaskLayer.anchorPoint = .zero
        liveStrokeMaskLayer.position = .zero
        liveStrokeMaskLayer.fillColor = UIColor.black.cgColor
        liveStrokeMaskLayer.strokeColor = nil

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

        var addConfig = UIButton.Configuration.filled()
        addConfig.image = UIImage(systemName: "plus")
        addConfig.title = "Add Page"
        addConfig.imagePadding = 6
        addConfig.cornerStyle = .capsule
        addConfig.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 13, weight: .semibold)
            return out
        }
        addPageButton.configuration = addConfig
        addPageButton.bounds = CGRect(x: 0, y: 0, width: 136, height: 36)
        addPageButton.center = .zero
        addPageButton.layer.shadowColor = UIColor.black.cgColor
        addPageButton.layer.shadowOpacity = 0.14
        addPageButton.layer.shadowRadius = 6
        addPageButton.layer.shadowOffset = CGSize(width: 0, height: 2)
        addPageButton.layer.shadowPath = UIBezierPath(roundedRect: addPageButton.bounds, cornerRadius: 18).cgPath
        addPageButton.addTarget(self, action: #selector(handleAddPageTap), for: .touchUpInside)
        addPageButton.isHidden = true
        addSubview(addPageButton)
        updateAddPageButtonAppearance()

        applyCameraTransformToGPULayers()

        let pencilInteraction = UIPencilInteraction()
        pencilInteraction.delegate = self
        addInteraction(pencilInteraction)
    }

    @objc private func handleAddPageTap() {
        coordinator?.parent.onAddPage()
    }

    private func updateAddPageButtonAppearance() {
        guard var config = addPageButton.configuration else { return }
        config.baseBackgroundColor = bgColor.isDark
            ? UIColor(white: 0.18, alpha: 0.96)
            : UIColor(white: 1.0, alpha: 0.96)
        config.baseForegroundColor = bgColor.isDark ? .white : UIColor(red: 30/255, green: 41/255, blue: 59/255, alpha: 1)
        addPageButton.configuration = config
    }

    private func updateAddPageButtonFrame() {
        guard pageLayout.isPaged, !isReadMode, bounds.width > 0, bounds.height > 0 else {
            if !addPageButton.isHidden {
                addPageButton.isHidden = true
            }
            return
        }
        let btnW: CGFloat = 136
        let btnH: CGFloat = 36
        let centerX = pageLayout.pageWidth * 0.5 * camera.zoom + camera.offset.x
        let topY = pageLayout.totalHeight * camera.zoom + camera.offset.y + 18
        let targetFrame = CGRect(x: centerX - btnW * 0.5, y: topY, width: btnW, height: btnH)
        guard targetFrame.intersects(bounds.insetBy(dx: -40, dy: -40)) else {
            if !addPageButton.isHidden {
                addPageButton.isHidden = true
            }
            return
        }
        addPageButton.transform = CGAffineTransform(translationX: centerX, y: topY + btnH * 0.5)
        if addPageButton.isHidden {
            addPageButton.isHidden = false
        }
    }

    private func updateImagePagesMask() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if pageLayout.isPaged && !imageElements.isEmpty {
            let path = CGMutablePath()
            for i in 0..<max(1, pageLayout.pageCount) {
                path.addPath(UIBezierPath(roundedRect: pageLayout.pageRect(for: i), cornerRadius: 4).cgPath)
            }
            imagePagesMaskLayer.path = path
            imageContainerLayer.mask = imagePagesMaskLayer
        } else {
            imagePagesMaskLayer.path = nil
            imageContainerLayer.mask = nil
        }
        CATransaction.commit()
    }

    private func setLiveStrokeMask(for pageIndex: Int?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if pageLayout.isPaged, let pageIndex {
            liveStrokeMaskLayer.path = UIBezierPath(roundedRect: pageLayout.pageRect(for: pageIndex), cornerRadius: 4).cgPath
            liveStrokeLayer.mask = liveStrokeMaskLayer
        } else {
            liveStrokeMaskLayer.path = nil
            liveStrokeLayer.mask = nil
        }
        CATransaction.commit()
    }

    private func clampWorldPoint(_ pt: CGPoint, toPage index: Int, insetDx: CGFloat, insetDy: CGFloat) -> CGPoint {
        let rect = pageLayout.pageRect(for: index).insetBy(dx: insetDx, dy: insetDy)
        return CGPoint(
            x: min(max(pt.x, rect.minX), rect.maxX),
            y: min(max(pt.y, rect.minY), rect.maxY)
        )
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }

        let scale = currentScreenScale()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        lassoOverlayLayer.contentsScale = scale
        selectionBoxLayer.contentsScale = scale
        selectionHandlesLayer.contentsScale = scale
        eraserCursorLayer.contentsScale = scale
        CATransaction.commit()
        updateLiveStrokeContentsScale()
        updateAddPageButtonFrame()

        guard bounds.size != lastLayoutSize else { return }
        lastLayoutSize = bounds.size
        rerenderGuidesLayer()
        rerenderInkLayer()
        updateVisibleImageLayers()
        updateSelectionOverlay()
    }

    func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
        guard !isReadMode else { return }
        coordinator?.parent.onPencilDoubleTap()
    }

    func syncFromSwiftUI(
        documentURL: URL?,
        elements: [CanvasElement],
        elementsVersion: Int,
        camera: CameraState,
        bgColor: PaperBg,
        guide: GuideType,
        pageLayout: PageLayout,
        tool: ToolType,
        colorHex: String,
        strokeSize: CGFloat,
        pencilOnly: Bool,
        isReadMode: Bool,
        selectedIDs: Set<String>
    ) {
        let documentChanged = self.documentURL?.standardizedFileURL != documentURL?.standardizedFileURL
        let previousElementsVersion = self.elementsVersion
        let elementsChanged = previousElementsVersion != elementsVersion
        let bgChanged = self.bgColor != bgColor
        let guideChanged = self.guide != guide
        let layoutChanged = self.pageLayout != pageLayout
        let isReadModeChanged = self.isReadMode != isReadMode
        let selectionChanged = self.selectedIDs != selectedIDs
        var cameraChanged = false

        if documentChanged {
            discardTextEditorIfActive()
            pendingLocalCommitCount = 0
            pathCache.removeAll(keepingCapacity: true)
            draftElement = nil
            workingElements = nil
            activeDrawPageIndex = nil
            mode = .idle
            setLiveStrokeMask(for: nil)
            updateLiveStrokeLayer()
            clearSelectionPreview()
        } else if isReadModeChanged && isReadMode {
            commitTextEditorIfActive()
        }

        self.documentURL = documentURL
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
        self.pageLayout = pageLayout
        self.tool = tool
        self.colorHex = colorHex
        self.strokeSize = strokeSize
        self.pencilOnly = pencilOnly
        self.isReadMode = isReadMode
        self.selectedIDs = selectedIDs

        if bgChanged || layoutChanged {
            backgroundColor = pageLayout.isPaged ? bgColor.deskUIColor : bgColor.uiColor
            updateAddPageButtonAppearance()
        }
        var needsImageMaskUpdate = layoutChanged
        if cameraChanged {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let t = CGAffineTransform(translationX: camera.offset.x, y: camera.offset.y)
                .scaledBy(x: camera.zoom, y: camera.zoom)
            imageContainerLayer.setAffineTransform(t)
            liveStrokeLayer.setAffineTransform(t)
            CATransaction.commit()
            updateLiveStrokeContentsScale()
        }
        if bgChanged || guideChanged || cameraChanged || layoutChanged {
            rerenderGuidesLayer()
        }
        if elementsChanged {
            let isLocalEcho = pendingLocalCommitCount > 0
                && elementsVersion == previousElementsVersion &+ pendingLocalCommitCount
            pendingLocalCommitCount = 0

            if !isLocalEcho || pathCache.count > elements.count + 64 {
                let validIDs = Set(elements.map { $0.id })
                pathCache = pathCache.filter { validIDs.contains($0.key) }
            }
            let hadImages = !imageElements.isEmpty
            imageElements = elements.compactMap { el in
                if case .image(let img) = el { return img }
                return nil
            }
            if hadImages != !imageElements.isEmpty {
                needsImageMaskUpdate = true
            }
            if needsImageMaskUpdate {
                updateImagePagesMask()
            }
            updateVisibleImageLayers()
            if !isLocalEcho || bgChanged || cameraChanged || layoutChanged {
                rerenderInkLayer()
            }
            updateSelectionOverlay()
        } else {
            if needsImageMaskUpdate {
                updateImagePagesMask()
            }
            if bgChanged || selectionChanged || cameraChanged || layoutChanged {
                if bgChanged || cameraChanged || layoutChanged {
                    rerenderInkLayer()
                }
                if cameraChanged {
                    updateVisibleImageLayers()
                }
                updateSelectionOverlay()
            }
        }
        if layoutChanged || bgChanged || cameraChanged || isReadModeChanged {
            updateAddPageButtonFrame()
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

    private func currentScreenScale() -> CGFloat {
        max(1.0, window?.screen.scale ?? traitCollection.displayScale)
    }

    private func updateLiveStrokeContentsScale() {
        let targetScale = min(6.0, currentScreenScale() * max(1.0, camera.zoom))
        if abs(liveStrokeLayer.contentsScale - targetScale) > 0.05 {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            liveStrokeLayer.contentsScale = targetScale
            CATransaction.commit()
        }
    }

    private func makeBitmapContext(size: CGSize, scale: CGFloat) -> (CGContext, Int, Int)? {
        let pixelW = max(1, Int(ceil(size.width * scale)))
        let pixelH = max(1, Int(ceil(size.height * scale)))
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
        ) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(pixelH))
        ctx.scaleBy(x: scale, y: -scale)
        return (ctx, pixelW, pixelH)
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
        applyGuidesTransform(allowOverscanRerender: true)
        updateAddPageButtonFrame()
    }

    private func positiveMod(_ a: CGFloat, _ m: CGFloat) -> CGFloat {
        guard m > 0 else { return 0 }
        let r = a.truncatingRemainder(dividingBy: m)
        return r < 0 ? r + m : r
    }

    private func rerenderGuidesLayer() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        if guide == .none && !pageLayout.isPaged {
            guidesOverscanSize = .zero
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            guidesLayer.isHidden = true
            guidesLayer.contents = nil
            guidesReplicatorX.isHidden = true
            guidesTileLayer.contents = nil
            CATransaction.commit()
            return
        }

        let padX = ceil(bounds.width * 0.20)
        let padY = ceil(bounds.height * 0.20)
        let origin = CGPoint(x: -padX, y: -padY)
        let overscanSize = CGSize(width: bounds.width + padX * 2, height: bounds.height + padY * 2)
        let scale = currentScreenScale()

        let guideColor = bgColor.isDark
            ? UIColor(white: 1.0, alpha: 0.11).cgColor
            : UIColor(red: 15/255, green: 23/255, blue: 42/255, alpha: 0.11).cgColor

        if pageLayout.isPaged {
            guard let created = makeBitmapContext(size: overscanSize, scale: scale) else { return }
            let ctx = created.0

            ctx.saveGState()
            ctx.translateBy(x: camera.offset.x - origin.x, y: camera.offset.y - origin.y)
            ctx.scaleBy(x: camera.zoom, y: camera.zoom)

            let viewWorld = CGRect(
                x: (origin.x - camera.offset.x) / camera.zoom,
                y: (origin.y - camera.offset.y) / camera.zoom,
                width: overscanSize.width / camera.zoom,
                height: overscanSize.height / camera.zoom
            ).insetBy(dx: -24, dy: -24)

            let count = max(1, pageLayout.pageCount)
            var step: CGFloat = (guide == .ruled) ? 40 : 32
            while step * camera.zoom < 14 {
                step *= 2
            }

            let shadowOuterCG = UIColor.black.withAlphaComponent(bgColor.isDark ? 0.22 : 0.045).cgColor
            let shadowInnerCG = UIColor.black.withAlphaComponent(bgColor.isDark ? 0.30 : 0.065).cgColor
            let shadowPadOuter = 4.0 / camera.zoom
            let shadowPadInner = 1.5 / camera.zoom
            let shadowOffsetY = 2.0 / camera.zoom
            let borderWidth = max(0.75, 1.0 / camera.zoom)
            let pageFillCG = bgColor.uiColor.cgColor
            let borderCG = bgColor.pageBorderUIColor.cgColor

            for pageIdx in 0..<count {
                let rect = pageLayout.pageRect(for: pageIdx)
                guard rect.intersects(viewWorld) else { continue }
                let rounded = UIBezierPath(roundedRect: rect, cornerRadius: 4).cgPath

                let outerShadowRect = rect
                    .offsetBy(dx: 0, dy: shadowOffsetY)
                    .insetBy(dx: -shadowPadOuter, dy: -shadowPadOuter)
                ctx.setFillColor(shadowOuterCG)
                ctx.addPath(UIBezierPath(roundedRect: outerShadowRect, cornerRadius: 4 + shadowPadOuter).cgPath)
                ctx.fillPath()

                let innerShadowRect = rect
                    .offsetBy(dx: 0, dy: shadowOffsetY * 0.5)
                    .insetBy(dx: -shadowPadInner, dy: -shadowPadInner)
                ctx.setFillColor(shadowInnerCG)
                ctx.addPath(UIBezierPath(roundedRect: innerShadowRect, cornerRadius: 4 + shadowPadInner).cgPath)
                ctx.fillPath()

                ctx.setFillColor(pageFillCG)
                ctx.addPath(rounded)
                ctx.fillPath()

                if guide != .none {
                    ctx.saveGState()
                    ctx.clip(to: rect)
                    ctx.setFillColor(guideColor)
                    ctx.setStrokeColor(guideColor)
                    ctx.setLineWidth(max(0.75, 1.0 / camera.zoom))

                    let vis = rect.intersection(viewWorld)
                    switch guide {
                    case .dots:
                        let r = max(1.1 / camera.zoom, 1.25)
                        let firstCol = max(0, Int(floor((vis.minX - (rect.minX + 16)) / step)))
                        let firstRow = max(0, Int(floor((vis.minY - (rect.minY + 16)) / step)))
                        let startX = rect.minX + 16 + CGFloat(firstCol) * step
                        let startY = rect.minY + 16 + CGFloat(firstRow) * step
                        let maxX = min(rect.maxX, vis.maxX + step)
                        let maxY = min(rect.maxY, vis.maxY + step)
                        let estCols = max(0, Int(ceil((maxX - startX) / step))) + 1
                        let estRows = max(0, Int(ceil((maxY - startY) / step))) + 1
                        var rects: [CGRect] = []
                        rects.reserveCapacity(estCols * estRows)
                        var x = startX
                        while x < maxX {
                            var y = startY
                            while y < maxY {
                                rects.append(CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
                                y += step
                            }
                            x += step
                        }
                        if !rects.isEmpty {
                            ctx.fill(rects)
                        }

                    case .grid:
                        ctx.beginPath()
                        let firstCol = max(1, Int(floor((vis.minX - rect.minX) / step)))
                        var x = rect.minX + CGFloat(firstCol) * step
                        let maxX = min(rect.maxX, vis.maxX + step)
                        while x < maxX {
                            ctx.move(to: CGPoint(x: x, y: max(rect.minY, vis.minY)))
                            ctx.addLine(to: CGPoint(x: x, y: min(rect.maxY, vis.maxY)))
                            x += step
                        }
                        let firstRow = max(1, Int(floor((vis.minY - rect.minY) / step)))
                        var y = rect.minY + CGFloat(firstRow) * step
                        let maxY = min(rect.maxY, vis.maxY + step)
                        while y < maxY {
                            ctx.move(to: CGPoint(x: max(rect.minX, vis.minX), y: y))
                            ctx.addLine(to: CGPoint(x: min(rect.maxX, vis.maxX), y: y))
                            y += step
                        }
                        ctx.strokePath()

                    case .ruled:
                        ctx.beginPath()
                        let firstRow = max(1, Int(floor((vis.minY - rect.minY) / step)))
                        var y = rect.minY + CGFloat(firstRow) * step
                        let maxY = min(rect.maxY, vis.maxY + step)
                        while y < maxY {
                            ctx.move(to: CGPoint(x: max(rect.minX, vis.minX), y: y))
                            ctx.addLine(to: CGPoint(x: min(rect.maxX, vis.maxX), y: y))
                            y += step
                        }
                        ctx.strokePath()

                    case .none:
                        break
                    }
                    ctx.restoreGState()
                }

                ctx.saveGState()
                ctx.setStrokeColor(borderCG)
                ctx.setLineWidth(borderWidth)
                ctx.addPath(rounded)
                ctx.strokePath()
                ctx.restoreGState()

                if count > 1 && camera.zoom >= 0.35 {
                    let labelFont = UIFont.monospacedDigitSystemFont(ofSize: 11 / camera.zoom, weight: .medium)
                    let labelColor = bgColor.isDark
                        ? UIColor(white: 1.0, alpha: 0.35)
                        : UIColor(white: 0.0, alpha: 0.35)
                    let labelStr = "\(pageIdx + 1) / \(count)" as NSString
                    let attrs: [NSAttributedString.Key: Any] = [.font: labelFont, .foregroundColor: labelColor]
                    let size = labelStr.size(withAttributes: attrs)
                    UIGraphicsPushContext(ctx)
                    labelStr.draw(
                        at: CGPoint(x: rect.maxX - size.width - 4 / camera.zoom, y: rect.maxY + 4 / camera.zoom),
                        withAttributes: attrs
                    )
                    UIGraphicsPopContext()
                }
            }

            ctx.restoreGState()

            let snapshot = ctx.makeImage()
            guidesOrigin = origin
            guidesOverscanSize = overscanSize
            guidesRenderedCamera = camera

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            guidesLayer.isHidden = false
            guidesLayer.masksToBounds = false
            guidesLayer.contentsScale = scale
            guidesLayer.contents = snapshot
            guidesLayer.setAffineTransform(.identity)
            guidesLayer.bounds = CGRect(origin: .zero, size: overscanSize)
            guidesLayer.position = origin
            guidesReplicatorX.isHidden = true
            guidesTileLayer.contents = nil
            CATransaction.commit()
        } else {
            var step: CGFloat = (guide == .ruled) ? 40 : 32
            while step * camera.zoom < 14 {
                step *= 2
            }
            let tileSize = step * camera.zoom
            let cells = max(1, Int(round(256.0 / tileSize)))
            let blockSize = CGFloat(cells) * tileSize

            guard let created = makeBitmapContext(size: CGSize(width: blockSize, height: blockSize), scale: scale) else {
                return
            }
            let ctx = created.0
            ctx.saveGState()
            ctx.setFillColor(guideColor)
            ctx.setStrokeColor(guideColor)
            ctx.setLineWidth(1.0)

            switch guide {
            case .dots:
                let r = max(1.1, 1.3 * camera.zoom)
                if r <= 1.6 {
                    var rects: [CGRect] = []
                    rects.reserveCapacity(cells * cells)
                    for ix in 0..<cells {
                        let x = (CGFloat(ix) + 0.5) * tileSize
                        for iy in 0..<cells {
                            let y = (CGFloat(iy) + 0.5) * tileSize
                            rects.append(CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
                        }
                    }
                    ctx.fill(rects)
                } else {
                    let dotsPath = CGMutablePath()
                    for ix in 0..<cells {
                        let x = (CGFloat(ix) + 0.5) * tileSize
                        for iy in 0..<cells {
                            let y = (CGFloat(iy) + 0.5) * tileSize
                            dotsPath.addEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
                        }
                    }
                    ctx.addPath(dotsPath)
                    ctx.fillPath()
                }

            case .grid:
                ctx.beginPath()
                for ix in 0..<cells {
                    let x = (CGFloat(ix) + 0.5) * tileSize
                    ctx.move(to: CGPoint(x: x, y: 0))
                    ctx.addLine(to: CGPoint(x: x, y: blockSize))
                }
                for iy in 0..<cells {
                    let y = (CGFloat(iy) + 0.5) * tileSize
                    ctx.move(to: CGPoint(x: 0, y: y))
                    ctx.addLine(to: CGPoint(x: blockSize, y: y))
                }
                ctx.strokePath()

            case .ruled:
                ctx.beginPath()
                for iy in 0..<cells {
                    let y = (CGFloat(iy) + 0.5) * tileSize
                    ctx.move(to: CGPoint(x: 0, y: y))
                    ctx.addLine(to: CGPoint(x: blockSize, y: y))
                }
                ctx.strokePath()

            case .none:
                break
            }

            ctx.restoreGState()
            let blockImage = ctx.makeImage()

            let modX = positiveMod(camera.offset.x - origin.x, tileSize)
            let modY = positiveMod(camera.offset.y - origin.y, tileSize)
            var tileOriginX = modX - tileSize * 0.5
            if tileOriginX > 0 { tileOriginX -= tileSize }
            var tileOriginY = modY - tileSize * 0.5
            if tileOriginY > 0 { tileOriginY -= tileSize }

            let countX = max(1, Int(ceil((overscanSize.width - tileOriginX) / blockSize)))
            let countY = max(1, Int(ceil((overscanSize.height - tileOriginY) / blockSize)))

            guidesOrigin = origin
            guidesOverscanSize = overscanSize
            guidesRenderedCamera = camera

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            guidesLayer.isHidden = false
            guidesLayer.masksToBounds = true
            guidesLayer.contents = nil
            guidesLayer.setAffineTransform(.identity)
            guidesLayer.bounds = CGRect(origin: .zero, size: overscanSize)
            guidesLayer.position = origin

            guidesReplicatorX.isHidden = false
            guidesReplicatorX.bounds = CGRect(origin: .zero, size: overscanSize)
            guidesReplicatorX.instanceCount = countX
            guidesReplicatorX.instanceTransform = CATransform3DMakeTranslation(blockSize, 0, 0)

            guidesReplicatorY.bounds = CGRect(origin: .zero, size: overscanSize)
            guidesReplicatorY.instanceCount = countY
            guidesReplicatorY.instanceTransform = CATransform3DMakeTranslation(0, blockSize, 0)

            guidesTileLayer.contentsScale = scale
            guidesTileLayer.contents = blockImage
            guidesTileLayer.bounds = CGRect(x: 0, y: 0, width: blockSize, height: blockSize)
            guidesTileLayer.position = CGPoint(x: tileOriginX, y: tileOriginY)
            CATransaction.commit()
        }
    }

    private func applyGuidesTransform(allowOverscanRerender: Bool) {
        guard (guide != .none || pageLayout.isPaged), bounds.width > 0, bounds.height > 0,
              guidesOverscanSize.width > 0, guidesOverscanSize.height > 0 else { return }

        let scale = camera.zoom / guidesRenderedCamera.zoom
        let tx = camera.offset.x - guidesOrigin.x - (guidesRenderedCamera.offset.x - guidesOrigin.x) * scale
        let ty = camera.offset.y - guidesOrigin.y - (guidesRenderedCamera.offset.y - guidesOrigin.y) * scale
        let coveredRect = CGRect(
            x: guidesOrigin.x + tx,
            y: guidesOrigin.y + ty,
            width: guidesOverscanSize.width * scale,
            height: guidesOverscanSize.height * scale
        )

        if allowOverscanRerender && (scale > 1.5 || scale < 0.65 || !coveredRect.contains(bounds)) {
            rerenderGuidesLayer()
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            guidesLayer.setAffineTransform(
                CGAffineTransform(translationX: tx, y: ty).scaledBy(x: scale, y: scale)
            )
            CATransaction.commit()
        }
    }

    private func syncInkTileLayers(for grid: InkTileGrid) {
        let needed = grid.cols * grid.rows
        while inkTileLayers.count < needed {
            let tile = CALayer()
            tile.anchorPoint = .zero
            tile.contentsGravity = .resize
            inkLayer.addSublayer(tile)
            inkTileLayers.append(tile)
        }
        while inkTileLayers.count > needed {
            let removed = inkTileLayers.removeLast()
            removed.contents = nil
            removed.removeFromSuperlayer()
        }
        for row in 0..<grid.rows {
            for col in 0..<grid.cols {
                let rect = grid.localRect(col: col, row: row)
                let tile = inkTileLayers[row * grid.cols + col]
                tile.bounds = CGRect(origin: .zero, size: rect.size)
                tile.position = rect.origin
            }
        }
    }

    private func renderInkTiles(
        cols colRange: ClosedRange<Int>,
        rows rowRange: ClosedRange<Int>,
        scale: CGFloat
    ) {
        let grid = inkTileGrid
        guard grid.cols > 0, grid.rows > 0 else { return }

        let zoom = max(0.05, inkRenderedCamera.zoom)
        let padWorld = 4.0 / zoom
        let activeList = workingElements ?? elements
        let isPaged = pageLayout.isPaged
        let pageCount = max(1, pageLayout.pageCount)

        let fullTilePixelW = max(1, Int(ceil(grid.tileSize * scale)))
        let fullTilePixelH = max(1, Int(ceil(grid.tileSize * scale)))

        for row in rowRange {
            for col in colRange {
                let tileLocal = grid.localRect(col: col, row: row)
                let tileLayer = inkTileLayers[row * grid.cols + col]
                guard tileLocal.width > 0, tileLocal.height > 0 else {
                    tileLayer.contents = nil
                    continue
                }

                let tileWorld = grid.worldRect(col: col, row: row, camera: inkRenderedCamera)
                    .insetBy(dx: -padWorld, dy: -padWorld)

                var intersecting: [CanvasElement] = []
                for el in activeList {
                    if case .image = el { continue }
                    if el.id == editingTextID { continue }
                    if hiddenInkIDs.contains(el.id) { continue }
                    if el.bounds.intersects(tileWorld) {
                        intersecting.append(el)
                    }
                }

                guard !intersecting.isEmpty else {
                    tileLayer.contents = nil
                    continue
                }

                let isFullTile = abs(tileLocal.width - grid.tileSize) < 0.01 && abs(tileLocal.height - grid.tileSize) < 0.01
                let ctx: CGContext
                if isFullTile {
                    if inkTileScratchContext == nil || inkTileScratchPixelSize != (fullTilePixelW, fullTilePixelH) {
                        if let created = makeBitmapContext(size: tileLocal.size, scale: scale) {
                            inkTileScratchContext = created.0
                            inkTileScratchPixelSize = (created.1, created.2)
                        } else {
                            inkTileScratchContext = nil
                            inkTileScratchPixelSize = (0, 0)
                        }
                    }
                    guard let scratch = inkTileScratchContext else { continue }
                    scratch.clear(CGRect(origin: .zero, size: tileLocal.size))
                    ctx = scratch
                } else {
                    guard let created = makeBitmapContext(size: tileLocal.size, scale: scale) else { continue }
                    ctx = created.0
                }

                ctx.saveGState()
                ctx.translateBy(
                    x: inkRenderedCamera.offset.x - inkOrigin.x - tileLocal.minX,
                    y: inkRenderedCamera.offset.y - inkOrigin.y - tileLocal.minY
                )
                ctx.scaleBy(x: inkRenderedCamera.zoom, y: inkRenderedCamera.zoom)

                if isPaged {
                    var buckets = Array(repeating: [CanvasElement](), count: pageCount)
                    for el in intersecting {
                        let ownerIdx = PageOperations.ownerPageIndex(for: el, in: pageLayout)
                        buckets[ownerIdx].append(el)
                    }
                    for pageIdx in 0..<pageCount {
                        let pageEls = buckets[pageIdx]
                        guard !pageEls.isEmpty else { continue }
                        let pageRect = pageLayout.pageRect(for: pageIdx)
                        guard pageRect.intersects(tileWorld) else { continue }
                        ctx.saveGState()
                        ctx.clip(to: pageRect)
                        for el in pageEls {
                            drawElement(ctx, el)
                        }
                        ctx.restoreGState()
                    }
                } else {
                    for el in intersecting {
                        drawElement(ctx, el)
                    }
                }

                ctx.restoreGState()

                tileLayer.contentsScale = scale
                tileLayer.contents = ctx.makeImage()
            }
        }
    }

    private func rerenderInkLayer(alsoClearLiveStroke: Bool = false) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let padX = ceil(bounds.width * 0.20)
        let padY = ceil(bounds.height * 0.20)
        let origin = CGPoint(x: -padX, y: -padY)
        let overscanSize = CGSize(width: bounds.width + padX * 2, height: bounds.height + padY * 2)
        let scale = currentScreenScale()
        let grid = InkTileGrid(origin: origin, size: overscanSize, tileSize: 384)

        inkOrigin = origin
        inkOverscanSize = overscanSize
        inkRenderedCamera = camera
        inkTileGrid = grid

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        inkLayer.contents = nil
        inkLayer.setAffineTransform(.identity)
        inkLayer.bounds = CGRect(origin: .zero, size: overscanSize)
        inkLayer.position = origin
        syncInkTileLayers(for: grid)
        if grid.cols > 0, grid.rows > 0 {
            renderInkTiles(cols: 0...(grid.cols - 1), rows: 0...(grid.rows - 1), scale: scale)
        }
        if alsoClearLiveStroke {
            liveStrokePrefixPath = nil
            liveStrokePrefixPointCount = 0
            liveStrokeLayer.path = nil
        }
        CATransaction.commit()
    }

    private func rerenderInkTiles(inWorldRect dirtyRect: CGRect, alsoClearLiveStroke: Bool = false) {
        if abs(inkRenderedCamera.zoom - camera.zoom) < 0.0001,
           inkTileGrid.cols > 0,
           inkTileGrid.rows > 0,
           let range = inkTileGrid.tileRange(forWorldRect: dirtyRect, camera: inkRenderedCamera) {
            let scale = currentScreenScale()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            renderInkTiles(cols: range.cols, rows: range.rows, scale: scale)
            if alsoClearLiveStroke {
                liveStrokePrefixPath = nil
                liveStrokePrefixPointCount = 0
                liveStrokeLayer.path = nil
            }
            CATransaction.commit()
            return
        }

        rerenderInkLayer(alsoClearLiveStroke: alsoClearLiveStroke)
    }

    private func stampCommittedElementAndClearLiveStroke(_ el: CanvasElement) {
        if hiddenInkIDs.isEmpty {
            rerenderInkTiles(inWorldRect: el.bounds, alsoClearLiveStroke: true)
        } else {
            rerenderInkLayer(alsoClearLiveStroke: true)
        }
    }

    private func applyInkCameraTransform(allowOverscanRerender: Bool) {
        guard bounds.width > 0, bounds.height > 0,
              inkOverscanSize.width > 0, inkOverscanSize.height > 0 else { return }

        let scale = camera.zoom / inkRenderedCamera.zoom
        let tx = camera.offset.x - inkOrigin.x - (inkRenderedCamera.offset.x - inkOrigin.x) * scale
        let ty = camera.offset.y - inkOrigin.y - (inkRenderedCamera.offset.y - inkOrigin.y) * scale
        let coveredRect = CGRect(
            x: inkOrigin.x + tx,
            y: inkOrigin.y + ty,
            width: inkOverscanSize.width * scale,
            height: inkOverscanSize.height * scale
        )

        if allowOverscanRerender && (scale > 1.75 || scale < 0.55 || !coveredRect.contains(bounds)) {
            rerenderInkLayer()
            updateVisibleImageLayers()
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            inkLayer.setAffineTransform(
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
        for (idx, img) in imageElements.enumerated() {
            guard img.frame.intersects(visibleWorld) else { continue }
            activeIDs.insert(img.id)

            let screenMaxPx = max(img.frame.width, img.frame.height) * camera.zoom * screenScale
            let desiredBucket = ImageProcessor.bucket(forScreenMaxPixels: screenMaxPx)
            let cacheKey = ImageProcessor.cacheID(for: img.id, base64: img.base64Data)
            let contentChanged = imageLayerCacheIDs[img.id] != cacheKey
            imageLayerCacheIDs[img.id] = cacheKey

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
            layer.zPosition = CGFloat(idx)

            if !contentChanged, imageLayerBuckets[img.id] == desiredBucket, layer.contents != nil {
                continue
            }
            if contentChanged {
                layer.contents = nil
                layer.backgroundColor = placeholderCG
                imageLayerBuckets.removeValue(forKey: img.id)
            }

            if let cached = ImageProcessor.cachedImage(id: cacheKey, bucket: desiredBucket) {
                layer.contents = cached.cgImage
                layer.backgroundColor = nil
                imageLayerBuckets[img.id] = desiredBucket
            } else {
                if layer.contents == nil, let fallback = ImageProcessor.bestCachedImage(id: cacheKey) {
                    layer.contents = fallback.image.cgImage
                    layer.backgroundColor = nil
                    imageLayerBuckets[img.id] = fallback.bucket
                }

                let jobKey = "\(cacheKey)@\(desiredBucket)"
                if !inflightImageDecodes.contains(jobKey) {
                    inflightImageDecodes.insert(jobKey)
                    let imgID = img.id
                    let b64 = img.base64Data
                    ImageProcessor.decodeQueue.async { [weak self] in
                        let decoded = ImageProcessor.decodeThumbnail(base64: b64, maxPixelSize: desiredBucket)
                        if let decoded {
                            ImageProcessor.storeImage(decoded, id: cacheKey, bucket: desiredBucket)
                        }
                        DispatchQueue.main.async {
                            guard let self else { return }
                            self.inflightImageDecodes.remove(jobKey)
                            guard self.imageLayerCacheIDs[imgID] == cacheKey,
                                  let targetLayer = self.imageLayers[imgID],
                                  let decoded else { return }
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
            imageLayerCacheIDs.removeValue(forKey: id)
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
        rerenderInkLayer()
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
            rerenderInkLayer()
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
                let newCenter = CGPoint(
                    x: origin.x + (f.midX - origin.x) * sx,
                    y: origin.y + (f.midY - origin.y) * sy
                )
                let newW = max(24, f.width * uniform)
                let newH = max(24, f.height * uniform)
                let scaled = CGRect(
                    x: newCenter.x - newW * 0.5,
                    y: newCenter.y - newH * 0.5,
                    width: newW,
                    height: newH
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

    internal var isEditingText: Bool {
        textView != nil
    }

    internal var textEditorFrame: CGRect? {
        textView?.frame
    }

    private func clampedTextViewFrame(_ frame: CGRect) -> CGRect {
        guard bounds.width > 0, bounds.height > 0 else { return frame }
        let margin: CGFloat = 8
        let maxW = max(80, bounds.width - margin * 2)
        let maxH = max(56, bounds.height - margin * 2)
        var out = frame
        out.size.width = min(out.width, maxW)
        out.size.height = min(out.height, maxH)
        out.origin.x = min(max(margin, out.origin.x), max(margin, bounds.width - out.width - margin))
        out.origin.y = min(max(margin, out.origin.y), max(margin, bounds.height - out.height - margin))
        return out
    }

    internal func beginTextEditing(id: String?, origin: CGPoint, initialText: String, fontSize: CGFloat, colorHex: String) {
        commitTextEditorIfActive()

        let tv = UITextView()
        let screenOrigin = CGPoint(
            x: origin.x * camera.zoom + camera.offset.x,
            y: origin.y * camera.zoom + camera.offset.y
        )
        let scaledSize = max(12, fontSize * camera.zoom)
        tv.frame = clampedTextViewFrame(
            CGRect(x: screenOrigin.x, y: screenOrigin.y, width: 280, height: max(56, scaledSize * 2.2))
        )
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
        rerenderInkLayer()
    }

    @objc private func handleTextDoneTap() {
        commitTextEditorIfActive()
    }

    func textViewDidChange(_ textView: UITextView) {
        let fitting = textView.sizeThatFits(CGSize(width: 420, height: CGFloat.greatestFiniteMagnitude))
        var frame = textView.frame
        frame.size.width = max(220, min(420, fitting.width + 20))
        frame.size.height = max(56, fitting.height + 12)
        textView.frame = clampedTextViewFrame(frame)
    }

    func textViewDidEndEditing(_ textView: UITextView) {
        commitTextEditorIfActive()
    }

    internal func discardTextEditorIfActive() {
        guard let tv = textView else { return }
        textView = nil
        editingTextID = nil
        tv.resignFirstResponder()
        tv.removeFromSuperview()
    }

    internal func commitTextEditorIfActive() {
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
                self.elements = next
                pendingLocalCommitCount += 1
                rerenderInkLayer()
                coordinator?.parent.onCommitElements(next)
                return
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
            self.elements = next
            pendingLocalCommitCount += 1
            rerenderInkLayer()
            coordinator?.parent.onCommitElements(next)
            return
        } else {
            var newText = TextElement(
                id: ShortID.generate(),
                text: trimmed,
                origin: editingTextWorldOrigin,
                fontSize: editingTextFontSize,
                colorHex: editingTextColorHex,
                bounds: .zero
            )
            newText.bounds = Geometry.computeTextBounds(newText)
            next.append(.text(newText))
            self.elements = next
            pendingLocalCommitCount += 1
            rerenderInkLayer()
            coordinator?.parent.onCommitElements(next)
            return
        }
        self.elements = next
        rerenderInkLayer()
    }

    // MARK: - Touch Handling (240Hz Coalesced Apple Pencil + 2-Finger Pinch/Pan)

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if textView != nil {
            commitTextEditorIfActive()
            return
        }

        // Ignore palm / finger touches while actively drawing/erasing/lassoing with Apple Pencil
        switch mode {
        case .drawStroke(let activeTouch, _, _, _),
             .drawShape(let activeTouch, _, _),
             .erase(let activeTouch, _, _, _),
             .lassoDraw(let activeTouch, _):
            if activeTouch.type == .pencil && touches.allSatisfy({ $0.type != .pencil }) {
                return
            }
        default:
            break
        }

        for t in touches {
            activeTouches[t] = t.location(in: self)
        }

        let fingerTouches = activeTouches.keys.filter { $0.type == .direct }
        if fingerTouches.count >= 2 {
            if case .pinch = mode {
                return
            }
            switch mode {
            case .drawStroke(_, let startedAt, let draft, _):
                draftElement = nil
                activeDrawPageIndex = nil
                setLiveStrokeMask(for: nil)
                if CACurrentMediaTime() - startedAt >= 0.14 {
                    commitDraftStroke(draft)
                } else {
                    updateLiveStrokeLayer()
                }
            case .drawShape(_, let startedAt, let draft):
                draftElement = nil
                activeDrawPageIndex = nil
                setLiveStrokeMask(for: nil)
                if CACurrentMediaTime() - startedAt >= 0.14 {
                    commitDraftShape(draft)
                } else {
                    updateLiveStrokeLayer()
                }
            default:
                break
            }
            let hadWorking = workingElements != nil
            let hadSelectedImages = !selectedImageBaseFrames.isEmpty
            workingElements = nil
            clearSelectionPreview()
            if hadWorking || hadSelectedImages {
                updateVisibleImageLayers()
            }
            if hadWorking {
                rerenderInkLayer()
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
            mode = .pinch(t1: t1, t2: t2, lastMid: mid, lastDist: dist)
            updateSelectionOverlay()
            return
        }

        guard let primary = touches.first else { return }
        guard case .idle = mode else { return }

        // Read Mode or native palm rejection: pan/zoom only
        if isReadMode || (pencilOnly && primary.type != .pencil) {
            mode = .pan(touch: primary, lastScreen: primary.location(in: self))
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
                if pageLayout.isPaged && pageLayout.pageIndex(containing: worldPt) == nil {
                    return
                }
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
            var filtered: [CanvasElement] = []
            filtered.reserveCapacity(elements.count)
            var erasedBounds: CGRect?
            for el in elements {
                if case .image = el {
                    filtered.append(el)
                    continue
                }
                if Geometry.hitTestSegment(element: el, a: worldPt, b: worldPt, radius: radius) {
                    erasedBounds = erasedBounds?.union(el.bounds) ?? el.bounds
                } else {
                    filtered.append(el)
                }
            }
            let changed = erasedBounds != nil
            workingElements = filtered
            mode = .erase(touch: primary, lastWorld: worldPt, working: filtered, changed: changed)
            updateEraserOverlay()
            if let erasedBounds {
                rerenderInkTiles(inWorldRect: erasedBounds)
            }
            return
        }

        if tool == .pen || tool == .highlighter {
            if pageLayout.isPaged {
                guard let pageIdx = pageLayout.pageIndex(containing: worldPt) else { return }
                activeDrawPageIndex = pageIdx
                setLiveStrokeMask(for: pageIdx)
            } else {
                activeDrawPageIndex = nil
                setLiveStrokeMask(for: nil)
            }
            let isHL = (tool == .highlighter)
            let width = isHL ? strokeSize * 4.5 : strokeSize
            let opacity: CGFloat = isHL ? 0.36 : 1.0
            var draft = StrokeElement(
                id: ShortID.generate(),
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
            if pageLayout.isPaged {
                guard let pageIdx = pageLayout.pageIndex(containing: worldPt) else { return }
                activeDrawPageIndex = pageIdx
                setLiveStrokeMask(for: pageIdx)
            } else {
                activeDrawPageIndex = nil
                setLiveStrokeMask(for: nil)
            }
            var draft = ShapeElement(
                id: ShortID.generate(),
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
        case .pinch(let t1, let t2, let lastMid, let lastDist):
            guard activeTouches[t1] != nil, activeTouches[t2] != nil else { return }
            let p1 = t1.location(in: self)
            let p2 = t2.location(in: self)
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
            mode = .pinch(t1: t1, t2: t2, lastMid: mid, lastDist: dist)
            applyCameraTransformToGPULayers()
            updateSelectionOverlay()

        case .pan(let targetTouch, let lastScreen):
            guard touches.contains(targetTouch) else { return }
            let cur = targetTouch.location(in: self)
            camera.offset.x += cur.x - lastScreen.x
            camera.offset.y += cur.y - lastScreen.y
            mode = .pan(touch: targetTouch, lastScreen: cur)
            applyCameraTransformToGPULayers()
            updateSelectionOverlay()

        case .drawStroke(let targetTouch, let startedAt, var draft, var lastRaw):
            guard touches.contains(targetTouch) else { return }
            let coalesced = event?.coalescedTouches(for: targetTouch) ?? [targetTouch]
            let minDist = max(0.5, 1.5 / camera.zoom)
            let smoothFactor: CGFloat = 0.55
            let pad = draft.width * 0.75

            for ct in coalesced {
                var raw = screenToWorld(ct.location(in: self))
                if pageLayout.isPaged, let pageIdx = activeDrawPageIndex {
                    let softVert = min(pageLayout.pageGap * 0.42, 24)
                    raw = clampWorldPoint(raw, toPage: pageIdx, insetDx: -24, insetDy: -softVert)
                }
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
            var endPt = screenToWorld(targetTouch.location(in: self))
            if pageLayout.isPaged, let pageIdx = activeDrawPageIndex {
                endPt = clampWorldPoint(endPt, toPage: pageIdx, insetDx: 0, insetDy: 0)
            }
            draft.end = endPt
            draft.bounds = Geometry.computeShapeBounds(draft)
            draftElement = .shape(draft)
            mode = .drawShape(touch: targetTouch, startedAt: startedAt, draft: draft)
            updateLiveStrokeLayer()

        case .erase(let targetTouch, let lastWorld, var working, var changed):
            guard touches.contains(targetTouch) else { return }
            let w = screenToWorld(targetTouch.location(in: self))
            let radius = max(10, strokeSize * 3) / camera.zoom
            eraserCursor = w
            var next: [CanvasElement] = []
            next.reserveCapacity(working.count)
            var erasedBounds: CGRect?
            for el in working {
                if case .image = el {
                    next.append(el)
                    continue
                }
                if Geometry.hitTestSegment(element: el, a: lastWorld, b: w, radius: radius) {
                    erasedBounds = erasedBounds?.union(el.bounds) ?? el.bounds
                } else {
                    next.append(el)
                }
            }
            if erasedBounds != nil {
                working = next
                changed = true
                workingElements = next
            }
            mode = .erase(touch: targetTouch, lastWorld: w, working: working, changed: changed)
            updateEraserOverlay()
            if let erasedBounds {
                rerenderInkTiles(inWorldRect: erasedBounds)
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
                    let newCenter = CGPoint(
                        x: origin.x + (baseFrame.midX - origin.x) * sx,
                        y: origin.y + (baseFrame.midY - origin.y) * sy
                    )
                    let newW = max(24, baseFrame.width * uniform)
                    let newH = max(24, baseFrame.height * uniform)
                    imageLayers[id]?.frame = CGRect(
                        x: newCenter.x - newW * 0.5,
                        y: newCenter.y - newH * 0.5,
                        width: newW,
                        height: newH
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
        activeDrawPageIndex = nil
        setLiveStrokeMask(for: nil)
        lassoPoints = []
        eraserCursor = nil
        mode = .idle
        updateLiveStrokeLayer()
        updateLassoOverlay()
        updateEraserOverlay()
        clearSelectionPreview()
        updateVisibleImageLayers()
        if wasPanOrPinch {
            if abs(inkRenderedCamera.zoom - camera.zoom) >= 0.0001 {
                rerenderInkLayer()
            } else {
                applyInkCameraTransform(allowOverscanRerender: true)
            }
            if guide != .none || pageLayout.isPaged {
                if abs(guidesRenderedCamera.zoom - camera.zoom) >= 0.0001 {
                    rerenderGuidesLayer()
                } else {
                    applyGuidesTransform(allowOverscanRerender: true)
                }
            }
            updateLiveStrokeContentsScale()
            pushCameraToSwiftUI()
        } else if hadWorking {
            rerenderInkLayer()
        }
        updateSelectionOverlay()
    }

    private func finishTouches(_ touches: Set<UITouch>) {
        for t in touches {
            activeTouches.removeValue(forKey: t)
        }

        switch mode {
        case .pinch(let t1, let t2, _, _):
            let fingersLeft = activeTouches.keys.filter { $0.type == .direct }.count
            if touches.contains(t1) || touches.contains(t2) || fingersLeft < 2 {
                mode = .idle
                if abs(inkRenderedCamera.zoom - camera.zoom) >= 0.0001 {
                    rerenderInkLayer()
                } else {
                    applyInkCameraTransform(allowOverscanRerender: true)
                }
                if guide != .none || pageLayout.isPaged {
                    if abs(guidesRenderedCamera.zoom - camera.zoom) >= 0.0001 {
                        rerenderGuidesLayer()
                    } else {
                        applyGuidesTransform(allowOverscanRerender: true)
                    }
                }
                updateLiveStrokeContentsScale()
                updateVisibleImageLayers()
                updateSelectionOverlay()
                pushCameraToSwiftUI()
            }

        case .pan(let targetTouch, _):
            if touches.contains(targetTouch) || activeTouches.isEmpty {
                mode = .idle
                applyInkCameraTransform(allowOverscanRerender: true)
                applyGuidesTransform(allowOverscanRerender: true)
                updateVisibleImageLayers()
                updateSelectionOverlay()
                pushCameraToSwiftUI()
            }

        case .drawStroke(let targetTouch, _, var draft, _):
            guard touches.contains(targetTouch) else { return }
            var endWorld = screenToWorld(targetTouch.location(in: self))
            if pageLayout.isPaged, let pageIdx = activeDrawPageIndex {
                let softVert = min(pageLayout.pageGap * 0.42, 24)
                endWorld = clampWorldPoint(endWorld, toPage: pageIdx, insetDx: -24, insetDy: -softVert)
            }
            if let lastPt = draft.points.last,
               hypot(endWorld.x - lastPt.x, endWorld.y - lastPt.y) >= 0.25 / max(0.5, camera.zoom) {
                draft.points.append(endWorld)
            }
            draftElement = nil
            activeDrawPageIndex = nil
            setLiveStrokeMask(for: nil)
            mode = .idle
            commitDraftStroke(draft)

        case .drawShape(let targetTouch, _, let draft):
            guard touches.contains(targetTouch) else { return }
            draftElement = nil
            activeDrawPageIndex = nil
            setLiveStrokeMask(for: nil)
            mode = .idle
            commitDraftShape(draft)

        case .erase(let targetTouch, _, let working, let changed):
            guard touches.contains(targetTouch) else { return }
            eraserCursor = nil
            workingElements = nil
            mode = .idle
            updateEraserOverlay()
            if changed {
                self.elements = working
                pendingLocalCommitCount += 1
                rerenderInkLayer()
                coordinator?.parent.onCommitElements(working)
            }

        case .lassoDraw(let targetTouch, let poly):
            guard touches.contains(targetTouch) else { return }
            lassoPoints = []
            mode = .idle
            updateLassoOverlay()
            if poly.count >= 3 {
                let polyBox = Geometry.polygonBounds(poly)
                var matched = Set<String>()
                for el in elements where Geometry.isElementInLasso(el, polygon: poly, polygonBounds: polyBox) {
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
            if hypot(lastDelta.x, lastDelta.y) < 0.5 {
                clearSelectionPreview()
                updateVisibleImageLayers()
                updateSelectionOverlay()
                return
            }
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
            pendingLocalCommitCount += 1
            updateVisibleImageLayers()
            rerenderInkLayer()
            updateSelectionOverlay()
            coordinator?.parent.onCommitElements(next)

        case .selectionScale(let targetTouch, let origin, _, _, let lastScale, _, let baseElements):
            guard touches.contains(targetTouch) else { return }
            mode = .idle
            if abs(lastScale.width - 1) < 0.002 && abs(lastScale.height - 1) < 0.002 {
                clearSelectionPreview()
                updateVisibleImageLayers()
                updateSelectionOverlay()
                return
            }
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
            pendingLocalCommitCount += 1
            updateVisibleImageLayers()
            rerenderInkLayer()
            updateSelectionOverlay()
            coordinator?.parent.onCommitElements(next)

        case .idle:
            break
        }
    }

    private func commitDraftStroke(_ draft: StrokeElement) {
        var finalDraft = draft
        if finalDraft.points.count == 1, let p = finalDraft.points.first {
            finalDraft.points.append(CGPoint(x: p.x + 0.2, y: p.y + 0.2))
        } else if finalDraft.points.count > 2 {
            let rdpEpsilon = min(0.4, max(0.08, 0.35 / max(0.5, camera.zoom)))
            finalDraft.points = Geometry.simplifyRDP(finalDraft.points, epsilon: rdpEpsilon)
        }
        finalDraft.bounds = Geometry.computeStrokeBounds(finalDraft)
        let committed = CanvasElement.stroke(finalDraft)
        var next = elements
        next.append(committed)
        self.elements = next
        pendingLocalCommitCount += 1
        stampCommittedElementAndClearLiveStroke(committed)
        coordinator?.parent.onCommitElements(next)
    }

    private func commitDraftShape(_ draft: ShapeElement) {
        var finalDraft = draft
        if hypot(finalDraft.end.x - finalDraft.start.x, finalDraft.end.y - finalDraft.start.y) >= 4 {
            finalDraft.bounds = Geometry.computeShapeBounds(finalDraft)
            let committed = CanvasElement.shape(finalDraft)
            var next = elements
            next.append(committed)
            self.elements = next
            pendingLocalCommitCount += 1
            stampCommittedElementAndClearLiveStroke(committed)
            coordinator?.parent.onCommitElements(next)
        } else {
            updateLiveStrokeLayer()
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

    // MARK: - CoreGraphics Element Rendering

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
