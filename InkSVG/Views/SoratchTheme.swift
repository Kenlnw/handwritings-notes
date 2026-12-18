import SwiftUI

/// Color tokens and 2.5D cel-shaded chrome helpers matching the Soratch brand aesthetic.
struct SoratchPalette {
    let paper: Color
    let card: Color
    let desk: Color
    let ink: Color
    let mutedInk: Color
    let accent: Color
    let accentSoft: Color
    let softFill: Color
    let softBorder: Color
    let shadow: Color
    let pdfAccent: Color
    let pdfSoft: Color
    let highlighterWash: Color

    init(_ colorScheme: ColorScheme) {
        if colorScheme == .dark {
            paper = Color(hex: "#161B26")
            card = Color(hex: "#1E2534")
            desk = Color(hex: "#0F141E")
            ink = Color(hex: "#F1F5F9")
            mutedInk = Color(hex: "#94A3B8")
            accent = Color(hex: "#5FA88F")
            accentSoft = Color(hex: "#1B3B31")
            softFill = Color(hex: "#263044")
            softBorder = Color(hex: "#334155")
            shadow = Color(hex: "#04070E")
            pdfAccent = Color(hex: "#F87171")
            pdfSoft = Color(hex: "#451A1A")
            highlighterWash = Color(hex: "#8FD1BC")
        } else {
            paper = Color(hex: "#FAFAF7")
            card = Color(hex: "#FFFFFF")
            desk = Color(hex: "#F2EFE6")
            ink = Color(hex: "#0F172A")
            mutedInk = Color(hex: "#475569")
            accent = Color(hex: "#3E7C67")
            accentSoft = Color(hex: "#E2F1EB")
            softFill = Color(hex: "#EFECE3")
            softBorder = Color(hex: "#D8D4C8")
            shadow = Color(hex: "#0F172A")
            pdfAccent = Color(hex: "#DC2626")
            pdfSoft = Color(hex: "#FEE2E2")
            highlighterWash = Color(hex: "#9CD0BD")
        }
    }
}

/// Applies an opaque fill, crisp border, and hard-edge 2.5D offset shadow without bleeding onto child text/icons.
struct SoratchChromeModifier: ViewModifier {
    let palette: SoratchPalette
    let cornerRadius: CGFloat
    let fill: Color?
    let borderColor: Color?
    let borderWidth: CGFloat
    let shadowColor: Color?
    let shadowOffset: CGFloat

    func body(content: Content) -> some View {
        let resolvedFill = fill ?? palette.paper
        let resolvedBorder = borderColor ?? palette.ink
        let resolvedShadow = shadowColor ?? palette.shadow

        content
            .background {
                ZStack {
                    if shadowOffset > 0 {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(resolvedShadow)
                            .offset(x: shadowOffset, y: shadowOffset)
                    }
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(resolvedFill)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(resolvedBorder, lineWidth: borderWidth)
            }
    }
}

extension View {
    func soratchChrome(
        _ palette: SoratchPalette,
        cornerRadius: CGFloat = 12,
        fill: Color? = nil,
        borderColor: Color? = nil,
        borderWidth: CGFloat = 1.5,
        shadowColor: Color? = nil,
        shadowOffset: CGFloat = 2.5
    ) -> some View {
        modifier(
            SoratchChromeModifier(
                palette: palette,
                cornerRadius: cornerRadius,
                fill: fill,
                borderColor: borderColor,
                borderWidth: borderWidth,
                shadowColor: shadowColor,
                shadowOffset: shadowOffset
            )
        )
    }
}

/// Tactile cel-shaded button style that depresses into its hard shadow when tapped.
struct SoratchTactileButtonStyle: ButtonStyle {
    let palette: SoratchPalette
    var fill: Color? = nil
    var foreground: Color? = nil
    var borderColor: Color? = nil
    var shadowColor: Color? = nil
    var cornerRadius: CGFloat = 10
    var borderWidth: CGFloat = 1.5
    var shadowOffset: CGFloat = 2.0
    var horizontalPadding: CGFloat = 10
    var verticalPadding: CGFloat = 7

    func makeBody(configuration: Configuration) -> some View {
        let resolvedFill = fill ?? palette.card
        let resolvedForeground = foreground ?? palette.ink
        let resolvedBorder = borderColor ?? palette.ink
        let resolvedShadow = shadowColor ?? palette.shadow
        let pressShift = configuration.isPressed ? max(0, shadowOffset - 0.5) : 0

        configuration.label
            .foregroundStyle(resolvedForeground)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .background {
                ZStack {
                    if shadowOffset > 0 {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(resolvedShadow)
                            .offset(x: shadowOffset, y: shadowOffset)
                    }
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(resolvedFill)
                        .offset(x: pressShift, y: pressShift)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(resolvedBorder, lineWidth: borderWidth)
                    .offset(x: pressShift, y: pressShift)
            }
            .offset(x: pressShift, y: pressShift)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}
