import AppKit
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import SwiftUI

// MARK: - Design tokens

/// Cadence design tokens: 8pt spacing grid, SF Pro type scale, continuous
/// corners, soft shadows. Views should prefer these over ad-hoc values.
enum CadenceTheme {
    static let cornerRadius: CGFloat = 18
    static let compactCornerRadius: CGFloat = 12
    static let largeCornerRadius: CGFloat = 28
    static let contentMaxWidth: CGFloat = 1_480
    static let sidebarWidth: CGFloat = 220

    /// 8pt grid helper: `CadenceTheme.space(2)` == 16pt.
    static func space(_ units: Int) -> CGFloat { CGFloat(units) * 8 }

    // Type scale (SF Pro via system fonts).
    static let pageTitle = Font.system(size: 32, weight: .semibold)
    static let sectionTitle = Font.system(size: 22, weight: .semibold)
    static let cardTitle = Font.system(size: 15, weight: .medium)
    static let bodyText = Font.system(size: 14, weight: .regular)
    static let captionText = Font.system(size: 12, weight: .regular)

}

// MARK: - Palette color (testable, Sendable)

/// A single sRGB color in 0...1 components. Kept as plain doubles so the
/// contrast math is unit-testable without AppKit image loading.
struct PaletteColor: Hashable, Sendable, Codable {
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double

    init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = min(max(red, 0), 1)
        self.green = min(max(green, 0), 1)
        self.blue = min(max(blue, 0), 1)
        self.alpha = min(max(alpha, 0), 1)
    }

    static let black = PaletteColor(red: 0, green: 0, blue: 0)
    static let white = PaletteColor(red: 1, green: 1, blue: 1)

    /// WCAG relative luminance (0...1).
    var luminance: Double {
        func linearized(_ c: Double) -> Double {
            c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linearized(red) + 0.7152 * linearized(green) + 0.0722 * linearized(blue)
    }

    var isDark: Bool { luminance < 0.5 }

    /// Saturation in HSL terms, 0...1.
    var saturation: Double {
        let maxC = max(red, green, blue)
        let minC = min(red, green, blue)
        guard maxC > 0 else { return 0 }
        return (maxC - minC) / maxC
    }

    /// Contrast-safe ink to place on top of this color (black or white,
    /// whichever has the higher WCAG contrast ratio).
    var bestInk: PaletteColor {
        PaletteColor.contrastRatio(self, .black) >= PaletteColor.contrastRatio(self, .white) ? .black : .white
    }

    /// Muted ink: best ink blended toward this color for secondary text.
    func mutedInk(over background: PaletteColor) -> PaletteColor {
        let ink = background.bestInk
        return PaletteColor(
            red: ink.red * 0.72 + background.red * 0.28,
            green: ink.green * 0.72 + background.green * 0.28,
            blue: ink.blue * 0.72 + background.blue * 0.28
        )
    }

    static func contrastRatio(_ a: PaletteColor, _ b: PaletteColor) -> Double {
        let l1 = max(a.luminance, b.luminance)
        let l2 = min(a.luminance, b.luminance)
        return (l1 + 0.05) / (l2 + 0.05)
    }

    func blended(with other: PaletteColor, amount: Double) -> PaletteColor {
        let t = min(max(amount, 0), 1)
        return PaletteColor(
            red: red + (other.red - red) * t,
            green: green + (other.green - green) * t,
            blue: blue + (other.blue - blue) * t,
            alpha: alpha + (other.alpha - alpha) * t
        )
    }
}

extension Color {
    init(palette color: PaletteColor) {
        self.init(red: color.red, green: color.green, blue: color.blue, opacity: color.alpha)
    }
}

// MARK: - Album palette

/// Dominant / vibrant / muted colors extracted from artwork. Drives the
/// app accent, washes, hero, and Now Playing gradient.
struct AlbumPalette: Hashable, Sendable, Codable {
    var dominant: PaletteColor
    var vibrant: PaletteColor
    var muted: PaletteColor

    init(dominant: PaletteColor, vibrant: PaletteColor, muted: PaletteColor) {
        self.dominant = dominant
        self.vibrant = vibrant
        self.muted = muted
    }

    /// Accent used for selection, buttons, and active states. Vibrant is
    /// preferred when saturated enough, otherwise dominant.
    var accent: PaletteColor { vibrant.saturation >= 0.25 ? vibrant : dominant }

    var inkOnAccent: PaletteColor { accent.bestInk }
    var inkOnDominant: PaletteColor { dominant.bestInk }
    var mutedInkOnDominant: PaletteColor { dominant.mutedInk(over: dominant) }

