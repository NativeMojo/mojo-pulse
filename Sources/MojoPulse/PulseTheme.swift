import AppKit

/// Light, dark, or the same as the Mac. It covers the menu, the window and
/// what is pinned to the screen. The icon in the menu bar follows the menu bar.
enum PulseTheme: String, CaseIterable, Sendable {
    case system, light, dark

    var name: String { switch self { case .system: "System"; case .light: "Light"; case .dark: "Dark" } }

    /// nil lets macOS decide.
    var appearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}
