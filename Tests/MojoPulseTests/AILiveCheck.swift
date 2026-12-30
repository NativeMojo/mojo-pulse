@testable import AIModel
import Foundation
import Testing
@testable import MojoPulse

/// How busy each AI tool on this Mac is, reading by reading, to check the rule
/// for "Busy" against real use. Only when asked:
/// PULSE_LIVE=1 swift test --skip-build --filter AILiveCheck
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["PULSE_LIVE"] != nil)) struct AILiveCheck {
    @Test func howBusy() async throws {
        let reader = AIReader(); reader.watch("ai", true); defer { reader.stop() }
        var all: [String: [(cpu: Double, net: Double, top: Double)]] = [:], order: [String] = []
        for i in 0..<24 {
            let (s, ok, _) = await reader.read(watched: true); #expect(ok)
            if i > 1 { for e in s.engines where e.running {
                if all[e.id] == nil { order.append(e.id) }
                let l = s.lines(of: e.id), per = (s.upTo - 5..<s.upTo).map { t in l.reduce(0.0) { $0 + Double($1.seconds[t]?.total ?? 0) } }
                all[e.id, default: []].append((e.cpu ?? 0, per.reduce(0, +) / 5000, (per.max() ?? 0) / 1000))
            } }
            try await Task.sleep(for: .seconds(2))
        }
        for e in order { let a = all[e]!; print("LIVE \(e) cpu", a.map { String(format: "%.2f", $0.cpu) }.joined(separator: " ")); print("LIVE \(e) KB/s", a.map { String(format: "%.0f", $0.net) }.joined(separator: " ")) }
    }

    /// Plays 40 seconds of this Mac's real traffic through the map: second by
    /// second what moved, and how many dots were on the way. PULSE_LIVE_VIA
    /// names the program to follow.
    @MainActor @Test func dotsFollowTheData() async throws {
        let via = ProcessInfo.processInfo.environment["PULSE_LIVE_VIA"] ?? "curl", reader = AIReader(); reader.watch("ai", true); defer { reader.stop() }
        let motion = AIMotion(); var map: AIMapLayout?, busy = AIBusy(), moved: [Int: Bytes] = [:], dots: [Int: (Int, Int)] = [:], width: [Int: CGFloat] = [:], quiet = 0, wrong = 0, states: [String] = []
        let feed = Task { @MainActor in
            while !Task.isCancelled {
                let (s, ok, model) = await reader.read(watched: true); #expect(ok); busy.take(s); map = AIMapLayout.make(s, busy: busy, model: model?.name)
                for l in s.lines where l.via == via { for (t, b) in l.seconds where t < s.upTo { moved[t] = max(moved[t]?.total ?? 0, b.total) == b.total ? b : moved[t] } }
                states.append(busy.level.keys.sorted().joined(separator: "+")); try? await Task.sleep(for: .seconds(2))
            }
        }
        let start = Date().timeIntervalSince1970
        while Date().timeIntervalSince1970 - start < 40 {
            let t = Date().timeIntervalSince1970
            if let map {
                motion.step(map, at: t, k: 1)
                for l in motion.lines(at: t, k: 1) {
                    let any = l.out.dots.count + l.back.dots.count
                    if l.f.program == nil || l.f.program.map({ "\($0)".contains("\"\(via)\"") }) == true, l.f.program != nil { let k = Int(t); dots[k] = (max(dots[k]?.0 ?? 0, l.out.dots.count), max(dots[k]?.1 ?? 0, l.back.dots.count)); width[k] = max(width[k] ?? 0, l.back.width) }
                    // A line whose newest seconds are all empty shows no dots.
                    if !AIMapLayout.moves(l.f.seconds, upTo: map.upTo + 1), l.f.seconds.values.allSatisfy({ max($0.rx, $0.tx) < AIMapLayout.least }), l.f.id != "model" { quiet += 1; if any > 0, l.f.seconds.isEmpty { wrong += 1 } }
                }
            }
            try await Task.sleep(for: .milliseconds(40))
        }
        feed.cancel(); let from = Int(start)
        for k in from..<from + 40 { print("LIVE", k - from, "KB in", (moved[k]?.rx ?? 0) / 1000, "out", (moved[k]?.tx ?? 0) / 1000, "| dots out", dots[k]?.0 ?? 0, "in", dots[k]?.1 ?? 0, String(format: "width %.1f", width[k] ?? 0)) }
        print("LIVE still lines", quiet, "of those with dots left", wrong, "| busy", states.joined(separator: ","))
    }

    /// What the menu's small map says about this Mac, before it is opened and while it is open:
    /// how many dots were on their way, next to what really moved to the place it names.
    @MainActor @Test func homeMap() async throws {
        let ai = AIMonitor(database: nil, defaults: nil), motion = AIMotion(.home); ai.start(); try await Task.sleep(for: .seconds(4))
        func strip() -> HomeStrip? { .live(ai, since: opened, folded: folds) }; var opened: Date?, folds: Bool?
        print("LIVE closed:", strip().map { "\($0.title), \($0.rows.map { "\($0.name) \($0.place ?? "-")" }), one line: \($0.folded)" } ?? "nothing")
        opened = Date(); folds = false; ai.menuOpened(); defer { ai.menuClosed(); ai.stop() }
        let start = Int(Date().timeIntervalSince1970); var moved: [Int: Bytes] = [:], dots: [Int: Int] = [:], said: [String] = [], wrong = 0, still = 0
        while Int(Date().timeIntervalSince1970) - start < 28 {
            let t = Date().timeIntervalSince1970
            if let h = strip() {
                motion.step(h.map, at: t, k: 1); if said.last != h.title { said.append(h.title) }
                for r in h.rows { for (s, b) in r.seconds where s < h.upTo - 1 && r.id == h.rows[0].id { moved[s] = b } }
                for l in motion.lines(at: t, k: 1) {
                    let n = l.out.dots.count + l.back.dots.count; if l.f.id == h.rows.first?.id { dots[Int(t)] = max(dots[Int(t)] ?? 0, n) }
                    // Nothing moved in anything that is still known, and dots are on their way all the same.
                    if l.f.seconds.values.allSatisfy({ max($0.rx, $0.tx) < AIMapLayout.least }) { still += 1; if n > 0 { wrong += 1 } }
                }
            }
            try await Task.sleep(for: .milliseconds(40))
        }
        print("LIVE said:", said.joined(separator: " > ")); print("LIVE KB:", (start..<start + 28).map { "\((moved[$0]?.total ?? 0) / 1000)" }.joined(separator: " ")); print("LIVE dots:", (start..<start + 28).map { "\(dots[$0] ?? 0)" }.joined(separator: " "))
        print("LIVE still lines", still, "of those with dots", wrong); #expect(wrong == 0)
    }
}
