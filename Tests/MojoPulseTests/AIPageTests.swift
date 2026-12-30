@testable import AIModel
import XCTest
@testable import MojoPulse

final class AIPageTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_798_000_000)
    var minute: Int { FlowWatcher.minute(now) }
    func line(_ ai: String, _ via: String?, _ place: String, sure: Place.Sure = .unknown, out: UInt64, ago: Int = 1) -> Line {
        Line(engine: ai, via: via, place: Place(name: place, sure: sure), minutes: [minute - ago: Bytes(rx: 1, tx: out)], info: RouteInfo(process: via ?? ai, chain: ["codex", "zsh", via ?? "codex"], first: now.addingTimeInterval(-360)))
    }
    func seen(_ kind: AISeen.Kind, _ ai: String, _ name: String, ago: TimeInterval, allowed: Bool = false) -> AISeen { AISeen(kind: kind, ai: ai, name: name, detail: "", first: now.addingTimeInterval(-ago), last: now, allowed: allowed) }

    // MARK: When to speak up

    func testALotToANewAddressIsReported() {
        let l = [line("chatgpt", "python", "203.0.113.66", out: 240_000_000, ago: 5)], long = now.addingTimeInterval(-9e5)
        let o = AIFacts.oddities(l, seen: [seen(.place, "chatgpt", "203.0.113.66", ago: 300)], watchingSince: long, now: now)
        XCTAssertEqual(o.count, 1); XCTAssertEqual(AIFacts.title(o[0]), "Codex started a program that is sending a lot to a new address")
        XCTAssertEqual(AIFacts.text(o[0]), "python sent 240 MB to 203.0.113.66 in 6 minutes. No AI on this Mac has used that address before.")
        XCTAssertEqual(AIFacts.startedBy(o[0]), "ChatGPT, then Codex, then zsh")
    }
    func testOrdinaryUseIsNotReported() {
        let long = now.addingTimeInterval(-9e5), big = [line("claude", nil, "203.0.113.66", out: 240_000_000)]
        XCTAssertTrue(AIFacts.oddities(big, seen: [], watchingSince: now.addingTimeInterval(-3600), now: now).isEmpty, "first day")
        XCTAssertTrue(AIFacts.oddities(big, seen: [seen(.place, "grok", "203.0.113.66", ago: 90_000)], watchingSince: long, now: now).isEmpty, "another AI used it before")
        XCTAssertTrue(AIFacts.oddities(big, seen: [seen(.place, "claude", "203.0.113.66", ago: 60, allowed: true)], watchingSince: long, now: now).isEmpty, "allowed")
        XCTAssertTrue(AIFacts.oddities([line("claude", nil, "203.0.113.66", out: 49_000_000)], seen: [], watchingSince: long, now: now).isEmpty, "not a lot")
        XCTAssertTrue(AIFacts.oddities([line("claude", nil, "203.0.113.66", out: 240_000_000, ago: 20)], seen: [], watchingSince: long, now: now).isEmpty, "a while ago")
        XCTAssertTrue(AIFacts.oddities([line("claude", nil, "GitHub", sure: .service, out: 240_000_000)], seen: [], watchingSince: long, now: now).isEmpty, "a named service")
    }
    @MainActor func testAlertStaysTheSameWhileItGrows() {
        func alert(_ sent: UInt64) -> Incident { var s = signals(); s.ai.oddities = [AIOddity(ai: "chatgpt", speaker: "Codex", via: "python", place: "203.0.113.66", sent: sent, minutes: 6, pid: 1, path: "", chain: [], started: now)]; return AIDetector().evaluateAll(signals: s)[0] }
        XCTAssertEqual(alert(210_000_000).context, alert(240_000_000).context); XCTAssertEqual(alert(60_000_000).signature, alert(900_000_000).signature)
        XCTAssertEqual(IncidentTemplates.render(alert(240_000_000)).title, "Codex is sending a lot of data")
    }
    /// Allowing or undoing it in one place counts everywhere.
    @MainActor func testAllowAndUndoReachTheAIPage() throws {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sqlite3"); defer { try? FileManager.default.removeItem(at: u) }
        let db = try Database.open(at: u); let old = Date(timeIntervalSinceNow: -60)
        for (ai, kind, name) in [("claude", AISeen.Kind.place, "2001:db8::1"), ("grok", .place, "2001:db8::1"), ("claude", .tool, "maestro"), ("chatgpt", .tool, "maestro")] { try db.aiSave(AISeen(kind: kind, ai: ai, name: name, detail: "", first: old, last: old, allowed: false)) }
        let ai = AIMonitor(database: db, defaults: nil), engine = DetectorEngine(detectors: [], multiDetectors: [], feedback: InMemoryFeedbackStore(), persistence: nil)
        engine.onAllowed = { ai.allowed($0, $1) }
        func allowed() -> [String] { ((try? db.aiSeen()) ?? []).filter(\.allowed).map { "\($0.ai) \($0.name)" }.sorted() }
        let place = AIDetector.signature(place: "2001:db8::1", ai: "claude"), tool = AIDetector.signature(tool: "maestro", ai: "claude")
        engine.muteForever(signature: place); XCTAssertEqual(allowed(), ["claude 2001:db8::1", "grok 2001:db8::1"], "an address counts for every AI")
        engine.muteForever(signature: tool); XCTAssertEqual(allowed().count, 3, "a tool counts for one AI")
        engine.unmute(signature: place); engine.unmute(signature: tool); XCTAssertEqual(allowed(), [])
        engine.muteForever(signature: "cpu:runaway:stuck"); XCTAssertEqual(allowed(), [])
    }
    @MainActor func testOldTimelineIsCleared() throws {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sqlite3"); defer { try? FileManager.default.removeItem(at: u) }
        let db = try Database.open(at: u); let c = Calendar.current.dateComponents([.year, .month, .day], from: Date()), today = c.year! * 10000 + c.month! * 100 + c.day!
        try db.aiAddSlot(day: 20250101, ai: "claude", slot: 5); try db.aiAddSlot(day: today, ai: "claude", slot: 6)
        _ = AIMonitor(database: db, defaults: nil)
        XCTAssertEqual(try db.aiSlots(day: 20250101), [:]); XCTAssertEqual(try db.aiSlots(day: today), ["claude": [6]])
    }
    @MainActor func testAIAlertsOnTheAlertsPage() {
        let o = AIOddity(ai: "chatgpt", speaker: "Codex", via: "python", place: "203.0.113.66", sent: 240_000_000, minutes: 6, pid: 1, path: "", chain: [], started: now)
        var s = signals(); s.ai = AISignal(oddities: [o], newTools: [.init(ai: "chatgpt", name: "computer-use")])
        let g = AlertGroup.make(AIDetector().evaluateAll(signals: s)); XCTAssertEqual(g.count, 2)
        let place = AlertText.make(g[0]), tool = AlertText.make(g[1])
        XCTAssertEqual(place.title, AIFacts.title(o)); XCTAssertEqual(place.row, "python is sending a lot"); XCTAssertEqual(tool.title, "Codex added a tool, computer-use"); XCTAssertEqual(tool.what, "Codex can now see and control the screen with it.")
        XCTAssertEqual((AlertButton.first(for: g[0]) + AlertButton.foot(for: g[0])).map(\.label), ["See AI activity", "Allow", "Remind me in 1 hour", "Dismiss"]); XCTAssertEqual(AlertButton.first(for: g[1]).first?.label, "See access")
    }
    func testNewTodayLeavesOutTheFirstDayAndOldPlaces() {
        let list = [seen(.tool, "chatgpt", "new", ago: 60), seen(.place, "claude", "A", ago: 60), seen(.place, "grok", "A", ago: 9e5), seen(.tool, "claude", "old", ago: 9e5)]
        XCTAssertEqual(AIFacts.newToday(list, watchingSince: now.addingTimeInterval(-9e5), now: now).map(\.name), ["new"])
        XCTAssertTrue(AIFacts.newToday(list, watchingSince: now.addingTimeInterval(-3600), now: now).isEmpty)
    }

    // MARK: Wording

    func testPlans() {
        func p(_ used: Double, _ name: String = "week", asOf: TimeInterval = 0, resets: TimeInterval? = nil) -> AIFacts.Plan { AIFacts.plan("claude", [Limit(name: name, usedPercent: used, resets: resets.map { now.addingTimeInterval($0) }, asOf: now.addingTimeInterval(-asOf))], now: now) }
        XCTAssertEqual(p(37), .init(text: "37% of the week", used: 0.37)); XCTAssertEqual(p(34, "5 hours").text, "34% of 5 hours")
        XCTAssertEqual(p(99, asOf: 2 * 86400), .init(text: "Last known: 99% of the week, 2 days ago", used: nil))
        XCTAssertEqual(p(99, resets: -60).text, "Unknown since it reset"); XCTAssertEqual(AIFacts.plan("claude", nil, now: now).text, "Unknown")
        XCTAssertEqual(AIFacts.plan("ollama", nil).text, "No limit"); XCTAssertEqual(AIFacts.plan("maestro", nil).text, "Uses the other plans")
    }
    func testNames() {
        XCTAssertEqual(AIFacts.model("claude-opus-5-6"), "Opus 5.6"); XCTAssertEqual(AIFacts.model("claude-sonnet-5-6-20261101"), "Sonnet 5.6"); XCTAssertEqual(AIFacts.model("gpt-5.5-codex"), "GPT-5.5 Codex"); XCTAssertEqual(AIFacts.model(""), "Unknown")
        XCTAssertEqual(AIFacts.size(26_400), "26 KB"); XCTAssertEqual(AIFacts.size(1_040_000), "1 MB"); XCTAssertEqual(AIFacts.size(2_460_000), "2.5 MB"); XCTAssertEqual(AIFacts.size(38_200_000), "38 MB"); XCTAssertEqual(AIFacts.size(8_100_000_000), "8.1 GB")
        XCTAssertEqual(AIFacts.gist("cd /a/b && git push origin main"), "git push origin main"); XCTAssertEqual(AIFacts.gist("cd \"/a b\"; S=/x; ls -la\nmore"), "ls -la"); XCTAssertEqual(AIFacts.gist("cd /only"), "cd /only"); XCTAssertEqual(AIFacts.gist("KEY=1 make"), "KEY=1 make")
        XCTAssertEqual(AIFacts.span(8 * 60), "8 min"); XCTAssertEqual(AIFacts.span(70 * 60), "1 hr 10 min")
        XCTAssertEqual(AIFacts.size(999_996), "1 MB")
    }
    func testProjects() {
        let repos: Set = ["/Users/x/code/pulse"]; func p(_ f: String) -> String { AIFacts.project(f, home: "/Users/x") { repos.contains($0) } }
        XCTAssertEqual(p("/Users/x/code/pulse/.claude/worktrees/fix/Sources"), "pulse"); XCTAssertEqual(p("/Users/x/code/pulse/a/b"), "pulse"); XCTAssertEqual(p("/Users/x/notes"), "notes"); XCTAssertEqual(p("/Users/x"), "Home folder"); XCTAssertEqual(p("/"), "/")
        XCTAssertEqual(AIFacts.project(gitFile: "gitdir: /Users/x/code/pulse/.git/worktrees/fix\n"), "pulse"); XCTAssertNil(AIFacts.project(gitFile: "junk"))
    }
    func testApprovalNamesTheOddOneOut() {
        func s(_ a: String, _ f: String) -> Session { Session(folder: f, model: "", approval: a, commands: 0, started: now, last: now) }
        XCTAssertEqual(AIFacts.approval(sessions: [s("default", "/a"), s("default", "/b"), s("bypassPermissions", "/c")]) { $0 }, .init(label: "Asks first", note: "Except one session, in /c", careful: true))
        XCTAssertEqual(AIFacts.approval(sessions: [s("auto", "/a")]) { $0 }.label, "Checks itself"); XCTAssertEqual(AIFacts.approval(sessions: []) { $0 }.label, "Unknown")
    }
    func testLanes() {
        XCTAssertEqual(AIFacts.runs([0, 1, 3, 20]), [0...4.0 / 12, 20.0 / 12...21.0 / 12]); XCTAssertEqual(AIFacts.hours([[98], []], now: 14.2), 8...15); XCTAssertEqual(AIFacts.hours([[]], now: 1), 0...4)
        XCTAssertEqual([0, 9, 12, 13, 24].map(AIFacts.hourName), ["12 AM", "9 AM", "Noon", "1 PM", "12 AM"])
    }
    func testBrowserSites() { XCTAssertEqual(AIFacts.aiSites(["https://chatgpt.com/c/1", "https://www.claude.ai/x", "https://notclaude.ai", "https://example.com/?q=grok.com"]), ["ChatGPT", "Claude"]) }
    func testLocalModel() { let m = AIReader.parseModel(Data(#"{"models":[{"name":"qwen3:8b","size":8100000000}]}"#.utf8)); XCTAssertEqual(m?.name, "qwen3"); XCTAssertEqual(m?.memory, 8_100_000_000); XCTAssertNil(AIReader.parseModel(Data("{}".utf8))) }

    // MARK: The map
    func minute(_ s: Snapshot) -> Int { FlowWatcher.minute(s.taken) }

    /// Nine AIs, a hundred programs, many places: more than any real Mac.
    func busy() -> Snapshot {
        var s = Snapshot(); s.watchedSince = now.addingTimeInterval(-3600); s.taken = now
        s.engines = (0..<9).map { e in
            var p: [String: Int] = ["node": 300]; for i in 0..<14 { p["tool-\(i)-of-\(e)"] = i * 7 + 1 }
            return AIState(id: "e\(e)", name: "E\(e)", app: true, commandLine: false, running: e < 7, processes: e < 7 ? 940 : 0, programs: e < 7 ? p : [:])
        }
        for i in 0..<90 { let via: String? = i % 5 == 0 ? nil : "tool-\(i % 13)-of-\(i % 8)"; s.lines.append(line("e\(i % 8)", via, "place \(i % 23)", out: UInt64(i + 1) * 100_000, ago: i % 23 > 15 ? 40 : 1)) }
        return s
    }
    func testNothingOverlapsOrIsLeftOffTheMap() {
        let cases: [(Snapshot, String?)] = [(busy(), nil), (AISample.snapshot(), "qwen3"), (AISample.snapshot(odd: true), nil)], widths: [CGFloat] = [542, 640, 902, 1282]
        for (s, model) in cases {
            for (width, back) in widths.flatMap({ [($0, nil), ($0, minute(s) - 12)] as [(CGFloat, Int?)] }) {
                let m = AIMapLayout.make(s, model: model, minute: back, width: width)
                XCTAssertGreaterThanOrEqual(m.size.height, 176); XCTAssertEqual(Set(m.nodes.map(\.id)).count, m.nodes.count)
                for (i, a) in m.nodes.enumerated() {
                    XCTAssertTrue(CGRect(origin: .zero, size: m.size).contains(a.frame), "\(a.id) at \(width)")
                    for b in m.nodes[(i + 1)...] { XCTAssertFalse(a.frame.insetBy(dx: 0.5, dy: 0.5).intersects(b.frame.insetBy(dx: 0.5, dy: 0.5)), "\(a.id) and \(b.id) at \(width)") }
                }
                // What moved in the last minutes has a line. The rest is behind "more places".
                let at = back ?? minute(s), shown = s.lines.filter { AIMapLayout.used($0.minutes, at) }
                XCTAssertEqual(m.flows.reduce(0) { $0 + $1.bytes.tx }, shown.reduce(0) { sum, l in sum + (back.map { l.minutes[$0] ?? Bytes() } ?? l.total).tx }, "nothing sent is left off the map")
                for f in m.flows { XCTAssertNotNil(m.node(.ai(f.ai))); if let p = f.program { XCTAssertNotNil(m.node(p)) }; if let p = f.place { XCTAssertNotNil(m.node(p)) } }
                for l in s.lines { XCTAssertTrue(m.node(.place(l.place.name)) != nil || m.folded.contains(l.place.name)) }
                // Every kind of program is on the map, or counted behind "more".
                for e in s.engines where e.running {
                    let named = m.nodes.filter { n in if case .program(e.id, _) = n.id { return e.programs[n.name] != nil }; return false }.count
                    XCTAssertTrue(named == e.programs.count || m.node(.rest(e.id)) != nil || m.node(.others(e.id)) != nil, "\(e.id) shows \(named) of \(e.programs.count)")
                }
            }
        }
    }
    func testPopupsStayOnTheMap() {
        let widths: [CGFloat] = [542, 640, 902, 1282]; var alone = AISample.snapshot(); alone.lines = []; for i in alone.engines.indices { alone.engines[i].running = false }
        for s in [busy(), AISample.snapshot(odd: true), alone] {
            for width in widths {
                let m = AIMapLayout.make(s, model: "qwen3", width: width), k = width / AIStage.size.width
                for n in m.nodes {
                    for size in [CGSize(width: 344, height: 150), CGSize(width: 340, height: 420)] {
                        let p = AIPopupSpot.make(n, size, in: m.size, k: k), f = CGRect(origin: p.origin, size: size)
                        XCTAssertTrue(CGRect(origin: .zero, size: AIPopupSpot.room(m.size, size)).contains(f), "\(n.id) at \(width)")
                        // An arrow means the pop-up is beside what it points at, not on top of it.
                        if p.arrow != nil { XCTAssertFalse(f.intersects(n.frame), "\(n.id) at \(width)"); XCTAssertTrue(p.at > 0) }
                    }
                }
            }
        }
    }
    func testWhatStaysLit() {
        let m = AIMapLayout.make(AISample.snapshot(), model: "qwen3")
        XCTAssertEqual(m.related(.place("GitHub")).nodes, [.place("GitHub"), .program("claude", "git"), .program("claude", "gh"), .ai("claude")])
        XCTAssertEqual(m.related(.program("claude", "bash")).nodes, [.program("claude", "bash"), .ai("claude")])
        XCTAssertTrue(m.related(.ai("ollama")).nodes.contains(.model)); XCTAssertTrue(m.related(.ports).nodes.contains(.coming))
    }
    func testAnOpenPortOnTheNetworkIsShown() {
        var s = Snapshot(); s.watchedSince = now; s.engines = [AIState(id: "claude", name: "Claude", app: true, commandLine: true, running: true, programs: ["node": 2])]
        s.ports = [AIModel.OpenPort(engine: "claude", program: "node", port: 5173, thisMacOnly: true)]
        var m = AIMapLayout.make(s); XCTAssertNil(m.openPort); XCTAssertEqual(m.node(.ports)?.name, "Closed to the outside")
        s.ports.append(AIModel.OpenPort(engine: "claude", program: "node", port: 24678, thisMacOnly: false)); m = AIMapLayout.make(s)
        XCTAssertEqual(m.openPort, 24678); XCTAssertEqual(m.node(.ports)?.name, "Port 24678 is open"); XCTAssertEqual(m.node(.ports)?.warn, true)
        XCTAssertEqual(AIMapLayout.make(s, allowed: [24678]).node(.ports)?.warn, false, "one that was allowed is not a warning")
        s.watchedSince = nil; XCTAssertNil(AIMapLayout.make(s).node(.ports), "nothing is claimed when connections cannot be read")
    }
    func testAFailedReadingDoesNotRearrangeTheMap() {
        var s = AISample.snapshot(); let before = AIMapLayout.make(s)
        let online = AIMapLayout.online(s)
        s.watchedSince = nil; s.lines = []; let m = AIMapLayout.make(s, lastOnline: online)
        func pills(_ m: AIMapLayout) -> [AIPick] { m.nodes.filter { $0.kind == .program }.map(\.id) }
        XCTAssertEqual(pills(m), pills(before))
    }

    // MARK: Totals

    func testTotals() {
        let gb: UInt64 = 1_073_741_824
        func e(_ n: String, _ cpu: Double?, _ mem: UInt64) -> AIState { AIState(id: n, name: n, app: true, commandLine: true, running: true, processes: 1, memory: mem * gb, cpu: cpu) }
        var t = AITotals.make([e("Claude", 1.4, 9), e("Codex", 1.1, 3)], cores: 14, cpuUsed: 32, memoryUsed: 24 * gb, memoryTotal: 48 * gb)
        XCTAssertEqual(t.cpu.value, "18%"); XCTAssertEqual(t.cpu.note, "Everything else 14%, free 68%"); XCTAssertEqual(t.memory.value, "12.0"); XCTAssertEqual(t.memory.of, "of 48 GB"); XCTAssertFalse(t.memory.high)
        t = AITotals.make([e("Claude", nil, 9)], cores: 14, cpuUsed: nil, memoryUsed: 24 * gb, memoryTotal: 48 * gb); XCTAssertEqual(t.cpu.value, "Reading"); XCTAssertEqual(t.cpu.ai, 0)
        t = AITotals.make([], cores: 14, cpuUsed: 20, memoryUsed: 24 * gb, memoryTotal: 48 * gb); XCTAssertEqual(t.cpu.value, "None"); XCTAssertEqual(t.memory.value, "None")
        t = AITotals.make([e("Claude", 12, 40)], cores: 14, cpuUsed: 60, memoryUsed: 44 * gb, memoryTotal: 48 * gb)
        XCTAssertTrue(t.cpu.high && t.memory.high); XCTAssertTrue(t.cpu.note.hasPrefix("Claude is using most of it")); XCTAssertLessThanOrEqual(t.cpu.ai + t.cpu.others, 1)
        XCTAssertEqual(AITotals.make([e("Claude", 1, 9)], cores: 14, cpuUsed: 20, memoryUsed: 0, memoryTotal: 0).memory.value, "Unknown")
        XCTAssertEqual(AIFacts.share(nil, cores: 8), "Reading"); XCTAssertEqual(AIFacts.share(0, cores: 8), "0%"); XCTAssertEqual(AIFacts.share(0.04, cores: 8), "<1%"); XCTAssertEqual(AIFacts.share(0.8, cores: 8), "10%")
    }

    // MARK: Processes and connections

    func testProcessList() {
        let e = AISample.snapshot().engines[0], work = { (p: AIProcess) in p.folder.map { ($0 as NSString).lastPathComponent } }
        let all = AIProcessList.make(e, lines: AISample.snapshot().lines(of: "claude"), working: work)
        XCTAssertEqual(all.groups.reduce(0) { $0 + $1.rows.count }, 175); XCTAssertEqual(all.rows.count, 175); XCTAssertEqual(all.groups.count, 15)
        XCTAssertEqual(all.groups.last?.id, AIProcessList.helpers); XCTAssertTrue(zip(all.groups.dropLast(), all.groups.dropLast().dropFirst()).allSatisfy { $0.memory >= $1.memory })
        XCTAssertEqual(all.groups.reduce(0) { $0 + $1.memory }, e.memory, "the groups add up to the total")
        func found(_ q: String) -> Int { AIProcessList.make(e, lines: [], query: q, working: work).rows.count }
        XCTAssertEqual(found("48213"), 1); XCTAssertEqual(found(" PYTHON "), 27); XCTAssertGreaterThan(found("shop-app"), 5); XCTAssertEqual(found("postgres"), 0); XCTAssertEqual(found("itself"), 52)
    }
    func testConnectionList() {
        let s = AISample.snapshot(), e = s.engines[0], c = AIContext(snap: s), all = AIConnectionList.make(e, c), sent = s.lines(of: "claude").reduce(Bytes()) { $0 + $1.total }
        XCTAssertEqual(all.rows.count, 10); XCTAssertEqual(Set(all.rows.map(\.id)).count, 10); XCTAssertEqual(AIConnectionList.subtitle(all.rows), "10 addresses in 7 places, nothing flagged")
        XCTAssertEqual(Double(all.total.tx), Double(sent.tx), accuracy: 200, "the addresses add up to the total")
        XCTAssertEqual(AIConnectionList.make(e, c, openOnly: true).rows.count, 5); XCTAssertEqual(AIConnectionList.make(e, c, query: "140.82").rows.count, 3); XCTAssertEqual(AIConnectionList.make(e, c, query: "gh").rows.first?.users, "gh")
        XCTAssertEqual(all.rows.first { $0.id == "151.101.1.6" }?.users, "curl, finished")
    }

    // MARK: Pop-ups

    func testEveryPopupSaysSomething() {
        for odd in [false, true] {
            var s = AISample.snapshot(odd: odd); let odds = odd ? AIFacts.oddities(s.lines, seen: [], watchingSince: .distantPast) : []
            for blind in [false, true] {
                if blind { s.watchedSince = nil; s.lines = []; s.ports = []; s.incoming = [] }
                let m = AIMapLayout.make(s, oddities: odds, model: "qwen3"); var c = AIContext(snap: s, records: AISample.records(), model: ("qwen3", 8_000_000_000, nil), oddities: blind ? [] : odds); c.folded = m.folded
                for n in m.nodes { let d = c.detail(n.id); XCTAssertNotNil(d, "\(n.id)"); XCTAssertFalse(d?.title.isEmpty ?? true); XCTAssertFalse(d?.sub.isEmpty ?? true, "\(n.id)") }
                if blind { XCTAssertEqual(c.detail(.program("claude", "python"))?.tiles.first?.value, "Unknown", "what cannot be read is not called zero") }
            }
        }
    }
    func testLookupStates() {
        let s = AISample.snapshot(unnamed: true); var c = AIContext(snap: s)
        for (l, sub, first) in [(AIContext.Lookup.asking, "Finding out who runs it", "See connections"), (.failed, "Could not find out who runs it", "Try again"), (.off, "Country and owner are not looked up", "Open Settings")] {
            c.lookup = { _ in l }; let d = c.detail(.place("34.149.66.137")); XCTAssertEqual(d?.sub, sub); XCTAssertEqual(d?.buttons.first?.label, first)
        }
    }
    func testTheWordsForHowLong() {
        func d(_ s: TimeInterval) -> String { AIFacts.during(since: now.addingTimeInterval(-s), now: now) }
        XCTAssertEqual(d(20), "since Pulse started watching"); XCTAssertEqual(d(70), "in the past 1 minute"); XCTAssertEqual(d(720), "in the past 12 minutes"); XCTAssertEqual(d(4000), "in the past hour")
    }
    func testAllowedPortsMatchTheAlerts() {
        let item = ListenerItem(process: "node", port: 5173, path: "/opt/homebrew/bin/node", pid: 4, command: "node vite", scriptPath: "/w/site/vite.js"), ports = [AIModel.OpenPort(engine: "claude", program: "node", port: 5173, thisMacOnly: false)]
        let none = AIPorts(security: [item], allowed: []); XCTAssertTrue(none.allowed(ports).isEmpty)
        XCTAssertEqual(AIPorts(security: [item], allowed: [none.signature(5173)!]).allowed(ports), [5173]); XCTAssertNil(none.signature(80))
    }

    // MARK: Quitting a program

    func testQuitOnlyEverStopsThatProcess() throws {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sleep"); p.arguments = ["20"]; try p.run(); defer { p.terminate() }
        let start = try XCTUnwrap(ProcessTable.read(p.processIdentifier, known: nil)).start
        XCTAssertFalse(AIQuit(name: "sleep", by: "Claude", pid: p.processIdentifier, start: start + 1, path: "/bin/sleep").quit(), "the number now belongs to another process")
        XCTAssertFalse(AIQuit(name: "sleep", by: "Claude", pid: p.processIdentifier, start: start, path: "/bin/cat").quit()); XCTAssertFalse(AIQuit(name: "x", by: "Claude", pid: 1, start: nil, path: "/sbin/launchd").quit())
        XCTAssertTrue(p.isRunning); XCTAssertTrue(AIQuit(name: "sleep", by: "Claude", pid: p.processIdentifier, start: start, path: "/bin/sleep").quit())
        p.waitUntilExit(); XCTAssertEqual(p.terminationReason, .uncaughtSignal)
    }
    func testFoldersMacOSAsksAboutAreNotOpened() {
        XCTAssertTrue(ProjectNames.guarded("/Users/x/Documents/a", home: "/Users/x")); XCTAssertTrue(ProjectNames.guarded("/Volumes/USB/a", home: "/Users/x")); XCTAssertFalse(ProjectNames.guarded("/Users/x/Documentation/a", home: "/Users/x")); XCTAssertFalse(ProjectNames.guarded("/Users/x/code", home: "/Users/x"))
    }

    // MARK: Memory

    func testSeenAndSlotsSurviveARestart() throws {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sqlite3"); defer { try? FileManager.default.removeItem(at: u) }
        let a = AISeen(kind: .tool, ai: "claude", name: "maestro", detail: "x", first: now, last: now, allowed: true)
        do { let d = try Database.open(at: u); try d.aiSave(a); try d.aiSave(a); try d.aiAddSlot(day: 20261223, ai: "claude", slot: 5); try d.aiAddSlot(day: 20261223, ai: "claude", slot: 5) }
        let d = try Database.open(at: u); XCTAssertEqual(try d.aiSeen(), [a]); XCTAssertEqual(try d.aiSlots(day: 20261223), ["claude": [5]]); XCTAssertEqual(try d.aiSlots(day: 1), [:])
    }
}