    static let fallback = AlbumPalette(
        // A restrained neutral fallback rather than a fixed purple/blue wash.
        dominant: PaletteColor(red: 0.42, green: 0.39, blue: 0.34),
        vibrant: PaletteColor(red: 0.72, green: 0.48, blue: 0.27),
        muted: PaletteColor(red: 0.55, green: 0.52, blue: 0.47)
    )

    /// Fallback palette derived from the existing artwork tone so items
    /// without downloadable artwork still get a coherent wash.
    static func fallback(for tone: ArtworkTone) -> AlbumPalette {
        let colors = tone.colors
        guard colors.count >= 3 else { return .fallback }
        func rgb(_ color: Color) -> PaletteColor {
            // ArtworkTone colors are fixed system colors; resolve via NSColor.
            let ns = NSColor(color)
            let rgb = ns.usingColorSpace(.sRGB) ?? ns
            return PaletteColor(red: Double(rgb.redComponent), green: Double(rgb.greenComponent), blue: Double(rgb.blueComponent))
        }
        return AlbumPalette(dominant: rgb(colors[0]), vibrant: rgb(colors[1]), muted: rgb(colors[2]))
    }
}

// MARK: - Palette extraction (off main thread, cached)

/// Extracts a palette from artwork data using a downscaled histogram.
/// Runs on a background queue; results are cached by item identity.
enum PaletteExtractor {
    private static let cache = PaletteCache()

    static func palette(for item: MediaItem) async -> AlbumPalette {
        let key = item.artworkURL?.absoluteString ?? item.stableID
        if let cached = await cache.get(key) { return cached }
        var palette = AlbumPalette.fallback(for: item.artworkTone)
        if let url = item.artworkURL {
            do {
                let (data, response) = try await URLSession.shared.data(from: url)
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                    await cache.set(palette, for: key)
                    return palette
                }
                let extracted = await Task.detached(priority: .utility) {
                    PaletteExtractor.extract(from: data)
                }.value
                guard let extracted else {
                    await cache.set(palette, for: key)
                    return palette
                }
                palette = extracted
            } catch {
                // Fall through to tone fallback; never surface as an error.
            }
        }
        await cache.set(palette, for: key)
        return palette
    }

    /// Pure extraction from image data. The image is rendered into a 32×32
    /// RGBA buffer with Core Image/Core Graphics, then sampled into a small
    /// quantized histogram. Callers run this work off the main actor.
    static func extract(from data: Data) -> AlbumPalette? {
        // Prefer ImageIO decoding: CIImage(data:) can fail on images without an
        // embedded colour profile (colorspace -1 on newer macOS), whereas
        // CGImageSource always yields a drawable CGImage.
        let cgImage: CGImage
        if let source = CGImageSourceCreateWithData(data as CFData, nil),
           let decoded = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            cgImage = decoded
        } else if let image = CIImage(data: data), !image.extent.isEmpty,
                  let rendered = CIContext(options: [.cacheIntermediates: false]).createCGImage(image, from: image.extent) {
            cgImage = rendered
        } else {
            return nil
        }

        let target = 32
        var pixels = [UInt8](repeating: 0, count: target * target * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        pixels.withUnsafeMutableBytes { storage in
            guard let baseAddress = storage.baseAddress,
                  let bitmap = CGContext(
                    data: baseAddress,
                    width: target,
                    height: target,
                    bitsPerComponent: 8,
                    bytesPerRow: target * 4,
                    space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
                  ) else { return }
            bitmap.interpolationQuality = .low
            bitmap.draw(cgImage, in: CGRect(x: 0, y: 0, width: target, height: target))
        }

        // Histogram over quantized buckets.
        var buckets: [Int: (count: Int, r: Double, g: Double, b: Double)] = [:]
        var sumR = 0.0, sumG = 0.0, sumB = 0.0, count = 0
        var vibrantBest: (saturation: Double, color: PaletteColor)?
        for pixel in 0..<(target * target) {
            let offset = pixel * 4
            let r = Double(pixels[offset]) / 255.0
            let g = Double(pixels[offset + 1]) / 255.0
            let b = Double(pixels[offset + 2]) / 255.0
            let a = Double(pixels[offset + 3]) / 255.0
            guard a > 0.5 else { continue }
            sumR += r; sumG += g; sumB += b; count += 1
            let key = (Int(r * 7) << 6) | (Int(g * 7) << 3) | Int(b * 7)
            var bucket = buckets[key] ?? (0, 0, 0, 0)
            bucket.count += 1; bucket.r += r; bucket.g += g; bucket.b += b
            buckets[key] = bucket
            let color = PaletteColor(red: r, green: g, blue: b)
            if vibrantBest == nil || color.saturation > vibrantBest!.saturation {
                vibrantBest = (color.saturation, color)
            }
        }
        guard count > 0, let dominantBucket = buckets.values.max(by: { $0.count < $1.count }) else { return nil }
        let dominant = PaletteColor(
            red: dominantBucket.r / Double(dominantBucket.count),
            green: dominantBucket.g / Double(dominantBucket.count),
            blue: dominantBucket.b / Double(dominantBucket.count)
        )
        let muted = PaletteColor(red: sumR / Double(count), green: sumG / Double(count), blue: sumB / Double(count))
        let vibrant = vibrantBest?.color ?? dominant
        return AlbumPalette(dominant: dominant, vibrant: vibrant, muted: muted)
    }
}

