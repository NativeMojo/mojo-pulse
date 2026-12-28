import AIModel
import SwiftUI

/// One spot on the map: a city, or a state in the US. Several companies can share it.
struct NetSpot: Equatable, Identifiable {
    var id: String { title }
    var title: String, short: String
    var lat: Double?, lon: Double?
    /// Who is there, busiest first, and every address that was used.
    var names: [String] = [], remotes: [String] = [], apps: [(key: String, bytes: Bytes)] = [], bytes = Bytes(), first: Date?
    var odd = false, flagged = false, checked = true
    var outward: Bool { bytes.tx > bytes.rx }
    var tone: Int { odd || flagged ? 2 : outward ? 0 : 1 }
    static func == (a: NetSpot, b: NetSpot) -> Bool { a.title == b.title && a.bytes == b.bytes && a.names == b.names && a.remotes == b.remotes && a.odd == b.odd && a.flagged == b.flagged && a.lat == b.lat && a.checked == b.checked && a.first == b.first }

    static let unknown = "Place unknown"
    static func title(_ p: NetPlace) -> String {
        if p.code == "US", let r = p.region, !r.isEmpty { return "\(r), US" }
        let c = p.city ?? "", n = NetFacts.country(p); return c.isEmpty ? (n.isEmpty ? unknown : n) : c == n || n.isEmpty ? c : "\(c), \(n)"
    }
    private static func short(_ p: NetPlace) -> String { p.code == "US" && p.region?.isEmpty == false ? p.region! : p.city ?? NetFacts.country(p) }

    /// Busiest first. What stays on the local network is not on the map.
    static func all(_ uses: [NetUse], _ b: NetBook, odd: Set<String> = []) -> [NetSpot] {
        struct Sum { var spot: NetSpot, names: [String: UInt64] = [:], apps: [String: Bytes] = [:], ips: [String: UInt64] = [:] }
        var out: [String: Sum] = [:]
        for u in uses where u.way.kind != .local && !u.remote.isEmpty {
            let p = b.place(u.remote); guard !p.local else { continue }; let t = title(p)
            var s = out[t] ?? Sum(spot: NetSpot(title: t, short: t == unknown ? t : short(p)))
            s.spot.bytes.add(u.bytes); s.names[p.name, default: 0] += u.bytes.total; s.apps[u.app, default: Bytes()].add(u.bytes); s.ips[u.remote, default: 0] += u.bytes.total
            s.spot.odd = s.spot.odd || odd.contains(u.remote); s.spot.flagged = s.spot.flagged || p.flagged && !p.fine; s.spot.checked = s.spot.checked && p.checked
            if let f = b.firstSeen[p.name] { s.spot.first = min(s.spot.first ?? f, f) }
            out[t] = s
        }
        return out.values.map { s in
            func top<V>(_ d: [String: V], _ n: (V) -> UInt64) -> [String] { d.sorted { (n($1.value), $0.key) < (n($0.value), $1.key) }.map(\.key) }
            var x = s.spot; x.names = top(s.names) { $0 }; x.remotes = top(s.ips) { $0 }; x.apps = top(s.apps) { $0.total }.map { ($0, s.apps[$0]!) }
            // Where most of it goes. An average could end up in the sea.
            if let p = x.remotes.lazy.map(b.place).first(where: { $0.lat != nil && $0.lon != nil }) { x.lat = p.lat; x.lon = p.lon }
            return x
        }.sorted { ($1.bytes.total, $0.title) < ($0.bytes.total, $1.title) }
    }
}

enum NetGlobeMath {
    static func vector(lon: Double, lat: Double) -> SIMD3<Double> { let o = lon * .pi / 180, a = lat * .pi / 180; return SIMD3(cos(a) * sin(o), sin(a), cos(a) * cos(o)) }
    /// The way over the surface, higher the further it goes.
    static func arc(_ h: SIMD3<Double>, _ v: SIMD3<Double>) -> [SIMD3<Double>] {
        let d = acos(max(-1, min(1, (h * v).sum()))); guard d > 0.002 else { return [] }
        return (0...54).map { i in
            let t = Double(i) / 54, a = sin((1 - t) * d) / sin(d), b = sin(t * d) / sin(d), up = 1 + sin(.pi * t) * (0.05 + min(d, 1.5) * 0.19)
            // Exactly opposite points have no single shortest way.
            let p = abs(sin(d)) < 0.001 ? h * (1 - t) + v * t : h * a + v * b; return p * up
        }
    }
}

