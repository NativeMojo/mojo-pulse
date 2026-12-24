import SwiftUI

/// The 3D artwork beside a page's title. It shows how things are: calm, amber
/// when something needs a look, red when it is serious, gray with nothing to show.
/// The pictures come from tools/halo-art.
struct HaloArt: Equatable {
    enum Tone: String, CaseIterable { case calm, watch, serious, off }
    enum Piece: Equatable { case battery(cells: Int), ai, thermal }
    var piece: Piece, tone: Tone

    /// Drawn 1.5 times as wide as tall, with room around it for the glow. `room` is what it takes up in the header.
    var width: CGFloat { switch piece { case .battery: 147; case .ai: 140; case .thermal: 109 } }
    var room: CGFloat { switch piece { case .battery: 103; case .ai: 96; case .thermal: 85 } }

    func picture(dark: Bool) -> String {
        let look = dark ? "dark" : "light"
        return switch piece {
        case .battery(let cells): tone == .off ? "battery-off-\(look)" : "battery-\(tone.rawValue)-\(tone == .serious ? 1 : min(max(cells, 1), 8))-\(look)"
        case .ai: "ai-\(tone.rawValue)-\(look)"
        case .thermal: "thermal-\(tone.rawValue)-\(look)"
        }
    }

    // MARK: What each page shows

    static func battery(_ b: BatterySnapshot?) -> HaloArt {
        guard let b else { return HaloArt(piece: .battery(cells: 0), tone: .off) }
        let falling = b.fall != nil || !b.isPluggedIn
        let tone: Tone = falling && b.percent <= 10 ? .serious : b.fall != nil || b.needsService || (falling && b.percent <= 20) ? .watch : .calm
        return HaloArt(piece: .battery(cells: Int((Double(b.percent) / 100 * 8).rounded())), tone: tone)
    }

    /// Follows the words beside it: "Hot" is amber, slowed down is red.
    static func thermal(_ celsius: Double?, _ state: ThermalState) -> HaloArt {
        HaloArt(piece: .thermal, tone: state.isConcerning ? .serious : celsius.map { $0 >= ThermalText.hot ? .watch : .calm } ?? .off)
    }

    /// Gray until Pulse can say something: no reading yet, no connections to judge, or no AI running.
    static func ai(running: Bool, blind: Bool, review: Int, harmful: Bool) -> HaloArt {
        HaloArt(piece: .ai, tone: harmful ? .serious : review > 0 ? .watch : blind || !running ? .off : .calm)
    }
}

struct HaloArtView: View {
    let art: HaloArt; var small = false
    @Environment(\.colorScheme) private var look
    @MainActor private static var loaded: [String: NSImage] = [:]

    var body: some View {
        let scale = small ? 0.78 : 1, name = art.picture(dark: look == .dark)
        ZStack {
            if let i = Self.load(name) {
                Image(nsImage: i).resizable().interpolation(.high).frame(width: art.width * scale, height: art.width * scale / 1.5).id(name).transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.4), value: name)
        .offset(y: 3).frame(width: art.room * scale, height: 46).allowsHitTesting(false).accessibilityHidden(true)
    }

    @MainActor static func load(_ name: String) -> NSImage? {
        if let i = loaded[name] { return i }
        let i = Halo.picture(name, in: "Art"); loaded[name] = i; return i
    }
}
