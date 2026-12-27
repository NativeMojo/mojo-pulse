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
    r.network.name = "Home Wi-Fi"; r.network.state = .normal; r.network.internetMs = 18; r.network.verdict = .safe; r.network.vpn = .web
    r.security = s.map { .make($0, sharing: SharingState(on: [:]), incidents: incidents, allowed: [], wifi: .fine(name: "Home Wi-Fi", how: "WPA3", router: true), updates: .waiting(0)) }
    r.network.localAddress = "192.168.1.24"; r.network.publicAddress = "203.0.113.42"; r.apps = 27; r.eventsToday = 4; r.vitals.ready = true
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
        #expect(r.place("Security") == "All fine")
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
        #expect(r.places[0].tone == .serious)
    }

    @Test("Something serious is said before a lost connection")
    func seriousBeatsOffline() { var r = home([fake]); r.network.offline = true; #expect(r.state == .serious) }

    @Test func firstCheck() {
        var r = home([], nil); r.checking = true; r.checkedAt = nil
        #expect(r.top == HomeHead(tone: .neutral, title: "Checking your Mac", text: "The first check is still running"))
        #expect(r.place("Security") == "Checking")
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
        #expect(r.net.text == "Connected, no internet" && r.net.tone == .watch)
        let t = r.internetTile(now: now, calendar: cal)
        #expect(t.value == nil && t.word == "No internet" && t.second == "Since 2:14 PM" && t.side.isEmpty)
    }

    @Test func blamesOnlyWhatWasAsked() {
        #expect(offline(router: .silent).lines.rows[0].title == "Your router does not answer")
        #expect(offline(router: .unknown).lines.rows[0].text == "Checking whether your router answers")
    }

    @Test func noNetworkAtAll() {
        let r = offline(link: false)
        #expect(r.top.title == "Not connected")
        #expect(r.lines.rows[0].title == "This Mac is not on a network")
        #expect(r.net.name == "Not connected" && r.internetTile(now: now, calendar: cal).word == "Not connected")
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
        #expect(r.places.map(\.text) == ["2 to fix", "27 apps", "4 today"])
        #expect(r.places.map(\.page) == [.security, .processes, .history])
    }

    @Test func eventsAndUnknowns() {
        var r = home(); r.eventsToday = 0; #expect(r.place("History") == "Nothing yet")
        r.eventsToday = nil; #expect(r.place("History") == "Not available")
        r.apps = 1; #expect(r.place("Processes") == "1 app")
        r.checking = true; #expect(r.place("Security") == "Checking")
        r.securityOn = false; #expect(r.place("Security") == "Checks are off")
    }

    @Test("A check that could not be read is not counted as passing")
    func unread() { #expect(home([], safe { $0.firewall = .unknown }).place("Security") == "1 not checked") }
}

@Suite struct HomeNetTests {
    @Test func bothAddressesCanBeCopied() {
        let n = home().net
        #expect(n.name == "Home Wi-Fi" && n.text == "Safe, VPN for web traffic" && n.tone == .ok)
        #expect(n.inside == HomeAddress(label: "Private IP", value: "192.168.1.24", word: "None right now") && n.outside.value == "203.0.113.42")
    }

    @Test("The public address is called the VPN's only while web pages go through one")
    func whoseAddress() {
        var r = home(); #expect(r.net.outside.label == "Public IP, from VPN")
        r.network.vpn = .some; #expect(r.net.outside.label == "Public IP")
        r.network.vpn = .web; r.network.publicAddress = nil; #expect(r.net.outside.label == "Public IP" && r.net.outside.word == "Could not check")
        r.network.checkingPublic = true; #expect(r.net.outside.word == "Looking it up")
    }

    @Test("An address from before the connection went down is not offered")
    func offline() {
        var r = home(); r.network.offline = true
        #expect(r.net.outside.value == nil && r.net.outside.word == "None right now" && r.net.inside.value == "192.168.1.24")
        r.network.hasLink = false; #expect(r.net.inside.value == nil && r.net.outside.value == nil && r.net.tone == .neutral)
    }

    @Test func howSafeItIs() {
        var r = home(); r.network.vpn = .none
        r.network.verdict = .caution; #expect(r.net.text == "Take care, VPN off" && r.net.tone == .watch)
        r.network.security = "Open, no password"; #expect(r.net.text == "Take care, open Wi-Fi, VPN off")
        r.network.verdict = .risky; #expect(r.net.text == "Not safe, open Wi-Fi, VPN off" && r.net.tone == .serious)
        r.network.verdict = nil; #expect(r.net.text == "Not checked yet, VPN off" && r.net.tone == .neutral)
        r.checkingNetwork = true; #expect(r.net.text == "Checking this network")
        r.checkingNetwork = false; r.network.onWiFi = false; #expect(r.net.name == "Connected by cable" && r.net.text == "VPN off")
        r.network.onWiFi = true; r.network.name = "Wi-Fi"; #expect(r.net.name == "This Wi-Fi")
    }
}

@Suite struct HomeTileTests {
    private func tile(_ change: (inout HomeReading) -> Void) -> HomeTile { var r = home(); change(&r); return r.internetTile(now: now, calendar: cal) }

    @Test("Each speed has its own unit")
    func speeds() {
        let t = tile { $0.vitals.down = 2.4 * 1_048_576; $0.vitals.up = 320 * 1024 }
        #expect(t.value == "2.4" && t.unit == "MB/s" && t.second == "320 KB/s" && t.side == "18 ms" && t.tone == nil)
        #expect(tile { _ in }.value == "0")
    }

    @Test func aSlowNetworkSaysSo() {
        #expect(tile { $0.network.state = .degraded; $0.network.internetMs = 240 }.side == "slow, 240 ms")
        #expect(tile { $0.network.state = .rough; $0.network.internetMs = nil }.side == "slow")
        #expect(tile { $0.network.state = .degraded }.tone == .watch && tile { $0.vitals.alerts[.network] = true }.tone == .serious)
        #expect(tile { $0.network.state = .paused }.side.isEmpty)
    }

    @Test("Before two readings there are no numbers")
    func measuring() {
        var r = home(); r.vitals.ready = false
        for t in [r.internetTile(now: now, calendar: cal), r.processorTile] { #expect(t.value == nil && t.word == "Measuring" && t.second.isEmpty) }
        #expect(r.gauges.map(\.value) == ["–", "–", "–"] && r.gauges.allSatisfy { $0.tone == .neutral && $0.note.isEmpty } && r.extras(now: now).isEmpty)
    }

    @Test func processor() {
        var r = home(); r.vitals.cpu = 60.6; r.vitals.gpu = 5; r.vitals.cpuNote = "mostly Xcode"
        #expect(r.processorTile.value == "61" && r.processorTile.second == "GPU 5%" && r.processorTile.tone == nil)
        #expect(r.processorTile.spoken == "Processor, 61 %, mostly Xcode, GPU 5%")
        r.vitals.gpu = nil; r.vitals.alerts[.cpu] = false; #expect(r.processorTile.second.isEmpty && r.processorTile.tone == .watch)
    }
}

@Suite struct HomeGaugeTests {
    private static func battery(_ percent: Int, charging: Bool) -> BatterySnapshot { BatterySnapshot(percent: percent, isCharging: charging, isPluggedIn: charging, healthLabel: "Good", healthCondition: nil, timeToFullMinutes: 52, timeToEmptyMinutes: nil, healthPercent: 87, cycleCount: 208, designCapacitymAh: nil, fullChargeCapacitymAh: nil, temperatureC: nil, voltageV: nil, adapterWatts: nil, adapterName: nil) }
    private func mac() -> HomeReading {
        var r = home(); r.vitals.memoryUsed = 46 << 30; r.vitals.memoryTotal = 64 << 30; r.vitals.diskFree = 616_000_000_000; r.vitals.diskTotal = 1_995_000_000_000; r.vitals.celsius = 64; r.vitals.heat = "CPU"
        r.vitals.battery = Self.battery(79, charging: true)
        return r
    }
    private func gauge(_ k: HomeGauge.Kind, _ change: (inout HomeReading) -> Void = { _ in }) -> HomeGauge { var r = mac(); change(&r); return r.gauges.first { $0.kind == k }! }

    @Test("A calm Mac has no color and no word")
    func calm() {
        let g = mac().gauges
        #expect(g.map(\.value) == ["46 GB", "79%", "616 GB", "64°"] && g.map(\.name) == ["Memory", "Battery", "Disk free", "Thermal"])
        #expect(g.allSatisfy { $0.tone == nil && $0.note.isEmpty } && g[1].charging)
        #expect(g.map(\.more) == ["46 of 64 GB used", "charging", "of 2 TB", "warm, from the CPU"])
    }

    @Test("Whatever is wrong says so in a word")
    func wrong() {
        #expect(gauge(.memory) { $0.vitals.pressure = .critical }.note == "full")
        let d = gauge(.disk) { $0.vitals.diskFree = 100_000_000_000 }; #expect(d.tone == .watch && d.note == "nearly full")
        let t = gauge(.thermal) { $0.vitals.celsius = 97 }; #expect(t.tone == .serious && t.note == "very hot")
        let b = gauge(.battery) { $0.vitals.battery = Self.battery(12, charging: false) }; #expect(b.tone == .watch && b.note == "low" && !b.charging)
        // An alert about something the gauge itself does not show.
        let m = gauge(.memory) { $0.vitals.alerts[.swap] = false }; #expect(m.tone == .watch && m.note == "needs a look")
    }

    @Test("An alert never makes a gauge calmer than the reading")
    func theWorseWins() {
        #expect(gauge(.thermal) { $0.vitals.celsius = 97; $0.vitals.alerts[.thermal] = false }.tone == .serious)
        #expect(gauge(.thermal) { $0.vitals.alerts[.thermal] = true }.tone == .serious)
    }

    @Test func whatThisMacDoesNotHave() {
        var r = mac(); r.vitals.battery = nil; r.vitals.celsius = nil
        #expect(r.gauges.map(\.kind) == [.memory, .disk, .thermal] && r.gauges[2].value == "Normal" && r.gauges[2].tone == nil)
        r.vitals.thermalState = .serious; #expect(r.gauges[2].value == "Hot" && r.gauges[2].note == "slowed down")
    }

    @Test("Extra lines are there only while they matter")
    func extras() {
        var r = mac(); #expect(r.extras(now: now).isEmpty)
        r.vitals.neural = .init(watts: 2.13, since: now.addingTimeInterval(-250))
        #expect(r.extras(now: now).map(\.name) == ["Neural Engine"] && r.extras(now: now)[0].parts.map(\.text) == ["busy 4 min", "2.1 W"])
        r.vitals.neural = nil; r.vitals.otherBattery = NeediestBattery(percent: 9, symbol: "", isCharging: false, deviceName: "Magic Mouse")
        #expect(r.extras(now: now).isEmpty)
        r.vitals.battery = nil; #expect(r.extras(now: now).map(\.name) == ["Magic Mouse"] && r.extras(now: now)[0].parts[0].tone == .serious)
        r.vitals.otherBattery = NeediestBattery(percent: 40, symbol: "", isCharging: false, deviceName: "Magic Mouse"); #expect(r.extras(now: now).isEmpty)
    }
}

@Suite struct HomePlotTests {
    private func samples(_ v: [Double]) -> [MetricSample] { v.enumerated().map { MetricSample(timestamp: now.addingTimeInterval(Double($0 * 2)), value: $1) } }

    @Test("The line reaches both edges, also when the next reading is late")
    func edges() {
        let s = samples(Array(repeating: 5, count: 40)), p = HomePlot(end: now.addingTimeInterval(81)).points(s, width: 100) { CGFloat($0) }
        #expect(p.first!.x <= 0 && p.last! == CGPoint(x: 100, y: 5) && zip(p, p.dropFirst()).allSatisfy { $0.x < $1.x })
        #expect(HomePlot(end: now).points([], width: 100) { CGFloat($0) }.isEmpty)
    }

    @Test("A peak changes the scale step by step, on its way in and out")
    func scale() {
        var v = Array(repeating: 0.0, count: 60); v[40] = 100; let s = samples(v)
        let tops = stride(from: 74.0, through: 150, by: 0.5).map { HomePlot(end: now.addingTimeInterval($0)).top(s) }
        #expect(tops.first == 0 && tops.last == 0 && tops.max() == 100 && zip(tops, tops.dropFirst()).allSatisfy { abs($0 - $1) < 13 })
    }

    @Test("What can be seen does not change when the next reading arrives")
    func noJumps() {
        let all = samples([3, 9, 4, 8, 2, 7, 5, 6]), end = now.addingTimeInterval(14 - HomePlot.lag), plot = HomePlot(end: end)
        func seen(_ s: [MetricSample]) -> [CGPoint] { Array(plot.points(HomePlot.calm(s), width: 100) { CGFloat($0) }.prefix { $0.x <= 100 }) }
        let before = seen(all.dropLast()), after = seen(all)
        #expect(before.count > 3 && before == after)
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
    }

    @Test func saysWhoWasHereLast() {
        func seen(_ ai: String, _ at: Date, _ kind: AISeen.Kind = .ai) -> AISeen { AISeen(kind: kind, ai: ai, name: "", detail: "", first: at, last: at, allowed: false) }
        func strip(_ s: [AISeen]) -> HomeStrip? { .make(snap([], running: []), oddities: [], learning: false, blind: false, seen: s, now: now, calendar: cal) }
        let s = strip([seen("chatgpt", day(22, 9, 0)), seen("claude", day(23, 11, 20)), seen("gemini", now, .place)])
        #expect(s?.title == "No AI tools running" && s?.text == "Claude was last here, at 11:20 AM" && s?.rows.isEmpty == true)
        #expect(strip([seen("chatgpt", day(22, 9, 0))])?.text == "ChatGPT was last here yesterday, 9:00 AM")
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
        let m = HomeModel(); m.listsAll = true; m.settle(neural: true, media: false)
        m.closed()
        #expect(!m.listsAll && !m.isOpen && m.showsNeural && !m.showsMedia)
    }
}

@Suite struct HomePlanTests {
    private func access(_ l: [String: [Limit]], signedIn: [String] = []) -> Access { var a = Access(); a.limits = l; for s in signedIn { a.signIns[s] = "file, only you" }; return a }
    private func limit(_ used: Double, _ resets: Date?, name: String = "week", read: TimeInterval = 60) -> Limit { Limit(name: name, usedPercent: used, resets: resets, asOf: now.addingTimeInterval(-read)) }
    private func make(_ ids: [String], _ a: Access?, asking: Bool = false) -> [HomePlan] { HomePlan.make(ids, a, asking: asking, now: now, calendar: cal) }
    private func plain(_ s: String?) -> String? { s?.replacingOccurrences(of: "\u{202F}", with: " ") }
    private func line(_ p: [HomePlan], open: Int = 1) -> HomePlanLine? { var r = home(); r.plans = p; r.ai = HomeStrip(rows: [], open: open, sent: 0); return r.planLine }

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

    @Test("One line, for the plan closest to running out")
    func theOneLine() {
        func p(_ n: String, _ used: Int?, _ until: String? = "Fri") -> HomePlan { HomePlan(id: n, name: n, used: used, text: "", until: until) }
        #expect(line([p("Claude", 34), p("ChatGPT", 61, "4:00\u{202F}PM"), p("Gemini", nil)]) == HomePlanLine(name: "ChatGPT plan", used: 61, text: "61% used, resets 4\u{202F}PM", tone: nil))
        #expect(line([p("Claude", 92, "5:40 PM"), p("ChatGPT", 61)]) == HomePlanLine(name: "Claude plan", used: 92, text: "92% used, resets 5:40 PM", tone: .watch))
        #expect(line([p("Claude", 100, nil)]) == HomePlanLine(name: "Claude plan", used: 100, text: "100% used", tone: .serious))
        #expect(line([p("Claude", 80, "16:00")])?.text == "80% used, resets 16:00")
        // Nothing is said about a plan that is not known, or while no AI runs.
        #expect(line([p("Claude", nil)]) == nil && line([]) == nil && line([p("Claude", 34)], open: 0) == nil)
    }

    @Test("99.6 percent is not used up")
    func rounding() { #expect(HomePlan.percent(99.6) == 99 && HomePlan.percent(100) == 100 && HomePlan.percent(104) == 100 && HomePlan.percent(0.4) == 0) }
}
