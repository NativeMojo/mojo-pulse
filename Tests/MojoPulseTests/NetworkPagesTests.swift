import CoreBluetooth
import Foundation
import Testing
@testable import MojoPulse

private func at(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 12, _ mi: Int = 0) -> Date {
    Calendar.current.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
}
private let now = at(2026, 12, 23, 15, 0)
private func geo(_ ip: String, _ d: [String: Any] = [:]) -> GeoInfo { GeoInfo(ip: ip, data: d) }

@Suite struct NetTextTests {
    @Test func dates() {
        #expect(NetText.when(at(2026, 12, 23, 9, 20), now: now).hasPrefix("Today, 9:20"))
        #expect(NetText.when(at(2026, 12, 22), now: now) == "Yesterday")
        #expect(NetText.when(at(2026, 12, 22, 9, 12), now: now, alwaysTime: true).hasPrefix("Yesterday, 9:12"))
        #expect(NetText.when(at(2026, 12, 16), now: now) == "Dec 16")
        #expect(NetText.when(at(2025, 12, 16), now: now) == "Dec 16, 2025")
        #expect(NetText.inSentence(at(2026, 12, 16), now: now) == "on Dec 16")
    }
    @Test func spansAndRates() {
        #expect([10, 59.4, 60, 28 * 60 + 40, 3600, 7320, 86_400, 3 * 86_400].map(NetText.span) == ["10 sec", "59 sec", "1 min", "28 min", "1 hr", "2 hr 2 min", "1 day", "3 days"])
        #expect(NetText.rateText(28 * 1024) == "28 KB/s")
        #expect(NetText.rateText(1010 * 1024) == "1.0 MB/s")
        #expect(NetText.rateText(-5) == "0 KB/s")
        #expect(NetText.list(["A", "B", "C", "D"]) == "A, B and 2 more")
        #expect(NetText.list(["A", "B", "C"]) == "A, B, C")
    }
}

@Suite struct NetSlotsTests {
    private let from = at(2026, 12, 23, 14, 55)
    private func s(_ sec: Double, _ v: Double) -> MetricSample { MetricSample(timestamp: from.addingTimeInterval(sec), value: v) }

    @Test("Near readings join into a line; a long silence stays empty")
    func gaps() {
        let v = NetSlots.make([s(0, 10), s(60, 20), s(240, 30), s(300, 40)], from: from, to: from.addingTimeInterval(300), count: 11, join: 70)
        #expect(v == [10, 15, 20, nil, nil, nil, nil, nil, 30, 35, 40])
    }
    @Test func readingsOutsideTheWindowAreLeftOut() {
        let v = NetSlots.make([s(-120, 99), s(150, 5), s(900, 99)], from: from, to: from.addingTimeInterval(300), count: 3, join: 60)
        #expect(v == [nil, 5, nil])
        #expect(NetSlots.make([], from: from, to: from, count: 5, join: 1).isEmpty)
    }
    @Test func roundTops() {
        #expect(NetSlots.top(35, atLeast: 80) == 80)
        #expect(NetSlots.top(100, atLeast: 80) == 150)
        #expect(NetSlots.top(651, atLeast: 10) == 800)
        #expect(NetSlots.top(0, atLeast: 10) == 10)
    }
    @Test("The outage chart always shows some time before the outage")
    func outageWindow() {
        #expect(NetSlots.window(outage: 100).label == "5 min ago")
        #expect(NetSlots.window(outage: 28 * 60).label == "1 hour ago")
        #expect(NetSlots.window(outage: 9 * 86_400).label == "7 days ago")
    }
    @Test func lossNeverTopsAHundred() {
        let p = NetPlot.make(.loss, [s(0, 100), s(60, 100)], [], from: from, to: from.addingTimeInterval(300), points: 6, join: 60, start: "5 min ago", usual: nil)
        #expect(p.top == 100 && p.topLabel == "100 %" && !p.isEmpty)
        #expect(NetPlot.make(.dns, [s(0, 10)], [], from: from, to: from.addingTimeInterval(300), points: 6, join: 60, start: "", usual: nil).isEmpty)
    }
}

