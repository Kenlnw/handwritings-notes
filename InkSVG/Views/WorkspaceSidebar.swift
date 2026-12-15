import SwiftUI

struct WorkspaceSidebar: View {
    @ObservedObject var workspace: WorkspaceManager
    var activeURL: URL?
    var onSelectNote: (URL) -> Void
    var onCreateNote: (URL?, PageLayout) -> Void
    var onBeforeWorkspaceMutation: () -> Void
    var onRenameItem: (FileNode, String) -> Void
    var onDeleteItem: (FileNode) -> Void
    var onSelectCustomWorkspace: (URL) -> Void
    var onResetToDefaultWorkspace: () -> Void
    var onShareNote: (URL) -> Void
    var onClose: () -> Void

    @State private var searchText = ""
    @State private var expandedFolders: Set<URL> = []
    @State private var showFolderPicker = false
    @State private var showSVGImporter = false
    @State private var showNewFolderAlert = false
    @State private var newFolderParent: URL?
    @State private var newFolderName = ""
    @State private var renameTarget: FileNode?
    @State private var renameDraft = ""
    @State private var deleteTarget: FileNode?

    var body: some View {
        VStack(spacing: 0) {
            // Workspace Header (VS Code / Obsidian style)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: "folder.fill.badge.gearshape")
                        .foregroundStyle(.blue)
                    Text(workspace.workspaceName)
                        .font(.headline)
                        .lineLimit(1)
                    Spacer()
                    Button(action: {
                        Task { await workspace.refreshTreeAsync() }
                    }) {
                        Image(systemName: "arrow.clockwise")
                            .font(.subheadline)
                    }
                    .buttonStyle(.plain)
                    Button(action: onClose) {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }

                HStack(spacing: 8) {
                    Button {
                        showFolderPicker = true
                    } label: {
                        Label("Open Folder…", systemImage: "folder.badge.plus")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)

                    if workspace.isCustomWorkspace {
                        Button("Default") {
                            expandedFolders.removeAll()
                            onResetToDefaultWorkspace()
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                    }
                }
            }
            .padding(12)

            Divider()

            // Quick Actions + Search
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Menu {
                        Button {
                            onCreateNote(nil, .infinite)
                        } label: {
                            Label("Infinite Canvas", systemImage: "infinity")
                        }
                        Divider()
                        Button {
                            onCreateNote(nil, .paged(preset: .a4))
                        } label: {
                            Label("Paged — A4", systemImage: "doc.text")
                        }
                        Button {
                            onCreateNote(nil, .paged(preset: .letter))
                        } label: {
                            Label("Paged — Letter", systemImage: "doc.text")
                        }
                        Button {
                            onCreateNote(nil, .paged(preset: .b5))
                        } label: {
                            Label("Paged — B5", systemImage: "doc.text")
                        }
                        Button {
                            onCreateNote(nil, .paged(preset: .slide16x9))
                        } label: {
                            Label("Paged — 16:9 Slide", systemImage: "rectangle.on.rectangle")
                        }
                    } label: {
                        Label("New Note", systemImage: "square.and.pencil")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)

                    Button {
                        newFolderParent = nil
                        newFolderName = ""
                        showNewFolderAlert = true
                    } label: {
                        Image(systemName: "folder.badge.plus")
                    }
                    .buttonStyle(.bordered)

                    Button {
                        showSVGImporter = true
                    } label: {
                        Image(systemName: "square.and.arrow.down")
                    }
                    .buttonStyle(.bordered)
                }

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                        .font(.caption)
                    TextField("Search notes & PDFs…", text: $searchText)
                        .font(.subheadline)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color(.secondarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 9))
            }
            .padding(12)

            Divider()

            // File Tree
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    let rows = visibleRows
                    if rows.isEmpty {
                        Text("No .svg or .pdf files in this folder yet.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(20)
                    } else {
                        ForEach(rows) { row in
                            TreeNodeRow(
                                node: row.node,
                                depth: row.depth,
                                activeURL: activeURL,
                                expandedFolders: $expandedFolders,
                                forceExpand: !searchText.trimmingCharacters(in: .whitespaces).isEmpty,
                                onSelectNote: onSelectNote,
                                onNewNoteInFolder: { folderURL, layout in
                                    expandedFolders.insert(folderURL)
                                    onCreateNote(folderURL, layout)
                                },
                                onNewSubfolder: { folderURL in
                                    expandedFolders.insert(folderURL)
                                    newFolderParent = folderURL
                                    newFolderName = ""
                                    showNewFolderAlert = true
                                },
                                onRename: { item in
                                    renameTarget = item
                                    renameDraft = item.isDirectory
                                        ? item.name
                                        : (item.name as NSString).deletingPathExtension
                                },
                                onDuplicate: { item in
                                    onBeforeWorkspaceMutation()
                                    if let copyURL = workspace.duplicateItem(at: item.url) {
                                        onSelectNote(copyURL)
                                    }
                                },
                                onDelete: { item in
                                    deleteTarget = item
                                },
                                onShareNote: onShareNote
                            )
                        }
                    }
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 8)
            }
        }
        .frame(width: 295)
        .background(.regularMaterial)
        .overlay(alignment: .trailing) {
            Divider()
        }
        .sheet(isPresented: $showFolderPicker) {
            FolderPicker { url in
                expandedFolders.removeAll()
                onSelectCustomWorkspace(url)
            }
        }
        .sheet(isPresented: $showSVGImporter) {
            SVGImportPicker { urls in
                Task {
                    if let lastImported = await workspace.importSVGs(from: urls) {
                        onSelectNote(lastImported)
                    }
                }
            }
        }
        .alert("New Folder", isPresented: $showNewFolderAlert) {
            TextField("Folder name", text: $newFolderName)
            Button("Create") {
                if let created = workspace.createFolder(in: newFolderParent, name: newFolderName) {
                    expandedFolders.insert(created)
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Rename", isPresented: Binding(
            get: { renameTarget != nil },
            set: { if !$0 { renameTarget = nil } }
        )) {
            TextField("Name", text: $renameDraft)
            Button("Save") {
                if let target = renameTarget {
                    onRenameItem(target, renameDraft)
                }
                renameTarget = nil
            }
            Button("Cancel", role: .cancel) { renameTarget = nil }
        }
        .alert(
            deleteTarget.map { "Delete \"\($0.name)\"?" } ?? "Delete",
            isPresented: Binding(
                get: { deleteTarget != nil },
                set: { if !$0 { deleteTarget = nil } }
            )
        ) {
            Button("Delete", role: .destructive) {
                if let target = deleteTarget {
                    onDeleteItem(target)
                }
                deleteTarget = nil
            }
            Button("Cancel", role: .cancel) { deleteTarget = nil }
        } message: {
            if let target = deleteTarget, target.isDirectory {
                Text("This folder and all notes inside it will be permanently deleted.")
            } else {
                Text("This note will be permanently deleted.")
            }
        }
    }

    private var visibleRows: [VisibleTreeRow] {
        let forceExpand = !searchText.trimmingCharacters(in: .whitespaces).isEmpty
        return Self.flattenTree(filteredTree, expandedFolders: expandedFolders, forceExpand: forceExpand)
    }

    internal static func flattenTree(
        _ nodes: [FileNode],
        expandedFolders: Set<URL>,
        forceExpand: Bool
    ) -> [VisibleTreeRow] {
        var rows: [VisibleTreeRow] = []
        func walk(_ list: [FileNode], depth: Int) {
            for node in list {
                rows.append(VisibleTreeRow(node: node, depth: depth))
                if node.isDirectory && (forceExpand || expandedFolders.contains(node.url)) {
                    walk(node.children, depth: depth + 1)
                }
            }
        }
        walk(nodes, depth: 0)
        return rows
    }

    private var filteredTree: [FileNode] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return workspace.tree }
        return filterNodes(workspace.tree, query: q)
    }

    private func filterNodes(_ nodes: [FileNode], query: String) -> [FileNode] {
        var result: [FileNode] = []
        for node in nodes {
            if node.isDirectory {
                let kids = filterNodes(node.children, query: query)
                if !kids.isEmpty || node.name.lowercased().contains(query) {
                    var copy = node
                    copy.children = kids
                    result.append(copy)
                }
            } else if node.name.lowercased().contains(query) {
                result.append(node)
            }
        }
        return result
    }
}

