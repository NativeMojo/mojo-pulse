import SwiftUI

/// A live 3D view: where its camera is, what it draws, and what can be clicked.
protocol Scene3D: Equatable {
    var yaw: Double { get }
    func lens(_ size: CGSize, yaw: Double) -> Lens
    @MainActor func draw(_ b: inout Brush)
    /// Where each thing is on the screen now.
    func targets(_ lens: Lens, _ time: Double) -> [(id: String, box: CGRect)]
    var spoken: [(id: String, name: String, sub: String)] { get }
}

/// One device in a view.
struct Spot3D: Equatable, Identifiable {
    enum Tone: Equatable { case calm, fresh, warm, gray }
    var id: String, picture: String, angle: Double, radius: Double, size: Double, name: String, sub = "", tone = Tone.calm
    /// How much it moves now, 0 to 3. `off` was not here, `outside` is not inside the circle of trust.
    var checked = false, flow = 0.0, off = false, outside = false, picked = false
    /// In the signal field: how strong it is, how wide its hill is, how quickly it beats.
    var height = 0.0, width = 0.105, beat = 2.6
    var x: Double { cos(angle) * radius }
    var z: Double { sin(angle) * radius }
    var light: StageTone { switch tone { case .calm: Beam3D.edge; case .fresh: Beam3D.ice; case .warm: Beam3D.amber; case .gray: Beam3D.gray } }
}

/// People and things nobody follows: only a light.
struct Dot3D: Equatable { var angle: Double, radius: Double, high: Double
    var x: Double { cos(angle) * radius }
    var z: Double { sin(angle) * radius }
}

extension Brush {
    func name(_ s: Spot3D, _ p: CGPoint) {
        guard !s.name.isEmpty else { return }
        s.tone == .warm ? label(p, s.name, s.sub, tone: PK.hex(0xffd9b8), tone2: PK.hex(0xffc899)) : label(p, s.name, s.sub, tone2: s.tone == .fresh ? PK.hex(0xa9cfff) : PK.hex(0xb7c8da), check: s.checked, opacity: s.off ? 0.55 : 1)
    }
}

// MARK: - The circle of trust

/// A ball of small triangles. Only its upper half is used, as a dome.
enum Shell3D {
    typealias P = SIMD3<Double>
    static let all: (points: [P], faces: [SIMD3<Int>], edges: [SIMD2<Int>]) = {
        let g = 1.6180339
        var v: [P] = [P(-1, g, 0), P(1, g, 0), P(-1, -g, 0), P(1, -g, 0), P(0, -1, g), P(0, 1, g), P(0, -1, -g), P(0, 1, -g), P(g, 0, -1), P(g, 0, 1), P(-g, 0, -1), P(-g, 0, 1)].map(unit)
        var f: [SIMD3<Int>] = [[0, 11, 5], [0, 5, 1], [0, 1, 7], [0, 7, 10], [0, 10, 11], [1, 5, 9], [5, 11, 4], [11, 10, 2], [10, 7, 6], [7, 1, 8], [3, 9, 4], [3, 4, 2], [3, 2, 6], [3, 6, 8], [3, 8, 9], [4, 9, 5], [2, 4, 11], [6, 2, 10], [8, 6, 7], [9, 8, 1]]
        for _ in 0..<2 {
            var had: [SIMD2<Int>: Int] = [:], next: [SIMD3<Int>] = []
            func mid(_ a: Int, _ b: Int) -> Int { let k = SIMD2(min(a, b), max(a, b)); if let i = had[k] { return i }; v.append(unit(v[a] + v[b])); had[k] = v.count - 1; return v.count - 1 }
            for t in f { let i = mid(t.x, t.y), j = mid(t.y, t.z), k = mid(t.z, t.x); next += [[t.x, i, k], [t.y, j, i], [t.z, k, j], [i, j, k]] }
            f = next
        }
        var edges: [SIMD2<Int>] = [], had: Set<SIMD2<Int>> = []
        for t in f { for (a, b) in [(t.x, t.y), (t.y, t.z), (t.z, t.x)] { let k = SIMD2(min(a, b), max(a, b)); if v[a].y > -0.06, v[b].y > -0.06, had.insert(k).inserted { edges.append(k) } } }
        return (v, f.filter { t in [t.x, t.y, t.z].allSatisfy { v[$0].y >= -0.06 } }, edges)
    }()
    static func unit(_ p: P) -> P { p / (p * p).sum().squareRoot() }
}

struct DomeScene: Scene3D {
    var spots: [Spot3D] = [], crowd: [Dot3D] = []
    /// The middle of the floor, as a share of the picture.
    var middle = UnitPoint(x: 0.504, y: 0.565), scale = 0.283, tallest = 0.355
    var pitch = 0.47, yaw = 0.12, dome = 1.32, tall = 0.92, rings = [0.60, 0.98], mac = 0.8
    /// Where the circle is broken: the direction of whoever came through.
    var hole: SIMD3<Double>?
    var asleep = false, tight = false, macName = "This Mac", macSub = ""

