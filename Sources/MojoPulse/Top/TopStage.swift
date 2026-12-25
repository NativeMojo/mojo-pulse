import AIModel
import AppKit
import SwiftUI

/// The colors of apps on Top now, Earlier and the pinned widgets: the network
/// pages' five, and five more.
enum TopPalette {
    static let values: [UInt32] = [0x3d8fe6, 0x17a98a, 0xa47bf0, 0x4c6fe0, 0xd4688a, 0x8f9b2e, 0xb845b0, 0x4a9e3f, 0x34a3c4, 0x8f4966]
    static let colors = values.map(PK.hex), other = PK.hex(0x5d7389), free = PK.hex(0x1d2a39), stuck = PK.hex(0xffb574)
    static func color(_ slot: Int?, stuck s: Bool = false) -> Color { s ? stuck : slot.flatMap { colors.indices.contains($0) ? colors[$0] : nil } ?? other }
}

/// Where everything on the stage goes. Plain numbers, so they can be tested.
struct TopLayout: Equatable, Sendable {
    let width: CGFloat, rows: Int, height: CGFloat, small: Bool
    static let row: CGFloat = 36

    /// `rows` counts Other apps and Free too. `tall` is how high the stage was
    /// already: it does not get lower while someone is looking.
    init(width room: CGFloat, rows: Int, tall: CGFloat = 0) {
        small = room < 880; width = min(room, small ? 760 : 1020); self.rows = rows
        height = max(330, CGFloat(rows) * Self.row + 30, tall)
    }
    var middle: CGFloat { height / 2 + 4 }
    var radius: CGFloat { small ? 62 : 100 }
    var wide: CGFloat { small ? 16 : 24 }
    /// How far the middle of each ring is from its side, and the list from both.
    var ring: CGFloat { small ? 106 : 164 }
    var list: CGFloat { small ? 205 : 322 }
    func y(_ row: Int) -> CGFloat { middle - CGFloat(rows - 1) * Self.row / 2 + CGFloat(row) * Self.row }

    static func point(_ c: CGPoint, _ r: CGFloat, _ degrees: Double) -> CGPoint { CGPoint(x: c.x + r * cos(degrees * .pi / 180), y: c.y + r * sin(degrees * .pi / 180)) }

    /// From a slice to its row, for the left ring: straight when the slice faces
    /// the list, along the outside of the ring when it does not. `n` is how many
    /// lines go around already. Always the same number of points, so a line can
    /// glide from one place to the next.
    func lane(mid: Double, row: Int, around n: Int) -> [CGPoint] {
        let c = CGPoint(x: ring, y: middle), end = CGPoint(x: list - 3, y: y(row)), edge = radius + wide / 2 + 1
        var a = Self.facing(mid), p: [CGPoint] = []
        // Where the end comes in sight along the outside, coming from below.
        let drop = end.y - c.y, away = hypot(end.x - c.x, drop)
        func sight(_ far: CGFloat) -> Double { Double(atan2(drop, end.x - c.x) + acos(min(1, far / away))) * 180 / .pi }
        if Self.faces(a) || (drop > 0 && a > 0 && a < sight(edge + 9) + 14) {
            p = Self.curve(Self.point(c, edge, a), Self.point(c, edge + 26, a), CGPoint(x: end.x - 34, y: end.y), end)
            // A row far above or below its slice: the straight way would cut
            // through the ring, so follow the outside until the row is in sight.
            if p.contains(where: { hypot($0.x - c.x, $0.y - c.y) < edge - 0.5 }) {
                let down = Self.point(c, edge, a).y < end.y, far = edge + 4 + 9 * CGFloat(down ? 48 - a : a + 92) / 140
                let to = Double(atan2(end.y - c.y, end.x - c.x)) * 180 / .pi, sight = Double(acos(min(1, far / hypot(end.x - c.x, end.y - c.y)))) * 180 / .pi
                let out = down ? max(a + 4, to - sight) : min(a - 4, to + sight), steps = max(4, Int(abs(out - a) / 3)), turn = out * .pi / 180, way: CGFloat = down ? 1 : -1
                p = (0...steps).map { k in let t = Double(k) / Double(steps); var e = min(1, t * Double(steps) / 4); e = e * e * (3 - 2 * e); return Self.point(c, edge + (far - edge) * e, a + (out - a) * t) }
                let from = p.last!
                p += Self.curve(from, CGPoint(x: from.x - sin(turn) * 20 * way, y: from.y + cos(turn) * 20 * way), CGPoint(x: end.x - 24, y: end.y), end).dropFirst()
            }
        } else {
            if a < 0 { a += 360 }
            let far = edge + (small ? 8 + 4 * CGFloat(n) : 9 + 6 * CGFloat(n))
            // A row lower than the ring's middle: leave the ring where the row
            // comes in sight, not above it and back down.
            let low = drop > 0 ? sight(far) : -8
            let out = max(6 + 12 * Double(n), min(a - 14, low)), steps = max(4, Int((a - out) / 3))
            for k in 0...steps { let t = Double(k) / Double(steps); var e = min(1, t * Double(steps) / 6); e = e * e * (3 - 2 * e); p.append(Self.point(c, edge + (far - edge) * e, a + (out - a) * t)) }
            let from = p.last!, turn = out * .pi / 180
            p += Self.curve(from, CGPoint(x: from.x + sin(turn) * 24, y: from.y - cos(turn) * 24), CGPoint(x: end.x - 30, y: end.y), end).dropFirst()
        }
        return Self.even(p, 56)
    }
    /// The angle of a part of the turn: -90 is the top, 0 faces the list.
    static func facing(_ mid: Double) -> Double { var a = -90 + 360 * mid; while a > 180 { a -= 360 }; return a }
    static func faces(_ a: Double) -> Bool { (-92...48).contains(a) }

