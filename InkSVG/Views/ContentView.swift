import SwiftUI

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var workspace = WorkspaceManager()

    @State private var activeURL: URL?
    @State private var document: NoteDocument = .empty
    @State private var camera: CameraState = CameraState()

    @State private var tool: ToolType = .pen
    @State private var colorHex: String = "#1E293B"
    @State private var strokeSize: CGFloat = 4.5
    @State private var pencilOnly: Bool = true
    @State private var selectedIDs: Set<String> = []

    @State private var sidebarOpen: Bool = false
    @State private var undoStack: [[CanvasElement]] = []
    @State private var redoStack: [[CanvasElement]] = []

    @State private var saveWorkItem: DispatchWorkItem?
    @State private var toastMessage: String?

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
                        camera: $camera,
                        bgColor: document.bgColor,
                        guide: document.guide,
                        tool: tool,
                        colorHex: colorHex,
                        strokeSize: strokeSize,
                        pencilOnly: pencilOnly,
                        selectedIDs: $selectedIDs,
                        onCommitElements: commitElements,
                        onPencilDoubleTap: {
                            tool = (tool == .eraser) ? .pen : .eraser
                            showToast(tool == .eraser ? "Eraser" : "Pen")
                        }
                    )
                    .ignoresSafeArea()

                    // Top Bar
                    VStack {
                        TopBarView(
                            noteDisplayPath: activeURL.map { workspace.relativePath(for: $0) } ?? "Untitled.svg",
                            activeURL: activeURL,
                            pencilOnly: $pencilOnly,
                            bgColor: $document.bgColor,
                            guide: $document.guide,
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

                        if !selectedIDs.isEmpty {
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
                    }

                    // Bottom Floating Toolbar & Zoom Pill
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            zoomControls(viewport: geo.size)
                                .padding(.trailing, 14)
                                .padding(.bottom, 8)
                        }
                        FloatingToolbar(
                            tool: $tool,
                            colorHex: $colorHex,
                            strokeSize: $strokeSize,
                            bgColor: document.bgColor,
                            canUndo: !undoStack.isEmpty,
                            canRedo: !redoStack.isEmpty,
                            onUndo: handleUndo,
                            onRedo: handleRedo
                        )
                        .padding(.horizontal, 12)
                        .padding(.bottom, 14)
                    }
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
                    .frame(minWidth: 44, height: 30)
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
        let loaded = workspace.readNote(at: url)
        activeURL = url
        document = loaded
        colorHex = loaded.bgColor.defaultInkHex
        selectedIDs = []
        undoStack = []
        redoStack = []
        camera = Geometry.computeFitCamera(elements: loaded.elements, viewportSize: viewport, padding: 90)
    }

    private func commitElements(_ next: [CanvasElement]) {
        undoStack = Array(undoStack.suffix(maxHistory - 1)) + [document.elements]
        redoStack = []
        document.elements = next
        scheduleSave()
    }

    private func handleUndo() {
        guard let prev = undoStack.popLast() else { return }
        redoStack.append(document.elements)
        document.elements = prev
        selectedIDs = []
        scheduleSave()
    }

    private func handleRedo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(document.elements)
        document.elements = next
        selectedIDs = []
        scheduleSave()
    }

    private func duplicateSelection() {
        var copies: [CanvasElement] = []
        var newIDs = Set<String>()
        for el in document.elements where selectedIDs.contains(el.id) {
            let newID = UUID().uuidString
            let translated = el.translated(dx: 28, dy: 28)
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
            }
            copies.append(cloned)
            newIDs.insert(newID)
        }
        if !copies.isEmpty {
            commitElements(document.elements + copies)
            selectedIDs = newIDs
        }
    }

    private func scheduleSave() {
        saveWorkItem?.cancel()
        guard let url = activeURL else { return }
        let docSnapshot = document
        let item = DispatchWorkItem { [weak workspace] in
            workspace?.writeNote(docSnapshot, to: url)
        }
        saveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: item)
    }

    private func flushPendingSave() {
        saveWorkItem?.cancel()
        saveWorkItem = nil
        if let url = activeURL {
            workspace.writeNote(document, to: url)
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