    func lens(_ s: CGSize, yaw: Double) -> Lens { Lens(yaw: yaw, pitch: pitch, center: CGPoint(x: s.width * middle.x, y: s.height * middle.y), scale: min(s.width * scale, s.height * tallest)) }
    private var tone: StageTone { asleep ? Beam3D.gray : tight ? Beam3D.ice : Beam3D.aqua }
    private func side(_ s: Spot3D, _ l: Lens, _ k: Double) -> Double { s.size * k * l.scale / 255 }

    func targets(_ l: Lens, _ time: Double) -> [(id: String, box: CGRect)] {
        spots.filter { !$0.id.isEmpty }.map { s in let q = l.at(s.x, 0, s.z), w = side(s, l, q.size); return (s.id, CGRect(x: q.p.x - w * 0.45, y: q.p.y - w * 0.8, width: w * 0.9, height: w * 0.8 + 38)) }
    }
    var spoken: [(id: String, name: String, sub: String)] { spots.filter { !$0.id.isEmpty }.map { ($0.id, $0.name, $0.sub) } }

    @MainActor func draw(_ b: inout Brush) {
        let l = b.lens, hole = hole.map(Shell3D.unit)
        asleep ? b.sky(0x101d29, 0x091420) : b.sky()
        floor(&b)
        for d in crowd { let q = l.at(d.x, 0.015, d.z); b.spark(Beam3D.pale, q.p, (2.6 + d.high * 2) * q.size, 0.3 + d.high * 0.35) }
        let points = place(l, hole)
        shell(&b, points, hole, front: false)
        let edge = b.ring(dome); b.glow(edge, tone, 0.16, 9); b.glow(edge, tone, 0.8, 1.5)
        for r in rings { b.light.stroke(b.ring(r), with: .color(tone.color.opacity(0.5)), style: StrokeStyle(lineWidth: 1.1, dash: [2, 7], dashPhase: -b.time * 5)) }
        let all = spots.enumerated().map { (i: $0.offset, s: $0.element, q: l.at($0.element.x, 0, $0.element.z)) }.sorted { $0.q.near < $1.q.near }, m = l.at(0, 0, 0)
        for e in all where e.s.flow > 0 && !e.s.off {
            let warm = e.s.tone == .warm, h = warm ? 0.34 : 0.2, f = e.s.flow
            b.beam((0...34).map { let u = Double($0) / 34; return l.at(e.s.x * u, 0.1 + sin(u * .pi) * h, e.s.z * u).p }, warm ? Beam3D.amber : e.i % 2 == 1 ? Beam3D.ice : Beam3D.aqua, back: warm ? Beam3D.red : Beam3D.lilac,
                   width: 1 + f * 0.5, sparks: Int((3 + f * 3).rounded()), speed: 0.16 + f * 0.03, size: 4 + f, seed: Double(e.i))
        }
        var done = false
        for e in all { if !done, e.q.near > m.near { machine(&b, m); done = true }; if !e.s.outside { device(&b, e.i, e.s, e.q) } }
        if !done { machine(&b, m) }
        shell(&b, points, hole, front: true)
        for e in all where e.s.outside { device(&b, e.i, e.s, e.q) }
        for e in all { b.name(e.s, CGPoint(x: e.q.p.x, y: e.q.p.y + 20 * e.q.size)) }
        if !macName.isEmpty { b.label(CGPoint(x: m.p.x, y: m.p.y + 24), macName, macSub) }
    }

    @MainActor private func machine(_ b: inout Brush, _ m: Lens.Spot) {
        let s = mac * b.lens.scale; b.platform(0, 0, 0.15, tone, asleep ? 0.5 : 1, cone: 0.16)
        let y = m.p.y - s * 0.27; if !asleep { b.spark(Beam3D.ice, CGPoint(x: m.p.x, y: y), s * 0.62, 0.28, core: false, over: true) }
        b.mac(asleep: asleep, CGPoint(x: m.p.x, y: y), s)
    }
    @MainActor private func device(_ b: inout Brush, _ i: Int, _ s: Spot3D, _ q: Lens.Spot) {
        let w = side(s, b.lens, q.size); b.platform(s.x, s.z, 0.085, s.light, s.off ? 0.3 : 1, cone: 0.1); if s.picked { b.call(s.x, s.z, s.light) }
        b.picture(DevicePictures.device(s.picture), b.turn(Double(i)), CGPoint(x: q.p.x, y: q.p.y - w * 0.4 + sin(b.time * 0.9 + Double(i) * 1.7) * 2), w, s.off ? 0.22 : 1)
    }

