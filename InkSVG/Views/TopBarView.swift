import SwiftUI

struct TopBarView: View {
    var noteDisplayPath: String
    var activeURL: URL?
    var isPDF: Bool = false
    @Binding var pencilOnly: Bool
    @Binding var isReadMode: Bool
    @Binding var bgColor: PaperBg
    @Binding var guide: GuideType
    @Binding var pageLayout: PageLayout
    var canUndo: Bool
    var canRedo: Bool
    var onUndo: () -> Void
    var onRedo: () -> Void
    var onToggleSidebar: () -> Void
    var onRenameNote: (String) -> Void
    var onPaperChanged: () -> Void
    var onLayoutChanged: (PageLayout) -> Void
    var onShareSVG: () -> Void
    var onExportPDF: () -> Void

    @State private var showPaperPopover = false
    @State private var showRenameAlert = false
    @State private var renameDraft = ""

    var body: some View {
        HStack {
            // Left: Sidebar toggle + Note title + Undo/Redo sticking next to title bar
            HStack(spacing: 8) {
                Button(action: onToggleSidebar) {
                    Image(systemName: "sidebar.left")
                        .font(.system(size: 16, weight: .medium))
                        .frame(width: 40, height: 40)
                }
                .background(.ultraThinMaterial)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.10)))

