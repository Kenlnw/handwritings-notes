import Foundation
import SwiftUI

struct FileNode: Identifiable, Hashable {
    var id: URL { url }
    let url: URL
    let name: String
    let isDirectory: Bool
    var children: [FileNode]
}

internal final class SaveCoordinator {
    private let queue = DispatchQueue(label: "com.inksvg.save", qos: .utility)
    private let lock = NSLock()
    private let writer: (NoteDocument, URL) -> Bool
    private var pendingByURL: [URL: NoteDocument] = [:]
    private var pendingOrder: [URL] = []
    private var isDraining = false

    init(writer: @escaping (NoteDocument, URL) -> Bool) {
        self.writer = writer
    }

    func enqueue(_ doc: NoteDocument, to url: URL) {
        let key = url.standardizedFileURL
        lock.lock()
        if pendingByURL[key] == nil {
            pendingOrder.append(key)
        }
        pendingByURL[key] = doc
        let shouldStart = !isDraining
        if shouldStart {
            isDraining = true
        }
        lock.unlock()

        guard shouldStart else { return }
        queue.async { [self] in
            while true {
                lock.lock()
                var nextItem: (doc: NoteDocument, url: URL)?
                while !pendingOrder.isEmpty {
                    let nextURL = pendingOrder.removeFirst()
                    if let nextDoc = pendingByURL.removeValue(forKey: nextURL) {
                        nextItem = (nextDoc, nextURL)
                        break
                    }
                }
                guard let next = nextItem else {
                    isDraining = false
                    lock.unlock()
                    return
                }
                lock.unlock()
                _ = writer(next.doc, next.url)
            }
        }
    }

    @discardableResult
    func writeSync(_ doc: NoteDocument, to url: URL) -> Bool {
        let key = url.standardizedFileURL
        lock.lock()
        pendingByURL.removeValue(forKey: key)
        pendingOrder.removeAll { $0 == key }
        lock.unlock()
        return queue.sync {
            writer(doc, key)
        }
    }

    func cancelPending(matching targetURL: URL, isDirectory: Bool) {
        let targetPath = targetURL.standardizedFileURL.path
        let prefix = targetPath.hasSuffix("/") ? targetPath : targetPath + "/"
        lock.lock()
        let matchingKeys = pendingByURL.keys.filter { key in
            let path = key.path
            if path == targetPath { return true }
            return isDirectory && path.hasPrefix(prefix)
        }
        for key in matchingKeys {
            pendingByURL.removeValue(forKey: key)
        }
        if !matchingKeys.isEmpty {
            let matchingSet = Set(matchingKeys)
            pendingOrder.removeAll { matchingSet.contains($0) }
        }
        lock.unlock()
    }

    func waitUntilIdle() {
        queue.sync {}
    }
}

@MainActor
final class WorkspaceManager: ObservableObject {
    @Published var rootURL: URL
    @Published var workspaceName: String
    @Published var isCustomWorkspace: Bool = false
    @Published var tree: [FileNode] = []

    private let userDefaults: UserDefaults
    private let bookmarkKey: String
    private let fm = FileManager.default
    private let saveCoordinator: SaveCoordinator
    private var activeSecurityURL: URL?
    private var treeRefreshGeneration: Int = 0

    var defaultRootURL: URL {
        fm.urls(for: .documentDirectory, in: .userDomainMask).first!
    }

    convenience init() {
        self.init(
            rootURL: nil,
            userDefaults: .standard,
            bookmarkKey: "inksvg.workspaceBookmarkData",
            saveCoordinator: nil,
            autoRestore: true
        )
    }

    internal init(
        rootURL: URL? = nil,
        userDefaults: UserDefaults = .standard,
        bookmarkKey: String = "inksvg.workspaceBookmarkData",
        saveCoordinator: SaveCoordinator? = nil,
        autoRestore: Bool = true
    ) {
        let fallback = rootURL ?? fm.urls(for: .documentDirectory, in: .userDomainMask).first!
        self.userDefaults = userDefaults
        self.bookmarkKey = bookmarkKey
        self.saveCoordinator = saveCoordinator ?? SaveCoordinator { doc, url in
            WorkspaceManager.writeDocumentToDisk(doc, to: url)
        }
        self.rootURL = fallback
        self.workspaceName = rootURL == nil
            ? "On My iPad / Soratch"
            : (fallback.lastPathComponent.isEmpty ? "Workspace" : fallback.lastPathComponent)

        if autoRestore {
            if !restoreSavedWorkspace() {
                seedWelcomeIfEmpty()
            }
        }
        refreshTree()
    }