    private static func curve(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint) -> [CGPoint] {
        (0...24).map { i in
            let t = CGFloat(i) / 24, v = 1 - t, w = (v * v * v, 3 * v * v * t, 3 * v * t * t, t * t * t)
            return CGPoint(x: w.0 * a.x + w.1 * b.x + w.2 * c.x + w.3 * d.x, y: w.0 * a.y + w.1 * b.y + w.2 * c.y + w.3 * d.y)
        }
    }
    /// The same line with `n` points at equal distances.
    static func even(_ p: [CGPoint], _ n: Int) -> [CGPoint] {
        var at: [CGFloat] = [0]; for i in 1..<p.count { at.append(at[i - 1] + hypot(p[i].x - p[i - 1].x, p[i].y - p[i - 1].y)) }
        var out: [CGPoint] = [], j = 1
        for k in 0..<n {
            let want = at.last! * CGFloat(k) / CGFloat(n - 1)
            while j < p.count - 1, at[j] < want { j += 1 }
            let step = at[j] - at[j - 1], t = step > 0 ? min(1, (want - at[j - 1]) / step) : 1
            out.append(CGPoint(x: p[j - 1].x + (p[j].x - p[j - 1].x) * t, y: p[j - 1].y + (p[j].y - p[j - 1].y) * t))
        }
        return out
    }
}

/// What the stage shows at one moment.
struct TopPicture: Equatable {
    struct Arc: Equatable { var id: String, from: Double, to: Double, color: UInt32, plain: Bool }
    struct Lane: Equatable { var id: String, points: [CGPoint], color: UInt32 }
    struct Side: Equatable { var arcs: [Arc] = [], lanes: [Lane] = [] }
    var layout: TopLayout, cpu = Side(), memory = Side(), lit: String?
    /// Nothing is known yet: two grey rings with a turning light.
    var waits = false

    init(waiting layout: TopLayout) { self.layout = layout; waits = true }
    init(_ f: TopFacts, layout: TopLayout, lit: String?) {
        self.layout = layout; self.lit = lit.flatMap { l in f.rows.contains { $0.id == l } ? l : nil }
        let index = Dictionary(uniqueKeysWithValues: f.rows.enumerated().map { ($1.id, $0) })
        func color(_ r: TopFacts.Row) -> UInt32 { r.stuck ? 0xffb574 : r.slot.map { TopPalette.values[$0 % TopPalette.values.count] } ?? 0x5d7389 }
        func side(_ s: [TopFacts.Slice]) -> Side {
            var out = Side()
            out.arcs = s.map { a in
                switch a.kind { case .app(let id): Arc(id: id, from: a.from, to: a.to, color: color(f.rows[index[id]!]), plain: false)
                case .other: Arc(id: "other", from: a.from, to: a.to, color: 0x5d7389, plain: true); case .free: Arc(id: "free", from: a.from, to: a.to, color: 0x1d2a39, plain: true) }
            }
            // The lines in the order of the list, so the ones around the ring do not cross.
            var around = 0
            for (k, r) in f.rows.enumerated() {
                guard let a = s.first(where: { $0.kind == .app(r.id) }), a.to - a.from > 0.0008 else { continue }
                out.lanes.append(Lane(id: r.id, points: layout.lane(mid: a.mid, row: k, around: around), color: color(r)))
                if !TopLayout.faces(TopLayout.facing(a.mid)) { around += 1 }
            }
            return out
        }
        cpu = side(f.cpuRing); memory = side(f.memoryRing)
    }
}

