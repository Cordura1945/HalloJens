import SwiftUI

/// Papier und Tinte, wie im App-Symbol. Farbe gibt es nur dort, wo sie etwas bedeutet:
/// Grün ruft an, Rot legt auf.
enum Theme {
    static let paper = dynamic(light: (0.976, 0.976, 0.965), dark: (0.063, 0.067, 0.063))
    static let card = dynamic(light: (1, 1, 1), dark: (0.118, 0.125, 0.118))
    static let ink = dynamic(light: (0.102, 0.110, 0.102), dark: (0.953, 0.953, 0.937))
    static let softInk = dynamic(light: (0.345, 0.361, 0.345), dark: (0.690, 0.702, 0.682))
    static let line = dynamic(light: (0.875, 0.878, 0.859), dark: (0.212, 0.224, 0.212))
    static let call = dynamic(light: (0.063, 0.478, 0.255), dark: (0.098, 0.529, 0.294))
    static let hangUp = dynamic(light: (0.769, 0.145, 0.106), dark: (0.835, 0.204, 0.161))

    private static func dynamic(light: (Double, Double, Double), dark: (Double, Double, Double)) -> Color {
        Color(uiColor: UIColor { traits in
            let c = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        })
    }
}

extension Font {
    static func hj(_ style: Font.TextStyle, _ weight: Font.Weight = .regular) -> Font {
        .system(style, design: .rounded, weight: weight)
    }
}

/// Gefüllter Hauptknopf über die ganze Breite.
struct PrimaryButton: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.hj(.title3, .semibold))
            .multilineTextAlignment(.center)
            .foregroundStyle(Theme.paper)
            .frame(maxWidth: .infinity, minHeight: 60)
            .padding(.horizontal, 16)
            .background(Theme.ink, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.35)
    }
}

struct SecondaryButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.hj(.title3, .medium))
            .multilineTextAlignment(.center)
            .foregroundStyle(Theme.ink)
            .frame(maxWidth: .infinity, minHeight: 60)
            .padding(.horizontal, 16)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Theme.line, lineWidth: 1))
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.spring(duration: 0.25), value: configuration.isPressed)
    }
}

/// Inhalt steht mittig, solange er passt, und wird sonst scrollbar (sehr große Schrift, kleine iPhones).
struct FittingScroll<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                content
                    .frame(maxWidth: 560)
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}
