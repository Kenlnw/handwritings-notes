import SwiftUI
import UIKit

struct ShareableFile: Identifiable {
    let id = UUID()
    let url: URL
}

struct ActivityShareSheet: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

struct PageManagerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    var document: NoteDocument
    var elementsVersion: Int
    var currentPageIndex: Int
    var isReadMode: Bool
    var pdfURL: URL? = nil
    var onSelectPage: (Int) -> Void
    var onAddPage: () -> Void
    var onInsertBefore: (Int) -> Void
    var onInsertAfter: (Int) -> Void
    var onDuplicatePage: (Int) -> Void
    var onMovePage: (Int, Int) -> Void
    var onDeletePage: (Int) -> Void

    @State private var thumbnails: [Int: UIImage] = [:]

    private var palette: SoratchPalette {
        SoratchPalette(colorScheme)
    }

    private let columns = [
        GridItem(.adaptive(minimum: 150, maximum: 200), spacing: 16)
    ]

    private var pageCount: Int {
        max(1, document.pageLayout.pageCount)
    }

    private func cardAspectRatio(for idx: Int) -> CGFloat {
        let r = document.pageLayout.pageRect(for: idx)
        return max(1, r.width) / max(1, r.height)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 18) {
                    ForEach(0..<pageCount, id: \.self) { idx in
                        pageCard(index: idx)
                    }
                }
                .padding(18)
            }
            .background(palette.desk)
            .navigationTitle("Pages (\(pageCount))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !isReadMode {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            onAddPage()
                        } label: {
                            Label("Add Page", systemImage: "plus")
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .task(id: renderKey) {
                await regenerateThumbnails()
            }
        }
        .tint(palette.accent)
        .presentationDetents([.medium, .large])
    }

    private var renderKey: String {
        "\(elementsVersion)-\(pageCount)-\(document.bgColor.rawValue)-\(document.guide.rawValue)-\(Int(document.pageLayout.pageWidth))x\(Int(document.pageLayout.pageHeight))"
    }

    private func pageCard(index idx: Int) -> some View {
        let isCurrent = idx == currentPageIndex
        return VStack(spacing: 8) {
            Button {
                onSelectPage(idx)
                dismiss()
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(document.bgColor.swiftUIColor)

                    if let thumb = thumbnails[idx] {
                        Image(uiImage: thumb)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    } else {
                        ProgressView()
                            .tint(.secondary)
                    }
                }
                .aspectRatio(cardAspectRatio(for: idx), contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .soratchChrome(
                    palette,
                    cornerRadius: 8,
                    fill: document.bgColor.swiftUIColor,
                    borderColor: isCurrent ? palette.accent : palette.ink,
                    borderWidth: isCurrent ? 2.2 : 1.5,
                    shadowColor: isCurrent ? palette.accent : palette.shadow,
                    shadowOffset: 3.0
                )
            }
            .buttonStyle(.plain)

            HStack(spacing: 6) {
                Text("Page \(idx + 1)")
                    .font(.system(.caption, design: .rounded).weight(isCurrent ? .bold : .semibold))
                    .foregroundStyle(isCurrent ? palette.accent : palette.ink)

                Spacer()

                if !isReadMode {
                    Menu {
                        Button {
                            onInsertBefore(idx)
                        } label: {
                            Label("Insert Blank Before", systemImage: "plus.rectangle.on.rectangle")
                        }
                        Button {
                            onInsertAfter(idx)
                        } label: {
                            Label("Insert Blank After", systemImage: "plus.rectangle")
                        }
                        Button {
                            onDuplicatePage(idx)
                        } label: {
                            Label("Duplicate Page", systemImage: "plus.square.on.square")
                        }

                        if pageCount > 1 {
                            Divider()
                            if idx > 0 {
                                Button {
                                    onMovePage(idx, idx - 1)
                                } label: {
                                    Label("Move Earlier", systemImage: "arrow.left")
                                }
                            }
                            if idx + 1 < pageCount {
                                Button {
                                    onMovePage(idx, idx + 1)
                                } label: {
                                    Label("Move Later", systemImage: "arrow.right")
                                }
                            }
                            Divider()
                            Button(role: .destructive) {
                                onDeletePage(idx)
                            } label: {
                                Label("Delete Page", systemImage: "trash")
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(width: 28, height: 24)
                    }
                }
            }
            .padding(.horizontal, 2)
        }
    }

    @MainActor
    private func regenerateThumbnails() async {
        let docSnapshot = document
        let count = max(1, docSnapshot.pageLayout.pageCount)
        let startIdx = min(max(0, currentPageIndex), count - 1)
        thumbnails = thumbnails.filter { $0.key < count }

        var order: [Int] = [startIdx]
        order.reserveCapacity(count)
        for delta in 1..<count {
            let right = startIdx + delta
            if right < count { order.append(right) }
            let left = startIdx - delta
            if left >= 0 { order.append(left) }
        }

        let pdfProvider = pdfURL.map { PDFPageBackgroundProvider(url: $0) }
        let buckets = await Task.detached(priority: .userInitiated) {
            PDFExporter.bucketElementsByPage(in: docSnapshot)
        }.value
        if Task.isCancelled { return }

        for idx in order {
            if Task.isCancelled { break }
            let pageElements = idx < buckets.count ? buckets[idx] : []
            let thumb = await Task.detached(priority: .userInitiated) {
                PDFExporter.renderPageThumbnail(
                    doc: docSnapshot,
                    pageIndex: idx,
                    targetWidth: 220,
                    prebucketedElements: pageElements,
                    pdfProvider: pdfProvider
                )
            }.value
            if Task.isCancelled { break }
            thumbnails[idx] = thumb
        }
    }
}
