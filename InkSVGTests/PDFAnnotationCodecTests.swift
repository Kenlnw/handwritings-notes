import CoreGraphics
import PDFKit
import UIKit
import XCTest
@testable import InkSVG

final class PDFAnnotationCodecTests: XCTestCase {
    private var tempDir: URL!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("InkSVGPDFTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        tempDir = nil
        super.tearDown()
    }

    private func makeSamplePDF(at url: URL) throws {
        let page0Bounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let page1Bounds = CGRect(x: 0, y: 0, width: 792, height: 612)
        let page2Bounds = CGRect(x: 0, y: 0, width: 612, height: 792)

        let renderer = UIGraphicsPDFRenderer(bounds: page0Bounds)
        try renderer.writePDF(to: url) { ctx in
            ctx.beginPage(withBounds: page0Bounds, pageInfo: [:])
            UIColor.white.setFill()
            ctx.fill(page0Bounds)

            ctx.beginPage(withBounds: page1Bounds, pageInfo: [:])
            UIColor.white.setFill()
            ctx.fill(page1Bounds)

            ctx.beginPage(withBounds: page2Bounds, pageInfo: [:])
            UIColor.white.setFill()
            ctx.fill(page2Bounds)
        }

        let pdfDoc = try XCTUnwrap(PDFDocument(url: url))
        let page1 = try XCTUnwrap(pdfDoc.page(at: 1))
        let linkAnn = PDFAnnotation(bounds: CGRect(x: 40, y: 40, width: 120, height: 24), forType: .link, withProperties: nil)
        linkAnn.url = URL(string: "https://example.com")
        page1.addAnnotation(linkAnn)

        let thirdPartyInk = PDFAnnotation(bounds: CGRect(x: 200, y: 200, width: 80, height: 80), forType: .ink, withProperties: nil)
        thirdPartyInk.userName = "OtherApp"
        thirdPartyInk.color = .systemGreen
        let thirdPath = UIBezierPath()
        thirdPath.move(to: CGPoint(x: 10, y: 10))
        thirdPath.addLine(to: CGPoint(x: 60, y: 60))
        thirdPartyInk.add(thirdPath)
        page1.addAnnotation(thirdPartyInk)

        let page2 = try XCTUnwrap(pdfDoc.page(at: 2))
        page2.rotation = 90

        XCTAssertTrue(pdfDoc.write(to: url))
    }

    func testPageLayoutVariablePageRectsAndVisibleRange() {
        let layout = PageLayout.fromPageSizes([
            CGSize(width: 612, height: 792),
            CGSize(width: 792, height: 612),
            CGSize(width: 500, height: 1000)
        ], pageGap: 32)

        XCTAssertEqual(layout.pageWidth, 792)
        XCTAssertEqual(layout.pageCount, 3)
        XCTAssertEqual(layout.pageRect(for: 0), CGRect(x: 90, y: 0, width: 612, height: 792))
        XCTAssertEqual(layout.pageRect(for: 1), CGRect(x: 0, y: 824, width: 792, height: 612))
        XCTAssertEqual(layout.pageRect(for: 2), CGRect(x: 146, y: 1468, width: 500, height: 1000))
        XCTAssertEqual(layout.totalHeight, 2468)

        XCTAssertEqual(layout.pageIndex(containing: CGPoint(x: 150, y: 100)), 0)
        XCTAssertNil(layout.pageIndex(containing: CGPoint(x: 10, y: 100)))
        XCTAssertNil(layout.pageIndex(containing: CGPoint(x: 300, y: 800)))
        XCTAssertEqual(layout.nearestPageIndex(forWorldY: 850), 1)
        XCTAssertEqual(layout.visiblePageRange(inWorldY: 100...900), 0...2)
    }

