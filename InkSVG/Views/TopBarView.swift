import SwiftUI

struct TopBarView: View {
    var noteDisplayPath: String
    var activeURL: URL?
    @Binding var pencilOnly: Bool
    @Binding var bgColor: PaperBg
    @Binding var guide: GuideType
    var onToggleSidebar: () -> Void
    var onRenameNote: (String) -> Void
    var onPaperChanged: () -> Void

    @State private var showPaperPopover = false
    @State private var showRenameAlert = false
    @State private var renameDraft = ""

    var body: some View {
        HStack {
            // Left: Sidebar toggle + Note title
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
                        Image(systemName: "doc.richtext")
                            .font(.caption)
                            .foregroundStyle(.secondary)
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
            }

            Spacer()

            // Right: Pencil-only toggle, Paper & Guide, Share .svg
            HStack(spacing: 8) {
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
                    .frame(width: 260)
                }

                if let activeURL {
                    ShareLink(item: activeURL) {
                        HStack(spacing: 5) {
                            Image(systemName: "square.and.arrow.up")
                            Text("Share .svg")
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
        .alert("Rename Note", isPresented: $showRenameAlert) {
            TextField("Note name", text: $renameDraft)
            Button("Save") {
                onRenameNote(renameDraft)
            }
            Button("Cancel", role: .cancel) {}
        }
    }
}
