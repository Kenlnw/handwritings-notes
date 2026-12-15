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

    func testInkTileGridRangesAndClamping() {
        let grid = InkTileGrid(
            origin: CGPoint(x: -100, y: -100),
            size: CGSize(width: 1000, height: 800),
            tileSize: 384
        )
        XCTAssertEqual(grid.cols, 3)
        XCTAssertEqual(grid.rows, 3)
        XCTAssertEqual(grid.localRect(col: 2, row: 2), CGRect(x: 768, y: 768, width: 232, height: 32))

        let camera = CameraState(offset: .zero, zoom: 1.0)
        let offGrid = grid.tileRange(
            forWorldRect: CGRect(x: 2000, y: 2000, width: 50, height: 50),
            camera: camera
        )
        XCTAssertNil(offGrid)

        let firstTile = grid.tileRange(
            forWorldRect: CGRect(x: -20, y: -20, width: 80, height: 80),
            camera: camera
        )
        XCTAssertEqual(firstTile?.cols, 0...0)
        XCTAssertEqual(firstTile?.rows, 0...0)

        let spanning = grid.tileRange(
            forWorldRect: CGRect(x: 270, y: 270, width: 40, height: 40),
            camera: camera
        )
        XCTAssertEqual(spanning?.cols, 0...1)
        XCTAssertEqual(spanning?.rows, 0...1)
    }

    @MainActor
    func testInkCanvasTiledRenderPopulatesOnlyTouchedTiles() {
        let view = InkCanvasUIView(frame: CGRect(x: 0, y: 0, width: 1000, height: 800))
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

        XCTAssertEqual(view.totalInkTileCount, 12)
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