internal struct VisibleTreeRow: Identifiable {
    var id: URL { node.url }
    let node: FileNode
    let depth: Int
}

private struct TreeNodeRow: View {
    let node: FileNode
    let depth: Int
    let activeURL: URL?
    @Binding var expandedFolders: Set<URL>
    let forceExpand: Bool
    let onSelectNote: (URL) -> Void
    let onNewNoteInFolder: (URL, PageLayout) -> Void
    let onNewSubfolder: (URL) -> Void
    let onRename: (FileNode) -> Void
    let onDuplicate: (FileNode) -> Void
    let onDelete: (FileNode) -> Void
    let onShareNote: (URL) -> Void

    private var isExpanded: Bool {
        forceExpand || expandedFolders.contains(node.url)
    }

    var body: some View {
        if node.isDirectory {
            HStack(spacing: 6) {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 12)
                Image(systemName: "folder.fill")
                    .foregroundStyle(.orange)
                    .font(.subheadline)
                Text(node.name)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Spacer()
                Menu {
                    Button {
                        onNewNoteInFolder(node.url, .infinite)
                    } label: {
                        Label("Infinite Canvas", systemImage: "infinity")
                    }
                    Button {
                        onNewNoteInFolder(node.url, .paged(preset: .a4))
                    } label: {
                        Label("Paged — A4", systemImage: "doc.text")
                    }
                    Button {
                        onNewNoteInFolder(node.url, .paged(preset: .letter))
                    } label: {
                        Label("Paged — Letter", systemImage: "doc.text")
                    }
                    Button {
                        onNewNoteInFolder(node.url, .paged(preset: .slide16x9))
                    } label: {
                        Label("Paged — 16:9 Slide", systemImage: "rectangle.on.rectangle")
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(4)
                }
                .buttonStyle(.plain)
            }
            .padding(.leading, CGFloat(depth * 14) + 6)
            .padding(.trailing, 6)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .onTapGesture {
                if expandedFolders.contains(node.url) {
                    expandedFolders.remove(node.url)
                } else {
                    expandedFolders.insert(node.url)
                }
            }
            .contextMenu {
                Button { onNewNoteInFolder(node.url, .infinite) } label: {
                    Label("New Infinite Note", systemImage: "infinity")
                }
                Button { onNewNoteInFolder(node.url, .paged(preset: .a4)) } label: {
                    Label("New Paged Note (A4)", systemImage: "doc.text")
                }
                Button { onNewSubfolder(node.url) } label: {
                    Label("New Subfolder", systemImage: "folder.badge.plus")
                }
                Button { onRename(node) } label: {
                    Label("Rename", systemImage: "pencil")
                }
                Button(role: .destructive) { onDelete(node) } label: {
                    Label("Delete Folder", systemImage: "trash")
                }
            }
        } else {
            let isActive = activeURL?.standardizedFileURL == node.url.standardizedFileURL
            let isPDF = node.url.isPDFDocument
            let displayName = (node.name as NSString).deletingPathExtension

            HStack(spacing: 7) {
                Image(systemName: isPDF ? "doc.fill" : "doc.richtext")
                    .font(.subheadline)
                    .foregroundStyle(isActive ? Color.accentColor : (isPDF ? Color.red.opacity(0.8) : Color.secondary))
                Text(displayName)
                    .font(.subheadline)
                    .fontWeight(isActive ? .semibold : .regular)
                    .foregroundStyle(isActive ? Color.accentColor : Color.primary)
                    .lineLimit(1)
                Spacer()
                if isPDF {
                    Text("PDF")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.red.opacity(0.12))
                        .foregroundStyle(Color.red.opacity(0.85))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }
            }
            .padding(.leading, CGFloat(depth * 14) + 22)
            .padding(.trailing, 8)
            .padding(.vertical, 7)
            .background(isActive ? Color.accentColor.opacity(0.14) : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
            .onTapGesture {
                onSelectNote(node.url)
            }
            .contextMenu {
                Button { onShareNote(node.url) } label: {
                    Label(isPDF ? "Share .pdf" : "Share .svg", systemImage: "square.and.arrow.up")
                }
                Button { onDuplicate(node) } label: {
                    Label("Duplicate", systemImage: "plus.square.on.square")
                }
                Button { onRename(node) } label: {
                    Label("Rename", systemImage: "pencil")
                }
                Button(role: .destructive) { onDelete(node) } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
        }
    }
}
