import SwiftUI
import UIKit

struct FloatingToolbar: View {
    @Environment(\.colorScheme) private var colorScheme
    @Binding var tool: ToolType
    @Binding var colorHex: String
    @Binding var strokeSize: CGFloat
    var bgColor: PaperBg
    var allowImages: Bool = true
    var onPasteImage: () -> Void
    var onPickPhotoLibrary: () -> Void
    var onPickImageFile: () -> Void

    private var palette: SoratchPalette {
        SoratchPalette(colorScheme)
    }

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
                    let isSelected = tool == item
                    Button {
                        tool = item
                    } label: {
                        SoratchIcon(kind: .from(tool: item), size: 28, isSelected: isSelected)
                            .frame(width: 42, height: 42)
                            .background {
                                if isSelected {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(palette.ink)
                                            .offset(x: 1.5, y: 1.5)
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(palette.accent)
                                    }
                                }
                            }
                            .overlay {
                                if isSelected {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .stroke(palette.ink, lineWidth: 1.5)
                                }
                            }
                    }
                    .buttonStyle(.plain)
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
                        SoratchIcon(kind: .imagePlus, size: 28)
                            .frame(width: 42, height: 42)
                    }
                    .accessibilityLabel("Insert Image")
                }

                Rectangle()
                    .fill(palette.softBorder)
                    .frame(width: 1.5, height: 22)
                    .padding(.horizontal, 2)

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
                                    .stroke(palette.ink, lineWidth: 1.5)
                            )
                            .overlay {
                                if isSelected {
                                    Circle()
                                        .stroke(palette.accent, lineWidth: 2.2)
                                        .padding(-3)
                                }
                            }
                            .scaleEffect(isSelected ? 1.12 : 1.0)
                    }
                    .buttonStyle(.plain)
                }

                ColorPicker("", selection: customColorBinding, supportsOpacity: false)
                    .labelsHidden()
                    .frame(width: 28, height: 28)

                Rectangle()
                    .fill(palette.softBorder)
                    .frame(width: 1.5, height: 22)
                    .padding(.horizontal, 2)

                ForEach(sizePresets, id: \.label) { preset in
                    let isSelected = abs(strokeSize - preset.size) < 0.6
                    Button {
                        strokeSize = preset.size
                    } label: {
                        Text(preset.label)
                            .font(.system(.caption, design: .rounded).weight(.bold))
                            .frame(minWidth: 30, minHeight: 30)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(isSelected ? palette.accentSoft : Color.clear)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .stroke(isSelected ? palette.accent : Color.clear, lineWidth: 1.5)
                            )
                            .foregroundStyle(isSelected ? palette.accent : palette.ink)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .soratchChrome(palette, cornerRadius: 18, fill: palette.paper, borderWidth: 1.75, shadowOffset: 3.5)
        .frame(maxWidth: 880)
    }
}