extension NetGlobeMath {
    /// Beside its place, or under it when there is no room beside it.
    static func label(_ s: CGSize, at p: CGPoint, right: Bool, in room: ClosedRange<CGFloat>) -> CGRect {
        let x = right ? p.x + 14 : p.x - 14 - s.width; if x >= room.lowerBound, x + s.width <= room.upperBound { return CGRect(origin: CGPoint(x: x, y: p.y - s.height / 2), size: s) }
        return CGRect(origin: CGPoint(x: max(room.lowerBound, min(p.x - s.width / 2, room.upperBound - s.width)), y: p.y + 14), size: s)
    }
}

/// Where the globe is turned to. Not observed: the drawing moves it a little on
/// every frame, and nothing else needs to know.
@MainActor final class NetCamera {
    var lon = -68.0, lat = 26.0, last = 0.0, dragging = false, from = (0.0, 0.0), moved = 0.0
    /// What is where right now, for clicks.
    var hits: [(id: String, box: CGRect)] = []
    func hit(_ p: CGPoint) -> String? { hits.first { $0.box.contains(p) }?.id }
}

/// The dark map behind both views, and its glowing pieces.
@MainActor struct NetSky {
    static let sea = PK.hex(0x0c2232), land = PK.hex(0x6fcfd0)
    struct Tag { var at: CGPoint, title: String, sub: String, color: Color, dim = false }

    static func tag(_ c: inout GraphicsContext, _ t: Tag, box b: CGRect, alpha: Double) {
        let shape = Path(roundedRect: b, cornerRadius: 9); var g = c; g.opacity = alpha
        g.fill(shape, with: .color(PK.hex(0x071722).opacity(0.85))); g.stroke(shape, with: .color(t.color.opacity(0.53)), lineWidth: 1)
        g.draw(name(t.title), at: CGPoint(x: b.minX + 9, y: b.minY + (t.sub.isEmpty ? 11 : 12)), anchor: .leading)
        if !t.sub.isEmpty { g.draw(note(t.sub), at: CGPoint(x: b.minX + 9, y: b.minY + 25.5), anchor: .leading) }
    }
    private static func name(_ s: String) -> Text { Text(verbatim: s).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(AIStage.ink) }
    private static func note(_ s: String) -> Text { Text(verbatim: s).font(.system(size: 11.5)).foregroundStyle(AIStage.ink2) }
    static func size(_ c: GraphicsContext, _ t: Tag) -> CGSize {
        let big = CGSize(width: 400, height: 40), a = c.resolve(name(t.title)).measure(in: big).width, b = t.sub.isEmpty ? 0 : c.resolve(note(t.sub)).measure(in: big).width
        return CGSize(width: max(a, b) + 18, height: t.sub.isEmpty ? 22 : 36)
    }
}