    @MainActor private func floor(_ b: inout Brush) {
        for r in 1...9 { b.glow(b.ring(Double(r) * 0.24), tone, 0.13 * (1 - Double(r) / 10.5), 0.8) }
        for i in 0..<24 {
            let a = Double(i) / 24 * 2 * .pi, p = b.lens.at(cos(a) * 0.24, 0, sin(a) * 0.24).p, q = b.lens.at(cos(a) * 2, 0, sin(a) * 2).p; var s = Path(); s.move(to: p); s.addLine(to: q)
            b.light.stroke(s, with: .linearGradient(Gradient(colors: [tone.color.opacity(0.1), tone.color.opacity(0)]), startPoint: p, endPoint: q), lineWidth: 1)
        }
    }

    private func place(_ l: Lens, _ hole: SIMD3<Double>?) -> [(p: CGPoint, hot: Double)] {
        Shell3D.all.points.map { v in
            let k = hole.map { max(0, 1 - acos(min(1, max(-1, (v * $0).sum()))) / 0.52) } ?? 0, m = 1 + k * k * 0.16
            return (l.at(v.x * dome * m, max(0, v.y) * tall * m, v.z * dome * m).p, k)
        }
    }

    @MainActor private func shell(_ b: inout Brush, _ w: [(p: CGPoint, hot: Double)], _ hole: SIMD3<Double>?, front: Bool) {
        let l = b.lens, v = Shell3D.all.points, t = b.time, pulse = asleep ? 9 : t.truncatingRemainder(dividingBy: 6) / 6 * 1.5 - 0.2, cy = cos(l.yaw), sy = sin(l.yaw), cp = cos(l.pitch), sp = sin(l.pitch)
        if front, !asleep { sheen(&b) }
        if hole != nil {
            for f in Shell3D.all.faces {
                let h = (w[f.x].hot + w[f.y].hot + w[f.z].hot) / 3; if h < 0.12 { continue }
                let n = v[f.x] + v[f.y] + v[f.z]; if (n.y * sp + (-n.x * sy + n.z * cy) * cp > 0) != front { continue }
                var p = Path(); p.addLines([w[f.x].p, w[f.y].p, w[f.z].p]); p.closeSubpath(); b.light.fill(p, with: .color(Beam3D.amber.color.opacity(h * h * (0.34 + 0.16 * sin(t * 3 + Double(f.x))))))
            }
        }
        // Lines that are equally bright are drawn in one go.
        var lots = [Path](repeating: Path(), count: 20)
        for e in Shell3D.all.edges {
            let n = (v[e.x] + v[e.y]) / 2, face = n.y * sp + (-n.x * sy + n.z * cy) * cp; if (face > 0) != front { continue }
            let rim = pow(1 - min(1, abs(face)), 2.4), hot = (w[e.x].hot + w[e.y].hot) / 2, wave = max(0, 1 - abs(n.y - pulse) / 0.1)
            var o = (front ? 0.13 : 0.07) + rim * (front ? 0.62 : 0.34) + wave * 0.4; o = o * (1 - hot * 0.3) + hot * 0.75
            let k = min(9, Int((o * 11).rounded())) + (hot > 0.08 ? 10 : 0); lots[k].move(to: w[e.x].p); lots[k].addLine(to: w[e.y].p)
        }
        let colors = asleep ? [PK.hex(0x5d7a90), PK.hex(0x5d7a90)] : [Beam3D.aqua.color, Beam3D.ice.color, Beam3D.lilac.color], r = dome * l.scale
        for (k, p) in lots.enumerated() where !p.isEmpty {
            var c = b.light; c.opacity = min(1, (Double(k % 10) + 0.35) / 11)
            c.stroke(p, with: k > 9 ? .color(Beam3D.amber.color) : .linearGradient(Gradient(colors: colors), startPoint: CGPoint(x: l.center.x - r, y: 0), endPoint: CGPoint(x: l.center.x + r, y: 0)), lineWidth: k > 9 ? 1.5 : 1)
        }
        guard front, !asleep else { return }
        for (i, p) in w.enumerated() where v[i].y >= 0 {
            let wave = max(0, 1 - abs(v[i].y - pulse) / 0.12)
            p.hot > 0.1 ? b.spark(Beam3D.amber, p.p, 3 + p.hot * 5, 0.4 + p.hot * 0.5) : b.spark(Beam3D.edge, p.p, 2.2 + wave * 3, 0.22 + wave * 0.6)
        }
        guard let h = hole else { return }
        // Waves that spread over the dome from where it was broken.
        let u = Shell3D.unit(SIMD3(h.z, 0, -h.x)), q = SIMD3(h.y * u.z - h.z * u.y, h.z * u.x - h.x * u.z, h.x * u.y - h.y * u.x)
        for k in 0..<4 {
            let f = (t * 0.35 + Double(k) / 4).truncatingRemainder(dividingBy: 1), r = 0.06 + f * 0.5; var p = Path()
            for i in 0...48 {
                let a = Double(i) / 48 * 2 * .pi, n = Shell3D.unit(h + (u * cos(a) + q * sin(a)) * r), e = 1 + pow(max(0, 1 - r / 0.52), 2) * 0.16, s = l.at(n.x * dome * e, max(0, n.y) * tall * e, n.z * dome * e).p
                i == 0 ? p.move(to: s) : p.addLine(to: s)
            }
            b.glow(p, Beam3D.amber, (1 - f) * 0.85, 1.6)
        }
    }

