import XCTest
@testable import InkSVG

final class NoteLoadStateTests: XCTestCase {
    func testBeginLoadKeepsPreviousActiveURLAndBlocksMutationsUntilComplete() {
        var state = NoteLoadState()
        let urlA = URL(fileURLWithPath: "/tmp/A.svg")
        let urlB = URL(fileURLWithPath: "/tmp/B.svg")

        let genA = state.beginLoad()
        XCTAssertNil(state.activeURL)
        XCTAssertFalse(state.canMutateCurrentNote())

        let resultA = state.completeLoad(generation: genA, url: urlA, result: .success(.empty))
        XCTAssertNotNil(resultA)
        XCTAssertEqual(state.activeURL, urlA)
        XCTAssertTrue(state.canMutateCurrentNote())

        let genB = state.beginLoad()
        XCTAssertTrue(state.isLoading)
        XCTAssertEqual(state.activeURL, urlA)
        XCTAssertFalse(state.canMutateCurrentNote())

        let resultB = state.completeLoad(generation: genB, url: urlB, result: .success(.empty))
        XCTAssertNotNil(resultB)
        XCTAssertFalse(state.isLoading)
        XCTAssertEqual(state.activeURL, urlB)
        XCTAssertTrue(state.canMutateCurrentNote())
    }

    func testStaleLoadCompletionIsIgnored() {
        var state = NoteLoadState()
        let urlA = URL(fileURLWithPath: "/tmp/A.svg")
        let urlB = URL(fileURLWithPath: "/tmp/B.svg")

        let genA = state.beginLoad()
        let genB = state.beginLoad()

        XCTAssertNil(state.completeLoad(generation: genA, url: urlA, result: .success(.empty)))
        XCTAssertTrue(state.isLoading)
        XCTAssertNil(state.activeURL)

        XCTAssertNotNil(state.completeLoad(generation: genB, url: urlB, result: .success(.empty)))
        XCTAssertFalse(state.isLoading)
        XCTAssertEqual(state.activeURL, urlB)
    }

    func testFailedLoadPreservesPreviousActiveURLAndReenablesMutations() {
        struct DummyError: Error {}
        var state = NoteLoadState()
        let urlA = URL(fileURLWithPath: "/tmp/A.svg")
        let urlB = URL(fileURLWithPath: "/tmp/B.svg")

        let genA = state.beginLoad()
        _ = state.completeLoad(generation: genA, url: urlA, result: .success(.empty))

        let genB = state.beginLoad()
        let outcome = state.completeLoad(generation: genB, url: urlB, result: .failure(DummyError()))

        if case .failure = outcome {
            // Expected
        } else {
            XCTFail("Expected failure result")
        }
        XCTAssertFalse(state.isLoading)
        XCTAssertEqual(state.activeURL, urlA)
        XCTAssertTrue(state.canMutateCurrentNote())
    }

    func testAsyncEditGuardRejectsAfterNoteSwitch() {
        var state = NoteLoadState()
        let urlA = URL(fileURLWithPath: "/tmp/A.svg")
        let urlB = URL(fileURLWithPath: "/tmp/B.svg")

        let genA = state.beginLoad()
        _ = state.completeLoad(generation: genA, url: urlA, result: .success(.empty))
        XCTAssertTrue(state.canApplyAsyncEdit(expectedGeneration: genA, expectedURL: urlA))

        let genB = state.beginLoad()
        XCTAssertFalse(state.canApplyAsyncEdit(expectedGeneration: genA, expectedURL: urlA))

        _ = state.completeLoad(generation: genB, url: urlB, result: .success(.empty))
        XCTAssertFalse(state.canApplyAsyncEdit(expectedGeneration: genA, expectedURL: urlA))
        XCTAssertTrue(state.canApplyAsyncEdit(expectedGeneration: genB, expectedURL: urlB))
    }

    func testClearActiveNoteResetsActiveURLAndInvalidatesPendingLoads() {
        var state = NoteLoadState()
        let urlA = URL(fileURLWithPath: "/tmp/A.svg")

        let genA = state.beginLoad()
        state.clearActiveNote()

        XCTAssertFalse(state.isLoading)
        XCTAssertNil(state.activeURL)
        XCTAssertFalse(state.canMutateCurrentNote())
        XCTAssertNil(state.completeLoad(generation: genA, url: urlA, result: .success(.empty)))
    }
}
