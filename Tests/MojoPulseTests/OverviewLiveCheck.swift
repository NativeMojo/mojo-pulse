import Foundation
import Testing
@testable import MojoPulse

/// Runs the real test on this Mac's connection. Only when asked, since it moves
/// up to 1 GB: PULSE_LIVE=1 swift test --skip-build --filter OverviewLiveCheck
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["PULSE_LIVE"] != nil)) @MainActor struct OverviewLiveCheck {
    private func run(quick: Bool) async throws -> (SpeedTestResult?, [String], Double) {
        let e = SpeedTestEngine(database: nil, wifi: WiFiCollector()), t0 = Date(); var seen: [String] = []; e.run(quick: quick)
        while e.phase.isRunning, Date().timeIntervalSince(t0) < 50 {
            let l = e.live, s = "\(l.stage) \(Int(l.progress * 100))% \(l.secondsLeft)s down \(l.down ?? 0) up \(l.up ?? 0) \(l.now)"; if s != seen.last { seen.append(s) }
            try await Task.sleep(for: .milliseconds(250))
        }
        return (e.result, seen, Date().timeIntervalSince(t0))
    }
    private func show(_ r: SpeedTestResult?, _ seen: [String], _ s: Double) {
        guard var f = r?.facts else { print("LIVE no result", seen.suffix(3)); return }
        // Nothing that names this network belongs in a log.
        f.resolver = nil; f.vpnName = nil; f.otherApp = nil
        print("LIVE took \(String(format: "%.1f", s)) s\nLIVE \(f)"); let st = TestStory(f)
        print("LIVE", st.head.title, "|", st.head.text, "|", st.found); for c in st.checks { print("LIVE  ", c.title, "|", c.text, "|", c.value, "|", c.word) }; for t in NetDoctor.tries(st.found, f) { print("LIVE  try", t.title, "|", t.text) }
        for l in seen.enumerated() where l.offset % max(1, seen.count / 14) == 0 { print("LIVE    ", l.element) }
    }
    @Test func quick() async throws { let (r, s, t) = try await run(quick: true); show(r, s, t); #expect(r?.facts?.block == nil && t < 15) }
    @Test func full() async throws { let (r, s, t) = try await run(quick: false); show(r, s, t); #expect(r?.downMbps ?? 0 > 0 && r?.upMbps ?? 0 > 0 && t < 40) }
    @Test func watching() async throws {
        let w = PathWatch(); let t = Task { await w.run(wifi: true) { false } }; try await Task.sleep(for: .seconds(19)); t.cancel()
        print("LIVE watch", w.live.rounds.count, "rounds", w.live.rounds.last as Any, "others near", w.air?.others.count as Any, "link", w.air?.link as Any, "free", w.air.flatMap(Air.free) as Any, "router found", w.router != nil)
        #expect(w.live.rounds.count >= 4 && w.live.rounds.contains { $0.internet != nil } && w.live.rounds.contains { $0.router != nil })
    }
}