/// The rings, the lines and the light. Drawn into layers once per reading; the
/// window server moves the rest.
final class TopStageLayers: HaloStage {
    var picture: TopPicture?
    private var placed: TopPicture?
    private let base = CALayer(), dots = CALayer(), back = CALayer(), turning = [CAShapeLayer(), CAShapeLayer()]
    private var arcs: [String: ArcLayer] = [:], lanes: [String: LaneLayer] = [:]
    private static let curve = CAMediaTimingFunction(controlPoints: 1 / 3, 0, 2 / 3, 1)

    override var key: String { picture.map { "\($0.layout) \($0.waits)" } ?? "" }

    /// Takes the stage to a new reading.
    func show(_ p: TopPicture) { let again = picture != p; picture = p; refresh(); if again, placed != p { place(p, glide: true) } }

    override func render(dark: Bool, scale: CGFloat) {
        stage.sublayers = nil; arcs = [:]; lanes = [:]; back.sublayers = nil; base.sublayers = nil; dots.sublayers = nil; placed = nil
        guard let p = picture else { return }
        for l in [back, base, dots] { l.frame = bounds; stage.addSublayer(l) }
        for l in [back, base] { l.shouldRasterize = true; l.rasterizationScale = scale }
        drawStars(); for right in [false, true] { drawHalo(p.layout, right: right, waits: p.waits) }
        if p.waits { drawWaiting(p.layout) } else { place(p, glide: false) }
    }

    override func animate() {
        guard let p = picture else { return }
        for (i, t) in turning.enumerated() { spin(t, p.waits ? 2.4 : i == 0 ? 60 : 75, back: i == 1 && !p.waits) }
        for l in lanes.values { l.run() }
    }
    private func spin(_ l: CALayer, _ time: Double, back: Bool) {
        let a = CABasicAnimation(keyPath: "transform.rotation.z"); a.fromValue = 0; a.toValue = (back ? -2 : 2) * Double.pi; a.duration = time; a.repeatCount = .infinity
        a.isRemovedOnCompletion = false; a.preferredFrameRateRange = time < 10 ? Self.pace : CAFrameRateRange(minimum: 4, maximum: 12, preferred: 8); l.add(a, forKey: "turn")
    }

    // MARK: What stands still

