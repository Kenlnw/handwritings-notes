import PhotosUI
import SwiftUI
import UIKit

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @StateObject private var workspace = WorkspaceManager()

    private var palette: SoratchPalette {
        SoratchPalette(colorScheme)
    }

    @State private var loadState = NoteLoadState()
    @State private var document: NoteDocument = .empty
    @State private var elementsVersion: Int = 0
    @State private var camera: CameraState = CameraState()

    private var activeURL: URL? {
        loadState.activeURL
    }

    private var isActivePDF: Bool {
        activeURL?.isPDFDocument == true
    }

    @State private var tool: ToolType = .pen
    @State private var colorHex: String = "#1E293B"
    @State private var strokeSize: CGFloat = 4.5
    @State private var pencilOnly: Bool = true
    @State private var isReadMode: Bool = false
    @State private var selectedIDs: Set<String> = []

    private struct HistorySnapshot {
        var elements: [CanvasElement]
        var pageLayout: PageLayout
    }

    @State private var sidebarOpen: Bool = false
    @State private var undoStack: [HistorySnapshot] = []
    @State private var redoStack: [HistorySnapshot] = []

    @State private var saveTask: Task<Void, Never>?
    @State private var toastTask: Task<Void, Never>?
    @State private var toastMessage: String?

    @State private var showPhotoPicker = false
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showImageFilePicker = false
    @State private var showPageManager = false
    @State private var sharedFile: ShareableFile?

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
                        onCreateNote: { folder, layout in
                            flushPendingSave()
                            let initialDoc = NoteDocument(
                                elements: [],
                                bgColor: .warm,
                                guide: .dots,
                                pageLayout: layout
                            )
                            if let created = workspace.createNote(in: folder, initialDocument: initialDoc) {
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
                        onSelectCustomWorkspace: { url in
                            handleWorkspaceSwitch(viewport: geo.size) {
                                workspace.selectCustomWorkspace(url)
                            }
                        },
                        onResetToDefaultWorkspace: {
                            handleWorkspaceSwitch(viewport: geo.size) {
                                workspace.resetToDefaultWorkspace()
                            }
                        },
                        onShareNote: { url in
                            shareSVG(at: url)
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
                        documentURL: activeURL,
                        elements: document.elements,
                        elementsVersion: elementsVersion,
                        camera: $camera,
                        bgColor: document.bgColor,
                        guide: document.guide,
                        pageLayout: document.pageLayout,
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
                        },
                        onAddPage: {
                            appendAndScrollToNewPage(viewport: geo.size)
                        }
                    )
                    .ignoresSafeArea()

                    VStack {
                        TopBarView(
                            noteDisplayPath: activeURL.map { workspace.relativePath(for: $0) } ?? "Untitled.svg",
                            activeURL: activeURL,
                            isPDF: isActivePDF,
                            pencilOnly: $pencilOnly,
                            isReadMode: $isReadMode,
                            bgColor: $document.bgColor,
                            guide: $document.guide,
                            pageLayout: $document.pageLayout,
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
                                guard loadState.canMutateCurrentNote(), let activeURL else { return }
                                flushPendingSave()
                                if let renamed = workspace.renameItem(at: activeURL, newName: newName) {
                                    loadState.updateActiveURLAfterRename(renamed)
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
                            },
                            onLayoutChanged: { targetLayout in
                                let prevPage = document.pageLayout.isPaged ? currentPageIndex(viewport: geo.size) : 0
                                let next = PageOperations.changeLayout(of: document, to: targetLayout)
                                commitDocument(
                                    next,
                                    toast: next.pageLayout.isPaged
                                        ? "Paged (\(next.pageLayout.preset.label) \(next.pageLayout.orientation.label))"
                                        : "Infinite Canvas"
                                )
                                if next.pageLayout.isPaged {
                                    let targetPage = min(prevPage, max(0, next.pageLayout.pageCount - 1))
                                    camera = Geometry.computeFitPageCamera(
                                        pageRect: next.pageLayout.pageRect(for: targetPage),
                                        viewportSize: geo.size
                                    )
                                }
                            },
                            onShareSVG: {
                                if let activeURL {
                                    shareSVG(at: activeURL)
                                }
                            },
                            onExportPDF: {
                                exportCurrentNoteAsPDF()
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
                                .font(.system(.caption, design: .rounded).weight(.bold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .foregroundStyle(palette.paper)
                                .soratchChrome(
                                    palette,
                                    cornerRadius: 10,
                                    fill: palette.ink,
                                    borderColor: palette.accent,
                                    borderWidth: 1.5,
                                    shadowColor: palette.accent,
                                    shadowOffset: 2.0
                                )
                                .padding(.top, 6)
                                .transition(.opacity)
                        }

                        Spacer()

                        HStack {
                            if document.pageLayout.isPaged {
                                pageIndicatorPill(viewport: geo.size)
                                    .padding(.leading, 14)
                                    .padding(.bottom, 8)
                            }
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
                                allowImages: !isActivePDF,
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
            .tint(palette.accent)
            .photosPicker(isPresented: $showPhotoPicker, selection: $selectedPhotoItem, matching: .images)
            .onChange(of: selectedPhotoItem) { _, item in
                guard let item else { return }
                let viewport = geo.size
                let expectedGen = loadState.generation
                let expectedURL = activeURL
                Task { @MainActor in
                    defer { selectedPhotoItem = nil }
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let uiImage = UIImage(data: data) {
                        guard loadState.canApplyAsyncEdit(expectedGeneration: expectedGen, expectedURL: expectedURL) else { return }
                        insertImage(uiImage, viewport: viewport)
                    } else if loadState.canApplyAsyncEdit(expectedGeneration: expectedGen, expectedURL: expectedURL) {
                        showToast("Could not load photo")
                    }
                }
            }
            .sheet(isPresented: $showImageFilePicker) {
                ImageFilePicker { urls in
                    insertImageURLs(urls, viewport: geo.size)
                }
            }
            .sheet(isPresented: $showPageManager) {
                PageManagerView(
                    document: document,
                    elementsVersion: elementsVersion,
                    currentPageIndex: currentPageIndex(viewport: geo.size),
                    isReadMode: isReadMode || isActivePDF,
                    pdfURL: isActivePDF ? activeURL : nil,
                    onSelectPage: { idx in
                        scrollToPage(idx, viewport: geo.size)
                    },
                    onAddPage: {
                        let next = PageOperations.appendPage(to: document)
                        let newIdx = max(0, next.pageLayout.pageCount - 1)
                        commitDocument(next, toast: "Added Page \(newIdx + 1)")
                        scrollToPage(newIdx, viewport: geo.size)
                    },
                    onInsertBefore: { idx in
                        let next = PageOperations.insertBlankPage(at: idx, in: document)
                        commitDocument(next, toast: "Inserted Page \(idx + 1)")
                    },
                    onInsertAfter: { idx in
                        let next = PageOperations.insertBlankPage(at: idx + 1, in: document)
                        commitDocument(next, toast: "Inserted Page \(idx + 2)")
                    },
                    onDuplicatePage: { idx in
                        let next = PageOperations.duplicatePage(at: idx, in: document)
                        commitDocument(next, toast: "Duplicated Page \(idx + 1)")
                    },
                    onMovePage: { from, to in
                        let next = PageOperations.movePage(from: from, to: to, in: document)
                        commitDocument(next, toast: "Moved Page \(from + 1) to \(to + 1)")
                    },
                    onDeletePage: { idx in
                        let next = PageOperations.deletePage(at: idx, in: document)
                        commitDocument(next, toast: "Deleted Page \(idx + 1)")
                        let clamped = min(idx, max(0, next.pageLayout.pageCount - 1))
                        scrollToPage(clamped, viewport: geo.size)
                    }
                )
            }
            .sheet(item: $sharedFile) { file in
                ActivityShareSheet(activityItems: [file.url])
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
                    .font(.caption.weight(.bold))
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
                    .font(.system(.caption, design: .rounded).weight(.bold))
                    .monospacedDigit()
                    .frame(minWidth: 44, minHeight: 30)
            }

            Button {
                zoomAroundCenter(factor: 1.25, viewport: viewport)
            } label: {
                Image(systemName: "plus")
                    .font(.caption.weight(.bold))
                    .frame(width: 30, height: 30)
            }

            Rectangle()
                .fill(palette.softBorder)
                .frame(width: 1.25, height: 18)

            Button {
                if document.pageLayout.isPaged {
                    let idx = currentPageIndex(viewport: viewport)
                    camera = Geometry.computeFitPageCamera(
                        pageRect: document.pageLayout.pageRect(for: idx),
                        viewportSize: viewport
                    )
                } else {
                    camera = Geometry.computeFitCamera(elements: document.elements, viewportSize: viewport, padding: 80)
                }
            } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.caption.weight(.bold))
                    .frame(width: 30, height: 30)
            }
        }
        .foregroundStyle(palette.ink)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .soratchChrome(palette, cornerRadius: 12, fill: palette.paper, borderWidth: 1.5, shadowOffset: 2.5)
    }

    private func pageIndicatorPill(viewport: CGSize) -> some View {
        let count = max(1, document.pageLayout.pageCount)
        let current = currentPageIndex(viewport: viewport)

        return HStack(spacing: 4) {
            Button {
                scrollToPage(max(0, current - 1), viewport: viewport)
            } label: {
                Image(systemName: "chevron.up")
                    .font(.caption.weight(.bold))
                    .frame(width: 28, height: 30)
                    .opacity(current <= 0 ? 0.35 : 1)
            }
            .disabled(current <= 0)

            Button {
                showPageManager = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "square.grid.2x2")
                        .font(.caption.weight(.bold))
                    Text("Page \(current + 1) / \(count)")
                        .font(.system(.caption, design: .rounded).weight(.bold))
                        .monospacedDigit()
                }
                .padding(.horizontal, 6)
                .frame(minHeight: 30)
            }

            Button {
                scrollToPage(min(count - 1, current + 1), viewport: viewport)
            } label: {
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.bold))
                    .frame(width: 28, height: 30)
                    .opacity(current >= count - 1 ? 0.35 : 1)
            }
            .disabled(current >= count - 1)
        }
        .foregroundStyle(palette.ink)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .soratchChrome(palette, cornerRadius: 12, fill: palette.paper, borderWidth: 1.5, shadowOffset: 2.5)
    }

    private func currentPageIndex(viewport: CGSize) -> Int {
        guard document.pageLayout.isPaged else { return 0 }
        let centerY = (viewport.height * 0.5 - camera.offset.y) / max(0.05, camera.zoom)
        return document.pageLayout.nearestPageIndex(forWorldY: centerY)
    }

    private func scrollToPage(_ index: Int, viewport: CGSize) {
        guard document.pageLayout.isPaged else { return }
        let clamped = min(max(0, index), max(0, document.pageLayout.pageCount - 1))
        camera = Geometry.computeFitPageCamera(
            pageRect: document.pageLayout.pageRect(for: clamped),
            viewportSize: viewport
        )
    }

    private func appendAndScrollToNewPage(viewport: CGSize) {
        let next = PageOperations.appendPage(to: document)
        let newIdx = max(0, next.pageLayout.pageCount - 1)
        commitDocument(next, toast: "Page \(newIdx + 1)")
        scrollToPage(newIdx, viewport: viewport)
    }

    private func shareSVG(at url: URL) {
        flushPendingSave()
        sharedFile = ShareableFile(url: url)
    }

    private func exportCurrentNoteAsPDF() {
        flushPendingSave()
        guard loadState.canMutateCurrentNote() else { return }
        let docSnapshot = document
        let name = activeURL?.lastPathComponent ?? "Untitled"
        Task { @MainActor in
            let pdfURL = await Task.detached(priority: .userInitiated) {
                PDFExporter.exportPDF(doc: docSnapshot, fileName: name)
            }.value
            if let pdfURL {
                sharedFile = ShareableFile(url: pdfURL)
            } else {
                showToast("Could not export PDF")
            }
        }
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
        if activeURL != nil || loadState.isLoading { return }
        if let first = workspace.allSVGURLs().first {
            openNote(at: first, viewport: viewport)
        } else if let created = workspace.createNote(in: nil) {
            openNote(at: created, viewport: viewport)
        }
    }

    private func openNote(at url: URL, viewport: CGSize) {
        flushPendingSave()
        let gen = loadState.beginLoad()

        Task { @MainActor in
            let result: Result<NoteDocument, Error> = await Task.detached(priority: .userInitiated) {
                Result {
                    try WorkspaceManager.readNoteOffMain(at: url)
                }
            }.value
            guard let outcome = loadState.completeLoad(generation: gen, url: url, result: result) else { return }
            switch outcome {
            case .success(let loaded):
                document = loaded
                elementsVersion &+= 1
                selectedIDs = []
                undoStack = []
                redoStack = []
                colorHex = loaded.bgColor.defaultInkHex
                if loaded.pageLayout.isPaged {
                    camera = Geometry.computeFitPageCamera(
                        pageRect: loaded.pageLayout.pageRect(for: 0),
                        viewportSize: viewport
                    )
                } else {
                    camera = Geometry.computeFitCamera(elements: loaded.elements, viewportSize: viewport, padding: 90)
                }
            case .failure(let error):
                if case PDFCodecError.locked = error {
                    showToast("PDF is password-protected")
                } else {
                    showToast("Could not open \(url.lastPathComponent)")
                }
            }
        }
    }

    private func commitElements(_ next: [CanvasElement]) {
        guard loadState.canMutateCurrentNote() else { return }
        undoStack = Array(undoStack.suffix(maxHistory - 1)) + [
            HistorySnapshot(elements: document.elements, pageLayout: document.pageLayout)
        ]
        redoStack = []
        document.elements = next
        elementsVersion &+= 1
        scheduleSave()
    }

    private func commitDocument(_ next: NoteDocument, toast: String? = nil) {
        guard loadState.canMutateCurrentNote() else { return }
        undoStack = Array(undoStack.suffix(maxHistory - 1)) + [
            HistorySnapshot(elements: document.elements, pageLayout: document.pageLayout)
        ]
        redoStack = []
        document = next
        elementsVersion &+= 1
        selectedIDs = []
        scheduleSave()
        if let toast {
            showToast(toast)
        }
    }

    private func handleUndo() {
        guard loadState.canMutateCurrentNote(), let prev = undoStack.popLast() else { return }
        redoStack.append(HistorySnapshot(elements: document.elements, pageLayout: document.pageLayout))
        document.elements = prev.elements
        document.pageLayout = prev.pageLayout
        elementsVersion &+= 1
        selectedIDs = []
        scheduleSave()
    }

    private func handleRedo() {
        guard loadState.canMutateCurrentNote(), let next = redoStack.popLast() else { return }
        undoStack.append(HistorySnapshot(elements: document.elements, pageLayout: document.pageLayout))
        document.elements = next.elements
        document.pageLayout = next.pageLayout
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
        guard !isActivePDF else { return }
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
        guard !isActivePDF, !rawImages.isEmpty else { return }
        insertPreparedImages(viewport: viewport) { rawImages }
    }

    private func insertImageURLs(_ urls: [URL], viewport: CGSize) {
        guard !isActivePDF, !urls.isEmpty else { return }
        let accessedURLs = urls.filter { $0.startAccessingSecurityScopedResource() }
        insertPreparedImages(viewport: viewport) {
            defer {
                for url in accessedURLs {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            return urls.compactMap { url in
                guard let data = try? Data(contentsOf: url) else { return nil }
                return UIImage(data: data)
            }
        }
    }

    private func insertPreparedImages(viewport: CGSize, loadImages: @Sendable @escaping () -> [UIImage]) {
        guard loadState.canMutateCurrentNote() else { return }
        let expectedGen = loadState.generation
        let expectedURL = activeURL
        let zoom = camera.zoom
        let offset = camera.offset
        var maxWorldW = min(max(220, viewport.width * 0.55), 520) / zoom
        var maxWorldH = min(max(220, viewport.height * 0.55), 520) / zoom
        var centerWorld = CGPoint(
            x: (viewport.width * 0.5 - offset.x) / zoom,
            y: (viewport.height * 0.5 - offset.y) / zoom
        )
        let targetPageRect: CGRect?
        if document.pageLayout.isPaged {
            let pageIdx = document.pageLayout.nearestPageIndex(forWorldY: centerWorld.y)
            let pageRect = document.pageLayout.pageRect(for: pageIdx)
            targetPageRect = pageRect
            maxWorldW = min(maxWorldW, max(80, pageRect.width - 48))
            maxWorldH = min(maxWorldH, max(80, pageRect.height - 48))
            centerWorld = CGPoint(
                x: min(max(centerWorld.x, pageRect.minX + 24), pageRect.maxX - 24),
                y: min(max(centerWorld.y, pageRect.minY + 24), pageRect.maxY - 24)
            )
        } else {
            targetPageRect = nil
        }
        let stepOffset = 24 / zoom

        Task { @MainActor in
            let prepared = await Task.detached(priority: .userInitiated) {
                let rawImages = loadImages()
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

                    var originX = centerWorld.x - worldW * 0.5 + shift
                    var originY = centerWorld.y - worldH * 0.5 + shift
                    if let pageRect = targetPageRect {
                        originX = min(max(originX, pageRect.minX + 12), max(pageRect.minX + 12, pageRect.maxX - worldW - 12))
                        originY = min(max(originY, pageRect.minY + 12), max(pageRect.minY + 12, pageRect.maxY - worldH - 12))
                    }

                    let frame = CGRect(
                        x: originX,
                        y: originY,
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

            guard loadState.canApplyAsyncEdit(expectedGeneration: expectedGen, expectedURL: expectedURL) else {
                return
            }

            guard !prepared.isEmpty else {
                showToast("Could not process image")
                return
            }

            var added: [CanvasElement] = []
            var newIDs = Set<String>()
            for item in prepared {
                let bucket = ImageProcessor.bucket(forScreenMaxPixels: item.pixelMax)
                let cacheKey = ImageProcessor.cacheID(for: item.element.id, base64: item.element.base64Data)
                ImageProcessor.storeImage(item.preview, id: cacheKey, bucket: bucket)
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
        guard loadState.canMutateCurrentNote(), let url = activeURL else { return }
        let docSnapshot = document
        let debounceNs: UInt64 = url.isPDFDocument ? 1_800_000_000 : 1_200_000_000
        saveTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: debounceNs)
            guard !Task.isCancelled else { return }
            saveTask = nil
            workspace.writeNoteAsync(docSnapshot, to: url)
        }
    }

    private func flushPendingSave() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        if let pendingTask = saveTask {
            pendingTask.cancel()
            saveTask = nil
            if let url = activeURL, !loadState.isLoading {
                workspace.writeNote(document, to: url)
            } else {
                workspace.waitForPendingSaves()
            }
        } else {
            workspace.waitForPendingSaves()
        }
    }

    private func clearActiveNoteState() {
        saveTask?.cancel()
        saveTask = nil
        loadState.clearActiveNote()
        document = .empty
        elementsVersion &+= 1
        selectedIDs = []
        undoStack = []
        redoStack = []
    }

    private func handleWorkspaceSwitch(viewport: CGSize, apply: () -> Void) {
        flushPendingSave()
        apply()
        if let first = workspace.allSVGURLs().first {
            openNote(at: first, viewport: viewport)
        } else if let created = workspace.createNote(in: nil) {
            openNote(at: created, viewport: viewport)
        } else {
            clearActiveNoteState()
            showToast("Workspace has no writable notes")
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
                loadState.updateActiveURLAfterRename(trimmedRel.isEmpty ? renamed : renamed.appendingPathComponent(trimmedRel))
            } else {
                loadState.updateActiveURLAfterRename(renamed)
            }
            showToast("Renamed to \(renamed.lastPathComponent)")
        } else if !item.isDirectory {
            showToast("Renamed to \(renamed.lastPathComponent)")
        }
    }

    private func handleSidebarDelete(_ item: FileNode, viewport: CGSize) {
        let affected = isURL(activeURL, affectedBy: item.url, isDirectory: item.isDirectory)
        if affected {
            saveTask?.cancel()
            saveTask = nil
        }
        workspace.deleteItem(at: item.url)
        if affected {
            if let next = workspace.allSVGURLs().first {
                openNote(at: next, viewport: viewport)
            } else if let created = workspace.createNote(in: nil) {
                openNote(at: created, viewport: viewport)
            } else {
                clearActiveNoteState()
            }
        }
    }

    private func showToast(_ msg: String) {
        toastTask?.cancel()
        withAnimation { toastMessage = msg }
        toastTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            guard !Task.isCancelled else { return }
            toastTask = nil
            withAnimation {
                toastMessage = nil
            }
        }
    }
}
