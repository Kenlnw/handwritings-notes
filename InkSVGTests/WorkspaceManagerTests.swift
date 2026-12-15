import PDFKit
import XCTest
@testable import InkSVG

@MainActor
final class WorkspaceManagerTests: XCTestCase {
    private var tempDir: URL!
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("InkSVGTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        suiteName = "com.inksvg.tests.\(UUID().uuidString)"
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

    private func makeDoc(text: String) -> NoteDocument {
        var el = TextElement(
            id: ShortID.generate(),
            text: text,
            origin: CGPoint(x: 20, y: 20),
            fontSize: 22,
            colorHex: "#1E293B",
            bounds: .zero
        )
        el.bounds = Geometry.computeTextBounds(el)
        return NoteDocument(elements: [.text(el)], bgColor: .warm, guide: .dots)
    }

    private func firstText(in doc: NoteDocument) -> String? {
        for el in doc.elements {
            if case .text(let t) = el { return t.text }
        }
        return nil
    }

    func testReadNoteOffMainThrowsOnMissingFile() {
        let missing = tempDir.appendingPathComponent("missing.svg")
        XCTAssertThrowsError(try WorkspaceManager.readNoteOffMain(at: missing))
    }

    func testReadNoteOffMainThrowsOnInvalidUTF8() throws {
        let badFile = tempDir.appendingPathComponent("invalid.svg")
        try Data([0xFF, 0xFE, 0x00, 0xFF]).write(to: badFile)
        XCTAssertThrowsError(try WorkspaceManager.readNoteOffMain(at: badFile))
    }

    func testReadNoteOffMainParsesValidSVG() throws {
        let file = tempDir.appendingPathComponent("valid.svg")
        let doc = makeDoc(text: "Hello InkSVG")
        XCTAssertTrue(WorkspaceManager.writeDocumentToDisk(doc, to: file))

        let parsed = try WorkspaceManager.readNoteOffMain(at: file)
        XCTAssertEqual(firstText(in: parsed), "Hello InkSVG")
    }

    func testDeleteFileCancelsPendingSaveAndDoesNotResurrect() throws {
        let initURL = tempDir.appendingPathComponent("init.svg")
        let targetURL = tempDir.appendingPathComponent("victim.svg")
        XCTAssertTrue(WorkspaceManager.writeDocumentToDisk(makeDoc(text: "initial"), to: targetURL))

        let firstWriteStarted = DispatchSemaphore(value: 0)
        let releaseGate = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var wroteVictim = false

        let coordinator = SaveCoordinator { doc, url in
            if url == initURL.standardizedFileURL {
                firstWriteStarted.signal()
                _ = releaseGate.wait(timeout: .now() + 5.0)
            } else if url == targetURL.standardizedFileURL {
                lock.lock()
                wroteVictim = true
                lock.unlock()
            }
            return WorkspaceManager.writeDocumentToDisk(doc, to: url)
        }

        let manager = WorkspaceManager(
            rootURL: tempDir,
            userDefaults: defaults,
            bookmarkKey: "bookmark",
            saveCoordinator: coordinator,
            autoRestore: false
        )

        manager.writeNoteAsync(makeDoc(text: "gate"), to: initURL)
        firstWriteStarted.wait()

        manager.writeNoteAsync(makeDoc(text: "edited"), to: targetURL)
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.15) {
            releaseGate.signal()
        }
        manager.deleteItem(at: targetURL)
        manager.waitForPendingSaves()

        lock.lock()
        let didWriteVictim = wroteVictim
        lock.unlock()

        XCTAssertFalse(didWriteVictim)
        XCTAssertFalse(FileManager.default.fileExists(atPath: targetURL.path))
    }

    func testDeleteFolderCancelsPendingSaveAndDoesNotResurrect() throws {
        let initURL = tempDir.appendingPathComponent("init.svg")
        let folderURL = tempDir.appendingPathComponent("FolderToDelete", isDirectory: true)
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        let noteInFolder = folderURL.appendingPathComponent("inside.svg")
        XCTAssertTrue(WorkspaceManager.writeDocumentToDisk(makeDoc(text: "inside"), to: noteInFolder))

        let firstWriteStarted = DispatchSemaphore(value: 0)
        let releaseGate = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var wroteInside = false

        let coordinator = SaveCoordinator { doc, url in
            if url == initURL.standardizedFileURL {
                firstWriteStarted.signal()
                _ = releaseGate.wait(timeout: .now() + 5.0)
            } else if url == noteInFolder.standardizedFileURL {
                lock.lock()
                wroteInside = true
                lock.unlock()
            }
            return WorkspaceManager.writeDocumentToDisk(doc, to: url)
        }

        let manager = WorkspaceManager(
            rootURL: tempDir,
            userDefaults: defaults,
            bookmarkKey: "bookmark",
            saveCoordinator: coordinator,
            autoRestore: false
        )

        manager.writeNoteAsync(makeDoc(text: "gate"), to: initURL)
        firstWriteStarted.wait()

        manager.writeNoteAsync(makeDoc(text: "updated"), to: noteInFolder)
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.15) {
            releaseGate.signal()
        }
        manager.deleteItem(at: folderURL)
        manager.waitForPendingSaves()

