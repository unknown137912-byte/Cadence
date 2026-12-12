import AppKit
import SwiftUI

enum CadenceTheme {
    static let cornerRadius: CGFloat = 18
    static let compactCornerRadius: CGFloat = 12
    static let contentMaxWidth: CGFloat = 1_480
}

extension Color {
    static let cadenceCanvas = adaptive(dark: NSColor(red: 0.055, green: 0.06, blue: 0.085, alpha: 1), light: NSColor(red: 0.965, green: 0.97, blue: 0.985, alpha: 1))
    static let cadenceSurface = adaptive(dark: NSColor(red: 0.095, green: 0.105, blue: 0.145, alpha: 1), light: .white)
    static let cadenceSurfaceRaised = adaptive(dark: NSColor(red: 0.14, green: 0.15, blue: 0.20, alpha: 1), light: NSColor(red: 0.92, green: 0.93, blue: 0.96, alpha: 1))
    static let cadenceInk = adaptive(dark: NSColor.white.withAlphaComponent(0.94), light: NSColor(red: 0.10, green: 0.11, blue: 0.15, alpha: 1))
    static let cadenceMutedInk = adaptive(dark: NSColor.white.withAlphaComponent(0.60), light: NSColor(red: 0.36, green: 0.38, blue: 0.44, alpha: 1))
    static let cadenceAccent = Color(red: 0.36, green: 0.43, blue: 0.95)
    static let cadenceAccentWarm = Color(red: 0.84, green: 0.25, blue: 0.22)

    private static func adaptive(dark: NSColor, light: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        })
    }
}

extension ArtworkTone {
    var colors: [Color] {
        switch self {
        case .ember: [.orange, .red.opacity(0.85), .pink.opacity(0.72)]
        case .violet: [.purple, .indigo, .blue.opacity(0.70)]
        case .ocean: [.cyan, .blue.opacity(0.92), .indigo.opacity(0.72)]
        case .moss: [.green, .teal.opacity(0.90), .mint.opacity(0.60)]
        case .rose: [.pink, .red.opacity(0.80), .purple.opacity(0.62)]
        case .gold: [.yellow, .orange.opacity(0.88), .red.opacity(0.60)]
        case .midnight: [.indigo, .black.opacity(0.88), .purple.opacity(0.60)]
        case .cloud: [.gray.opacity(0.96), .blue.opacity(0.62), .mint.opacity(0.52)]
        }
    }
}

struct SurfaceCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(16)
            .background(Color.cadenceSurface.opacity(0.90), in: RoundedRectangle(cornerRadius: CadenceTheme.cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: CadenceTheme.cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            }
    }
}

struct PrimaryActionButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color.cadenceAccent.opacity(configuration.isPressed ? 0.72 : 1), in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.16), value: configuration.isPressed)
    }
}

struct CircularControlStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(prominent ? Color.cadenceCanvas : Color.cadenceInk)
            .frame(width: prominent ? 44 : 36, height: prominent ? 44 : 36)
            .background(prominent ? Color.cadenceInk : Color.cadenceSurfaceRaised.opacity(configuration.isPressed ? 0.86 : 0.64), in: Circle())
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}
