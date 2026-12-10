import Foundation
import SwiftUI

struct FileNode: Identifiable, Hashable {
    var id: URL { url }
    let url: URL
    let name: String
    let isDirectory: Bool
    var children: [FileNode]
}

@MainActor
final class WorkspaceManager: ObservableObject {
    @Published var rootURL: URL
    @Published var workspaceName: String
    @Published var isCustomWorkspace: Bool = false
    @Published var tree: [FileNode] = []

    private let bookmarkKey = "inksvg.workspaceBookmarkData"
    private let fm = FileManager.default
    private let saveCoordinator = SaveCoordinator()
    private var activeSecurityURL: URL?

    private final class SaveCoordinator {
        private let queue = DispatchQueue(label: "com.inksvg.save", qos: .utility)
        private let lock = NSLock()
        private var pending: (doc: NoteDocument, url: URL)?
        private var isDraining = false

        func enqueue(_ doc: NoteDocument, to url: URL, write: @escaping (NoteDocument, URL) -> Void) {
            lock.lock()
            pending = (doc, url)
            let shouldStart = !isDraining
            if shouldStart {
                isDraining = true
            }
            lock.unlock()

            guard shouldStart else { return }
            queue.async { [self] in
                while true {
                    lock.lock()
                    guard let next = pending else {
                        isDraining = false
                        lock.unlock()
                        return
                    }
                    pending = nil
                    lock.unlock()
                    write(next.doc, next.url)
                }
            }
        }

        func writeSync(_ doc: NoteDocument, to url: URL, write: (NoteDocument, URL) -> Void) {
            lock.lock()
            if pending?.url == url {
                pending = nil
            }
            lock.unlock()
            queue.sync {
                write(doc, url)
            }
        }

        func waitUntilIdle() {
            queue.sync {}
        }
    }

    var defaultRootURL: URL {
        fm.urls(for: .documentDirectory, in: .userDomainMask).first!
    }

    init() {
        let fallback = fm.urls(for: .documentDirectory, in: .userDomainMask).first!
        self.rootURL = fallback
        self.workspaceName = "On My iPad / InkSVG"

        if !restoreSavedWorkspace() {
            seedWelcomeIfEmpty()
        }
        refreshTree()
    }

    private func restoreSavedWorkspace() -> Bool {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else {
            return false
        }
        var isStale = false
        guard let url = try? URL(
            resolvingBookmarkData: data,
            options: [],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ) else {
            return false
        }

        let accessing = url.startAccessingSecurityScopedResource()
        if isStale, let refreshed = try? url.bookmarkData(
            options: .minimalBookmark,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) {
            UserDefaults.standard.set(refreshed, forKey: bookmarkKey)
        }

        if accessing {
            activeSecurityURL = url
        }
        rootURL = url
        workspaceName = url.lastPathComponent.isEmpty ? "Workspace" : url.lastPathComponent
        isCustomWorkspace = true
        return true
    }

    func selectCustomWorkspace(_ url: URL) {
        activeSecurityURL?.stopAccessingSecurityScopedResource()
        activeSecurityURL = nil

        if url.startAccessingSecurityScopedResource() {
            activeSecurityURL = url
        }

        if let data = try? url.bookmarkData(
            options: .minimalBookmark,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) {
            UserDefaults.standard.set(data, forKey: bookmarkKey)
        }

        rootURL = url
        workspaceName = url.lastPathComponent.isEmpty ? "Workspace" : url.lastPathComponent
        isCustomWorkspace = true
        refreshTree()
    }

    func resetToDefaultWorkspace() {
        activeSecurityURL?.stopAccessingSecurityScopedResource()
        activeSecurityURL = nil
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
        rootURL = defaultRootURL
        workspaceName = "On My iPad / InkSVG"
        isCustomWorkspace = false
        seedWelcomeIfEmpty()
        refreshTree()
    }

    func refreshTree() {
        tree = buildNodes(in: rootURL)
    }

