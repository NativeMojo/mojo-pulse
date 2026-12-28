import AIModel
import AppKit
import Foundation
import SwiftUI
import Testing
@testable import MojoPulse

private func use(_ n: String, _ cpu: Double, _ mb: Double = 100, roots: [Int] = [1]) -> AppUse { AppUse(id: n, name: n, path: "/Applications/\(n).app/Contents/MacOS/\(n)", cpu: cpu, memory: UInt64(mb * 1_048_576), count: 1, roots: roots) }
private func info(_ pid: Int, _ path: String, _ cpu: Double = 1, _ mem: UInt64 = 10) -> ProcInfo { ProcInfo(pid: pid, name: (path as NSString).lastPathComponent, path: path, cpuPercent: cpu, memoryBytes: mem) }
private func many(_ n: Int) -> [AppUse] { (0..<n).map { (i: Int) -> AppUse in let c = Double((n - i) * 6), m = Double(100 + i * 40); return use("a\(i)", c, m) } }
private let gb: UInt64 = 1_073_741_824
private struct Seeded: RandomNumberGenerator { var seed: UInt64; mutating func next() -> UInt64 { seed &+= 0x9E3779B97F4A7C15; var z = seed; z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB; return z ^ (z >> 31) } }

@Suite struct TopFactsTests {
    @Test func helpersCountForTheirApp() {
        let chrome = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", helper = "/Applications/Google Chrome.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper", page = "/System/Library/Frameworks/WebKit.framework/XPCServices/com.apple.WebKit.WebContent.xpc/Contents/MacOS/com.apple.WebKit.WebContent"
        let all = [info(10, chrome, 30, 100), info(11, helper, 20, 50), info(20, "/Applications/Safari.app/Contents/MacOS/Safari", 5, 40), info(21, page, 15, 60)]
        let a = AppUse.gather(all, roots: [10: 10, 11: 10, 20: 20, 21: 21]) { $0 == 21 ? 20 : $0 }.sorted { $0.cpu > $1.cpu }
        #expect(a.map(\.name) == ["Google Chrome", "Safari"]); #expect(a[0].cpu == 50); #expect(a[0].memory == 150); #expect(a[0].count == 2)
        #expect(a[1].cpu == 20); #expect(a[1].roots == [20, 21]); #expect(a[1].path.hasSuffix("/Safari"))
        // Nothing is lost or counted twice.
        #expect(a.reduce(0) { $0 + $1.cpu } == all.reduce(0) { $0 + $1.cpuPercent })
    }

    @Test func everyListHasItsOwnOrder() {
        var o = TopOrder(); let apps = (1...8).map { use("a\($0)", Double(90 - $0 * 10), Double($0 * 100)) }.shuffled(), l = o.take(apps)
        #expect(l.cpu.map(\.id) == (1...8).map { "a\($0)" }); #expect(l.memory.map(\.id) == (1...8).reversed().map { "a\($0)" })
        // The widget has the top five of both in one list.
        #expect(l.both.filter(\.inCPU).map(\.app.id) == ["a1", "a2", "a3", "a4", "a5"]); #expect(Set(l.both.filter(\.inMemory).map(\.app.id)) == ["a4", "a5", "a6", "a7", "a8"]); #expect(l.both.count == 8)
        #expect(l.both.map(\.app.cpu) == l.both.map(\.app.cpu).sorted(by: >))
        // One that uses nothing is not in the list, and nothing breaks without apps.
        #expect(o.take([use("a", 0, 5), use("b", 3, 0)]).cpu.map(\.id) == ["b"]); #expect(o.take([]).cpu.isEmpty)
        #expect(o.take((0..<300).map { use("p\($0)", Double($0 + 1)) }).cpu.count == TopOrder.many)
    }