    func testPDFAnnotationRoundTripAcrossMixedSizesAndRotatedPage() throws {
        let pdfURL = tempDir.appendingPathComponent("Sample.pdf")
        try makeSamplePDF(at: pdfURL)

        var doc = try PDFAnnotationCodec.read(from: pdfURL)
        XCTAssertTrue(doc.elements.isEmpty)
        XCTAssertEqual(doc.pageLayout.pageCount, 3)
        XCTAssertEqual(doc.pageLayout.pageRect(for: 2).size, CGSize(width: 792, height: 612))

        let p0 = doc.pageLayout.pageRect(for: 0)
        var pen = StrokeElement(
            id: "pen1",
            isHighlighter: false,
            colorHex: "#2563EB",
            width: 4,
            opacity: 1.0,
            points: [
                CGPoint(x: p0.minX + 50, y: p0.minY + 60),
                CGPoint(x: p0.minX + 160, y: p0.minY + 140)
            ],
            rawPathD: nil,
            bounds: .zero
        )
        pen.bounds = Geometry.computeStrokeBounds(pen)

        let p1 = doc.pageLayout.pageRect(for: 1)
        var hl = StrokeElement(
            id: "hl1",
            isHighlighter: true,
            colorHex: "#FBBF24",
            width: 18,
            opacity: 0.36,
            points: [
                CGPoint(x: p1.minX + 80, y: p1.minY + 120),
                CGPoint(x: p1.minX + 260, y: p1.minY + 120)
            ],
            rawPathD: nil,
            bounds: .zero
        )
        hl.bounds = Geometry.computeStrokeBounds(hl)

        let p2 = doc.pageLayout.pageRect(for: 2)
        var line = ShapeElement(
            id: "line1",
            shape: .line,
            colorHex: "#1E293B",
            strokeWidth: 3,
            fillHex: "none",
            start: CGPoint(x: p2.minX + 40, y: p2.minY + 50),
            end: CGPoint(x: p2.minX + 190, y: p2.minY + 110),
            bounds: .zero
        )
        line.bounds = Geometry.computeShapeBounds(line)

        var arrow = ShapeElement(
            id: "arrow1",
            shape: .arrow,
            colorHex: "#DC2626",
            strokeWidth: 3.5,
            fillHex: "none",
            start: CGPoint(x: p2.minX + 220, y: p2.minY + 80),
            end: CGPoint(x: p2.minX + 340, y: p2.minY + 160),
            bounds: .zero
        )
        arrow.bounds = Geometry.computeShapeBounds(arrow)

        var rect = ShapeElement(
            id: "rect1",
            shape: .rect,
            colorHex: "#16A34A",
            strokeWidth: 2.5,
            fillHex: "#FF0000",
            start: CGPoint(x: p2.minX + 60, y: p2.minY + 200),
            end: CGPoint(x: p2.minX + 200, y: p2.minY + 300),
            bounds: .zero
        )
        rect.bounds = Geometry.computeShapeBounds(rect)

        var ellipse = ShapeElement(
            id: "ell1",
            shape: .ellipse,
            colorHex: "#2563EB",
            strokeWidth: 2.5,
            fillHex: "none",
            start: CGPoint(x: p2.minX + 250, y: p2.minY + 220),
            end: CGPoint(x: p2.minX + 370, y: p2.minY + 320),
            bounds: .zero
        )
        ellipse.bounds = Geometry.computeShapeBounds(ellipse)

        var textEl = TextElement(
            id: "txt1",
            text: "Rotated Page Note",
            origin: CGPoint(x: p2.minX + 80, y: p2.minY + 360),
            fontSize: 20,
            colorHex: "#1E293B",
            bounds: .zero
        )
        textEl.bounds = Geometry.computeTextBounds(textEl)

        doc.elements = [
            .stroke(pen),
            .stroke(hl),
            .shape(line),
            .shape(arrow),
            .shape(rect),
            .shape(ellipse),
            .text(textEl)
        ]

        XCTAssertTrue(PDFAnnotationCodec.write(doc, to: pdfURL))

        let reloaded = try PDFAnnotationCodec.read(from: pdfURL)
        XCTAssertEqual(reloaded.elements.count, 7)

        let byID = Dictionary(uniqueKeysWithValues: reloaded.elements.map { ($0.id, $0) })

        if case .stroke(let rPen)? = byID["pen1"] {
            XCTAssertFalse(rPen.isHighlighter)
            XCTAssertEqual(rPen.points[0].x, pen.points[0].x, accuracy: 1.0)
            XCTAssertEqual(rPen.points[0].y, pen.points[0].y, accuracy: 1.0)
            XCTAssertEqual(rPen.points[1].x, pen.points[1].x, accuracy: 1.0)
            XCTAssertEqual(rPen.points[1].y, pen.points[1].y, accuracy: 1.0)
        } else {
            XCTFail("Expected pen1")
        }

        if case .stroke(let rHL)? = byID["hl1"] {
            XCTAssertTrue(rHL.isHighlighter)
            XCTAssertEqual(rHL.opacity, 0.36, accuracy: 0.03)
            XCTAssertEqual(rHL.width, 18, accuracy: 0.5)
            XCTAssertEqual(rHL.points[0].x, hl.points[0].x, accuracy: 1.0)
            XCTAssertEqual(rHL.points[0].y, hl.points[0].y, accuracy: 1.0)
        } else {
            XCTFail("Expected hl1")
        }

        if case .shape(let rLine)? = byID["line1"] {
            XCTAssertEqual(rLine.shape, .line)
            XCTAssertEqual(rLine.start.x, line.start.x, accuracy: 1.0)
            XCTAssertEqual(rLine.start.y, line.start.y, accuracy: 1.0)
            XCTAssertEqual(rLine.end.x, line.end.x, accuracy: 1.0)
            XCTAssertEqual(rLine.end.y, line.end.y, accuracy: 1.0)
        } else {
            XCTFail("Expected line1")
        }

        if case .shape(let rArrow)? = byID["arrow1"] {
            XCTAssertEqual(rArrow.shape, .arrow)
            XCTAssertEqual(rArrow.start.x, arrow.start.x, accuracy: 1.0)
            XCTAssertEqual(rArrow.end.y, arrow.end.y, accuracy: 1.0)
        } else {
            XCTFail("Expected arrow1")
        }

        if case .shape(let rRect)? = byID["rect1"] {
            XCTAssertEqual(rRect.shape, .rect)
            XCTAssertEqual(rRect.fillHex, "#FF0000")
            XCTAssertEqual(rRect.start.x, rect.start.x, accuracy: 1.0)
            XCTAssertEqual(rRect.end.y, rect.end.y, accuracy: 1.0)
        } else {
            XCTFail("Expected rect1")
        }

        if case .shape(let rEll)? = byID["ell1"] {
            XCTAssertEqual(rEll.shape, .ellipse)
            XCTAssertEqual(rEll.fillHex, "none")
            XCTAssertEqual(rEll.start.x, ellipse.start.x, accuracy: 1.0)
            XCTAssertEqual(rEll.end.y, ellipse.end.y, accuracy: 1.0)
        } else {
            XCTFail("Expected ell1")
        }

        if case .text(let rTxt)? = byID["txt1"] {
            XCTAssertEqual(rTxt.text, "Rotated Page Note")
            XCTAssertEqual(rTxt.origin.x, textEl.origin.x, accuracy: 1.0)
            XCTAssertEqual(rTxt.origin.y, textEl.origin.y, accuracy: 1.0)
        } else {
            XCTFail("Expected txt1")
        }

        let rawPDF = try XCTUnwrap(PDFDocument(url: pdfURL))
        let rawPage1 = try XCTUnwrap(rawPDF.page(at: 1))
        XCTAssertTrue(rawPage1.annotations.contains { $0.type == "Link" })
        XCTAssertTrue(rawPage1.annotations.contains { $0.userName == "OtherApp" })
    }