                Button {
                    if let url = activeURL {
                        renameDraft = (url.lastPathComponent as NSString).deletingPathExtension
                        showRenameAlert = true
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isPDF ? "doc.fill" : "doc.richtext")
                            .font(.caption)
                            .foregroundStyle(isPDF ? Color.red.opacity(0.85) : Color.secondary)
                        Text(noteDisplayPath)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 40)
                }
                .foregroundStyle(.primary)
                .background(.ultraThinMaterial)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.10)))

                if !isReadMode {
                    HStack(spacing: 2) {
                        Button(action: onUndo) {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.system(size: 15, weight: .medium))
                                .frame(width: 36, height: 40)
                        }
                        .disabled(!canUndo)
                        .accessibilityLabel("Undo")

                        Divider().frame(height: 18)

                        Button(action: onRedo) {
                            Image(systemName: "arrow.uturn.forward")
                                .font(.system(size: 15, weight: .medium))
                                .frame(width: 36, height: 40)
                        }
                        .disabled(!canRedo)
                        .accessibilityLabel("Redo")
                    }
                    .foregroundStyle(.primary)
                    .background(.ultraThinMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.10)))
                }
            }

            Spacer()

            // Right: Read Mode, Pencil Only, Paper & Guide, Share .svg
            HStack(spacing: 8) {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        isReadMode.toggle()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: isReadMode ? "book.fill" : "book")
                        Text(isReadMode ? "Reading" : "Read")
                            .font(.caption.weight(.semibold))
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 40)
                    .foregroundStyle(isReadMode ? Color.white : Color.primary)
                    .background(isReadMode ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.ultraThinMaterial))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(isReadMode ? Color.accentColor : Color.primary.opacity(0.10))
                    )
                }

                if !isReadMode {
                    Button {
                        pencilOnly.toggle()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: pencilOnly ? "pencil.and.outline" : "hand.draw")
                            Text(pencilOnly ? "Pencil Only" : "Touch + Pencil")
                                .font(.caption.weight(.semibold))
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 40)
                        .foregroundStyle(pencilOnly ? Color.accentColor : Color.primary)
                        .background(pencilOnly ? AnyShapeStyle(Color.accentColor.opacity(0.14)) : AnyShapeStyle(.ultraThinMaterial))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(pencilOnly ? Color.accentColor.opacity(0.5) : Color.primary.opacity(0.10))
                        )
                    }
                }

                if !isPDF {
                    Button {
                        showPaperPopover = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "paintpalette")
                            Text("Paper")
                                .font(.caption.weight(.semibold))
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 40)
                    }
                    .foregroundStyle(.primary)
                    .background(.ultraThinMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.10)))
                    .popover(isPresented: $showPaperPopover) {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("PAPER LAYOUT")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.secondary)

                            HStack(spacing: 6) {
                                Button {
                                    if pageLayout.isPaged {
                                        onLayoutChanged(.infinite)
                                    }
                                } label: {
                                    Label("Infinite", systemImage: "infinity")
                                        .font(.caption.weight(!pageLayout.isPaged ? .bold : .regular))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 7)
                                        .background(!pageLayout.isPaged ? Color.accentColor.opacity(0.14) : Color(.secondarySystemBackground))
                                        .foregroundStyle(!pageLayout.isPaged ? Color.accentColor : Color.primary)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                }

                                Button {
                                    if !pageLayout.isPaged {
                                        onLayoutChanged(.paged(
                                            preset: pageLayout.preset,
                                            orientation: pageLayout.orientation,
                                            pageCount: 1,
                                            pageGap: pageLayout.pageGap
                                        ))
                                    }
                                } label: {
                                    Label("Paged", systemImage: "doc.on.doc")
                                        .font(.caption.weight(pageLayout.isPaged ? .bold : .regular))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 7)
                                        .background(pageLayout.isPaged ? Color.accentColor.opacity(0.14) : Color(.secondarySystemBackground))
                                        .foregroundStyle(pageLayout.isPaged ? Color.accentColor : Color.primary)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                }
                            }

                            if pageLayout.isPaged {
                                HStack(spacing: 6) {
                                    ForEach(PagePreset.allCases) { preset in
                                        let selected = pageLayout.preset == preset
                                        Button {
                                            onLayoutChanged(.paged(
                                                preset: preset,
                                                orientation: preset.defaultOrientation,
                                                pageCount: pageLayout.pageCount,
                                                pageGap: pageLayout.pageGap
                                            ))
                                        } label: {
                                            Text(preset.label)
                                                .font(.caption.weight(selected ? .bold : .regular))
                                                .frame(maxWidth: .infinity)
                                                .padding(.vertical, 6)
                                                .background(selected ? Color.accentColor.opacity(0.14) : Color(.secondarySystemBackground))
                                                .foregroundStyle(selected ? Color.accentColor : Color.primary)
                                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                        }
                                    }
                                }

                                HStack(spacing: 6) {
                                    ForEach(PageOrientation.allCases, id: \.self) { orient in
                                        let selected = pageLayout.orientation == orient
                                        Button {
                                            onLayoutChanged(.paged(
                                                preset: pageLayout.preset,
                                                orientation: orient,
                                                pageCount: pageLayout.pageCount,
                                                pageGap: pageLayout.pageGap
                                            ))
                                        } label: {
                                            Text(orient.label)
                                                .font(.caption.weight(selected ? .bold : .regular))
                                                .frame(maxWidth: .infinity)
                                                .padding(.vertical, 6)
                                                .background(selected ? Color.accentColor.opacity(0.14) : Color(.secondarySystemBackground))
                                                .foregroundStyle(selected ? Color.accentColor : Color.primary)
                                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                        }
                                    }
                                }

                                Text("\(Int(pageLayout.pageWidth)) × \(Int(pageLayout.pageHeight)) pt • \(pageLayout.pageCount) page\(pageLayout.pageCount == 1 ? "" : "s")")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }

                            Divider()

                            Text("PAPER BACKGROUND (SAVED IN .SVG)")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.secondary)

                            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                                ForEach(PaperBg.allCases, id: \.self) { option in
                                    Button {
                                        bgColor = option
                                        onPaperChanged()
                                    } label: {
                                        HStack(spacing: 6) {
                                            RoundedRectangle(cornerRadius: 4)
                                                .fill(option.swiftUIColor)
                                                .frame(width: 16, height: 16)
                                                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.primary.opacity(0.2)))
                                            Text(option.label)
                                                .font(.caption.weight(bgColor == option ? .bold : .regular))
                                            Spacer()
                                        }
                                        .padding(8)
                                        .background(bgColor == option ? Color.accentColor.opacity(0.14) : Color(.secondarySystemBackground))
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                    }
                                    .foregroundStyle(.primary)
                                }
                            }

                            Text("CANVAS GUIDE")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.secondary)

                            HStack(spacing: 6) {
                                ForEach(GuideType.allCases, id: \.self) { g in
                                    Button {
                                        guide = g
                                        onPaperChanged()
                                    } label: {
                                        Text(g.label)
                                            .font(.caption.weight(guide == g ? .bold : .regular))
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 7)
                                            .background(guide == g ? Color.accentColor.opacity(0.14) : Color(.secondarySystemBackground))
                                            .foregroundStyle(guide == g ? Color.accentColor : Color.primary)
                                            .clipShape(RoundedRectangle(cornerRadius: 8))
                                    }
                                }
                            }
                        }
                        .padding(14)
                        .frame(width: 280)
                    }
                }

                if activeURL != nil {
                    if isPDF {
                        Button(action: onShareSVG) {
                            HStack(spacing: 5) {
                                Image(systemName: "square.and.arrow.up")
                                Text("Share PDF")
                                    .font(.caption.weight(.semibold))
                            }
                            .padding(.horizontal, 12)
                            .frame(height: 40)
                        }
                        .foregroundStyle(.primary)
                        .background(.ultraThinMaterial)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.10)))
                    } else {
                        Menu {
                            Button(action: onShareSVG) {
                                Label("Share .svg", systemImage: "doc.plaintext")
                            }
                            Button(action: onExportPDF) {
                                Label("Export PDF", systemImage: "doc.richtext")
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "square.and.arrow.up")
                                Text("Share")
                                    .font(.caption.weight(.semibold))
                            }
                            .padding(.horizontal, 12)
                            .frame(height: 40)
                        }
                        .foregroundStyle(.primary)
                        .background(.ultraThinMaterial)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.10)))
                    }
                }
            }
        }
        .alert("Rename Note", isPresented: $showRenameAlert) {
            TextField("Note name", text: $renameDraft)
            Button("Save") {
                onRenameNote(renameDraft)
            }
            Button("Cancel", role: .cancel) {}
        }
    }
}
