import PhotosUI
import SwiftUI
import UIKit

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var workspace = WorkspaceManager()

    @State private var activeURL: URL?
    @State private var document: NoteDocument = .empty
    @State private var elementsVersion: Int = 0
    @State private var camera: CameraState = CameraState()

    @State private var tool: ToolType = .pen
    @State private var colorHex: String = "#1E293B"
    @State private var strokeSize: CGFloat = 4.5
    @State private var pencilOnly: Bool = true
    @State private var isReadMode: Bool = false
    @State private var selectedIDs: Set<String> = []

    @State private var sidebarOpen: Bool = false
    @State private var undoStack: [[CanvasElement]] = []
    @State private var redoStack: [[CanvasElement]] = []

    @State private var saveTask: Task<Void, Never>?
    @State private var noteLoadGeneration: Int = 0
    @State private var toastMessage: String?

    @State private var showPhotoPicker = false
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showImageFilePicker = false

    private let maxHistory = 50

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                if sidebarOpen {
                    WorkspaceSidebar(
                        workspace: workspace,
                        activeURL: activeURL,
                        onSelectNote: { url in
                            openNote(at: url, viewport: geo.size)
                        },
                        onCreateNote: { folder in
                            flushPendingSave()
                            if let created = workspace.createNote(in: folder) {
                                openNote(at: created, viewport: geo.size)
                            }
                        },
                        onBeforeWorkspaceMutation: {
                            flushPendingSave()
                        },
                        onRenameItem: { item, newName in
                            handleSidebarRename(item, newName: newName, viewport: geo.size)
                        },
                        onDeleteItem: { item in
                            handleSidebarDelete(item, viewport: geo.size)
                        },
                        onClose: {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                sidebarOpen = false
                            }
                        }
                    )
                    .transition(.move(edge: .leading))
                }

                ZStack {
                    InkCanvasRepresentable(
                        elements: document.elements,
                        elementsVersion: elementsVersion,
                        camera: $camera,
                        bgColor: document.bgColor,
                        guide: document.guide,
                        tool: tool,
                        colorHex: colorHex,
                        strokeSize: strokeSize,
                        pencilOnly: pencilOnly,
                        isReadMode: isReadMode,
                        selectedIDs: $selectedIDs,
                        onCommitElements: commitElements,
                        onPencilDoubleTap: {
                            tool = (tool == .eraser) ? .pen : .eraser
                            showToast(tool == .eraser ? "Eraser" : "Pen")
                        }
                    )
                    .ignoresSafeArea()

                    VStack {
                        TopBarView(
                            noteDisplayPath: activeURL.map { workspace.relativePath(for: $0) } ?? "Untitled.svg",
                            activeURL: activeURL,
                            pencilOnly: $pencilOnly,
                            isReadMode: $isReadMode,
                            bgColor: $document.bgColor,
                            guide: $document.guide,
                            canUndo: !undoStack.isEmpty,
                            canRedo: !redoStack.isEmpty,
                            onUndo: handleUndo,
                            onRedo: handleRedo,
                            onToggleSidebar: {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    sidebarOpen.toggle()
                                }
                            },
                            onRenameNote: { newName in
                                guard let activeURL else { return }
                                flushPendingSave()
                                if let renamed = workspace.renameItem(at: activeURL, newName: newName) {
                                    self.activeURL = renamed
                                    showToast("Renamed to \(renamed.lastPathComponent)")
                                } else {
                                    showToast("Could not rename note")
                                }
                            },
                            onPaperChanged: {
                                let dark = document.bgColor.isDark
                                if dark && colorHex.uppercased() == "#1E293B" {
                                    colorHex = "#F8FAFC"
                                } else if !dark && colorHex.uppercased() == "#F8FAFC" {
                                    colorHex = "#1E293B"
                                }
                                scheduleSave()
                            }
                        )
                        .padding(.horizontal, 14)
                        .padding(.top, 10)

                        if !isReadMode && !selectedIDs.isEmpty {
                            SelectionBarView(
                                palette: document.bgColor.paletteHexes,
                                onRecolor: { hex in
                                    let next = document.elements.map { el in
                                        selectedIDs.contains(el.id) ? el.recolored(hex) : el
                                    }
                                    commitElements(next)
                                },
                                onDuplicate: duplicateSelection,
                                onDelete: {
                                    let next = document.elements.filter { !selectedIDs.contains($0.id) }
                                    selectedIDs = []
                                    commitElements(next)
                                }
                            )
                            .padding(.top, 6)
                        }

                        if let toastMessage {
                            Text(toastMessage)
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(Color.primary.opacity(0.85))
                                .foregroundStyle(Color(uiColor: .systemBackground))
                                .clipShape(Capsule())
                                .padding(.top, 6)
                                .transition(.opacity)
                        }

                        Spacer()

                        HStack {
                            Spacer()
                            zoomControls(viewport: geo.size)
                                .padding(.trailing, 14)
                                .padding(.bottom, 8)
                        }

                        if !isReadMode {
                            FloatingToolbar(
                                tool: $tool,
                                colorHex: $colorHex,
                                strokeSize: $strokeSize,
                                bgColor: document.bgColor,
                                onPasteImage: { handlePasteImage(viewport: geo.size) },
                                onPickPhotoLibrary: { showPhotoPicker = true },
                                onPickImageFile: { showImageFilePicker = true }
                            )
                            .padding(.horizontal, 12)
                            .padding(.bottom, 14)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                }
            }
            .photosPicker(isPresented: $showPhotoPicker, selection: $selectedPhotoItem, matching: .images)
            .onChange(of: selectedPhotoItem) { _, item in
                guard let item else { return }
                let viewport = geo.size
                Task { @MainActor in
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let uiImage = UIImage(data: data) {
                        insertImage(uiImage, viewport: viewport)
                    } else {
                        showToast("Could not load photo")
                    }
                    selectedPhotoItem = nil
                }
            }
            .sheet(isPresented: $showImageFilePicker) {
                ImageFilePicker { images in
                    insertImages(images, viewport: geo.size)
                }
            }
            .onChange(of: isReadMode) { _, reading in
                if reading {
                    selectedIDs = []
                }
            }
            .onAppear {
                loadInitialNote(viewport: geo.size)
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background || phase == .inactive {
                    flushPendingSave()
                }
            }
        }
    }

    private func zoomControls(viewport: CGSize) -> some View {
        HStack(spacing: 4) {
            Button {
                zoomAroundCenter(factor: 0.8, viewport: viewport)
            } label: {
                Image(systemName: "minus")
                    .frame(width: 30, height: 30)
            }

            Button {
                let cx = viewport.width * 0.5
                let cy = viewport.height * 0.5
                let wx = (cx - camera.offset.x) / camera.zoom
                let wy = (cy - camera.offset.y) / camera.zoom
                camera = CameraState(offset: CGPoint(x: cx - wx, y: cy - wy), zoom: 1.0)
            } label: {
                Text("\(Int(round(camera.zoom * 100)))%")
                    .font(.caption.weight(.semibold))
                    .frame(minWidth: 44, minHeight: 30)
            }

            Button {
                zoomAroundCenter(factor: 1.25, viewport: viewport)
            } label: {
                Image(systemName: "plus")
                    .frame(width: 30, height: 30)
            }

            Divider().frame(height: 18)

            Button {
                camera = Geometry.computeFitCamera(elements: document.elements, viewportSize: viewport, padding: 80)
            } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.caption.weight(.semibold))
                    .frame(width: 30, height: 30)
            }
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.10)))
    }

    private func zoomAroundCenter(factor: CGFloat, viewport: CGSize) {
        let cx = viewport.width * 0.5
        let cy = viewport.height * 0.5
        let nextZoom = min(4.0, max(0.1, camera.zoom * factor))
        let wx = (cx - camera.offset.x) / camera.zoom
        let wy = (cy - camera.offset.y) / camera.zoom
        camera = CameraState(
            offset: CGPoint(x: cx - wx * nextZoom, y: cy - wy * nextZoom),
            zoom: nextZoom
        )
    }

    private func loadInitialNote(viewport: CGSize) {
        if activeURL != nil { return }
        if let first = workspace.allSVGURLs().first {
            openNote(at: first, viewport: viewport)
        } else if let created = workspace.createNote(in: nil) {
            openNote(at: created, viewport: viewport)
        }
    }

    private func openNote(at url: URL, viewport: CGSize) {
        flushPendingSave()
        noteLoadGeneration &+= 1
        let gen = noteLoadGeneration
        activeURL = url
        selectedIDs = []
        undoStack = []
        redoStack = []

        Task { @MainActor in
            let loaded = await Task.detached(priority: .userInitiated) {
                WorkspaceManager.readNoteOffMain(at: url)
            }.value
            guard noteLoadGeneration == gen else { return }
            document = loaded
            elementsVersion &+= 1
            colorHex = loaded.bgColor.defaultInkHex
            camera = Geometry.computeFitCamera(elements: loaded.elements, viewportSize: viewport, padding: 90)
        }
    }

    private func commitElements(_ next: [CanvasElement]) {
        undoStack = Array(undoStack.suffix(maxHistory - 1)) + [document.elements]
        redoStack = []
        document.elements = next
        elementsVersion &+= 1
        scheduleSave()
    }

    private func handleUndo() {
        guard let prev = undoStack.popLast() else { return }
        redoStack.append(document.elements)
        document.elements = prev
        elementsVersion &+= 1
        selectedIDs = []
        scheduleSave()
    }

    private func handleRedo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(document.elements)
        document.elements = next
        elementsVersion &+= 1
        selectedIDs = []
        scheduleSave()
    }

    private func duplicateSelection() {
        let shift = max(28, 36 / camera.zoom)
        var copies: [CanvasElement] = []
        var newIDs = Set<String>()
        for el in document.elements where selectedIDs.contains(el.id) {
            let newID = ShortID.generate()
            let translated = el.translated(dx: shift, dy: shift)
            let cloned: CanvasElement
            switch translated {
            case .stroke(let s):
                cloned = .stroke(StrokeElement(
                    id: newID,
                    isHighlighter: s.isHighlighter,
                    colorHex: s.colorHex,
                    width: s.width,
                    opacity: s.opacity,
                    points: s.points,
                    rawPathD: s.rawPathD,
                    bounds: s.bounds
                ))
            case .shape(let s):
                cloned = .shape(ShapeElement(
                    id: newID,
                    shape: s.shape,
                    colorHex: s.colorHex,
                    strokeWidth: s.strokeWidth,
                    fillHex: s.fillHex,
                    start: s.start,
                    end: s.end,
                    bounds: s.bounds
                ))
            case .text(let t):
                cloned = .text(TextElement(
                    id: newID,
                    text: t.text,
                    origin: t.origin,
                    fontSize: t.fontSize,
                    colorHex: t.colorHex,
                    bounds: t.bounds
                ))
            case .image(let img):
                cloned = .image(ImageElement(
                    id: newID,
                    mimeType: img.mimeType,
                    base64Data: img.base64Data,
                    frame: img.frame
                ))
            }
            copies.append(cloned)
            newIDs.insert(newID)
        }
        if !copies.isEmpty {
            commitElements(document.elements + copies)
            selectedIDs = newIDs
            showToast("Duplicated \(copies.count) item\(copies.count == 1 ? "" : "s")")
        }
    }

    private func handlePasteImage(viewport: CGSize) {
        if let pasted = UIPasteboard.general.image {
            insertImage(pasted, viewport: viewport)
        } else {
            showToast("No image in clipboard")
        }
    }

    private func insertImage(_ rawImage: UIImage, viewport: CGSize) {
        insertImages([rawImage], viewport: viewport)
    }

    private func insertImages(_ rawImages: [UIImage], viewport: CGSize) {
        guard !rawImages.isEmpty else { return }
        let zoom = camera.zoom
        let offset = camera.offset
        let maxWorldW = min(max(220, viewport.width * 0.55), 520) / zoom
        let maxWorldH = min(max(220, viewport.height * 0.55), 520) / zoom
        let centerWorld = CGPoint(
            x: (viewport.width * 0.5 - offset.x) / zoom,
            y: (viewport.height * 0.5 - offset.y) / zoom
        )
        let stepOffset = 24 / zoom

        Task { @MainActor in
            let prepared = await Task.detached(priority: .userInitiated) {
                var items: [(element: ImageElement, preview: UIImage, pixelMax: CGFloat)] = []
                items.reserveCapacity(rawImages.count)

                for (idx, rawImage) in rawImages.enumerated() {
                    guard let processed = ImageProcessor.process(rawImage) else { continue }
                    let pxW = max(1, processed.pixelSize.width)
                    let pxH = max(1, processed.pixelSize.height)
                    let fitScale = min(maxWorldW / pxW, maxWorldH / pxH)
                    let worldW = pxW * fitScale
                    let worldH = pxH * fitScale
                    let shift = CGFloat(idx) * stepOffset

                    let frame = CGRect(
                        x: centerWorld.x - worldW * 0.5 + shift,
                        y: centerWorld.y - worldH * 0.5 + shift,
                        width: worldW,
                        height: worldH
                    )
                    let imageEl = ImageElement(
                        id: ShortID.generate(),
                        mimeType: processed.mimeType,
                        base64Data: processed.base64Data,
                        frame: frame
                    )
                    items.append((imageEl, processed.previewImage, max(pxW, pxH)))
                }
                return items
            }.value

            guard !prepared.isEmpty else {
                showToast("Could not process image")
                return
            }

            var added: [CanvasElement] = []
            var newIDs = Set<String>()
            for item in prepared {
                let bucket = ImageProcessor.bucket(forScreenMaxPixels: item.pixelMax)
                ImageProcessor.storeImage(item.preview, id: item.element.id, bucket: bucket)
                added.append(.image(item.element))
                newIDs.insert(item.element.id)
            }

            commitElements(document.elements + added)
            tool = .lasso
            selectedIDs = newIDs
            showToast(added.count == 1 ? "Inserted image" : "Inserted \(added.count) images")
        }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        guard let url = activeURL else { return }
        let docSnapshot = document
        saveTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            saveTask = nil
            workspace.writeNoteAsync(docSnapshot, to: url)
        }
    }

    private func flushPendingSave() {
        if let pendingTask = saveTask {
            pendingTask.cancel()
            saveTask = nil
            if let url = activeURL {
                workspace.writeNote(document, to: url)
            }
        } else {
            workspace.waitForPendingSaves()
        }
    }

    private func isURL(_ candidate: URL?, affectedBy target: URL, isDirectory: Bool) -> Bool {
        guard let candidate else { return false }
        let candPath = candidate.standardizedFileURL.path
        let targetPath = target.standardizedFileURL.path
        if candPath == targetPath { return true }
        if isDirectory {
            let prefix = targetPath.hasSuffix("/") ? targetPath : targetPath + "/"
            return candPath.hasPrefix(prefix)
        }
        return false
    }

    private func handleSidebarRename(_ item: FileNode, newName: String, viewport: CGSize) {
        flushPendingSave()
        let oldActive = activeURL
        let affected = isURL(oldActive, affectedBy: item.url, isDirectory: item.isDirectory)
        guard let renamed = workspace.renameItem(at: item.url, newName: newName) else {
            showToast(item.isDirectory ? "Could not rename folder" : "Could not rename note")
            return
        }

        if affected, let oldActive {
            if item.isDirectory {
                let oldBase = item.url.standardizedFileURL.path
                let rel = String(oldActive.standardizedFileURL.path.dropFirst(oldBase.count))
                let trimmedRel = rel.hasPrefix("/") ? String(rel.dropFirst()) : rel
                activeURL = trimmedRel.isEmpty ? renamed : renamed.appendingPathComponent(trimmedRel)
            } else {
                activeURL = renamed
            }
            showToast("Renamed to \(renamed.lastPathComponent)")
        } else if !item.isDirectory {
            openNote(at: renamed, viewport: viewport)
        }
    }

    private func handleSidebarDelete(_ item: FileNode, viewport: CGSize) {
        let affected = isURL(activeURL, affectedBy: item.url, isDirectory: item.isDirectory)
        if affected {
            saveTask?.cancel()
            saveTask = nil
            workspace.waitForPendingSaves()
        }
        workspace.deleteItem(at: item.url)
        if affected {
            if let next = workspace.allSVGURLs().first {
                openNote(at: next, viewport: viewport)
            } else if let created = workspace.createNote(in: nil) {
                openNote(at: created, viewport: viewport)
            } else {
                noteLoadGeneration &+= 1
                activeURL = nil
                document = .empty
                elementsVersion &+= 1
                selectedIDs = []
                undoStack = []
                redoStack = []
            }
        }
    }

    private func showToast(_ msg: String) {
        withAnimation { toastMessage = msg }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            withAnimation {
                if toastMessage == msg {
                    toastMessage = nil
                }
            }
        }
    }
}
