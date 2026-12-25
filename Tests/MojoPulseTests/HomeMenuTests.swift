import AIModel
import Foundation
import Testing
@testable import MojoPulse

private let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/Los_Angeles")!; return c }()
private func day(_ d: Int, _ h: Int, _ m: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: m))! }
private let now = day(23, 15, 0)

private func alert(_ key: String, _ c: [String: String] = [:], _ sev: IncidentSeverity = .watch, _ cat: IncidentCategory = .security, at: Date = day(16, 21, 10)) -> Incident {
    Incident(category: cat, severity: sev, detectorID: key, templateKey: key, context: c, signature: "\(key):\(c["name"] ?? c["process"] ?? "")", startedAt: at)
}
private let port = alert("security.unexpectedListener", ["process": "livekit-server", "port": "52685, 52688, 52754"])
private let startup = ["Redis", "Postgres", "a", "b", "c"].map { alert("security.persistenceNew", ["name": $0]) }
private let restarts = alert("event.panic", ["evidence_ts": "\(Int(day(22, 15, 12).timeIntervalSince1970))", "times": "3", "days": "10"], .watch, .system)
private let memory = alert("memory.critical", ["topProcess": "Docker (18 GB)", "topMemory": "Docker", "parts": "memory,swap,cpu,thermal"], .watch, .memory)
private let updates = alert("system.updatesPending", ["count": "3"], .watch, .system)
private let crash = alert("event.crash", ["process": "eza"], .watch, .system, at: day(22, 18, 58))
private let fake = alert("security.impersonation", ["name": "Google Chrome", "brand": "Google Chrome", "path": NSHomeDirectory() + "/Downloads/Google Chrome.app/Contents/MacOS/Google Chrome"], .issue, at: now.addingTimeInterval(-125))

private func safe(_ change: (inout SecuritySnapshot) -> Void = { _ in }) -> SecuritySnapshot {
    var s = SecuritySnapshot.empty
    s.scanned = true; s.fileVault = .ok; s.sip = .ok; s.gatekeeper = .ok; s.firewall = .ok; s.autoLogin = .ok; s.guestAccount = .ok; s.xprotect.automaticScans = true
    change(&s); return s
}
private func home(_ incidents: [Incident] = [], _ s: SecuritySnapshot? = safe()) -> HomeReading {
    var r = HomeReading()
    r.groups = AlertGroup.make(incidents); r.securityOn = true; r.checkedAt = now.addingTimeInterval(-70)
    r.network.name = "Home Wi-Fi"; r.network.state = .normal; r.network.internetMs = 18; r.network.verdict = .safe; r.network.vpn = true
    r.security = s.map { .make($0, sharing: SharingState(on: [:]), incidents: incidents, allowed: [], wifi: .fine(name: "Home Wi-Fi", how: "WPA3", router: true), updates: .waiting(0)) }
    r.apps = 27; r.processes = 1027; r.eventsToday = 4; r.vitals.ready = true
    return r
}
private extension HomeReading {
    var top: HomeHead { head(now: now, calendar: cal) }
    var lines: (rows: [HomeAlertRow], all: Int?) { rows(now: now, calendar: cal) }
    func place(_ name: String) -> String { places.first { $0.name == name }!.text }
}

@Suite struct HomeHeadTests {
    @Test func allClear() {
        let r = home()
        #expect(r.state == .clear)
        #expect(r.top == HomeHead(tone: .ok, title: "Your Mac is fine", text: "Nothing needs you. Checked 1 minute ago."))
        #expect(r.lines.rows.isEmpty && r.lines.all == nil)
        #expect(r.place("Security") == "All 13 checks passing")
    }

    @Test func severalThingsAreCountedAsGroups() {
        let r = home([port] + startup + [updates, crash])
        #expect(r.lines.rows.count == 3 && r.lines.all == 4)
        #expect(r.listTitle == "4 things to review")
    }

    @Test("What can wait does not make the Mac any less fine")
    func later() {
        let r = home([port] + startup + [updates, crash])
        #expect(r.state == .clear && r.top == HomeHead(tone: .ok, title: "Your Mac is fine", text: "4 things for when you have time. Checked 1 minute ago."))
        #expect(home([updates]).top.text == "1 thing for when you have time. Checked 1 minute ago.")
    }

