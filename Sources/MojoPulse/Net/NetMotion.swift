import AIModel
import SwiftUI

/// A number on its way to a new value: slow at both ends.
struct NetGlide {
    private var from: CGFloat, start = -Double.infinity, time = NetMotion.glide
    private(set) var goal: CGFloat
    init(_ v: CGFloat) { from = v; goal = v }
    func at(_ t: Double) -> CGFloat { from + (goal - from) * Self.ease((t - start) / time) }
    mutating func go(_ v: CGFloat, at t: Double, over: Double = NetMotion.glide) { guard abs(v - goal) > 0.001 else { return }; from = at(t); goal = v; start = t; time = over }
    static func ease(_ u: Double) -> CGFloat { u <= 0 ? 0 : u >= 1 ? 1 : CGFloat(u * u * (3 - 2 * u)) }
}

/// Moves the Live view from one reading to the next instead of jumping: lines
/// glide to their new place, new ones grow out of the app, and ones that went
/// quiet stay a moment and then fade. The dots of a line are its own, so they
/// keep going whatever else changes.
@MainActor final class NetMotion {
    nonisolated static let glide = 0.85, grow = 1.1, fade = 1.1, hold = 3.0
    /// The same curve as `NetGlide.ease`, for the cards.
    static let curve = Animation.timingCurve(1 / 3, 0, 2 / 3, 1, duration: glide)

    /// A line as it looks at one moment.
    struct Line { var s: NetFlow.Stream, out: CGFloat, back: CGFloat, light = 1.0, grown = 1.0, seed: Int, run: Double }
    struct Ring: Equatable { var way: NetWay, y: CGFloat, half: CGFloat, light = 1.0 }

    private struct Key: Hashable { let app: NetPick, way: NetWay, place: NetPick; init(_ s: NetFlow.Stream) { app = s.app; way = s.way; place = s.place } }
    private struct Moving {
        var s: NetFlow.Stream, y1: NetGlide, gy: NetGlide, y2: NetGlide, out = NetGlide(0), back = NetGlide(0), light = NetGlide(0)
        var born: Double, sent = -Double.infinity, got = -Double.infinity, leaving: Double? = nil, seed: Int, run = 0.0
    }
    private struct Turning { var y: NetGlide, half: NetGlide, light = NetGlide(0), leaving: Double? = nil }
    private var lines: [Key: Moving] = [:], rings: [NetWay: Turning] = [:], crowd = NetGlide(1), flow: NetFlow?, last: Double?, seeds = 0

    /// Takes the view to time `t`. `hold`: how long a line that went quiet stays.
    func step(_ f: NetFlow, at t: Double, hold: Double = NetMotion.hold) {
        // Nobody was looking for a while: start where things are now.
        let fresh = last.map { t < $0 || t - $0 > 1 } ?? true, wasQuiet = flow != nil && lines.isEmpty
        if fresh { lines = [:]; if !wasQuiet { rings = [:] }; flow = nil }
        let passed = fresh ? 0 : t - last!; last = t
        if f != flow { aim(f, t, settled: fresh && !wasQuiet); flow = f }
        for k in Array(lines.keys) {
            var l = lines[k]!; l.run += passed
            if let from = l.leaving { if t - from > Self.fade { lines[k] = nil; continue } } else {
                if l.s.bytes.tx > 0 { l.sent = t }; if l.s.bytes.rx > 0 { l.got = t }
                let noOut = l.s.bytes.tx == 0 && t - l.sent >= hold, noBack = l.s.bytes.rx == 0 && t - l.got >= hold
                if noOut, noBack { Self.leave(&l, t) } else { if noOut { l.out.go(0, at: t) }; if noBack { l.back.go(0, at: t) } }
            }
            lines[k] = l
        }
        for (w, r) in rings { if let from = r.leaving, t - from > Self.glide { rings[w] = nil } }
        let busy = max(1, CGFloat(lines.count) / 14); if fresh { crowd = NetGlide(busy) } else { crowd.go(busy, at: t) }
    }

    private static func leave(_ l: inout Moving, _ t: Double) { l.leaving = t; l.light.go(0, at: t, over: Self.fade) }

