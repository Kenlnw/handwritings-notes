import CoreGraphics
import SwiftUI
import UIKit
import XCTest
@testable import InkSVG

final class Section2BugFixesTests: XCTestCase {
    private var tempDir: URL!
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("InkSVGS2Tests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        suiteName = "com.inksvg.s2.\(UUID().uuidString)"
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

    func testDisplayP3ColorHexStringIsValidAndClamped() {
        let p3Red = UIColor(displayP3Red: 1.0, green: 0.0, blue: 0.0, alpha: 1.0)
        let hex = p3Red.hexString
        XCTAssertEqual(hex.count, 7)
        XCTAssertEqual(hex, "#FF0000")

        let gray = UIColor(white: 0.5, alpha: 1.0)
        XCTAssertEqual(gray.hexString.count, 7)
        XCTAssertTrue(gray.hexString.hasPrefix("#"))
    }

    func testEightDigitHexParsesAsRRGGBBAA() {
        let color = UIColor(hex: "#FF000080")
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        XCTAssertTrue(color.getRed(&r, green: &g, blue: &b, alpha: &a))
        XCTAssertEqual(r, 1.0, accuracy: 0.01)
        XCTAssertEqual(g, 0.0, accuracy: 0.01)
        XCTAssertEqual(b, 0.0, accuracy: 0.01)
        XCTAssertEqual(a, 128.0 / 255.0, accuracy: 0.01)
    }

    func testImageProcessorProcessUsesPixelsNotPointsForRetinaImages() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 300), format: format)
        let retinaImg = renderer.image { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
        }

        let processed = try XCTUnwrap(ImageProcessor.process(retinaImg, maxDimension: 1600))
        XCTAssertEqual(processed.pixelSize.width, 1200, accuracy: 1)
        XCTAssertEqual(processed.pixelSize.height, 900, accuracy: 1)
    }

    func testImageCacheIDDistinguishesDifferentImagesWithSameID() {
        let keyA = ImageProcessor.cacheID(for: "same-id", base64: String(repeating: "A", count: 500))
        let keyB = ImageProcessor.cacheID(for: "same-id", base64: String(repeating: "B", count: 500))
        XCTAssertNotEqual(keyA, keyB)
    }

    func testPDFExportUsesFullResNot384pxThumbnail() throws {
        let blueFormat = UIGraphicsImageRendererFormat()
        blueFormat.scale = 1.0
        blueFormat.opaque = true
        let blueImg = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 600), format: blueFormat).image { ctx in
            UIColor(red: 0, green: 0, blue: 1, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 600, height: 600))
        }
        let processed = try XCTUnwrap(ImageProcessor.process(blueImg, maxDimension: 1600))
        let imgEl = ImageElement(
            id: "pdf-img-1",
            mimeType: processed.mimeType,
            base64Data: processed.base64Data,
            frame: CGRect(x: 0, y: 0, width: 600, height: 600)
        )

        let redThumb = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 32), format: blueFormat).image { ctx in
            UIColor(red: 1, green: 0, blue: 0, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        }
        let cacheKey = ImageProcessor.cacheID(for: imgEl.id, base64: imgEl.base64Data)
        ImageProcessor.storeImage(redThumb, id: cacheKey, bucket: 384)

        let probe = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20), format: blueFormat).image { rendererCtx in
            PDFExporter.drawElement(in: rendererCtx.cgContext, element: .image(imgEl))
        }
        let cg = try XCTUnwrap(probe.cgImage)
        var pixel = [UInt8](repeating: 0, count: 4)
        let ctx = try XCTUnwrap(CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertGreaterThan(pixel[2], 200)
        XCTAssertLessThan(pixel[0], 50)
    }

    func testRawPathDTranslateScaleAndSVGTransformRoundTrip() throws {
        let svg = """
        <?xml version="1.0" encoding="UTF-8"?>
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 500 500">
          <g transform="translate(100, 50)">
            <path data-id="c1" d="M10 10 C20 10 30 20 40 40 Z" stroke="#1E293B" stroke-width="4" fill="none" />
          </g>
        </svg>
        """
        let doc = SVGCodec.parse(svg)
        let parsedEl = try XCTUnwrap(doc.elements.first)
        guard case .stroke(let parsedStroke) = parsedEl else {
            return XCTFail("Expected stroke element")
        }
        let rawD = try XCTUnwrap(parsedStroke.rawPathD)
        XCTAssertTrue(rawD.contains("110"))
        XCTAssertEqual(parsedStroke.bounds.minX, 107, accuracy: 2.0)
        XCTAssertEqual(parsedStroke.bounds.minY, 57, accuracy: 2.0)

        let translated = parsedEl.translated(dx: 20, dy: 30)
        guard case .stroke(let movedStroke) = translated else {
            return XCTFail("Expected stroke element")
        }
        XCTAssertTrue(try XCTUnwrap(movedStroke.rawPathD).contains("130"))
        XCTAssertEqual(movedStroke.bounds.minX, 127, accuracy: 2.0)

        let scaled = translated.scaled(origin: CGPoint(x: 130, y: 80), sx: 2.0, sy: 2.0)
        guard case .stroke(let scaledStroke) = scaled else {
            return XCTFail("Expected stroke element")
        }
        XCTAssertGreaterThan(scaledStroke.bounds.width, movedStroke.bounds.width * 1.8)
    }

    func testTextBlankLinesRoundTripWithoutTurningIntoSpaces() throws {
        let originalText = "First line\n\nThird line\n\n\nSixth line"
        var textEl = TextElement(
            id: "t-blank",
            text: originalText,
            origin: CGPoint(x: 40, y: 40),
            fontSize: 20,
            colorHex: "#1E293B",
            bounds: .zero
        )
        textEl.bounds = Geometry.computeTextBounds(textEl)
        let doc = NoteDocument(elements: [.text(textEl)], bgColor: .warm, guide: .dots)

        let svg = SVGCodec.serialize(doc)
        let parsed = SVGCodec.parse(svg)
        guard case .text(let decoded)? = parsed.elements.first else {
            return XCTFail("Expected decoded text element")
        }
        XCTAssertEqual(decoded.text, originalText)
    }

    func testCoreTextBoundsMeasureCJKAccurately() {
        var textEl = TextElement(
            id: "cjk",
            text: "日本語の長いテスト文字列テスト",
            origin: .zero,
            fontSize: 24,
            colorHex: "#1E293B",
            bounds: .zero
        )
        textEl.bounds = Geometry.computeTextBounds(textEl)
        XCTAssertGreaterThan(textEl.bounds.width, 280)
    }

    func testArrowBoundsCoverArrowheadWings() {
        let arrow = ShapeElement(
            id: "arr",
            shape: .arrow,
            colorHex: "#1E293B",
            strokeWidth: 10,
            fillHex: "none",
            start: CGPoint(x: 100, y: 100),
            end: CGPoint(x: 200, y: 100),
            bounds: .zero
        )
        let bounds = Geometry.computeShapeBounds(arrow)
        let wingOffset = 42.0 * sin(CGFloat.pi / 6.5)
        XCTAssertLessThanOrEqual(bounds.minY, 100 - wingOffset)
        XCTAssertGreaterThanOrEqual(bounds.maxY, 100 + wingOffset)
    }

    func testHitTestSegmentDetectsFastSwipeAcrossTextAndImage() {
        var textEl = TextElement(
            id: "t-hit",
            text: "Target",
            origin: CGPoint(x: 100, y: 100),
            fontSize: 22,
            colorHex: "#1E293B",
            bounds: .zero
        )
        textEl.bounds = Geometry.computeTextBounds(textEl)

        let imgEl = ImageElement(
            id: "img-hit",
            mimeType: "image/png",
            base64Data: "AA==",
            frame: CGRect(x: 100, y: 100, width: 80, height: 80)
        )

        let swipeStart = CGPoint(x: 0, y: 120)
        let swipeEnd = CGPoint(x: 1000, y: 120)
        XCTAssertTrue(Geometry.hitTestSegment(element: .text(textEl), a: swipeStart, b: swipeEnd, radius: 4))
        XCTAssertTrue(Geometry.hitTestSegment(element: .image(imgEl), a: swipeStart, b: swipeEnd, radius: 4))
    }

    func testNonUniformScaleKeepsImageCenterAlignedWithStrokes() {
        var stroke = StrokeElement(
            id: "s-align",
            isHighlighter: false,
            colorHex: "#1E293B",
            width: 4,
            opacity: 1,
            points: [CGPoint(x: 100, y: 100), CGPoint(x: 200, y: 200)],
            rawPathD: nil,
            bounds: .zero
        )
        stroke.bounds = Geometry.computeStrokeBounds(stroke)
        let image = ImageElement(
            id: "img-align",
            mimeType: "image/png",
            base64Data: "AA==",
            frame: CGRect(x: 100, y: 100, width: 100, height: 100)
        )

        let scaledStroke = CanvasElement.stroke(stroke).scaled(origin: .zero, sx: 2.0, sy: 1.0)
        let scaledImage = CanvasElement.image(image).scaled(origin: .zero, sx: 2.0, sy: 1.0)

        XCTAssertEqual(scaledStroke.bounds.midX, scaledImage.bounds.midX, accuracy: 0.5)
        XCTAssertEqual(scaledStroke.bounds.midY, scaledImage.bounds.midY, accuracy: 0.5)
        XCTAssertEqual(scaledImage.bounds.width, scaledImage.bounds.height, accuracy: 0.5)
    }

    @MainActor
    func testCaseOnlyRenameSucceedsOnAPFS() throws {
        let manager = WorkspaceManager(
            rootURL: tempDir,
            userDefaults: defaults,
            bookmarkKey: "bookmark",
            autoRestore: false
        )
        let original = try XCTUnwrap(manager.createNote(in: tempDir, preferredName: "MyNote"))
        let renamed = try XCTUnwrap(manager.renameItem(at: original, newName: "mynote"))
        XCTAssertEqual(renamed.lastPathComponent, "mynote.svg")
        XCTAssertTrue(FileManager.default.fileExists(atPath: renamed.path))
    }

    @MainActor
    func testTextEditorClampsInsideRightEdge() throws {
        let view = InkCanvasUIView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        view.beginTextEditing(
            id: nil,
            origin: CGPoint(x: 750, y: 570),
            initialText: "Edge",
            fontSize: 20,
            colorHex: "#1E293B"
        )
        let frame = try XCTUnwrap(view.textEditorFrame)
        XCTAssertLessThanOrEqual(frame.maxX, view.bounds.width)
        XCTAssertLessThanOrEqual(frame.maxY, view.bounds.height)
    }
}