    private func restoreSavedWorkspace() -> Bool {
        guard let data = userDefaults.data(forKey: bookmarkKey) else {
            return false
        }
        var isStale = false
        guard let url = try? URL(
            resolvingBookmarkData: data,
            options: [],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ) else {
            userDefaults.removeObject(forKey: bookmarkKey)
            return false
        }

        let accessing = url.startAccessingSecurityScopedResource()
        var isDir: ObjCBool = false
        let exists = fm.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
        let readable = exists && ((try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) != nil)
        guard readable else {
            if accessing {
                url.stopAccessingSecurityScopedResource()
            }
            userDefaults.removeObject(forKey: bookmarkKey)
            return false
        }

        if isStale, let refreshed = try? url.bookmarkData(
            options: .minimalBookmark,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) {
            userDefaults.set(refreshed, forKey: bookmarkKey)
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
            userDefaults.set(data, forKey: bookmarkKey)
        }

        rootURL = url
        workspaceName = url.lastPathComponent.isEmpty ? "Workspace" : url.lastPathComponent
        isCustomWorkspace = true
        refreshTree()
    }

    func resetToDefaultWorkspace() {
        activeSecurityURL?.stopAccessingSecurityScopedResource()
        activeSecurityURL = nil
        userDefaults.removeObject(forKey: bookmarkKey)
        rootURL = defaultRootURL
        workspaceName = "On My iPad / Soratch"
        isCustomWorkspace = false
        seedWelcomeIfEmpty()
        refreshTree()
    }

    func refreshTree() {
        treeRefreshGeneration &+= 1
        tree = Self.buildNodes(in: rootURL)
    }

    func refreshTreeAsync() async {
        treeRefreshGeneration &+= 1
        let expectedGen = treeRefreshGeneration
        let targetRoot = rootURL
        let nodes = await Task.detached(priority: .userInitiated) {
            Self.buildNodes(in: targetRoot)
        }.value
        guard treeRefreshGeneration == expectedGen,
              rootURL.standardizedFileURL == targetRoot.standardizedFileURL else {
            return
        }
        tree = nodes
    }

