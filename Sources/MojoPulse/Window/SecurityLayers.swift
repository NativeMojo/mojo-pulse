import AppKit
import SwiftUI

/// The four layers that protect this Mac, drawn as glass plates one above the
/// other. A protection that is off is a hole, with a beam coming through it that
/// the next plate stops. The plates are drawn once and only again when something
/// changes. What moves is moved by the window server, like the rest of Halo, and
/// it stands still with Reduce Motion and when the window is not the one in use.
struct SecurityPlates: View {
    let picture: SecurityPicture, picked: SecurityLayer?, pick: (SecurityLayer) -> Void
    @State private var over: SecurityLayer?

    var body: some View {
        GeometryReader { g in
            let k = g.size.width / PlateMap.size.width
            ZStack(alignment: .topLeading) {
                // From the bottom up, so each plate covers what lands on the one below it.
                ForEach(SecurityLayer.allCases.reversed()) { l in
                    PlateView(plate: plate(l), scale: k).equatable()
                    if let motion = landing(on: l) { PlateMotion(moves: motion).opacity(isLit(l) || picked?.rawValue == l.rawValue - 1 ? 1 : 0.3) }
                }
                PlateMotion(moves: above).opacity(picked == nil || picked == .network ? 1 : 0.3)
                ForEach(SecurityLayer.allCases) { label($0, k) }
                if !picture.isFirst { ForEach(SecurityLayer.allCases.reversed()) { hit($0, k) } }
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
        }
        .aspectRatio(PlateMap.size.width / PlateMap.size.height, contentMode: .fit)
        .accessibilityElement(children: .contain).accessibilityLabel("Four layers of protection, one above the other")
    }

    private func isLit(_ l: SecurityLayer) -> Bool { picked == nil || picked == l }

    private func holes(_ l: SecurityLayer) -> [PlateHole] {
        picture.parts(l).enumerated().compactMap { i, p in p.state == .off || p.state == .serious ? PlateHole(at: PlateMap.spot(l, i), serious: p.state == .serious) : nil }
    }
    private func up(_ l: SecurityLayer) -> SecurityLayer? { SecurityLayer(rawValue: l.rawValue - 1) }

    /// Where the beams from the plate above arrive on this one.
    private func landings(_ l: SecurityLayer) -> [PlateLanding] {
        let parts = picture.parts(l)
        return (up(l).map(holes) ?? []).map { h in
            let to = CGPoint(x: h.at.x, y: h.at.y + PlateMap.gap)
            // Right on top of another protection, or into the next hole.
            guard let i = parts.indices.first(where: { let p = PlateMap.spot(l, $0); return abs(p.x - to.x) < 24 && abs(p.y - to.y) < 12 }) else { return PlateLanding(hole: h, to: to, place: .plate) }
            return PlateLanding(hole: h, to: PlateMap.spot(l, i), place: parts[i].state == .off || parts[i].state == .serious ? .hole : .sign(i))
        }
    }

    private func plate(_ l: SecurityLayer) -> Plate {
        Plate(layer: l, state: picture.state(l), spots: picture.parts(l).map { .init(icon: $0.kind.icon, state: $0.state) }, isFirst: picture.isFirst, lit: isLit(l), picked: picked == l,
              landing: landings(l), landingLit: isLit(l) || picked == up(l), beams: l == .network ? holes(l) : [], drops: l == .network && picked == nil && !picture.isFirst)
    }

    // MARK: What moves

    /// What comes through the plate above and stops here.
    private func landing(on l: SecurityLayer) -> PlateMoves? {
        let all = landings(l)
        guard !all.isEmpty else { return nil }
        return PlateMoves(lines: all.map { .init(from: $0.hole.at, to: CGPoint(x: $0.hole.at.x, y: $0.end), color: $0.hole.serious ? .red : .amber, width: 2.4, dash: [12, 10]) },
                          rings: all.filter { $0.place != .hole }.map(\.to))
    }

    /// What reaches the top plate from outside: through the holes, or turned away.
    private var above: PlateMoves {
        if picture.isFirst { return PlateMoves(scans: true) }
        var out = PlateMoves(lines: holes(.network).map { .init(from: CGPoint(x: $0.at.x, y: $0.at.y - 92), to: $0.at, color: $0.serious ? .red : .amber, width: 2.4, dash: [12, 10]) })
        if picked == nil {
            out.lines += PlateMap.drops.map { d in
                let p = PlateMap.at(d.x, d.y, .network)
                return .init(from: CGPoint(x: p.x, y: p.y - d.length - 20), to: CGPoint(x: p.x, y: p.y - 4), color: .ice, width: 1.2, dash: [3, 19], opacity: 0.6)
            }
        }
        return out
    }

    // MARK: Words and clicks

    private func label(_ l: SecurityLayer, _ k: CGFloat) -> some View {
        // The words keep their size when the drawing gets smaller.
        let font = 13.5 * k * (1 + (1 / k - 1) * 0.847), state = picture.state(l), y = PlateMap.center(l)
        let words = VStack(alignment: .leading, spacing: 0) {
            Text(l.name).font(.system(size: font, weight: .semibold)).foregroundStyle(PK.ink)
            Text(picture.isFirst ? "Checking" : picture.status(l)).font(.system(size: font * 12 / 13.5)).foregroundStyle(state == .off ? PK.amberInk : state == .serious ? PK.redInk : PK.ink2)
        }
        // In the small window the longest words get a little smaller instead of leaving it.
        .lineLimit(1).minimumScaleFactor(0.8).frame(width: 135 * k + 13, alignment: .leading)
        return Group {
            Path { $0.move(to: CGPoint(x: 343 * k, y: y * k)); $0.addLine(to: CGPoint(x: 363 * k, y: y * k)) }.stroke(PK.ink3.opacity(0.7), lineWidth: 1).accessibilityHidden(true)
            Circle().fill(PK.ink3).frame(width: 4.4, height: 4.4).offset(x: 365 * k - 2.2, y: y * k - 2.2).accessibilityHidden(true)
            Group {
                if picture.isFirst { words } else {
                    Button { pick(l) } label: { words.contentShape(Rectangle()) }.buttonStyle(.plain).onHover { over = $0 ? l : nil }
                        .accessibilityLabel("\(l.name), \(picture.status(l))").accessibilityHint(picked == l ? "Shows all layers" : "Shows this layer").accessibilityAddTraits(picked == l ? .isSelected : [])
                }
            }
            .offset(x: 375 * k, y: y * k - font - 2.5)
        }
        .opacity(isLit(l) ? 1 : 0.45)
    }

    private func hit(_ l: SecurityLayer, _ k: CGFloat) -> some View {
        let shape = PlateShape(center: PlateMap.center(l))
        return Button { pick(l) } label: { shape.stroke(PK.blue.opacity(over == l && picked != l ? 0.8 : 0), lineWidth: 1.6).contentShape(shape) }
            .buttonStyle(.plain).onHover { over = $0 ? l : over == l ? nil : over }.accessibilityHidden(true)
    }
}

// MARK: - Where everything goes

/// The design's own 510 by 478 units. The view scales them.
enum PlateMap {
    static let size = CGSize(width: 510, height: 478), top: CGFloat = 128, gap: CGFloat = 82, middle: CGFloat = 182
    private static let radius: CGFloat = 100, tilt: CGFloat = 0.42
    /// From -1 to 1 across a plate, in the order of `SecurityLayer.parts`, where the plate above does not hide them.
    private static let spots: [[(CGFloat, CGFloat)]] = [[(-0.05, 0.62), (0.1, -0.62), (-0.62, -0.1), (0.62, 0.05)], [(-0.62, 0.62), (0.62, 0.62), (0.62, -0.05), (0.62, -0.62)], [(-0.62, 0.62), (0.62, -0.62)], [(-0.62, 0.62), (0.62, 0.62), (0.62, -0.62)]]
    static let drops: [(x: CGFloat, y: CGFloat, length: CGFloat)] = [(0.15, -0.15, 44), (-0.2, -0.7, 30), (0.75, -0.45, 36), (-0.75, 0.35, 34)]