/// The globe. Drag to turn it, click a place.
struct NetGlobe: View {
    let spots: [NetSpot], home: (lon: Double, lat: Double)?, camera: NetCamera; var center: CGPoint, radius: CGFloat
    /// Where the list beside it starts. Labels stay clear of it.
    var edge: CGFloat?
    /// What each place's label says under its name.
    var says: (NetSpot) -> String
    @Binding var picked: String?; var turns = true, busy = true
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.isSeen) private var seen

    var body: some View {
        let stopped = still || PageDrawing.on, arcs = self.arcs, _ = nudge
        // Turned by hand it has to keep up, even for someone who wants no motion.
        TimelineView(.animation(minimumInterval: 1 / PageDrawing.rate, paused: stopped || !seen)) { t in
            let time = stopped ? 7.3 : t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 100_000)
            Canvas { c, size in draw(&c, size, time, arcs, stopped) }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { v in
            if !camera.dragging { camera.dragging = true; camera.from = (camera.lon, camera.lat); camera.moved = 0 }
            camera.moved = max(camera.moved, abs(v.translation.width) + abs(v.translation.height)); guard camera.moved > 5 else { return }
            let k = 73.8 / Double(radius); camera.lon = camera.from.0 - v.translation.width * k; camera.lat = max(-70, min(70, camera.from.1 + v.translation.height * k)); nudge += 1
        }.onEnded { v in
            camera.dragging = false; if camera.moved > 5 { picked = nil } else { let h = camera.hit(v.location); picked = h == picked ? nil : h }
        })
        .onChange(of: picked) { if stopped { settle() } }
        .onAppear { if stopped { settle() } }
        .accessibilityHidden(true)
    }
    private var arcs: [[SIMD3<Double>]] {
        spots.map { s in guard let home, let la = s.lat, let lo = s.lon else { return [] }; return NetGlobeMath.arc(NetGlobeMath.vector(lon: home.lon, lat: home.lat), NetGlobeMath.vector(lon: lo, lat: la)) }
    }
    /// Redraws while turning by hand when nothing else moves.
    @State private var nudge = 0

    /// Turns to the picked place at once.
    private func settle() { if let s = spots.first(where: { $0.id == picked }), let lo = s.lon, let la = s.lat { camera.lon = lo - 22; camera.lat = la * 0.6; nudge += 1 } }

    private func draw(_ c: inout GraphicsContext, _ size: CGSize, _ t: Double, _ arcs: [[SIMD3<Double>]], _ stopped: Bool) {
        let R = Double(radius), dt = camera.last > 0 ? min(0.06, max(0, t - camera.last)) : 0; camera.last = t
        let sel = spots.first { $0.id == picked && $0.lat != nil }
        if !stopped, !camera.dragging {
            if let s = sel { let far = ((s.lon! - camera.lon + 540).truncatingRemainder(dividingBy: 360)) - 180; camera.lon += far * min(1, dt * 3.2); camera.lat += (s.lat! * 0.55 - camera.lat) * min(1, dt * 3.2) } else if turns { camera.lon += dt * 5 }
        }
        let lo = camera.lon * .pi / 180, la = camera.lat * .pi / 180, cl = cos(lo), sl = sin(lo), ca = cos(la), sa = sin(la), cx = Double(center.x), cy = Double(center.y)
        func at(_ v: SIMD3<Double>) -> (p: CGPoint, z: Double) { let x = v.x * cl - v.z * sl, z = v.x * sl + v.z * cl, y = v.y * ca - z * sa; return (CGPoint(x: cx + x * R, y: cy - y * R), v.y * sa + z * ca) }
        func hidden(_ q: (p: CGPoint, z: Double)) -> Bool { q.z < 0 && hypot(q.p.x - center.x, q.p.y - center.y) < radius }
        func circle(_ p: CGPoint, _ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)) }

        NetStars.draw(&c, CGRect(origin: .zero, size: size))
        let ball = circle(center, radius), halo = Gradient(stops: [.init(color: AIStage.edge.opacity(0.33), location: 0.715), .init(color: AIStage.edge.opacity(0.11), location: 0.79), .init(color: .clear, location: 1)])
        c.fill(circle(center, radius * 1.3), with: .radialGradient(halo, center: center, startRadius: 0, endRadius: radius * 1.3))
        c.fill(ball, with: .radialGradient(Gradient(stops: [.init(color: PK.hex(0x143247), location: 0), .init(color: PK.hex(0x0a1c2a), location: 0.6), .init(color: PK.hex(0x06121c), location: 1)]), center: CGPoint(x: center.x - radius * 0.35, y: center.y - radius * 0.45), startRadius: radius * 0.1, endRadius: radius * 1.35))
        c.stroke(ball, with: .color(AIStage.edge.opacity(0.55)), lineWidth: 1.2)
        // Dots nearer the viewer are bigger and brighter, in six steps.
        var land = Array(repeating: Path(), count: 6)
        for d in NetLand.globe { let q = at(d); guard q.z > 0 else { continue }; let z = 0.7 + q.z * 0.95; land[min(5, Int(q.z * 6))].addRect(CGRect(x: q.p.x - z / 2, y: q.p.y - z / 2, width: z, height: z)) }
        for i in 0..<6 { c.fill(land[i], with: .color(NetSky.land.opacity(0.2 + (Double(i) + 0.5) / 6 * 0.68))) }

        var light = c; light.blendMode = .plusLighter; var sparks: [NetSpark] = []
        for (n, s) in spots.enumerated() where s.lat != nil {
            let dim = sel != nil && sel?.id != s.id ? 0.16 : 1, color = NetGlow.tones[s.tone], w = 1 + log2(1 + weight(s) / 20) * 0.55, q = arcs[n].map(at)
            var line = Path(), pen = false; for a in q { if hidden(a) { pen = false; continue }; if pen { line.addLine(to: a.p) } else { line.move(to: a.p) }; pen = true }
            light.stroke(line, with: .color(color.opacity(0.1 * dim)), style: StrokeStyle(lineWidth: w * 3, lineCap: .round)); light.stroke(line, with: .color(color.opacity(0.55 * dim)), style: StrokeStyle(lineWidth: w, lineCap: .round))
            if dim == 1, busy, !q.isEmpty {
                for i in 0..<(spots.count > 20 ? 4 : 9) {
                    let back = s.outward ? i % 3 == 0 : i % 3 != 0, u = (Double(i) * 0.618 + t * 0.16).truncatingRemainder(dividingBy: 1)
                    for e in 0..<5 { let uu = u - Double(e) * 0.012; if uu < 0 { break }; let a = q[Int(((back ? 1 - uu : uu) * 54).rounded())]; if hidden(a) { continue }; sparks.append(NetSpark(at: a.p, r: (3.4 + w * 0.7) * (1 - CGFloat(e) * 0.15), tail: e, tone: s.tone == 2 ? 2 : back ? 1 : 0)) }
                }
            }
            let v = NetGlobeMath.vector(lon: s.lon!, lat: s.lat!), b = at(v); guard b.z > 0 else { continue }
            let top = at(v * (1 + min(0.42, log2(1 + weight(s) / 12) * 0.042))).p, beam = Path { $0.move(to: b.p); $0.addLine(to: top) }
            light.stroke(beam, with: .linearGradient(Gradient(colors: [color.opacity(0.85 * dim), .clear]), startPoint: b.p, endPoint: top), style: StrokeStyle(lineWidth: 5, lineCap: .round))
            for f in [0, 0.5] { let u = (t * 0.45 + f).truncatingRemainder(dividingBy: 1); light.stroke(circle(b.p, 4 + u * 15), with: .color(color.opacity((1 - u) * 0.8 * dim * min(1, b.z * 2))), lineWidth: 1.4) }
            var g = light; g.opacity = dim; NetGlow.dot(&g, b.p, 11, tone: s.tone)
        }
        NetGlow.draw(&light, sparks)

        // Names: the unusual ones first, then the busiest, as many as fit.
        camera.hits = []; var used: [CGPoint] = [], boxes: [CGRect] = []
        func label(_ v: SIMD3<Double>, _ tag: NetSky.Tag, on: Bool) -> CGRect? {
            let q = at(v); guard q.z > 0.12 else { return nil }; let s = NetSky.size(c, tag), b = NetGlobeMath.label(s, at: q.p, right: q.p.x > center.x, in: 6...max(6 + s.width, (edge ?? size.width) - 6))
            guard !boxes.contains(where: { $0.insetBy(dx: -3, dy: -3).intersects(b) }) else { return nil }
            boxes.append(b); NetSky.tag(&c, tag, box: b, alpha: min(1, (q.z - 0.12) * 5) * (on ? 1 : 0.3)); return b
        }
        if let home {
            let v = NetGlobeMath.vector(lon: home.lon, lat: home.lat), q = at(v)
            if q.z > 0 { NetGlow.dot(&light, q.p, 17, tone: 3) }
            _ = label(v, .init(at: q.p, title: "You", sub: "", color: AIStage.edge), on: sel == nil)
        }
        for s in spots.sorted(by: { $0.odd != $1.odd ? $0.odd : $0.bytes.total > $1.bytes.total }) where s.lat != nil && (sel == nil || sel?.id == s.id) {
            let v = NetGlobeMath.vector(lon: s.lon!, lat: s.lat!), q = at(v); if used.contains(where: { hypot($0.x - q.p.x, $0.y - q.p.y) < 46 }) || used.count > 9 { continue }
            if let b = label(v, .init(at: q.p, title: s.short, sub: says(s), color: NetGlow.tones[s.tone]), on: true) { used.append(q.p); camera.hits.append((s.id, b)) }
        }
        for s in spots where s.lat != nil { let q = at(NetGlobeMath.vector(lon: s.lon!, lat: s.lat!)); if q.z > 0 { camera.hits.append((s.id, CGRect(x: q.p.x - 16, y: q.p.y - 16, width: 32, height: 32))) } }
    }
    private func weight(_ s: NetSpot) -> Double { Double(s.bytes.total) / (busy ? 1e6 : 1e3) }
}

