import CoreGraphics
import SwiftUI
import UIKit
import XCTest
@testable import InkSVG

final class PerformanceOptimizationsTests: XCTestCase {
    private var tempDir: URL!
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("InkSVGPerfTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        suiteName = "com.inksvg.perf.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        if let suiteName {
            UserDefaults().removePersistentDomain(forName: suiteName)
        }
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        defaults = nil
        tempDir = nil
        suiteName = nil
        super.tearDown()
    }

    func testWorldTileGridLODAndRanges() {
        XCTAssertEqual(WorldTileGrid.lodLevel(forZoom: 1.0), 0)
        XCTAssertEqual(WorldTileGrid.lodZoom(forLevel: 0), 1.0, accuracy: 0.001)
        XCTAssertEqual(WorldTileGrid.lodLevel(forZoom: 2.0), 2)
        XCTAssertEqual(WorldTileGrid.lodZoom(forLevel: 2), 2.0, accuracy: 0.001)
        XCTAssertEqual(WorldTileGrid.lodLevel(forZoom: 0.5), -2)

        let grid = WorldTileGrid(tilePoints: 384)
        XCTAssertEqual(
            grid.worldRect(for: WorldTileKey(col: 1, row: 2, lodLevel: 0)),
            CGRect(x: 384, y: 768, width: 384, height: 384)
        )

        let firstTile = grid.tileRange(
            forWorldRect: CGRect(x: 10, y: 10, width: 40, height: 40),
            lodLevel: 0
        )
        XCTAssertEqual(firstTile?.cols, 0...0)
        XCTAssertEqual(firstTile?.rows, 0...0)

        let spanning = grid.tileRange(
            forWorldRect: CGRect(x: 370, y: 370, width: 30, height: 30),
            lodLevel: 0
        )
        XCTAssertEqual(spanning?.cols, 0...1)
        XCTAssertEqual(spanning?.rows, 0...1)

        func makeStroke(_ id: String, _ x: CGFloat, _ y: CGFloat) -> CanvasElement {
            var s = StrokeElement(
                id: id,
                isHighlighter: false,
                colorHex: "#1E293B",
                width: 4,
                opacity: 1.0,
                points: [CGPoint(x: x, y: y), CGPoint(x: x + 40, y: y + 40)],
                rawPathD: nil,
                bounds: .zero
            )
            s.bounds = Geometry.computeStrokeBounds(s)
            return .stroke(s)
        }

        let elements = [
            makeStroke("a", 20, 20),
            makeStroke("far", 2000, 2000),
            makeStroke("b", 30, 30)
        ]
        let index = WorldSpatialIndex(elements: elements, cellSize: 512)
        XCTAssertEqual(index.candidateIndices(in: CGRect(x: 0, y: 0, width: 200, height: 200)), [0, 2])
        XCTAssertEqual(index.candidateIndices(in: CGRect(x: 0, y: 0, width: 40_000, height: 40_000)), [0, 1, 2])
    }

    @MainActor
    func testInkCanvasTiledRenderPopulatesOnlyTouchedTiles() {
        let view = InkCanvasUIView(frame: CGRect(x: 0, y: 0, width: 1000, height: 800))
        view.renderTilesSynchronously = true
        var stroke = StrokeElement(
            id: "s1",
            isHighlighter: false,
            colorHex: "#1E293B",
            width: 4,
            opacity: 1.0,
            points: [CGPoint(x: 50, y: 50), CGPoint(x: 90, y: 90)],
            rawPathD: nil,
            bounds: .zero
        )
        stroke.bounds = Geometry.computeStrokeBounds(stroke)

        view.syncFromSwiftUI(
            documentURL: URL(fileURLWithPath: "/tmp/tiled.svg"),
            elements: [.stroke(stroke)],
            elementsVersion: 1,
            camera: CameraState(offset: .zero, zoom: 1.0),
            bgColor: .warm,
            guide: .dots,
            pageLayout: .infinite,
            tool: .pen,
            colorHex: "#1E293B",
            strokeSize: 4.5,
            pencilOnly: true,
            isReadMode: false,
            selectedIDs: []
        )

        XCTAssertEqual(view.totalInkTileCount, 1)
        XCTAssertEqual(view.populatedInkTileCount, 1)
    }

