@testable import AIModel
import CoreGraphics
import Foundation
import Testing
@testable import MojoPulse

/// What the network pages show, from made-up traffic.
@MainActor struct NetPagesTests {
    typealias D = NetSampleData
    let now = NetSampleData.now
    /// Thirty days of made-up history. Only for tests that change nothing in it.
    static let month = try! NetSampleData.store()
    private func book(_ s: NetStore) throws -> NetBook { try s.book(now: now) }

    // MARK: Live

    private func flow(_ uses: [NetUse], book: NetBook = NetBook(), odd: Set<String> = [], order: NetOrder = NetOrder(), width: CGFloat = 912) -> NetFlow {
        NetFlow.make(now: uses, around: uses, busy: uses, book: book, odd: odd, order: order, width: width)
    }
    private func use(_ app: String, _ ip: String, _ b: UInt64 = 1000, _ way: NetWay = NetSampleData.wifi) -> NetUse { NetUse(app: app, remote: ip, way: way, bytes: Bytes(rx: b, tx: b / 2)) }
    @Test("New places are looked up busiest first, and never a home address or one already known")
    func lookupOrder() {
        let known = ["9.9.9.9": NetPlace(name: "Quad9", checked: true), "1.1.1.1": NetPlace(name: "1.1.1.1")]
        let all = [use("a", "8.8.8.8", 100), use("b", "1.1.1.1", 900), use("a", "9.9.9.9", 5000), use("a", "192.168.1.4", 9000), use("b", "8.8.8.8", 2000)]
        #expect(NetMonitor.unknown(all, known) == ["8.8.8.8", "1.1.1.1"])
    }
    @Test("Being asked to slow down is not shown as a failure while answers keep coming")
    func lookupState() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(NetMonitor.state(nil, lastWorked: nil, now: now) == .on)
        #expect(NetMonitor.state(.rateLimited, lastWorked: now - 60, now: now) == .on)
        #expect(NetMonitor.state(.rateLimited, lastWorked: now - 3600, now: now) == .failed(.rateLimited))
        #expect(NetMonitor.state(.rateLimited, lastWorked: nil, now: now) == .failed(.rateLimited))
        #expect(NetMonitor.state(.notAuthorized, lastWorked: now - 60, now: now) == .failed(.notAuthorized))
    }
    @Test("The calm dot is green until someone picks the system color")
    func greenByDefault() throws {
        let name = "pulse.tests.icon.\(UUID().uuidString)", store = try #require(UserDefaults(suiteName: name)); defer { store.removePersistentDomain(forName: name) }
        store.set("heartbeat", forKey: "ui.menuBarIconStyle")   // a choice that is gone
        let s = Settings(defaults: store); #expect(s.calmDot == .green)
        s.calmDot = .system; #expect(Settings(defaults: store).calmDot == .system)
    }

    @Test("The theme follows the Mac until someone picks another, and is remembered")
    func themeFollowsTheMac() throws {
        let name = "pulse.tests.theme.\(UUID().uuidString)", store = try #require(UserDefaults(suiteName: name)); defer { store.removePersistentDomain(forName: name) }
        #expect(Settings(defaults: store).theme == .system); #expect(PulseTheme.system.appearance == nil)
        for t in PulseTheme.allCases { Settings(defaults: store).theme = t; #expect(Settings(defaults: store).theme == t) }
        #expect(PulseTheme.light.appearance?.name == .aqua); #expect(PulseTheme.dark.appearance?.name == .darkAqua)
        store.set("sepia", forKey: "ui.theme"); #expect(Settings(defaults: store).theme == .system)
    }

    @Test func everyByteIsSomewhereInLive() {
        let l = D.live(), all = l.now(), f = flow(all), total = NetFacts.total(all)
        #expect(f.apps.reduce(0) { $0 + $1.bytes.total } == total.total); #expect(f.places.reduce(0) { $0 + $1.bytes.total } == total.total)
        #expect(f.streams.reduce(0) { $0 + $1.bytes.total } == total.total); #expect(f.apps.count <= NetFlow.rows && f.places.count <= NetFlow.rows)
        #expect(f.apps.contains { $0.id == .moreApps } && !f.foldedApps.isEmpty)
        #expect(Set(f.gates.map(\.way.kind)) == [.vpn, .direct, .local])
    }
    @Test func nothingInLiveOverlapsOrLeavesTheView() {
        for width in [642.0, 902, 1400] as [CGFloat] {
            let f = flow(D.live(odd: true).now(), odd: [D.helper], width: width)
            for list in [f.apps, f.places] { for (a, b) in zip(list, list.dropFirst()) { #expect(b.y - a.y >= 44) }; #expect(list.allSatisfy { $0.y > 40 && $0.y < NetFlow.full.height - 20 }) }
            for (a, b) in zip(f.gates, f.gates.dropFirst()) { #expect(b.y - b.half - (a.y + a.half) >= NetFlow.label - 1) }
            #expect(f.gates.allSatisfy { $0.y - $0.half > 0 && $0.y + $0.half <= NetFlow.full.height })
            let x = f.across; #expect(x.left + x.card < x.wall && x.wall < x.right && x.right + x.card <= width + 1)
        }
    }
    @Test func rowsStayWhereTheyAreWhenAppsComeAndGo() {
        let o = NetOrder(); _ = flow([use("a", "1.1.1.1"), use("b", "2.2.2.2"), use("c", "3.3.3.3")].sorted { $0.app < $1.app }, order: o)
        let first = flow([use("a", "1.1.1.1"), use("b", "2.2.2.2")], order: o).apps.map(\.id), later = flow([use("b", "2.2.2.2", 90_000), use("a", "1.1.1.1", 1)], order: o).apps.map(\.id)
        #expect(first == later)
    }
    @Test func somethingUnusualAlwaysHasARow() {
        let many = (0..<40).map { use("app\($0)", "1.1.1.\($0)", 5000) } + [use("strange", "203.0.113.66", 1)]
        let f = flow(many, odd: ["strange"]); #expect(f.apps.contains { $0.id == .app("strange") && $0.odd }); #expect(f.streams.contains { $0.odd })
        #expect(flow([]).apps.isEmpty && flow([]).gates.isEmpty)
        let quiet = NetFlow.idle([D.wifi, D.vpn, NetWay(kind: .direct, name: "Ethernet")]); #expect(quiet.gates.map(\.way.kind) == [.vpn, .direct, .local]); #expect(quiet.gates.map(\.sub) == ["Not in use", "Connected", "Not in use"])
        #expect(quiet.gates[1].way == D.wifi)
        #expect(NetBook().name("macos:time machine") == "Time Machine" && NetBook().name("/Applications/A b.app") == "A b" && NetBook().name("macos:itself") == "macOS itself")
    }
    @Test func clickingShowsWhatBelongsTogether() {
        let f = flow([use("a", "1.1.1.1"), use("b", "2.2.2.2", 10, D.vpn)]), r = f.related(.app("a"))
        #expect(r == [.app("a"), .place("1.1.1.1"), .way(D.wifi)])
    }

    // MARK: Map

    @Test func placesOnTheMapAreCitiesAndStates() throws {
        let s = Self.month, b = try book(s), uses = try s.uses(from: now.addingTimeInterval(-86400), to: now, now: now), spots = NetSpot.all(uses, b, odd: ["203.0.113.66"])
        let ca = spots.first { $0.title == "California, US" }; #expect(ca?.names.contains("Google") == true && ca?.names.contains("Cloudflare") == true)
        #expect(spots.first { $0.title == "Frankfurt, Germany" }?.tone == 2); #expect(!spots.contains { $0.names.contains("Studio NAS") }, "a shared folder at home is not on the map")
        #expect(spots.reduce(0) { $0 + $1.bytes.total } == uses.filter { $0.way.kind != .local }.reduce(0) { $0 + $1.bytes.total })
        #expect(NetSpot.title(NetPlace(name: "1.1.1.1")) == NetSpot.unknown); #expect(NetSpot.title(NetPlace(name: "x", city: "Singapore", country: "Singapore")) == "Singapore")
    }
    @Test func theWayOverTheGlobeStartsAndEndsOnTheGround() {
        let a = NetGlobeMath.vector(lon: -93, lat: 41), b = NetGlobeMath.vector(lon: 8.7, lat: 50), arc = NetGlobeMath.arc(a, b)
        func length(_ v: SIMD3<Double>) -> Double { (v * v).sum().squareRoot() }
        #expect(arc.count == 55); #expect(abs(length(arc[0]) - 1) < 0.001 && abs(length(arc[54]) - 1) < 0.001); #expect(length(arc[27]) > 1.05)
        #expect(NetGlobeMath.arc(a, a).isEmpty); #expect(NetGlobeMath.arc(a, a * -1).allSatisfy { length($0).isFinite })
    }

    // MARK: History

    @Test func historyAddsUpAndKeepsItsOrder() throws {
        let s = Self.month, b = try book(s), day = NetSpan.make(.day, now: now), cells = try s.series(day), h = NetHistory.make(cells, span: day, book: b)
        let real = cells.filter { $0.kind != .local }.reduce(UInt64(0)) { $0 + $1.bytes.total }
        #expect(h.total == real); #expect(h.lanes.reduce(0) { $0 + $1.total } == real); #expect(h.stack.reduce(0) { $0 + $1.total } == real); #expect(h.lanes.count == 9)
        #expect(h.lanes[0].key == D.helper && h.lanes[0].odd); #expect(h.lanes.last?.key == nil)
        #expect(NetHistory.make(cells, span: day, book: b, side: .down).total + NetHistory.make(cells, span: day, book: b, side: .up).total == real)
        #expect(NetHistory.make(cells, span: day, book: b, reach: .local).lanes.map(\.key) == [D.tm])
        let odd = h.marks.filter(\.odd).count; #expect(h.marks.count == 3 && odd == 1); #expect(h.grid.lines.count <= 4 && h.grid.top >= Double(h.totals.max()!))
        let week = NetSpan.make(.week, now: now), w = NetHistory.make(try s.series(week), span: week, book: b); #expect(w.lanes.filter { $0.slot != nil }.map(\.key) == h.lanes.filter { $0.slot != nil }.map(\.key))
        #expect(NetHistory.smooth([4, 0, 0, 0], from: 0).reduce(0, +) > 0); #expect(NetHistory.make([], span: day, book: NetBook()).total == 0)
    }

    // MARK: One app

    private func history(_ s: NetStore, _ app: String, vpn: Bool = false) throws -> NetAppHistory { NetAppHistory(hours: try s.hours(app: app, now: now), uses: try s.uses(from: NetSpan.days(30, now: now)[0], to: now, app: app, now: now), vpn: vpn) }

    @Test func aSuspiciousAppTellsWhatItDid() throws {
        let s = Self.month, b = try book(s), h = try history(s, D.helper, vpn: true), e = try #require(b.events.first { $0.app == D.helper }), a = b.apps[D.helper]
        let answer = NetAppFacts.answer(a, h, b, now: now, event: e); #expect(answer.title == "Two things are unusual" && answer.check); #expect(answer.text.contains("240 MB") && answer.text.contains("never used the internet"))
        let t = NetAppFacts.tiles(a, h, b, now: now, running: false, open: 0, event: e); #expect(t.map(\.value) == ["Not running", "241 MB", "241 MB", "1"]); #expect(t[0].sub.hasPrefix("Quit at 3:31")); #expect(t[1].sub == "Usual: nothing"); #expect(t[2].sub == "All of it last night"); #expect(t[3].sub == "New today")
        let story = NetAppFacts.story(a, h, event: e, running: false, now: now); #expect(story.map(\.title) == ["Used the internet for the first time", "Started sending", "Closed the connection and quit"]); #expect(story[0].sub == "Opened a secure connection to 203.0.113.66, on Home Wi-Fi, not the VPN")
        let bars = NetUseBars.make(.day, h.counted, app: a?.first, since: b.since, event: e, now: now); #expect(bars.outs.reduce(0, +) == 240_000_000); #expect(bars.odd.count == 1 && bars.usual == nil && bars.note == "Its usual amount: none"); #expect(bars.top == 240_000_000)
        let through = try s.usedVPN(around: e.at); #expect(through)
        var fine = e; fine.done = true; let left = NetUseBars.make(.day, h.counted, app: a?.first, since: b.since, event: fine, now: now).odd; #expect(left.isEmpty)
    }
    @Test func anOrdinaryAppIsComparedWithItself() throws {
        let s = Self.month, b = try book(s), h = try history(s, D.chrome), a = b.apps[D.chrome]
        #expect(NetAppFacts.answer(a, h, b, now: now, event: nil).title == "Nothing unusual")
        let month = NetUseBars.make(.month, h.counted, app: a?.first, since: b.since, now: now), sum = h.counted.reduce(UInt64(0)) { $0 + $1.bytes.total }
        for l in [NetSpan.Length.day, .week, .month] { let x = NetUseBars.make(l, h.counted, app: a?.first, since: b.since, now: now); #expect(x.usual != nil && x.note == "Shaded: its usual amount"); #expect(x.ins.count == x.outs.count && x.ticks.last.map { $0.at == x.ins.count - 1 } == true) }
        #expect(month.ins.count == 30 && month.ins.reduce(0, +) + month.outs.reduce(0, +) == sum); #expect(month.ins.last == b.days[D.chrome]?.last?.rx)
        let before = month.ins.dropLast().reduce(0, +) / 29; #expect(month.usual!.rx == before)
        let t = NetAppFacts.tiles(a, h, b, now: now, running: true, open: 23, event: nil); #expect(t[0].value.isEmpty && t[0].sub == "23 open connections"); #expect(t[1].sub.hasPrefix("Usual by now: ")); let warned = t.filter(\.warn); #expect(warned.isEmpty)
        #expect(NetUseBars.make(.hour, [], minutes: Array(repeating: Bytes(rx: 2, tx: 1), count: 60), app: nil, since: nil, now: now).ins.reduce(0, +) == 120)
    }
    @Test func theFirstDayClaimsNothing() throws {
        let s = try D.store(first: true), b = try book(s), h = try history(s, D.chrome), a = b.apps[D.chrome]
        #expect(NetAppFacts.answer(a, h, b, now: now, event: nil).title == "Too early to say what is usual"); #expect(NetUseBars.make(.day, h.counted, app: a?.first, since: b.since, now: now).usual == nil)
        #expect(NetAppFacts.tiles(a, h, b, now: now, running: true, open: 1, event: nil)[1].sub == "Too new to compare"); #expect(NetAppFacts.answer(nil, NetAppHistory(), b, now: now, event: nil).title == "Nothing here yet")
    }
    @Test func aReportedServerIsAlwaysSaid() throws {
        let s = try D.store(); var q = D.places["142.250.72.110"]!; q.flagged = true; try s.set(q, ip: "142.250.72.110"); let b = try book(s), answer = NetAppFacts.answer(b.apps[D.chrome], try history(s, D.chrome), b, now: now, event: nil)
        #expect(answer.tone.isWarning && answer.text.contains("reported") && answer.text.contains("142.250.72.110"))
    }
    @Test func aBackupAtHomeIsCountedAndCalledLocal() throws {
        let s = Self.month, h = try history(s, D.tm); #expect(h.localOnly && h.counted.reduce(UInt64(0)) { $0 + $1.bytes.total } > 30_000_000_000); #expect(NetAppFacts.wayOut(Set(h.uses.map(\.way))) == "Local network")
    }

    // MARK: One place

    @Test func aPlaceIsFoundByNameAddressOrCity() throws {
        let b = try book(Self.month)
        #expect(NetAppFacts.addresses("Google", b) == ["142.250.189.14", "142.250.72.110"]); #expect(NetAppFacts.addresses("203.0.113.66", b) == ["203.0.113.66"]); #expect(NetAppFacts.addresses("California, US", b).count > 4); #expect(NetAppFacts.addresses("Nowhere", b).isEmpty)
    }
    @Test func whatIsSaidAboutAPlace() {
        let D = NetSampleData.places, strange = D["203.0.113.66"]!, google = D["142.250.72.110"]!
        func say(_ p: [NetPlace], _ l: NetMonitor.Lookups = .on) -> NetAppFacts.Answer { NetAppFacts.answer(place: "x", p, lookups: l) }
        #expect(say([strange]).title == "Nothing is known about this address" && say([strange]).tone.isWarning); #expect(say([google]).title == "A known place"); #expect(say([D["192.168.1.20"]!]).title == "On your local network")
        var fine = strange; fine.fine = true; #expect(say([fine]).title == "Not a problem"); var bad = google; bad.flagged = true; #expect(say([google, bad]).title == "An address here has been reported"); bad.fine = true; #expect(!say([bad]).tone.isWarning)
        let new = NetPlace(name: "9.9.9.9"); #expect(!say([new], .off).tone.isWarning && say([new], .off).text.contains("Settings")); #expect(say([new]).text.contains("Check again"))
        #expect(NetAppFacts.runBy(strange) == "Not known. A rented server"); #expect(NetAppFacts.runBy(google) == "Google"); #expect(NetAppFacts.port([443]) == "443, secure"); #expect(NetAppFacts.port([80, 443]) == "443, secure, and 1 more"); #expect(NetAppFacts.port([0]) == "Many")
    }
    @Test func whoUsedAPlaceAndWhen() throws {
        let s = Self.month, b = try book(s), apps = NetAppFacts.partners(try s.uses(from: NetSpan.days(30, now: now)[0], to: now, now: now).filter { $0.remote == "203.0.113.66" }) { $0.app }
        #expect(apps.map(\.id) == [D.helper]); #expect(NetAppFacts.when(apps[0], now: now).contains(" to ")); #expect(NetAppFacts.wayOut(apps[0].ways, vpn: true) == "Home Wi-Fi, not the VPN")
        let t = NetAppFacts.placeTiles(apps, b, first: apps[0].first, warn: true, now: now); #expect(t.map(\.value).prefix(3) == ["240 MB", "1 MB", "1 app"]); #expect(t[0].sub == "All last night" && t[3].sub == "Today")
    }

    // MARK: Links

    @Test func appsAndPlacesOpenWhereTheyShould() {
        let r = PulseRouter(), net = NetMonitor(reader: nil, store: nil, settings: Settings(defaults: UserDefaults(suiteName: "net-\(UUID().uuidString)")!), defaults: nil); D.fill(net, "")
        r.go(.activity); let go = NetOpener(net: net, router: r)
        go.app(D.helper); #expect(r.net.app == D.helper && r.inspect == nil && r.cameFrom?.title == "Network activity"); go.place("203.0.113.66"); #expect(r.net.place == "203.0.113.66" && r.cameFrom?.title == "PDF Tools Helper"); r.back(); #expect(r.net.app == D.helper); r.back(); #expect(!r.net.isInside)
        go.map(app: D.chrome); #expect(r.net.tab == .map && r.net.only == D.chrome); go.live(NetMoment(from: now, to: now)); #expect(r.net.tab == .live && r.net.moment != nil)
        #expect(net.odd(app: D.helper)?.kind == .newServer && net.odd(app: D.chrome) == nil); net.fine(["203.0.113.66"]); #expect(net.odd(app: D.helper) == nil)
    }

    @Test("Too much for the time of day is not called usual")
    func busierThanUsual() {
        let c = Calendar.current, now = c.date(bySettingHour: 15, minute: 0, second: 0, of: Date())!, today = c.startOfDay(for: now)
        var b = NetBook(); b.since = now.addingTimeInterval(-40 * 86400); var a = NetApp(key: "/Applications/A.app", name: "A"); a.first = b.since!
        func history(_ mb: UInt64) -> NetAppHistory {
            var h = NetAppHistory(); h.uses = [NetUse(app: a.key, remote: "1.1.1.1", way: D.wifi, bytes: Bytes(rx: 1))]
            for d in 0..<20 { let day = c.date(byAdding: .day, value: -d, to: today)!; h.hours.append(NetHour(at: day.addingTimeInterval(9 * 3600), local: false, bytes: Bytes(rx: (d == 0 ? mb : 100) * 1_000_000))) }
            return h
        }
        #expect(!NetAppFacts.busier(history(120), b, a, now: now)); #expect(NetAppFacts.busier(history(400), b, a, now: now))
        #expect(NetAppFacts.usualByNow(history(400), b, a, now: now).map { $0 > 50_000_000 && $0 <= 100_000_000 } == true)
    }
}