    /// The soft edge of the glass.
    @MainActor private func sheen(_ b: inout Brush) {
        let l = b.lens, c = l.at(0, 0, 0).p, rx = dome * l.scale * 1.035, top = (c.y - l.at(0, tall, 0).p.y) * 1.1
        var g = b.light; g.translateBy(x: c.x, y: c.y); g.scaleBy(x: 1, y: top / rx)
        let box = CGRect(x: -rx, y: -rx, width: 2 * rx, height: 2 * rx)
        g.clipToLayer { $0.fill(Path(box), with: .linearGradient(Gradient(stops: [.init(color: .black, location: 0), .init(color: .black.opacity(0.8), location: 0.31), .init(color: .clear, location: 0.88)]), startPoint: CGPoint(x: 0, y: -rx), endPoint: .zero)) }
        g.fill(Path(ellipseIn: CGRect(x: -rx, y: -rx, width: 2 * rx, height: 2 * rx)), with: .radialGradient(Gradient(stops: [.init(color: tone.color.opacity(0), location: 0.7), .init(color: tone.color.opacity(0.15), location: 0.982), .init(color: tone.color.opacity(0), location: 1)]), center: .zero, startRadius: 0, endRadius: rx))
    }
}

// MARK: - The signal field

/// Every hill is one device. It is as high as the device is strong.
struct FieldScene: Scene3D {
    var spots: [Spot3D] = [], crowd: [Dot3D] = []
    var middle = UnitPoint(x: 0.5, y: 0.545), scale = 0.30, tallest = 0.375, pitch = 0.50, yaw = 0.0, mac = 0.65
    var rings: [(r: Double, name: String, at: Double)] = [(0.70, "Arm\u{2019}s reach", 1.45), (1.08, "Same room", 1.5), (1.46, "", 0.95)]
    var deep = 1.55, wide = 2.8, lines = 54, points = 150
    var asleep = false, macName = "This Mac"
    static func == (a: FieldScene, b: FieldScene) -> Bool { a.spots == b.spots && a.crowd == b.crowd && a.asleep == b.asleep && a.macName == b.macName && a.middle == b.middle && a.scale == b.scale && a.rings.count == b.rings.count }

    func lens(_ s: CGSize, yaw: Double) -> Lens { Lens(yaw: yaw, pitch: pitch, center: CGPoint(x: s.width * middle.x, y: s.height * middle.y), scale: min(s.width * scale, s.height * tallest)) }
    private func side(_ s: Spot3D, _ l: Lens, _ k: Double) -> Double { s.size * k * l.scale / 270 }
    func targets(_ l: Lens, _ time: Double) -> [(id: String, box: CGRect)] {
        spots.filter { !$0.id.isEmpty }.map { s in let q = l.at(s.x, s.height, s.z), w = side(s, l, q.size); return (s.id, CGRect(x: q.p.x - w * 0.45, y: q.p.y - w, width: w * 0.9, height: w + 40)) }
    }
    var spoken: [(id: String, name: String, sub: String)] { spots.filter { !$0.id.isEmpty }.map { ($0.id, $0.name, $0.sub) } }

    private struct Hill { var x: Double, z: Double, h: Double, fall: Double, near: Double, warm: Bool, wave: Double?, reach: Double }

    /// How high the ground is here, and how much of that is a warning.
    private static func height(_ hills: [Hill], _ x: Double, _ z: Double, _ t: Double) -> (h: Double, hot: Double) {
        var h = 0.012 * sin(x * 9 + t * 0.9) * cos(z * 11 - t * 0.7), hot = 0.0
        for d in hills {
            let dx = x - d.x, dz = z - d.z, q = dx * dx + dz * dz; if q > d.reach { continue }
            if q < d.near { let e = d.h * exp(-q * d.fall); h += e; if d.warm { hot += e } }
            if let u = d.wave { let f = q.squareRoot() - u * 0.55; if abs(f) < 0.09 { let w = cos(f * 34) * exp(-f * f * 700) * (1 - u) * (1 - u) * d.h * 0.34; h += w; if d.warm { hot += abs(w) } } }
        }
        let m = x * x + z * z; if m < 0.08 { h += 0.1 * exp(-m / 0.012) }
        return (h, hot)
    }

