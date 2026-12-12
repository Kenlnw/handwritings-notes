import Foundation

struct NoteLoadState {
    private(set) var activeURL: URL?
    private(set) var isLoading: Bool = false
    private(set) var generation: Int = 0

    mutating func beginLoad() -> Int {
        generation &+= 1
        isLoading = true
        return generation
    }

    mutating func completeLoad(
        generation expectedGen: Int,
        url: URL,
        result: Result<NoteDocument, Error>
    ) -> Result<NoteDocument, Error>? {
        guard generation == expectedGen else { return nil }
        isLoading = false
        if case .success = result {
            activeURL = url
        }
        return result
    }

    func canMutateCurrentNote() -> Bool {
        !isLoading && activeURL != nil
    }

    func canApplyAsyncEdit(expectedGeneration: Int, expectedURL: URL?) -> Bool {
        guard !isLoading,
              generation == expectedGeneration,
              let expectedURL,
              let activeURL else {
            return false
        }
        return activeURL.standardizedFileURL == expectedURL.standardizedFileURL
    }

    mutating func updateActiveURLAfterRename(_ newURL: URL) {
        activeURL = newURL
    }

    mutating func clearActiveNote() {
        generation &+= 1
        isLoading = false
        activeURL = nil
    }
}