    private func drawStars() {
        for k in 0..<4 {
            let p = CGMutablePath(); for i in stride(from: k, to: 54, by: 4) { let r = 0.5 + CGFloat(i % 3) * 0.3, x = CGFloat(i * 197 % 902) / 902 * bounds.width, y = CGFloat((i * 131 + 40) % 520); if y < bounds.height { p.addEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)) } }
            let l = CAShapeLayer(); l.frame = bounds; l.path = p; l.fillColor = Self.cg(0x9fc4dd, 0.18 + Double(k) * 0.1); back.addSublayer(l)
        }
    }
    private func center(_ l: TopLayout, right: Bool) -> CGPoint { let x = (bounds.width - l.width) / 2; return CGPoint(x: right ? x + l.width - l.ring : x + l.ring, y: l.middle) }

    private func drawHalo(_ l: TopLayout, right: Bool, waits: Bool) {
        let c = center(l, right: right), t = turning[right ? 1 : 0]; t.removeAllAnimations()
        func round(_ r: CGFloat, in box: CGFloat) -> CGPath { CGPath(ellipseIn: CGRect(x: box / 2 - r, y: box / 2 - r, width: 2 * r, height: 2 * r), transform: nil) }
        let j = l.radius + l.wide / 2 + 7, box = 2 * j + 4
        t.fillColor = nil; t.bounds = CGRect(x: 0, y: 0, width: box, height: box); t.position = c
        if waits {
            let p = CGMutablePath(); p.addArc(center: CGPoint(x: box / 2, y: box / 2), radius: l.radius, startAngle: -.pi / 2, endAngle: -.pi / 18, clockwise: false)
            t.path = p; t.strokeColor = Self.cg(0x75ffe4, 0.28); t.lineWidth = l.wide; t.lineDashPattern = nil; dots.addSublayer(t); return
        }
        t.path = round(j, in: box); t.strokeColor = Self.cg(0x75ffe4, 0.5); t.lineWidth = 1; t.lineDashPattern = [0.5, 0.35, 0.12, 0.6].map { NSNumber(value: Double(j) * $0) }; dots.addSublayer(t)
        let i = CAShapeLayer(), r = l.radius - l.wide / 2 - 7; i.frame = bounds; i.fillColor = nil; i.strokeColor = Self.cg(0x75ffe4, 0.35); i.lineWidth = 3; i.lineDashPattern = [1, 5.4]
        i.path = CGPath(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r), transform: nil); back.addSublayer(i)
    }
    private func drawWaiting(_ l: TopLayout) {
        for right in [false, true] { let c = center(l, right: right), s = CAShapeLayer(); s.frame = bounds; s.fillColor = nil; s.strokeColor = Self.cg(0x1d2a39); s.lineWidth = l.wide; s.path = CGPath(ellipseIn: CGRect(x: c.x - l.radius, y: c.y - l.radius, width: 2 * l.radius, height: 2 * l.radius), transform: nil); base.addSublayer(s) }
    }

    // MARK: What changes

    private func place(_ p: TopPicture, glide: Bool) {
        placed = p; guard !p.waits, base.superlayer != nil else { return }
        let glide = glide && running
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        for (side, right) in [(p.cpu, false), (p.memory, true)] {
            let c = center(p.layout, right: right), mark = right ? "m " : "c "
            for old in arcs.keys where old.hasPrefix(mark) && !side.arcs.contains(where: { mark + $0.id == old }) { let l = arcs.removeValue(forKey: old)!; l.leave(glide) }
            for old in lanes.keys where old.hasPrefix(mark) && !side.lanes.contains(where: { mark + $0.id == old }) { let l = lanes.removeValue(forKey: old)!; l.leave(glide) }
            for a in side.arcs {
                let was = arcs[mark + a.id], l = was ?? ArcLayer(a, center: c, radius: p.layout.radius, wide: p.layout.wide, right: right, in: bounds)
                if was == nil { base.addSublayer(l.layer); arcs[mark + a.id] = l }
                l.set(a, dim: p.lit != nil && p.lit != a.id, glide: glide, fresh: was == nil)
            }
            let shift = (bounds.width - p.layout.width) / 2, whole = p.layout.width
            for n in side.lanes {
                let was = lanes[mark + n.id], l = was ?? LaneLayer(gap: right ? 34 : 26, time: right ? 5.5 : 4, in: bounds)
                if was == nil { base.insertSublayer(l.layer, at: 0); dots.addSublayer(l.dots); lanes[mark + n.id] = l; if running { l.run() } }
                l.set(n.points.map { CGPoint(x: shift + (right ? whole - $0.x : $0.x), y: $0.y) }, color: n.color, lit: p.lit.map { $0 == n.id }, glide: glide, fresh: was == nil)
            }
        }
    }

    static func cg(_ v: UInt32, _ alpha: Double = 1) -> CGColor { CGColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: alpha) }

    /// Changes one value, now or slowly.
    static func go(_ l: CALayer, _ key: String, _ to: Any, glide: Bool, time: Double = NetMotion.glide) {
        let from = l.presentation()?.value(forKey: key) ?? l.value(forKey: key)
        l.setValue(to, forKey: key)
        guard glide else { l.removeAnimation(forKey: key); return }
        let a = CABasicAnimation(keyPath: key); a.fromValue = from; a.toValue = to; a.duration = time; a.timingFunction = curve; a.preferredFrameRateRange = pace; l.add(a, forKey: key)
    }
    static func goodbye(_ l: CALayer, _ glide: Bool) {
        guard glide else { l.removeFromSuperlayer(); return }
        go(l, "opacity", 0, glide: true, time: 0.5); DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { l.removeFromSuperlayer() }
    }

    /// One slice: its color with a glow, a dark inner edge and a light outer one.
    @MainActor private final class ArcLayer {
        let layer = CALayer()
        private var parts: [CAShapeLayer] = []
        init(_ a: TopPicture.Arc, center c: CGPoint, radius r: CGFloat, wide w: CGFloat, right: Bool, in frame: CGRect) {
            layer.frame = frame
            func add(_ r: CGFloat, _ w: CGFloat, _ color: CGColor?) -> CAShapeLayer {
                let l = CAShapeLayer(), p = CGMutablePath(); p.addArc(center: c, radius: r, startAngle: -.pi / 2, endAngle: right ? -.pi * 5 / 2 : .pi * 3 / 2, clockwise: right)
                l.frame = frame; l.path = p; l.fillColor = nil; l.strokeColor = color; l.lineWidth = w; layer.addSublayer(l); parts.append(l); return l
            }
            let main = add(r, w, nil)
            if !a.plain { main.shadowRadius = 8; main.shadowOpacity = 0.62; main.shadowOffset = .zero; _ = add(r - w * 0.27, w * 0.46, cg(0x04101c, 0.26)); _ = add(r + w * 0.27, w * 0.13, cg(0xffffff, 0.5)) }
        }
        func set(_ a: TopPicture.Arc, dim: Bool, glide: Bool, fresh: Bool) {
            // A hair between two slices, less for a thin one.
            let gap = min(1.1 / 360, (a.to - a.from) * 0.2), from = a.from + gap, to = max(from, a.to - gap), c = cg(a.color)
            for l in parts {
                if fresh, glide { l.strokeStart = (from + to) / 2; l.strokeEnd = l.strokeStart }
                go(l, "strokeStart", from, glide: glide); go(l, "strokeEnd", to, glide: glide)
            }
            parts[0].strokeColor = c; parts[0].shadowColor = c
            go(layer, "opacity", Float(dim ? 0.22 : 1), glide: glide, time: 0.18)
        }
        func leave(_ glide: Bool) { goodbye(layer, glide) }
    }

    /// One line from a slice to its row, with lights running along it.
    @MainActor private final class LaneLayer {
        let layer = CALayer(), dots = CAShapeLayer(), line = CAShapeLayer(), end = CAShapeLayer(), step: Double, time: Double
        init(gap: Double, time: Double, in frame: CGRect) {
            step = gap + 1; self.time = time * (gap + 1) / 280; layer.frame = frame
            for l in [line, end, dots] { l.frame = frame; l.fillColor = nil; l.lineJoin = .round }
            line.shadowOffset = .zero; line.shadowRadius = 6; line.shadowOpacity = 0.7; layer.addSublayer(line)
            end.path = CGPath(ellipseIn: CGRect(x: -3.2, y: -3.2, width: 6.4, height: 6.4), transform: nil); end.bounds = .zero; end.strokeColor = cg(0x04101c); end.lineWidth = 1; layer.addSublayer(end)
            dots.strokeColor = cg(0xf1fbff, 0.9); dots.lineWidth = 2.4; dots.lineCap = .round; dots.lineDashPattern = [0.01, NSNumber(value: gap + 0.99)]
        }
        func run() {
            let a = CABasicAnimation(keyPath: "lineDashPhase"); a.fromValue = 0; a.toValue = -step; a.duration = time; a.repeatCount = .infinity; a.isRemovedOnCompletion = false; a.preferredFrameRateRange = pace; dots.add(a, forKey: "run")
        }
        func set(_ p: [CGPoint], color: UInt32, lit: Bool?, glide: Bool, fresh: Bool) {
            let path = CGMutablePath(); path.addLines(between: p)
            for l in [line, dots] { if fresh { l.path = path } else { go(l, "path", path, glide: glide) } }
            if fresh { end.position = p.last! } else { go(end, "position", NSValue(point: p.last!), glide: glide) }
            let c = cg(color); line.strokeColor = cg(color, 0.85); line.shadowColor = c; end.fillColor = c; line.lineWidth = lit == true ? 2.2 : 1.5; line.shadowOpacity = lit == true ? 1 : 0.7
            for l in [layer, dots] { if fresh, glide { l.opacity = 0 }; go(l, "opacity", Float(lit == false ? 0.14 : 1), glide: glide, time: fresh ? 0.5 : 0.18) }
        }
        func leave(_ glide: Bool) { goodbye(layer, glide); goodbye(dots, glide) }
    }
}