    private static let colors = [StageTone(0x2b6f80), StageTone(0x3fa9ac), StageTone(0x5df0d8), StageTone(0x74cdf5), StageTone(0x8aa8ff), StageTone(0xc9a9ff), StageTone(0xb8764a), StageTone(0xff9d5c), StageTone(0xffb884), StageTone(0xffe0c4)].map(\.color)
    private static let strong = [0.62, 0.85, 1, 1, 1, 1, 0.75, 1, 1, 1], sleepy = StageTone(0x4d6579).color
    private static func step(_ h: Double, _ hot: Double) -> Int { hot > 0.045 && hot > h * 0.5 ? 6 + min(3, Int(hot * 9)) : min(5, max(0, Int(h * 14))) }

    @MainActor func draw(_ b: inout Brush) {
        let l = b.lens, t = b.time, c = cos(l.yaw), s = sin(l.yaw)
        asleep ? b.sky(0x101d29, 0x091420) : b.sky(0x0a2333)
        var hills = spots.enumerated().map { i, d -> Hill in
            let beat = (t + Double(i) * 0.77).truncatingRemainder(dividingBy: d.beat) / d.beat
            return Hill(x: d.x, z: d.z, h: d.height, fall: 1 / (2 * d.width * d.width), near: 14 * d.width * d.width, warm: d.tone == .warm, wave: beat, reach: 0.41)
        }
        hills += crowd.map { Hill(x: $0.x, z: $0.z, h: $0.high, fall: 200, near: 0.035, warm: false, wave: nil, reach: 0.035) }
        let m = l.at(0, 0.1, 0), size = mac * l.scale
        let todo = spots.enumerated().map { (i: $0.offset, s: $0.element, q: l.at($0.element.x, $0.element.height, $0.element.z), near: l.at($0.element.x, 0, $0.element.z).near) }.sorted { $0.near < $1.near }
        var dots: [(x: Double, z: Double, near: Double, big: Bool)] = crowd.map { ($0.x, $0.z, l.at($0.x, 0, $0.z).near, true) }
        for r in rings { for i in 0..<150 { let a = Double(i) / 150 * 2 * .pi, x = cos(a) * r.r, z = sin(a) * r.r; dots.append((x, z, l.at(x, 0, z).near, false)) } }
        dots.sort { $0.near < $1.near }
        var done = false, n = 0, dn = 0
        func machine() { let p = CGPoint(x: m.p.x, y: m.p.y - size * 0.26); b.spark(asleep ? Beam3D.gray : Beam3D.ice, p, size * 0.7, 0.3, core: false, over: true); b.mac(asleep: asleep, p, size); done = true }
        let ground = GraphicsContext.Shading.linearGradient(Gradient(colors: [PK.hex(0x081a28), PK.hex(0x06121d)]), startPoint: CGPoint(x: 0, y: l.center.y - l.scale * 0.8), endPoint: CGPoint(x: 0, y: l.center.y + l.scale * 0.9))
        // From the back to the front, so near hills hide far ones.
        for j in 0..<lines {
            let z = mix(-deep, deep, Double(j) / Double(lines - 1)), ez = max(0, 1 - pow(abs(z) / deep, 4))
            var line = [CGPoint](), stops = [Gradient.Stop](), was = -1, low = 0.0; line.reserveCapacity(points)
            // Only the hills this line runs over.
            let over = hills.filter { d in let v = z - (d.z * c - d.x * s); return v * v < d.reach }
            for i in 0..<points {
                let u = Double(i) / Double(points - 1), x = mix(-wide, wide, u), e = max(0, 1 - pow(abs(x) / wide, 3.2)) * ez, wx = x * c - z * s, wz = x * s + z * c
                let g = e > 0.02 ? Self.height(over, wx, wz, t) : (0, 0), p = l.at(wx, g.0 * e, wz).p; line.append(p); low = max(low, p.y)
                let k = asleep ? 0 : Self.step(g.0 * e, g.1 * e)
                if k != was || i % 10 == 0 || i == points - 1 { stops.append(.init(color: (asleep ? Self.sleepy : Self.colors[k]).opacity(Self.strong[k] * min(1, e * 1.1) * mix(0.45, 1, Double(j) / Double(lines))), location: u)); was = k }
            }
            guard let first = line.first, let last = line.last else { continue }
            var ridge = Path(); ridge.addLines(line)
            // Deep enough to reach under the next two lines, which cover the rest.
            let gap = l.at(-(z + 0.1) * s, 0, (z + 0.1) * c).p.y - l.at(-z * s, 0, z * c).p.y, bottom = j >= lines - 3 ? b.size.height : min(b.size.height, low + gap * 1.4 + 6)
            var fill = ridge; fill.addLine(to: CGPoint(x: last.x, y: bottom)); fill.addLine(to: CGPoint(x: first.x, y: bottom)); fill.closeSubpath()
            b.plain.fill(fill, with: ground)
            b.plain.stroke(ridge, with: .linearGradient(Gradient(stops: stops), startPoint: first, endPoint: CGPoint(x: last.x, y: first.y)), style: StrokeStyle(lineWidth: 1.35, lineJoin: .round))
            let near = l.at(-z * s, 0, z * c).near; var small = Path()
            while dn < dots.count, dots[dn].near < near {
                let d = dots[dn]; dn += 1; let q = l.at(d.x, Self.height(hills, d.x, d.z, t).h + 0.014, d.z)
                if d.big { b.spark(Beam3D.dot, q.p, 5.5 * q.size, 0.85) } else { small.addRect(CGRect(x: q.p.x - 0.8, y: q.p.y - 0.8, width: 1.6, height: 1.6)) }
            }
            if !small.isEmpty { b.light.fill(small, with: .color(Beam3D.ice.color.opacity(0.6))) }
            if !done, near > m.near + 0.05 { machine() }
            while n < todo.count, todo[n].near < near { device(&b, todo[n].i, todo[n].s, todo[n].q); n += 1 }
        }
        while n < todo.count { device(&b, todo[n].i, todo[n].s, todo[n].q); n += 1 }
        if !done { machine() }
        for r in rings where !r.name.isEmpty { let p = l.at(cos(r.at - l.yaw) * r.r, 0.03, sin(r.at - l.yaw) * r.r).p; b.label(CGPoint(x: p.x, y: p.y + 4), r.name, tone: PK.hex(0xa9c6e6)) }
        for e in todo { b.name(e.s, CGPoint(x: e.q.p.x, y: e.q.p.y + 24)) }
        if !macName.isEmpty { b.label(CGPoint(x: m.p.x, y: m.p.y + 22), macName) }
    }

