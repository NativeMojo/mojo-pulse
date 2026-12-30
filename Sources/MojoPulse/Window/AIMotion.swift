import AIModel
import SwiftUI

/// Moves the AI map from one reading to the next. Every dot is data: it leaves
/// in the second the data left, and none leave when nothing moves. More data
/// makes more and bigger dots.
@MainActor final class AIMotion {
    nonisolated static let glide = 0.9
    /// Readings come every two seconds, so dots follow this far behind, evenly.
    nonisolated static let lag = 3.0
    /// How big and how fast things are: on the AI page, and on Home's small map.
    struct Pace: Sendable {
        /// Points a second, and how long the longest line takes a dot.
        var speed: CGFloat, travel: Double
        /// A connection that is only kept open, the thinnest line that carries something, and the widest.
        var thin: CGFloat, least: CGFloat, most: CGFloat, grow: CGFloat, lit: CGFloat
        /// Dots for one second.
        var dots: Int, per: Double, size: CGFloat, up: CGFloat, biggest: CGFloat
        static let page = Pace(speed: 170, travel: 560.0 / 170, thin: 1.3, least: 1.6, most: 8, grow: 0.82, lit: 1.2, dots: 7, per: 9, size: 4.2, up: 0.82, biggest: 9.5)
        static let home = Pace(speed: 62, travel: 143.0 / 62, thin: 1, least: 1.3, most: 4.6, grow: 0.5, lit: 0.8, dots: 4, per: 14, size: 2.9, up: 0.42, biggest: 5.4)
    }
    nonisolated static let thin = Pace.page.thin
    let pace: Pace
    init(_ pace: Pace = .page) { self.pace = pace }
    /// The same curve as `NetGlide.ease`, for everything SwiftUI places.
    nonisolated static let curve = Animation.timingCurve(1 / 3, 0, 2 / 3, 1, duration: glide)

    /// One direction of a line, as it looks at one moment.
    struct Way { var width = Pace.page.thin, lit = 0.0, dots: [(at: CGFloat, size: CGFloat)] = [] }
    struct Line { var f: AIMapLayout.Flow, light: Double, pass: CGFloat, out: Way, back: Way }
    struct Box { var frame: CGRect, light: Double }
    struct Card { var box: Box, busy: Double, level: Double, n: Int }

    private struct Spot {
        var x: NetGlide, y: NetGlide, w: NetGlide, h: NetGlide, light: NetGlide
        init(_ f: CGRect, _ l: CGFloat) { x = NetGlide(f.minX); y = NetGlide(f.minY); w = NetGlide(f.width); h = NetGlide(f.height); light = NetGlide(l) }
        mutating func go(_ f: CGRect, _ t: Double) { x.go(f.minX, at: t, over: glide); y.go(f.minY, at: t, over: glide); w.go(f.width, at: t, over: glide); h.go(f.height, at: t, over: glide); light.go(1, at: t, over: glide) }
        func at(_ t: Double) -> Box { Box(frame: CGRect(x: x.at(t), y: y.at(t), width: w.at(t), height: h.at(t)), light: Double(light.at(t))) }
    }
    private struct Dot { var out: Bool, size: CGFloat, from: Double }
    private struct Moving { var f: AIMapLayout.Flow, light: NetGlide, pass: NetGlide, out: NetGlide, back: NetGlide, dots: [Dot] = [] }
    private struct Working { var busy: NetGlide, level: NetGlide, n: Int }
    private var spots: [AIPick: Spot] = [:], lanes: [String: Spot] = [:], lines: [String: Moving] = [:], cards: [AIPick: Working] = [:]
    private var map: AIMapLayout?, last: Double?, played = 0

    // MARK: Amounts