/// The flat map: every place at once.
struct NetFlat: View {
    let spots: [NetSpot], home: (lon: Double, lat: Double)?, camera: NetCamera
    var says: (NetSpot) -> String
    @Binding var picked: String?; var busy = true
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.isSeen) private var seen
    static let height: CGFloat = 432

    var body: some View {
        let stopped = still || PageDrawing.on
        GeometryReader { g in
            let m = Model(spots, home, width: g.size.width, busy: busy)
            TimelineView(.animation(minimumInterval: 1 / PageDrawing.rate, paused: stopped || !seen)) { t in
                let time = stopped ? 7.3 : t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 100_000)
                Canvas { c, size in draw(&c, size, time, m) }
            }
        }
        .contentShape(Rectangle()).onTapGesture(coordinateSpace: .local) { p in let h = camera.hit(p); picked = h == picked ? nil : h }
        .accessibilityHidden(true)
    }

    /// What stays the same from one frame to the next.
    struct Model {
        struct Cell { var at: CGPoint, tone: Int, near: Double, d: Double }
        var cold = Path(), hot: [Cell] = [], points: [CGPoint?] = [], you: CGPoint?, cell: CGFloat, oy: CGFloat
        init(_ spots: [NetSpot], _ home: (lon: Double, lat: Double)?, width: CGFloat, busy: Bool) {
            let cell = (width - 20) / 149.5, oy: CGFloat = max(34, (NetFlat.height - 64 - cell * 1.02 * 57) / 2 + 14); self.cell = cell; self.oy = oy
            func xy(_ lo: Double, _ la: Double) -> CGPoint { CGPoint(x: 8 + (lo + 180) / 2.4 * cell, y: oy + (80 - la) / 2.35 * cell * 1.02) }
            points = spots.map { s in s.lat.flatMap { la in s.lon.map { xy($0, la) } } }; you = home.map { xy($0.lon, $0.lat) }
            let k = cell / 5.9, reach = spots.map { (16 + log2(1 + Double($0.bytes.total) / (busy ? 8e6 : 8e3)) * 6.5) * k }
            for f in NetLand.flat {
                let p = CGPoint(x: 8 + f.x * cell, y: oy + f.y * cell * 1.02); var best = Cell(at: p, tone: 1, near: 0, d: 0)
                for (i, q) in points.enumerated() { guard let q else { continue }; let d = hypot(q.x - p.x, q.y - p.y), near = max(0, 1 - d / reach[i]); if near > best.near { best = Cell(at: p, tone: spots[i].tone, near: near, d: d) } }
                if best.near > 0.025 { hot.append(best) } else { let r = 1.35 * k; cold.addEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)) }
            }
        }
    }

    private func draw(_ c: inout GraphicsContext, _ size: CGSize, _ t: Double, _ m: Model) {
        let k = m.cell / 5.9; c.fill(m.cold, with: .color(PK.hex(0x3f8f96).opacity(0.5)))
        var warm: [Int: Path] = [:]
        for h in m.hot { let heat = h.near * (0.8 + 0.2 * sin(t * 2 - h.d * 0.12)), r = (1.35 + heat * 1.35) * k; warm[h.tone * 10 + min(9, Int(heat * 10)), default: Path()].addEllipse(in: CGRect(x: h.at.x - r, y: h.at.y - r, width: 2 * r, height: 2 * r)) }
        for (i, p) in warm { c.fill(p, with: .color(NetGlow.tones[i / 10].opacity(0.5 + (Double(i % 10) + 0.5) / 20))) }
        var light = c; light.blendMode = .plusLighter; var sparks: [NetSpark] = []
        for (n, s) in spots.enumerated() {
            guard let q = m.points[n] else { continue }; let dim = picked != nil && picked != s.id ? 0.2 : 1, color = NetGlow.tones[s.tone], w = 1 + log2(1 + Double(s.bytes.total) / (busy ? 2e7 : 2e4)) * 0.5
            if let h = m.you, hypot(h.x - q.x, h.y - q.y) > 3 {
                let mid = CGPoint(x: (h.x + q.x) / 2, y: min(h.y, q.y) - abs(h.x - q.x) * 0.2 - 16 * k), line = Path { $0.move(to: h); $0.addQuadCurve(to: q, control: mid) }
                light.stroke(line, with: .color(color.opacity(0.1 * dim)), style: StrokeStyle(lineWidth: w * 3, lineCap: .round)); light.stroke(line, with: .color(color.opacity(0.6 * dim)), style: StrokeStyle(lineWidth: w, lineCap: .round))
                if dim == 1 { for i in 0..<(spots.count > 20 ? 4 : 8) {
                    let back = s.outward ? i % 3 == 0 : i % 3 != 0, u = (Double(i) * 0.618 + Double(n) * 0.2 + t * 0.15).truncatingRemainder(dividingBy: 1)
                    for e in 0..<5 { var a = u - Double(e) * 0.012; if a < 0 { break }; if back { a = 1 - a }; let b = 1 - a; sparks.append(NetSpark(at: CGPoint(x: b * b * h.x + 2 * a * b * mid.x + a * a * q.x, y: b * b * h.y + 2 * a * b * mid.y + a * a * q.y), r: (3.2 + w * 0.6) * (1 - CGFloat(e) * 0.15), tail: e, tone: s.tone == 2 ? 2 : back ? 1 : 0)) }
                } }
            }
            var g = light; g.opacity = dim; NetGlow.dot(&g, q, 12, tone: s.tone)
        }
        NetGlow.draw(&light, sparks); if let h = m.you { NetGlow.dot(&light, h, 17, tone: 3) }

        camera.hits = []; var boxes: [CGRect] = []; let room = CGRect(x: 6, y: 34, width: size.width - 12, height: size.height - 74)
        func label(_ p: CGPoint, _ tag: NetSky.Tag, _ alpha: Double) -> CGRect? {
            let s = NetSky.size(c, tag), spots: [CGPoint] = (tag.sub.isEmpty ? [CGPoint(x: -10 - s.width, y: 12)] : []) + [CGPoint(x: 13, y: -s.height / 2), CGPoint(x: -14 - s.width, y: 10), CGPoint(x: 14, y: 8), CGPoint(x: -13 - s.width, y: -s.height / 2), CGPoint(x: 14, y: -s.height - 6), CGPoint(x: -14 - s.width, y: -s.height - 6), CGPoint(x: -s.width / 2, y: 16)]
            guard let b = spots.map({ CGRect(x: p.x + $0.x, y: p.y + $0.y, width: s.width, height: s.height) }).first(where: { b in room.contains(b) && !boxes.contains { $0.insetBy(dx: -4, dy: -4).intersects(b) } && !m.points.contains { $0.map { b.insetBy(dx: -3, dy: -3).contains($0) } == true } }) else { return nil }
            boxes.append(b); NetSky.tag(&c, tag, box: b, alpha: alpha); return b
        }
        if let h = m.you { _ = label(h, .init(at: h, title: "You", sub: "", color: AIStage.edge), 1) }
        for (n, s) in spots.enumerated().sorted(by: { $0.element.odd != $1.element.odd ? $0.element.odd : $0.element.bytes.total > $1.element.bytes.total }) { if boxes.count > 12 { break }; if let q = m.points[n], let b = label(q, .init(at: q, title: s.short, sub: says(s), color: NetGlow.tones[s.tone]), picked == nil || picked == s.id ? 1 : 0.3) { camera.hits.append((s.id, b)) } }
        for (n, s) in spots.enumerated() { if let q = m.points[n] { camera.hits.append((s.id, CGRect(x: q.x - 13, y: q.y - 13, width: 26, height: 26))) } }
    }
}