    @MainActor private func device(_ b: inout Brush, _ i: Int, _ s: Spot3D, _ q: Lens.Spot) {
        let w = side(s, b.lens, q.size), p = q.p, y = p.y - w * 0.52 + sin(b.time * 0.9 + Double(i) * 1.7) * 2
        var cone = Path(); cone.addLines([CGPoint(x: p.x - 3, y: p.y + 2), CGPoint(x: p.x - w * 0.3, y: y), CGPoint(x: p.x + w * 0.3, y: y), CGPoint(x: p.x + 3, y: p.y + 2)]); cone.closeSubpath()
        b.light.fill(cone, with: .linearGradient(Gradient(colors: [s.light.color.opacity(0.46), s.light.color.opacity(0)]), startPoint: p, endPoint: CGPoint(x: p.x, y: y)))
        b.spark(s.light, p, 13, 0.95)
        if s.picked { for k in [0, 0.5] { let u = (b.time * 0.4 + k).truncatingRemainder(dividingBy: 1), r = 8 + u * 44; b.glow(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r * 0.42, width: 2 * r, height: r * 0.84)), s.light, 1 - u, 1.6) } }
        b.picture(DevicePictures.device(s.picture), b.turn(Double(i)), CGPoint(x: p.x, y: y), w)
    }
}

// MARK: - The way this Mac went

/// The places this Mac was today, and what went along.
struct TrailScene: Scene3D {
    struct Stop: Equatable { var name: String, sub: String, x: Double, z: Double, wide = 0.27, warm = false, with = false }
    var stops: [Stop] = []
    /// Where on the way the tracker joined, 0 to 1. Nil when nothing went along.
    var from: Double?
    var meet: (String, String)?
    var middle = UnitPoint(x: 0.479, y: 0.578), scale = 0.266, tallest = 0.445, pitch = 0.60, yaw = 0.1, mac = 0.625
    static func == (a: TrailScene, b: TrailScene) -> Bool { a.stops == b.stops && a.from == b.from && a.meet?.0 == b.meet?.0 && a.meet?.1 == b.meet?.1 }

    /// Up to five places from left to right, on two sides of the way.
    static func spots(_ n: Int) -> [(x: Double, z: Double)] {
        switch n {
        case ...1: [(0, 0)]
        case 2: [(-0.85, -0.35), (0.95, 0.30)]
        case 3: [(-1.25, -0.52), (-0.10, 0.40), (1.20, 0.10)]
        case 4: [(-1.55, -0.62), (-0.62, 0.42), (0.42, -0.52), (1.30, 0.36)]
        default: [(-1.62, -0.62), (-0.95, 0.42), (-0.12, -0.52), (0.62, 0.44), (1.38, -0.10)]
        }
    }