    static func center(_ l: SecurityLayer) -> CGFloat { top + CGFloat(l.rawValue) * gap }
    static func at(_ x: CGFloat, _ y: CGFloat, center: CGFloat) -> CGPoint { CGPoint(x: middle + (x - y) * 0.866 * radius, y: center + (x + y) * tilt * radius) }
    static func at(_ x: CGFloat, _ y: CGFloat, _ l: SecurityLayer) -> CGPoint { at(x, y, center: center(l)) }
    static func spot(_ l: SecurityLayer, _ i: Int) -> CGPoint { let s = spots[l.rawValue]; return i < s.count ? at(s[i].0, s[i].1, l) : at(0, 0, l) }

    /// A square with round corners, seen from the side.
    static func plate(_ center: CGFloat) -> Path {
        let p: [(CGFloat, CGFloat)] = [(-1, -1), (1, -1), (1, 1), (-1, 1)], r: CGFloat = 0.17
        var out = Path()
        for i in 0..<4 {
            let a = p[(i + 3) % 4], b = p[i], c = p[(i + 1) % 4]
            let from = at(b.0 + (a.0 - b.0) * r, b.1 + (a.1 - b.1) * r, center: center), to = at(b.0 + (c.0 - b.0) * r, b.1 + (c.1 - b.1) * r, center: center)
            if i == 0 { out.move(to: from) } else { out.addLine(to: from) }
            out.addQuadCurve(to: to, control: at(b.0, b.1, center: center))
        }
        out.closeSubpath()
        return out
    }
}

private struct PlateShape: Shape {
    let center: CGFloat
    func path(in r: CGRect) -> Path { let k = r.width / PlateMap.size.width; return PlateMap.plate(center).applying(CGAffineTransform(scaleX: k, y: k)) }
}

// MARK: - What stands still

struct PlateHole: Equatable { let at: CGPoint, serious: Bool }

/// Where the beam through a hole stops: on the plate, on a protection drawn at
/// that place, or in a hole of the next plate.
struct PlateLanding: Equatable {
    enum Place: Equatable { case plate, sign(Int), hole }
    let hole: PlateHole, to: CGPoint, place: Place
    /// The bottom of the beam. It leaves a sign readable.
    var end: CGFloat { switch place { case .plate: to.y - 3; case .sign: to.y - 19; case .hole: to.y } }
}

/// Everything one plate shows, so it is drawn again only when this changes.
struct Plate: Equatable {
    struct Spot: Equatable { let icon: String, state: SecurityPicture.State }
    let layer: SecurityLayer, state: SecurityPicture.State, spots: [Spot], isFirst: Bool, lit: Bool, picked: Bool
    /// Holes in the plate above, whose beams stop here; and beams and drops from outside.
    let landing: [PlateLanding], landingLit: Bool, beams: [PlateHole], drops: Bool
}

private struct PlateView: View, Equatable {
    let plate: Plate, scale: CGFloat
    @Environment(\.colorScheme) private var look
    nonisolated static func == (a: PlateView, b: PlateView) -> Bool { a.plate == b.plate && a.scale == b.scale }

