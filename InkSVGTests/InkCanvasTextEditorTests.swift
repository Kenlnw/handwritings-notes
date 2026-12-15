import SwiftUI
import XCTest
@testable import InkSVG

@MainActor
final class InkCanvasTextEditorTests: XCTestCase {
    private var retainedCoordinator: InkCanvasRepresentable.Coordinator?

    override func tearDown() {
        retainedCoordinator = nil
        super.tearDown()
    }

    private func makeCanvas(
        documentURL: URL,
        onCommit: @escaping ([CanvasElement]) -> Void
    ) -> InkCanvasUIView {
        let representable = InkCanvasRepresentable(
            documentURL: documentURL,
            elements: [],
            elementsVersion: 1,
            camera: .constant(CameraState()),
            bgColor: .warm,
            guide: .dots,
            pageLayout: .infinite,
            tool: .text,
            colorHex: "#1E293B",
            strokeSize: 4.5,
            pencilOnly: true,
            isReadMode: false,
            selectedIDs: .constant([]),
            onCommitElements: onCommit,
            onPencilDoubleTap: {},
            onAddPage: {}
        )
        let coordinator = representable.makeCoordinator()
        retainedCoordinator = coordinator
        let view = InkCanvasUIView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        view.coordinator = coordinator
        XCTAssertNotNil(view.coordinator)
        view.syncFromSwiftUI(
            documentURL: documentURL,
            elements: [],
            elementsVersion: 1,
            camera: CameraState(),
            bgColor: .warm,
            guide: .dots,
            pageLayout: .infinite,
            tool: .text,
            colorHex: "#1E293B",
            strokeSize: 4.5,
            pencilOnly: true,
            isReadMode: false,
            selectedIDs: []
        )
        return view
    }

    func testSwitchingDocumentDiscardsActiveTextEditorWithoutCommittingToNewNote() {
        let urlA = URL(fileURLWithPath: "/tmp/noteA.svg")
        let urlB = URL(fileURLWithPath: "/tmp/noteB.svg")
        var commitCount = 0

        let view = makeCanvas(documentURL: urlA) { _ in
            commitCount += 1
        }

        view.beginTextEditing(
            id: nil,
            origin: CGPoint(x: 40, y: 40),
            initialText: "Draft for A",
            fontSize: 20,
            colorHex: "#1E293B"
        )
        XCTAssertTrue(view.isEditingText)

        view.syncFromSwiftUI(
            documentURL: urlB,
            elements: [],
            elementsVersion: 2,
            camera: CameraState(),
            bgColor: .warm,
            guide: .dots,
            pageLayout: .infinite,
            tool: .text,
            colorHex: "#1E293B",
            strokeSize: 4.5,
            pencilOnly: true,
            isReadMode: false,
            selectedIDs: []
        )

        XCTAssertFalse(view.isEditingText)
        XCTAssertEqual(commitCount, 0)
    }

    func testEnteringReadModeCommitsActiveTextEditor() {
        let urlA = URL(fileURLWithPath: "/tmp/noteA.svg")
        var committed: [[CanvasElement]] = []

        let view = makeCanvas(documentURL: urlA) { elements in
            committed.append(elements)
        }

        view.beginTextEditing(
            id: nil,
            origin: CGPoint(x: 40, y: 40),
            initialText: "Keep me",
            fontSize: 20,
            colorHex: "#1E293B"
        )
        XCTAssertTrue(view.isEditingText)

        view.syncFromSwiftUI(
            documentURL: urlA,
            elements: [],
            elementsVersion: 1,
            camera: CameraState(),
            bgColor: .warm,
            guide: .dots,
            pageLayout: .infinite,
            tool: .text,
            colorHex: "#1E293B",
            strokeSize: 4.5,
            pencilOnly: true,
            isReadMode: true,
            selectedIDs: []
        )

        XCTAssertFalse(view.isEditingText)
        XCTAssertEqual(committed.count, 1)
        if case .text(let t)? = committed.first?.first {
            XCTAssertEqual(t.text, "Keep me")
        } else {
            XCTFail("Expected committed text element")
        }
    }

    func testCommitTextEditorCommitsToCurrentNote() {
        let urlA = URL(fileURLWithPath: "/tmp/noteA.svg")
        var committed: [[CanvasElement]] = []

        let view = makeCanvas(documentURL: urlA) { elements in
            committed.append(elements)
        }

        view.beginTextEditing(
            id: nil,
            origin: CGPoint(x: 30, y: 50),
            initialText: "Saved note text",
            fontSize: 22,
            colorHex: "#1E293B"
        )
        view.commitTextEditorIfActive()

        XCTAssertFalse(view.isEditingText)
        XCTAssertEqual(committed.count, 1)
        if case .text(let t)? = committed.first?.first {
            XCTAssertEqual(t.text, "Saved note text")
        } else {
            XCTFail("Expected committed text element")
        }
    }
}