@Suite struct NetworkReadingTests {
    private func reading(_ state: SentinelQualityState, _ ms: Double? = 18, usual: Double? = 21) -> NetworkReading {
        var r = NetworkReading(); r.state = state; r.internetMs = ms; r.usualMs = usual; return r
    }
    @Test func paceAgainstTheUsual() {
        #expect(reading(.normal).answer().text == "18 ms to the internet, a little faster than your usual 21 ms.")
        #expect(reading(.normal, 21.2).answer().text == "21 ms to the internet, the same as usual.")
        #expect(reading(.normal, 40).answer().text == "40 ms to the internet, slower than your usual 21 ms.")
        #expect(reading(.normal, 18, usual: nil).answer().text == "18 ms to the internet.")
    }
    @Test("Only a measured, normal connection is green", arguments: [SentinelQualityState.off, .learning, .paused, .rough, .degraded, .offline])
    func noFalseAllClear(_ state: SentinelQualityState) { #expect(reading(state, nil).answer().tone != .ok) }

    @Test func offlineNamesWhoseProblemItIs() {
        var r = reading(.offline, nil); r.offline = true; r.offlineSince = at(2026, 12, 23, 14, 14); r.signal = -52
        #expect(r.answer(now: now).title.hasPrefix("No internet since 2:14"))
        #expect(r.steps.map(\.mark) == [.yes, .unknown, .no])
        r.router = .answers(6)
        #expect(r.answer(now: now).text.contains("likely your provider"))
        #expect(r.steps.map(\.value) == ["Strong signal", "6 ms", "No answer"])
        r.router = .silent
        #expect(r.answer(now: now).text == "Your router does not answer. Restarting it may help.")
        r.offlineSince = at(2026, 12, 22, 9, 0)
        #expect(r.answer(now: now).title.contains("since yesterday, 9:00"))
        r.hasLink = false
        #expect(r.answer(now: now).title == "Not connected" && r.steps.map(\.mark) == [.no, .unknown, .unknown])
    }
    @Test func unknownsAreSaidPlainly() {
        let r = reading(.learning, nil)
        #expect(r.subtitle == "Safety not checked yet, VPN off")
        #expect(r.stats.prefix(3).allSatisfy { $0.value == "–" })
        #expect(r.details.first { $0.0 == "Public address" }?.1 == "Unknown")
    }
    @Test func wiredHasNoSignal() {
        var r = reading(.normal); r.onWiFi = false
        #expect(!r.details.contains { $0.0 == "Signal" } && r.steps[0].title == "This Mac to Ethernet")
    }
    @Test func dropsCoverSevenDays() {
        let d = NetDrops.make([Outage(start: now.addingTimeInterval(-60), end: nil, offline: true), Outage(start: at(2026, 12, 20), end: at(2026, 12, 20, 12, 10), offline: false), Outage(start: at(2026, 12, 1), end: at(2026, 12, 1, 13), offline: true)], now: now)
        #expect(d.items.count == 2 && d.total == 660)
    }
}

@Suite struct DevicesReadingTests {
    private func device(_ n: Int, name: String? = nil, vendor: String? = nil, first: Date, gateway: Bool = false, new: Bool = false, kind: MACKind = .global) -> LANDevice {
        LANDevice(ip: "10.0.0.\(n)", mac: "02:00:00:00:00:\(n)", kind: kind, vendor: vendor, name: name, model: nil, services: [], isGateway: gateway, firstSeen: first, lastSeen: now, isNew: new, customName: nil)
    }
    @Test func saysWhenADeviceCameWithoutGuessing() {
        let start = at(2026, 1, 5)
        #expect(DevicesReading.seen(device(1, first: start), first: start, now: now) == "Always here")
        #expect(DevicesReading.seen(device(1, first: at(2026, 3, 9)), first: start, now: now) == "Since March")
        #expect(DevicesReading.seen(device(1, first: at(2025, 3, 9)), first: at(2024, 1, 1), now: now) == "Since March 2025")
        #expect(DevicesReading.seen(device(1, first: at(2026, 12, 16)), first: start, now: now) == "Since Dec 16")
        // A network first seen today has no "always" yet.
        #expect(DevicesReading.seen(device(1, first: at(2026, 12, 23, 9)), first: at(2026, 12, 23, 9), now: now) == "Since today")
    }
    @Test("I know this moves a device out of New, on that network only")
    func acknowledging() {
        let d = device(9, first: now, new: true, kind: .randomized)
        var r = DevicesReading(state: .ready, network: "Home", devices: [device(1, first: now, gateway: true), d], networkKey: "Home")
        #expect(r.fresh.map(\.id) == [d.id] && r.subtitle == "2 on Home, 1 new")
        r.known = [r.mark(d)]
        #expect(r.fresh.isEmpty && r.settled.count == 2 && r.subtitle == "2 on Home")
        r.networkKey = "Office"
        #expect(r.fresh.count == 1)
    }
    @Test func aloneMeansOnlyTheRouter() {
        #expect(DevicesReading(state: .ready, devices: [device(1, first: now, gateway: true)]).isAlone)
        #expect(!DevicesReading(state: .looking).isAlone && !DevicesReading(state: .unreadable).isAlone)
    }
    @Test func namesAndMakers() {
        #expect(DevicesReading.name(device(1, first: now, gateway: true)) == "Router")
        #expect(DevicesReading.maker(device(2, first: now, kind: .randomized)) == "Hidden" && DevicesReading.maker(device(2, first: now)) == "Unknown")
        let r = DevicesReading(state: .ready)
        #expect(r.matching([device(1, name: "Printer", first: now), device(2, vendor: "Sony", first: now)], "sony").count == 1)
    }
    @Test func knownDevicesAreKept() {
        let store = UserDefaults(suiteName: "NetworkPagesTests")!
        defer { store.removePersistentDomain(forName: "NetworkPagesTests") }
        #expect(KnownDevices.add("Home|a", store) == ["Home|a"])
        #expect(KnownDevices.add("Home|b", store) == ["Home|a", "Home|b"] && KnownDevices.load(store).count == 2)
    }
}

@Suite struct BluetoothReadingTests {
    private func device(_ name: String?, rssi: Double, seen: TimeInterval = 0, _ change: (inout NearbyBluetoothDevice) -> Void = { _ in }) -> NearbyBluetoothDevice {
        var d = NearbyBluetoothDevice(id: UUID()); d.name = name; d.rssi = rssi; d.firstSeen = now.addingTimeInterval(-240); d.lastSeen = now.addingTimeInterval(-seen); change(&d); return d
    }
    private func make(_ devices: [NearbyBluetoothDevice] = [], access: CBManagerAuthorization = .allowedAlways, denied: Bool = false, off: Bool = false, scanning: Bool = true, starting: Bool = false, connected: Set<String> = []) -> BluetoothReading {
        BluetoothReading.make(access: access, denied: denied, poweredOff: off, scanning: scanning, starting: starting, devices: devices, connected: connected, now: now)
    }
    @Test func accessComesFirst() {
        #expect(make(access: .notDetermined, scanning: false).state == .notAsked)
        #expect(make(access: .denied).state == .denied && make(denied: true).state == .denied && make(off: true).state == .poweredOff)
        #expect(make(scanning: false, starting: true).state == .starting && make(scanning: false).state == .stopped)
    }
    @Test func rowsReadLikeTheDesign() {
        let r = make([device(nil, rssi: -90), device(nil, rssi: -70) { $0.findMyRole = .separatedTracker }, device("AirPods Pro", rssi: -40) { $0.isPairedToThisMac = true }, device("Living Room", rssi: -60) { $0.kind = .tv }], connected: ["airpods pro"])
        #expect(r.items.map(\.name) == ["AirPods Pro", "Living Room", "Unnamed tracker", "Unnamed device"])
        #expect(r.items.map(\.detail) == ["Yours, connected", "TV", "Seen for 4 min", "Seen for 4 min"])
        #expect(r.items.map(\.range.pageWord) == ["Arm's reach", "Same room", "Nearby", "Far"])
        #expect(r.subtitle == "4 devices nearby")
    }
    @Test("What went quiet leaves the list, but a stopped scan keeps its last picture")
    func quietDevices() {
        #expect(make([device("A", rssi: -50, seen: 90), device("B", rssi: -50)]).items.map(\.name) == ["B"])
        let stopped = make([device("A", rssi: -50, seen: 600), device("B", rssi: -50, seen: 610)], scanning: false)
        #expect(stopped.items.count == 2 && stopped.subtitle == "2 devices nearby, not scanning")
    }
}

@Suite struct SpeedReadingTests {
    @Test func speedsInWords() { #expect(SpeedReading.text(nil) == "Not measured" && SpeedReading.text(1240) == "1.24 Gbps" && SpeedReading.text(4.23) == "4.2 Mbps") }
}

@Suite struct LookupPageTests {
    @Test func whatWasTyped() {
        #expect(LookupTarget.parse(" 8.8.8.8 ") == .address("8.8.8.8") && LookupTarget.parse("2001:4860:4860::8888") == .address("2001:4860:4860::8888"))
        #expect(LookupTarget.parse("192.168.1.1") == .local("192.168.1.1") && LookupTarget.parse("127.0.0.1") == .local("127.0.0.1"))
        #expect(LookupTarget.parse("https://GitHub.com/apple") == .domain("github.com") && LookupTarget.parse("me@example.com") == .domain("example.com"))
        for bad in ["", "hello", "8.8.8.999", "10.0.0", "two words.com", "localhost:3000"] { #expect(LookupTarget.parse(bad) == .unclear, "\(bad)") }
    }
    @Test func verdicts() {
        #expect(LookupWords.answer(geo("8.8.8.8", ["asn_org": "Google LLC", "country_name": "United States", "is_datacenter": true]), mine: false) == .init(tone: .ok, icon: "checkmark", title: "Nothing bad is known about this address", text: "Google LLC, United States"))
        #expect(LookupWords.answer(geo("1.1.1.1", ["is_known_abuser": true]), mine: false).tone == .serious)
        #expect(LookupWords.answer(geo("1.1.1.1", ["is_vpn": true]), mine: false).tone == .watch && LookupWords.answer(geo("1.1.1.1", ["threat_level": "medium"]), mine: false).tone == .watch)
    }
    @Test("A shared home address on some list is not painted red")
    func ownAddress() {
        let g = geo("203.0.113.40", ["threat_level": "high"])
        #expect(LookupWords.answer(g, mine: true).tone == .neutral && LookupWords.answer(g, mine: false).tone == .serious)
        #expect(LookupWords.answer(geo("203.0.113.40", ["is_threat": true]), mine: true).tone == .serious)
    }
    @Test func rowsSayUnknown() {
        #expect(LookupWords.whereRows(geo("1.1.1.1")).allSatisfy { $0.value == "Unknown" })
        #expect(LookupWords.networkRows(geo("1.1.1.1", ["asn": "15169", "is_vpn": true, "is_tor": true])).map(\.value) == ["Unknown", "AS15169", "VPN, Tor"])
    }
    @Test func failuresNeverReadAsAResult() {
        let f = LookupWords.failure(.network, query: "example.com", online: true, lastWorked: at(2026, 12, 22, 9, 40), now: now)
        #expect(f.title == "The lookup service is not answering" && f.text.hasPrefix("This is not a result for example.com. Your internet is working. Last worked yesterday at 9:40"))
        #expect(LookupWords.failure(.network, query: "x.com", online: false, lastWorked: nil, now: now).title == "This Mac has no internet")
        #expect(LookupWords.failure(.server(500), query: "x.com", online: nil, lastWorked: nil, now: now).text == "This is not a result for x.com.")
    }
    @Test func recentsKeepTheNewestOfEach() {
        let old = (0..<12).map { RecentLookup(query: "\($0).com", about: "", mark: .none, at: now) }
        let list = RecentLookup.add(RecentLookup(query: "3.com", about: "new", mark: .fine, at: now), to: old)
        #expect(list.count == 10 && list[0].about == "new" && list.filter { $0.query == "3.com" }.count == 1)
    }
    @Test("A website report makes no safety claim")
    func domains() {
        let r = LookupWords.recent(DomainReport(domain: "github.com", data: ["whois": ["org": "GitHub, Inc."]]), at: now)
        #expect(r.about == "GitHub, Inc." && r.mark == .none)
    }
    @Test("The last-worked hook fires on an answer and not on a failure")
    func lastWorkedHook() async {
        final class Box: @unchecked Sendable { let lock = NSLock(); var n = 0; func hit() { lock.withLock { n += 1 } } }
        func client(_ status: Int, _ box: Box) -> GeoIPClient {
            GeoIPClient(send: { (Data(#"{"data":{"city":"X"}}"#.utf8), HTTPURLResponse(url: $0.url!, statusCode: status, httpVersion: nil, headerFields: nil)!) }, apiKey: { "test-key" }, log: ServiceLog(name: "test") { _ in }, onAnswer: { box.hit() })
        }
        let good = Box(), bad = Box()
        _ = await client(200, good).result(for: "8.8.8.8"); _ = await client(500, bad).result(for: "8.8.8.8")
        #expect(good.n == 1 && bad.n == 0)
    }
}