    func testErasingAllInkSVGAnnotationsPreservesThirdPartyAnnotations() throws {
        let pdfURL = tempDir.appendingPathComponent("ErasePreserve.pdf")
        try makeSamplePDF(at: pdfURL)

        var doc = try PDFAnnotationCodec.read(from: pdfURL)
        let p1 = doc.pageLayout.pageRect(for: 1)
        var stroke = StrokeElement(
            id: "s1",
            isHighlighter: false,
            colorHex: "#1E293B",
            width: 3,
            opacity: 1,
            points: [CGPoint(x: p1.minX + 50, y: p1.minY + 50), CGPoint(x: p1.minX + 90, y: p1.minY + 90)],
            rawPathD: nil,
            bounds: .zero
        )
        stroke.bounds = Geometry.computeStrokeBounds(stroke)
        doc.elements = [.stroke(stroke)]
        XCTAssertTrue(PDFAnnotationCodec.write(doc, to: pdfURL))

        doc.elements = []
        XCTAssertTrue(PDFAnnotationCodec.write(doc, to: pdfURL))

        let reloaded = try PDFAnnotationCodec.read(from: pdfURL)
        XCTAssertTrue(reloaded.elements.isEmpty)

        let rawPDF = try XCTUnwrap(PDFDocument(url: pdfURL))
        let rawPage1 = try XCTUnwrap(rawPDF.page(at: 1))
        XCTAssertTrue(rawPage1.annotations.contains { $0.type == "Link" })
        XCTAssertTrue(rawPage1.annotations.contains { $0.userName == "OtherApp" })
    }