    private func aim(_ f: NetFlow, _ t: Double, settled: Bool) {
        let thin = NetFlow.lane(1); var here: Set<Key> = []
        for s in f.streams {
            let k = Key(s); here.insert(k)
            guard lines[k] != nil || s.bytes.total > 0 else { continue }
            var l = lines[k] ?? { seeds += 1; return Moving(s: s, y1: NetGlide(s.y1), gy: NetGlide(s.gy), y2: NetGlide(s.y2), out: NetGlide(NetFlow.lane(s.bytes.tx)), back: NetGlide(NetFlow.lane(s.bytes.rx)), light: NetGlide(settled ? 1 : 0), born: settled ? -.infinity : t, seed: seeds) }()
            l.s = s; l.y1.go(s.y1, at: t); l.gy.go(s.gy, at: t); l.y2.go(s.y2, at: t)
            // A direction that just went quiet stays as a thin line for now.
            if s.bytes.tx > 0 { l.out.go(NetFlow.lane(s.bytes.tx), at: t) } else if l.leaving == nil, l.out.goal > 0 { l.out.go(thin, at: t) }
            if s.bytes.rx > 0 { l.back.go(NetFlow.lane(s.bytes.rx), at: t) } else if l.leaving == nil, l.back.goal > 0 { l.back.go(thin, at: t) }
            if s.bytes.total > 0 { l.leaving = nil; l.light.go(1, at: t, over: 0.5) }
            lines[k] = l
        }
        for k in Array(lines.keys) where !here.contains(k) && lines[k]!.leaving == nil { Self.leave(&lines[k]!, t) }

        for g in f.gates {
            var r = rings[g.way] ?? Turning(y: NetGlide(g.y), half: NetGlide(settled ? g.half : 0), light: NetGlide(settled ? 1 : 0))
            r.leaving = nil; r.y.go(g.y, at: t); r.half.go(g.half, at: t); r.light.go(1, at: t); rings[g.way] = r
        }
        for (w, r) in rings where r.leaving == nil && !f.gates.contains(where: { $0.way == w }) { var r = r; r.leaving = t; r.half.go(0, at: t); r.light.go(0, at: t); rings[w] = r }
    }

    func lines(at t: Double) -> [Line] {
        lines.values.sorted { $0.seed < $1.seed }.map { l in
            var s = l.s; s.y1 = l.y1.at(t); s.gy = l.gy.at(t); s.y2 = l.y2.at(t)
            return Line(s: s, out: l.out.at(t), back: l.back.at(t), light: Double(l.light.at(t)), grown: Double(NetGlide.ease((t - l.born) / Self.grow)), seed: l.seed, run: l.run)
        }
    }
    func rings(at t: Double) -> [Ring] { rings.map { Ring(way: $0, y: $1.y.at(t), half: $1.half.at(t), light: Double($1.light.at(t))) }.sorted { $0.y < $1.y } }
    /// Far too many dots help nobody: each line gets its share.
    func crowd(at t: Double) -> Double { Double(crowd.at(t)) }

    /// Everything in its place at once, for a picture that does not move.
    static func still(_ f: NetFlow, run: Double) -> (lines: [Line], rings: [Ring], crowd: Double) {
        let all = f.streams.filter { $0.bytes.total > 0 }.enumerated().map { Line(s: $1, out: NetFlow.lane($1.bytes.tx), back: NetFlow.lane($1.bytes.rx), seed: $0, run: run) }
        return (all, f.gates.map { Ring(way: $0.way, y: $0.y, half: $0.half) }, max(1, Double(all.count) / 14))
    }

    /// Where the dots of one direction of a line are: how far along, how bright,
    /// and which of the line's dots it is.
    static func dots(_ l: Line, wide w: CGFloat, crowd: Double) -> [(at: Double, light: Double, n: Int)] {
        let many = (3 + Double(w) * 1.9) / crowd
        return (0..<Int(many.rounded(.up))).map { i in
            let from = (Double(i) * 0.618 + Double(l.seed) * 0.37).truncatingRemainder(dividingBy: 1), q = (from + l.run * 0.085 * (1 + Double(i % 3) * 0.16)).truncatingRemainder(dividingBy: 1)
            return (q, min(1, many - Double(i)) * min(1, q / 0.05, (1 - q) / 0.05), i)
        }
    }
}

/// A speed that counts up or down to its new value.
struct NetRateCount: View {
    let bytes: Bytes; var short = false, moving = true
    @State private var shown: Bytes?
    var body: some View {
        let b = moving ? shown ?? bytes : bytes
        (short ? NetRate.one(b) : NetRate.both(b)).task(id: bytes) {
            guard moving, let from = shown, from != bytes else { shown = bytes; return }
            for i in 1...5 {
                try? await Task.sleep(for: .milliseconds(Int(NetMotion.glide * 1000 / 5))); guard !Task.isCancelled else { return }
                shown = i == 5 ? bytes : Self.between(from, bytes, Double(NetGlide.ease(Double(i) / 5)))
            }
        }
    }
    static func between(_ a: Bytes, _ b: Bytes, _ u: Double) -> Bytes {
        func mix(_ x: UInt64, _ y: UInt64) -> UInt64 { UInt64(max(0, Double(x) + (Double(y) - Double(x)) * u)) }
        return Bytes(rx: mix(a.rx, b.rx), tx: mix(a.tx, b.tx))
    }
}
