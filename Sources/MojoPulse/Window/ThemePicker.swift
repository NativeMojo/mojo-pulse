import SwiftUI

/// Three small pictures of Pulse's own window to choose from.
struct ThemePicker: View {
    @Binding var theme: PulseTheme
    @State private var over: PulseTheme?

    var body: some View {
        HStack(spacing: 16) { ForEach(PulseTheme.allCases, id: \.self, content: choice) }
            .accessibilityElement(children: .contain).accessibilityLabel("Theme")
    }

    private func choice(_ t: PulseTheme) -> some View {
        let on = t == theme, shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return Button { theme = t } label: {
            VStack(spacing: 8) {
                ThemePicture(theme: t).clipShape(shape)
                    .overlay { if !on { shape.strokeBorder(over == t ? PK.ink3 : PK.line) } }
                    .overlay { if on { RoundedRectangle(cornerRadius: 13, style: .continuous).inset(by: -3).stroke(PK.blue, lineWidth: 2).shadow(color: PK.glow, radius: 7) } }
                HStack(spacing: 5) {
                    if on { PKIcon("checkmark", size: 10).foregroundStyle(PK.blue) }
                    Text(t.name).font(.system(size: 12.5, weight: on ? .semibold : .medium)).foregroundStyle(on || over == t ? PK.ink : PK.ink2)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 ? t : over == t ? nil : over }
        .accessibilityLabel(t.name).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Pulse's window in miniature. Its colors are fixed: a picture of the light
/// window stays light in the dark one.
struct ThemePicture: View {
    let theme: PulseTheme
    static let size = CGSize(width: 106, height: 66)

    private struct Paint {
        let sky: [UInt32], side: UInt32, card: UInt32, edge: UInt32, ink: UInt32, soft: UInt32, aqua: UInt32, ice: UInt32, lilac: UInt32
        static let light = Paint(sky: [0xd8f2f1, 0xdde4fb], side: 0xeef5f8, card: 0xfcfeff, edge: 0xc6d6e0, ink: 0x101e31, soft: 0x9db0c0, aqua: 0x00958c, ice: 0x2670c0, lilac: 0x7752ad)
        static let dark = Paint(sky: [0x0c2029, 0x17153a], side: 0x0b111b, card: 0x101924, edge: 0x2b3d4f, ink: 0xe8f1fb, soft: 0x5b6f84, aqua: 0x5df0d8, ice: 0x8abfff, lilac: 0xbf9ef9)
    }

    var body: some View {
        Canvas { c, _ in
            switch theme {
            case .light: Self.window(&c, .light)
            case .dark: Self.window(&c, .dark)
            case .system:
                Self.window(&c, .light)
                var right = c
                right.clip(to: Path { $0.addLines([CGPoint(x: 66, y: 0), CGPoint(x: 106, y: 0), CGPoint(x: 106, y: 66), CGPoint(x: 40, y: 66)]); $0.closeSubpath() })
                Self.window(&right, .dark)
                c.stroke(Path { $0.move(to: CGPoint(x: 66, y: 0)); $0.addLine(to: CGPoint(x: 40, y: 66)) }, with: .color(PK.hex(0x7f93a6)), lineWidth: 0.8)
            }
        }
        .frame(width: Self.size.width, height: Self.size.height).accessibilityHidden(true)
    }

    private static func window(_ c: inout GraphicsContext, _ p: Paint) {
        func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> Path { Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r, style: .continuous) }
        func fill(_ path: Path, _ color: UInt32, _ alpha: Double = 1) { c.fill(path, with: .color(PK.hex(color).opacity(alpha))) }
        func edged(_ path: Path, _ color: UInt32) { fill(path, color); c.stroke(path, with: .color(PK.hex(p.edge)), lineWidth: 0.7) }

        c.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(Gradient(colors: p.sky.map(PK.hex)), startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)))
        // The sidebar, with the chosen page at the top.
        edged(box(4, 4, 25, 58, 4.5), p.side)
        for (i, color) in [0xec6a5e, 0xf4bf4f, 0x61c554].enumerated() { fill(Path(ellipseIn: CGRect(x: 7.35 + CGFloat(i) * 3.6, y: 7.35, width: 2.3, height: 2.3)), UInt32(color)) }
        fill(box(7, 14, 19, 6, 2), p.aqua, 0.28); fill(box(9, 16.2, 12, 1.7, 0.85), p.aqua)
        for (y, w) in [(24, 14), (29.5, 11), (35, 13), (40.5, 10)] as [(CGFloat, CGFloat)] { fill(box(9, y, w, 1.7, 0.85), p.soft) }
        // The title and its waves.
        fill(box(35, 7, 17, 2.6, 1.3), p.ink)
        let light = Gradient(stops: [.init(color: PK.hex(p.aqua).opacity(0), location: 0), .init(color: PK.hex(p.aqua), location: 0.3), .init(color: PK.hex(p.ice), location: 0.65), .init(color: PK.hex(p.lilac).opacity(0), location: 1)])
        for (up, width, alpha) in [(-1, 1.3, 1), (1, 0.8, 0.7)] as [(CGFloat, CGFloat, Double)] {
            let wave = Path { w in
                w.move(to: CGPoint(x: 54, y: 11))
                for (i, x) in stride(from: CGFloat(54), to: 100, by: 16).enumerated() {
                    let rise: CGFloat = (i.isMultiple(of: 2) ? 4.5 : -4.5) * up
                    w.addCurve(to: CGPoint(x: x + 16, y: 11), control1: CGPoint(x: x + 6, y: 11 + rise), control2: CGPoint(x: x + 10, y: 11 + rise))
                }
            }
            var ink = c; ink.opacity = alpha
            ink.stroke(wave, with: .linearGradient(light, startPoint: CGPoint(x: 54, y: 0), endPoint: CGPoint(x: 102, y: 0)), lineWidth: width)
        }
        // Two cards with a chart each.
        let lines: [(y: CGFloat, color: UInt32, heights: [CGFloat])] = [(18, p.ice, [15, 6, 13, 8, 12]), (41, p.lilac, [15, 9, 12, 8, 9])]
        for l in lines {
            edged(box(35, l.y, 67, 20, 4), p.card); fill(box(39, l.y + 4.5, 6, 4, 1.5), p.ink)
            let chart = Path { w in
                for (i, h) in l.heights.enumerated() {
                    let to = CGPoint(x: 49 + CGFloat(i) * 12, y: l.y + h)
                    guard i > 0, let from = w.currentPoint else { w.move(to: to); continue }
                    let mid = (from.x + to.x) / 2
                    w.addCurve(to: to, control1: CGPoint(x: mid, y: from.y), control2: CGPoint(x: mid, y: to.y))
                }
            }
            c.stroke(chart, with: .color(PK.hex(l.color)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
        }
    }
}
