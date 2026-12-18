import SwiftUI

struct TopBarView: View {
    @Environment(\.colorScheme) private var colorScheme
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

    private var palette: SoratchPalette {
        SoratchPalette(colorScheme)
    }

    var body: some View {
        HStack {
            // Left: Sidebar toggle + Note title + Undo/Redo sticking next to title bar
            HStack(spacing: 8) {
                Button(action: onToggleSidebar) {
                    Image(systemName: "sidebar.left")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(width: 40, height: 40)
                }
                .foregroundStyle(palette.ink)
                .soratchChrome(palette, cornerRadius: 12, fill: palette.paper, borderWidth: 1.5, shadowOffset: 2.5)

                Button {
                    if let url = activeURL {
                        renameDraft = (url.lastPathComponent as NSString).deletingPathExtension
                        showRenameAlert = true
                    }
                } label: {
                    HStack(spacing: 7) {
                        SoratchIcon(kind: isPDF ? .pdfFile : .svgNote, size: 18)
                        Text(noteDisplayPath)
                            .font(.system(.subheadline, design: .rounded).weight(.semibold))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 40)
                }
                .foregroundStyle(palette.ink)
                .soratchChrome(palette, cornerRadius: 12, fill: palette.paper, borderWidth: 1.5, shadowOffset: 2.5)

                if !isReadMode {
                    HStack(spacing: 2) {
                        Button(action: onUndo) {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.system(size: 15, weight: .semibold))
                                .frame(width: 36, height: 40)
                                .opacity(canUndo ? 1 : 0.35)
                        }
                        .disabled(!canUndo)
                        .accessibilityLabel("Undo")

                        Rectangle()
                            .fill(palette.softBorder)
                            .frame(width: 1.25, height: 18)

                        Button(action: onRedo) {
                            Image(systemName: "arrow.uturn.forward")
                                .font(.system(size: 15, weight: .semibold))
                                .frame(width: 36, height: 40)
                                .opacity(canRedo ? 1 : 0.35)
                        }
                        .disabled(!canRedo)
                        .accessibilityLabel("Redo")
                    }
                    .foregroundStyle(palette.ink)
                    .soratchChrome(palette, cornerRadius: 12, fill: palette.paper, borderWidth: 1.5, shadowOffset: 2.5)
                }
            }

            Spacer()

            // Right: Read Mode, Pencil Only, Paper & Guide, Share
            HStack(spacing: 8) {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        isReadMode.toggle()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: isReadMode ? "book.fill" : "book")
                        Text(isReadMode ? "Reading" : "Read")
                            .font(.system(.caption, design: .rounded).weight(.bold))
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 40)
                    .foregroundStyle(isReadMode ? Color.white : palette.ink)
                    .soratchChrome(
                        palette,
                        cornerRadius: 12,
                        fill: isReadMode ? palette.cobalt : palette.paper,
                        borderWidth: 1.5,
                        shadowOffset: 2.5
                    )
                }

                if !isReadMode {
                    Button {
                        pencilOnly.toggle()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: pencilOnly ? "pencil.and.outline" : "hand.draw")
                            Text(pencilOnly ? "Pencil Only" : "Touch + Pencil")
                                .font(.system(.caption, design: .rounded).weight(.bold))
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 40)
                        .foregroundStyle(pencilOnly ? palette.cobalt : palette.ink)
                        .soratchChrome(
                            palette,
                            cornerRadius: 12,
                            fill: pencilOnly ? palette.cobaltSoft : palette.paper,
                            borderColor: pencilOnly ? palette.cobalt : palette.ink,
                            borderWidth: 1.5,
                            shadowColor: pencilOnly ? palette.cobalt : palette.shadow,
                            shadowOffset: 2.5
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
                                .font(.system(.caption, design: .rounded).weight(.bold))
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 40)
                    }
                    .foregroundStyle(palette.ink)
                    .soratchChrome(palette, cornerRadius: 12, fill: palette.paper, borderWidth: 1.5, shadowOffset: 2.5)
                    .popover(isPresented: $showPaperPopover) {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Layout")
                                .font(.system(.caption, design: .rounded).weight(.bold))
                                .foregroundStyle(palette.mutedInk)

                            HStack(spacing: 6) {
                                Button {
                                    if pageLayout.isPaged {
                                        onLayoutChanged(.infinite)
                                    }
                                } label: {
                                    Label("Infinite", systemImage: "infinity")
                                        .font(.system(.caption, design: .rounded).weight(!pageLayout.isPaged ? .bold : .medium))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 7)
                                        .background(!pageLayout.isPaged ? palette.cobaltSoft : palette.card)
                                        .foregroundStyle(!pageLayout.isPaged ? palette.cobalt : palette.ink)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 8)
                                                .stroke(!pageLayout.isPaged ? palette.cobalt : palette.softBorder, lineWidth: 1.25)
                                        )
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
                                        .font(.system(.caption, design: .rounded).weight(pageLayout.isPaged ? .bold : .medium))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 7)
                                        .background(pageLayout.isPaged ? palette.cobaltSoft : palette.card)
                                        .foregroundStyle(pageLayout.isPaged ? palette.cobalt : palette.ink)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 8)
                                                .stroke(pageLayout.isPaged ? palette.cobalt : palette.softBorder, lineWidth: 1.25)
                                        )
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
                                                .font(.system(.caption, design: .rounded).weight(selected ? .bold : .medium))
                                                .frame(maxWidth: .infinity)
                                                .padding(.vertical, 6)
                                                .background(selected ? palette.cobaltSoft : palette.card)
                                                .foregroundStyle(selected ? palette.cobalt : palette.ink)
                                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 8)
                                                        .stroke(selected ? palette.cobalt : palette.softBorder, lineWidth: 1.25)
                                                )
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
                                                .font(.system(.caption, design: .rounded).weight(selected ? .bold : .medium))
                                                .frame(maxWidth: .infinity)
                                                .padding(.vertical, 6)
                                                .background(selected ? palette.cobaltSoft : palette.card)
                                                .foregroundStyle(selected ? palette.cobalt : palette.ink)
                                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 8)
                                                        .stroke(selected ? palette.cobalt : palette.softBorder, lineWidth: 1.25)
                                                )
                                        }
                                    }
                                }

                                Text("\(Int(pageLayout.pageWidth)) × \(Int(pageLayout.pageHeight)) pt • \(pageLayout.pageCount) page\(pageLayout.pageCount == 1 ? "" : "s")")
                                    .font(.caption2)
                                    .foregroundStyle(palette.mutedInk)
                            }

                            Rectangle()
                                .fill(palette.softBorder)
                                .frame(height: 1.25)

                            Text("Paper")
                                .font(.system(.caption, design: .rounded).weight(.bold))
                                .foregroundStyle(palette.mutedInk)

                            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                                ForEach(PaperBg.allCases, id: \.self) { option in
                                    let isSelected = bgColor == option
                                    Button {
                                        bgColor = option
                                        onPaperChanged()
                                    } label: {
                                        HStack(spacing: 6) {
                                            RoundedRectangle(cornerRadius: 4)
                                                .fill(option.swiftUIColor)
                                                .frame(width: 16, height: 16)
                                                .overlay(RoundedRectangle(cornerRadius: 4).stroke(palette.ink.opacity(0.45), lineWidth: 1))
                                            Text(option.label)
                                                .font(.system(.caption, design: .rounded).weight(isSelected ? .bold : .medium))
                                            Spacer()
                                        }
                                        .padding(8)
                                        .background(isSelected ? palette.cobaltSoft : palette.card)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 8)
                                                .stroke(isSelected ? palette.cobalt : palette.softBorder, lineWidth: 1.25)
                                        )
                                    }
                                    .foregroundStyle(isSelected ? palette.cobalt : palette.ink)
                                }
                            }

                            Text("Guide")
                                .font(.system(.caption, design: .rounded).weight(.bold))
                                .foregroundStyle(palette.mutedInk)

                            HStack(spacing: 6) {
                                ForEach(GuideType.allCases, id: \.self) { g in
                                    let isSelected = guide == g
                                    Button {
                                        guide = g
                                        onPaperChanged()
                                    } label: {
                                        Text(g.label)
                                            .font(.system(.caption, design: .rounded).weight(isSelected ? .bold : .medium))
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 7)
                                            .background(isSelected ? palette.cobaltSoft : palette.card)
                                            .foregroundStyle(isSelected ? palette.cobalt : palette.ink)
                                            .clipShape(RoundedRectangle(cornerRadius: 8))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 8)
                                                    .stroke(isSelected ? palette.cobalt : palette.softBorder, lineWidth: 1.25)
                                            )
                                    }
                                }
                            }
                        }
                        .padding(14)
                        .frame(width: 280)
                        .background(palette.paper)
                    }
                }

                if activeURL != nil {
                    if isPDF {
                        Button(action: onShareSVG) {
                            HStack(spacing: 5) {
                                Image(systemName: "square.and.arrow.up")
                                Text("Share PDF")
                                    .font(.system(.caption, design: .rounded).weight(.bold))
                            }
                            .padding(.horizontal, 12)
                            .frame(height: 40)
                        }
                        .foregroundStyle(palette.ink)
                        .soratchChrome(palette, cornerRadius: 12, fill: palette.paper, borderWidth: 1.5, shadowOffset: 2.5)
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
                                    .font(.system(.caption, design: .rounded).weight(.bold))
                            }
                            .padding(.horizontal, 12)
                            .frame(height: 40)
                        }
                        .foregroundStyle(palette.ink)
                        .soratchChrome(palette, cornerRadius: 12, fill: palette.paper, borderWidth: 1.5, shadowOffset: 2.5)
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
