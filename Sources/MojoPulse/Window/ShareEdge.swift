import SwiftUI

/// The edge of this Mac: what crosses it once a week, what stays, and what comes
/// back. The dots on the lines move only while someone looks at them.
struct ShareEdge: View {
    static let go = ["How often known apps cause alerts", "Which kinds of alert you dismiss"], back = "What is normal on other Macs"
    static let stay = ["Files, projects and scripts", "Private and unsigned apps", "Your name, Wi-Fi and devices", "Addresses and exact times"]

    /// Where everything is, for one width.
    struct Map: Equatable {
        let width: CGFloat
        static let height: CGFloat = 242, left: CGFloat = 270
        var wide: Bool { width >= 700 }
        var edge: CGFloat { (width * (wide ? 0.47 : 0.565)).rounded() }
        var hub: CGPoint { CGPoint(x: (width * (wide ? 0.63 : 0.735)).rounded(), y: 58.5) }
        static let out: [CGFloat] = [42, 69], home: CGFloat = 99, held: [CGFloat] = [137, 164, 191, 218]

        func out(_ i: Int) -> Path {
            Path { p in
                let y = Self.out[i], gap = hub.x - edge
                p.move(to: CGPoint(x: Self.left, y: y)); p.addLine(to: CGPoint(x: edge + 4, y: y))
                p.addCurve(to: CGPoint(x: hub.x - 26, y: hub.y), control1: CGPoint(x: edge + gap * 0.5, y: y), control2: CGPoint(x: edge + gap * 0.55, y: hub.y))
            }
        }
        var back: Path {
            Path { p in
                p.move(to: CGPoint(x: hub.x, y: hub.y + 25))
                p.addCurve(to: CGPoint(x: edge + 6, y: Self.home), control1: CGPoint(x: hub.x, y: Self.home + 2), control2: CGPoint(x: edge + (hub.x - edge) * 0.6, y: Self.home))
                p.addLine(to: CGPoint(x: Self.left, y: Self.home))
            }
        }
    }

    @Environment(\.colorScheme) private var look
    private static let hole = PK.pair(0xffffff, 0x050a11), aqua = PK.pair(0x00958c, 0x5df0d8), ice = Halo.Hue.ice.color, gray = PK.pair(0x8fa1b3, 0x6f8298), iceBg = PK.pair(0xe0ecf9, 0x182b44)

