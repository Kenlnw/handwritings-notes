import SwiftUI
import UIKit

struct FloatingToolbar: View {
    @Binding var tool: ToolType
    @Binding var colorHex: String
    @Binding var strokeSize: CGFloat
    var bgColor: PaperBg
    var allowImages: Bool = true
    var onPasteImage: () -> Void
    var onPickPhotoLibrary: () -> Void
    var onPickImageFile: () -> Void

    private let sizePresets: [(label: String, size: CGFloat)] = [
        ("S", 2.5),
        ("M", 4.5),
        ("L", 8.0),
        ("XL", 13.0)
    ]

    private var customColorBinding: Binding<Color> {
        Binding(
            get: { Color(hex: colorHex) },
            set: { newColor in
                colorHex = UIColor(newColor).hexString
            }
        )
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(ToolType.allCases) { item in
                    Button {
                        tool = item
                    } label: {
                        Image(systemName: item.systemImage)
                            .font(.system(size: 16, weight: .medium))
                            .frame(width: 38, height: 38)
                            .background(tool == item ? Color.accentColor : Color.clear)
                            .foregroundStyle(tool == item ? Color.white : Color.primary)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .accessibilityLabel(item.label)
                }

                if allowImages {
                    Menu {
                        Button(action: onPasteImage) {
                            Label("Paste from Clipboard", systemImage: "doc.on.clipboard")
                        }
                        Button(action: onPickPhotoLibrary) {
                            Label("Photo Library…", systemImage: "photo.on.rectangle")
                        }
                        Button(action: onPickImageFile) {
                            Label("Choose from Files…", systemImage: "folder")
                        }
                    } label: {
                        Image(systemName: "photo.badge.plus")
                            .font(.system(size: 16, weight: .medium))
                            .frame(width: 38, height: 38)
                            .foregroundStyle(Color.primary)
                    }
                    .accessibilityLabel("Insert Image")
                }

                Divider().frame(height: 24).padding(.horizontal, 2)

                ForEach(bgColor.paletteHexes, id: \.self) { hex in
                    let isSelected = colorHex.caseInsensitiveCompare(hex) == .orderedSame
                    Button {
                        colorHex = hex
                    } label: {
                        Circle()
                            .fill(Color(hex: hex))
                            .frame(width: 24, height: 24)
                            .overlay(
                                Circle()
                                    .stroke(isSelected ? Color.accentColor : Color.white.opacity(0.85), lineWidth: isSelected ? 3 : 1.5)
                            )
                            .scaleEffect(isSelected ? 1.12 : 1.0)
                    }
                }

                ColorPicker("", selection: customColorBinding, supportsOpacity: false)
                    .labelsHidden()
                    .frame(width: 28, height: 28)

                Divider().frame(height: 24).padding(.horizontal, 2)

                ForEach(sizePresets, id: \.label) { preset in
                    let isSelected = abs(strokeSize - preset.size) < 0.6
                    Button {
                        strokeSize = preset.size
                    } label: {
                        Text(preset.label)
                            .font(.caption.weight(.bold))
                            .frame(minWidth: 30, minHeight: 30)
                            .background(isSelected ? Color.accentColor.opacity(0.16) : Color.clear)
                            .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(Color.primary.opacity(0.10), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.14), radius: 14, y: 5)
        .frame(maxWidth: 810)
    }
}
