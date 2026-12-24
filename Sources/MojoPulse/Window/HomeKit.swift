import SwiftUI

/// The light behind the menu: Halo's two fields and its grid, sized for a
/// narrow panel. The arrow takes the same colors.
struct HomeField: View {
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack(alignment: .topLeading) {
                PK.bg
                light(PK.ice, x: 0.96 * w, y: 0.02 * h, rx: 0.85 * w, ry: 0.4 * h)
                light(PK.sky, x: 0.24 * w, y: 0.09 * h, rx: 0.75 * w, ry: 0.34 * h)
                Canvas { c, size in
                    var y: CGFloat = 9.5
                    while y < min(260, size.height) {
                        var dots = Path(), x: CGFloat = 9
                        while x < size.width { dots.addEllipse(in: CGRect(x: x - 0.6, y: y - 0.6, width: 1.2, height: 1.2)); x += 19 }
                        c.fill(dots, with: .color(PK.grid.opacity(0.6 * (1 - y / 260)))); y += 19
                    }
                }
            }
            .frame(width: w, height: h, alignment: .topLeading).clipped()
        }
        .accessibilityHidden(true).allowsHitTesting(false)
    }
    private func light(_ c: Color, x: CGFloat, y: CGFloat, rx: CGFloat, ry: CGFloat) -> some View {
        EllipticalGradient(colors: [c, c.opacity(0)], center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5)
            .frame(width: rx * 2, height: ry * 2).offset(x: x - rx, y: y - ry)
    }
}

/// How this Mac is, as one lit disc in a thin Halo ring.
struct HomeDisc: View {
    let tone: PKTone
    @Environment(\.colorScheme) private var look

    var body: some View {
        let dark = look == .dark, waiting = tone == .neutral
        ZStack {
            Circle().fill(waiting ? AnyShapeStyle(PK.line) : AnyShapeStyle(LinearGradient(stops: [.init(color: Halo.Hue.aqua.color, location: 0), .init(color: Halo.Hue.ice.color, location: 0.55), .init(color: Halo.Hue.lilac.color, location: 1)], startPoint: .topLeading, endPoint: .bottomTrailing)))
                .shadow(color: waiting ? .clear : glow.opacity(dark ? 0.55 : 0.4), radius: dark ? 10 : 7)
            Circle().fill(PK.bg).padding(1.5)
            Circle().fill(fill).padding(3.5)
            PKIcon("pulse", size: 20).foregroundStyle(mark(dark))
        }
        .frame(width: 44, height: 44).padding(-3).accessibilityHidden(true)
    }

    private var glow: Color { tone == .ok ? Halo.Hue.aqua.color : tone.fill }
    private var fill: AnyShapeStyle {
        switch tone {
        case .ok: AnyShapeStyle(LinearGradient(colors: [Halo.Hue.aqua.color, Halo.Hue.ice.color], startPoint: .topLeading, endPoint: .bottomTrailing))
        case .neutral: AnyShapeStyle(PK.track)
        default: AnyShapeStyle(tone.fill)
        }
    }
    private func mark(_ dark: Bool) -> Color {
        switch tone {
        case .neutral: PK.ink2
        case .ok: dark ? PK.hex(0x062320) : .white
        case .watch: dark ? PK.hex(0x3a1d06) : .white
        case .serious: dark ? PK.hex(0x3b0711) : .white
        }
    }
}
