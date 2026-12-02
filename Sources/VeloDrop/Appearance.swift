import AppKit
import Observation
import SwiftUI

/// The color VeloDrop uses for selection, progress, and its main buttons.
enum AccentTheme: String, CaseIterable, Identifiable {
    case system, blue, indigo, purple, pink, red, orange, green, teal, graphite
    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .system: "Same as macOS"
        case .blue: "Blue"
        case .indigo: "Indigo"
        case .purple: "Purple"
        case .pink: "Pink"
        case .red: "Red"
        case .orange: "Orange"
        case .green: "Green"
        case .teal: "Teal"
        case .graphite: "Graphite"
        }
    }

    /// Tuned for light and dark windows. The macOS accent color has none.
    fileprivate var palette: (light: NSColor, dark: NSColor)? {
        func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> NSColor {
            NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
        }
        switch self {
        case .system: return nil
        case .blue: return (rgb(0.212, 0.463, 0.945), rgb(0.290, 0.560, 1.0))
        case .indigo: return (rgb(0.345, 0.337, 0.839), rgb(0.459, 0.451, 0.945))
        case .purple: return (rgb(0.557, 0.318, 0.808), rgb(0.690, 0.463, 0.925))
        case .pink: return (rgb(0.878, 0.282, 0.525), rgb(0.957, 0.420, 0.631))
        case .red: return (rgb(0.851, 0.255, 0.259), rgb(0.957, 0.384, 0.369))
        case .orange: return (rgb(0.910, 0.443, 0.090), rgb(1.0, 0.596, 0.220))
        case .green: return (rgb(0.165, 0.588, 0.322), rgb(0.263, 0.749, 0.427))
        case .teal: return (rgb(0.051, 0.545, 0.588), rgb(0.204, 0.690, 0.733))
        case .graphite: return (rgb(0.431, 0.451, 0.486), rgb(0.588, 0.608, 0.647))
        }
    }

    /// The swatch shown in Settings.
    var swatch: Color {
        guard let palette else { return Color(nsColor: .controlAccentColor) }
        return Color(nsColor: palette.light)
    }
}

/// Light, dark, or whatever macOS uses.
enum AppearanceMode: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .system: "Auto"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var appearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

/// The user's color choices. Views read colors through `VD`, so they redraw
/// on their own when the user picks another color.
@Observable
final class ThemeStore: @unchecked Sendable {
    static let shared = ThemeStore()

    var accent: AccentTheme {
        didSet { UserDefaults.standard.set(accent.rawValue, forKey: "accentTheme") }
    }
    /// Lower saturation and no gradients or glows, for long sessions.
    var soft: Bool {
        didSet { UserDefaults.standard.set(soft, forKey: "softColors") }
    }
    private(set) var appearance: AppearanceMode
    /// Changes when the macOS accent color changes, so views using it redraw.
    private var systemRevision = 0
    @ObservationIgnored private var observer: NSObjectProtocol?
    /// Colors for the current choice, so every view gets the same instance
    /// and SwiftUI does not see a "new" color on each update.
    @ObservationIgnored private var cache: Palette?

    private struct Palette {
        let key: String
        let accent: NSColor
        let bright: NSColor
        let accentColor: Color
        let brightColor: Color
    }

    private init() {
        let defaults = UserDefaults.standard
        accent = AccentTheme(rawValue: defaults.string(forKey: "accentTheme") ?? "") ?? .blue
        soft = defaults.bool(forKey: "softColors")
        appearance = AppearanceMode(rawValue: defaults.string(forKey: "appearanceMode") ?? "") ?? .system
        observer = NotificationCenter.default.addObserver(
            forName: NSColor.systemColorsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.systemRevision += 1
        }
    }

    @MainActor
    func setAppearance(_ mode: AppearanceMode) {
        appearance = mode
        UserDefaults.standard.set(mode.rawValue, forKey: "appearanceMode")
        applyAppearance()
    }

    @MainActor
    func applyAppearance() {
        NSApp.appearance = appearance.appearance
    }

    var accentNSColor: NSColor { colors().accent }
    var accentBrightNSColor: NSColor { colors().bright }
    var accentColor: Color { colors().accentColor }
    var accentBrightColor: Color { colors().brightColor }

    private func colors() -> Palette {
        // Reading all three registers the caller for changes to any of them.
        let key = "\(accent.rawValue)-\(soft)-\(systemRevision)"
        if let cache, cache.key == key { return cache }
        let base = color(lighter: false)
        let lighter = color(lighter: true)
        let palette = Palette(key: key, accent: base, bright: lighter,
                              accentColor: Color(nsColor: base), brightColor: Color(nsColor: lighter))
        cache = palette
        return palette
    }

    private func color(lighter: Bool) -> NSColor {
        let theme = accent
        let soft = soft
        return NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            var resolved = NSColor.controlAccentColor
            appearance.performAsCurrentDrawingAppearance {
                let base = theme.palette.map { dark ? $0.dark : $0.light } ?? NSColor.controlAccentColor
                resolved = base.usingColorSpace(.sRGB) ?? base
            }
            var color = resolved
            if soft {
                var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
                resolved.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
                color = NSColor(hue: hue, saturation: saturation * 0.58,
                                brightness: dark ? min(brightness, 0.84) : brightness * 0.9, alpha: alpha)
            }
            guard lighter else { return color }
            // Soft colors keep buttons flat; vivid ones get a light top edge.
            return color.blended(withFraction: soft ? 0.06 : (dark ? 0.2 : 0.26), of: .white) ?? color
        }
    }
}

/// Applies the chosen accent to native controls such as switches and pickers.
struct ThemedRoot: ViewModifier {
    func body(content: Content) -> some View {
        content.tint(VD.accent)
    }
}

extension View {
    func vdThemed() -> some View { modifier(ThemedRoot()) }
}

/// A button with no chrome whose whole frame takes clicks, not only the
/// visible pixels of its label, and that dims while pressed.
struct VDPlainButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.62 : 1)
    }
}

extension ButtonStyle where Self == VDPlainButtonStyle {
    static var vdPlain: VDPlainButtonStyle { VDPlainButtonStyle() }
}
