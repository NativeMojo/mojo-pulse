import AppKit

/// The color of the dot while nothing needs the user.
enum CalmDot: String, CaseIterable, Sendable {
    case green, system
    var name: String { self == .green ? "Green" : "System" }
}

/// Pulse in the menu bar. The color is about alerts, and only the ring is about
/// the VPN: it shows while web traffic goes through one.
struct MenuDot: Equatable {
    enum Look: Equatable { case green, system, yellow, red }
    let look: Look, ring: Bool

    init(_ severity: IncidentSeverity?, protects: Bool, calm: CalmDot) {
        look = switch severity { case .issue: .red; case .watch: .yellow; case .info, nil: calm == .green ? .green : .system }
        ring = protects
    }

    /// "All is well. VPN for web traffic"
    static func says(alert: String?, vpn: VPNUse) -> String {
        let vpn = vpn == .none ? "" : ". \(vpn.words)"
        return (alert ?? "All is well") + vpn
    }

    /// Same size with and without the ring, so nothing next to it moves.
    static let size: CGFloat = 15

    /// Drawn anew each time: the yellow and the red are darker on a light menu bar.
    var image: NSImage {
        let look = look, ring = ring
        let image = NSImage(size: NSSize(width: Self.size, height: Self.size), flipped: false) { box in
            look.color.set()
            func circle(_ r: CGFloat) -> NSBezierPath { NSBezierPath(ovalIn: NSRect(x: box.midX - r, y: box.midY - r, width: r * 2, height: r * 2)) }
            if ring { let edge = circle(6.5); edge.lineWidth = 1.5; edge.stroke() }
            circle(ring ? 3 : 4.3).fill()
            return true
        }
        image.cacheMode = .never
        // macOS gives a template the color of the icons beside it.
        image.isTemplate = look == .system
        return image
    }
}

private extension MenuDot.Look {
    var color: NSColor {
        func pick(_ dark: UInt32, _ light: UInt32) -> NSColor {
            NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua, .vibrantLight, .vibrantDark]).map { $0 == .darkAqua || $0 == .vibrantDark } ?? true ? Self.hex(dark) : Self.hex(light) }
        }
        return switch self { case .green: Self.hex(0x4db866); case .system: .black; case .yellow: pick(0xf7c948, 0xd99a00); case .red: pick(0xff6f80, 0xe0334a) }
    }
    static func hex(_ v: UInt32) -> NSColor { NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1) }
}