    @MainActor
    func testPanPreservesWorldInkTilesWithoutRerendering() {
        let view = InkCanvasUIView(frame: CGRect(x: 0, y: 0, width: 1000, height: 800))
        view.renderTilesSynchronously = true
        var stroke = StrokeElement(
            id: "s1",
            isHighlighter: false,
            colorHex: "#1E293B",
            width: 4,
            opacity: 1.0,
            points: [CGPoint(x: 50, y: 50), CGPoint(x: 90, y: 90)],
            rawPathD: nil,
            bounds: .zero
        )
        stroke.bounds = Geometry.computeStrokeBounds(stroke)

        view.syncFromSwiftUI(
            documentURL: URL(fileURLWithPath: "/tmp/pan-cache.svg"),
            elements: [.stroke(stroke)],
            elementsVersion: 1,
            camera: CameraState(offset: .zero, zoom: 1.0),
            bgColor: .warm,
            guide: .dots,
            pageLayout: .infinite,
            tool: .pen,
            colorHex: "#1E293B",
            strokeSize: 4.5,
            pencilOnly: true,
            isReadMode: false,
            selectedIDs: []
        )

        XCTAssertEqual(view.inkTileRenderCount, 1)
        view.applyPanDeltaForTesting(dx: 250, dy: 220)
        XCTAssertEqual(view.inkTileRenderCount, 1)
        XCTAssertEqual(view.populatedInkTileCount, 1)
    }

    @MainActor
    func testInfiniteGuidesPanDoesZeroBitmapRedraws() {
        let view = InkCanvasUIView(frame: CGRect(x: 0, y: 0, width: 1000, height: 800))
        view.syncFromSwiftUI(
            documentURL: URL(fileURLWithPath: "/tmp/inf-guides.svg"),
            elements: [],
            elementsVersion: 1,
            camera: CameraState(offset: .zero, zoom: 1.0),
            bgColor: .warm,
            guide: .dots,
            pageLayout: .infinite,
            tool: .pen,
            colorHex: "#1E293B",
            strokeSize: 4.5,
            pencilOnly: true,
            isReadMode: false,
            selectedIDs: []
        )

        XCTAssertEqual(view.infiniteGuidesBitmapRenderCount, 1)
        view.applyPanDeltaForTesting(dx: 350, dy: 280)
        view.applyPanDeltaForTesting(dx: -500, dy: -400)
        XCTAssertEqual(view.infiniteGuidesBitmapRenderCount, 1)
    }

    @MainActor
    func testPagedModeUsesGPUPageCardsAndSharesSingleGuideTile() {
        let view = InkCanvasUIView(frame: CGRect(x: 0, y: 0, width: 1000, height: 800))
        let layout = PageLayout.paged(preset: .a4, orientation: .portrait, pageCount: 5)
        view.syncFromSwiftUI(
            documentURL: URL(fileURLWithPath: "/tmp/paged-cards.svg"),
            elements: [],
            elementsVersion: 1,
            camera: CameraState(offset: .zero, zoom: 1.0),
            bgColor: .warm,
            guide: .dots,
            pageLayout: layout,
            tool: .pen,
            colorHex: "#1E293B",
            strokeSize: 4.5,
            pencilOnly: true,
            isReadMode: false,
            selectedIDs: []
        )

        XCTAssertGreaterThanOrEqual(view.visiblePageCardCount, 1)
        XCTAssertEqual(view.pagedGuidesBitmapRenderCount, 1)
        view.applyPanDeltaForTesting(dx: 0, dy: -500)
        XCTAssertEqual(view.pagedGuidesBitmapRenderCount, 1)
    }

    @MainActor
    func testAsyncWorldTileRenderCompletesAndDropsStaleGenerations() {
        let view = InkCanvasUIView(frame: CGRect(x: 0, y: 0, width: 1000, height: 800))
        var strokeA = StrokeElement(
            id: "a",
            isHighlighter: false,
            colorHex: "#1E293B",
            width: 4,
            opacity: 1.0,
            points: [CGPoint(x: 50, y: 50), CGPoint(x: 90, y: 90)],
            rawPathD: nil,
            bounds: .zero
        )
        strokeA.bounds = Geometry.computeStrokeBounds(strokeA)

        var strokeB = StrokeElement(
            id: "b",
            isHighlighter: false,
            colorHex: "#1E293B",
            width: 4,
            opacity: 1.0,
            points: [CGPoint(x: 450, y: 50), CGPoint(x: 490, y: 90)],
            rawPathD: nil,
            bounds: .zero
        )
        strokeB.bounds = Geometry.computeStrokeBounds(strokeB)

        let url = URL(fileURLWithPath: "/tmp/async-tiles.svg")
        view.syncFromSwiftUI(
            documentURL: url,
            elements: [.stroke(strokeA)],
            elementsVersion: 1,
            camera: CameraState(offset: .zero, zoom: 1.0),
            bgColor: .warm,
            guide: .dots,
            pageLayout: .infinite,
            tool: .pen,
            colorHex: "#1E293B",
            strokeSize: 4.5,
            pencilOnly: true,
            isReadMode: false,
            selectedIDs: []
        )
        view.syncFromSwiftUI(
            documentURL: url,
            elements: [.stroke(strokeB)],
            elementsVersion: 2,
            camera: CameraState(offset: .zero, zoom: 1.0),
            bgColor: .warm,
            guide: .dots,
            pageLayout: .infinite,
            tool: .pen,
            colorHex: "#1E293B",
            strokeSize: 4.5,
            pencilOnly: true,
            isReadMode: false,
            selectedIDs: []
        )

        view.waitForPendingTileRendersForTesting()
        XCTAssertEqual(view.populatedInkTileCount, 1)
    }