    func lens(_ s: CGSize, yaw: Double) -> Lens { Lens(yaw: yaw, pitch: pitch, center: CGPoint(x: s.width * middle.x, y: s.height * middle.y), scale: min(s.width * scale, s.height * tallest)) }
    func targets(_ l: Lens, _ time: Double) -> [(id: String, box: CGRect)] { [] }
    var spoken: [(id: String, name: String, sub: String)] { stops.map { ("", $0.name, $0.sub) } }

    private struct Step { var x: Double, z: Double, nx: Double, nz: Double }
    private func way(_ u: Double) -> (Double, Double) {
        let n = stops.count - 1; guard n > 0 else { return stops.first.map { ($0.x, $0.z) } ?? (0, 0) }
        let f = min(0.9999, max(0, u)) * Double(n), i = Int(f), t = f - Double(i); func g(_ k: Int) -> Stop { stops[min(n, max(0, k))] }
        let a = g(i - 1), b = g(i), c = g(i + 1), d = g(i + 2)
        func h(_ k: KeyPath<Stop, Double>) -> Double { let p = a[keyPath: k], q = b[keyPath: k], r = c[keyPath: k], s = d[keyPath: k]; return 0.5 * (2 * q + (r - p) * t + (2 * p - 5 * q + 4 * r - s) * t * t + (3 * q - p - 3 * r + s) * t * t * t) }
        return (h(\.x), h(\.z))
    }

    @MainActor func draw(_ b: inout Brush) {
        let l = b.lens, t = b.time, n = 220; b.sky(0x0b2231)
        for i in -14...14 { let k = Double(i) * 0.16; var p = Path(); p.move(to: l.at(k, 0, -1.5).p); p.addLine(to: l.at(k, 0, 1.5).p); p.move(to: l.at(-2.3, 0, k).p); p.addLine(to: l.at(2.3, 0, k).p); b.glow(p, Beam3D.aqua, 0.045) }
        for (i, s) in stops.enumerated().sorted(by: { l.at($0.element.x, 0, $0.element.z).near < l.at($1.element.x, 0, $1.element.z).near }) { slab(&b, s, i) }
        if stops.count > 1 {
            let steps = (0...n).map { i -> Step in
                let u = Double(i) / Double(n), p = way(u), q = way(min(1, u + 0.004)), o = way(max(0, u - 0.004)), dx = q.0 - o.0, dz = q.1 - o.1, d = max(1e-6, (dx * dx + dz * dz).squareRoot())
                return Step(x: p.0, z: p.1, nx: -dz / d, nz: dx / d)
            }
            func strand(_ ph: Double, _ r: Double, _ start: Double, _ w: Double) -> [Lens.Spot] {
                steps.enumerated().map { i, s in
                    let u = Double(i) / Double(n), th = u * 25 * w + ph - t * 0.7, k = smooth(start, start + 0.06, u) * (1 - 0.55 * smooth(0.93, 1, u)), R = r * k * (0.55 + 0.45 * sin(u * 17 + ph * 2))
                    return l.at(s.x + s.nx * sin(th) * R, 0.10 + cos(th * 0.8) * R * 0.75, s.z + s.nz * sin(th) * R)
                }
            }
            let start = Int((from ?? 1) * Double(n)), you = (0..<7).map { strand(Double($0) * 0.9, 0.075, -1, 1 + Double($0) * 0.035) }, it = from.map { f in [1, 2.6, 4.4].enumerated().map { strand($0.element, 0.16, f, 1.05 + Double($0.offset) * 0.09) } } ?? []
            let mid = steps.map { l.at($0.x, 0.13, $0.z).p }; var path = Path(); path.addLines(mid)
            b.glow(path, Beam3D.aqua, 0.05, 20); b.glow(path, Beam3D.aqua, 0.09, 9)
            if from != nil { var p = Path(); p.addLines(Array(mid[start...])); b.glow(p, Beam3D.amber, 0.05, 26); b.glow(p, Beam3D.amber, 0.08, 12) }
            func thread(_ s: ArraySlice<Lens.Spot>, _ c: StageTone, _ w: Double, _ a: Double) {
                var p = Path(); p.addLines(s.map(\.p)); b.glow(p, c, 0.1 * a, w * 4); b.plain.stroke(p, with: .color(c.color.opacity(0.9 * a)), style: StrokeStyle(lineWidth: w, lineJoin: .round))
            }
            for (i, s) in you.enumerated() { thread(s[...], [Beam3D.aqua, Beam3D.ice, Beam3D.lilac][i % 3], 1, 0.75) }
            for (i, s) in it.enumerated() { thread(s[start...], i == 0 ? StageTone(0xffc48f) : Beam3D.amber, 2.1, 1) }
            for i in 0..<26 {
                let u = (Double(i) * 0.618 + t * 0.045).truncatingRemainder(dividingBy: 1), warm = i % 2 == 1 && !it.isEmpty && u > (from ?? 1), s = warm ? it[i % 3] : you[i % 7]
                for e in 0..<5 { let q = s[min(n, max(0, Int(((u - Double(e) * 0.004) * Double(n)).rounded())))]; b.spark(warm ? Beam3D.amber : Beam3D.edge, q.p, Double(6 - e) * q.size, 1 - Double(e) * 0.19) }
            }
            if let meet, let from { let q = mid[min(n, Int(((from + 0.035) * Double(n)).rounded()))]; var p = Path(); p.move(to: CGPoint(x: q.x, y: q.y - 14)); p.addLine(to: CGPoint(x: q.x, y: q.y - 52)); b.plain.stroke(p, with: .color(Beam3D.amber.color.opacity(0.9)), lineWidth: 1.2); b.label(CGPoint(x: q.x, y: q.y - 72), meet.0, meet.1, tone: PK.hex(0xffd9b8), tone2: PK.hex(0xffc899)) }
        }
        guard let end = stops.last else { return }
        let m = l.at(end.x, 0.05, end.z), size = mac * l.scale, k = l.scale / 240
        b.spark(Beam3D.ice, CGPoint(x: m.p.x, y: m.p.y - size * 0.3), size * 0.7, 0.3, core: false, over: true); b.mac(asleep: false, CGPoint(x: m.p.x, y: m.p.y - size * 0.24), size)
        if from != nil {
            for s in stops.dropLast() where s.with { let f = l.at(s.x + 0.12, 0.1, s.z + 0.06), z = 70 * f.size * k; b.platform(s.x + 0.12, s.z + 0.06, 0.06, Beam3D.amber, 0.8, cone: 0.08); b.picture(DevicePictures.device("tracker_w"), b.turn(1), CGPoint(x: f.p.x, y: f.p.y - z * 0.34), z, 0.82) }
            let f = l.at(end.x + 0.36, 0.1, end.z + 0.10), z = 112 * k, y = f.p.y - z * 0.42 + sin(t) * 3
            b.spark(Beam3D.amber, CGPoint(x: f.p.x, y: y), z * 0.75, 0.4, core: false, over: true); b.picture(DevicePictures.device("tracker_w"), b.turn(1), CGPoint(x: f.p.x, y: y), z)
        }
        for s in stops { let q = l.at(s.x, 0, s.z + s.wide * 0.96).p; b.label(CGPoint(x: q.x, y: q.y + 26), s.name, s.sub) }
    }

