import SwiftUI

struct SelectionBarView: View {
    var palette: [String]
    var onRecolor: (String) -> Void
    var onDuplicate: () -> Void
    var onDelete: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(palette, id: \.self) { hex in
                Button {
                    onRecolor(hex)
                } label: {
                    Circle()
                        .fill(Color(hex: hex))
                        .frame(width: 18, height: 18)
                        .overlay(Circle().stroke(Color.primary.opacity(0.22), lineWidth: 1))
                }
            }

            Divider().frame(height: 18)

            Button("Duplicate", action: onDuplicate)
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)

            Button("Delete", role: .destructive, action: onDelete)
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .shadow(color: Color.black.opacity(0.14), radius: 10, y: 4)
    }
}
