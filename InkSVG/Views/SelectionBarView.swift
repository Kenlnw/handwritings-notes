import SwiftUI

struct SelectionBarView: View {
    @Environment(\.colorScheme) private var colorScheme
    var palette: [String]
    var onRecolor: (String) -> Void
    var onDuplicate: () -> Void
    var onDelete: () -> Void

    private var theme: SoratchPalette {
        SoratchPalette(colorScheme)
    }

    var body: some View {
        HStack(spacing: 8) {
            ForEach(palette, id: \.self) { hex in
                Button {
                    onRecolor(hex)
                } label: {
                    Circle()
                        .fill(Color(hex: hex))
                        .frame(width: 19, height: 19)
                        .overlay(Circle().stroke(theme.ink, lineWidth: 1.5))
                }
                .buttonStyle(.plain)
            }

            Rectangle()
                .fill(theme.softBorder)
                .frame(width: 1.25, height: 18)

            Button("Duplicate", action: onDuplicate)
                .font(.system(.caption, design: .rounded).weight(.bold))
                .buttonStyle(SoratchTactileButtonStyle(palette: theme, cornerRadius: 8, shadowOffset: 1.5, horizontalPadding: 9, verticalPadding: 5))

            Button("Delete", action: onDelete)
                .font(.system(.caption, design: .rounded).weight(.bold))
                .buttonStyle(
                    SoratchTactileButtonStyle(
                        palette: theme,
                        fill: theme.pdfSoft,
                        foreground: theme.pdfAccent,
                        borderColor: theme.pdfAccent,
                        shadowColor: theme.pdfAccent,
                        cornerRadius: 8,
                        shadowOffset: 1.5,
                        horizontalPadding: 9,
                        verticalPadding: 5
                    )
                )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .soratchChrome(theme, cornerRadius: 14, fill: theme.paper, borderWidth: 1.5, shadowOffset: 2.5)
    }
}