private struct TopStageDrawing: NSViewRepresentable {
    let picture: TopPicture
    func makeNSView(context: Context) -> TopStageLayers { let v = TopStageLayers(frame: .zero); v.picture = picture; return v }
    func updateNSView(_ v: TopStageLayers, context: Context) { v.show(picture) }
}

/// An app's own icon, or a letter on its color.
struct TopIcon: View {
    let id: String, name: String, path: String, color: Color; var size: CGFloat = 24
    init(_ a: AppUse, color: Color, size: CGFloat = 24) { id = a.id; name = a.name; path = a.path; self.color = color; self.size = size }
    init(id: String, name: String, path: String, color: Color, size: CGFloat = 24) { self.id = id; self.name = name; self.path = path; self.color = color; self.size = size }
    var body: some View {
        Group {
            if let i = NetIcons.icon(NetApp(key: id, name: name, path: path)) { Image(nsImage: i).resizable().interpolation(.high).frame(width: size, height: size) } else {
                Text(verbatim: NetIcon.letters(name).uppercased()).font(.system(size: size * 0.46, weight: .bold)).foregroundStyle(.white).frame(width: size, height: size)
                    .background(LinearGradient(colors: [.white.opacity(0.18), .clear], startPoint: .topLeading, endPoint: .center)).background(color, in: RoundedRectangle(cornerRadius: size * 0.29, style: .continuous))
            }
        }
        .accessibilityHidden(true)
    }
}

