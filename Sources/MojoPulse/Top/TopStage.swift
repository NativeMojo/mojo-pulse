import AIModel
import AppKit
import SwiftUI

/// The colors of apps on Top now, Earlier and the pinned widgets: the network
/// pages' five, and five more.
enum TopPalette {
    static let values: [UInt32] = [0x3d8fe6, 0x17a98a, 0xa47bf0, 0x4c6fe0, 0xd4688a, 0x8f9b2e, 0xb845b0, 0x4a9e3f, 0x34a3c4, 0x8f4966]
    static let colors = values.map(PK.hex), other = PK.hex(0x5d7389), free = PK.hex(0x1d2a39), stuck = PK.hex(0xffb574)
    static func value(_ r: TopFacts.Row?) -> UInt32 { r?.stuck == true ? 0xffb574 : r?.slot.flatMap { values.indices.contains($0) ? values[$0] : nil } ?? 0x5d7389 }
    static func color(_ slot: Int?, stuck s: Bool = false) -> Color { s ? stuck : slot.flatMap { colors.indices.contains($0) ? colors[$0] : nil } ?? other }
}

/// Where everything on the stage goes: each ring with its list next to it, or
/// above it in a small window. The right half is the left one in a mirror.
/// Plain numbers, so they can be tested.
struct TopLayout: Equatable, Sendable {
    typealias Side = TopFacts.Side
    let width: CGFloat, height: CGFloat, small: Bool
    let radius: CGFloat, wide: CGFloat
    /// The middle of the left ring, and the left list from its head down.
    let ring: CGFloat, middle: CGFloat, list: CGFloat, listWide: CGFloat, top: CGFloat
    /// How high a row of the top five is, and one of the rest.
    let row: CGFloat, low: CGFloat
    /// Rows below the top five, with Other apps and Free.
    let more: Int
    static let head: CGFloat = 25, gap: CGFloat = 9, fewest = 5, most = TopOrder.many - TopOrder.top + 1

    /// `space` is the height there is, and `kept` how much of it the parts of an
    /// app need. `seen` is the place of that app in the lists: it stays in sight.
    init(width room: CGFloat, space: CGFloat = 0, kept: CGFloat = 0, seen: [Int] = []) {
        small = room < 800; width = min(room, 1400); let half = width / 2, five = CGFloat(TopOrder.top)
        if small {
            radius = 52; wide = 16; let out = radius + wide / 2
            list = 14; listWide = half - 22; ring = list + listWide / 2; middle = out + 18; top = middle + out + 44; row = 43; low = 28
        } else {
            radius = min(120, width < 902 ? 78 - (902 - width) * 0.25 : 78 + (width - 902) * 0.117); wide = 24; let out = radius + wide / 2, side = max(5, 14 + (width - 902) * 0.09)
            ring = side + out + 8; list = ring + out + (width < 1000 ? 18 : 34); listWide = half - 14 - list; top = 14
            // Bigger rows only where they leave room for more apps as well.
            let big = width >= 1000 && space >= top + 5 + Self.head + 52 * five + Self.gap + 32 * 7 + 2
            row = big ? 52 : 43; low = big ? 32 : 28; middle = top + 34 + row * five / 2
        }
        let start = top + 5 + Self.head + row * five + Self.gap + 2, low = low
        func fit(_ h: CGFloat) -> Int { min(Self.most, max(Self.fewest, Int((h - start) / low))) }
        let all = fit(space); var n = fit(space - kept)
        for i in seen where i < TopOrder.top + all - 2 { n = max(n, i - TopOrder.top + 3) }
        more = n; height = start + low * CGFloat(n)
    }

    /// How many apps of a list have a row: Other apps needs one, and Free too.
    func shown(_ s: Side) -> Int { TopOrder.top + more - (s == .cpu ? 1 : 2) }
    func center(_ s: Side) -> CGPoint { CGPoint(x: s == .cpu ? ring : width - ring, y: middle) }
    /// Where a list starts. Rows are a little wider than what is in them.
    func listX(_ s: Side) -> CGFloat { s == .cpu ? list : width - list - listWide }
    func rowY(_ k: Int) -> CGFloat { top + Self.head + (k < TopOrder.top ? CGFloat(k) * row : CGFloat(TopOrder.top) * row + Self.gap + CGFloat(k - TopOrder.top) * low) }
    func rowHigh(_ k: Int) -> CGFloat { k < TopOrder.top ? row : low }
    /// The bar of one of the top five: next to the icon, under the name.
    func bar(_ k: Int, _ s: Side) -> CGRect { CGRect(x: listX(s) + 46, y: rowY(k) + (row - 29) / 2 + 22, width: listWide - 54, height: 7) }

