import XCTest
@testable import InkSVG

final class SaveCoordinatorTests: XCTestCase {
    private func makeDoc(text: String) -> NoteDocument {
        var el = TextElement(
            id: ShortID.generate(),
            text: text,
            origin: CGPoint(x: 10, y: 10),
            fontSize: 20,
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

    func testMultiFileAsyncSavesDoNotDropEarlierFile() {
        let initURL = URL(fileURLWithPath: "/tmp/init.svg")
        let urlA = URL(fileURLWithPath: "/tmp/noteA.svg")
        let urlB = URL(fileURLWithPath: "/tmp/noteB.svg")

        let firstWriteStarted = DispatchSemaphore(value: 0)
        let firstWriteGate = DispatchSemaphore(value: 0)
        let resultsLock = NSLock()
        var written: [URL: String] = [:]

        let coordinator = SaveCoordinator { doc, url in
            if url == initURL.standardizedFileURL {
                firstWriteStarted.signal()
                firstWriteGate.wait()
            }
            resultsLock.lock()
            written[url] = self.firstText(in: doc) ?? ""
            resultsLock.unlock()
            return true
        }

        coordinator.enqueue(makeDoc(text: "init"), to: initURL)
        firstWriteStarted.wait()

        coordinator.enqueue(makeDoc(text: "A1"), to: urlA)
        coordinator.enqueue(makeDoc(text: "A2"), to: urlA)
        coordinator.enqueue(makeDoc(text: "B1"), to: urlB)

        firstWriteGate.signal()
        coordinator.waitUntilIdle()

        resultsLock.lock()
        let actualA = written[urlA.standardizedFileURL]
        let actualB = written[urlB.standardizedFileURL]
        resultsLock.unlock()

        XCTAssertEqual(actualA, "A2")
        XCTAssertEqual(actualB, "B1")
    }

    func testSameFileAsyncSavesCoalesceToLatest() {
        let initURL = URL(fileURLWithPath: "/tmp/init.svg")
        let urlA = URL(fileURLWithPath: "/tmp/coalesce.svg")

        let firstWriteStarted = DispatchSemaphore(value: 0)
        let firstWriteGate = DispatchSemaphore(value: 0)
        let resultsLock = NSLock()
        var writeHistoryForA: [String] = []

        let coordinator = SaveCoordinator { doc, url in
            if url == initURL.standardizedFileURL {
                firstWriteStarted.signal()
                firstWriteGate.wait()
            } else if url == urlA.standardizedFileURL {
                resultsLock.lock()
                writeHistoryForA.append(self.firstText(in: doc) ?? "")
                resultsLock.unlock()
            }
            return true
        }

        coordinator.enqueue(makeDoc(text: "init"), to: initURL)
        firstWriteStarted.wait()

        coordinator.enqueue(makeDoc(text: "v1"), to: urlA)
        coordinator.enqueue(makeDoc(text: "v2"), to: urlA)
        coordinator.enqueue(makeDoc(text: "v3"), to: urlA)

        firstWriteGate.signal()
        coordinator.waitUntilIdle()

        resultsLock.lock()
        let history = writeHistoryForA
        resultsLock.unlock()

        XCTAssertEqual(history, ["v3"])
    }

    func testWriteSyncSupersedesSameURLWithoutDroppingOtherURL() {
        let initURL = URL(fileURLWithPath: "/tmp/init.svg")
        let urlA = URL(fileURLWithPath: "/tmp/syncA.svg")
        let urlB = URL(fileURLWithPath: "/tmp/syncB.svg")

        let firstWriteStarted = DispatchSemaphore(value: 0)
        let firstWriteGate = DispatchSemaphore(value: 0)
        let resultsLock = NSLock()
        var written: [URL: String] = [:]

        let coordinator = SaveCoordinator { doc, url in
            if url == initURL.standardizedFileURL {
                firstWriteStarted.signal()
                firstWriteGate.wait()
            }
            resultsLock.lock()
            written[url] = self.firstText(in: doc) ?? ""
            resultsLock.unlock()
            return true
        }

        coordinator.enqueue(makeDoc(text: "init"), to: initURL)
        firstWriteStarted.wait()

        coordinator.enqueue(makeDoc(text: "A-async"), to: urlA)
        coordinator.enqueue(makeDoc(text: "B-async"), to: urlB)

        let syncDone = expectation(description: "writeSync finished")
        DispatchQueue.global(qos: .userInitiated).async {
            let ok = coordinator.writeSync(self.makeDoc(text: "A-sync"), to: urlA)
            XCTAssertTrue(ok)
            syncDone.fulfill()
        }

        Thread.sleep(forTimeInterval: 0.05)
        firstWriteGate.signal()

        wait(for: [syncDone], timeout: 2.0)
        coordinator.waitUntilIdle()

        resultsLock.lock()
        let actualA = written[urlA.standardizedFileURL]
        let actualB = written[urlB.standardizedFileURL]
        resultsLock.unlock()

        XCTAssertEqual(actualA, "A-sync")
        XCTAssertEqual(actualB, "B-async")
    }

    func testCancelPendingRemovesMatchingFileOrDirectoryOnly() {
        let initURL = URL(fileURLWithPath: "/tmp/init.svg")
        let folder = URL(fileURLWithPath: "/tmp/folder", isDirectory: true)
        let inFolder1 = folder.appendingPathComponent("a.svg")
        let inFolder2 = folder.appendingPathComponent("sub/b.svg")
        let outside = URL(fileURLWithPath: "/tmp/folder_other/c.svg")

        let firstWriteStarted = DispatchSemaphore(value: 0)
        let firstWriteGate = DispatchSemaphore(value: 0)
        let resultsLock = NSLock()
        var writtenURLs: Set<URL> = []

        let coordinator = SaveCoordinator { _, url in
            if url == initURL.standardizedFileURL {
                firstWriteStarted.signal()
                firstWriteGate.wait()
            } else {
                resultsLock.lock()
                writtenURLs.insert(url)
                resultsLock.unlock()
            }
            return true
        }

        coordinator.enqueue(makeDoc(text: "init"), to: initURL)
        firstWriteStarted.wait()

        coordinator.enqueue(makeDoc(text: "a"), to: inFolder1)
        coordinator.enqueue(makeDoc(text: "b"), to: inFolder2)
        coordinator.enqueue(makeDoc(text: "c"), to: outside)

        coordinator.cancelPending(matching: folder, isDirectory: true)
        firstWriteGate.signal()
        coordinator.waitUntilIdle()

        resultsLock.lock()
        let actual = writtenURLs
        resultsLock.unlock()

        XCTAssertFalse(actual.contains(inFolder1.standardizedFileURL))
        XCTAssertFalse(actual.contains(inFolder2.standardizedFileURL))
        XCTAssertTrue(actual.contains(outside.standardizedFileURL))
    }
}
