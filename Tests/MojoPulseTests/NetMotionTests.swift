@testable import AIModel
import CoreGraphics
import Foundation
import Testing
@testable import MojoPulse

/// The Live view must never jump: not its lines, its rings or its dots.
@MainActor struct NetMotionTests {
    private let frame = 1.0 / 24, wifi = NetSampleData.wifi, vpn = NetSampleData.vpn
    private func use(_ a: String, _ ip: String, _ b: UInt64, _ w: NetWay? = nil) -> NetUse { NetUse(app: a, remote: ip, way: w ?? wifi, bytes: Bytes(rx: b, tx: b / 3)) }
    private func flow(_ u: [NetUse], _ o: NetOrder = NetOrder()) -> NetFlow { NetFlow.make(now: u.filter { $0.bytes.total > 0 }, around: u, busy: u, book: NetBook(), order: o) }
    private func name(_ s: NetFlow.Stream) -> String { "\(s.app) \(s.way.name) \(s.place)" }

    /// Made-up traffic where something starts, stops or changes at every reading.
    private func reading(_ k: Int) -> [NetUse] {
        func r(_ a: Int, _ b: Int) -> Int { var x = UInt64(a &* 374761393 &+ b &* 668265263 &+ 12345); x = (x ^ (x >> 13)) &* 1274126177; return Int((x ^ (x >> 16)) % 1000) }
        return (0..<26).compactMap { i in r(i, k / (2 + i % 3)) < 620 ? use("app\(i % 8)", "8.8.\(i % 7).\(i % 4)", UInt64(r(i, k) * r(i + 50, k) * 3), i % 5 == 0 ? vpn : nil) : nil }
    }

    @Test("Nothing jumps while connections come and go")
    func smooth() {
        let m = NetMotion(), order = NetOrder(); var before: [String: NetMotion.Line] = [:], ringsBefore: [NetWay: NetMotion.Ring] = [:], dotsBefore: [String: [Int: Double]] = [:], f = NetFlow(), old = NetFlow()
        var most: CGFloat = 0, mostRing: CGFloat = 0, popped = 0, dotJumps = 0, was: CGFloat = 0, seen = 0
        for i in 0..<Int(90 / frame) {
            let t = 100 + Double(i) * frame
            if i % 36 == 0 { old = f; f = flow(reading(i / 36), order); for s in f.streams { if let o = old.streams.first(where: { name($0) == name(s) }) { was = max(was, abs(o.gy - s.gy), abs(o.y1 - s.y1), abs(o.y2 - s.y2)) } } }
            m.step(f, at: t); let lines = m.lines(at: t), crowd = m.crowd(at: t); var now: [String: NetMotion.Line] = [:], dots: [String: [Int: Double]] = [:]; seen = max(seen, lines.count)
            for l in lines {
                let k = name(l.s); now[k] = l; #expect(l.s.gy.isFinite && l.out.isFinite && l.back.isFinite && (0...1).contains(l.light) && (0...1).contains(l.grown))
                if let b = before[k] { most = max(most, abs(b.s.y1 - l.s.y1), abs(b.s.gy - l.s.gy), abs(b.s.y2 - l.s.y2)); if abs(b.light - l.light) > 0.2 || abs(b.out - l.out) > 1.5 || abs(b.back - l.back) > 1.5 { popped += 1 } } else if i > 0, l.light > 0.1 { popped += 1 }
                for d in NetMotion.dots(l, wide: 6, crowd: crowd) where d.light > 0.02 { dots[k, default: [:]][d.n] = d.at; if let b = dotsBefore[k]?[d.n], min(abs(d.at - b), 1 - abs(d.at - b)) > 0.02 { dotJumps += 1 } }
            }
            for (k, b) in before where now[k] == nil && b.light > 0.1 { popped += 1 }
            let rings = m.rings(at: t); for r in rings { if let b = ringsBefore[r.way] { mostRing = max(mostRing, abs(b.y - r.y), abs(b.half - r.half)) } }
            before = now; dotsBefore = dots; ringsBefore = Dictionary(uniqueKeysWithValues: rings.map { ($0.way, $0) })
        }
        print("MOTION targets moved up to \(Int(was)) px, the most in one frame \(String(format: "%.1f", most)) px, rings \(String(format: "%.1f", mostRing)) px, lines \(seen)")
        #expect(was > 40, "the traffic must really move things"); #expect(most < was * 0.12); #expect(mostRing < 12); #expect(popped == 0); #expect(dotJumps == 0)
    }