    /// The dots for what moved in one second. None for a connection's upkeep.
    nonisolated static func dots(_ b: UInt64, _ p: Pace = .page) -> (count: Int, size: CGFloat)? {
        guard b >= AIMapLayout.least else { return nil }; let kb = Double(b) / 1000
        return (max(1, min(p.dots, Int(log2(1 + kb / p.per).rounded()))), min(p.biggest, p.size + log2(1 + kb / 14) * p.up))
    }
    /// The width of a line that moves this much a second.
    nonisolated static func width(_ b: Double, _ p: Pace = .page) -> CGFloat { b < Double(AIMapLayout.least) ? p.thin : min(p.most, p.thin + 0.2 + log2(1 + b / 12_000) * p.grow) }
    /// Always the same for the same second, so a redraw changes nothing.
    nonisolated static func chance(_ a: Int, _ b: Int) -> Double { var x = UInt64(bitPattern: Int64(a &* 374_761_393 &+ b &* 668_265_263)); x = (x ^ (x >> 31)) &* 0xbf58476d1ce4e5b9; x ^= x >> 27; return Double(x % 10_007) / 10_007 }

    // MARK: One step

    #if DEBUG
    /// Pictures drawn, to measure what one costs.
    static var steps = 0
    #endif

    /// Takes the map to time `t`, in seconds since 1970. `k`: how wide it is against the drawing.
    /// `jump`: nothing glides, for a picture that stands still.
    func step(_ m: AIMapLayout, at t: Double, k: CGFloat, jump: Bool = false) {
        #if DEBUG
        Self.steps += 1
        #endif
        // Nobody was looking for a while: start where things are now.
        let fresh = jump || last.map { t < $0 || t - $0 > 1 } ?? true; last = t
        if fresh { spots = [:]; lanes = [:]; lines = [:]; cards = [:]; map = nil; played = Int(t - Self.lag) - 7 }
        if m != map { aim(m, t, fresh); map = m }
        // A second leaves once it is over and has been read.
        while played + 1 < m.upTo, Double(played + 1) + Self.lag <= t {
            played += 1; let start = Double(played) + Self.lag, from = fresh ? start : max(start, t - 0.2)
            for (i, id) in lines.keys.sorted().enumerated() {
                guard let b = lines[id]!.f.seconds[played], lines[id]!.f.then == nil else { continue }
                for (out, sum) in [(true, b.tx), (false, b.rx)] { if let d = Self.dots(sum, pace) {
                    for q in 0..<d.count { lines[id]!.dots.append(Dot(out: out, size: d.size, from: from + (Double(q) + Self.chance(i * 7 + q * 3 + (out ? 0 : 1), played) * 0.7) / Double(d.count))) }
                } }
            }
        }
        for id in lines.keys {
            var l = lines[id]!; if l.light.goal == 0, l.light.at(t) < 0.01 { lines[id] = nil; continue }
            // Longer than any line takes.
            l.dots.removeAll { t - $0.from > 9 }
            if l.f.id != "model" {
                // The width follows what the dots carry, and rests when the last one has arrived.
                let travel = l.f.id == "coming" ? 380 / Double(pace.speed) : pace.travel, now = (played - AIBusy.span + 1...max(played, played - AIBusy.span + 1)).reduce(Bytes()) { $0 + (l.f.seconds[$1] ?? Bytes()) }
                func goal(_ dots: [Dot], _ was: CGFloat, out: Bool, _ sum: UInt64, _ then: UInt64?) -> CGFloat {
                    if let then { return Self.width(Double(then), pace) }
                    let going = dots.contains { $0.out == out && $0.from <= t && t - $0.from < travel }
                    return !going ? pace.thin : sum > 0 ? max(pace.least, Self.width(Double(sum) / Double(AIBusy.span), pace)) : max(pace.least, was)
                }
                let a = goal(l.dots, l.out.goal, out: true, now.tx, l.f.then?.tx), b = goal(l.dots, l.back.goal, out: false, now.rx, l.f.then?.rx)
                l.out.go(a, at: t, over: Self.glide); l.back.go(b, at: t, over: Self.glide)
                if fresh { l.out = NetGlide(l.out.goal); l.back = NetGlide(l.back.goal) }
            }
            lines[id] = l
        }
        for (id, s) in spots where s.light.goal == 0 && s.light.at(t) < 0.01 { spots[id] = nil; cards[id] = nil }
        for (id, s) in lanes where s.light.goal == 0 && s.light.at(t) < 0.01 { lanes[id] = nil }
    }