/// The two rings with every app joined to both.
struct TopStage: View {
    let facts: TopFacts, width: CGFloat; @Binding var picked: String?
    var quit: () -> Void = {}
    /// The stage does not get lower while someone is looking at it.
    @State private var tall: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var still
    private typealias S = AIStage

    var body: some View {
        let l = TopLayout(width: width, rows: facts.rows.count + 2, tall: tall), lit = picked.flatMap { p in facts.rows.contains { $0.id == p } ? p : nil }, v = TopWords.verdict(facts)
        TopFrame(verdict: v) {
            if let s = facts.stuck {
                Button("Quit it", action: quit).buttonStyle(.pkMain); Button("Show its parts") { picked = s.app }.buttonStyle(.pk)
            }
        } content: {
            ZStack(alignment: .topLeading) {
                TopStageDrawing(picture: TopPicture(facts, layout: l, lit: lit)).frame(width: width, height: l.height)
                ZStack(alignment: .topLeading) {
                    middle("\(Int((facts.share * 100).rounded()))%", "of \(facts.mac.cores) cores", "CPU", l, at: l.ring)
                    middle(facts.mac.total > 0 ? TopWords.whole(facts.mac.used) : "Unknown", facts.mac.total > 0 ? "of \(TopWords.whole(facts.mac.total))" : "", "Memory", l, at: l.width - l.ring)
                    ZStack(alignment: .topLeading) {
                        ForEach(Array(facts.rows.enumerated()), id: \.element.id) { k, r in row(r, l, lit).offset(y: l.y(k) - 16) }
                        rest("Other apps", facts.otherCPU >= 0.5 ? Fmt.cpu(facts.otherCPU) : "0%", TopWords.size(facts.otherMemory), TopPalette.other, l, lit).offset(y: l.y(facts.rows.count) - 16)
                        rest("Free", "", TopWords.size(facts.free), PK.hex(0x33475b), l, lit).offset(y: l.y(facts.rows.count + 1) - 16)
                    }
                    .offset(x: l.list).animation(still || PageDrawing.on ? nil : NetMotion.curve, value: facts.rows.map(\.id))
                }
                .frame(width: l.width, height: l.height, alignment: .topLeading).offset(x: (width - l.width) / 2)
            }
            .frame(width: width, height: l.height, alignment: .topLeading)
            .onExitCommand { picked = nil }.contentShape(Rectangle()).onTapGesture { picked = nil }
            PKFlow(spacing: 26, lines: 4) { ForEach(TopWords.facts(facts), id: \.self) { Text($0) } }.fixedSize(horizontal: width > 480, vertical: true)
                .font(.system(size: 12.5)).foregroundStyle(S.ink2).padding(.top, 8).frame(maxWidth: .infinity)
        }
        .accessibilityElement(children: .contain).accessibilityLabel("What uses the most right now")
        .onChange(of: l.height, initial: true) { _, h in tall = max(tall, h) }
        .onChange(of: width) { tall = 0 }
    }