    @Test("A new line grows out of its app, and a quiet one stays three seconds and then fades")
    func lifeOfALine() {
        let m = NetMotion(), o = NetOrder(), a = use("a", "8.8.8.8", 9000), b = use("b", "9.9.9.9", 9000)
        func quiet(_ u: NetUse) -> NetUse { var q = u; q.bytes = Bytes(); return q }
        func run(_ u: [NetUse], _ from: Double, _ to: Double, hold: Double = NetMotion.hold) -> [NetMotion.Line] { let f = flow(u, o); var t = from; while t < to { m.step(f, at: t, hold: hold); t += frame }; m.step(f, at: to, hold: hold); return m.lines(at: to) }
        #expect(run([a], 0, 0).map(\.grown) == [1], "what is there when the page opens is simply there")
        let new = run([a, b], 0.05, 0.4); #expect(new.count == 2); #expect(new[1].grown > 0 && new[1].grown < 0.5)
        #expect(run([a, b], 0.45, 2).allSatisfy { $0.grown == 1 && $0.light == 1 })
        let held = run([a, quiet(b)], 2.05, 4.8); #expect(held.count == 2 && held[1].light == 1 && held[1].back > 0)
        let going = run([a, quiet(b)], 4.85, 5.6); #expect(going.count == 2 && going[1].light < 1 && going[1].light > 0)
        #expect(run([a, quiet(b)], 5.65, 6.6).count == 1)
        #expect(run([a, b], 6.65, 8).allSatisfy { $0.light == 1 })
        // Looking back at one minute shows that minute and nothing from before.
        #expect(run([a], 8.05, 9.3, hold: 0).count == 1)
    }

    @Test("After a while out of sight, everything is simply where it belongs")
    func comingBack() {
        let m = NetMotion(), one = flow([use("a", "8.8.8.8", 9000)]), two = flow((0..<6).map { use("app\($0)", "8.8.8.\($0)", 9000) })
        m.step(one, at: 10); m.step(two, at: 50); let l = m.lines(at: 50)
        #expect(l.count == 6 && l.allSatisfy { $0.grown == 1 && $0.light == 1 })
        #expect(Set(l.map(\.s.gy)) == Set(two.streams.map(\.gy))); #expect(m.rings(at: 50) == NetMotion.still(two, run: 0).rings)
        // The first connection after all was quiet does grow.
        let n = NetMotion(); n.step(flow([]), at: 0); n.step(one, at: 30); #expect(n.lines(at: 30).map(\.grown) == [0])
    }

    @Test("Lines keep their place beside each other however busy each one is")
    func neverSwap() {
        let o = NetOrder(), ids = [("a", "8.8.8.1"), ("a", "8.8.8.2"), ("b", "8.8.8.1"), ("b", "8.8.8.2"), ("c", "8.8.8.3"), ("c", "8.8.8.1")]
        func places(_ k: Int) -> [String: [CGFloat]] { Dictionary(uniqueKeysWithValues: flow(ids.enumerated().map { use($1.0, $1.1, UInt64((($0 + k) % 6 + 1) * 4000)) }, o).streams.map { (name($0), [$0.y1, $0.gy, $0.y2]) }) }
        let first = places(0); for k in 1..<6 { #expect(places(k) == first) }
    }

    @Test("Speeds count towards the new value and end on it")
    func counting() {
        let a = Bytes(rx: 1000, tx: 0), b = Bytes(rx: 0, tx: 500)
        #expect(NetRateCount.between(a, b, 0) == a); #expect(NetRateCount.between(a, b, 1) == b); #expect(NetRateCount.between(a, b, 0.5) == Bytes(rx: 500, tx: 250))
    }
}
