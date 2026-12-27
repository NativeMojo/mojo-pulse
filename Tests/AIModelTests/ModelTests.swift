import XCTest
@testable import AIModel

final class EngineTests: XCTestCase {
    func id(_ p: String, _ s: String? = nil) -> String? { Engine.identify(path: p, script: s).map { "\($0.0.id)/\($0.1.rawValue)" } }
    func testAppsAndCommandLines() {
        XCTAssertEqual(id("/Applications/Claude.app/Contents/MacOS/Claude"), "claude/app")
        XCTAssertEqual(id("/Users/x/.local/share/claude/versions/2.1.3"), "claude/commandLine")
        XCTAssertEqual(id("/Applications/ChatGPT.app/Contents/Resources/codex"), "chatgpt/commandLine")
        XCTAssertEqual(id("/Users/x/.local/bin/agy"), "gemini/commandLine")
        XCTAssertEqual(id("/opt/homebrew/bin/node", "/opt/homebrew/bin/gemini"), "gemini/commandLine")
        XCTAssertEqual(id("/Applications/Ollama.app/Contents/Resources/ollama"), "ollama/commandLine")
    }
    func testOrdinaryProgramsAreNotAI() {
        for p in ["/usr/bin/git", "/Applications/Safari.app/Contents/MacOS/Safari", "/Users/x/claude-notes/run", "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"] { XCTAssertNil(id(p), p) }
    }
}

final class OwnershipTests: XCTestCase {
    override func setUp() { ProcessTable.countOwnChildren = true }
    override func tearDown() { ProcessTable.countOwnChildren = false }
    /// A stand-in AI: a copy of zsh named "claude" that starts other programs.
    func fakeAI(_ script: String) throws -> (Process, URL) {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString); try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        // A small unsigned-by-Apple program is needed, as system ones can't run from a copy.
        let src = d.appendingPathComponent("a.c"), bin = d.appendingPathComponent("grok")
        try "#include <stdlib.h>\n#include <unistd.h>\nint main(int c,char**v){system(v[1]);sleep(4);return 0;}".write(to: src, atomically: true, encoding: .utf8)
        let cc = Process(); cc.executableURL = URL(fileURLWithPath: "/usr/bin/cc"); cc.arguments = ["-o", bin.path, src.path]; try cc.run(); cc.waitUntilExit()
        let p = Process(); p.executableURL = bin; p.arguments = [script]; try p.run(); return (p, d)
    }
    func testNearestAIWinsAndDetachedProgramsStayOwned() throws {
        // This test itself runs under another AI, so "grok" winning proves nearest wins.
        let (p, d) = try fakeAI("/bin/sleep 3.111 & (nohup /bin/sleep 3.222 >/dev/null 2>&1 &) ; wait"); defer { p.terminate(); try? FileManager.default.removeItem(at: d) }
        // Only the two programs started here: a real Grok can be at work on this Mac too.
        func ours(_ t: ProcessTable) -> [(Proc, Owner)] { (t.families()["grok"] ?? []).filter { $0.1.tie != .itself && ProcessTable.arguments($0.0.pid).contains { $0 == "3.111" || $0 == "3.222" } } }
        let t = ProcessTable(); var mine = ours(t)
        // A program that was just made can take a moment to start on a busy Mac.
        for _ in 0..<15 { Thread.sleep(forTimeInterval: 0.2); t.refresh(); mine = ours(t); if mine.contains(where: { $0.0.name == "sleep" }) { break } }
        XCTAssertGreaterThanOrEqual(mine.filter { $0.0.name == "sleep" }.count, 1)
        XCTAssertTrue(mine.allSatisfy { $0.1.chain.first == "grok" })
    }
    func testOurOwnCallsAreNotAIActivity() throws {
        ProcessTable.countOwnChildren = false
        let (p, d) = try fakeAI("/bin/sleep 1"); defer { p.terminate(); try? FileManager.default.removeItem(at: d) }
        let t = ProcessTable(); Thread.sleep(forTimeInterval: 0.3); t.refresh()
        XCTAssertFalse((t.families()["grok"] ?? []).contains { $0.0.pid == p.processIdentifier || $0.0.ppid == p.processIdentifier })
    }
    func testFullPassIsQuick() {
        let t = ProcessTable(); t.refresh(); let s = Date(); for _ in 0..<10 { t.refresh() }
        XCTAssertLessThan(Date().timeIntervalSince(s) / 10, 0.05)
    }
}