    private static let gray = PK.pair(0x8fa1b3, 0x6f8298), hole = PK.pair(0xffffff, 0x050a11)

    var body: some View {
        Canvas { c, _ in
            c.scaleBy(x: scale, y: scale)
            if plate.layer == .files { ground(c) }
            var group = c; group.opacity = plate.lit ? 1 : 0.3
            group.drawLayer { surface($0) }
            var land = c; land.opacity = plate.landingLit ? 1 : 0.3
            if !plate.landing.isEmpty { land.drawLayer { landing($0) } }
            var out = c; out.opacity = plate.lit ? 1 : 0.3
            for b in plate.beams { beam(out, b, from: b.at.y - 92, to: b.at.y, spread: (10, 15), fades: true) }
            if plate.drops {
                for d in PlateMap.drops { let p = PlateMap.at(d.x, d.y, .network); c.stroke(oval(p, 5, 2.4), with: .color(Halo.Hue.ice.color.opacity(0.7)), lineWidth: 1) }
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    private var dark: Bool { look == .dark }
    private var tint: Color { switch plate.state { case .off: PK.amber; case .serious: PK.red; case .unread, .checking: Self.gray; default: Halo.Hue.aqua.color } }
    /// From one corner to the other, as strong in light as the design has it.
    private func colors() -> (fill: Gradient, edge: Gradient) {
        let aqua = Halo.Hue.aqua.color, ice = Halo.Hue.ice.color, lilac = Halo.Hue.lilac.color
        let (a, b, c, strength): (Color, Color, Color, Double) = switch plate.state {
        case .off: (PK.amber, aqua, ice, 0.2)
        case .serious: (PK.red, PK.red, lilac, 0.24)
        case .unread, .checking: (Self.gray, Self.gray, Self.gray, 0.14)
        default: (aqua, ice, lilac, 0.2)
        }
        let s = dark ? strength : strength * 0.75
        return (Gradient(stops: [.init(color: a.opacity(s * 1.5), location: 0), .init(color: b.opacity(s * 0.55), location: 0.55), .init(color: c.opacity(s), location: 1)]),
                Gradient(stops: [.init(color: a, location: 0), .init(color: b.opacity(0.7), location: 0.6), .init(color: c, location: 1)]))
    }

    private func oval(_ p: CGPoint, _ x: CGFloat, _ y: CGFloat) -> Path { Path(ellipseIn: CGRect(x: p.x - x, y: p.y - y, width: 2 * x, height: 2 * y)) }
    private func soft(_ c: GraphicsContext, _ radius: CGFloat, _ draw: (inout GraphicsContext) -> Void) { var g = c; g.addFilter(.blur(radius: radius * scale)); draw(&g) }

    /// The Mac under it all.
    private func ground(_ c: GraphicsContext) {
        soft(c, 7) { $0.fill(oval(CGPoint(x: PlateMap.middle, y: PlateMap.center(.files) + 50), 150, 34), with: .color(Halo.Hue.aqua.color.opacity(dark ? 0.16 : 0.14))) }
    }

    private func surface(_ c: GraphicsContext) {
        let y = PlateMap.center(plate.layer), face = PlateMap.plate(y), under = PlateMap.plate(y + 6), (fill, edge) = colors()
        soft(c, 7) { $0.fill(PlateMap.plate(y + 9), with: .color(tint.opacity(dark ? 0.18 : 0.13))) }
        c.fill(under, with: .color(PK.bg.opacity(dark ? 0.55 : 0.5)))
        var faint = c; faint.opacity = 0.35
        across(faint, under.strokedPath(StrokeStyle(lineWidth: 1)), edge, box: under.boundingRect)
        c.fill(face, with: .color(PK.bg.opacity(dark ? 0.62 : 0.7)))
        across(c, face, fill, box: face.boundingRect)
        across(c, face.strokedPath(StrokeStyle(lineWidth: plate.picked ? 2 : 1.4, dash: plate.isFirst ? [5, 6] : [])), edge, box: face.boundingRect)
        var lines = Path()
        for t in [CGFloat(-0.6), -0.2, 0.2, 0.6] {
            lines.move(to: PlateMap.at(t, -0.93, plate.layer)); lines.addLine(to: PlateMap.at(t, 0.93, plate.layer))
            lines.move(to: PlateMap.at(-0.93, t, plate.layer)); lines.addLine(to: PlateMap.at(0.93, t, plate.layer))
        }
        c.stroke(lines, with: .color(tint.opacity(dark ? 0.13 : 0.16)), lineWidth: 0.8)
        for (i, s) in plate.spots.enumerated() { spot(c, s, at: PlateMap.spot(plate.layer, i)) }
    }

    /// A gradient from corner to corner of a box that is not square, as in the design.
    private func across(_ c: GraphicsContext, _ path: Path, _ g: Gradient, box: CGRect) {
        var c = c
        c.translateBy(x: box.minX, y: box.minY); c.scaleBy(x: box.width, y: box.height)
        c.fill(path.applying(CGAffineTransform(scaleX: 1 / box.width, y: 1 / box.height).translatedBy(x: -box.minX, y: -box.minY)), with: .linearGradient(g, startPoint: .zero, endPoint: CGPoint(x: 1, y: 1)))
    }

    private func spot(_ c: GraphicsContext, _ s: Plate.Spot, at p: CGPoint) {
        if s.state == .off || s.state == .serious {
            let color = s.state == .off ? PK.amber : PK.red
            c.fill(oval(p, 25, 12.5), with: .color(Self.hole))
            soft(c, 7) { $0.stroke(oval(p, 25, 12.5), with: .color(color.opacity(0.5)), lineWidth: 5) }
            c.stroke(oval(p, 25, 12.5), with: .color(color), lineWidth: 2)
            return
        }
        let gray = s.state != .fine, color = gray ? Self.gray : Halo.Hue.aqua.color
        soft(c, 5) { $0.fill(oval(CGPoint(x: p.x, y: p.y + 3), 19, 9), with: .color(color.opacity(dark ? 0.3 : 0.2))) }
        c.fill(oval(p, 17, 8.2), with: .color(color.opacity(0.16)))
        c.stroke(oval(p, 17, 8.2), with: .color(color.opacity(0.75)), style: StrokeStyle(lineWidth: 1, dash: s.state == .unread || s.state == .checking ? [3, 3] : []))
        sign(c, s, at: p)
    }

    private func sign(_ c: GraphicsContext, _ s: Plate.Spot, at p: CGPoint) {
        guard !plate.isFirst else { return }
        let icon = Text(Image(systemName: s.state == .unread ? "questionmark.circle" : s.state == .checking ? "ellipsis" : s.icon)).font(.system(size: 12.5, weight: .medium)).foregroundStyle(s.state == .fine ? PK.ink : PK.ink2)
        c.draw(c.resolve(icon), at: CGPoint(x: p.x, y: p.y - 7), anchor: .center)
    }

    private func beam(_ c: GraphicsContext, _ h: PlateHole, from: CGFloat, to: CGFloat, spread: (CGFloat, CGFloat), fades: Bool) {
        let color = h.serious ? PK.red : PK.amber, x = h.at.x
        var shape = Path()
        shape.addLines([CGPoint(x: x - spread.0, y: from), CGPoint(x: x + spread.0, y: from), CGPoint(x: x + spread.1, y: to), CGPoint(x: x - spread.1, y: to)]); shape.closeSubpath()
        soft(c, 5) { g in
            if fades {
                g.opacity = 0.55
                g.fill(shape, with: .linearGradient(Gradient(stops: [.init(color: color.opacity(0), location: 0), .init(color: color.opacity(0.55), location: 0.35), .init(color: color.opacity(0.95), location: 1)]), startPoint: CGPoint(x: x, y: from), endPoint: CGPoint(x: x, y: to)))
            } else { g.fill(shape, with: .color(color.opacity(0.28))) }
        }
    }

    /// What comes through a gap in the plate above stops on this one.
    private func landing(_ c: GraphicsContext) {
        for l in plate.landing {
            beam(c, l.hole, from: l.hole.at.y, to: l.end + 3, spread: (9, 13), fades: false)
            switch l.place {
            case .plate:
                c.fill(oval(l.to, 13, 6), with: .color(Halo.Hue.aqua.color.opacity(0.35)))
                c.stroke(oval(l.to, 13, 6), with: .color(Halo.Hue.aqua.color), lineWidth: 1.6)
            case .sign(let i): sign(c, plate.spots[i], at: l.to)
            case .hole: break
            }
        }
    }
}

// MARK: - What moves

/// Dashes that run down a line, rings that spread where one lands, and the
/// plate that passes through during the first check.
struct PlateMoves: Equatable {
    enum Ink: Equatable { case amber, red, ice }
    struct Line: Equatable { let from: CGPoint, to: CGPoint, color: Ink, width: CGFloat, dash: [CGFloat]; var opacity: Float = 1 }
    var lines: [Line] = [], rings: [CGPoint] = [], scans = false
}

private struct PlateMotion: NSViewRepresentable {
    let moves: PlateMoves
    func makeNSView(context: Context) -> Stage { let v = Stage(frame: .zero); v.moves = moves; return v }
    func updateNSView(_ v: Stage, context: Context) { v.moves = moves; v.refresh() }

    final class Stage: HaloStage {
        var moves = PlateMoves()
        private var lines: [CAShapeLayer] = [], rings: [CAShapeLayer] = [], scan: CAShapeLayer?
        override var key: String { "\(moves)" }
        private var k: CGFloat { bounds.width / PlateMap.size.width }

        override func render(dark: Bool, scale: CGFloat) {
            stage.sublayers?.forEach { $0.removeFromSuperlayer() }
            // The paths are drawn downward, whichever way this layer counts.
            stage.sublayerTransform = stage.contentsAreFlipped() ? CATransform3DIdentity : CATransform3DMakeScale(1, -1, 1)
            var colors: [CGColor] = []
            effectiveAppearance.performAsCurrentDrawingAppearance { colors = [PK.amber, PK.red, Halo.Hue.ice.color, Halo.Hue.aqua.color].map { NSColor($0).cgColor } }
            func shape(_ path: Path, at p: CGPoint, _ color: CGColor, _ width: CGFloat) -> CAShapeLayer {
                let l = CAShapeLayer()
                l.path = path.applying(CGAffineTransform(scaleX: k, y: k)).cgPath; l.position = CGPoint(x: p.x * k, y: p.y * k)
                l.strokeColor = color; l.fillColor = nil; l.lineWidth = width * k; l.lineCap = .round; l.contentsScale = scale
                stage.addSublayer(l)
                return l
            }
            lines = moves.lines.map { m in
                let l = shape(Path { $0.move(to: .zero); $0.addLine(to: CGPoint(x: m.to.x - m.from.x, y: m.to.y - m.from.y)) }, at: m.from, colors[m.color == .amber ? 0 : m.color == .red ? 1 : 2], m.width)
                l.lineDashPattern = m.dash.map { NSNumber(value: Double($0 * k)) }; l.opacity = m.opacity
                return l
            }
            // At rest one ring is halfway out and the other is hidden.
            rings = moves.rings.flatMap { p in
                [0, 1].map { i in
                    let l = shape(Path(ellipseIn: CGRect(x: -20, y: -9.5, width: 40, height: 19)), at: p, colors[3], 2)
                    l.transform = CATransform3DMakeScale(1.45, 1.45, 1); l.opacity = i == 0 ? 0.35 : 0
                    return l
                }
            }
            scan = moves.scans ? shape(PlateMap.plate(PlateMap.top - 26), at: .zero, colors[3], 1.6) : nil
            scan?.fillColor = colors[3].copy(alpha: 0.12); scan?.opacity = 0.35
        }

        override func animate() {
            func forever(_ a: CAAnimation, _ seconds: Double, on l: CALayer) {
                a.duration = seconds; a.repeatCount = .infinity; a.isRemovedOnCompletion = false; a.preferredFrameRateRange = Self.pace; l.add(a, forKey: "move")
            }
            for l in lines {
                let a = CABasicAnimation(keyPath: "lineDashPhase"); a.fromValue = 0; a.toValue = -44 * k
                forever(a, 1.4, on: l)
            }
            for (i, l) in rings.enumerated() {
                let grow = CABasicAnimation(keyPath: "transform.scale"), fade = CABasicAnimation(keyPath: "opacity"), both = CAAnimationGroup()
                grow.fromValue = 0.35; grow.toValue = 1.9; fade.fromValue = 0.95; fade.toValue = 0
                for a in [grow, fade] { a.duration = 2.6; a.timingFunction = .init(name: .easeOut) }
                both.animations = [grow, fade]; both.timeOffset = i % 2 == 0 ? 0 : 1.3
                forever(both, 2.6, on: l)
            }
            if let scan {
                let move = CABasicAnimation(keyPath: "transform.translation.y"), fade = CAKeyframeAnimation(keyPath: "opacity"), both = CAAnimationGroup()
                move.fromValue = 0; move.toValue = 300 * k; move.duration = 3.2; move.timingFunction = .init(name: .easeInEaseOut)
                fade.values = [0, 1, 1, 0]; fade.keyTimes = [0, 0.12, 0.88, 1]; fade.duration = 3.2
                both.animations = [move, fade]
                forever(both, 3.2, on: scan)
            }
        }
    }
}