    func testImageProcessorDecodeHandlesWhitespaceBase64() throws {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16))
        let img = renderer.image { ctx in
            UIColor.systemBlue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        }
        let processed = try XCTUnwrap(ImageProcessor.process(img))
        let chunked = stride(from: 0, to: processed.base64Data.count, by: 24).map { offset -> String in
            let start = processed.base64Data.index(processed.base64Data.startIndex, offsetBy: offset)
            let end = processed.base64Data.index(start, offsetBy: min(24, processed.base64Data.distance(from: start, to: processed.base64Data.endIndex)))
            return String(processed.base64Data[start..<end])
        }.joined(separator: "\n ")

        XCTAssertNotNil(ImageProcessor.decode(base64: chunked))
        XCTAssertNotNil(ImageProcessor.decodeThumbnail(base64: chunked, maxPixelSize: 64))
    }

    func testLassoPolygonBoundsPreFilter() {
        let polygon = [
            CGPoint(x: 0, y: 0),
            CGPoint(x: 100, y: 0),
            CGPoint(x: 100, y: 100),
            CGPoint(x: 0, y: 100)
        ]
        let polyBox = Geometry.polygonBounds(polygon)
        XCTAssertEqual(polyBox, CGRect(x: 0, y: 0, width: 100, height: 100))

        var farStroke = StrokeElement(
            id: "far",
            isHighlighter: false,
            colorHex: "#1E293B",
            width: 3,
            opacity: 1,
            points: [CGPoint(x: 500, y: 500), CGPoint(x: 550, y: 550)],
            rawPathD: nil,
            bounds: .zero
        )
        farStroke.bounds = Geometry.computeStrokeBounds(farStroke)
        XCTAssertFalse(Geometry.isElementInLasso(.stroke(farStroke), polygon: polygon, polygonBounds: polyBox))

        var insideStroke = StrokeElement(
            id: "inside",
            isHighlighter: false,
            colorHex: "#1E293B",
            width: 3,
            opacity: 1,
            points: [CGPoint(x: 20, y: 20), CGPoint(x: 80, y: 80)],
            rawPathD: nil,
            bounds: .zero
        )
        insideStroke.bounds = Geometry.computeStrokeBounds(insideStroke)
        XCTAssertTrue(Geometry.isElementInLasso(.stroke(insideStroke), polygon: polygon, polygonBounds: polyBox))
    }

    func testPDFExportInfiniteDotsUsesPatternAndStaysCompact() throws {
        var s1 = StrokeElement(
            id: "s1",
            isHighlighter: false,
            colorHex: "#1E293B",
            width: 3,
            opacity: 1,
            points: [CGPoint(x: 0, y: 0), CGPoint(x: 20, y: 20)],
            rawPathD: nil,
            bounds: .zero
        )
        s1.bounds = Geometry.computeStrokeBounds(s1)

        var s2 = StrokeElement(
            id: "s2",
            isHighlighter: false,
            colorHex: "#1E293B",
            width: 3,
            opacity: 1,
            points: [CGPoint(x: 9980, y: 9980), CGPoint(x: 10000, y: 10000)],
            rawPathD: nil,
            bounds: .zero
        )
        s2.bounds = Geometry.computeStrokeBounds(s2)

        let doc = NoteDocument(elements: [.stroke(s1), .stroke(s2)], bgColor: .warm, guide: .dots, pageLayout: .infinite)
        let pdfURL = try XCTUnwrap(PDFExporter.exportPDF(doc: doc, fileName: "PerfDotsTest-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: pdfURL) }

        let attrs = try FileManager.default.attributesOfItem(atPath: pdfURL.path)
        let fileSize = (attrs[.size] as? NSNumber)?.intValue ?? Int.max
        XCTAssertLessThan(fileSize, 100_000)

        let pdfDoc = try XCTUnwrap(CGPDFDocument(pdfURL as CFURL))
        XCTAssertEqual(pdfDoc.numberOfPages, 1)
    }

    func testPDFExporterBucketElementsByPage() {
        let layout = PageLayout.paged(preset: .a4, orientation: .portrait, pageCount: 3)
        func makeText(_ id: String, pageIdx: Int) -> CanvasElement {
            let y = layout.pageOriginY(for: pageIdx) + 50
            var t = TextElement(
                id: id,
                text: id,
                origin: CGPoint(x: 40, y: y),
                fontSize: 20,
                colorHex: "#1E293B",
                bounds: .zero
            )
            t.bounds = Geometry.computeTextBounds(t)
            return .text(t)
        }

        let doc = NoteDocument(
            elements: [makeText("p0", pageIdx: 0), makeText("p2", pageIdx: 2), makeText("p0b", pageIdx: 0)],
            bgColor: .warm,
            guide: .dots,
            pageLayout: layout
        )
        let buckets = PDFExporter.bucketElementsByPage(in: doc)
        XCTAssertEqual(buckets.count, 3)
        XCTAssertEqual(buckets[0].map { $0.id }, ["p0", "p0b"])
        XCTAssertTrue(buckets[1].isEmpty)
        XCTAssertEqual(buckets[2].map { $0.id }, ["p2"])
    }

    func testWorkspaceSidebarFlattenTreeRespectsExpansionAndForceExpand() {
        let note1 = FileNode(url: URL(fileURLWithPath: "/root/A/SubA/note1.svg"), name: "note1.svg", isDirectory: false, children: [])
        let subA = FileNode(url: URL(fileURLWithPath: "/root/A/SubA"), name: "SubA", isDirectory: true, children: [note1])
        let folderA = FileNode(url: URL(fileURLWithPath: "/root/A"), name: "A", isDirectory: true, children: [subA])
        let note2 = FileNode(url: URL(fileURLWithPath: "/root/B/note2.svg"), name: "note2.svg", isDirectory: false, children: [])
        let folderB = FileNode(url: URL(fileURLWithPath: "/root/B"), name: "B", isDirectory: true, children: [note2])
        let tree = [folderA, folderB]

        let collapsed = WorkspaceSidebar.flattenTree(tree, expandedFolders: [], forceExpand: false)
        XCTAssertEqual(collapsed.map { $0.node.name }, ["A", "B"])
        XCTAssertEqual(collapsed.map { $0.depth }, [0, 0])

        let partiallyExpanded = WorkspaceSidebar.flattenTree(tree, expandedFolders: [folderA.url], forceExpand: false)
        XCTAssertEqual(partiallyExpanded.map { $0.node.name }, ["A", "SubA", "B"])
        XCTAssertEqual(partiallyExpanded.map { $0.depth }, [0, 1, 0])

        let forced = WorkspaceSidebar.flattenTree(tree, expandedFolders: [], forceExpand: true)
        XCTAssertEqual(forced.map { $0.node.name }, ["A", "SubA", "note1.svg", "B", "note2.svg"])
        XCTAssertEqual(forced.map { $0.depth }, [0, 1, 2, 0, 1])
    }

    @MainActor
    func testWorkspaceManagerBatchImportAndSkipsSymlinks() async throws {
        let sourceDir = tempDir.appendingPathComponent("Sources", isDirectory: true)
        let workspaceDir = tempDir.appendingPathComponent("Workspace", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: workspaceDir, withIntermediateDirectories: true)

        let symlinkLoop = workspaceDir.appendingPathComponent("LoopFolder")
        try FileManager.default.createSymbolicLink(at: symlinkLoop, withDestinationURL: workspaceDir)

        let svg1 = sourceDir.appendingPathComponent("One.svg")
        let svg2 = sourceDir.appendingPathComponent("Two.svg")
        let emptySVG = SVGCodec.serialize(.empty)
        try emptySVG.write(to: svg1, atomically: true, encoding: .utf8)
        try emptySVG.write(to: svg2, atomically: true, encoding: .utf8)

        let manager = WorkspaceManager(
            rootURL: workspaceDir,
            userDefaults: defaults,
            bookmarkKey: "bookmark",
            autoRestore: false
        )

        let lastImported = await manager.importSVGs(from: [svg1, svg2])
        XCTAssertNotNil(lastImported)

        let urls = manager.allSVGURLs()
        let names = Set(urls.map { $0.lastPathComponent })
        XCTAssertEqual(names, Set(["One.svg", "Two.svg"]))
    }
}