    func testPDFPageBackgroundProviderRendersUprightRotatedPageAndCaches() throws {
        let pdfURL = tempDir.appendingPathComponent("Provider.pdf")
        try makeSamplePDF(at: pdfURL)

        let provider = PDFPageBackgroundProvider(url: pdfURL)
        XCTAssertEqual(provider.pageCount, 3)

        let rotatedImg = try XCTUnwrap(provider.renderPageSync(pageIndex: 2, maxPixelSize: 1024))
        XCTAssertGreaterThan(rotatedImg.width, rotatedImg.height)

        let page0Img = try XCTUnwrap(provider.renderPageSync(pageIndex: 0, maxPixelSize: 1024))
        XCTAssertGreaterThan(page0Img.height, page0Img.width)
        XCTAssertNotNil(provider.cachedImage(pageIndex: 0, bucket: 1024))
    }

    func testPDFPageBackgroundProviderRenderTileSyncLODAndOffPage() throws {
        let pdfURL = tempDir.appendingPathComponent("TileProvider.pdf")
        try makeSamplePDF(at: pdfURL)

        let doc = try PDFAnnotationCodec.read(from: pdfURL)
        let provider = PDFPageBackgroundProvider(url: pdfURL)
        let page0 = doc.pageLayout.pageRect(for: 0)
        let page2 = doc.pageLayout.pageRect(for: 2)

        let tile1x = try XCTUnwrap(
            provider.renderTileSync(
                tileWorldRect: CGRect(x: page0.minX, y: page0.minY, width: 384, height: 384),
                pageLayout: doc.pageLayout,
                tilePoints: 384,
                lodZoom: 1.0,
                screenScale: 2.0
            )
        )
        XCTAssertEqual(tile1x.width, 768)
        XCTAssertEqual(tile1x.height, 768)

        let tile4x = try XCTUnwrap(
            provider.renderTileSync(
                tileWorldRect: CGRect(x: page2.minX, y: page2.minY, width: 96, height: 96),
                pageLayout: doc.pageLayout,
                tilePoints: 384,
                lodZoom: 4.0,
                screenScale: 2.0
            )
        )
        XCTAssertEqual(tile4x.width, 768)
        XCTAssertEqual(tile4x.height, 768)

        let offPage = provider.renderTileSync(
            tileWorldRect: CGRect(x: 2500, y: 0, width: 384, height: 384),
            pageLayout: doc.pageLayout,
            tilePoints: 384,
            lodZoom: 1.0,
            screenScale: 2.0
        )
        XCTAssertNil(offPage)
    }

    func testInkCanvasUIViewPopulatesPDFTilesAndPreservesOnPan() throws {
        let pdfURL = tempDir.appendingPathComponent("CanvasTiles.pdf")
        try makeSamplePDF(at: pdfURL)
        let doc = try PDFAnnotationCodec.read(from: pdfURL)

        let canvas = InkCanvasUIView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        canvas.renderTilesSynchronously = true
        canvas.syncFromSwiftUI(
            documentURL: pdfURL,
            elements: doc.elements,
            elementsVersion: 1,
            camera: CameraState(offset: .zero, zoom: 1.0),
            bgColor: .white,
            guide: .none,
            pageLayout: doc.pageLayout,
            tool: .pen,
            colorHex: "#1E293B",
            strokeSize: 3,
            pencilOnly: false,
            isReadMode: false,
            selectedIDs: []
        )

        XCTAssertGreaterThan(canvas.populatedPDFTileCount, 0)
        canvas.applyPanDeltaForTesting(dx: -40, dy: -60)
        XCTAssertGreaterThan(canvas.populatedPDFTileCount, 0)
    }
}