    /// A place: a thin plate of glass.
    @MainActor private func slab(_ b: inout Brush, _ s: Stop, _ i: Int) {
        let l = b.lens, r = s.wide, tone = s.warm ? Beam3D.amber : Beam3D.edge
        func hex(_ y: Double) -> [CGPoint] { (0..<6).map { let a = Double($0) / 6 * 2 * .pi + 0.26; return l.at(s.x + cos(a) * r, y, s.z + sin(a) * r).p } }
        let top = hex(0), low = hex(-0.075)
        for k in 0..<6 {
            let p = top[k], q = top[(k + 1) % 6], d = low[(k + 1) % 6], e = low[k]; if (q.x - p.x) * (e.y - p.y) - (q.y - p.y) * (e.x - p.x) > 0 { continue }
            var f = Path(); f.addLines([p, q, d, e]); f.closeSubpath(); b.plain.fill(f, with: .linearGradient(Gradient(colors: [PK.hex(0x15394b), PK.hex(0x071521)]), startPoint: p, endPoint: CGPoint(x: p.x, y: e.y)))
        }
        var t = Path(); t.addLines(top); t.closeSubpath(); var u = Path(); u.addLines(low); u.closeSubpath()
        b.plain.fill(t, with: .radialGradient(Gradient(colors: [PK.hex(s.warm ? 0x4a3323 : 0x16485a), PK.hex(0x0b2331)]), center: l.at(s.x, 0, s.z).p, startRadius: 0, endRadius: r * l.scale))
        b.glow(t, tone, 0.14, 7); b.glow(t, tone, 0.95, 1.5); b.glow(u, tone, 0.35)
        for k in [0.35, 0.62] { b.glow(b.ring(r * k, x: s.x, z: s.z), tone, 0.3) }
        let w = (b.time * 0.3 + Double(i) * 0.3).truncatingRemainder(dividingBy: 1); b.glow(b.ring(max(0.001, r * w * 0.85), x: s.x, z: s.z), tone, (1 - w) * 0.7)
    }
}