    private func middle(_ a: String, _ b: String, _ title: String, _ l: TopLayout, at x: CGFloat) -> some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                Text(a).font(.system(size: l.small ? 18 : 24, weight: .bold)).kerning(-0.5).monospacedDigit().foregroundStyle(S.ink).frame(height: l.small ? 22 : 28)
                Text(b).font(.system(size: 12)).foregroundStyle(S.ink2).frame(height: 16)
            }
            .offset(y: l.middle - 24)
            Text(title).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(S.ink).offset(y: l.small ? l.middle + l.radius + 36 : max(0, l.middle - l.radius - l.wide - 34))
        }
        .lineLimit(1).minimumScaleFactor(0.8).frame(width: 140, alignment: .top).offset(x: x - 70).allowsHitTesting(false)
        .accessibilityElement(children: .ignore).accessibilityLabel("\(title): \(a) \(b)")
    }

    private func row(_ r: TopFacts.Row, _ l: TopLayout, _ lit: String?) -> some View {
        let on = lit == r.id, shape = RoundedRectangle(cornerRadius: 9, style: .continuous), color = TopPalette.color(r.slot, stuck: r.stuck), cpu = Fmt.cpu(r.app.cpu), memory = TopWords.size(r.app.memory)
        return Button { picked = on ? nil : r.id } label: {
            HStack(spacing: l.small ? 7 : 9) {
                Text(cpu).fontWeight(.semibold).monospacedDigit().minimumScaleFactor(0.75).frame(width: 43, alignment: .trailing)
                if l.small { dot(color).frame(width: 8) } else { TopIcon(r.app, color: color) }
                Text(verbatim: r.app.name).fontWeight(.medium).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                Text(memory).fontWeight(.semibold).monospacedDigit().fixedSize()
            }
            .font(.system(size: 13)).lineLimit(1).foregroundStyle(r.stuck ? PK.hex(0xffc899) : S.ink)
            .padding(.leading, 1).padding(.trailing, 9).frame(width: l.width - 2 * l.list, height: 32)
            .background(on ? PK.hex(0x75ffe4).opacity(0.12) : .clear, in: shape).overlay(shape.strokeBorder(PK.hex(0x75ffe4).opacity(on ? 0.4 : 0))).contentShape(shape)
        }
        .buttonStyle(TopRowLook()).opacity(lit != nil && !on ? 0.45 : 1).animation(.easeOut(duration: 0.18), value: lit)
        .accessibilityElement(children: .ignore).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityLabel("\(r.app.name): \(cpu) of one core, \(memory)\(r.stuck ? ", seems stuck" : "")").accessibilityHint("Shows its parts").accessibilityAction { picked = on ? nil : r.id }
    }
    private func dot(_ c: Color) -> some View { Circle().fill(c).frame(width: 9, height: 9).overlay(Circle().strokeBorder(.white.opacity(0.18)).padding(-1)) }

    private func rest(_ name: String, _ cpu: String, _ memory: String, _ color: Color, _ l: TopLayout, _ lit: String?) -> some View {
        HStack(spacing: l.small ? 7 : 9) {
            Text(cpu).fontWeight(.semibold).minimumScaleFactor(0.75).frame(width: 43, alignment: .trailing)
            dot(color).frame(width: l.small ? 8 : 24)
            Text(name).frame(maxWidth: .infinity, alignment: .leading); Text(memory).fontWeight(.medium).fixedSize()
        }
        .font(.system(size: 13)).monospacedDigit().lineLimit(1).foregroundStyle(PK.hex(0x8fa6bd)).padding(.leading, 1).padding(.trailing, 9).frame(width: l.width - 2 * l.list, height: 32)
        .opacity(lit == nil ? 1 : 0.45).allowsHitTesting(false).accessibilityElement(children: .combine)
    }
}

private struct TopRowLook: ButtonStyle {
    @State private var over = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.background(PK.hex(0x75ffe4).opacity(c.isPressed ? 0.1 : over ? 0.06 : 0), in: RoundedRectangle(cornerRadius: 9, style: .continuous)).onHover { over = $0 }
    }
}