    private func aim(_ m: AIMapLayout, _ t: Double, _ fresh: Bool) {
        func place<K: Hashable>(_ all: inout [K: Spot], _ now: [(K, CGRect)]) {
            for (id, f) in now { if all[id] == nil { all[id] = Spot(f, fresh ? 1 : 0) }; all[id]!.go(f, t) }
            let here = Set(now.map(\.0)); for id in all.keys where !here.contains(id) { all[id]!.light.go(0, at: t, over: 0.5) }
        }
        place(&spots, m.nodes.map { ($0.id, $0.frame) }); place(&lanes, m.lanes.map { ($0.ai, $0.frame) })
        for (i, n) in m.nodes.filter({ $0.kind == .ai }).enumerated() {
            let on: CGFloat = n.level > 0 ? 1 : 0; var c = cards[n.id] ?? Working(busy: NetGlide(on), level: NetGlide(n.level), n: i)
            c.busy.go(on, at: t, over: Self.glide); c.level.go(n.level, at: t, over: Self.glide); cards[n.id] = c
        }
        for f in m.flows {
            var l = lines[f.id] ?? Moving(f: f, light: NetGlide(fresh ? 1 : 0), pass: NetGlide(f.pass), out: NetGlide(pace.thin), back: NetGlide(pace.thin)); l.f = f
            l.light.go(1, at: t, over: Self.glide); l.pass.go(f.pass, at: t, over: Self.glide)
            if f.id == "model" { let on = m.node(.model)?.level ?? 0 > 0; l.back.go(on ? 5.2 : pace.thin, at: t, over: Self.glide); if fresh { l.back = NetGlide(l.back.goal) } }
            lines[f.id] = l
        }
        let here = Set(m.flows.map(\.id)); for id in lines.keys where !here.contains(id) { lines[id]!.light.go(0, at: t, over: 0.5) }
    }

    // MARK: What it looks like

    func spot(_ p: AIPick, at t: Double) -> Box? { spots[p]?.at(t) }
    func lanes(at t: Double) -> [(ai: String, box: Box)] { lanes.sorted { $0.key < $1.key }.map { ($0, $1.at(t)) } }
    func cards(at t: Double) -> [(id: AIPick, card: Card)] {
        cards.compactMap { id, c in spots[id].map { (id, Card(box: $0.at(t), busy: Double(c.busy.at(t)), level: Double(c.level.at(t)), n: c.n)) } }.sorted { $0.1.n < $1.1.n }
    }
    /// How far each dot is along its line, in points, for a map `k` times the drawing's width.
    func lines(at t: Double, k: CGFloat) -> [Line] {
        lines.values.sorted { $0.f.id < $1.f.id }.map { l in
            func way(_ g: NetGlide, _ out: Bool) -> Way {
                let w = g.at(t); return Way(width: w, lit: Double(NetGlide.ease(Double(w - pace.thin) / pace.lit)), dots: l.dots.filter { $0.out == out && $0.from <= t }.map { (CGFloat(t - $0.from) * pace.speed * max(0.7, k), $0.size) })
            }
            return Line(f: l.f, light: Double(l.light.at(t)), pass: l.pass.at(t), out: way(l.out, true), back: way(l.back, false))
        }
    }
    /// Nothing is under way: no dots, and everything is in its place.
    func rests(at t: Double) -> Bool { lines.values.allSatisfy(\.dots.isEmpty) }
}