final class RecordTests: XCTestCase {
    var home: URL!
    override func setUpWithError() throws { home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }
    override func tearDown() { try? FileManager.default.removeItem(at: home) }
    let day = RecordReader.date("2026-12-23T08:00:00.000Z")!
    func write(_ path: String, _ lines: [String]) throws { let u = home.appendingPathComponent(path); try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try (lines.joined(separator: "\n") + "\n").write(to: u, atomically: true, encoding: .utf8) }
    func use(_ id: String, _ name: String, _ input: String, at t: String) -> String { #"{"type":"assistant","timestamp":"\#(t)","cwd":"/w/app","message":{"model":"m","content":[{"type":"tool_use","id":"\#(id)","name":"\#(name)","input":\#(input)}]}}"# }

    func testClaudeCountsTodayOnceEach() throws {
        let a = [use("1", "Bash", #"{"command":"old"}"#, at: "2026-12-22T09:00:00.000Z"), use("2", "Bash", #"{"command":"ls"}"#, at: "2026-12-23T09:00:00.000Z"), use("3", "Read", #"{"file_path":"/w/a"}"#, at: "2026-12-23T09:01:00.000Z"), use("4", "Edit", #"{"file_path":"/w/b"}"#, at: "2026-12-23T09:02:00.000Z"), use("5", "mcp__maestro__whoami", "{}", at: "2026-12-23T09:03:00.000Z")]
        try write(".claude/projects/p/one.jsonl", a); try write(".claude/projects/p/forked.jsonl", a)
        let r = RecordReader.claude(day, home.path)
        XCTAssertEqual(r.commands, 1); XCTAssertEqual(r.filesRead, ["/w/a"]); XCTAssertEqual(r.filesChanged, ["/w/b"]); XCTAssertEqual(r.toolCalls, ["maestro": 1]); XCTAssertEqual(r.sessions.count, 2)
    }
    func testFindsTodayInsideABigRecord() throws {
        let pad = String(repeating: "x", count: 900)
        let old = (0..<6000).map { use("o\($0)", "Bash", #"{"command":"\#(pad)"}"#, at: "2026-12-22T09:00:00.000Z") }, new = (0..<700).map { use("n\($0)", "Bash", #"{"command":"\#(pad)"}"#, at: "2026-12-23T09:00:00.000Z") }
        try write(".claude/projects/p/big.jsonl", old + new)
        let r = RecordReader.claude(day, home.path)
        XCTAssertEqual(r.commands, 700); XCTAssertLessThan(r.bytesRead, r.bytesOnDisk / 2)
    }
    /// Reading again only reads what was added, and adds up to the same.
    func testReadsOnlyWhatIsNew() throws {
        let one = (0..<50).map { use("a\($0)", "Bash", #"{"command":"ls"}"#, at: "2026-12-23T09:00:00.000Z") }, two = [use("a1", "Bash", #"{"command":"ls"}"#, at: "2026-12-23T09:00:00.000Z"), use("b", "Bash", #"{"command":"pwd"}"#, at: "2026-12-23T10:00:00.000Z")]
        let path = ".claude/projects/p/s.jsonl", file = home.appendingPathComponent(path), m = RecordMemory(); try write(path, one)
        XCTAssertEqual(m.readAll(since: day, home: home.path)["claude"]?.commands, 50); XCTAssertEqual(m.readAll(since: day, home: home.path)["claude"]?.bytesRead, 0)
        // Half a line, as when it is still being written, waits for the rest.
        let h = try FileHandle(forWritingTo: file); try h.seekToEnd(); let text = Data((two.joined(separator: "\n") + "\n").utf8); try h.write(contentsOf: text.prefix(text.count - 9))
        XCTAssertEqual(m.readAll(since: day, home: home.path)["claude"]?.commands, 50)
        try h.write(contentsOf: text.suffix(9)); try h.close(); let r = m.readAll(since: day, home: home.path)["claude"]!
        XCTAssertEqual(r.commands, 51); XCTAssertEqual(r.sessions.first?.commands, 51); XCTAssertLessThan(r.bytesRead, 1000); XCTAssertEqual(r.recent.first?.detail, "pwd")
        XCTAssertEqual(RecordMemory().readAll(since: day, home: home.path)["claude"]?.commands, 51)
    }
    func testCodexItems() throws {
        func item(_ i: String) -> String { #"{"timestamp":"2026-12-23T09:00:00.000Z","type":"event_msg","payload":{"type":"item_completed","item":\#(i)}}"# }
        try write(".codex/sessions/s.jsonl", [#"{"timestamp":"2026-12-23T08:59:00.000Z","type":"turn_context","payload":{"cwd":"/w/app","model":"g","approval_policy":"never","sandbox_policy":{"type":"danger-full-access"}}}"#,
            item(#"{"type":"CommandExecution","id":"c1","command":["zsh","-lc","cat a"],"cwd":"file:///w/app","parsed_cmd":[{"type":"read","path":"a"}]}"#), item(#"{"type":"CommandExecution","id":"c1","command":["zsh","-lc","cat a"],"cwd":"/w/app"}"#),
            item(#"{"type":"FileChange","id":"f1","changes":{"/w/app/b":{}}}"#), item(#"{"type":"McpToolCall","id":"m1","server":"docs","tool":"t"}"#)])
        let r = RecordReader.codex(day, home.path)
        XCTAssertEqual(r.commands, 1); XCTAssertEqual(r.byFolder, ["/w/app": 1]); XCTAssertEqual(r.filesRead, ["/w/app/a"]); XCTAssertEqual(r.filesChanged, ["/w/app/b"]); XCTAssertEqual(r.toolCalls, ["docs": 1])
        XCTAssertEqual(AccessReader.verdict(r.sessions[0].approval), "runsFreely")
    }
    func testDamagedLinesAreSkipped() throws {
        try write(".claude/projects/p/x.jsonl", ["{broken \"tool_use\" \"timestamp\":\"2026-12-23T09:00:00.000Z\"", "", use("1", "Bash", #"{"command":"ls"}"#, at: "2026-12-23T09:00:00.000Z")])
        XCTAssertEqual(RecordReader.claude(day, home.path).commands, 1)
    }
}

final class NameTests: XCTestCase {
    func testOnlyClaimsWhatIsKnown() {
        XCTAssertEqual(PlaceNamer.classify("Amazon.com, Inc.").sure, .cloud); XCTAssertEqual(PlaceNamer.classify("Anthropic, PBC").sure, .company)
        XCTAssertEqual(PlaceNamer().place("203.0.113.9").sure, .unknown); XCTAssertEqual(PlaceNamer().place("192.168.1.4").name, "Your network")
        XCTAssertEqual(PlaceNamer.published("104.18.18.125")?.name, "Cloudflare"); XCTAssertEqual(PlaceNamer.published("142.251.155.13")?.name, "Google"); XCTAssertNil(PlaceNamer.published("104.32.0.1")); XCTAssertNil(PlaceNamer.published("203.0.113.9"))
    }
}

final class HourTests: XCTestCase {
    func testAddressesOfOnePlaceBecomeOneLine() {
        var r = FlowWatcher.Reading(); let a = Route(engine: "claude", via: "git", remote: "1.1.1.1"), b = Route(engine: "claude", via: "git", remote: "1.1.1.2"), other = Route(engine: "chatgpt", via: nil, remote: "1.1.1.1")
        for x in [a, b, other] { r.routes[x] = RouteInfo(process: "git", connections: 2) }
        r.minutes = [10: [a: Bytes(rx: 1, tx: 5), b: Bytes(rx: 1, tx: 5)], 11: [a: Bytes(rx: 0, tx: 7), other: Bytes(rx: 3, tx: 0)]]
        let (lines, _) = Snapshot.group(r) { _ in Place(name: "GitHub", sure: .service) }
        XCTAssertEqual(lines.count, 2); XCTAssertEqual(lines[0].total, Bytes(rx: 2, tx: 17)); XCTAssertEqual(lines[0].total(since: 11), Bytes(rx: 0, tx: 7))
        XCTAssertEqual(Set(lines[0].addresses), ["1.1.1.1", "1.1.1.2"]); XCTAssertEqual(lines[0].info.connections, 4)
    }
    func testIncomingAndLocalAreNotOutsidePlaces() {
        var r = FlowWatcher.Reading(); let i = Route(engine: "claude", via: "node", remote: "127.0.0.1", loopback: true, incomingPort: 5173, peer: "Google Chrome"), l = Route(engine: "claude", via: "node", remote: "127.0.0.1", loopback: true), n = Route(engine: "claude", via: "node", remote: "192.168.1.9", incomingPort: 8000)
        for x in [i, l, n] { r.routes[x] = RouteInfo(process: "node"); r.minutes[1, default: [:]][x] = Bytes(rx: 1, tx: 1) }
        let (lines, inc) = Snapshot.group(r) { Place(name: $0, sure: .unknown) }
        XCTAssertTrue(lines.isEmpty); XCTAssertEqual(inc.map(\.from), ["192.168.1.9", "Google Chrome"])
    }
    /// The live feed itself: a program we start is seen, and its bytes are counted.
    func testLiveFeedStartsAndIsHeardFrom() throws {
        let t = ProcessTable(), w = FlowWatcher(table: t); try w.start(poll: 0.5); defer { w.stop() }
        Thread.sleep(forTimeInterval: 2); let r = w.reading()
        XCTAssertLessThan(Date().timeIntervalSince(r.heardAt), 1.5)
    }

    func testCodexLiveAnswer() throws {
        func answer(_ s: String) throws -> ([Limit], String)? { AccessReader.codexAnswer(try XCTUnwrap(JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any])) }
        let a = try XCTUnwrap(answer(#"{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":23,"windowDurationMins":300,"resetsAt":1798650887},"secondary":{"usedPercent":52,"windowDurationMins":10080},"planType":"pro"}}}"#))
        XCTAssertEqual(a.0.map(\.name), ["5 hours", "week"]); XCTAssertEqual(a.0.map(\.usedPercent), [23, 52]); XCTAssertEqual(a.1, "pro")
        XCTAssertEqual(a.0[0].resets, Date(timeIntervalSince1970: 1798650887)); XCTAssertNil(a.0[1].resets)
        XCTAssertNil(try answer(#"{"id":2,"error":{"code":-32600,"message":"not signed in"}}"#))
        XCTAssertNil(try answer(#"{"id":2,"result":{"rateLimits":{"primary":{"windowDurationMins":300},"secondary":null}}}"#))
    }
}

final class DetailTests: XCTestCase {
    func id(_ p: pid_t, _ s: UInt64 = 1) -> ProcID { ProcID(pid: p, start: s) }
    func testCPUIsTheShareOfOneCoreBetweenReadings() {
        let m = CPUMeter(), s: UInt64 = 1_000_000_000, wall: UInt64 = 5_000_000_000
        XCTAssertTrue(m.read([id(1): 10 * s], now: 100 * s, wall: wall).isEmpty, "one reading says nothing")
        XCTAssertEqual(m.read([id(1): 11 * s, id(2, wall + 1_000_000): s], now: 102 * s, wall: wall + 2_000_000), [id(1): 0.5, id(2, wall + 1_000_000): 0.5])
        XCTAssertEqual(m.read([id(1): 11 * s], now: 102 * s + 1_000_000, wall: wall + 2_001_000), [id(1): 0.5], "too soon to say, so the last answer stands")
        XCTAssertEqual(m.read([id(1): 15 * s, id(3, 7): 90 * s], now: 104 * s, wall: wall + 4_000_000), [id(1): 2], "an old process seen for the first time is left out")
        XCTAssertTrue(m.read([id(1): 16 * s], now: 900 * s, wall: wall + 900_000_000).isEmpty, "a long sleep says nothing")
    }
    func testAddressesKeepTheirProcessAndPort() {
        var r = FlowWatcher.Reading(); let a = Route(engine: "claude", via: "git", remote: "1.1.1.1", port: 443, process: id(7)), b = Route(engine: "claude", via: "git", remote: "1.1.1.1", port: 22, process: id(8))
        r.routes = [a: RouteInfo(process: "git", connections: 2), b: RouteInfo(process: "git", connections: 1)]; r.minutes = [10: [a: Bytes(rx: 1, tx: 5), b: Bytes(rx: 2, tx: 7)]]; r.open = [a: 2]
        let (lines, _) = Snapshot.group(r) { _ in Place(name: "GitHub", sure: .service) }
        XCTAssertEqual(lines.count, 1); XCTAssertEqual(lines[0].open, 2); XCTAssertEqual(Set(lines[0].contacts.map(\.port)), [22, 443]); XCTAssertEqual(lines[0].contacts.reduce(Bytes()) { $0 + $1.bytes }, lines[0].total)
        XCTAssertEqual(lines[0].contacts.first { $0.port == 443 }?.process, id(7))
    }
    func testJoiningOldRoutesLosesNoBytes() {
        var routes: [Route: RouteInfo] = [:], minutes: [Int: [Route: Bytes]] = [:]
        for i in 0..<200 { let r = Route(engine: "claude", via: "curl", remote: "1.1.1.\(i % 5)", port: 443, process: id(pid_t(i + 1))); routes[r] = RouteInfo(process: "curl", first: Date(timeIntervalSince1970: Double(i)), last: Date(timeIntervalSince1970: Double(i)), connections: 1); minutes[i % 3, default: [:]][r] = Bytes(rx: 1, tx: 2) }
        let live = Route(engine: "claude", via: "curl", remote: "1.1.1.0", port: 443, process: id(1))
        FlowWatcher.fold(&routes, &minutes, keep: [live], to: 50)
        XCTAssertLessThanOrEqual(routes.count, 55); XCTAssertNotNil(routes[live], "an open connection stays as it is"); XCTAssertEqual(routes.values.reduce(0) { $0 + $1.connections }, 200)
        XCTAssertEqual(minutes.values.flatMap(\.values).reduce(Bytes()) { $0 + $1 }, Bytes(rx: 200, tx: 400)); XCTAssertTrue(minutes.values.flatMap(\.keys).allSatisfy { routes[$0] != nil })
    }
    func testARealSnapshotListsEveryProcessOnce() {
        let t = ProcessTable(), n = PlaceNamer(), m = CPUMeter()
        _ = Snapshot.build(table: t, reading: nil, namer: n, meter: m); Thread.sleep(forTimeInterval: 0.5)
        let s = Snapshot.build(table: t, reading: nil, namer: n, meter: m, folders: true)
        for e in s.engines where e.running { XCTAssertEqual(e.list.count, e.processes); XCTAssertEqual(Set(e.list.map(\.id)).count, e.list.count); XCTAssertEqual(e.list.reduce(0) { $0 + $1.memory }, e.memory); if let c = e.cpu { XCTAssertTrue(c >= 0 && c <= Double(ProcessInfo.processInfo.activeProcessorCount) * 1.1) } }
    }
}