/// The dark band every state of Top now sits in, with the answer at the top.
struct TopFrame<Buttons: View, Content: View>: View {
    var verdict: TopWords.Verdict, icon: String?
    @ViewBuilder var buttons: Buttons
    @ViewBuilder var content: Content
    init(verdict: TopWords.Verdict, icon: String? = "gauge.with.needle", @ViewBuilder buttons: () -> Buttons, @ViewBuilder content: () -> Content) { self.verdict = verdict; self.icon = icon; self.buttons = buttons(); self.content = content() }

    var body: some View {
        let warn = verdict.warns, tile = RoundedRectangle(cornerRadius: 11, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 14) {
                if let icon {
                    PKIcon(warn ? "exclamationmark.triangle" : icon, size: 19).foregroundStyle(PK.hex(warn ? 0xffc899 : 0x83f5df)).frame(width: 40, height: 40).background(PK.hex(warn ? 0x3a281c : 0x143530), in: tile)
                        .overlay(tile.strokeBorder(PK.hex(warn ? 0xffb574 : 0x75ffe4).opacity(warn ? 0.4 : 0.33)))
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: verdict.title).font(.system(size: 20, weight: .semibold)).kerning(-0.5).foregroundStyle(AIStage.ink).accessibilityAddTraits(.isHeader)
                    Text(verdict.text).font(.system(size: 13)).foregroundStyle(AIStage.ink2)
                    if Buttons.self != EmptyView.self { HStack(spacing: 8) { buttons }.padding(.top, 9).environment(\.colorScheme, .dark) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 22).padding(.bottom, 8)
            content
        }
        .padding(.top, 15).padding(.bottom, 13).frame(maxWidth: .infinity, alignment: .leading).background(TopNight()).topLines()
    }
}

struct TopNight: View {
    var body: some View {
        EllipticalGradient(stops: [.init(color: PK.hex(0x12304a), location: 0), .init(color: PK.hex(0x0b1a27), location: 0.42), .init(color: PK.hex(0x050c15), location: 0.78)], center: UnitPoint(x: 0.5, y: 0.58), startRadiusFraction: 0, endRadiusFraction: 0.82)
    }
}
extension View {
    func topLines() -> some View { overlay(alignment: .top) { PK.hex(0x28506b).frame(height: 1) }.overlay(alignment: .bottom) { PK.hex(0x28506b).frame(height: 1) } }
}

/// The first second, and when macOS does not answer.
struct TopWaiting: View {
    let width: CGFloat
    var body: some View {
        let l = TopLayout(width: width, rows: 8), x = (width - l.width) / 2 + l.list + 18, most = l.width - 2 * l.list - 24
        TopFrame(verdict: .init(title: "Reading what is running", text: "This takes a second or two."), icon: nil) { EmptyView() } content: {
            ZStack(alignment: .topLeading) {
                TopStageDrawing(picture: TopPicture(waiting: l)).frame(width: width, height: l.height)
                ForEach(Array([190, 214, 160, 200, 150, 180].enumerated()), id: \.offset) { k, w in Capsule().fill(PK.hex(0x1d2a39)).frame(width: min(CGFloat(w), most), height: 11).offset(x: x, y: l.middle - 106 + CGFloat(k) * 36) }
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("Reading what is running. This takes a second or two.")
    }
}

struct TopFailed: View {
    let again: () -> Void
    var body: some View {
        VStack(spacing: 10) {
            PKIcon("exclamationmark.triangle", size: 22).foregroundStyle(PK.hex(0xffc899)).frame(width: 46, height: 46).background(PK.hex(0x3a281c), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            Text("Pulse could not read what is running").font(.system(size: 18, weight: .semibold)).foregroundStyle(AIStage.ink).padding(.top, 4).accessibilityAddTraits(.isHeader)
            Text("macOS did not answer. Pulse tries again every few seconds.").foregroundStyle(AIStage.ink2)
            Button("Try again", action: again).buttonStyle(.pkMain).environment(\.colorScheme, .dark)
        }
        .font(.system(size: 13)).multilineTextAlignment(.center).padding(22).frame(maxWidth: .infinity, minHeight: 372).background(TopNight()).topLines()
    }
}