    /// The angle of a part of a turn, from the top: to the right for CPU, to the left for memory.
    static func angle(_ part: Double, _ s: Side) -> Double { -.pi / 2 + (s == .cpu ? 2 : -2) * .pi * part }

    /// The app at a point: its slice or its row.
    func hit(_ p: CGPoint, _ f: TopFacts) -> String? {
        for s in Side.allCases {
            let c = center(s), d = hypot(p.x - c.x, p.y - c.y), x = p.x - listX(s), apps = f.list(s)
            if abs(d - radius) <= wide / 2 + 3 {
                var part = Double(atan2(p.y - c.y, p.x - c.x) + .pi / 2) / (2 * .pi) * (s == .cpu ? 1 : -1); part -= part.rounded(.down)
                if case .app(let id)? = f.ring(s).first(where: { part >= $0.from && part < $0.to })?.kind { return id }
                return nil
            }
            if x >= 0, x <= listWide { return (0..<min(shown(s), apps.count)).first { p.y >= rowY($0) && p.y < rowY($0) + rowHigh($0) }.map { apps[$0].id } }
        }
        return nil
    }
}

/// What the stage shows at one moment.
struct TopPicture: Equatable {
    /// What an app's icon is made of.
    struct Face: Equatable { var id: String, name: String, path: String, color: UInt32 }
    struct Arc: Equatable { var id: String, from: Double, to: Double, color: UInt32, face: Face? = nil }
    /// `part` of the biggest one's bar.
    struct Bar: Equatable { var id: String, row: Int, part: Double, color: UInt32 }
    struct Half: Equatable { var arcs: [Arc] = [], bars: [Bar] = [] }
    var layout: TopLayout, halves: [TopFacts.Side: Half] = [:], lit: String?
    /// Nothing is known yet: two grey rings with a turning light.
    var waits = false

    init(waiting layout: TopLayout) { self.layout = layout; waits = true }
    init(_ f: TopFacts, layout: TopLayout, lit: String?) {
        self.layout = layout; self.lit = lit
        for s in TopFacts.Side.allCases {
            let five = f.list(s).prefix(TopOrder.top), most = five.map { TopFacts.amount($0, s) }.max() ?? 0, by = Dictionary(uniqueKeysWithValues: five.map { ($0.id, $0) })
            halves[s] = Half(arcs: f.ring(s).map { a in
                switch a.kind {
                case .app(let id): let c = TopPalette.value(f.row(id)); return Arc(id: id, from: a.from, to: a.to, color: c, face: by[id].map { Face(id: id, name: $0.name, path: $0.path, color: c) })
                case .other: return Arc(id: "other", from: a.from, to: a.to, color: 0x5d7389); case .free: return Arc(id: "free", from: a.from, to: a.to, color: 0x1d2a39)
                }
            }, bars: five.enumerated().map { k, a in Bar(id: a.id, row: k, part: most > 0 ? TopFacts.amount(a, s) / most : 0, color: TopPalette.value(f.row(a.id))) })
        }
    }
}

/// The rings, the icons on them, the bars and the light. Drawn into layers once
/// per reading; the window server moves the rest.
final class TopStageLayers: HaloStage {
    var picture: TopPicture?
    private var placed: TopPicture?
    private let base = CALayer(), front = CALayer(), back = CALayer(), turning = [CAShapeLayer(), CAShapeLayer()]
    private var arcs: [String: ArcLayer] = [:], bars: [String: BarLayer] = [:]
    private static let curve = CAMediaTimingFunction(controlPoints: 1 / 3, 0, 2 / 3, 1)

    override var key: String { picture.map { "\($0.layout) \($0.waits)" } ?? "" }