        lock.lock()
        let didWriteInside = wroteInside
        lock.unlock()

        XCTAssertFalse(didWriteInside)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folderURL.path))
    }

    func testRenameWaitsForPendingSaveAndPreservesLatestContent() throws {
        let manager = WorkspaceManager(
            rootURL: tempDir,
            userDefaults: defaults,
            bookmarkKey: "bookmark",
            autoRestore: false
        )

        let originalURL = try XCTUnwrap(manager.createNote(in: tempDir, preferredName: "Before", initialDocument: makeDoc(text: "v1")))
        manager.writeNoteAsync(makeDoc(text: "v2-latest"), to: originalURL)

        let renamedURL = try XCTUnwrap(manager.renameItem(at: originalURL, newName: "After"))
        let loaded = try WorkspaceManager.readNoteOffMain(at: renamedURL)
        XCTAssertEqual(firstText(in: loaded), "v2-latest")
    }

    func testDuplicateWaitsForPendingSaveAndCopiesLatestContent() throws {
        let manager = WorkspaceManager(
            rootURL: tempDir,
            userDefaults: defaults,
            bookmarkKey: "bookmark",
            autoRestore: false
        )

        let originalURL = try XCTUnwrap(manager.createNote(in: tempDir, preferredName: "Source", initialDocument: makeDoc(text: "v1")))
        manager.writeNoteAsync(makeDoc(text: "v2-latest"), to: originalURL)

        let copyURL = try XCTUnwrap(manager.duplicateItem(at: originalURL))
        let loaded = try WorkspaceManager.readNoteOffMain(at: copyURL)
        XCTAssertEqual(firstText(in: loaded), "v2-latest")
    }

    func testRestoreSavedWorkspaceClearsCorruptBookmarkAndFallsBack() {
        defaults.set(Data([0x01, 0x02, 0x03]), forKey: "bookmark")
        let manager = WorkspaceManager(
            rootURL: nil,
            userDefaults: defaults,
            bookmarkKey: "bookmark",
            autoRestore: true
        )

        XCTAssertFalse(manager.isCustomWorkspace)
        XCTAssertNil(defaults.data(forKey: "bookmark"))
    }

    func testRestoreSavedWorkspaceClearsDeletedFolderBookmarkAndFallsBack() throws {
        let customDir = tempDir.appendingPathComponent("CustomWorkspace", isDirectory: true)
        try FileManager.default.createDirectory(at: customDir, withIntermediateDirectories: true)
        let bookmark = try customDir.bookmarkData(
            options: .minimalBookmark,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        defaults.set(bookmark, forKey: "bookmark")
        try FileManager.default.removeItem(at: customDir)

        let manager = WorkspaceManager(
            rootURL: nil,
            userDefaults: defaults,
            bookmarkKey: "bookmark",
            autoRestore: true
        )

        XCTAssertFalse(manager.isCustomWorkspace)
        XCTAssertNil(defaults.data(forKey: "bookmark"))
    }

    func testCreateNoteReturnsNilInUnwritableDirectory() throws {
        let blockingFile = tempDir.appendingPathComponent("not-a-directory")
        try Data("block".utf8).write(to: blockingFile)

        let manager = WorkspaceManager(
            rootURL: tempDir,
            userDefaults: defaults,
            bookmarkKey: "bookmark",
            autoRestore: false
        )

        let created = manager.createNote(in: blockingFile, preferredName: "Fail")
        XCTAssertNil(created)
    }

    func testWorkspaceManagerListsRenamesDuplicatesAndImportsPDFs() async throws {
        let sourceDir = tempDir.appendingPathComponent("PDFSource", isDirectory: true)
        let workspaceDir = tempDir.appendingPathComponent("PDFWorkspace", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: workspaceDir, withIntermediateDirectories: true)

        let srcPDF = sourceDir.appendingPathComponent("Slides.pdf")
        let pageBounds = CGRect(x: 0, y: 0, width: 640, height: 360)
        try UIGraphicsPDFRenderer(bounds: pageBounds).writePDF(to: srcPDF) { ctx in
            ctx.beginPage(withBounds: pageBounds, pageInfo: [:])
        }

        let manager = WorkspaceManager(
            rootURL: workspaceDir,
            userDefaults: defaults,
            bookmarkKey: "bookmark",
            autoRestore: false
        )

        let imported = await manager.importSVGs(from: [srcPDF])
        let importedURL = try XCTUnwrap(imported)
        XCTAssertEqual(importedURL.pathExtension.lowercased(), "pdf")
        XCTAssertTrue(manager.allSVGURLs().contains { $0.standardizedFileURL == importedURL.standardizedFileURL })

        let doc = try WorkspaceManager.readNoteOffMain(at: importedURL)
        XCTAssertEqual(doc.pageLayout.pageCount, 1)

        let renamed = try XCTUnwrap(manager.renameItem(at: importedURL, newName: "Lecture 1"))
        XCTAssertEqual(renamed.lastPathComponent, "Lecture 1.pdf")

        let duplicated = try XCTUnwrap(manager.duplicateItem(at: renamed))
        XCTAssertEqual(duplicated.lastPathComponent, "Lecture 1 Copy.pdf")
    }
}