    private func buildNodes(in directory: URL) -> [FileNode] {
        guard let contents = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var folders: [FileNode] = []
        var files: [FileNode] = []

        for item in contents {
            let name = item.lastPathComponent
            if name.hasPrefix(".") { continue }
            let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDir {
                let children = buildNodes(in: item)
                folders.append(FileNode(url: item, name: name, isDirectory: true, children: children))
            } else if item.pathExtension.lowercased() == "svg" {
                files.append(FileNode(url: item, name: name, isDirectory: false, children: []))
            }
        }

        folders.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        files.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return folders + files
    }

    func allSVGURLs() -> [URL] {
        var result: [URL] = []
        func walk(_ nodes: [FileNode]) {
            for n in nodes {
                if n.isDirectory {
                    walk(n.children)
                } else {
                    result.append(n.url)
                }
            }
        }
        walk(tree)
        return result
    }

    nonisolated static func readNoteOffMain(at url: URL) -> NoteDocument {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            return .empty
        }
        return SVGCodec.parse(text)
    }

    func readNote(at url: URL) -> NoteDocument {
        Self.readNoteOffMain(at: url)
    }

    nonisolated private static func writeDocumentToDisk(_ doc: NoteDocument, to url: URL) {
        let svg = SVGCodec.serialize(doc)
        let dir = url.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        try? svg.write(to: url, atomically: true, encoding: .utf8)
    }

    func writeNote(_ doc: NoteDocument, to url: URL) {
        saveCoordinator.writeSync(doc, to: url) { d, u in
            Self.writeDocumentToDisk(d, to: u)
        }
    }

    func writeNoteAsync(_ doc: NoteDocument, to url: URL) {
        saveCoordinator.enqueue(doc, to: url) { d, u in
            Self.writeDocumentToDisk(d, to: u)
        }
    }

    func waitForPendingSaves() {
        saveCoordinator.waitUntilIdle()
    }

    @discardableResult
    func createNote(
        in folderURL: URL? = nil,
        preferredName: String? = nil,
        initialDocument: NoteDocument = .empty
    ) -> URL? {
        let targetDir = folderURL ?? rootURL
        if !fm.fileExists(atPath: targetDir.path) {
            try? fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
        }

        let targetURL: URL
        if let preferredName, !preferredName.trimmingCharacters(in: .whitespaces).isEmpty {
            let clean = sanitizedSVGName(preferredName)
            targetURL = uniqueURL(in: targetDir, fileName: clean)
        } else {
            var idx = 1
            var candidate = targetDir.appendingPathComponent("Note \(idx).svg")
            while fm.fileExists(atPath: candidate.path) {
                idx += 1
                candidate = targetDir.appendingPathComponent("Note \(idx).svg")
            }
            targetURL = candidate
        }

        writeNote(initialDocument, to: targetURL)
        refreshTree()
        return targetURL
    }

    @discardableResult
    func createFolder(in parentURL: URL? = nil, name: String) -> URL? {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
        guard !clean.isEmpty else { return nil }
        let base = parentURL ?? rootURL
        let folderURL = base.appendingPathComponent(clean, isDirectory: true)
        try? fm.createDirectory(at: folderURL, withIntermediateDirectories: true)
        refreshTree()
        return folderURL
    }

    func renameItem(at url: URL, newName: String) -> URL? {
        let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        let clean = isDir
            ? newName.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/", with: "-")
            : sanitizedSVGName(newName)
        guard !clean.isEmpty else { return nil }

        let dest = url.deletingLastPathComponent().appendingPathComponent(clean, isDirectory: isDir)
        guard dest != url else { return url }
        guard !fm.fileExists(atPath: dest.path) else { return nil }

        do {
            try fm.moveItem(at: url, to: dest)
            refreshTree()
            return dest
        } catch {
            return nil
        }
    }

    func deleteItem(at url: URL) {
        try? fm.removeItem(at: url)
        refreshTree()
    }

    @discardableResult
    func duplicateItem(at url: URL) -> URL? {
        let dir = url.deletingLastPathComponent()
        let stem = (url.lastPathComponent as NSString).deletingPathExtension
        let copyURL = uniqueURL(in: dir, fileName: "\(stem) Copy.svg")
        do {
            try fm.copyItem(at: url, to: copyURL)
            refreshTree()
            return copyURL
        } catch {
            return nil
        }
    }

    @discardableResult
    func importSVG(from sourceURL: URL, into folderURL: URL? = nil) -> URL? {
        let accessed = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if accessed { sourceURL.stopAccessingSecurityScopedResource() }
        }
        guard let text = try? String(contentsOf: sourceURL, encoding: .utf8) else {
            return nil
        }
        let targetDir = folderURL ?? rootURL
        let dest = uniqueURL(in: targetDir, fileName: sanitizedSVGName(sourceURL.lastPathComponent))
        do {
            try text.write(to: dest, atomically: true, encoding: .utf8)
            refreshTree()
            return dest
        } catch {
            return nil
        }
    }

    func relativePath(for url: URL) -> String {
        let rootPath = rootURL.standardizedFileURL.path
        let filePath = url.standardizedFileURL.path
        if filePath.hasPrefix(rootPath) {
            let rel = String(filePath.dropFirst(rootPath.count))
            return rel.hasPrefix("/") ? String(rel.dropFirst()) : rel
        }
        return url.lastPathComponent
    }

    private func sanitizedSVGName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
        let base = trimmed.isEmpty ? "Untitled" : trimmed
        return base.lowercased().hasSuffix(".svg") ? base : "\(base).svg"
    }

    private func uniqueURL(in dir: URL, fileName: String) -> URL {
        var candidate = dir.appendingPathComponent(fileName)
        if !fm.fileExists(atPath: candidate.path) { return candidate }
        let stem = (fileName as NSString).deletingPathExtension
        var idx = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(stem) \(idx).svg")
            idx += 1
        }
        return candidate
    }

    private func seedWelcomeIfEmpty() {
        let seededKey = "inksvg.welcomeSeeded"
        let existing = buildNodes(in: defaultRootURL)
        guard !UserDefaults.standard.bool(forKey: seededKey), existing.isEmpty else { return }

        let inboxURL = defaultRootURL.appendingPathComponent("Inbox", isDirectory: true)
        try? fm.createDirectory(at: inboxURL, withIntermediateDirectories: true)
        let welcomeURL = inboxURL.appendingPathComponent("Welcome Mindmap.svg")

        func shape(_ id: String, _ kind: ShapeKind, _ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat, _ color: String, _ fill: String = "none") -> CanvasElement {
            var s = ShapeElement(
                id: id,
                shape: kind,
                colorHex: color,
                strokeWidth: 2.5,
                fillHex: fill,
                start: CGPoint(x: x1, y: y1),
                end: CGPoint(x: x2, y: y2),
                bounds: .zero
            )
            s.bounds = Geometry.computeShapeBounds(s)
            return .shape(s)
        }

        func text(_ id: String, _ str: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ color: String) -> CanvasElement {
            var t = TextElement(
                id: id,
                text: str,
                origin: CGPoint(x: x, y: y),
                fontSize: size,
                colorHex: color,
                bounds: .zero
            )
            t.bounds = Geometry.computeTextBounds(t)
            return .text(t)
        }

        let elements: [CanvasElement] = [
            shape("w-center", .rect, 360, 250, 620, 340, "#2563EB", "#EFF6FF"),
            text("w-title", "InkSVG Mindmap", 392, 280, 24, "#1E3A8A"),

            shape("w-arr1", .arrow, 360, 295, 225, 200, "#64748B"),
            shape("w-box1", .ellipse, 40, 150, 225, 235, "#0F766E", "#F0FDFA"),
            text("w-t1", "Real .svg\nin Files App", 78, 170, 18, "#115E59"),

            shape("w-arr2", .arrow, 620, 295, 755, 200, "#64748B"),
            shape("w-box2", .ellipse, 755, 150, 965, 235, "#9333EA", "#FAF5FF"),
            text("w-t2", "Infinite\nCanvas", 820, 170, 18, "#6B21A8"),

            shape("w-arr3", .arrow, 490, 340, 490, 445, "#64748B"),
            shape("w-box3", .rect, 320, 448, 660, 528, "#D97706", "#FFFBEB"),
            text("w-t3", "Pinch to zoom • Smooth Apple Pencil", 342, 474, 18, "#92400E")
        ]

        let doc = NoteDocument(elements: elements, bgColor: .warm, guide: .dots)
        writeNote(doc, to: welcomeURL)
        UserDefaults.standard.set(true, forKey: seededKey)
    }
}