    var body: some View {
        GeometryReader { g in
            let map = Map(width: g.size.width)
            ZStack {
                Canvas { c, size in draw(&c, map) }
                Flow(map: map)
            }
        }
        .frame(height: Map.height).background(Self.hole).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(PK.line))
        .accessibilityElement().accessibilityAddTraits(.isImage)
        .accessibilityLabel("Crosses the edge of this Mac: how often known apps cause alerts, and which kinds of alert you dismiss. Stays on this Mac: files, projects and scripts, private and unsigned apps, your name, Wi-Fi and devices, addresses and exact times. Comes back: what is normal on other Macs.")
    }

    private func draw(_ c: inout GraphicsContext, _ m: Map) {
        let e = m.edge, h = Map.height, aqua = Self.aqua, ice = Self.ice
        func text(_ t: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat = 13, _ weight: Font.Weight = .regular, _ color: Color = PK.ink) {
            c.draw(c.resolve(Text(t).font(.system(size: size, weight: weight)).foregroundStyle(color)), at: CGPoint(x: x, y: y), anchor: .leading)
        }
        func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)) }
        func ring(_ y: CGFloat, _ color: Color) { c.fill(dot(e, y, 4.2), with: .color(Self.hole)); c.stroke(dot(e, y, 4.2), with: .color(color), lineWidth: 1.8) }

        c.fill(Path(CGRect(x: 0, y: 0, width: e, height: h)), with: .linearGradient(Gradient(colors: [aqua.opacity(0.03), aqua.opacity(0.13)]), startPoint: .zero, endPoint: CGPoint(x: e, y: 0)))
        text("This Mac", 14, 16, 11.5, .semibold, PK.ink2); text("Outside", e + 14, 16, 11.5, .semibold, PK.ink2)
        for (i, y) in Map.out.enumerated() {
            c.stroke(m.out(i), with: .color(aqua.opacity(0.55)), lineWidth: 1.6)
            c.fill(dot(17, y, 3.4), with: .color(aqua)); text(Self.go[i], 30, y, 13, .semibold)
        }
        c.stroke(m.back, with: .color(ice.opacity(0.6)), lineWidth: 1.6)
        c.stroke(Path { $0.move(to: CGPoint(x: Map.left + 5, y: Map.home - 4)); $0.addLine(to: CGPoint(x: Map.left, y: Map.home)); $0.addLine(to: CGPoint(x: Map.left + 5, y: Map.home + 4)) }, with: .color(ice), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
        c.fill(dot(17, Map.home, 3.4), with: .color(ice)); text(Self.back, 30, Map.home, 13, .semibold)
        for (i, y) in Map.held.enumerated() {
            c.stroke(Path { $0.move(to: CGPoint(x: Map.left, y: y)); $0.addLine(to: CGPoint(x: e - 7, y: y)) }, with: .color(Self.gray.opacity(0.6)), style: StrokeStyle(lineWidth: 1.4, dash: [2, 4]))
            c.stroke(Path { $0.move(to: CGPoint(x: e - 7, y: y - 5)); $0.addLine(to: CGPoint(x: e - 7, y: y + 5)) }, with: .color(Self.gray), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
            c.stroke(Path { $0.move(to: CGPoint(x: 14, y: y - 3)); $0.addLine(to: CGPoint(x: 20, y: y + 3)); $0.move(to: CGPoint(x: 20, y: y - 3)); $0.addLine(to: CGPoint(x: 14, y: y + 3)) }, with: .color(PK.ink3), style: StrokeStyle(lineWidth: 1.7, lineCap: .round))
            text(Self.stay[i], 30, y, 13, .regular, PK.ink2)
        }
        let middle = (Map.held[0] + Map.held[3]) / 2
        text("These never leave", e + 18, middle - 7.5, 13, .semibold); text("Pulse leaves them out before it sends", e + 18, middle + 10.5, 12.5, .regular, PK.ink2)

        // The edge itself, with its light.
        let edge = Gradient(stops: [.init(color: aqua.opacity(0), location: 0), .init(color: aqua, location: 0.16), .init(color: aqua, location: 0.8), .init(color: aqua.opacity(0), location: 1)])
        c.drawLayer { l in
            l.addFilter(.blur(radius: 6)); l.opacity = 0.55
            l.fill(Path(CGRect(x: e - 3, y: 0, width: 6, height: h)), with: .linearGradient(edge, startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))
        }
        c.fill(Path(CGRect(x: e - 0.8, y: 0, width: 1.6, height: h)), with: .linearGradient(edge, startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))
        ring(Map.out[0], aqua); ring(Map.out[1], aqua); ring(Map.home, ice)

        c.fill(dot(m.hub.x, m.hub.y, 25), with: .color(Self.iceBg)); c.stroke(dot(m.hub.x, m.hub.y, 25), with: .color(ice), lineWidth: 1.5)
        c.stroke(dot(m.hub.x, m.hub.y, 31), with: .color(ice.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [3, 5]))
        c.draw(c.resolve(Text(Image(systemName: "checkmark.shield")).font(.system(size: 19)).foregroundStyle(ice)), at: m.hub, anchor: .center)
        text("MojoVerify", m.hub.x + 41, m.hub.y - 5.5, 13.5, .semibold); text(m.wide ? "Once a week, as rounded counts" : "Once a week", m.hub.x + 41, m.hub.y + 11.5, 12.5, .regular, PK.ink2)
    }

    /// The dots running along the lines.
    private struct Flow: NSViewRepresentable {
        let map: Map
        func makeNSView(context: Context) -> Stage { let v = Stage(frame: .zero); v.map = map; return v }
        func updateNSView(_ v: Stage, context: Context) { v.map = map; v.refresh() }

        final class Stage: HaloStage {
            var map = Map(width: 0)
            private var lines: [CAShapeLayer] = []
            private static let step: CGFloat = 90
            override var key: String { "\(map.width)" }

            override func render(dark: Bool, scale: CGFloat) {
                stage.sublayers?.forEach { $0.removeFromSuperlayer() }
                // The paths are drawn downward, whichever way this layer counts.
                stage.sublayerTransform = stage.contentsAreFlipped() ? CATransform3DIdentity : CATransform3DMakeScale(1, -1, 1)
                var colors: [CGColor] = []
                effectiveAppearance.performAsCurrentDrawingAppearance { colors = [ShareEdge.aqua, ShareEdge.aqua, ShareEdge.ice].map { NSColor($0).cgColor } }
                lines = [map.out(0), map.out(1), map.back].enumerated().map { i, path in
                    let l = CAShapeLayer()
                    l.path = path.cgPath; l.strokeColor = colors[i]; l.fillColor = nil; l.lineWidth = 3.4; l.lineCap = .round; l.contentsScale = scale
                    l.lineDashPattern = [0.1, NSNumber(value: Double(Self.step) - 0.1)]; l.lineDashPhase = Self.rest(i)
                    stage.addSublayer(l)
                    return l
                }
            }
            private static func rest(_ i: Int) -> CGFloat { [20, 65, 20][i] }
            override func animate() {
                for (i, l) in lines.enumerated() {
                    let a = CABasicAnimation(keyPath: "lineDashPhase"); a.fromValue = Self.rest(i); a.toValue = Self.rest(i) - Self.step
                    a.duration = 2.8; a.repeatCount = .infinity; a.isRemovedOnCompletion = false; a.preferredFrameRateRange = Self.pace; l.add(a, forKey: "run")
                }
            }
        }
    }
}

/// One dot for each Mac that shares, up to sixty, with those that saw it lit.
struct ShareDots: View {
    let macs: Int, seen: Int
    static func dots(_ macs: Int, _ seen: Int) -> (all: Int, lit: Int) {
        let all = min(60, max(macs, seen)), lit = macs > 60 ? Int((Double(seen) * 60 / Double(macs)).rounded()) : seen
        return (all, min(all, max(2, lit)))
    }
    var body: some View {
        let (all, lit) = Self.dots(macs, seen), columns = (all + 1) / 2, on = lit / 2
        Canvas { c, size in
            let k = size.width / 560, step = 558.0 / 30 * k
            for i in 0..<all {
                let column = i % columns, x = CGFloat(column) * step + 9 * k, y = (10 + CGFloat(i / columns) * 20) * k, lit = column < on
                func dot(_ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: x - r * k, y: y - r * k, width: 2 * r * k, height: 2 * r * k)) }
                if lit { c.fill(dot(8.4), with: .color(Halo.Hue.ice.color.opacity(0.16))) }
                c.fill(dot(lit ? 5.2 : 4.4), with: .color(lit ? Halo.Hue.ice.color : PK.pair(0x8fa1b3, 0x6f8298).opacity(0.32)))
            }
        }
        .aspectRatio(14, contentMode: .fit).frame(maxWidth: 560).accessibilityHidden(true)
    }
}
