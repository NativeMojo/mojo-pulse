import AIModel
import AppKit
import Foundation
import Testing
@testable import MojoPulse

private func use(_ n: String, _ cpu: Double, _ mb: Double = 100, roots: [Int] = [1]) -> AppUse { AppUse(id: n, name: n, path: "/Applications/\(n).app/Contents/MacOS/\(n)", cpu: cpu, memory: UInt64(mb * 1_048_576), count: 1, roots: roots) }
private func info(_ pid: Int, _ path: String, _ cpu: Double = 1, _ mem: UInt64 = 10) -> ProcInfo { ProcInfo(pid: pid, name: (path as NSString).lastPathComponent, path: path, cpuPercent: cpu, memoryBytes: mem) }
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

    @Test func theListHasTheFiveBiggestOfBoth() {
        var o = TopOrder(); let apps = (1...8).map { use("a\($0)", Double(90 - $0 * 10), Double($0 * 100)) }, p = o.take(apps)
        #expect(p.filter(\.inCPU).map(\.app.id) == ["a1", "a2", "a3", "a4", "a5"]); #expect(Set(p.filter(\.inMemory).map(\.app.id)) == ["a4", "a5", "a6", "a7", "a8"]); #expect(p.count == 8)
        #expect(p.map(\.app.cpu) == p.map(\.app.cpu).sorted(by: >))
    }

    @Test func rowsDoNotJump() {
        var o = TopOrder(); _ = o.take([use("a", 50), use("b", 45), use("c", 5)])
        #expect(o.take([use("a", 45), use("b", 49), use("c", 5)]).map(\.app.id) == ["a", "b", "c"])
        #expect(o.take([use("a", 45), use("b", 80), use("c", 5)]).map(\.app.id) == ["b", "a", "c"])
        #expect(o.take([use("a", 45), use("c", 5)]).map(\.app.id) == ["a", "c"])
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
        for r in [f.cpuRing, f.memoryRing] { #expect(r.first?.from == 0); #expect(abs((r.last?.to ?? 0) - 1) < 1e-9); #expect(zip(r, r.dropFirst()).allSatisfy { $0.to == $1.from }) }
        #expect(f.cpuRing.map(\.kind) == [.app("a"), .app("b"), .other]); #expect(f.memoryRing.last?.kind == .free)
        #expect(f.share == 0.2); #expect(f.otherCPU == 50); #expect(f.otherMemory == 29 * gb)
        // More counted per app than macOS says is in use: nothing below zero.
        #expect(facts([use("a", 1, 99_000)], cpu: 1, used: gb).otherMemory == 0)
    }

    @Test func wordsSayHowMuchAndHowItIs() {
        #expect(TopWords.verdict(facts([use("Zoom", 142)], cpu: 200)) == .init(title: "Zoom uses the most right now", text: "1.4 of your 10 cores. Your Mac has plenty to spare."))
        #expect(TopWords.verdict(facts([use("Zoom", 42)], cpu: 50)).text.hasPrefix("40% of one core."))
        #expect(TopWords.verdict(facts([use("Zoom", 2)], cpu: 4)).title == "Nothing is working hard right now")
        #expect(TopWords.verdict(facts([use("Xcode", 900)], cpu: 950)).text == "9 of your 10 cores. Your Mac is working as hard as it can.")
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
    @Test(arguments: [642.0, 902, 1300]) func linesStayOnTheStage(_ w: Double) {
        for rows in 3...12 {
            let l = TopLayout(width: w, rows: rows)
            #expect(l.y(0) >= 16); #expect(l.y(rows - 1) + 16 <= l.height); #expect(l.width <= w)
            // Many different mixes of apps, in the order of the list.
            var g = Seeded(seed: UInt64(rows))
            for _ in 0..<60 {
                var w = (0..<rows - 1).map { _ in pow(Double.random(in: 0.02...1, using: &g), 3) }; let all = w.reduce(0, +) * Double.random(in: 1...3, using: &g); w = w.map { $0 / all }
                var from = 0.0, around = 0
                for r in w.indices {
                    let m = from + w[r] / 2, p = l.lane(mid: m, row: r, around: around), c = CGPoint(x: l.ring, y: l.middle); from += w[r]
                    if !TopLayout.faces(TopLayout.facing(m)) { around += 1 }
                    #expect(p.count == 56); #expect(abs(p.last!.y - l.y(r)) < 0.5); #expect(abs(p.last!.x - (l.list - 3)) < 0.5)
                    #expect(p.allSatisfy { $0.x > -8 && $0.x <= l.list && $0.y > -14 && $0.y < l.height + 14 }, "row \(r) of \(rows), \(m)")
                    let near = p.dropFirst().map { hypot($0.x - c.x, $0.y - c.y) }.min()!
                    #expect(near > l.radius + l.wide / 2 - 1, "row \(r) of \(rows), slice at \(m), \(near)")
                }
            }
        }
    }
    @Test(arguments: [0.40, 0.43, 0.46, 0.49, 0.52]) func aLowRowIsNotReachedFromAbove(_ mid: Double) {
        for (rows, row) in [(9, 5), (9, 6), (10, 7), (12, 8)] { for n in 0...2 { let l = TopLayout(width: 902, rows: rows), p = l.lane(mid: mid, row: row, around: n); #expect(p.map(\.y).min()! >= l.y(row) - 8, "\(rows) \(row) \(n)") } }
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
