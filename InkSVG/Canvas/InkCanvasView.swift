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

internal struct WorldTileKey: Hashable {
    let col: Int
    let row: Int
    let lodLevel: Int
}

internal struct WorldTileGrid {
    let tilePoints: CGFloat

    init(tilePoints: CGFloat = 384) {
        self.tilePoints = max(64, tilePoints)
    }

    static func lodLevel(forZoom zoom: CGFloat) -> Int {
        Int(round(log2(max(0.1, min(4.0, zoom))) * 2.0))
    }

    static func lodZoom(forLevel level: Int) -> CGFloat {
        pow(2.0, CGFloat(level) * 0.5)
    }

    func tileWorldSize(forLevel level: Int) -> CGFloat {
        tilePoints / Self.lodZoom(forLevel: level)
    }

    func worldRect(for key: WorldTileKey) -> CGRect {
        let size = tileWorldSize(forLevel: key.lodLevel)
        return CGRect(x: CGFloat(key.col) * size, y: CGFloat(key.row) * size, width: size, height: size)
    }

    func tileRange(
        forWorldRect rect: CGRect,
        lodLevel: Int,
        padWorld: CGFloat = 0
    ) -> (cols: ClosedRange<Int>, rows: ClosedRange<Int>)? {
        guard !rect.isNull, !rect.isEmpty,
              rect.minX.isFinite, rect.minY.isFinite,
              rect.width.isFinite, rect.height.isFinite else {
            return nil
        }
        let expanded = padWorld == 0 ? rect : rect.insetBy(dx: -padWorld, dy: -padWorld)
        guard expanded.width > 0, expanded.height > 0 else { return nil }
        let s = max(1, tileWorldSize(forLevel: lodLevel))
        let minCol = Int(floor(expanded.minX / s))
        let maxCol = max(minCol, Int(floor((expanded.maxX - 0.0001) / s)))
        let minRow = Int(floor(expanded.minY / s))
        let maxRow = max(minRow, Int(floor((expanded.maxY - 0.0001) / s)))
        return (minCol...maxCol, minRow...maxRow)
    }
}

internal struct WorldSpatialIndex {
    let cellSize: CGFloat
    private var buckets: [Int64: [Int]] = [:]
    private var overflowIndices: [Int] = []
    private let totalCount: Int

    private static func cellKey(col: Int, row: Int) -> Int64 {
        (Int64(Int32(clamping: col)) << 32) | Int64(UInt32(bitPattern: Int32(clamping: row)))
    }

    init(elements: [CanvasElement], cellSize: CGFloat = 512) {
        self.cellSize = max(64, cellSize)
        self.totalCount = elements.count
        for (idx, el) in elements.enumerated() {
            if case .image = el { continue }
            let b = el.bounds
            guard !b.isNull, !b.isEmpty,
                  b.minX.isFinite, b.minY.isFinite,
                  b.width.isFinite, b.height.isFinite else { continue }
            let minCol = Int(floor(b.minX / self.cellSize))
            let maxCol = max(minCol, Int(floor((b.maxX - 0.0001) / self.cellSize)))
            let minRow = Int(floor(b.minY / self.cellSize))
            let maxRow = max(minRow, Int(floor((b.maxY - 0.0001) / self.cellSize)))
            let colCount = maxCol - minCol + 1
            let rowCount = maxRow - minRow + 1
            if colCount > 64 || rowCount > 64 || colCount * rowCount > 64 {
                overflowIndices.append(idx)
                continue
            }
            for row in minRow...maxRow {
                for col in minCol...maxCol {
                    buckets[Self.cellKey(col: col, row: row), default: []].append(idx)
                }
            }
        }
    }

    func candidateIndices(in rect: CGRect) -> [Int] {
        guard totalCount > 0, !rect.isNull, !rect.isEmpty,
              rect.minX.isFinite, rect.minY.isFinite,
              rect.width.isFinite, rect.height.isFinite else {
            return []
        }
        let minCol = Int(floor(rect.minX / cellSize))
        let maxCol = max(minCol, Int(floor((rect.maxX - 0.0001) / cellSize)))
        let minRow = Int(floor(rect.minY / cellSize))
        let maxRow = max(minRow, Int(floor((rect.maxY - 0.0001) / cellSize)))
        let colCount = maxCol - minCol + 1
        let rowCount = maxRow - minRow + 1
        if colCount > 64 || rowCount > 64 || colCount * rowCount > 64 {
            return Array(0..<totalCount)
        }
        var seen = Set<Int>()
        for idx in overflowIndices {
            seen.insert(idx)
        }
        for row in minRow...maxRow {
            for col in minCol...maxCol {
                if let list = buckets[Self.cellKey(col: col, row: row)] {
                    for idx in list {
                        seen.insert(idx)
                    }
                }
            }
        }
        return seen.sorted()
    }
}

fileprivate struct StrokePathCacheKey: Equatable {
    let pointCount: Int
    let bounds: CGRect
    let rawPathD: String?
}