    /// Takes the stage to a new reading.
    func show(_ p: TopPicture) { let again = picture != p; picture = p; refresh(); if again, placed != p { place(p, glide: true) } }

    override func render(dark: Bool, scale: CGFloat) {
        stage.sublayers = nil; arcs = [:]; bars = [:]; back.sublayers = nil; base.sublayers = nil; front.sublayers = nil; placed = nil
        guard let p = picture else { return }
        for l in [back, base, front] { l.frame = bounds; stage.addSublayer(l) }
        for l in [back, base] { l.shouldRasterize = true; l.rasterizationScale = scale }
        drawStars(); if !p.waits { drawLines(p.layout) }; for s in TopFacts.Side.allCases { drawHalo(p.layout, s, waits: p.waits) }
        if p.waits { drawWaiting(p.layout) } else { place(p, glide: false) }
    }

    override func animate() {
        guard let p = picture else { return }
        for (i, t) in turning.enumerated() { spin(t, p.waits ? 2.4 : i == 0 ? 60 : 75, back: i == 1 && !p.waits) }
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
    private func center(_ l: TopLayout, _ s: TopFacts.Side) -> CGPoint { let c = l.center(s); return CGPoint(x: c.x + (bounds.width - l.width) / 2, y: c.y) }
    /// Between the two halves, and under the top five of each.
    private func drawLines(_ l: TopLayout) {
        let a = CALayer(); a.frame = CGRect(x: (bounds.width / 2).rounded(), y: 12, width: 1, height: max(0, l.height - 14)); a.backgroundColor = Self.cg(0x75ffe4, 0.14); back.addSublayer(a)
        for s in TopFacts.Side.allCases { let b = CALayer(); b.frame = CGRect(x: l.listX(s) + 8 + (bounds.width - l.width) / 2, y: l.rowY(TopOrder.top) - 4, width: l.listWide - 16, height: 1); b.backgroundColor = Self.cg(0x75ffe4, 0.15); back.addSublayer(b) }
    }

    private func drawHalo(_ l: TopLayout, _ s: TopFacts.Side, waits: Bool) {
        let c = center(l, s), t = turning[s == .cpu ? 0 : 1]; t.removeAllAnimations()
        func round(_ r: CGFloat, in box: CGFloat) -> CGPath { CGPath(ellipseIn: CGRect(x: box / 2 - r, y: box / 2 - r, width: 2 * r, height: 2 * r), transform: nil) }
        let j = l.radius + l.wide / 2 + 7, box = 2 * j + 4
        t.fillColor = nil; t.bounds = CGRect(x: 0, y: 0, width: box, height: box); t.position = c
        if waits {
            let p = CGMutablePath(); p.addArc(center: CGPoint(x: box / 2, y: box / 2), radius: l.radius, startAngle: -.pi / 2, endAngle: -.pi / 18, clockwise: false)
            t.path = p; t.strokeColor = Self.cg(0x75ffe4, 0.28); t.lineWidth = l.wide; t.lineDashPattern = nil; front.addSublayer(t); return
        }
        t.path = round(j, in: box); t.strokeColor = Self.cg(0x75ffe4, 0.5); t.lineWidth = 1; t.lineDashPattern = [0.5, 0.35, 0.12, 0.6].map { NSNumber(value: Double(j) * $0) }; front.addSublayer(t)
        let i = CAShapeLayer(), r = l.radius - l.wide / 2 - 7; i.frame = bounds; i.fillColor = nil; i.strokeColor = Self.cg(0x75ffe4, 0.35); i.lineWidth = 3; i.lineDashPattern = [1, 5.4]
        i.path = CGPath(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r), transform: nil); back.addSublayer(i)
    }
    private func drawWaiting(_ l: TopLayout) {
        for side in TopFacts.Side.allCases { let c = center(l, side), s = CAShapeLayer(); s.frame = bounds; s.fillColor = nil; s.strokeColor = Self.cg(0x1d2a39); s.lineWidth = l.wide; s.path = CGPath(ellipseIn: CGRect(x: c.x - l.radius, y: c.y - l.radius, width: 2 * l.radius, height: 2 * l.radius), transform: nil); base.addSublayer(s) }
    }

    // MARK: What changes

