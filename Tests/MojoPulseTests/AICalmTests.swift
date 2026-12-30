@testable import AIModel
import XCTest
@testable import MojoPulse

/// The AI map shows what really moves: dots only for data, and what is over leaves.
final class AICalmTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_798_000_020), t = 1_798_000_020
    var minute: Int { FlowWatcher.minute(now) }
    /// `ago`: minutes since it last moved something. `kb`: a second, for the past seconds.
    func line(_ ai: String, _ via: String?, _ place: String, ago: Int, out: UInt64 = 4_000_000, kb: Int = 0, for n: Int = 8) -> Line {
        Line(engine: ai, via: via, place: Place(name: place, sure: .service), minutes: [minute - ago: Bytes(rx: 1_000_000, tx: out)], seconds: kb == 0 ? [:] : Dictionary(uniqueKeysWithValues: (1...n).map { (t - $0, Bytes(tx: UInt64(kb) * 1000)) }), addresses: [place], info: RouteInfo(process: via ?? ai, last: now))
    }
    func state(_ id: String, _ name: String, running: Bool = true, cpu: Double? = 0, _ programs: [String: Int] = [:]) -> AIState { AIState(id: id, name: name, app: true, commandLine: true, running: running, processes: running ? 9 : 0, programs: programs, cpu: running ? cpu : nil) }
    func snap(_ e: [AIState], _ l: [Line]) -> Snapshot { var s = Snapshot(); s.taken = now; s.upTo = t; s.watchedSince = now.addingTimeInterval(-3600); s.engines = e; s.lines = l; return s }

    // MARK: Seconds

    func testAnAmountGoesToTheSecondsItBelongsTo() {
        XCTAssertEqual(FlowWatcher.spread(Bytes(rx: 5, tx: 9), over: 2, to: now).map(\.0), [t]); XCTAssertEqual(FlowWatcher.spread(Bytes(rx: 5, tx: 9), over: 2, to: now)[0].1, Bytes(rx: 5, tx: 9))
        let half = FlowWatcher.spread(Bytes(rx: 0, tx: 10_000), over: 10, to: now); XCTAssertEqual(half.count, 10); XCTAssertTrue(half.allSatisfy { $0.1.tx == 1000 }); XCTAssertEqual(Set(half.map(\.0)), Set(t - 9...t))
        XCTAssertEqual(FlowWatcher.spread(Bytes(rx: 0, tx: 600_000), over: 600, to: now).count, FlowWatcher.keptSeconds, "opening the page is not one big burst")
        XCTAssertTrue(FlowWatcher.spread(Bytes(rx: 3, tx: 2), over: 60, to: now).isEmpty)
    }
    func testSecondsReachTheLineAndWhoComesIn() {
        var r = FlowWatcher.Reading(); r.at = now; let a = Route(engine: "claude", via: "git", remote: "1.1.1.1"), b = Route(engine: "claude", via: "git", remote: "1.1.1.2"), i = Route(engine: "claude", via: "node", remote: "127.0.0.1", loopback: true, incomingPort: 5173, peer: "Google Chrome")
        for x in [a, b, i] { r.routes[x] = RouteInfo(process: "git", connections: 2); r.minutes[minute, default: [:]][x] = Bytes(rx: 1, tx: 5); r.seconds[t - 1, default: [:]][x] = Bytes(rx: 2, tx: 4) }
        let (lines, inc) = Snapshot.group(r) { _ in Place(name: "GitHub", sure: .service) }
        XCTAssertEqual(lines.count, 1); XCTAssertEqual(lines[0].seconds, [t - 1: Bytes(rx: 4, tx: 8)])
        XCTAssertEqual(inc.count, 1); XCTAssertEqual(inc[0].connections, 2); XCTAssertEqual(inc[0].seconds, [t - 1: Bytes(rx: 2, tx: 4)]); XCTAssertEqual(inc[0].minutes, [minute: Bytes(rx: 1, tx: 5)])
    }

    /// The moment that matters most: one program sends a lot to many new addresses at once.
    func testManyUnusualPlacesAtOnce() {
        let ips = (1...9).map { "203.0.113.\($0)" }, l = ips.map { line("claude", "curl", $0, ago: 0, out: 240_000_000) } + [line("claude", "git", "GitHub", ago: 0)]
        let odd = ips.map { AIOddity(ai: "claude", speaker: "Claude", via: "curl", place: $0, sent: 240_000_000, minutes: 1, pid: 1, path: "", chain: [], started: now) }
        var s = snap([state("claude", "Claude", ["curl": 9, "git": 1])], l); s.incoming = [Incoming(engine: "claude", via: "curl", port: 8000, from: "192.168.1.9", thisMac: false)]
        for width in [560.0, 900] { let m = AIMapLayout.make(s, oddities: odd, width: width); XCTAssertEqual(m.node(.program("claude", "curl"))?.warn, true); XCTAssertNotNil(m.node(.place(ips[0]))) }
        XCTAssertTrue(HomeStrip.make(s, busy: AIBusy(), oddities: odd, learning: false, blind: false, now: now)?.rows.first?.odd == true)
    }

    // MARK: Busy or quiet

    func testOpenIsNotBusy() {
        var b = AIBusy(); b.take(snap([state("claude", "Claude", cpu: 0.12), state("chatgpt", "ChatGPT", cpu: 1.4), state("gemini", "Gemini", running: false)], [line("claude", nil, "Anthropic", ago: 0, kb: 4)]))
        XCTAssertFalse(b.contains("claude"), "an open app's chatter is not work"); XCTAssertTrue(b.contains("chatgpt")); XCTAssertFalse(b.contains("gemini"))
        XCTAssertGreaterThanOrEqual(b.level["chatgpt"]!, 0.4); XCTAssertLessThanOrEqual(b.level["chatgpt"]!, 1)
        b = AIBusy(); b.take(snap([state("claude", "Claude", cpu: 0.02)], [line("claude", nil, "Anthropic", ago: 0, kb: 30)])); XCTAssertTrue(b.contains("claude"), "it moves a lot")
        b = AIBusy(); b.take(snap([state("ollama", "Ollama", cpu: 0.09)], [])); XCTAssertTrue(b.contains("ollama"), "a model asks little of the processor while it answers")
        b = AIBusy(); b.take(snap([state("claude", "Claude", cpu: nil)], [])); XCTAssertFalse(b.contains("claude"), "nothing is known yet")
    }
    func testAShortPauseIsStillWork() {
        var b = AIBusy(), s = snap([state("claude", "Claude", cpu: 2)], []); b.take(s)
        s.engines = [state("claude", "Claude", cpu: 0)]; s.taken = now.addingTimeInterval(2); b.take(s); XCTAssertTrue(b.contains("claude"))
        s.taken = now.addingTimeInterval(6); b.take(s); XCTAssertTrue(b.contains("claude"))
        s.taken = now.addingTimeInterval(14); b.take(s); XCTAssertFalse(b.contains("claude")); XCTAssertTrue(b.was("claude", [], in: minute), "the minute it worked in is remembered")
        s.engines = [state("claude", "Claude", running: false)]; s.taken = now.addingTimeInterval(3); var c = AIBusy(); c.take(snap([state("claude", "Claude", cpu: 2)], [])); c.take(s); XCTAssertFalse(c.contains("claude"), "closed is not busy")
    }
    func testTheWords() {
        func w(_ e: AIState, busy: Bool, online: Bool = false, model: String? = nil, last: TimeInterval? = nil, sessions: [String] = []) -> String {
            var r = AIRecord(); r.sessions = sessions.map { Session(folder: "/w/\($0)", model: "", approval: "", commands: 1, started: now, last: now) }
            return AIFacts.doing(e, busy: busy, record: r, online: online, model: model, lastUsed: last.map { now.addingTimeInterval(-$0) }, project: { ($0 as NSString).lastPathComponent }, now: now)
        }
        let claude = state("claude", "Claude"), ollama = state("ollama", "Ollama"), off = state("grok", "Grok", running: false)
        XCTAssertEqual(w(claude, busy: true, sessions: ["a", "b"]), "Busy: 2 sessions in 2 folders"); XCTAssertEqual(w(claude, busy: true, sessions: ["a"]), "Busy: 1 session in a"); XCTAssertEqual(w(claude, busy: false, sessions: ["a", "b"]), "Quiet: 2 sessions open")
        XCTAssertEqual(w(claude, busy: false), "Quiet, the app is open"); XCTAssertEqual(w(claude, busy: true, online: true), "Busy: using the internet"); XCTAssertEqual(w(claude, busy: true), "Busy: working on this Mac")
        XCTAssertEqual(w(ollama, busy: false, model: "llama"), "Quiet, llama model is loaded"); XCTAssertEqual(w(ollama, busy: true, model: "llama"), "Busy: answering with llama")
        XCTAssertEqual(w(off, busy: false), "Not running"); XCTAssertEqual(w(off, busy: false, last: 86400), "Not running, last used yesterday"); XCTAssertTrue(w(off, busy: false, last: 60).hasPrefix("Not running, closed at "))
        XCTAssertEqual(AIFacts.headline([claude, ollama, off]) { $0 == "claude" }, "1 of 3 AI tools is busy. Nothing unusual."); XCTAssertEqual(AIFacts.headline([claude, ollama]) { _ in true }, "2 of 2 AI tools are busy. Nothing unusual.")
        XCTAssertEqual(AIFacts.headline([claude, ollama]) { _ in false }, "All AI tools are quiet. Nothing unusual."); XCTAssertEqual(AIFacts.headline([off, off]) { _ in false }, "No AI tool is running."); XCTAssertEqual(AIFacts.headline([claude]) { _ in false }, "Claude is quiet. Nothing unusual.")
        XCTAssertEqual(AIFacts.arrows(Bytes(rx: 9_000_000, tx: 38_000_000)), "↑ 38 ↓ 9 MB"); XCTAssertEqual(AIFacts.arrows(Bytes(rx: 14_000_000, tx: 100)), "↑ <1 ↓ 14 MB")
    }

    // MARK: What stays on the map

    func testFinishedThingsLeaveAfterFiveMinutes() {
        let e = [state("claude", "Claude", ["node": 6, "zsh": 2]), state("gemini", "Gemini", running: false)]
        func map(_ ago: Int) -> AIMapLayout { AIMapLayout.make(snap(e, [line("claude", nil, "Anthropic", ago: 0), line("claude", "git", "GitHub", ago: ago), line("claude", "node", "npm registry", ago: ago)])) }
        var m = map(5); XCTAssertEqual(m.node(.program("claude", "git"))?.note, "finished"); XCTAssertEqual(m.node(.program("claude", "node"))?.kind, .program); XCTAssertNotNil(m.node(.place("GitHub"))); XCTAssertNil(m.node(.morePlaces)); XCTAssertEqual(m.node(.ai("gemini"))?.note, "Not running")
        m = map(6); XCTAssertNil(m.node(.program("claude", "git")), "it is over"); XCTAssertEqual(m.node(.program("claude", "node"))?.kind, .chip, "it still runs, without the network")
        XCTAssertNil(m.node(.place("GitHub"))); XCTAssertEqual(m.node(.morePlaces)?.name, "2 more places"); XCTAssertEqual(m.node(.morePlaces)?.note, "Not in use now"); XCTAssertEqual(Set(m.folded), ["GitHub", "npm registry"])
        XCTAssertLessThan(m.size.height, map(5).size.height, "the map gets shorter")
        let rest = AIMapLayout.make(snap([state("claude", "Claude", running: false)], [line("claude", nil, "Anthropic", ago: 20)])); XCTAssertEqual(rest.node(.morePlaces)?.name, "1 place"); XCTAssertTrue(rest.lanes.isEmpty && rest.flows.isEmpty); XCTAssertEqual(rest.size.height, 176)
        // An AI that was closed a moment ago is still there, with where it went.
        let closed = AIMapLayout.make(snap([state("claude", "Claude", running: false)], [line("claude", nil, "Anthropic", ago: 2)])); XCTAssertEqual(closed.lanes.count, 1); XCTAssertEqual(closed.node(.ai("claude"))?.note, "Not running"); XCTAssertNotNil(closed.node(.place("Anthropic")))
    }
    func testGoingBackBringsThemBack() {
        let e = [state("claude", "Claude", ["node": 6])], l = [line("claude", nil, "Anthropic", ago: 0), line("claude", "git", "GitHub", ago: 12, kb: 90)], m = AIMapLayout.make(snap(e, l), busy: AIBusy(level: ["claude": 1], past: [:]), minute: minute - 12)
        XCTAssertEqual(m.node(.program("claude", "git"))?.note, "finished"); XCTAssertEqual(m.node(.place("GitHub"))?.note, "4 MB out, 1 MB in"); XCTAssertEqual(m.node(.ai("claude"))?.note, "Was busy", "it moved more than chatter then")
        XCTAssertNil(m.node(.place("Anthropic"))); XCTAssertEqual(m.node(.morePlaces)?.note, "Nothing"); XCTAssertTrue(m.flows.allSatisfy { $0.then != nil && $0.seconds.isEmpty }, "the past stands still")
        XCTAssertEqual(AIMapLayout.make(snap(e, l), minute: minute - 30).node(.ai("claude"))?.note, "Was quiet")
    }
    @MainActor func testSomethingUnusualStaysUntilLookedAt() {
        let odd = AIOddity(ai: "claude", speaker: "Claude", via: "python", place: "203.0.113.7", sent: 240_000_000, minutes: 6, pid: 1, path: "", chain: [], started: now, address: "203.0.113.7")
        let m = AIMapLayout.make(snap([state("claude", "Claude")], [line("claude", "python", "203.0.113.7", ago: 30, out: 240_000_000)]), oddities: [odd])
        XCTAssertEqual(m.node(.program("claude", "python"))?.warn, true); XCTAssertEqual(m.node(.place("203.0.113.7"))?.note, "240 MB out, new address"); XCTAssertEqual(m.flows.first?.warn, true)
        let ai = AIMonitor(database: nil, defaults: nil), with = snap([state("claude", "Claude")], [line("claude", "python", "203.0.113.7", ago: 30, out: 240_000_000)]), gone = snap([state("claude", "Claude")], [])
        ai.note([odd], with); XCTAssertEqual(ai.signal.oddities.count, 1); ai.note([], gone)
        XCTAssertEqual(ai.oddities.map(\.id), [odd.id], "it is over, and nobody has looked"); XCTAssertTrue(ai.signal.oddities.isEmpty, "the alert follows what goes on now"); XCTAssertEqual(ai.withKept(gone).lines.count, 1); XCTAssertEqual(ai.withKept(with).lines.count, 1)
        ai.looked(at: .place("Anthropic")); ai.note([], gone); XCTAssertEqual(ai.oddities.count, 1)
        ai.looked(at: .place("203.0.113.7")); ai.note([], gone); XCTAssertTrue(ai.oddities.isEmpty); XCTAssertTrue(ai.withKept(gone).lines.isEmpty)
        // Looked at while it goes on: it stays as long as it does, and leaves when it ends.
        ai.note([odd], with); ai.looked(at: .program("claude", "python")); ai.note([odd], with); XCTAssertEqual(ai.oddities.count, 1); ai.note([], gone); XCTAssertTrue(ai.oddities.isEmpty)
        ai.note([odd], with); ai.note([], gone); XCTAssertEqual(ai.oddities.count, 1, "the next time it counts again")
    }
    func testWhoComesInIsNamedBelow() {
        var s = snap([state("chatgpt", "ChatGPT", ["python": 1, "node": 2]), state("claude", "Claude", running: false)], [line("chatgpt", nil, "OpenAI", ago: 0)])
        var i = Incoming(engine: "chatgpt", via: "python", port: 8000, from: "Google Chrome Helper", thisMac: true, connections: 2); i.minutes = [minute: Bytes(rx: 5000, tx: 9)]; i.seconds = [t - 1: Bytes(rx: 60_000)]; s.incoming = [i]
        for width in [542.0, 902] as [CGFloat] {
            let m = AIMapLayout.make(s, width: width), n = m.node(.coming); XCTAssertEqual(n?.name, "Chrome, coming in"); XCTAssertEqual(n?.note, "from this Mac only"); XCTAssertEqual(m.node(.program("chatgpt", "python"))?.note, "port 8000")
            XCTAssertTrue(m.nodes.allSatisfy { $0.id == .coming || $0.kind == .place || $0.kind == .ports || $0.frame.maxY <= n!.frame.minY }); XCTAssertEqual(m.flows.first { $0.id == "coming" }?.program, .program("chatgpt", "python"))
        }
        i.minutes = [minute - 20: Bytes(rx: 5000, tx: 9)]; s.incoming = [i]; XCTAssertNil(AIMapLayout.make(s).node(.coming), "it is over")
        s.incoming = [Incoming(engine: "chatgpt", via: "python", port: 8000, from: "192.168.1.9", thisMac: false)]; XCTAssertEqual(AIMapLayout.make(s).node(.coming)?.warn, true, "from outside this Mac it always shows")
    }

    // MARK: Dots

    func testNoDotsWithoutData() {
        XCTAssertNil(AIMotion.dots(0)); XCTAssertNil(AIMotion.dots(1999)); XCTAssertEqual(AIMotion.dots(2000)?.count, 1); XCTAssertEqual(AIMotion.dots(900_000_000)?.count, 7)
        XCTAssertLessThan(AIMotion.dots(9_000)!.size, AIMotion.dots(900_000)!.size); XCTAssertLessThanOrEqual(AIMotion.dots(.max)!.size, 9.5)
        XCTAssertEqual(AIMotion.width(100), AIMotion.thin); XCTAssertLessThan(AIMotion.width(20_000), AIMotion.width(2_000_000)); XCTAssertLessThanOrEqual(AIMotion.width(1e12), 8)
    }
    @MainActor func testDotsLeaveWithTheDataAndThenStop() {
        let e = [state("claude", "Claude")], busy = AIMapLayout.make(snap(e, [line("claude", nil, "Anthropic", ago: 0, kb: 40, for: 6), line("claude", nil, "GitHub", ago: 0)])), m = AIMotion(), start = Double(t)
        m.step(busy, at: start, k: 1); func dots(_ at: Double) -> [String: (out: Int, back: Int)] { Dictionary(uniqueKeysWithValues: m.lines(at: at, k: 1).map { ($0.f.place.map { "\($0)" } ?? "", ($0.out.dots.count, $0.back.dots.count)) }) }
        var seen = 0; for i in 1...20 { let at = start + Double(i) / 10; m.step(busy, at: at, k: 1); let d = dots(at); seen = max(seen, d["place(\"Anthropic\")"]!.out); XCTAssertEqual(d["place(\"Anthropic\")"]!.back, 0, "nothing came back"); XCTAssertEqual(d["place(\"GitHub\")"]!.out, 0, "connected, but nothing moves") }
        XCTAssertGreaterThan(seen, 3); XCTAssertFalse(m.rests(at: start + 2))
        // The data stops: the last dots arrive, then the line is thin and still.
        var at = start + 2; while at < start + 16 { at += 0.1; m.step(busy, at: at, k: 1) }
        XCTAssertTrue(m.rests(at: at)); XCTAssertTrue(m.lines(at: at, k: 1).allSatisfy { abs($0.out.width - AIMotion.thin) < 0.01 && $0.out.lit < 0.01 })
    }
    @MainActor func testASecondIsPlayedOnce() {
        // The same second in many readings and frames gives the same dots.
        let e = [state("claude", "Claude")], l = [line("claude", nil, "Anthropic", ago: 0, kb: 40, for: 1)], m = AIMotion(), n = AIMotion.dots(40_000)!.count
        let map = AIMapLayout.make(snap(e, l)); var most = 0
        for i in 0..<40 { var x = map; x.upTo = t + i / 10; let at = Double(t) + 1.5 + Double(i) / 10; m.step(x, at: at, k: 1); most = max(most, m.lines(at: at, k: 1).reduce(0) { $0 + $1.out.dots.count }) }
        XCTAssertEqual(most, n)
    }
    @MainActor func testThePastStandsStill() {
        let map = AIMapLayout.make(snap([state("claude", "Claude")], [line("claude", nil, "Anthropic", ago: 12, kb: 90)]), minute: minute - 12), m = AIMotion(); m.step(map, at: Double(t), k: 1)
        let l = m.lines(at: Double(t), k: 1); XCTAssertEqual(l.count, 1); XCTAssertTrue(l[0].out.dots.isEmpty); XCTAssertGreaterThan(l[0].out.width, 2)
    }
    @MainActor func testThingsGlideToTheirNewPlace() {
        let e = [state("claude", "Claude"), state("ollama", "Ollama")], m = AIMotion(), a = AIMapLayout.make(snap(e, [line("claude", nil, "Anthropic", ago: 0), line("claude", "git", "GitHub", ago: 5), line("claude", "curl", "npm registry", ago: 5)])), b = AIMapLayout.make(snap(e, [line("claude", nil, "Anthropic", ago: 0)]))
        let from = a.node(.ai("ollama"))!.y, to = b.node(.ai("ollama"))!.y; XCTAssertGreaterThan(from, to)
        m.step(a, at: 100, k: 1); m.step(b, at: 100.1, k: 1); m.step(b, at: 100.5, k: 1); let mid = m.spot(.ai("ollama"), at: 100.5)!.frame.midY; XCTAssertLessThan(mid, from); XCTAssertGreaterThan(mid, to); XCTAssertNotNil(m.spot(.program("claude", "git"), at: 100.5), "it fades out")
        m.step(b, at: 101.2, k: 1); XCTAssertEqual(m.spot(.ai("ollama"), at: 101.2)!.frame.midY, to, accuracy: 0.01); XCTAssertNil(m.spot(.program("claude", "git"), at: 101.2))
        m.step(a, at: 300, k: 1); XCTAssertEqual(m.spot(.ai("ollama"), at: 300)!.frame.midY, from, accuracy: 0.01, "after a while away it starts where things are"); m.step(b, at: 300.1, k: 1, jump: true); XCTAssertEqual(m.spot(.ai("ollama"), at: 300.1)!.frame.midY, to, accuracy: 0.01)
    }
}