fileprivate final class ThreadSafeStrokePathCache {
    private let lock = NSLock()
    private var storage: [String: (key: StrokePathCacheKey, path: CGPath)] = [:]

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return storage.count
    }

    func path(for stroke: StrokeElement) -> CGPath {
        let key = StrokePathCacheKey(pointCount: stroke.points.count, bounds: stroke.bounds, rawPathD: stroke.rawPathD)
        lock.lock()
        if let cached = storage[stroke.id], cached.key == key {
            lock.unlock()
            return cached.path
        }
        lock.unlock()

        let cgPath = stroke.rawPathD.map { Geometry.parseBasicSVGPathD($0) }
            ?? Geometry.buildSmoothCGPath(points: stroke.points)

        lock.lock()
        storage[stroke.id] = (key, cgPath)
        lock.unlock()
        return cgPath
    }

    func prune(validIDs: Set<String>) {
        lock.lock()
        storage = storage.filter { validIDs.contains($0.key) }
        lock.unlock()
    }

    func removeAll(keepingCapacity: Bool = true) {
        lock.lock()
        storage.removeAll(keepingCapacity: keepingCapacity)
        lock.unlock()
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

    private struct PageCardNode {
        let cardLayer: CALayer
        let guideClipLayer: CALayer
        let repX: CAReplicatorLayer
        let repY: CAReplicatorLayer
        let tileLayer: CALayer
        let labelLayer: CATextLayer
    }

    private struct InfiniteGuideCacheKey: Equatable {
        let bg: PaperBg
        let guide: GuideType
        let zoom: CGFloat
        let scale: CGFloat
    }

    private struct PagedGuideCacheKey: Equatable {
        let bg: PaperBg
        let guide: GuideType
        let step: CGFloat
        let rasterScale: CGFloat
    }

    private var mode: Mode = .idle
    private var activeTouches: [UITouch: CGPoint] = [:]
    private var draftElement: CanvasElement?
    private var workingElements: [CanvasElement]?
    private var activeDrawPageIndex: Int?
    private var lassoPoints: [CGPoint] = []
    private var eraserCursor: CGPoint?

    // Image layer pool (viewport-culled, LOD-bucketed, async-decoded)
    private var imageElements: [ImageElement] = []
    private var imageLayers: [String: CALayer] = [:]
    private var imageLayerBuckets: [String: Int] = [:]
    private var imageLayerCacheIDs: [String: String] = [:]
    private var inflightImageDecodes: Set<String> = []

    // Persistent world-space ink tile cache + spatial index
    private var lastLayoutSize: CGSize = .zero
    private let worldTileGrid = WorldTileGrid(tilePoints: 384)
    private let inkTileRenderQueue = DispatchQueue(
        label: "com.inksvg.ink-tile-render",
        qos: .userInitiated,
        attributes: .concurrent
    )
    private let strokePathCache = ThreadSafeStrokePathCache()
    private var activeInkLOD: Int = 0
    private var inkContentGeneration: Int = 0
    private var inkLODGeneration: Int = 0
    private var activeInkTileLayers: [WorldTileKey: CALayer] = [:]
    private var emptyInkTileKeys: Set<WorldTileKey> = []
    private var inflightInkTileKeys: Set<WorldTileKey> = []
    private var pendingLODTransitionKeys: Set<WorldTileKey> = []
    private var inkTileAccessOrder: [WorldTileKey: UInt64] = [:]
    private var inkTileAccessTick: UInt64 = 0
    private let maxCachedInkTiles = 64
    private var spatialIndex: WorldSpatialIndex?
    private var spatialIndexGeneration: Int = -1
    private var hiddenInkIDs: Set<String> = []
    private var pendingLocalCommitCount: Int = 0

    internal var renderTilesSynchronously: Bool = false
    internal private(set) var inkTileRenderCount: Int = 0

    // GPU guides & paged card state
    private var guidesRenderedCamera = CameraState()
    private var infiniteGuideCacheKey: InfiniteGuideCacheKey?
    private var infiniteGuideTileSize: CGFloat = 32
    private var infiniteGuideBlockSize: CGFloat = 256
    internal private(set) var infiniteGuidesBitmapRenderCount: Int = 0

    private var pageCardNodes: [Int: PageCardNode] = [:]
    private var pdfBackgroundProvider: PDFPageBackgroundProvider?
    private var activePDFTileLOD: Int = 0
    private var pdfTileContentGeneration: Int = 0
    private var pdfTileLODGeneration: Int = 0
    private var activePDFTileLayers: [WorldTileKey: CALayer] = [:]
    private var emptyPDFTileKeys: Set<WorldTileKey> = []
    private var inflightPDFTileKeys: Set<WorldTileKey> = []
    private var pendingPDFLODTransitionKeys: Set<WorldTileKey> = []
    private var pdfTileAccessOrder: [WorldTileKey: UInt64] = [:]
    private var pdfTileAccessTick: UInt64 = 0
    private let maxCachedPDFTiles = 48
    private var pagedGuideImage: CGImage?
    private var pagedGuideCacheKey: PagedGuideCacheKey?
    private var pagedGuideStep: CGFloat = 32
    private var pagedGuideBlockWorldSize: CGFloat = 256
    private var pagedGuideRasterScale: CGFloat = 1.0
    private var pagedGuideTileOrigin: CGPoint = .zero
    internal private(set) var pagedGuidesBitmapRenderCount: Int = 0

    private var isPDFDocument: Bool {
        documentURL?.isPDFDocument == true
    }

    internal var visiblePageCardCount: Int {
        pageCardNodes.count
    }

    internal var populatedInkTileCount: Int {
        activeInkTileLayers.values.filter { $0.contents != nil }.count
    }

    internal var totalInkTileCount: Int {
        activeInkTileLayers.count
    }

    internal var populatedPDFTileCount: Int {
        activePDFTileLayers.values.filter { $0.contents != nil }.count
    }

    internal var totalPDFTileCount: Int {
        activePDFTileLayers.count
    }

    // Live stroke incremental path cache
    private var liveStrokePrefixPath: CGMutablePath?
    private var liveStrokePrefixPointCount: Int = 0

    // Fast selection drag/scale preview state
    private var selectionPreviewBaseRect: CGRect = .zero
    private var selectedImageBaseFrames: [String: CGRect] = [:]
    private var selectedNonImageBaseBounds: CGRect?

    // GPU-composited layer stack (bottom -> top):
    // paper/desk bg -> guidesLayer (infinite) -> pageCardsContainerLayer (paged) -> pdfTilesLayer (PDF) -> imageContainerLayer -> inkLayer -> selectionPreviewLayer -> liveStrokeLayer -> overlays
    private let guidesLayer = CALayer()
    private let guidesReplicatorX = CAReplicatorLayer()
    private let guidesReplicatorY = CAReplicatorLayer()
    private let guidesTileLayer = CALayer()
    private let pageCardsContainerLayer = CALayer()
    private let pdfTilesLayer = CALayer()
    private let pdfFallbackContainer = CALayer()
    private let pdfActiveContainer = CALayer()
    private let imageContainerLayer = CALayer()
    private let imagePagesMaskLayer = CAShapeLayer()
    private let inkLayer = CALayer()
    private let inkFallbackContainer = CALayer()
    private let inkActiveContainer = CALayer()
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

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func handleMemoryWarning() {
        evictOffscreenInkTiles(keeping: visibleAndPrefetchTileKeys())
        emptyInkTileKeys.removeAll(keepingCapacity: true)
        evictOffscreenPDFTiles(keeping: visibleAndPrefetchTileKeys(lodLevel: activePDFTileLOD))
        emptyPDFTileKeys.removeAll(keepingCapacity: true)
        pdfBackgroundProvider?.clearCache()
    }

    private func setup() {
        isMultipleTouchEnabled = true
        isOpaque = true
        clipsToBounds = true
        backgroundColor = pageLayout.isPaged ? bgColor.deskUIColor : bgColor.uiColor

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleMemoryWarning),
            name: UIApplication.didReceiveMemoryWarningNotification,
            object: nil
        )

        guidesLayer.anchorPoint = .zero
        guidesLayer.position = .zero
        guidesLayer.contentsGravity = .resize
        guidesLayer.masksToBounds = true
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

        pageCardsContainerLayer.anchorPoint = .zero
        pageCardsContainerLayer.position = .zero
        pageCardsContainerLayer.isHidden = true
        layer.addSublayer(pageCardsContainerLayer)

        pdfTilesLayer.anchorPoint = .zero
        pdfTilesLayer.position = .zero
        pdfFallbackContainer.anchorPoint = .zero
        pdfFallbackContainer.position = .zero
        pdfFallbackContainer.zPosition = 0
        pdfActiveContainer.anchorPoint = .zero
        pdfActiveContainer.position = .zero
        pdfActiveContainer.zPosition = 1
        pdfTilesLayer.addSublayer(pdfFallbackContainer)
        pdfTilesLayer.addSublayer(pdfActiveContainer)
        layer.addSublayer(pdfTilesLayer)

        imagePagesMaskLayer.anchorPoint = .zero
        imagePagesMaskLayer.position = .zero
        imagePagesMaskLayer.fillColor = UIColor.black.cgColor
        imagePagesMaskLayer.strokeColor = nil

        imageContainerLayer.anchorPoint = .zero
        imageContainerLayer.position = .zero
        layer.addSublayer(imageContainerLayer)

        inkLayer.anchorPoint = .zero
        inkLayer.position = .zero
        inkFallbackContainer.anchorPoint = .zero
        inkFallbackContainer.position = .zero
        inkFallbackContainer.zPosition = 0
        inkActiveContainer.anchorPoint = .zero
        inkActiveContainer.position = .zero
        inkActiveContainer.zPosition = 1
        inkLayer.addSublayer(inkFallbackContainer)
        inkLayer.addSublayer(inkActiveContainer)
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
        addConfig.cornerStyle = .medium
        addConfig.background.cornerRadius = 12
        addConfig.background.strokeWidth = 1.5
        addConfig.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 13, weight: .bold)
            return out
        }
        addPageButton.configuration = addConfig
        addPageButton.bounds = CGRect(x: 0, y: 0, width: 136, height: 36)
        addPageButton.center = .zero
        addPageButton.layer.shadowOpacity = 1.0
        addPageButton.layer.shadowRadius = 0
        addPageButton.layer.shadowOffset = CGSize(width: 2.5, height: 2.5)
        addPageButton.layer.shadowPath = UIBezierPath(roundedRect: addPageButton.bounds, cornerRadius: 12).cgPath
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
        let isDark = bgColor.isDark
        let borderUIColor = isDark
            ? UIColor(red: 241/255, green: 245/255, blue: 249/255, alpha: 1)
            : UIColor(red: 15/255, green: 23/255, blue: 42/255, alpha: 1)
        let shadowUIColor = isDark
            ? UIColor(red: 4/255, green: 7/255, blue: 14/255, alpha: 1)
            : UIColor(red: 15/255, green: 23/255, blue: 42/255, alpha: 1)

        config.baseBackgroundColor = isDark
            ? UIColor(red: 30/255, green: 37/255, blue: 52/255, alpha: 1)
            : UIColor(red: 250/255, green: 250/255, blue: 247/255, alpha: 1)
        config.baseForegroundColor = borderUIColor
        config.background.strokeColor = borderUIColor
        config.background.strokeWidth = 1.5
        addPageButton.layer.shadowColor = shadowUIColor.cgColor
        addPageButton.configuration = config
    }

    private func updateAddPageButtonFrame() {
        guard pageLayout.isPaged, !isPDFDocument, !isReadMode, bounds.width > 0, bounds.height > 0 else {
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
        rerenderGuidesLayer(forceInfiniteLayoutUpdate: true)
        syncVisibleWorldPDFTiles()
        syncVisibleWorldInkTiles()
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
            strokePathCache.removeAll(keepingCapacity: true)
            draftElement = nil
            workingElements = nil
            activeDrawPageIndex = nil
            mode = .idle
            setLiveStrokeMask(for: nil)
            updateLiveStrokeLayer()
            clearSelectionPreview()
            clearPagedCards()
            if let documentURL, documentURL.isPDFDocument {
                pdfBackgroundProvider = PDFPageBackgroundProvider(url: documentURL)
            } else {
                pdfBackgroundProvider = nil
            }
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
            applyCameraTransformToGPULayers()
            updateLiveStrokeContentsScale()
        }
        let needsInitialGuides = (!pageLayout.isPaged && guide != .none && infiniteGuideCacheKey == nil)
            || (pageLayout.isPaged && pageCardNodes.isEmpty)
        if documentChanged || bgChanged || guideChanged || cameraChanged || layoutChanged || needsInitialGuides {
            rerenderGuidesLayer()
        }
        if documentChanged || layoutChanged {
            invalidateAllPDFTiles(clearImmediately: documentChanged)
        } else if cameraChanged {
            handlePDFCameraSettled()
        }
        if elementsChanged {
            let isLocalEcho = pendingLocalCommitCount > 0
                && elementsVersion == previousElementsVersion &+ pendingLocalCommitCount
            pendingLocalCommitCount = 0

            if !isLocalEcho || strokePathCache.count > elements.count + 64 {
                strokePathCache.prune(validIDs: Set(elements.map { $0.id }))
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
            if documentChanged || !isLocalEcho || bgChanged || layoutChanged {
                invalidateAllInkTiles(clearImmediately: documentChanged)
            } else if cameraChanged {
                handleInkCameraSettled()
            }
            updateSelectionOverlay()
        } else {
            if needsImageMaskUpdate {
                updateImagePagesMask()
            }
            if documentChanged || bgChanged || layoutChanged {
                invalidateAllInkTiles(clearImmediately: documentChanged)
            } else if cameraChanged {
                handleInkCameraSettled()
            }
            if bgChanged || selectionChanged || cameraChanged || layoutChanged {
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

    private static func makeBitmapContext(size: CGSize, scale: CGFloat) -> (CGContext, Int, Int)? {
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
        pageCardsContainerLayer.setAffineTransform(t)
        pdfTilesLayer.setAffineTransform(t)
        imageContainerLayer.setAffineTransform(t)
        inkLayer.setAffineTransform(t)
        liveStrokeLayer.setAffineTransform(t)
        CATransaction.commit()
        updateAddPageButtonFrame()
    }

    private func positiveMod(_ a: CGFloat, _ m: CGFloat) -> CGFloat {
        guard m > 0 else { return 0 }
        let r = a.truncatingRemainder(dividingBy: m)
        return r < 0 ? r + m : r
    }

    // MARK: - GPU Guides & Paged Cards

    private func rerenderGuidesLayer(forceInfiniteLayoutUpdate: Bool = false) {
        guard bounds.width > 0, bounds.height > 0 else { return }

        if pageLayout.isPaged {
            if !guidesLayer.isHidden || infiniteGuideCacheKey != nil {
                infiniteGuideCacheKey = nil
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                guidesLayer.isHidden = true
                guidesLayer.contents = nil
                guidesLayer.setAffineTransform(.identity)
                guidesReplicatorX.isHidden = true
                guidesTileLayer.contents = nil
                CATransaction.commit()
            }
            if pageCardsContainerLayer.isHidden {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                pageCardsContainerLayer.isHidden = false
                CATransaction.commit()
            }
            updateVisiblePageCards(refreshZoomDependentStyle: true)
            return
        }

        if !pageCardsContainerLayer.isHidden || !pageCardNodes.isEmpty {
            clearPagedCards()
        }

        guard guide != .none else {
            infiniteGuideCacheKey = nil
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            guidesLayer.isHidden = true
            guidesLayer.contents = nil
            guidesLayer.setAffineTransform(.identity)
            guidesReplicatorX.isHidden = true
            guidesTileLayer.contents = nil
            CATransaction.commit()
            return
        }

        let scale = currentScreenScale()
        let targetZoom = clampZoom(camera.zoom)
        let desiredKey = InfiniteGuideCacheKey(bg: bgColor, guide: guide, zoom: targetZoom, scale: scale)
        if infiniteGuideCacheKey == desiredKey && !guidesLayer.isHidden {
            if forceInfiniteLayoutUpdate {
                updateInfiniteGuidesReplicatorGeometry()
            }
            updateInfiniteGuidesPan()
            return
        }
        rebuildInfiniteGuidesBitmap(forZoom: targetZoom)
    }

    private func updateInfiniteGuidesReplicatorGeometry() {
        let blockSize = max(16, infiniteGuideBlockSize)
        let countX = max(1, Int(ceil((bounds.width + blockSize) / blockSize)) + 1)
        let countY = max(1, Int(ceil((bounds.height + blockSize) / blockSize)) + 1)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        guidesLayer.bounds = CGRect(origin: .zero, size: bounds.size)
        guidesLayer.position = .zero
        guidesReplicatorX.bounds = CGRect(origin: .zero, size: bounds.size)
        guidesReplicatorX.instanceCount = countX
        guidesReplicatorX.instanceTransform = CATransform3DMakeTranslation(blockSize, 0, 0)
        guidesReplicatorY.bounds = CGRect(origin: .zero, size: bounds.size)
        guidesReplicatorY.instanceCount = countY
        guidesReplicatorY.instanceTransform = CATransform3DMakeTranslation(0, blockSize, 0)
        CATransaction.commit()
    }

    private func rebuildInfiniteGuidesBitmap(forZoom targetZoom: CGFloat) {
        guard bounds.width > 0, bounds.height > 0, !pageLayout.isPaged, guide != .none else { return }
        let scale = currentScreenScale()
        let guideColor = bgColor.isDark
            ? UIColor(white: 1.0, alpha: 0.11).cgColor
            : UIColor(red: 15/255, green: 23/255, blue: 42/255, alpha: 0.11).cgColor

        var step: CGFloat = (guide == .ruled) ? 40 : 32
        while step * targetZoom < 14 {
            step *= 2
        }
        let tileSize = step * targetZoom
        let cells = max(1, Int(round(256.0 / tileSize)))
        let blockSize = CGFloat(cells) * tileSize

        guard let created = Self.makeBitmapContext(size: CGSize(width: blockSize, height: blockSize), scale: scale) else {
            return
        }
        let ctx = created.0
        ctx.saveGState()
        ctx.setFillColor(guideColor)
        ctx.setStrokeColor(guideColor)
        ctx.setLineWidth(1.0)

        switch guide {
        case .dots:
            let r = max(1.1, 1.3 * targetZoom)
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

        infiniteGuideTileSize = tileSize
        infiniteGuideBlockSize = blockSize
        guidesRenderedCamera = CameraState(offset: camera.offset, zoom: targetZoom)
        infiniteGuideCacheKey = InfiniteGuideCacheKey(bg: bgColor, guide: guide, zoom: targetZoom, scale: scale)
        infiniteGuidesBitmapRenderCount += 1

        let countX = max(1, Int(ceil((bounds.width + blockSize) / blockSize)) + 1)
        let countY = max(1, Int(ceil((bounds.height + blockSize) / blockSize)) + 1)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        guidesLayer.isHidden = false
        guidesLayer.masksToBounds = true
        guidesLayer.contents = nil
        guidesLayer.setAffineTransform(.identity)
        guidesLayer.bounds = CGRect(origin: .zero, size: bounds.size)
        guidesLayer.position = .zero

        guidesReplicatorX.isHidden = false
        guidesReplicatorX.bounds = CGRect(origin: .zero, size: bounds.size)
        guidesReplicatorX.instanceCount = countX
        guidesReplicatorX.instanceTransform = CATransform3DMakeTranslation(blockSize, 0, 0)

        guidesReplicatorY.bounds = CGRect(origin: .zero, size: bounds.size)
        guidesReplicatorY.instanceCount = countY
        guidesReplicatorY.instanceTransform = CATransform3DMakeTranslation(0, blockSize, 0)

        guidesTileLayer.contentsScale = scale
        guidesTileLayer.contents = blockImage
        guidesTileLayer.bounds = CGRect(x: 0, y: 0, width: blockSize, height: blockSize)
        CATransaction.commit()

        updateInfiniteGuidesPan()
    }

    private func updateInfiniteGuidesPan() {
        guard !pageLayout.isPaged, guide != .none, !guidesLayer.isHidden else { return }
        let tileSize = max(1, infiniteGuideTileSize)
        let modX = positiveMod(camera.offset.x, tileSize)
        let modY = positiveMod(camera.offset.y, tileSize)
        var tileOriginX = modX - tileSize * 0.5
        if tileOriginX > 0 { tileOriginX -= tileSize }
        var tileOriginY = modY - tileSize * 0.5
        if tileOriginY > 0 { tileOriginY -= tileSize }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        guidesLayer.setAffineTransform(.identity)
        guidesTileLayer.position = CGPoint(x: tileOriginX, y: tileOriginY)
        CATransaction.commit()
    }

    private func applyGuidesTransformForLiveGesture() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        if pageLayout.isPaged {
            updateVisiblePageCards(refreshZoomDependentStyle: false)
            return
        }
        guard guide != .none else { return }
        let renderedZoom = max(0.05, guidesRenderedCamera.zoom)
        if abs(camera.zoom - renderedZoom) < 0.0001 {
            updateInfiniteGuidesPan()
            return
        }
        let scale = camera.zoom / renderedZoom
        if scale > 2.0 || scale < 0.5 {
            rebuildInfiniteGuidesBitmap(forZoom: clampZoom(camera.zoom))
            return
        }
        let tileSize = max(1, infiniteGuideTileSize)
        let modX = positiveMod(camera.offset.x, tileSize * scale)
        let modY = positiveMod(camera.offset.y, tileSize * scale)
        var tileOriginX = (modX / scale) - tileSize * 0.5
        if tileOriginX > 0 { tileOriginX -= tileSize }
        var tileOriginY = (modY / scale) - tileSize * 0.5
        if tileOriginY > 0 { tileOriginY -= tileSize }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        guidesLayer.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
        guidesTileLayer.position = CGPoint(x: tileOriginX, y: tileOriginY)
        CATransaction.commit()
    }

    private func clearPagedCards() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pageCardsContainerLayer.isHidden = true
        for node in pageCardNodes.values {
            node.tileLayer.contents = nil
            node.cardLayer.removeFromSuperlayer()
            node.labelLayer.removeFromSuperlayer()
        }
        pageCardNodes.removeAll(keepingCapacity: true)
        pagedGuideImage = nil
        pagedGuideCacheKey = nil
        CATransaction.commit()
    }

    private func ensurePagedGuideTile(forZoom targetZoom: CGFloat, forceRefresh: Bool) {
        if guide == .none {
            pagedGuideImage = nil
            pagedGuideCacheKey = nil
            return
        }
        let z = max(0.25, targetZoom)
        var step: CGFloat = (guide == .ruled) ? 40 : 32
        while step * z < 14 {
            step *= 2
        }
        let screenScale = currentScreenScale()
        let rasterScale = min(4.0, max(1.0, (z * screenScale * 2).rounded() / 2))
        let desiredKey = PagedGuideCacheKey(bg: bgColor, guide: guide, step: step, rasterScale: rasterScale)
        if pagedGuideImage != nil && (!forceRefresh || pagedGuideCacheKey == desiredKey) {
            return
        }

        let cells = max(1, min(12, Int(round(256.0 / max(16.0, step * z)))))
        let blockWorldSize = CGFloat(cells) * step

        guard let created = Self.makeBitmapContext(
            size: CGSize(width: blockWorldSize, height: blockWorldSize),
            scale: rasterScale
        ) else {
            return
        }
        let ctx = created.0
        let guideColor = bgColor.isDark
            ? UIColor(white: 1.0, alpha: 0.11).cgColor
            : UIColor(red: 15/255, green: 23/255, blue: 42/255, alpha: 0.11).cgColor

        ctx.saveGState()
        ctx.setFillColor(guideColor)
        ctx.setStrokeColor(guideColor)
        ctx.setLineWidth(max(0.75, 1.0 / z))

        switch guide {
        case .dots:
            let r = max(1.1 / z, 1.25)
            var rects: [CGRect] = []
            rects.reserveCapacity(cells * cells)
            for ix in 0..<cells {
                let x = (CGFloat(ix) + 0.5) * step
                for iy in 0..<cells {
                    let y = (CGFloat(iy) + 0.5) * step
                    rects.append(CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
                }
            }
            if !rects.isEmpty {
                ctx.fill(rects)
            }
            pagedGuideTileOrigin = .zero

        case .grid:
            ctx.beginPath()
            for ix in 0..<cells {
                let x = (CGFloat(ix) + 0.5) * step
                ctx.move(to: CGPoint(x: x, y: 0))
                ctx.addLine(to: CGPoint(x: x, y: blockWorldSize))
            }
            for iy in 0..<cells {
                let y = (CGFloat(iy) + 0.5) * step
                ctx.move(to: CGPoint(x: 0, y: y))
                ctx.addLine(to: CGPoint(x: blockWorldSize, y: y))
            }
            ctx.strokePath()
            pagedGuideTileOrigin = CGPoint(x: step * 0.5, y: step * 0.5)

        case .ruled:
            ctx.beginPath()
            for iy in 0..<cells {
                let y = (CGFloat(iy) + 0.5) * step
                ctx.move(to: CGPoint(x: 0, y: y))
                ctx.addLine(to: CGPoint(x: blockWorldSize, y: y))
            }
            ctx.strokePath()
            pagedGuideTileOrigin = CGPoint(x: 0, y: step * 0.5)

        case .none:
            break
        }

        ctx.restoreGState()
        pagedGuideImage = ctx.makeImage()
        pagedGuideCacheKey = desiredKey
        pagedGuideStep = step
        pagedGuideBlockWorldSize = blockWorldSize
        pagedGuideRasterScale = rasterScale
        pagedGuidesBitmapRenderCount += 1
    }

    private func updateVisiblePageCards(refreshZoomDependentStyle: Bool) {
        guard pageLayout.isPaged, bounds.width > 0, bounds.height > 0 else { return }

        let pdfMode = isPDFDocument
        let prevCacheKey = pagedGuideCacheKey
        if !pdfMode {
            ensurePagedGuideTile(forZoom: camera.zoom, forceRefresh: refreshZoomDependentStyle)
        }
        let guideImageChanged = !pdfMode && (prevCacheKey != pagedGuideCacheKey)

        let overscanX = bounds.width * 0.30
        let overscanY = bounds.height * 0.30
        let visibleWorld = CGRect(
            x: (-overscanX - camera.offset.x) / camera.zoom,
            y: (-overscanY - camera.offset.y) / camera.zoom,
            width: (bounds.width + overscanX * 2) / camera.zoom,
            height: (bounds.height + overscanY * 2) / camera.zoom
        )

        let count = max(1, pageLayout.pageCount)
        let visibleRange = pageLayout.visiblePageRange(inWorldY: visibleWorld.minY...visibleWorld.maxY)

        var visibleIndices = Set<Int>()
        for idx in visibleRange {
            if pageLayout.pageRect(for: idx).intersects(visibleWorld) {
                visibleIndices.insert(idx)
            }
        }

        let z = max(0.25, camera.zoom)
        let screenScale = currentScreenScale()
        let borderWidth = max(0.5, 1.0 / z)
        let shadowRadius = 4.0 / z
        let shadowOffset = CGSize(width: 0, height: 2.0 / z)
        let shadowOpacity: Float = (!pdfMode && bgColor.isDark) ? 0.28 : 0.08
        let pageFillCG = pdfMode ? UIColor.white.cgColor : bgColor.uiColor.cgColor
        let borderCG = bgColor.pageBorderUIColor.cgColor
        let labelColorCG = ((!pdfMode && bgColor.isDark) ? UIColor(white: 1.0, alpha: 0.35) : UIColor(white: 0.0, alpha: 0.35)).cgColor
        let blockWorldSize = max(16, pagedGuideBlockWorldSize)

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        for idx in visibleIndices {
            let rect = pageLayout.pageRect(for: idx)
            let existingNode = pageCardNodes[idx]
            let isNew = existingNode == nil
            let node: PageCardNode
            if let existingNode {
                node = existingNode
            } else {
                let cardLayer = CALayer()
                cardLayer.cornerRadius = 4
                cardLayer.shadowColor = UIColor.black.cgColor

                let guideClipLayer = CALayer()
                guideClipLayer.cornerRadius = 4
                guideClipLayer.masksToBounds = true
                let repX = CAReplicatorLayer()
                repX.anchorPoint = .zero
                repX.position = .zero
                let repY = CAReplicatorLayer()
                repY.anchorPoint = .zero
                repY.position = .zero
                let tileLayer = CALayer()
                tileLayer.anchorPoint = .zero
                tileLayer.contentsGravity = .resize
                repY.addSublayer(tileLayer)
                repX.addSublayer(repY)
                guideClipLayer.addSublayer(repX)
                cardLayer.addSublayer(guideClipLayer)

                let labelLayer = CATextLayer()
                labelLayer.anchorPoint = CGPoint(x: 1, y: 0)
                labelLayer.alignmentMode = .right
                labelLayer.font = UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
                labelLayer.fontSize = 11
                labelLayer.bounds = CGRect(x: 0, y: 0, width: 120, height: 16)
                labelLayer.contentsScale = screenScale

                pageCardsContainerLayer.addSublayer(cardLayer)
                pageCardsContainerLayer.addSublayer(labelLayer)
                node = PageCardNode(
                    cardLayer: cardLayer,
                    guideClipLayer: guideClipLayer,
                    repX: repX,
                    repY: repY,
                    tileLayer: tileLayer,
                    labelLayer: labelLayer
                )
                pageCardNodes[idx] = node
            }

            let geometryChanged = node.cardLayer.frame != rect
            if !isNew && !geometryChanged && !refreshZoomDependentStyle && !guideImageChanged {
                continue
            }

            if isNew || geometryChanged {
                node.cardLayer.frame = rect
                node.cardLayer.shadowPath = UIBezierPath(
                    roundedRect: CGRect(origin: .zero, size: rect.size),
                    cornerRadius: 4
                ).cgPath
                node.guideClipLayer.frame = CGRect(origin: .zero, size: rect.size)
            }

            if isNew || refreshZoomDependentStyle {
                node.cardLayer.backgroundColor = pageFillCG
                node.cardLayer.borderColor = borderCG
                node.cardLayer.borderWidth = borderWidth
                node.cardLayer.shadowOpacity = shadowOpacity
                node.cardLayer.shadowRadius = shadowRadius
                node.cardLayer.shadowOffset = shadowOffset
            }

            if pdfMode {
                node.guideClipLayer.isHidden = true
                node.tileLayer.contents = nil
            } else {
                if guide == .none {
                    node.guideClipLayer.isHidden = true
                    node.tileLayer.contents = nil
                } else if isNew || geometryChanged || guideImageChanged {
                    node.guideClipLayer.isHidden = false
                    let countX = max(1, Int(ceil((rect.width + blockWorldSize) / blockWorldSize)))
                    let countY = max(1, Int(ceil((rect.height + blockWorldSize) / blockWorldSize)))
                    node.repX.bounds = CGRect(origin: .zero, size: rect.size)
                    node.repX.instanceCount = countX
                    node.repX.instanceTransform = CATransform3DMakeTranslation(blockWorldSize, 0, 0)
                    node.repY.bounds = CGRect(origin: .zero, size: rect.size)
                    node.repY.instanceCount = countY
                    node.repY.instanceTransform = CATransform3DMakeTranslation(0, blockWorldSize, 0)
                    node.tileLayer.contentsScale = pagedGuideRasterScale
                    node.tileLayer.contents = pagedGuideImage
                    node.tileLayer.bounds = CGRect(x: 0, y: 0, width: blockWorldSize, height: blockWorldSize)
                    node.tileLayer.position = pagedGuideTileOrigin
                }
            }

            let showLabel = count > 1 && camera.zoom >= 0.35
            node.labelLayer.isHidden = !showLabel
            if showLabel {
                node.labelLayer.string = "\(idx + 1) / \(count)"
                node.labelLayer.foregroundColor = labelColorCG
                node.labelLayer.contentsScale = screenScale
                node.labelLayer.position = CGPoint(x: rect.maxX - 4 / z, y: rect.maxY + 4 / z)
                node.labelLayer.transform = CATransform3DMakeScale(1 / z, 1 / z, 1)
            }
        }

        for (idx, node) in pageCardNodes where !visibleIndices.contains(idx) {
            node.tileLayer.contents = nil
            node.cardLayer.removeFromSuperlayer()
            node.labelLayer.removeFromSuperlayer()
            pageCardNodes.removeValue(forKey: idx)
        }

        CATransaction.commit()
    }

    // MARK: - Persistent World-Space Ink Tile Cache

    private func ensureSpatialIndex() -> WorldSpatialIndex {
        if let existing = spatialIndex, spatialIndexGeneration == inkContentGeneration {
            return existing
        }
        let activeList = workingElements ?? elements
        let built = WorldSpatialIndex(elements: activeList)
        spatialIndex = built
        spatialIndexGeneration = inkContentGeneration
        return built
    }

    private func elementsIntersectingWorldRect(_ rect: CGRect, using index: WorldSpatialIndex) -> [CanvasElement] {
        let activeList = workingElements ?? elements
        let candidates = index.candidateIndices(in: rect)
        var result: [CanvasElement] = []
        result.reserveCapacity(min(32, candidates.count))
        for idx in candidates where idx >= 0 && idx < activeList.count {
            let el = activeList[idx]
            if case .image = el { continue }
            if el.id == editingTextID { continue }
            if hiddenInkIDs.contains(el.id) { continue }
            if el.bounds.intersects(rect) {
                result.append(el)
            }
        }
        return result
    }

    private func visibleAndPrefetchTileKeys(lodLevel: Int? = nil) -> (visible: [WorldTileKey], all: [WorldTileKey]) {
        guard bounds.width > 0, bounds.height > 0 else { return ([], []) }
        let lod = lodLevel ?? activeInkLOD
        let z = max(0.05, camera.zoom)
        let visibleWorld = CGRect(
            x: -camera.offset.x / z,
            y: -camera.offset.y / z,
            width: bounds.width / z,
            height: bounds.height / z
        )
        let tileWorldSize = worldTileGrid.tileWorldSize(forLevel: lod)
        var visibleKeys: [WorldTileKey] = []
        if let visRange = worldTileGrid.tileRange(forWorldRect: visibleWorld, lodLevel: lod) {
            for row in visRange.rows {
                for col in visRange.cols {
                    visibleKeys.append(WorldTileKey(col: col, row: row, lodLevel: lod))
                }
            }
        }
        var allKeys: [WorldTileKey] = []
        if let prefRange = worldTileGrid.tileRange(forWorldRect: visibleWorld, lodLevel: lod, padWorld: tileWorldSize) {
            for row in prefRange.rows {
                for col in prefRange.cols {
                    allKeys.append(WorldTileKey(col: col, row: row, lodLevel: lod))
                }
            }
        }
        return (visibleKeys, allKeys)
    }

    private func installInkTileLayer(_ cgImage: CGImage?, for key: WorldTileKey, scale: CGFloat) {
        guard let cgImage else {
            if let existing = activeInkTileLayers.removeValue(forKey: key) {
                existing.contents = nil
                existing.removeFromSuperlayer()
            }
            emptyInkTileKeys.insert(key)
            return
        }
        let tileLayer: CALayer
        if let existing = activeInkTileLayers[key] {
            tileLayer = existing
        } else {
            let created = CALayer()
            created.anchorPoint = .zero
            created.contentsGravity = .resize
            created.minificationFilter = .linear
            created.magnificationFilter = .linear
            created.edgeAntialiasingMask = []
            created.allowsEdgeAntialiasing = false
            inkActiveContainer.addSublayer(created)
            activeInkTileLayers[key] = created
            tileLayer = created
        }
        tileLayer.frame = worldTileGrid.worldRect(for: key)
        tileLayer.contentsScale = scale
        tileLayer.contents = cgImage
        inkTileAccessTick &+= 1
        inkTileAccessOrder[key] = inkTileAccessTick
    }

    private func evictOffscreenInkTiles(keeping keepKeys: Set<WorldTileKey>, forceAllOffscreen: Bool = false) {
        let limit = forceAllOffscreen ? 0 : maxCachedInkTiles
        guard activeInkTileLayers.count > limit else { return }
        let candidates = activeInkTileLayers.keys
            .filter { !keepKeys.contains($0) }
            .sorted { (inkTileAccessOrder[$0] ?? 0) < (inkTileAccessOrder[$1] ?? 0) }
        var toRemove = activeInkTileLayers.count - limit
        for key in candidates {
            if toRemove <= 0 { break }
            if let removed = activeInkTileLayers.removeValue(forKey: key) {
                removed.contents = nil
                removed.removeFromSuperlayer()
            }
            inkTileAccessOrder.removeValue(forKey: key)
            toRemove -= 1
        }
    }

    private func evictOffscreenInkTiles(keeping tuple: (visible: [WorldTileKey], all: [WorldTileKey])) {
        evictOffscreenInkTiles(keeping: Set(tuple.all), forceAllOffscreen: true)
    }

    private func clearInkFallbackContainer() {
        pendingLODTransitionKeys.removeAll(keepingCapacity: true)
        guard let sublayers = inkFallbackContainer.sublayers, !sublayers.isEmpty else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for sub in sublayers {
            sub.contents = nil
            sub.removeFromSuperlayer()
        }
        CATransaction.commit()
    }

    private func moveActiveInkTilesToFallbackIfEmpty() {
        guard !activeInkTileLayers.isEmpty else { return }
        let hasFallback = !(inkFallbackContainer.sublayers?.isEmpty ?? true)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if !hasFallback {
            for tile in activeInkTileLayers.values {
                inkFallbackContainer.addSublayer(tile)
            }
        } else {
            for tile in activeInkTileLayers.values {
                tile.contents = nil
                tile.removeFromSuperlayer()
            }
        }
        CATransaction.commit()
    }

    private static func renderWorldTileImage(
        tileWorldRect: CGRect,
        tilePoints: CGFloat,
        lodZoom: CGFloat,
        scale: CGFloat,
        elements: [CanvasElement],
        pageLayout: PageLayout,
        pathCache: ThreadSafeStrokePathCache
    ) -> CGImage? {
        guard !elements.isEmpty else { return nil }
        guard let created = makeBitmapContext(
            size: CGSize(width: tilePoints, height: tilePoints),
            scale: scale
        ) else {
            return nil
        }
        let ctx = created.0
        ctx.saveGState()
        ctx.scaleBy(x: lodZoom, y: lodZoom)
        ctx.translateBy(x: -tileWorldRect.minX, y: -tileWorldRect.minY)

        if pageLayout.isPaged {
            let padWorld = 4.0 / max(0.05, lodZoom)
            let paddedTile = tileWorldRect.insetBy(dx: -padWorld, dy: -padWorld)
            var byPage: [Int: [CanvasElement]] = [:]
            for el in elements {
                let ownerIdx = PageOperations.ownerPageIndex(for: el, in: pageLayout)
                byPage[ownerIdx, default: []].append(el)
            }
            for pageIdx in byPage.keys.sorted() {
                guard let pageEls = byPage[pageIdx], !pageEls.isEmpty else { continue }
                let pageRect = pageLayout.pageRect(for: pageIdx)
                guard pageRect.intersects(paddedTile) else { continue }
                ctx.saveGState()
                ctx.clip(to: pageRect)
                for el in pageEls {
                    drawElement(ctx, el, pathCache: pathCache)
                }
                ctx.restoreGState()
            }
        } else {
            for el in elements {
                drawElement(ctx, el, pathCache: pathCache)
            }
        }

        ctx.restoreGState()
        return ctx.makeImage()
    }

    private func syncVisibleWorldInkTiles(synchronous: Bool = false) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let keys = visibleAndPrefetchTileKeys()
        let visibleSet = Set(keys.visible)
        let allSet = Set(keys.all)
        guard !keys.all.isEmpty else { return }

        let index = ensureSpatialIndex()
        let lod = activeInkLOD
        let lodZoom = WorldTileGrid.lodZoom(forLevel: lod)
        let padWorld = 4.0 / max(0.05, lodZoom)
        let scale = currentScreenScale()
        let tilePoints = worldTileGrid.tilePoints
        let layoutSnapshot = pageLayout
        let expectedContentGen = inkContentGeneration
        let expectedLODGen = inkLODGeneration
        let pathCacheRef = strokePathCache

        var syncInstalledAny = false
        for key in keys.all {
            if activeInkTileLayers[key] != nil {
                inkTileAccessTick &+= 1
                inkTileAccessOrder[key] = inkTileAccessTick
                if pendingLODTransitionKeys.remove(key) != nil && pendingLODTransitionKeys.isEmpty {
                    clearInkFallbackContainer()
                }
                continue
            }
            if emptyInkTileKeys.contains(key) || inflightInkTileKeys.contains(key) {
                if pendingLODTransitionKeys.remove(key) != nil && pendingLODTransitionKeys.isEmpty {
                    clearInkFallbackContainer()
                }
                continue
            }

            let tileWorldRect = worldTileGrid.worldRect(for: key)
            let paddedRect = tileWorldRect.insetBy(dx: -padWorld, dy: -padWorld)
            let tileEls = elementsIntersectingWorldRect(paddedRect, using: index)
            if tileEls.isEmpty {
                emptyInkTileKeys.insert(key)
                if pendingLODTransitionKeys.remove(key) != nil && pendingLODTransitionKeys.isEmpty {
                    clearInkFallbackContainer()
                }
                continue
            }

            if synchronous || renderTilesSynchronously {
                if !syncInstalledAny {
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    syncInstalledAny = true
                }
                let img = Self.renderWorldTileImage(
                    tileWorldRect: tileWorldRect,
                    tilePoints: tilePoints,
                    lodZoom: lodZoom,
                    scale: scale,
                    elements: tileEls,
                    pageLayout: layoutSnapshot,
                    pathCache: pathCacheRef
                )
                if img != nil {
                    inkTileRenderCount += 1
                }
                installInkTileLayer(img, for: key, scale: scale)
                if pendingLODTransitionKeys.remove(key) != nil && pendingLODTransitionKeys.isEmpty {
                    clearInkFallbackContainer()
                }
            } else {
                inflightInkTileKeys.insert(key)
                // Prioritize visible viewport tiles over 1-tile prefetch margin
                let priority: DispatchQoS.QoSClass = visibleSet.contains(key) ? .userInitiated : .utility
                inkTileRenderQueue.async(qos: DispatchQoS(qosClass: priority, relativePriority: 0)) { [weak self] in
                    let img = Self.renderWorldTileImage(
                        tileWorldRect: tileWorldRect,
                        tilePoints: tilePoints,
                        lodZoom: lodZoom,
                        scale: scale,
                        elements: tileEls,
                        pageLayout: layoutSnapshot,
                        pathCache: pathCacheRef
                    )
                    DispatchQueue.main.async {
                        guard let self else { return }
                        guard self.inkContentGeneration == expectedContentGen,
                              self.inkLODGeneration == expectedLODGen else {
                            return
                        }
                        self.inflightInkTileKeys.remove(key)
                        CATransaction.begin()
                        CATransaction.setDisableActions(true)
                        if img != nil {
                            self.inkTileRenderCount += 1
                        }
                        self.installInkTileLayer(img, for: key, scale: scale)
                        if self.pendingLODTransitionKeys.remove(key) != nil && self.pendingLODTransitionKeys.isEmpty {
                            self.clearInkFallbackContainer()
                        }
                        CATransaction.commit()
                    }
                }
            }
        }

        if syncInstalledAny {
            CATransaction.commit()
        }
        evictOffscreenInkTiles(keeping: allSet)
    }

    private func transitionInkLOD(to newLOD: Int) {
        guard newLOD != activeInkLOD else { return }
        moveActiveInkTilesToFallbackIfEmpty()
        activeInkTileLayers.removeAll(keepingCapacity: true)
        emptyInkTileKeys.removeAll(keepingCapacity: true)
        inflightInkTileKeys.removeAll(keepingCapacity: true)
        inkTileAccessOrder.removeAll(keepingCapacity: true)

        activeInkLOD = newLOD
        inkLODGeneration &+= 1

        let keys = visibleAndPrefetchTileKeys(lodLevel: newLOD)
        let index = ensureSpatialIndex()
        let lodZoom = WorldTileGrid.lodZoom(forLevel: newLOD)
        let padWorld = 4.0 / max(0.05, lodZoom)
        var pending = Set<WorldTileKey>()
        for key in keys.visible {
            let padded = worldTileGrid.worldRect(for: key).insetBy(dx: -padWorld, dy: -padWorld)
            if !elementsIntersectingWorldRect(padded, using: index).isEmpty {
                pending.insert(key)
            }
        }
        pendingLODTransitionKeys = pending
        if pending.isEmpty {
            clearInkFallbackContainer()
        }
        syncVisibleWorldInkTiles()
    }

    private func handleInkCameraSettled() {
        let targetLOD = WorldTileGrid.lodLevel(forZoom: camera.zoom)
        if targetLOD != activeInkLOD {
            transitionInkLOD(to: targetLOD)
        } else {
            syncVisibleWorldInkTiles()
        }
    }

    // MARK: - Persistent World-Space PDF Tile Cache

    private func installPDFTileLayer(_ cgImage: CGImage?, for key: WorldTileKey, scale: CGFloat) {
        guard let cgImage else {
            if let existing = activePDFTileLayers.removeValue(forKey: key) {
                existing.contents = nil
                existing.removeFromSuperlayer()
            }
            emptyPDFTileKeys.insert(key)
            return
        }
        let tileLayer: CALayer
        if let existing = activePDFTileLayers[key] {
            tileLayer = existing
        } else {
            let created = CALayer()
            created.anchorPoint = .zero
            created.contentsGravity = .resize
            created.minificationFilter = .linear
            created.magnificationFilter = .linear
            created.edgeAntialiasingMask = []
            created.allowsEdgeAntialiasing = false
            pdfActiveContainer.addSublayer(created)
            activePDFTileLayers[key] = created
            tileLayer = created
        }
        tileLayer.frame = worldTileGrid.worldRect(for: key)
        tileLayer.contentsScale = scale
        tileLayer.contents = cgImage
        pdfTileAccessTick &+= 1
        pdfTileAccessOrder[key] = pdfTileAccessTick
    }

    private func evictOffscreenPDFTiles(keeping keepKeys: Set<WorldTileKey>, forceAllOffscreen: Bool = false) {
        let limit = forceAllOffscreen ? 0 : maxCachedPDFTiles
        guard activePDFTileLayers.count > limit else { return }
        let candidates = activePDFTileLayers.keys
            .filter { !keepKeys.contains($0) }
            .sorted { (pdfTileAccessOrder[$0] ?? 0) < (pdfTileAccessOrder[$1] ?? 0) }
        var toRemove = activePDFTileLayers.count - limit
        for key in candidates {
            if toRemove <= 0 { break }
            if let removed = activePDFTileLayers.removeValue(forKey: key) {
                removed.contents = nil
                removed.removeFromSuperlayer()
            }
            pdfTileAccessOrder.removeValue(forKey: key)
            toRemove -= 1
        }
    }

    private func evictOffscreenPDFTiles(keeping tuple: (visible: [WorldTileKey], all: [WorldTileKey])) {
        evictOffscreenPDFTiles(keeping: Set(tuple.all), forceAllOffscreen: true)
    }

    private func clearPDFFallbackContainer() {
        pendingPDFLODTransitionKeys.removeAll(keepingCapacity: true)
        guard let sublayers = pdfFallbackContainer.sublayers, !sublayers.isEmpty else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for sub in sublayers {
            sub.contents = nil
            sub.removeFromSuperlayer()
        }
        CATransaction.commit()
    }

    private func moveActivePDFTilesToFallbackIfEmpty() {
        guard !activePDFTileLayers.isEmpty else { return }
        let hasFallback = !(pdfFallbackContainer.sublayers?.isEmpty ?? true)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if !hasFallback {
            for tile in activePDFTileLayers.values {
                pdfFallbackContainer.addSublayer(tile)
            }
        } else {
            for tile in activePDFTileLayers.values {
                tile.contents = nil
                tile.removeFromSuperlayer()
            }
        }
        CATransaction.commit()
    }

    private func tileIntersectsAnyPage(_ tileWorldRect: CGRect, layout: PageLayout) -> Bool {
        guard layout.isPaged else { return false }
        let range = layout.visiblePageRange(inWorldY: tileWorldRect.minY...tileWorldRect.maxY)
        return range.contains { idx in
            idx >= 0 && idx < layout.pageCount && layout.pageRect(for: idx).intersects(tileWorldRect)
        }
    }

    private func syncVisibleWorldPDFTiles(synchronous: Bool = false) {
        guard isPDFDocument,
              let provider = pdfBackgroundProvider,
              pageLayout.isPaged,
              bounds.width > 0,
              bounds.height > 0 else {
            return
        }
        let keys = visibleAndPrefetchTileKeys(lodLevel: activePDFTileLOD)
        let allSet = Set(keys.all)
        guard !keys.all.isEmpty else { return }

        let lod = activePDFTileLOD
        let lodZoom = WorldTileGrid.lodZoom(forLevel: lod)
        let scale = currentScreenScale()
        let tilePoints = worldTileGrid.tilePoints
        let layoutSnapshot = pageLayout
        let expectedContentGen = pdfTileContentGeneration
        let expectedLODGen = pdfTileLODGeneration

        var syncInstalledAny = false
        for key in keys.all {
            if activePDFTileLayers[key] != nil {
                pdfTileAccessTick &+= 1
                pdfTileAccessOrder[key] = pdfTileAccessTick
                if pendingPDFLODTransitionKeys.remove(key) != nil && pendingPDFLODTransitionKeys.isEmpty {
                    clearPDFFallbackContainer()
                }
                continue
            }
            if emptyPDFTileKeys.contains(key) || inflightPDFTileKeys.contains(key) {
                if pendingPDFLODTransitionKeys.remove(key) != nil && pendingPDFLODTransitionKeys.isEmpty {
                    clearPDFFallbackContainer()
                }
                continue
            }

            let tileWorldRect = worldTileGrid.worldRect(for: key)
            if !tileIntersectsAnyPage(tileWorldRect, layout: layoutSnapshot) {
                emptyPDFTileKeys.insert(key)
                if pendingPDFLODTransitionKeys.remove(key) != nil && pendingPDFLODTransitionKeys.isEmpty {
                    clearPDFFallbackContainer()
                }
                continue
            }

            if synchronous || renderTilesSynchronously {
                if !syncInstalledAny {
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    syncInstalledAny = true
                }
                let img = provider.renderTileSync(
                    tileWorldRect: tileWorldRect,
                    pageLayout: layoutSnapshot,
                    tilePoints: tilePoints,
                    lodZoom: lodZoom,
                    screenScale: scale
                )
                installPDFTileLayer(img, for: key, scale: scale)
                if pendingPDFLODTransitionKeys.remove(key) != nil && pendingPDFLODTransitionKeys.isEmpty {
                    clearPDFFallbackContainer()
                }
            } else {
                inflightPDFTileKeys.insert(key)
                provider.renderTileAsync(
                    tileWorldRect: tileWorldRect,
                    pageLayout: layoutSnapshot,
                    tilePoints: tilePoints,
                    lodZoom: lodZoom,
                    screenScale: scale
                ) { [weak self] img in
                    guard let self else { return }
                    guard self.pdfTileContentGeneration == expectedContentGen,
                          self.pdfTileLODGeneration == expectedLODGen else {
                        return
                    }
                    self.inflightPDFTileKeys.remove(key)
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    self.installPDFTileLayer(img, for: key, scale: scale)
                    if self.pendingPDFLODTransitionKeys.remove(key) != nil && self.pendingPDFLODTransitionKeys.isEmpty {
                        self.clearPDFFallbackContainer()
                    }
                    CATransaction.commit()
                }
            }
        }

        if syncInstalledAny {
            CATransaction.commit()
        }
        evictOffscreenPDFTiles(keeping: allSet)
    }

    private func transitionPDFLOD(to newLOD: Int) {
        guard newLOD != activePDFTileLOD else { return }
        moveActivePDFTilesToFallbackIfEmpty()
        activePDFTileLayers.removeAll(keepingCapacity: true)
        emptyPDFTileKeys.removeAll(keepingCapacity: true)
        inflightPDFTileKeys.removeAll(keepingCapacity: true)
        pdfTileAccessOrder.removeAll(keepingCapacity: true)

        activePDFTileLOD = newLOD
        pdfTileLODGeneration &+= 1

        let keys = visibleAndPrefetchTileKeys(lodLevel: newLOD)
        var pending = Set<WorldTileKey>()
        for key in keys.visible {
            if tileIntersectsAnyPage(worldTileGrid.worldRect(for: key), layout: pageLayout) {
                pending.insert(key)
            }
        }
        pendingPDFLODTransitionKeys = pending
        if pending.isEmpty {
            clearPDFFallbackContainer()
        }
        syncVisibleWorldPDFTiles()
    }

    private func handlePDFCameraSettled() {
        let targetLOD = WorldTileGrid.lodLevel(forZoom: camera.zoom)
        if targetLOD != activePDFTileLOD {
            transitionPDFLOD(to: targetLOD)
        } else {
            syncVisibleWorldPDFTiles()
        }
    }

    private func invalidateAllPDFTiles(clearImmediately: Bool, synchronous: Bool = false) {
        pdfTileContentGeneration &+= 1
        pdfTileLODGeneration &+= 1
        emptyPDFTileKeys.removeAll(keepingCapacity: true)
        inflightPDFTileKeys.removeAll(keepingCapacity: true)
        pendingPDFLODTransitionKeys.removeAll(keepingCapacity: true)

        if clearImmediately || !isPDFDocument || pdfBackgroundProvider == nil {
            clearPDFFallbackContainer()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for tile in activePDFTileLayers.values {
                tile.contents = nil
                tile.removeFromSuperlayer()
            }
            CATransaction.commit()
            activePDFTileLayers.removeAll(keepingCapacity: true)
            pdfTileAccessOrder.removeAll(keepingCapacity: true)
            activePDFTileLOD = WorldTileGrid.lodLevel(forZoom: camera.zoom)
            syncVisibleWorldPDFTiles(synchronous: synchronous)
            return
        }

        if synchronous || renderTilesSynchronously {
            clearPDFFallbackContainer()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for tile in activePDFTileLayers.values {
                tile.contents = nil
                tile.removeFromSuperlayer()
            }
            CATransaction.commit()
            activePDFTileLayers.removeAll(keepingCapacity: true)
            pdfTileAccessOrder.removeAll(keepingCapacity: true)
            activePDFTileLOD = WorldTileGrid.lodLevel(forZoom: camera.zoom)
            syncVisibleWorldPDFTiles(synchronous: true)
            return
        }

        moveActivePDFTilesToFallbackIfEmpty()
        activePDFTileLayers.removeAll(keepingCapacity: true)
        pdfTileAccessOrder.removeAll(keepingCapacity: true)
        activePDFTileLOD = WorldTileGrid.lodLevel(forZoom: camera.zoom)

        let keys = visibleAndPrefetchTileKeys(lodLevel: activePDFTileLOD)
        var pending = Set<WorldTileKey>()
        for key in keys.visible {
            if tileIntersectsAnyPage(worldTileGrid.worldRect(for: key), layout: pageLayout) {
                pending.insert(key)
            }
        }
        pendingPDFLODTransitionKeys = pending
        if pending.isEmpty {
            clearPDFFallbackContainer()
        }
        syncVisibleWorldPDFTiles(synchronous: false)
    }

    private func invalidateAllInkTiles(clearImmediately: Bool, synchronous: Bool = false) {
        inkContentGeneration &+= 1
        inkLODGeneration &+= 1
        spatialIndex = nil
        emptyInkTileKeys.removeAll(keepingCapacity: true)
        inflightInkTileKeys.removeAll(keepingCapacity: true)
        pendingLODTransitionKeys.removeAll(keepingCapacity: true)

        if clearImmediately {
            clearInkFallbackContainer()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for tile in activeInkTileLayers.values {
                tile.contents = nil
                tile.removeFromSuperlayer()
            }
            CATransaction.commit()
            activeInkTileLayers.removeAll(keepingCapacity: true)
            inkTileAccessOrder.removeAll(keepingCapacity: true)
            activeInkLOD = WorldTileGrid.lodLevel(forZoom: camera.zoom)
            syncVisibleWorldInkTiles(synchronous: synchronous)
            return
        }

        if synchronous || renderTilesSynchronously {
            clearInkFallbackContainer()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for tile in activeInkTileLayers.values {
                tile.contents = nil
                tile.removeFromSuperlayer()
            }
            CATransaction.commit()
            activeInkTileLayers.removeAll(keepingCapacity: true)
            inkTileAccessOrder.removeAll(keepingCapacity: true)
            activeInkLOD = WorldTileGrid.lodLevel(forZoom: camera.zoom)
            syncVisibleWorldInkTiles(synchronous: true)
            return
        }

        moveActiveInkTilesToFallbackIfEmpty()
        activeInkTileLayers.removeAll(keepingCapacity: true)
        inkTileAccessOrder.removeAll(keepingCapacity: true)
        activeInkLOD = WorldTileGrid.lodLevel(forZoom: camera.zoom)

        let keys = visibleAndPrefetchTileKeys(lodLevel: activeInkLOD)
        let index = ensureSpatialIndex()
        let lodZoom = WorldTileGrid.lodZoom(forLevel: activeInkLOD)
        let padWorld = 4.0 / max(0.05, lodZoom)
        var pending = Set<WorldTileKey>()
        for key in keys.visible {
            let padded = worldTileGrid.worldRect(for: key).insetBy(dx: -padWorld, dy: -padWorld)
            if !elementsIntersectingWorldRect(padded, using: index).isEmpty {
                pending.insert(key)
            }
        }
        pendingLODTransitionKeys = pending
        if pending.isEmpty {
            clearInkFallbackContainer()
        }
        syncVisibleWorldInkTiles(synchronous: false)
    }

    private func rerenderInkTiles(inWorldRect dirtyRect: CGRect, alsoClearLiveStroke: Bool = false) {
        inkContentGeneration &+= 1
        spatialIndex = nil
        let hadInflight = !inflightInkTileKeys.isEmpty
        inflightInkTileKeys.removeAll(keepingCapacity: true)
        clearInkFallbackContainer()

        let lod = activeInkLOD
        let lodZoom = WorldTileGrid.lodZoom(forLevel: lod)
        let padWorld = 4.0 / max(0.05, lodZoom)
        guard let dirtyRange = worldTileGrid.tileRange(forWorldRect: dirtyRect, lodLevel: lod, padWorld: padWorld) else {
            if alsoClearLiveStroke {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                liveStrokePrefixPath = nil
                liveStrokePrefixPointCount = 0
                liveStrokeLayer.path = nil
                CATransaction.commit()
            }
            if hadInflight {
                syncVisibleWorldInkTiles(synchronous: false)
            }
            return
        }

        // Drop any cached/empty tiles intersecting dirtyRect
        for row in dirtyRange.rows {
            for col in dirtyRange.cols {
                let key = WorldTileKey(col: col, row: row, lodLevel: lod)
                emptyInkTileKeys.remove(key)
            }
        }

        let keys = visibleAndPrefetchTileKeys(lodLevel: lod)
        let prefetchSet = Set(keys.all)

        // Evict offscreen tiles touched by dirtyRect so they re-render lazily if scrolled back
        for key in Array(activeInkTileLayers.keys) {
            if key.lodLevel == lod,
               dirtyRange.cols.contains(key.col),
               dirtyRange.rows.contains(key.row),
               !prefetchSet.contains(key) {
                if let removed = activeInkTileLayers.removeValue(forKey: key) {
                    removed.contents = nil
                    removed.removeFromSuperlayer()
                }
                inkTileAccessOrder.removeValue(forKey: key)
            }
        }

        let touchedVisibleKeys = keys.all.filter {
            dirtyRange.cols.contains($0.col) && dirtyRange.rows.contains($0.row)
        }

        if touchedVisibleKeys.count <= 4 || renderTilesSynchronously {
            let index = ensureSpatialIndex()
            let scale = currentScreenScale()
            let tilePoints = worldTileGrid.tilePoints
            let layoutSnapshot = pageLayout
            let pathCacheRef = strokePathCache

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for key in touchedVisibleKeys {
                let tileWorldRect = worldTileGrid.worldRect(for: key)
                let paddedRect = tileWorldRect.insetBy(dx: -padWorld, dy: -padWorld)
                let tileEls = elementsIntersectingWorldRect(paddedRect, using: index)
                let img = Self.renderWorldTileImage(
                    tileWorldRect: tileWorldRect,
                    tilePoints: tilePoints,
                    lodZoom: lodZoom,
                    scale: scale,
                    elements: tileEls,
                    pageLayout: layoutSnapshot,
                    pathCache: pathCacheRef
                )
                if img != nil {
                    inkTileRenderCount += 1
                }
                installInkTileLayer(img, for: key, scale: scale)
            }
            if alsoClearLiveStroke {
                liveStrokePrefixPath = nil
                liveStrokePrefixPointCount = 0
                liveStrokeLayer.path = nil
            }
            CATransaction.commit()
            if hadInflight {
                syncVisibleWorldInkTiles(synchronous: false)
            }
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for key in touchedVisibleKeys {
                if let removed = activeInkTileLayers.removeValue(forKey: key) {
                    removed.contents = nil
                    removed.removeFromSuperlayer()
                }
                inkTileAccessOrder.removeValue(forKey: key)
            }
            if alsoClearLiveStroke {
                liveStrokePrefixPath = nil
                liveStrokePrefixPointCount = 0
                liveStrokeLayer.path = nil
            }
            CATransaction.commit()
            syncVisibleWorldInkTiles(synchronous: false)
        }
    }

    private func stampCommittedElementAndClearLiveStroke(_ el: CanvasElement) {
        rerenderInkTiles(inWorldRect: el.bounds, alsoClearLiveStroke: true)
    }

    internal func applyPanDeltaForTesting(dx: CGFloat, dy: CGFloat) {
        camera.offset.x += dx
        camera.offset.y += dy
        applyCameraTransformToGPULayers()
        applyGuidesTransformForLiveGesture()
        syncVisibleWorldPDFTiles()
        syncVisibleWorldInkTiles()
        updateVisibleImageLayers()
        updateSelectionOverlay()
    }

    internal func waitForPendingTileRendersForTesting(timeout: TimeInterval = 2.0) {
        let deadline = Date().addingTimeInterval(timeout)
        inkTileRenderQueue.sync(flags: .barrier) {}
        PDFPageBackgroundProvider.renderQueue.sync {}
        while (!inflightInkTileKeys.isEmpty || !inflightPDFTileKeys.isEmpty) && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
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
        let pathCacheRef = strokePathCache
        let img = renderer.image { rendererCtx in
            let ctx = rendererCtx.cgContext
            ctx.translateBy(x: camera.offset.x - clamped.minX, y: camera.offset.y - clamped.minY)
            ctx.scaleBy(x: camera.zoom, y: camera.zoom)
            for el in nonImages {
                Self.drawElement(ctx, el, pathCache: pathCacheRef)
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
        rerenderInkTiles(inWorldRect: worldB)
    }

    private func clearSelectionPreview() {
        let hadHidden = !hiddenInkIDs.isEmpty
        let dirtyRect = selectedNonImageBaseBounds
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
            if let dirtyRect {
                rerenderInkTiles(inWorldRect: dirtyRect)
            } else {
                invalidateAllInkTiles(clearImmediately: false)
            }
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
        if let id, let existingBounds = elements.first(where: { $0.id == id })?.bounds {
            rerenderInkTiles(inWorldRect: existingBounds)
        }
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

        let oldBounds = editingID.flatMap { id in
            elements.first(where: { $0.id == id })?.bounds
        }
        var next = elements
        if trimmed.isEmpty {
            if let editingID {
                next.removeAll { $0.id == editingID }
                self.elements = next
                pendingLocalCommitCount += 1
                if let oldBounds {
                    rerenderInkTiles(inWorldRect: oldBounds)
                } else {
                    invalidateAllInkTiles(clearImmediately: false)
                }
                coordinator?.parent.onCommitElements(next)
                return
            }
        } else if let editingID {
            var updatedBounds: CGRect?
            next = next.map { el in
                guard el.id == editingID, case .text(var t) = el else { return el }
                t.text = trimmed
                t.origin = editingTextWorldOrigin
                t.fontSize = editingTextFontSize
                t.colorHex = editingTextColorHex
                t.bounds = Geometry.computeTextBounds(t)
                updatedBounds = t.bounds
                return .text(t)
            }
            self.elements = next
            pendingLocalCommitCount += 1
            if let dirty = [oldBounds, updatedBounds].compactMap({ $0 }).reduce(nil as CGRect?, { acc, r in
                acc?.union(r) ?? r
            }) {
                rerenderInkTiles(inWorldRect: dirty)
            } else {
                invalidateAllInkTiles(clearImmediately: false)
            }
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
            rerenderInkTiles(inWorldRect: newText.bounds)
            coordinator?.parent.onCommitElements(next)
            return
        }
        self.elements = next
        if let oldBounds {
            rerenderInkTiles(inWorldRect: oldBounds)
        }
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
                invalidateAllInkTiles(clearImmediately: false)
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
            applyGuidesTransformForLiveGesture()
            updateSelectionOverlay()

        case .pan(let targetTouch, let lastScreen):
            guard touches.contains(targetTouch) else { return }
            let cur = targetTouch.location(in: self)
            camera.offset.x += cur.x - lastScreen.x
            camera.offset.y += cur.y - lastScreen.y
            mode = .pan(touch: targetTouch, lastScreen: cur)
            applyCameraTransformToGPULayers()
            applyGuidesTransformForLiveGesture()
            syncVisibleWorldPDFTiles()
            syncVisibleWorldInkTiles()
            updateVisibleImageLayers()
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
            handlePDFCameraSettled()
            handleInkCameraSettled()
            rerenderGuidesLayer()
            updateLiveStrokeContentsScale()
            pushCameraToSwiftUI()
        } else if hadWorking {
            invalidateAllInkTiles(clearImmediately: false)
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
                handlePDFCameraSettled()
                handleInkCameraSettled()
                rerenderGuidesLayer()
                updateLiveStrokeContentsScale()
                updateVisibleImageLayers()
                updateSelectionOverlay()
                pushCameraToSwiftUI()
            }

        case .pan(let targetTouch, _):
            if touches.contains(targetTouch) || activeTouches.isEmpty {
                mode = .idle
                applyCameraTransformToGPULayers()
                applyGuidesTransformForLiveGesture()
                syncVisibleWorldPDFTiles()
                syncVisibleWorldInkTiles()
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
            let prevBounds = selectedNonImageBaseBounds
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
            if let prevBounds {
                let dirty = prevBounds.union(prevBounds.offsetBy(dx: lastDelta.x, dy: lastDelta.y))
                rerenderInkTiles(inWorldRect: dirty)
            }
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
            let prevBounds = selectedNonImageBaseBounds
            let scaledBounds = scaledSelectionWorldBounds(origin: origin, sx: lastScale.width, sy: lastScale.height)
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
            if let prevBounds {
                let dirty = scaledBounds.map { prevBounds.union($0) } ?? prevBounds
                rerenderInkTiles(inWorldRect: dirty)
            }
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

    private static func drawElement(_ ctx: CGContext, _ el: CanvasElement, pathCache: ThreadSafeStrokePathCache) {
        switch el {
        case .stroke(let s):
            let cgPath = pathCache.path(for: s)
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