    @Test func rowsDoNotJump() {
        var o = TopOrder(); func ids(_ a: Double, _ b: Double) -> [[String]] { let l = o.take([use("a", a, a * 10), use("b", b, b * 10), use("c", 5, 50)]); return [l.both.map(\.app.id), l.cpu.map(\.id), l.memory.map(\.id)] }
        #expect(ids(50, 45) == Array(repeating: ["a", "b", "c"], count: 3))
        #expect(ids(45, 49) == [["a", "b", "c"], ["a", "b", "c"], ["b", "a", "c"]])
        #expect(ids(45, 80) == Array(repeating: ["b", "a", "c"], count: 3))
        #expect(o.take([use("a", 45), use("c", 5)]).cpu.map(\.id) == ["a", "c"])
    }

    @Test func noOneIsFarFromItsPlace() {
        // Many small steps never add up to a list in the wrong order.
        var g = Seeded(seed: 7), o = TopOrder(), v = (0..<60).map { _ in Double.random(in: 0...90, using: &g) }
        for _ in 0..<200 {
            v = v.map { max(0, $0 * Double.random(in: 0.88...1.13, using: &g) + Double.random(in: -0.4...0.4, using: &g)) }
            let c = o.take(v.enumerated().map { use("n\($0)", $1) }).cpu.map(\.cpu)
            for i in c.indices { for j in c.indices where j > i { #expect(c[j] <= c[i] * 1.1 + 0.5) } }
        }
    }

    @Test func nothingMovesUnderThePointer() {
        var o = TopOrder(), c = TopColors()
        func read(_ a: [AppUse]) -> TopFacts { var s = ProcessSnapshot.empty; s.sampled = true; s.apps = a; s.totalCPUPercent = 500; return TopFacts.make(s, mac: .init(used: 8 * gb, total: 16 * gb, cores: 8), alerts: [], order: &o, colors: &c, net: { _ in nil }, now: Date()) }
        let old = read([use("a", 90, 100), use("b", 50, 300), use("c", 20, 200)]), new = read([use("a", 10, 500), use("b", 70, 300), use("d", 95, 900)]), h = new.holding(old)
        #expect(h.byCPU.map(\.id) == ["a", "b", "c", "d"], "one that uses nothing now keeps its place"); #expect(h.byCPU.map(\.cpu) == [10, 70, 0, 95]); #expect(h.byMemory.map(\.id) == ["b", "c", "a", "d"]); #expect(new.byCPU.map(\.id) == ["d", "b", "a"])
        for a in h.byCPU { #expect(h.row(a.id)?.slot != nil) }
    }

    @Test func colorsStayAndNeverMeet() {
        var c = TopColors(); let first = c.pick(["a", "b", "c"]) { $0 == "b" ? 0 : nil }
        #expect(first["b"] == 0); #expect(Set(first.values).count == 3); #expect(first["a"]! >= 5)
        #expect(c.pick(["c", "a"]) { _ in nil }["a"] == first["a"])
        let ten = c.pick((0..<10).map { "x\($0)" }) { _ in nil }; #expect(Set(ten.values).count == 10)
        for i in 0..<60 { _ = c.pick(["n\(i)"]) { _ in nil } }; #expect(c.slots.count <= 40)
        #expect(TopColors(["a": 3, "b": 99]).slots == ["a": 3])
        #expect(TopPalette.values.count == TopColors.many); #expect(Set(TopPalette.values).count == TopColors.many)
    }

    private func facts(_ apps: [AppUse], cpu: Double, used: UInt64 = 32 * gb, alerts: [Incident] = []) -> TopFacts {
        var s = ProcessSnapshot.empty; s.sampled = true; s.apps = apps; s.totalCPUPercent = cpu; s.count = 900; s.sampledAt = Date()
        var o = TopOrder(), c = TopColors(); return TopFacts.make(s, mac: .init(used: used, total: 64 * gb, cores: 10, apps: 5), alerts: alerts, order: &o, colors: &c, net: { _ in nil }, now: Date())
    }

    @Test func ringsAreWhole() {
        let f = facts([use("a", 100, 1024), use("b", 50, 2048)], cpu: 200)
        for r in [f.cpuRing, f.memoryRing, f.ring(.cpu), f.ring(.memory)] { #expect(r.first?.from == 0); #expect(abs((r.last?.to ?? 0) - 1) < 1e-9); #expect(zip(r, r.dropFirst()).allSatisfy { $0.to == $1.from }) }
        #expect(f.cpuRing.map(\.kind) == [.app("a"), .app("b"), .other]); #expect(f.memoryRing.last?.kind == .free)
        // The page's memory ring goes by memory.
        #expect(f.ring(.cpu).map(\.kind) == [.app("a"), .app("b"), .other]); #expect(f.ring(.memory).map(\.kind) == [.app("b"), .app("a"), .other, .free])
        #expect(f.share == 0.2); #expect(f.other(.cpu, after: 5) == 50); #expect(f.other(.cpu, after: 1) == 100); #expect(f.other(.memory, after: 9) == Double(29 * gb))
        // More counted per app than macOS says is in use: nothing below zero.
        #expect(facts([use("a", 1, 99_000)], cpu: 1, used: gb).other(.memory, after: 5) == 0)
    }

    @Test func wordsSayHowItIsAndWhoUsesTheMost() {
        func words(_ a: [AppUse], cpu: Double, _ p: MemoryPressure = .normal) -> TopWords.Verdict { var f = facts(a, cpu: cpu); f.mac.pressure = p; return TopWords.verdict(f) }
        let two = [use("Zoom", 142, 100), use("Xcode", 40, 6000)]
        #expect(words(two, cpu: 200) == .init(title: "Your Mac has plenty to spare", text: "Zoom uses the most CPU, Xcode the most memory."))
        #expect(words([use("Zoom", 42)], cpu: 50).text == "Zoom uses the most CPU and the most memory.")
        #expect(words([use("Zoom", 2)], cpu: 4) == .init(title: "Nothing is working hard right now", text: "Zoom uses the most memory."))
        #expect(words(two, cpu: 700).title == "Your Mac is busy, but has some room")
        #expect(words([use("Xcode", 900)], cpu: 950) == .init(title: "Your Mac is working as hard as it can", text: "Xcode uses 9 of your 10 cores."))
        // Many small ones together.
        #expect(words([use("a", 40, 1), use("b", 30, 2)], cpu: 950).text == "a uses the most CPU, b the most memory.")
        #expect(words(two, cpu: 200, .warn) == .init(title: "Memory is getting tight", text: "Xcode uses the most of it: 5.9 GB.", warns: true)); #expect(words(two, cpu: 950, .critical).title == "Your Mac is short of memory")
        #expect(words([], cpu: 0).text == "")
        var f = facts(two, cpu: 200); #expect(TopWords.shown(f) == "The ring shows the 20% in use"); #expect(TopWords.shown(facts([], cpu: 1)) == "Almost nothing is in use")
        #expect(TopWords.memory(f, short: false) == ["No memory pressure", "No swap in use"]); #expect(TopWords.memory(f, short: true) == ["No memory pressure"])
        f.mac.swap = 6 * gb; #expect(TopWords.memory(f, short: false).last == "6.0 GB of swap in use"); #expect(TopWords.memory(f, short: true) == ["No memory pressure, 6.0 GB of swap"])
    }

    @Test func onlyAnAlertThatLooksStuckIsStuck() {
        func alert(_ pct: String, ago: Double, _ more: [String: String] = [:]) -> Incident {
            Incident(category: .cpu, severity: .watch, detectorID: "cpu.runaway", templateKey: "cpu.runaway", context: ["name": "a", "pct": pct, "appPath": "/Applications/a.app/Contents/MacOS/a"].merging(more) { $1 }, signature: "x", startedAt: Date().addingTimeInterval(-ago))
        }
        let id = AppID.of(path: "/Applications/a.app/Contents/MacOS/a", process: "a").key, a = AppUse(id: id, name: "a", path: "/Applications/a.app/Contents/MacOS/a", cpu: 99, memory: 1, count: 1, roots: [1])
        #expect(facts([a], cpu: 100, alerts: [alert("99", ago: 840)]).stuck?.app == id)
        #expect(TopWords.verdict(facts([a], cpu: 100, alerts: [alert("99", ago: 850)])) == .init(title: "a seems stuck", text: "It has kept one core busy for 14 minutes.", warns: true))
        #expect(facts([a], cpu: 100, alerts: [alert("99", ago: 60)]).stuck == nil)
        #expect(facts([a], cpu: 100, alerts: [alert("400", ago: 840)]).stuck == nil)
        #expect(facts([a], cpu: 100, alerts: [alert("99", ago: 840, ["launchedBy": "Terminal"])]).stuck == nil)
        #expect(facts([a], cpu: 100, alerts: [alert("99", ago: 840, [Incident.ContextKey.quiet: "1"])]).stuck == nil)
        #expect(facts([use("b", 9)], cpu: 100, alerts: [alert("99", ago: 840)]).stuck == nil)
    }
}

@Suite struct TopLayoutTests {
    private typealias Side = TopFacts.Side
    @Test(arguments: [542.0, 640, 799, 800, 850, 902, 1000, 1193, 1700, 2400]) func everythingHasRoom(_ w: Double) {
        for space in stride(from: 200.0, through: 1600, by: 50) {
            let l = TopLayout(width: w, space: space), out = l.radius + l.wide / 2
            #expect(l.width <= w); #expect(l.more >= TopLayout.fewest); #expect(l.shown(.cpu) <= TopOrder.many)
            // It uses the height there is, and is never higher when it does not have to be.
            #expect(l.more == TopLayout.fewest || l.height <= space); #expect(l.more == TopLayout.most || l.height > space - l.low)
            for s in Side.allCases {
                let c = l.center(s), x = l.listX(s); #expect(c.x - out - 8 >= 0 && c.x + out + 8 <= l.width); #expect(x >= 0 && x + l.listWide <= l.width); #expect(l.listWide >= 215, "\(w)")
                #expect(c.y - out - 8 >= 0)
                // The ring is next to its list or above it, with room for the words under it.
                if l.small { #expect(c.y + out + 13 + 19 < l.top) } else { #expect(s == .cpu ? c.x + out + 8 <= x + 4 : c.x - out - 8 >= x + l.listWide - 4); #expect(c.y + out + 16 + 38 < l.height) }
                #expect(l.rowY(l.shown(s) + (s == .cpu ? 0 : 1)) + l.low <= l.height); #expect(l.bar(4, s).maxY < l.rowY(5))
            }
            #expect(l.listX(.cpu) + l.listWide < l.width / 2); #expect(l.listX(.memory) > l.width / 2)
        }
    }

    @Test func theAppWhosePartsAreOpenStaysInSight() {
        let all = TopLayout(width: 1193, space: 760), parts = TopLayout(width: 1193, space: 760, kept: 292), seen = TopLayout(width: 1193, space: 760, kept: 292, seen: [12, 3]), out = TopLayout(width: 1193, space: 760, kept: 292, seen: [30])
        #expect(parts.more < all.more); #expect(parts.row == all.row); #expect(Side.allCases.allSatisfy { seen.shown($0) > 12 }); #expect(seen.more <= all.more); #expect(out.more == parts.more)
        #expect((0..<parts.shown(.cpu)).allSatisfy { parts.rowY($0) == all.rowY($0) })
    }

    @Test(arguments: [542.0, 902, 1193, 1700]) func aPointFindsItsApp(_ w: Double) {
        var o = TopOrder(), c = TopColors(), s = ProcessSnapshot.empty; s.sampled = true; s.apps = many(30); s.totalCPUPercent = 5000
        let f = TopFacts.make(s, mac: .init(used: 40 * gb, total: 64 * gb, cores: 80), alerts: [], order: &o, colors: &c, net: { _ in nil }, now: Date()), l = TopLayout(width: w, space: 700)
        for side in Side.allCases {
            for (k, a) in f.list(side).prefix(l.shown(side)).enumerated() { for y in [1, l.rowHigh(k) - 1] { #expect(l.hit(CGPoint(x: l.listX(side) + 20, y: l.rowY(k) + y), f) == a.id) } }
            // The rows of Other apps and Free are nobody's.
            #expect(l.hit(CGPoint(x: l.listX(side) + 20, y: l.rowY(l.shown(side)) + 5), f) == nil)
            for part in f.ring(side) {
                let t = TopLayout.angle(part.mid, side), m = l.center(side), p = CGPoint(x: m.x + l.radius * cos(t), y: m.y + l.radius * sin(t))
                if case .app(let id) = part.kind { #expect(l.hit(p, f) == id) } else { #expect(l.hit(p, f) == nil) }
            }
            #expect(l.hit(l.center(side), f) == nil)
        }
        #expect(l.hit(CGPoint(x: l.width / 2, y: 200), f) == nil)
        // The first slice starts at the top: to the right for CPU, to the left for memory.
        #expect(cos(TopLayout.angle(0.1, .cpu)) > 0); #expect(cos(TopLayout.angle(0.1, .memory)) < 0)
    }

    @Test func thePictureHasASliceAndABarForEachOfTheFive() {
        var o = TopOrder(), c = TopColors(), s = ProcessSnapshot.empty; s.sampled = true; s.apps = many(9); s.totalCPUPercent = 500
        let f = TopFacts.make(s, mac: .init(used: 8 * gb, total: 16 * gb, cores: 8), alerts: [], order: &o, colors: &c, net: { _ in nil }, now: Date()), p = TopPicture(f, layout: TopLayout(width: 902), lit: nil)
        for side in Side.allCases {
            let h = p.halves[side]!, five = f.list(side).prefix(5).map(\.id); #expect(h.bars.map(\.id) == five); #expect(h.arcs.compactMap(\.face?.id) == five); #expect(h.bars.map(\.part).max() == 1)
            // A slice and its bar have the same color, and no two apps share one.
            #expect(h.bars.map(\.color) == h.arcs.filter { $0.face != nil }.map(\.color)); #expect(Set(h.bars.map(\.color)).count == 5)
        }
    }
}

/// Clicks in a window nobody sees. Only buttons work there: a click on a slice
/// is checked by `aPointFindsItsApp`.
@MainActor @Suite struct TopClickTests {
    private final class Box: ObservableObject { @Published var picked: String? }
    private struct Stage: View { @ObservedObject var box: Box; let f: TopFacts; var body: some View { TopStage(facts: f, width: 902, space: 480, picked: $box.picked).frame(width: 902, height: 640, alignment: .top) } }

    @Test func aRowOpensItsAppAndClosesIt() async throws {
        var o = TopOrder(), c = TopColors(), s = ProcessSnapshot.empty; s.sampled = true; s.apps = many(9); s.totalCPUPercent = 500
        let f = TopFacts.make(s, mac: .init(used: 8 * gb, total: 16 * gb, cores: 8), alerts: [], order: &o, colors: &c, net: { _ in nil }, now: Date()), box = Box(), host = NSHostingView(rootView: Stage(box: box, f: f))
        let w = FilmWindow(contentRect: NSRect(x: -30000, y: -30000, width: 902, height: 640), styleMask: .borderless, backing: .buffered, defer: false); w.contentView = host; w.hideAway(); defer { w.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(300))
        // The stage starts under the answer.
        let l = TopLayout(width: 902, space: 480), down = 640 - (640 - 63.0)
        func click(_ p: CGPoint) async throws {
            for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { w.sendEvent(NSEvent.mouseEvent(with: t, location: NSPoint(x: p.x, y: 640 - down - p.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!) }
            try await Task.sleep(for: .milliseconds(120))
        }
        try await click(CGPoint(x: l.listX(.cpu) + 90, y: l.rowY(1) + 20)); #expect(box.picked == "a1")
        try await click(CGPoint(x: l.listX(.memory) + 90, y: l.rowY(2) + 20)); #expect(box.picked == "a6")
        try await click(CGPoint(x: l.listX(.memory) + 90, y: l.rowY(2) + 20)); #expect(box.picked == nil)
    }
}

@Suite struct TopPartsTests {
    private func proc(_ pid: Int, _ name: String, _ role: HelperRole?, depth: Int = 1, cpu: Double = 1, path: String = "/Applications/B.app/Contents/x") -> FamilyProc { FamilyProc(pid: pid, ppid: 1, name: name, path: path, cpu: cpu, memBytes: 10, depth: depth, role: role) }
    @Test func programsBecomePartsWithNames() {
        let all = [proc(1, "B", nil, depth: 0, cpu: 5), proc(2, "r", .renderer, cpu: 9), proc(3, "r", .renderer, cpu: 9), proc(4, "g", .gpu, cpu: 3), proc(5, "h", nil), proc(6, "git", nil, path: "/usr/bin/git"), proc(7, "node", nil, cpu: 2, path: "/opt/homebrew/bin/node")]
        let p = TopPart.group(all, bundle: "/Applications/B.app/", browser: true)
        #expect(p.map(\.title) == ["Web pages", "The app itself", "Graphics", "node", "git", "Everything else"]); #expect(p[0].note == "2 processes"); #expect(p[1].note == ""); #expect(p[0].cpu == 18)
        #expect(p.reduce(0) { $0 + $1.count } == 7); #expect(p.reduce(0) { $0 + $1.cpu } == all.reduce(0) { $0 + $1.cpu })
        #expect(TopPart.group(all, bundle: "/Applications/B.app/", browser: false)[0].title == "Windows")
        let many = (0..<6).map { proc(10 + $0, "t\($0)", nil, cpu: Double($0), path: "/usr/local/bin/t\($0)") }, q = TopPart.group(many, bundle: "/Applications/B.app/", browser: false)
        #expect(q.map(\.title) == ["t5", "t4", "t3", "Everything else"]); #expect(q.last?.count == 3)
    }
    @Test func partsKeepTheirPlaces() {
        func part(_ k: TopPart.Kind, _ c: Double) -> TopPart { TopPart(kind: k, count: 1, cpu: c, memory: 1) }
        let next = TopPart.settle([part(.graphics, 50), part(.tool("x"), 9), part(.pages, 5), part(.rest, 1)], after: [part(.pages, 9), part(.graphics, 5), part(.rest, 1)])
        #expect(next.map(\.kind) == [.pages, .graphics, .tool("x"), .rest]); #expect(next[1].cpu == 50)
    }
    @Test func aboutSaysWhoMadeItAndSinceWhen() {
        var c = Calendar(identifier: .gregorian); c.timeZone = .current; let now = Date()
        let t = TrustInfo(label: .developerID("Google LLC (EQHXZ8M8AV)"), teamID: nil, hardenedRuntime: true, notarized: true)
        #expect(TopPart.about(t, system: false, window: true, since: c.startOfDay(for: now), now: now, calendar: c).hasPrefix("Made by Google LLC. Open since "))
        #expect(TopPart.about(nil, system: false, window: false, since: nil, now: now, calendar: c) == "")
    }
    @MainActor @Test func aRunningProgramHasAStart() {
        let d = TopPartsModel.started(Int(getpid())); #expect(d != nil); #expect(d.map { $0 <= Date() && Date().timeIntervalSince($0) < 86400 } == true)
        #expect(TopPartsModel.started(99_999_999) == nil)
    }
}

@MainActor @Suite struct TopHistoryTests {
    private func open() throws -> Database { try Database.open(at: FileManager.default.temporaryDirectory.appendingPathComponent("top-\(UUID()).sqlite3")) }
    private let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/Chicago")!; return c }()
    private func at(_ h: Int, _ m: Int, day: Int = 14) -> Date { cal.date(from: DateComponents(year: 2026, month: 1, day: day, hour: h, minute: m))! }
    private func snap(_ d: Date, _ apps: [AppUse], cpu: Double) -> ProcessSnapshot { var s = ProcessSnapshot.empty; s.sampled = true; s.sampledAt = d; s.apps = apps; s.totalCPUPercent = cpu; return s }

    @Test func addsUpAndSurvivesARestart() async throws {
        let db = try open(), h = TopHistory(database: db, now: at(14, 0), calendar: cal)
        for i in 0...20 { h.take(snap(at(14, 0).addingTimeInterval(Double(i) * 30), [use("Xcode", 600, 1000), use("idle", 0, 1)], cpu: 700), memory: 30 * gb) }
        var r = await h.read(); let x = r.first { $0.app == "Xcode" }, mac = r.first { $0.app.isEmpty }
        #expect(r.count == 2); #expect(x?.cpu == 3600); #expect(x?.busy == 600); #expect(mac?.seconds == 600); #expect(mac?.cpu == 4200)
        // The same hour goes on after a restart.
        let again = TopHistory(database: db, now: at(14, 20), calendar: cal)
        for i in 0...20 { again.take(snap(at(14, 20).addingTimeInterval(Double(i) * 30), [use("Xcode", 600, 1000)], cpu: 700), memory: 30 * gb) }
        r = await again.read(); #expect(r.first { $0.app == "Xcode" }?.cpu == 7200); #expect(r.first { $0.app.isEmpty }?.seconds == 1200)
    }

    @Test func sleepIsNotWork() async throws {
        let h = TopHistory(database: try open(), now: at(14, 0), calendar: cal)
        h.take(snap(at(14, 0), [use("a", 100)], cpu: 100), memory: gb); h.take(snap(at(14, 50), [use("a", 100)], cpu: 100), memory: gb); h.take(snap(at(14, 50).addingTimeInterval(10), [use("a", 100)], cpu: 100), memory: gb)
        #expect(await h.read().first { $0.app.isEmpty }?.seconds == 10)
    }

    @Test func everyHourIsItsOwnAndAWeekIsKept() async throws {
        let db = try open(), h = TopHistory(database: db, now: at(9, 0, day: 1), calendar: cal)
        for day in [1, 2, 9, 10] { for i in 0...2 { h.take(snap(at(9, 59, day: day).addingTimeInterval(Double(i) * 40), [use("a", 100)], cpu: 100), memory: gb) } }
        let days = await Set(h.read().map { cal.component(.day, from: $0.at) }); #expect(days == [9, 10])
        #expect(await Set(h.read().map { cal.component(.hour, from: $0.at) }) == [9, 10])
    }

    @Test func onlyTheBiggestAreKept() {
        let all = (0..<100).map { AppHour(at: Date(), app: "a\($0)", name: "", path: "", cpu: Double($0), memory: Double(100 - $0)) }, w = TopHistory.worth(all)
        #expect(w.count == 40); #expect(w.first?.app == "a99"); #expect(w.contains { $0.app == "a0" }); #expect(Set(w.map(\.app)).count == 40)
    }

    @Test func anOldDatabaseGetsTheNewTable() throws {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("old-\(UUID()).sqlite3")
        do { _ = try Database.open(at: f) }
        _ = Shell.run("/usr/bin/sqlite3", [f.path, "DROP TABLE app_hours;"])
        let db = try Database.open(at: f); try db.saveAppHours([AppHour(at: at(9, 0), app: "a'b", name: "A 'B' ü", path: "/x", cpu: 1)], at: at(9, 0))
        #expect(try db.fetchAppHours(since: .distantPast).map(\.name) == ["A 'B' ü"])
        try db.saveAppHours([], at: at(9, 0)); #expect(try db.fetchAppHours(since: .distantPast).isEmpty)
    }

    // MARK: What the page shows

    private func hour(_ h: Int, _ v: [String: Double], other: Double = 0.5, seconds: Double = 3600, day: Int = 14) -> [AppHour] {
        let d = at(h, 0, day: day); return v.map { AppHour(at: d, app: $0.key, name: $0.key, path: "", cpu: $0.value * seconds, memory: 0, busy: $0.value >= 0.25 ? seconds * 0.8 : 0, seconds: seconds) } + [AppHour(at: d, app: "", name: "", path: "", cpu: (v.values.reduce(0, +) + other) * seconds, seconds: seconds)]
    }

    @Test func barsPerHour() {
        let rows = hour(9, ["Xcode": 2, "Zoom": 1]) + hour(14, ["Xcode": 6, "Claude": 1]) + hour(14, ["Xcode": 9], day: 13), h = TopHours.make(rows, .cpu, .today, now: at(15, 30), calendar: cal)
        #expect(h.bars.count == 24); #expect(h.busiest == 14); #expect(h.bars[14].total == 7.5); #expect(h.bars[3].seconds == 0); #expect(h.apps.first?.id == "Xcode")
        #expect(h.bars.allSatisfy { abs($0.parts.reduce(0, +) - $0.total) < 1e-9 && $0.parts.allSatisfy { $0 >= 0 } && $0.total <= h.top }); #expect(h.ticks.count >= 3 && h.ticks.count <= 6)
        #expect(TopHours.make(rows, .cpu, .yesterday, now: at(15, 30), calendar: cal).busiest == 14); #expect(TopHours.make(rows, .cpu, .week, now: at(15, 30), calendar: cal).bars.count == 168)
        #expect(TopHours.make([], .cpu, .today, now: at(15, 30), calendar: cal).busiest == nil)
        // The day the clocks change has 23 or 25 hours.
        #expect(TopHours.hours(.today, now: cal.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 12))!, calendar: cal).count == 23)
        #expect(TopHours.hours(.today, now: cal.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 12))!, calendar: cal).count == 25)
    }

    @Test func aFewMinutesAreNotTheBusiestHour() {
        let rows = hour(9, ["a": 3]) + hour(10, ["a": 9], seconds: 60)
        #expect(TopHours.make(rows, .cpu, .today, now: at(11, 0), calendar: cal).busiest == 9)
    }

    @Test func whatWasBehindAnHour() {
        let rows = hour(14, ["Xcode": 6.2, "Claude": 1.4, "tiny": 0.01], other: 0.7), l = TopHours.lines(rows, at: at(14, 0), .cpu)
        #expect(l.map { $0.app?.name ?? "other" } == ["Xcode", "Claude", "other"]); #expect(l[0].text == "Busy for 48 minutes"); #expect(TopHours.value(l[0].value, .cpu) == "6.2 cores")
        #expect(TopHours.story(l, total: 8.3, .cpu, cores: 18, memory: 64 * gb) == "Mostly Xcode, which kept 6 of your 18 cores busy.")
        #expect(TopHours.story(l, total: 0.2, .cpu, cores: 18, memory: 64 * gb) == "A quiet hour. Nothing worked hard.")
        #expect(TopHours.story(TopHours.lines(hour(14, ["a": 2, "b": 2, "c": 2]), at: at(14, 0), .cpu), total: 6.5, .cpu, cores: 18, memory: 64 * gb).hasPrefix("Spread over several apps."))
        #expect(TopHours.lines(rows, at: at(15, 0), .cpu).isEmpty)
        #expect(TopHours.busy(3590, of: 3600) == "All hour"); #expect(TopHours.busy(300, of: 300) == "All the time"); #expect(TopHours.busy(20, of: 3600) == "")
    }

    @Test func hoursHaveNames() {
        func plain(_ s: String) -> String { s.replacingOccurrences(of: "\u{202f}", with: " ") }
        #expect(plain(TopHours.title(at(14, 0), now: at(17, 0), calendar: cal)) == "2 PM to 3 PM"); #expect(plain(TopHours.title(at(14, 0), now: at(14, 20), calendar: cal)) == "2 PM until now")
        #expect(plain(TopHours.title(at(23, 0, day: 13), now: at(17, 0), calendar: cal)) == "Yesterday, 11 PM to 12 AM"); #expect(plain(TopHours.title(at(9, 0, day: 11), now: at(17, 0), calendar: cal)) == "Sunday, 9 AM to 10 AM")
        #expect(TopHours.part(1200, at(9, 0), now: at(17, 0))?.hasPrefix("Pulse saw 20 minutes of this hour.") == true); #expect(TopHours.part(3500, at(9, 0), now: at(17, 0)) == nil); #expect(TopHours.part(1200, at(17, 0), now: at(17, 20)) == nil)
    }

    @Test(arguments: [0.9, 1, 3.4, 9.2, 18, 64]) func linesHaveRoundNumbers(_ high: Double) { let s = TopHours.step(high); #expect(high / s >= 1.9 && high / s <= 6) }
}