    private func place(_ p: TopPicture, glide: Bool) {
        placed = p; guard !p.waits, base.superlayer != nil else { return }
        let glide = glide && running
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        for s in TopFacts.Side.allCases {
            guard let half = p.halves[s] else { continue }
            let c = center(p.layout, s), mark = s == .cpu ? "c " : "m ", shift = (bounds.width - p.layout.width) / 2
            for old in arcs.keys where old.hasPrefix(mark) && !half.arcs.contains(where: { mark + $0.id == old }) { arcs.removeValue(forKey: old)!.leave(glide) }
            for old in bars.keys where old.hasPrefix(mark) && !half.bars.contains(where: { mark + $0.id == old }) { bars.removeValue(forKey: old)!.leave(glide) }
            for a in half.arcs {
                let was = arcs[mark + a.id], l = was ?? ArcLayer(a, center: c, radius: p.layout.radius, wide: p.layout.wide, side: s, in: bounds)
                if was == nil { base.addSublayer(l.layer); front.addSublayer(l.icon); arcs[mark + a.id] = l }
                l.set(a, dim: p.lit != nil && p.lit != a.id, glide: glide, fresh: was == nil, scale: window?.backingScaleFactor ?? 2)
            }
            for b in half.bars {
                let was = bars[mark + b.id], l = was ?? BarLayer(p.layout.bar(0, s).size)
                if was == nil { base.addSublayer(l.layer); bars[mark + b.id] = l }
                l.set(b, at: p.layout.bar(b.row, s).offsetBy(dx: shift, dy: 0).origin, dim: p.lit != nil && p.lit != b.id, glide: glide, fresh: was == nil)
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

    /// One slice: its color with a glow, a dark inner edge and a light outer one,
    /// and the app's icon when there is room for it.
    @MainActor private final class ArcLayer {
        let layer = CALayer(), icon = CALayer()
        private var parts: [CAShapeLayer] = [], pic = CALayer(), face: TopPicture.Face?, has = false
        private let side: TopFacts.Side, radius: CGFloat, size: CGFloat
        init(_ a: TopPicture.Arc, center c: CGPoint, radius r: CGFloat, wide w: CGFloat, side: TopFacts.Side, in frame: CGRect) {
            self.side = side; radius = r; size = w - 3; layer.frame = frame
            func add(_ r: CGFloat, _ w: CGFloat, _ color: CGColor?) -> CAShapeLayer {
                let l = CAShapeLayer(), p = CGMutablePath(); p.addArc(center: c, radius: r, startAngle: TopLayout.angle(0, side), endAngle: TopLayout.angle(1, side), clockwise: side == .memory)
                l.frame = frame; l.path = p; l.fillColor = nil; l.strokeColor = color; l.lineWidth = w; layer.addSublayer(l); parts.append(l); return l
            }
            let main = add(r, w, nil)
            if a.face != nil { main.shadowRadius = 8; main.shadowOpacity = 0.62; main.shadowOffset = .zero; _ = add(r - w * 0.27, w * 0.46, cg(0x04101c, 0.26)); _ = add(r + w * 0.4, w * 0.1, cg(0xffffff, 0.45)) }
            // The icon hangs on a hand that turns with the slice, and turns back itself.
            icon.position = c; icon.opacity = 0; let b = size + 3
            pic.bounds = CGRect(x: 0, y: 0, width: b, height: b); pic.position = CGPoint(x: r, y: 0); pic.backgroundColor = cg(0x04101c, 0.72); pic.cornerRadius = b * 0.28; pic.cornerCurve = .continuous
            let i = CALayer(); i.frame = CGRect(x: 1.5, y: 1.5, width: size, height: size); i.contentsGravity = .resizeAspect; pic.addSublayer(i); icon.addSublayer(pic)
        }
        func set(_ a: TopPicture.Arc, dim: Bool, glide: Bool, fresh: Bool, scale: CGFloat) {
            // A hair between two slices, less for a thin one.
            let gap = min(1.4 / 360, (a.to - a.from) * 0.2), from = a.from + gap, to = max(from, a.to - gap), c = cg(a.color)
            for l in parts {
                if fresh, glide { l.strokeStart = (from + to) / 2; l.strokeEnd = l.strokeStart }
                go(l, "strokeStart", from, glide: glide); go(l, "strokeEnd", to, glide: glide)
            }
            parts[0].strokeColor = c; parts[0].shadowColor = c
            go(layer, "opacity", Float(dim ? 0.24 : 1), glide: glide, time: 0.18)
            guard let f = a.face else { return }
            if f != face { face = f; if let l = pic.sublayers?.first { l.contents = TopFaces.image(f, size: size, scale: scale); l.contentsScale = scale } }
            // One that has its icon keeps it until the slice is clearly too small.
            let long = (a.to - a.from) * 2 * .pi * radius, was = has; has = long > size + (has ? -2 : 2)
            turn(TopLayout.angle((a.from + a.to) / 2, side), glide: glide && was)
            go(icon, "opacity", Float(has ? (dim ? 0.24 : 1) : 0), glide: glide, time: has == was ? 0.18 : 0.5)
        }
        private func turn(_ to: Double, glide: Bool) {
            let key = "transform.rotation.z"
            for (l, v) in [(icon, to), (pic, -to)] {
                var from = (l.presentation()?.value(forKeyPath: key) ?? l.value(forKeyPath: key)) as? Double ?? v; from += 2 * .pi * ((v - from) / (2 * .pi)).rounded()
                l.setValue(v, forKeyPath: key)
                guard glide else { l.removeAnimation(forKey: key); continue }
                let a = CABasicAnimation(keyPath: key); a.fromValue = from; a.toValue = v; a.duration = NetMotion.glide; a.timingFunction = curve; a.preferredFrameRateRange = pace; l.add(a, forKey: key)
            }
        }
        func leave(_ glide: Bool) { goodbye(layer, glide); goodbye(icon, glide) }
    }

    /// How much one of the top five uses, next to the others.
    @MainActor private final class BarLayer {
        let layer = CALayer()
        private let fill = CAShapeLayer(), shine = CAShapeLayer(), size: CGSize
        init(_ s: CGSize) {
            size = s; layer.anchorPoint = .zero; layer.bounds = CGRect(origin: .zero, size: s)
            func line(_ l: CAShapeLayer, _ y: CGFloat, _ w: CGFloat, _ c: CGColor?) { let p = CGMutablePath(), e = w / 2; p.move(to: CGPoint(x: e, y: y)); p.addLine(to: CGPoint(x: s.width - e, y: y)); l.frame = layer.bounds; l.path = p; l.lineWidth = w; l.lineCap = .round; l.strokeColor = c; l.fillColor = nil; layer.addSublayer(l) }
            line(CAShapeLayer(), s.height / 2, s.height, cg(0xffffff, 0.07)); line(fill, s.height / 2, s.height, nil); line(shine, s.height * 0.3, s.height * 0.3, cg(0xffffff, 0.24))
            fill.shadowRadius = 5; fill.shadowOpacity = 0.55; fill.shadowOffset = .zero
        }
        func set(_ b: TopPicture.Bar, at: CGPoint, dim: Bool, glide: Bool, fresh: Bool) {
            // The round ends stick out of the line, so a very small part is a dot.
            let end = max(0.001, (b.part * size.width - size.height) / (size.width - size.height)), c = cg(b.color)
            if fresh { layer.position = at; if glide { layer.opacity = 0; for l in [fill, shine] { l.strokeEnd = 0.001 } } } else { go(layer, "position", NSValue(point: at), glide: glide) }
            for l in [fill, shine] { go(l, "strokeEnd", end, glide: glide) }
            fill.strokeColor = c; fill.shadowColor = c
            go(layer, "opacity", Float(dim ? 0.24 : 1), glide: glide, time: fresh ? 0.5 : 0.18)
        }
        func leave(_ glide: Bool) { goodbye(layer, glide) }
    }
}

/// The icons on the rings as pictures, made once.
@MainActor enum TopFaces {
    private static var kept: [String: CGImage] = [:]
    static func image(_ f: TopPicture.Face, size: CGFloat, scale: CGFloat) -> CGImage? {
        let key = "\(f.id) \(f.color) \(size) \(scale)"; if let i = kept[key] { return i }
        let r = ImageRenderer(content: TopIcon(id: f.id, name: f.name, path: f.path, color: PK.hex(f.color), size: size)); r.scale = scale
        guard let i = r.cgImage else { return nil }
        if kept.count > 200 { kept = [:] }; kept[key] = i; return i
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

/// The two rings, each with its own list: what uses the most CPU, and what uses
/// the most memory. Pointing at an app shows it in all four.
struct TopStage: View {
    let facts: TopFacts, width: CGFloat, space: CGFloat; @Binding var picked: String?
    var quit: () -> Void = {}
    @State private var over: String?
    /// The order from when the pointer came to an app.
    @State private var held: TopFacts?
    /// Where the open app stood in the lists when it was picked. The stage grows for that place once, and its parts below stay where they are.
    @State private var places: [Int] = []
    @Environment(\.accessibilityReduceMotion) private var still
    private typealias S = AIStage
    private typealias Side = TopFacts.Side
    /// The parts of an app under the stage need about this much more than the line that is there otherwise.
    static let parts: CGFloat = 292

    var body: some View {
        let f = held.map(facts.holding) ?? facts, open = picked.flatMap { p in Side.allCases.contains { s in f.list(s).contains { $0.id == p } } ? p : nil }
        let l = TopLayout(width: width, space: space, kept: picked == nil ? 0 : Self.parts, seen: picked == nil ? [] : places)
        let lit = over.flatMap { o in Side.allCases.contains { s in f.list(s).contains { $0.id == o } } ? o : nil } ?? open, app = lit.flatMap { i in f.byCPU.first { $0.id == i } ?? f.byMemory.first { $0.id == i } }
        TopFrame(verdict: TopWords.verdict(facts)) {
            if let s = facts.stuck {
                Button("Quit it", action: quit).buttonStyle(.pkMain); Button("Show its parts") { picked = s.app }.buttonStyle(.pk)
            }
        } content: {
            ZStack(alignment: .topLeading) {
                TopStageDrawing(picture: TopPicture(f, layout: l, lit: lit)).frame(width: width, height: l.height)
                ZStack(alignment: .topLeading) {
                    middle(.cpu, app.map { Fmt.cpu($0.cpu) } ?? "\(Int((f.share * 100).rounded()))%", app?.name ?? "of \(f.mac.cores) cores", l)
                    middle(.memory, app.map { TopWords.size($0.memory) } ?? (f.mac.total > 0 ? TopWords.whole(f.mac.used) : "Unknown"), app?.name ?? (f.mac.total > 0 ? "of \(TopWords.whole(f.mac.total))" : ""), l)
                    under(.cpu, [TopWords.shown(f)], .normal, l); under(.memory, TopWords.memory(f, short: l.small), f.mac.pressure, l)
                    list(.cpu, "Most CPU", "of one core", f, l, lit); list(.memory, "Most memory", "", f, l, lit)
                }
                .frame(width: l.width, height: l.height, alignment: .topLeading).offset(x: (width - l.width) / 2)
            }
            .frame(width: width, height: l.height, alignment: .topLeading).contentShape(Rectangle())
            .onContinuousHover { p in
                let now: String? = if case .active(let at) = p { l.hit(CGPoint(x: at.x - (width - l.width) / 2, y: at.y), f) } else { nil }
                if now != over { over = now }
                if now == nil { if held != nil { held = nil } } else if held == nil { held = facts }
            }
            .onExitCommand { picked = nil }
            .onChange(of: picked, initial: true) { places = picked.map { o in Side.allCases.compactMap { s in f.list(s).firstIndex { $0.id == o } } } ?? [] }
            .onTapGesture { at in let a = l.hit(CGPoint(x: at.x - (width - l.width) / 2, y: at.y), f); picked = a == picked ? nil : a }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("What uses the most right now")
        #if DEBUG
        .onAppear { over = TopSamples.over }
        #endif
    }

    private func middle(_ s: Side, _ a: String, _ b: String, _ l: TopLayout) -> some View {
        let wide = (l.radius - l.wide / 2) * 2 - 16
        return VStack(spacing: 0) {
            Text(a).font(.system(size: l.small ? 19 : 24, weight: .bold)).kerning(-0.5).monospacedDigit().foregroundStyle(S.ink).frame(height: 28)
            Text(verbatim: b).font(.system(size: 12)).foregroundStyle(S.ink2).truncationMode(.tail).frame(height: 16)
        }
        .lineLimit(1).minimumScaleFactor(0.8).frame(width: wide).offset(x: l.center(s).x - wide / 2, y: l.middle - 23).allowsHitTesting(false)
        .accessibilityElement(children: .ignore).accessibilityLabel("\(s == .cpu ? "CPU" : "Memory"): \(a) \(b)")
    }

    private func under(_ s: Side, _ lines: [String], _ p: MemoryPressure, _ l: TopLayout) -> some View {
        let wide = l.small ? l.listWide : 190
        return VStack(spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { k, t in Text(t).fontWeight(k == 0 && p != .normal ? .semibold : .regular).foregroundStyle(k == 0 && p != .normal ? PK.hex(0xffc899) : S.ink2).frame(height: 19) }
        }
        .font(.system(size: 12.5)).lineLimit(1).minimumScaleFactor(0.8).frame(width: wide).offset(x: l.center(s).x - wide / 2, y: l.middle + l.radius + l.wide / 2 + (l.small ? 13 : 16)).allowsHitTesting(false)
    }

    private func list(_ s: Side, _ title: String, _ unit: String, _ f: TopFacts, _ l: TopLayout, _ lit: String?) -> some View {
        let n = l.shown(s), apps = f.list(s).prefix(n)
        return ZStack(alignment: .topLeading) {
            HStack(alignment: .firstTextBaseline, spacing: 8) { Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(S.ink).accessibilityAddTraits(.isHeader); Spacer(minLength: 0); Text(unit).font(.system(size: 12)).foregroundStyle(PK.hex(0x8fa6bd)) }
                .lineLimit(1).padding(.horizontal, 8).frame(height: 20).offset(y: l.top).allowsHitTesting(false)
            ForEach(Array(apps.enumerated()), id: \.element.id) { k, a in row(a, k, s, f.row(a.id), l, lit).offset(y: l.rowY(k)) }
            rest("Other apps", TopWords.amount(f.other(s, after: n), s), TopPalette.other, l, lit).offset(y: l.rowY(apps.count < TopOrder.top ? TopOrder.top : apps.count))
            if s == .memory { rest("Free", TopWords.whole(f.free), PK.hex(0x33475b), l, lit).offset(y: l.rowY(max(TopOrder.top, apps.count) + 1)) }
        }
        .frame(width: l.listWide, height: l.height, alignment: .topLeading).offset(x: l.listX(s))
        .animation(still || PageDrawing.on ? nil : NetMotion.curve, value: apps.map(\.id))
        .accessibilityElement(children: .contain).accessibilityLabel(title)
    }

    private func row(_ a: AppUse, _ k: Int, _ s: Side, _ r: TopFacts.Row?, _ l: TopLayout, _ lit: String?) -> some View {
        let on = lit == a.id, five = k < TopOrder.top, stuck = r?.stuck == true, shape = RoundedRectangle(cornerRadius: five ? 10 : 9, style: .continuous), color = TopPalette.color(r?.slot, stuck: stuck)
        let value = s == .cpu ? Fmt.cpu(a.cpu) : TopWords.size(a.memory), ink = stuck ? PK.hex(0xffc899) : five ? S.ink : S.ink2
        return Button { picked = picked == a.id ? nil : a.id } label: {
            HStack(spacing: 10) {
                TopIcon(a, color: color, size: five ? 28 : 20).frame(width: 28)
                HStack(spacing: 8) {
                    Text(verbatim: a.name).fontWeight(five ? .medium : .regular).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                    Text(value).fontWeight(.semibold).monospacedDigit().fixedSize()
                }
                // The bar of the top five is below, on the stage.
                .frame(height: five ? 29 : nil, alignment: .top)
            }
            .font(.system(size: 13)).lineLimit(1).foregroundStyle(ink).padding(.horizontal, 8).frame(width: l.listWide, height: l.rowHigh(k))
            .background(on ? PK.hex(0x75ffe4).opacity(0.12) : .clear, in: shape).overlay(shape.strokeBorder(PK.hex(0x75ffe4).opacity(on ? 0.4 : 0))).contentShape(shape)
        }
        .buttonStyle(TopRowLook()).opacity(lit != nil && !on ? 0.24 : 1).animation(.easeOut(duration: 0.18), value: lit)
        .accessibilityElement(children: .ignore).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityLabel("\(a.name): \(value)\(s == .cpu ? " of one core" : "")\(stuck ? ", seems stuck" : "")").accessibilityHint("Shows its parts").accessibilityAction { picked = picked == a.id ? nil : a.id }
    }

    private func rest(_ name: String, _ value: String, _ color: Color, _ l: TopLayout, _ lit: String?) -> some View {
        HStack(spacing: 10) {
            Circle().fill(color).frame(width: 10, height: 10).overlay(Circle().strokeBorder(.white.opacity(0.18)).padding(-1)).frame(width: 28)
            Text(name).frame(maxWidth: .infinity, alignment: .leading); Text(value).fontWeight(.semibold).fixedSize()
        }
        .font(.system(size: 13)).monospacedDigit().lineLimit(1).foregroundStyle(PK.hex(0x8fa6bd)).padding(.horizontal, 8).frame(width: l.listWide, height: l.low)
        .opacity(lit == nil ? 1 : 0.24).animation(.easeOut(duration: 0.18), value: lit).allowsHitTesting(false).accessibilityElement(children: .combine)
    }
}

private struct TopRowLook: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View { c.label.background(PK.hex(0x75ffe4).opacity(c.isPressed ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 10, style: .continuous)) }
}

/// The dark band every state of Top now sits in, with the answer at the top.
struct TopFrame<Buttons: View, Content: View>: View {
    /// The answer and the edges, around what is on the stage.
    static var over: CGFloat { 76 }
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
                    Text(verbatim: verdict.title).font(.system(size: 20, weight: .semibold)).kerning(-0.5).foregroundStyle(warn ? PK.hex(0xffc899) : AIStage.ink).accessibilityAddTraits(.isHeader)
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
    let width: CGFloat, space: CGFloat
    var body: some View {
        let l = TopLayout(width: width, space: space)
        TopFrame(verdict: .init(title: "Reading what is running", text: "This takes a second or two.")) { EmptyView() } content: {
            ZStack(alignment: .topLeading) {
                TopStageDrawing(picture: TopPicture(waiting: l)).frame(width: width, height: l.height)
                ForEach(TopFacts.Side.allCases, id: \.self) { s in
                    ForEach(Array([0.92, 0.78, 0.6, 0.7, 0.46].enumerated()), id: \.offset) { k, w in
                        let b = l.bar(k, s)
                        ZStack(alignment: .topLeading) {
                            RoundedRectangle(cornerRadius: 7, style: .continuous).fill(PK.hex(0x1d2a39)).frame(width: 28, height: 28)
                            Capsule().fill(PK.hex(0x1d2a39)).frame(width: b.width * w, height: 9).offset(x: 38, y: 4); Capsule().fill(.white.opacity(0.05)).frame(width: b.width, height: 7).offset(x: 38, y: 22)
                        }
                        .offset(x: b.minX - 38 + (width - l.width) / 2, y: b.minY - 22)
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("Reading what is running. This takes a second or two.")
    }
}

struct TopFailed: View {
    let width: CGFloat, space: CGFloat, again: () -> Void
    var body: some View {
        VStack(spacing: 10) {
            PKIcon("exclamationmark.triangle", size: 22).foregroundStyle(PK.hex(0xffc899)).frame(width: 46, height: 46).background(PK.hex(0x3a281c), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            Text("Pulse could not read what is running").font(.system(size: 18, weight: .semibold)).foregroundStyle(AIStage.ink).padding(.top, 4).accessibilityAddTraits(.isHeader)
            Text("macOS did not answer. Pulse tries again every few seconds.").foregroundStyle(AIStage.ink2)
            Button("Try again", action: again).buttonStyle(.pkMain).environment(\.colorScheme, .dark)
        }
        .font(.system(size: 13)).multilineTextAlignment(.center).padding(22).frame(maxWidth: .infinity, minHeight: TopLayout(width: width, space: space).height + TopFrame<EmptyView, EmptyView>.over).background(TopNight()).topLines()
    }
}