private actor PaletteCache {
    private var store: [String: AlbumPalette] = [:]
    func get(_ key: String) -> AlbumPalette? { store[key] }
    func set(_ palette: AlbumPalette, for key: String) { store[key] = palette }
}

// MARK: - Environment

private struct CadencePaletteKey: EnvironmentKey {
    static let defaultValue = AlbumPalette.fallback
}

extension EnvironmentValues {
    var cadencePalette: AlbumPalette {
        get { self[CadencePaletteKey.self] }
        set { self[CadencePaletteKey.self] = newValue }
    }
}

// MARK: - Colors (kept for compatibility; palette drives accents)

extension Color {
    static let cadenceCanvas = adaptive(dark: NSColor(red: 0.055, green: 0.06, blue: 0.085, alpha: 1), light: NSColor(red: 0.965, green: 0.97, blue: 0.985, alpha: 1))
    static let cadenceSurface = adaptive(dark: NSColor(red: 0.095, green: 0.105, blue: 0.145, alpha: 1), light: .white)
    static let cadenceSurfaceRaised = adaptive(dark: NSColor(red: 0.14, green: 0.15, blue: 0.20, alpha: 1), light: NSColor(red: 0.92, green: 0.93, blue: 0.96, alpha: 1))
    static let cadenceInk = adaptive(dark: NSColor.white.withAlphaComponent(0.94), light: NSColor(red: 0.10, green: 0.11, blue: 0.15, alpha: 1))
    static let cadenceMutedInk = adaptive(dark: NSColor.white.withAlphaComponent(0.60), light: NSColor(red: 0.36, green: 0.38, blue: 0.44, alpha: 1))
    // Warm neutral compatibility colors for legacy views; the root shell
    // injects the live AlbumPalette as the actual accent.
    static let cadenceAccent = Color(red: 0.82, green: 0.48, blue: 0.23)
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

// MARK: - Shared surfaces & buttons

struct SurfaceCard<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        content
            .padding(16)
            .background(
                reduceTransparency ? Color.cadenceSurface : Color.cadenceSurface.opacity(0.90),
                in: RoundedRectangle(cornerRadius: CadenceTheme.cornerRadius, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: CadenceTheme.cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.10), radius: 14, y: 6)
    }
}

struct PrimaryActionButtonStyle: ButtonStyle {
    @Environment(\.cadencePalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color(palette: palette.inkOnAccent))
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color(palette: palette.accent).opacity(configuration.isPressed ? 0.72 : 1), in: Capsule())
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(reduceMotion ? .none : .easeOut(duration: 0.16), value: configuration.isPressed)
    }
}

struct CircularControlStyle: ButtonStyle {
    var prominent = false
    @Environment(\.cadencePalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(prominent ? Color(palette: palette.inkOnAccent) : Color.cadenceInk)
            .frame(width: prominent ? 44 : 36, height: prominent ? 44 : 36)
            .background(
                prominent ? Color(palette: palette.accent) : Color.cadenceSurfaceRaised.opacity(configuration.isPressed ? 0.86 : 0.64),
                in: Circle()
            )
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.93 : 1)
            .animation(reduceMotion ? .none : .easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

// MARK: - Motion helpers

enum CadenceMotion {
    /// Spring used for palette crossfades (~0.6s). Honors Reduce Motion by
    /// collapsing to a short fade.
    static func paletteAnimation(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.6, dampingFraction: 0.85)
    }

    static func hoverAnimation(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeOut(duration: 0.1) : .spring(response: 0.35, dampingFraction: 0.8)
    }
}