    @Test func thingsToDoComeFirstWithTheirButton() {
        var r = home([port, restarts, memory]); r.scene = AlertScene(open: ["Docker"], update: day(11, 9, 0))
        #expect(r.top == HomeHead(tone: .watch, title: "2 things to do", text: "None serious. Checked 1 minute ago."))
        #expect(r.lines.rows.map(\.title) == ["Restarted by itself 3 times", "Memory is full, so this Mac is slow"])
        #expect(r.lines.rows.map(\.text) == ["In 10 days. A macOS update may fix it", "Docker uses the most, 18 GB"])
        #expect(r.lines.rows.map { $0.button?.label } == ["Open Software Update", "Quit Docker"] && r.lines.rows.map { $0.button?.look } == [.main, .plain])
        r.scene = AlertScene(); #expect(r.lines.rows[0].text.hasSuffix("3:12 PM") && !r.lines.rows[0].text.contains("update"))
    }

    @Test("Three alerts all fit, so there is no See all")
    func threeFit() { let l = home([port, updates, crash]).lines; #expect(l.rows.count == 3 && l.all == nil) }

    @Test("Data that may be leaving this Mac is never called not urgent")
    func dataLeaving() {
        let r = home([updates, alert("ai.newPlace", ["name": "Codex", "sent": "240 MB"])])
        #expect(r.top == HomeHead(tone: .watch, title: "1 thing to do", text: "Checked 1 minute ago."))
        #expect(!home([memory, alert("ai.newPlace", ["name": "Codex"])]).top.text.contains("None serious"))
    }

    @Test func aFakeAppTakesOver() {
        let r = home([fake, memory, restarts, alert("security.insecureWifi"), port])
        #expect(r.state == .serious)
        #expect(r.top == HomeHead(tone: .serious, title: "A fake app is running", text: "Found 2 minutes ago"))
        let box = r.serious(now: now)
        #expect(box?.name == "Google Chrome")
        #expect([box?.before, box?.name, box?.after].compactMap { $0 }.joined() == "An app called Google Chrome is running from Downloads, but Google did not sign it.")
        #expect(box?.path?.hasSuffix("MacOS/Google Chrome") == true)
        // The box is the first alert, so it is not repeated below.
        #expect(r.lines.rows.count == 2 && r.lines.all == 5)
        #expect(!r.lines.rows.contains { $0.group?.key == "security.impersonation" })
        #expect(r.places[1].tone == .serious)
    }

    @Test("Something serious is said before a lost connection")
    func seriousBeatsOffline() { var r = home([fake]); r.network.offline = true; #expect(r.state == .serious) }

    @Test func firstCheck() {
        var r = home([], nil); r.checking = true; r.checkedAt = nil
        #expect(r.top == HomeHead(tone: .neutral, title: "Checking your Mac", text: "The first check is still running"))
        #expect(r.place("Security") == "Checking protections")
    }

    @Test("Without the security checks the menu does not say it checked")
    func checksOff() {
        var r = home([], nil); r.securityOn = false
        #expect(r.top.text == "Nothing needs you. Security checks are off.")
        #expect(r.place("Security") == "Checks are off")
    }

    /// Dismissing an alert does not turn the setting back on.
    @Test func dismissedButStillOff() {
        let firewall = home([], safe { $0.firewall = .problem })
        #expect(firewall.top == HomeHead(tone: .ok, title: "Your Mac is fine", text: "No new alerts. Checked 1 minute ago."))
        #expect(firewall.place("Security") == "1 to fix")
        let sip = home([], safe { $0.sip = .problem })
        #expect(sip.top == HomeHead(tone: .watch, title: "1 thing to review", text: "See Security. Checked 1 minute ago."))
        #expect(sip.place("Security") == "1 serious")
    }
}

@Suite struct HomeOfflineTests {
    private func offline(_ incidents: [Incident] = [], link: Bool = true, router: NetworkReading.Router = .answers(2)) -> HomeReading {
        var r = home(incidents); r.network.offline = true; r.network.hasLink = link; r.network.router = router; r.network.offlineSince = day(23, 14, 14); return r
    }

    @Test func saysSinceWhenAndWhere() {
        let r = offline([port] + startup)
        #expect(r.top == HomeHead(tone: .watch, title: "No internet", text: "Since 2:14 PM. Pulse is still watching this Mac."))
        #expect(r.lines.rows.first?.title == "The problem is past your router")
        #expect(r.lines.rows.first?.group == nil)
        #expect(r.place("Network") == "Connected, no internet")
        #expect(r.networkVital.note == "no internet" && r.networkVital.dot == .serious && r.networkVital.value == [.none])
    }

    @Test func blamesOnlyWhatWasAsked() {
        #expect(offline(router: .silent).lines.rows[0].title == "Your router does not answer")
        #expect(offline(router: .unknown).lines.rows[0].text == "Checking whether your router answers")
    }

    @Test func noNetworkAtAll() {
        let r = offline(link: false)
        #expect(r.top.title == "Not connected")
        #expect(r.lines.rows[0].title == "This Mac is not on a network")
        #expect(r.place("Network") == "Not connected")
    }
}

@Suite struct HomeRowTests {
    @Test func rowsReadAsDrawn() {
        let r = home([port] + startup + [updates]).lines.rows
        #expect(r.map(\.title) == ["livekit-server is open to your network", "5 new startup items", "3 software updates"])
        #expect(r.map(\.text) == ["3 ports, first seen Dec 16", "Redis, Postgres and 3 more", "Ready to install from Apple"])
        let ai = HomeReading.row(AlertGroup(id: "x", incidents: [alert("ai.newPlace", ["name": "Codex", "sent": "240 MB"])]), now: now, calendar: cal)
        #expect(ai.title == "Codex is sending a lot of data")
        #expect(ai.text == "Over 240 MB to a new address in 10 minutes")
    }

    @Test("Long names leave room for how many more there are")
    func longNames() {
        let names = ["maestro-host-care", "nightly-extended", "c", "d", "e", "f", "g"].map { alert("security.persistenceNew", ["name": $0]) }
        #expect(HomeReading.row(AlertGroup(id: "x", incidents: names), now: now, calendar: cal).text == "maestro-host-care and 6 more")
    }

    private func item(_ i: [Incident]) -> HomeListItem { .make(AlertGroup(id: "x", incidents: i), now: now, calendar: cal) }

    @Test func theListOffersWhatIsDrawn() {
        #expect(item([port]).choices.map(\.label) == ["Allow this app", "See ports"])
        #expect(item([port]).choices.map(\.act) == [.allow, .page(.ports)])
        let s = item(startup)
        #expect(s.lines.map(\.name) == ["Redis", "Postgres", "a"] && s.more == 2)
        #expect(s.choices.map(\.label) == ["Allow all 5", "Review each"])
        #expect(item([startup[0]]).choices.map(\.label) == ["Allow it", "Review it"])
        #expect(item([updates]).choices.map(\.label) == ["Not now", "Open Software Update"])
        #expect(item([crash]).text == "Once, yesterday at 6:58 PM")
    }

    @Test("Something serious can only be opened from the list, not waved away")
    func seriousIsOpened() { #expect(item([fake]).choices.map(\.act) == [.alert]) }
}

@Suite struct HomePlaceTests {
    @Test func placesReadAsDrawn() {
        let r = home([port] + startup)
        #expect(r.places.map(\.text) == ["Home Wi-Fi is safe, VPN on", "2 to fix", "27 apps, 1,027 in all", "4 events today"])
        #expect(r.places.map(\.page) == [.network, .security, .processes, .history])
    }

    @Test func eventsAndUnknowns() {
        var r = home(); r.eventsToday = 0; #expect(r.place("History") == "Nothing yet")
        r.eventsToday = 1; #expect(r.place("History") == "1 event today")
        r.eventsToday = nil; #expect(r.place("History") == "Not available")
        r.processes = nil; #expect(r.place("Processes") == "Counting")
        r.network.verdict = nil; r.checkingNetwork = true; #expect(r.place("Network") == "Checking this network")
        r.network.verdict = .risky; #expect(r.places[0].tone == .serious)
    }

    @Test("A check that could not be read is not counted as passing")
    func unread() { #expect(home([], safe { $0.firewall = .unknown }).place("Security") == "12 passing, 1 not checked") }
}

@Suite struct HomeVitalTests {
    private func speeds(_ down: Double, _ up: Double) -> [HomeVital.Part] { var r = home(); r.vitals.down = down; r.vitals.up = up; return r.networkVital.value }

    @Test func speedsShareTheLargerUnit() {
        #expect(speeds(28 * 1024, 16 * 1024) == [.down, .big("28"), .up, .big("16"), .unit("KB/s")])
        #expect(speeds(1.8 * 1_048_576, 150 * 1024) == [.down, .big("1.8"), .up, .big("0.1"), .unit("MB/s")])
        #expect(speeds(2 * 1024, 40 * 1_048_576) == [.down, .big("0"), .up, .big("40.0"), .unit("MB/s")])
        #expect(speeds(0, 0) == [.down, .big("0"), .up, .big("0"), .unit("KB/s")])
    }

    @Test("Before two readings there are no speeds, only a dash")
    func measuring() {
        var r = home(); r.vitals.ready = false
        for v in [r.networkVital, r.cpuVital, r.memoryVital, r.diskVital, r.thermalVital] { #expect(v.note == "measuring" && v.value == [.none] && v.dot == .waiting) }
    }

    @Test func cpuAndGPU() {
        var r = home(); r.vitals.cpu = 60.6; r.vitals.gpu = 5; r.vitals.cpuNote = "mostly Xcode"
        #expect(r.cpuVital.value == [.big("61%"), .split, .second("5%")])
        #expect(r.cpuVital.spoken == "CPU · GPU, mostly Xcode, 61%, graphics 5%")
        r.vitals.gpu = nil; #expect(r.cpuVital.name == "CPU")
    }

    @Test func memoryDiskAndHeat() {
        var r = home(); r.vitals.memoryUsed = 46 << 30; r.vitals.memoryTotal = 64 << 30; r.vitals.diskFree = 616_000_000_000; r.vitals.diskTotal = 1_995_000_000_000; r.vitals.celsius = 64; r.vitals.heat = "CPU"
        #expect(r.memoryVital.value == [.big("46"), .unit("of 64 GB")] && r.memoryVital.note == "no pressure")
        #expect(r.diskVital.value == [.big("616"), .unit("GB free")] && r.diskVital.note == "of 2 TB")
        #expect(r.thermalVital.note == "warm, from the CPU" && r.thermalVital.dot == .fine)
        r.vitals.diskFree = 100_000_000_000; #expect(r.diskVital.dot == .watch)
        r.vitals.celsius = 97; #expect(r.thermalVital.dot == .serious)
    }

    @Test("An alert never makes a dot calmer than the reading")
    func dotsTakeTheWorse() {
        var r = home(); r.vitals.celsius = 97; r.vitals.alerts[.thermal] = false
        #expect(r.thermalVital.dot == .serious)
        r.vitals.celsius = 60; #expect(r.thermalVital.dot == .watch)
        r.vitals.alerts[.thermal] = true; #expect(r.thermalVital.dot == .serious)
    }

    @Test func engines() {
        var r = home(); r.vitals.neural = .init(watts: 2.13, since: now.addingTimeInterval(-250))
        #expect(r.engineVital(neural: true, now: now).note == "busy 4 min")
        #expect(r.engineVital(neural: true, now: now).value == [.big("2.1"), .unit("W")])
        r.vitals.neural = .init(watts: 0, since: nil); #expect(r.engineVital(neural: true, now: now).note == "quiet now")
    }

    @Test func amountsThisHour() {
        #expect(HomeReading.moved(1.1 * 1_073_741_824) == "1.1 GB")
        #expect(HomeReading.moved(268 * 1_048_576) == "268 MB")
        #expect(HomeReading.moved(512 * 1024) == "512 KB")
    }
}

@Suite struct HomeStripTests {
    private let minute = FlowWatcher.minute(now)
    private func snap(_ lines: [(ai: String, place: String, sent: UInt64)], running: [String]) -> Snapshot {
        var s = Snapshot()
        s.engines = running.map { AIState(id: $0, name: $0.capitalized, app: true, commandLine: true, running: true, programs: [:]) }
        s.lines = lines.map { Line(engine: $0.ai, via: nil, place: Place(name: $0.place, sure: $0.place.first!.isNumber ? .unknown : .service), minutes: [minute - 3: Bytes(rx: 1000, tx: $0.sent)], info: RouteInfo(process: $0.ai)) }
        return s
    }

    @Test func nothingRunningMeansNoStrip() {
        #expect(HomeStrip.make(snap([], running: []), oddities: [], learning: false, blind: false, now: now) == nil)
        #expect(HomeStrip.make(nil, oddities: [], learning: false, blind: false, now: now) == nil)
        // Unless it was there when the menu opened.
        #expect(HomeStrip.make(snap([], running: []), oddities: [], learning: false, blind: false, always: true, now: now)?.title == "No AI tools open")
    }

    @Test func countsTheOnesAtWork() {
        let s = HomeStrip.make(snap([("claude", "Anthropic", 100_000_000), ("chatgpt", "OpenAI", 25_000_000)], running: ["claude", "chatgpt", "gemini"]), oddities: [], learning: false, blind: false, now: now)!
        #expect(s.title == "2 AI tools at work")
        #expect(s.text == "125 MB sent this hour, nothing unusual")
        #expect(s.rows.map(\.place) == ["Anthropic", "OpenAI", nil])
    }

    @Test("While it is still learning what is usual, it does not say nothing is unusual")
    func learning() {
        let s = HomeStrip.make(snap([("claude", "Anthropic", 5_000_000)], running: ["claude"]), oddities: [], learning: true, blind: false, now: now)!
        #expect(!s.text.contains("unusual") && s.title == "1 AI tool at work")
    }

    @Test func anOddPlaceIsShownFirstAndNamedUnknown() {
        let odd = AIOddity(ai: "chatgpt", speaker: "Codex", via: nil, place: "203.0.113.66", sent: 240_000_000, minutes: 6, pid: 1, path: "", chain: [], started: now)
        let s = HomeStrip.make(snap([("chatgpt", "OpenAI", 900_000_000), ("chatgpt", "203.0.113.66", 240_000_000)], running: ["chatgpt"]), oddities: [odd], learning: false, blind: false, now: now)!
        #expect(s.rows[0].place == "Unknown" && s.rows[0].odd && s.text == "See where the data is going")
    }

    @Test func threeAtMostAndTheBusiestOnesStay() {
        let s = HomeStrip.make(snap([("d", "D", 9_000_000), ("c", "C", 5_000_000), ("b", "B", 7_000_000)], running: ["a", "b", "c", "d"]), oddities: [], learning: false, blind: false, now: now)!
        #expect(s.rows.map(\.ai) == ["b", "c", "d"])
    }

    @Test func blindSaysSo() {
        let s = HomeStrip.make(snap([("claude", "Anthropic", 5)], running: ["claude"]), oddities: [], learning: false, blind: true, now: now)!
        #expect(s.text == "Can’t see connections right now" && s.title == "1 AI tool open")
    }
}

@Suite @MainActor struct HomeModelTests {
    /// The menu always opens at the top, with the rows it had when it opened.
    @Test func closingGoesBackToTheTop() {
        let m = HomeModel(); m.listsAll = true; m.settle(neural: true, media: false, ai: true)
        m.closed()
        #expect(!m.listsAll && !m.isOpen && m.showsNeural && !m.showsMedia && m.showsAI)
    }
}

@Suite struct HomePlanTests {
    private func access(_ l: [String: [Limit]], signedIn: [String] = []) -> Access { var a = Access(); a.limits = l; for s in signedIn { a.signIns[s] = "file, only you" }; return a }
    private func limit(_ used: Double, _ resets: Date?, name: String = "week", read: TimeInterval = 60) -> Limit { Limit(name: name, usedPercent: used, resets: resets, asOf: now.addingTimeInterval(-read)) }
    private func make(_ ids: [String], _ a: Access?, asking: Bool = false) -> [HomePlan] { HomePlan.make(ids, a, asking: asking, now: now, calendar: cal) }
    private func plain(_ s: String?) -> String? { s?.replacingOccurrences(of: "\u{202F}", with: " ") }
    private func vital(_ p: [HomePlan]) -> HomeVital { var r = home(); r.plans = p; return r.plansVital }

    @Test("A reset is a time today, a day this week, or a date")
    func resets() {
        let p = make(["grok", "ollama", "gemini", "chatgpt", "claude", "maestro"], access(["claude": [limit(34, day(23, 17, 40))], "chatgpt": [limit(61, day(25, 9, 14))], "gemini": [limit(12, day(29, 23, 59))], "grok": [limit(9, day(30, 9, 14))]]))
        // Models on this Mac and apps that use the others' plans have no line.
        #expect(p.map(\.name) == ["Claude", "ChatGPT", "Gemini", "Grok"])
        #expect(p.map(\.used) == [34, 61, 12, 9])
        #expect(plain(p[0].text) == "resets 5:40 PM" && p[1].text == "resets Friday" && p[2].text == "resets Tuesday")
        #expect(p[3].text.contains("30") && p[3].text.contains("Dec"))
        #expect(p[1].until == "Fri" && plain(p[0].until) == "5:40 PM")
    }

    @Test("The limit closest to running out speaks for its AI, and one that has started over does not")
    func tightest() {
        let two = make(["claude"], access(["claude": [limit(34, day(23, 17, 40), name: "5 hours"), limit(82, day(27, 9, 0))]]))[0]
        #expect(two.used == 82 && two.text == "resets Sunday" && two.all == "5 hours: 34% used\nWeek: 82% used")
        let over = make(["claude"], access(["claude": [limit(97, day(23, 14, 50), name: "5 hours"), limit(40, day(27, 9, 0))]]))[0]
        #expect(over.used == 40)
        // Both used up: it only works again after the later one.
        #expect(make(["claude"], access(["claude": [limit(100, day(23, 17, 40)), limit(100, day(27, 9, 0))]]))[0].text == "resets Sunday")
        #expect(make(["claude"], access(["claude": [limit(97, day(23, 14, 50))]]))[0] .text == "has reset")
    }

    @Test("A number read long ago is not shown as today's")
    func old() {
        let a = access(["claude": [limit(99, nil, read: 2.2 * 86400)], "chatgpt": [limit(51, day(30, 9, 14), read: 5 * 3600)]], signedIn: ["grok"])
        let p = make(["claude", "chatgpt", "gemini", "grok"], a)
        #expect(p.map(\.used) == [nil, nil, nil, nil])
        #expect(p.map(\.text) == ["read 2 days ago", "read 5 hr ago", "signed out", "could not read"])
        // While being asked again the last answer stays, except Claude, which cannot be asked.
        let again = make(["claude", "chatgpt", "gemini", "grok"], a, asking: true)
        #expect(again.map(\.used) == [nil, 51, nil, nil])
        #expect(again.map(\.text)[2...] == ["checking", "checking"] && again[0].text == "read 2 days ago")
        #expect(make(["claude"], access(["claude": [limit(20, nil, read: 720)]]))[0] .text == "read 12 min ago")
        #expect(make(["claude", "grok"], nil).allSatisfy { $0.text == "checking" && $0.used == nil })
    }

    @Test func theClosedLine() {
        func p(_ n: String, _ used: Int?, _ until: String? = "Fri") -> HomePlan { HomePlan(id: n, name: n, used: used, text: "", until: until) }
        let calm = vital([p("Claude", 34), p("ChatGPT", 61)])
        #expect(calm.note == "ChatGPT is highest" && calm.value == [.big("61"), .unit("%")] && calm.dot == .fine)
        let near = vital([p("Claude", 92, "5:40 PM"), p("ChatGPT", 61)]); #expect(near.note == "Claude, until 5:40 PM" && near.dot == .watch)
        #expect(vital([p("Claude", 79)]).dot == .fine && vital([p("Claude", 80)]).dot == .watch && vital([p("Claude", 100)]).dot == .serious)
        #expect(vital([p("Claude", 100, nil)]).note == "Claude" && vital([p("Claude", 34)]).note == "Claude")
        #expect(vital([p("Claude", 0), p("Grok", 0)]).note == "none used yet")
        let none = vital([p("Claude", nil)]); #expect(none.note == "not known" && none.value == [.none] && none.dot == .off)
        let wait = vital([HomePlan(id: "claude", name: "Claude", text: HomePlan.checking)]); #expect(wait.note == "checking" && wait.dot == .waiting)
    }

    @Test("99.6 percent is not used up")
    func rounding() { #expect(HomePlan.percent(99.6) == 99 && HomePlan.percent(100) == 100 && HomePlan.percent(104) == 100 && HomePlan.percent(0.4) == 0) }
}