    nonisolated internal static func buildNodes(in directory: URL) -> [FileNode] {
        let localFM = FileManager.default
        guard let contents = try? localFM.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var folders: [FileNode] = []
        var files: [FileNode] = []

        for item in contents {
            let name = item.lastPathComponent
            if name.hasPrefix(".") { continue }
            let values = try? item.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if values?.isSymbolicLink == true { continue }
            let isDir = values?.isDirectory ?? false
            if isDir {
                let children = buildNodes(in: item)
                folders.append(FileNode(url: item, name: name, isDirectory: true, children: children))
            } else {
                let ext = item.pathExtension.lowercased()
                if ext == "svg" || ext == "pdf" {
                    files.append(FileNode(url: item, name: name, isDirectory: false, children: []))
                }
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

    nonisolated static func readNoteOffMain(at url: URL) throws -> NoteDocument {
        if url.isPDFDocument {
            return try PDFAnnotationCodec.read(from: url)
        }
        let text = try String(contentsOf: url, encoding: .utf8)
        return SVGCodec.parse(text)
    }

    func readNote(at url: URL) throws -> NoteDocument {
        try Self.readNoteOffMain(at: url)
    }

    @discardableResult
    nonisolated internal static func writeDocumentToDisk(_ doc: NoteDocument, to url: URL) -> Bool {
        if url.isPDFDocument {
            return PDFAnnotationCodec.write(doc, to: url)
        }
        let svg = SVGCodec.serialize(doc)
        let dir = url.deletingLastPathComponent()
        do {
            if !FileManager.default.fileExists(atPath: dir.path) {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            }
            try svg.write(to: url, atomically: true, encoding: .utf8)
            return true
        } catch {
            return false
        }
    }

    @discardableResult
    func writeNote(_ doc: NoteDocument, to url: URL) -> Bool {
        saveCoordinator.writeSync(doc, to: url)
    }

    func writeNoteAsync(_ doc: NoteDocument, to url: URL) {
        saveCoordinator.enqueue(doc, to: url)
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
            do {
                try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
            } catch {
                return nil
            }
        }

        let targetURL: URL
        if let preferredName, !preferredName.trimmingCharacters(in: .whitespaces).isEmpty {
            let clean = Self.sanitizedFileName(preferredName, requiredExtension: "svg")
            targetURL = Self.uniqueURL(in: targetDir, fileName: clean, fm: fm)
        } else {
            var idx = 1
            var candidate = targetDir.appendingPathComponent("Note \(idx).svg")
            while fm.fileExists(atPath: candidate.path) {
                idx += 1
                candidate = targetDir.appendingPathComponent("Note \(idx).svg")
            }
            targetURL = candidate
        }

        guard writeNote(initialDocument, to: targetURL) else {
            return nil
        }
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
        saveCoordinator.waitUntilIdle()
        let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        let requiredExt = url.isPDFDocument ? "pdf" : "svg"
        let clean = isDir
            ? newName.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/", with: "-")
            : Self.sanitizedFileName(newName, requiredExtension: requiredExt)
        guard !clean.isEmpty else { return nil }

        let dest = url.deletingLastPathComponent().appendingPathComponent(clean, isDirectory: isDir)
        guard dest != url else { return url }
        let isCaseOnlyRename = url.standardizedFileURL.path.caseInsensitiveCompare(dest.standardizedFileURL.path) == .orderedSame
        if !isCaseOnlyRename {
            guard !fm.fileExists(atPath: dest.path) else { return nil }
            do {
                try fm.moveItem(at: url, to: dest)
                refreshTree()
                return dest
            } catch {
                return nil
            }
        }

        let tempName = ".rename-\(UUID().uuidString)-\(clean)"
        let tempURL = url.deletingLastPathComponent().appendingPathComponent(tempName, isDirectory: isDir)
        do {
            try fm.moveItem(at: url, to: tempURL)
            do {
                try fm.moveItem(at: tempURL, to: dest)
                refreshTree()
                return dest
            } catch {
                try? fm.moveItem(at: tempURL, to: url)
                return nil
            }
        } catch {
            return nil
        }
    }

    func deleteItem(at url: URL) {
        let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        saveCoordinator.cancelPending(matching: url, isDirectory: isDir)
        saveCoordinator.waitUntilIdle()
        try? fm.removeItem(at: url)
        refreshTree()
    }

    @discardableResult
    func duplicateItem(at url: URL) -> URL? {
        saveCoordinator.waitUntilIdle()
        let dir = url.deletingLastPathComponent()
        let stem = (url.lastPathComponent as NSString).deletingPathExtension
        let ext = url.isPDFDocument ? "pdf" : "svg"
        let copyURL = Self.uniqueURL(in: dir, fileName: "\(stem) Copy.\(ext)", fm: fm)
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
        let targetDir = folderURL ?? rootURL
        if sourceURL.isPDFDocument {
            guard let data = try? Data(contentsOf: sourceURL) else {
                return nil
            }
            let dest = Self.uniqueURL(
                in: targetDir,
                fileName: Self.sanitizedFileName(sourceURL.lastPathComponent, requiredExtension: "pdf"),
                fm: fm
            )
            do {
                try data.write(to: dest, options: .atomic)
                refreshTree()
                return dest
            } catch {
                return nil
            }
        }
        guard let text = try? String(contentsOf: sourceURL, encoding: .utf8) else {
            return nil
        }
        let dest = Self.uniqueURL(
            in: targetDir,
            fileName: Self.sanitizedFileName(sourceURL.lastPathComponent, requiredExtension: "svg"),
            fm: fm
        )
        do {
            try text.write(to: dest, atomically: true, encoding: .utf8)
            refreshTree()
            return dest
        } catch {
            return nil
        }
    }

    @discardableResult
    func importSVGs(from sourceURLs: [URL], into folderURL: URL? = nil) async -> URL? {
        guard !sourceURLs.isEmpty else { return nil }
        let targetDir = folderURL ?? rootURL
        let accessedURLs = sourceURLs.filter { $0.startAccessingSecurityScopedResource() }
        let lastImported = await Task.detached(priority: .userInitiated) {
            defer {
                for url in accessedURLs {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            let localFM = FileManager.default
            var lastDest: URL?
            for sourceURL in sourceURLs {
                if sourceURL.isPDFDocument {
                    guard let data = try? Data(contentsOf: sourceURL) else {
                        continue
                    }
                    let fileName = Self.sanitizedFileName(sourceURL.lastPathComponent, requiredExtension: "pdf")
                    let dest = Self.uniqueURL(in: targetDir, fileName: fileName, fm: localFM)
                    if (try? data.write(to: dest, options: .atomic)) != nil {
                        lastDest = dest
                    }
                } else {
                    guard let text = try? String(contentsOf: sourceURL, encoding: .utf8) else {
                        continue
                    }
                    let fileName = Self.sanitizedFileName(sourceURL.lastPathComponent, requiredExtension: "svg")
                    let dest = Self.uniqueURL(in: targetDir, fileName: fileName, fm: localFM)
                    if (try? text.write(to: dest, atomically: true, encoding: .utf8)) != nil {
                        lastDest = dest
                    }
                }
            }
            return lastDest
        }.value
        await refreshTreeAsync()
        return lastImported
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

    nonisolated private static func sanitizedFileName(_ raw: String, requiredExtension: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
        let base = trimmed.isEmpty ? "Untitled" : trimmed
        let suffix = ".\(requiredExtension)"
        return base.lowercased().hasSuffix(suffix.lowercased()) ? base : "\(base)\(suffix)"
    }

    nonisolated private static func uniqueURL(in dir: URL, fileName: String, fm: FileManager = .default) -> URL {
        var candidate = dir.appendingPathComponent(fileName)
        if !fm.fileExists(atPath: candidate.path) { return candidate }
        let stem = (fileName as NSString).deletingPathExtension
        let ext = (fileName as NSString).pathExtension
        let suffix = ext.isEmpty ? "" : ".\(ext)"
        var idx = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(stem) \(idx)\(suffix)")
            idx += 1
        }
        return candidate
    }

    private func seedWelcomeIfEmpty() {
        let seededKey = "inksvg.welcomeSeeded"
        let existing = Self.buildNodes(in: defaultRootURL)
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
            text("w-title", "Soratch Mindmap", 392, 280, 24, "#1E3A8A"),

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
        if writeNote(doc, to: welcomeURL) {
            userDefaults.set(true, forKey: seededKey)
        }
    }
}
