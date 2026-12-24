@testable import AIModel
import Foundation
import Testing
@testable import MojoPulse

/// What every app did on the network: saving it, adding it up, forgetting it,
/// and deciding what is out of the ordinary.
struct NetStoreTests {
    static let wifi = NetWay(kind: .direct, name: "Home Wi-Fi"), vpn = NetWay(kind: .vpn, name: "Work VPN"), lan = NetWay(kind: .local, name: "Local network")
    let now = Date(timeIntervalSince1970: 1_766_500_000)
    static func store() throws -> NetStore { try NetStore(at: FileManager.default.temporaryDirectory.appendingPathComponent("net-\(UUID().uuidString).sqlite3")) }
    static func way(_ k: TrafficKey) -> NetWay { NetLinks.way(k.link, to: k.remote, ["en0": wifi, "utun5": vpn]) }
    func step(_ ago: TimeInterval) -> Int { Int(now.addingTimeInterval(-ago).timeIntervalSince1970) / 600 }
    func seen(_ all: String...) -> [String: AppSeen] { Dictionary(uniqueKeysWithValues: all.map { ($0, AppSeen(id: AppID(key: $0, name: ($0 as NSString).lastPathComponent), path: $0)) }) }

    @Test func savesAddsUpAndReadsBack() throws {
        let s = try Self.store(), k = TrafficKey(app: "/a", remote: "1.1.1.1"), v = TrafficKey(app: "/a", remote: "8.8.8.8", link: "utun5"), l = TrafficKey(app: "/b", remote: "192.168.1.20", port: 445)
        try s.save([step(0): [k: Bytes(rx: 100, tx: 10), v: Bytes(rx: 5, tx: 5), l: Bytes(rx: 0, tx: 7000)]], apps: seen("/a", "/b"), way: Self.way, now: now)
        try s.save([step(0): [k: Bytes(rx: 50, tx: 5)], step(7200): [k: Bytes(rx: 1, tx: 1)]], apps: seen("/a"), way: Self.way, now: now)
        let day = try s.uses(from: now.addingTimeInterval(-86400), to: now, now: now)
        #expect(day.count == 3); #expect(day.first { $0.remote == "1.1.1.1" }?.bytes == Bytes(rx: 151, tx: 16))
        #expect(day.first { $0.remote == "8.8.8.8" }?.way == Self.vpn); #expect(day.first { $0.app == "/b" }?.way.kind == .local)
        #expect(try s.uses(from: now.addingTimeInterval(-3000), to: now, now: now).first { $0.remote == "1.1.1.1" }?.bytes.rx == 150)
        // Hours hold the same bytes as the ten-minute steps.
        #expect(try s.uses(from: now.addingTimeInterval(-6 * 86400), to: now, now: now).first { $0.remote == "1.1.1.1" }?.bytes == Bytes(rx: 151, tx: 16))
        let c = try s.series(.make(.day, now: now)); #expect(c.filter { $0.app == "/a" }.reduce(0) { $0 + $1.bytes.rx } == 156); #expect(c.contains { $0.at == 143 })
        let b = try s.book(now: now); #expect(b.apps["/a"]?.name == "a"); #expect(b.days["/a"]?.last?.rx == 156 || b.days["/a"]?.suffix(2).reduce(0) { $0 + $1.rx } == 156)
        #expect(b.days["/b"] == nil, "a shared folder at home is not internet use"); #expect(b.used["/a"] == ["1.1.1.1", "8.8.8.8"]); #expect(b.size > 0)
    }

    @Test func aFailedSaveLeavesNothingBehindAndCanBeRepeated() throws {
        var l = TrafficLedger(); let k = TrafficKey(app: "/a", remote: "1.1.1.1"); l.add(k, Bytes(rx: 9, tx: 1), at: now)
        let all = l.takeUnsaved(); #expect(l.unsaved.isEmpty); l.add(k, Bytes(rx: 1, tx: 1), at: now); l.putBack(all)
        #expect(l.unsaved.values.first?[k] == Bytes(rx: 10, tx: 2))
    }

    @Test func namesPlacesAndDecisionsAreKept() throws {
        let s = try Self.store(); try s.save([step(0): [TrafficKey(app: "/a", remote: "203.0.113.66"): Bytes(rx: 1, tx: 240_000_000)]], apps: seen("/a"), way: Self.way, now: now)
        try s.set(NetPlace(name: "Example Host", sure: .company, city: "Frankfurt", country: "Germany", code: "DE", lat: 50.1, lon: 8.7, org: "Example", rented: true, checked: true), ip: "203.0.113.66")
        try s.set(maker: .company("Example LLC"), startedBy: "Terminal", app: "/a"); try s.set(slot: 3, app: "/a"); try s.set(ended: now, app: "/a")
        try s.note(NetEvent(kind: .newServer, app: "/a", place: "Example Host", remote: "203.0.113.66", at: now, minutes: 19, bytes: 5, unknown: true)); try s.note(NetEvent(kind: .newServer, app: "/a", place: "Example Host", remote: "203.0.113.66", at: now, minutes: 19, bytes: 240_000_000, unknown: true))
        var b = try s.book(now: now); #expect(b.place("203.0.113.66").city == "Frankfurt"); #expect(b.place("203.0.113.66").lat == 50.1); #expect(b.apps["/a"]?.maker == .company("Example LLC")); #expect(b.apps["/a"]?.slot == 3); #expect(b.apps["/a"]?.ended == now); #expect(b.apps["/a"]?.startedBy == "Terminal")
        #expect(b.events.count == 1, "one thing is told once a day"); #expect(b.events[0].bytes == 240_000_000); #expect(b.events[0].needsLook)
        try s.set(fine: true, ips: ["203.0.113.66"]); b = try s.book(now: now); #expect(b.place("203.0.113.66").fine); #expect(!b.events[0].needsLook)
        try s.save([step(0): [TrafficKey(app: "/a", remote: "203.0.113.66"): Bytes(rx: 1, tx: 0)]], apps: seen("/a"), way: Self.way, now: now); #expect(try s.book(now: now).apps["/a"]?.ended == nil, "it is back")
    }

    @Test func oldHistoryGoesButTheFirstDayOfAPlaceStays() throws {
        let s = try Self.store(), old = 40 * 86400.0
        try s.save([step(old): [TrafficKey(app: "/a", remote: "1.1.1.1"): Bytes(rx: 5, tx: 5), TrafficKey(app: "/gone", remote: "9.9.9.9"): Bytes(rx: 5, tx: 5)]], apps: seen("/a", "/gone"), way: Self.way, now: now)
        try s.save([step(0): [TrafficKey(app: "/a", remote: "1.0.0.1"): Bytes(rx: 5, tx: 5)]], apps: seen("/a"), way: Self.way, now: now)
        for ip in ["1.1.1.1", "1.0.0.1"] { try s.set(NetPlace(name: "Cloudflare", sure: .cloud), ip: ip) }
        try s.prune(keep: 30, now: now)
        let p = try s.pairs(); #expect(p.map(\.remote) == ["1.0.0.1"]); #expect(now.timeIntervalSince(p[0].first!) > 39 * 86400); let b = try s.book(now: now); #expect(b.apps.keys.sorted() == ["/a"]); #expect(b.places["9.9.9.9"] == nil)
        try s.clear(now: now); let e = try s.book(now: now); #expect(e.apps.isEmpty && e.places.isEmpty && e.events.isEmpty); #expect(e.since == now); #expect(try s.uses(from: .distantPast, to: now, now: now).isEmpty)
    }

    @Test func waysOut() {
        #expect(Self.way(TrafficKey(app: "", remote: "8.8.8.8", link: "utun5")).kind == .vpn); #expect(Self.way(TrafficKey(app: "", remote: "10.0.0.8", link: "utun5")).kind == .vpn, "a work computer behind the VPN")
        #expect(Self.way(TrafficKey(app: "", remote: "192.168.1.1", link: "en0")).kind == .local); #expect(Self.way(TrafficKey(app: "", remote: "fe80::1", link: "utun0")).kind == .local); #expect(Self.way(TrafficKey(app: "", remote: "", link: "en0")) == Self.wifi); #expect(Self.way(TrafficKey(app: "", remote: "8.8.8.8", link: "en7")).name == "Ethernet")
        let l = "* (Disconnected) A VPN (x) \"Other\" [VPN:x]\n* (Connected) B VPN (y) \"Work VPN\" [VPN:y]"; #expect(NetLinks.vpnName(l) == "Work VPN"); #expect(NetLinks.vpnName(l + "\n* (Connected) C VPN (z) \"Two\" [VPN:z]") == nil)
    }

    // MARK: What stands out

    func book(_ days: Double = 30) -> NetBook {
        var b = NetBook(); b.since = now.addingTimeInterval(-days * 86400)
        for (k, first) in [("/helper", 0.2), ("/icloud", 30.0), ("/node", 30.0), ("/Google Chrome.app", 30.0)] { b.apps[k] = NetApp(key: k, name: (k as NSString).lastPathComponent.replacingOccurrences(of: ".app", with: ""), path: k, maker: .unsigned, first: now.addingTimeInterval(-min(first, days) * 86400)) }
        b.places = ["203.0.113.66": NetPlace(name: "203.0.113.66"), "17.0.0.1": NetPlace(name: "Apple", sure: .company), "104.16.0.1": NetPlace(name: "Cloudflare", sure: .cloud), "104.16.0.2": NetPlace(name: "Cloudflare", sure: .cloud)]
        b.days = ["/icloud": Array(repeating: Bytes(rx: 1, tx: 360_000_000), count: 29) + [Bytes(rx: 1, tx: 1_100_000_000)], "/helper": Array(repeating: Bytes(), count: 29) + [Bytes(rx: 1, tx: 240_000_000)]]; return b
    }
    func use(_ app: String, _ ip: String, _ tx: UInt64, first: Double, last: Double = 0) -> NetUse { NetUse(app: app, remote: ip, way: Self.wifi, bytes: Bytes(rx: 1000, tx: tx), first: now.addingTimeInterval(-first * 3600), last: now.addingTimeInterval(-last * 3600)) }

    @Test func aBigSendToAServerNobodyUsedStandsOut() {
        let u = use("/helper", "203.0.113.66", 240_000_000, first: 12, last: 11.7), e = NetRules.find(book(), pairs: [u], day: [u], now: now) { _ in [] }
        #expect(e.map(\.kind) == [.newServer]); #expect(e.first?.needsLook == true); #expect(e.first?.minutes == 18)
        #expect(NetRules.find(book(), pairs: [u, use("/icloud", "203.0.113.66", 1, first: 1)], day: [u], now: now) { _ in [] }.isEmpty, "another app uses it too")
        #expect(NetRules.find(book(), pairs: [u], day: [use("/helper", "203.0.113.66", 4_000_000, first: 12)], now: now) { _ in [] }.isEmpty); #expect(NetRules.find(book(0.5), pairs: [u], day: [u], now: now) { _ in [] }.isEmpty, "on the first day everything is new")
        var b = book(); b.places["203.0.113.66"]?.fine = true; #expect(NetRules.find(b, pairs: [u], day: [u], now: now) { _ in [] }.isEmpty)
    }
    @Test func muchMoreThanUsualStandsOut() {
        let u = use("/icloud", "17.0.0.1", 1_100_000_000, first: 700), cells = (130..<135).map { NetCell(at: $0, app: "/icloud", kind: .direct, bytes: Bytes(rx: 0, tx: 220_000_000)) }
        let e = NetRules.find(book(), pairs: [u], day: [u], now: now) { _ in cells }; #expect(e.map(\.kind) == [.moreThanUsual]); #expect(e.first?.times.rounded() == 3); #expect(e.first?.minutes == 50); #expect(e.first?.needsLook == false)
        #expect(NetRules.find(book(3), pairs: [u], day: [u], now: now) { _ in cells }.isEmpty, "three days is too short to know what is usual")
    }
    @Test func aFirstVisitStandsOutButNotForABrowser() {
        let old = use("/node", "17.0.0.1", 5, first: 700), new = use("/node", "104.16.0.1", 5000, first: 1), web = use("/Google Chrome.app", "104.16.0.1", 5000, first: 1)
        let e = NetRules.find(book(), pairs: [old, new, web], day: [old, new, web], now: now) { _ in [] }; #expect(e.map(\.app) == ["/node"]); #expect(e.first?.kind == .newPlace)
        #expect(NetRules.find(book(), pairs: [old, new, use("/node", "104.16.0.2", 5, first: 600)], day: [new], now: now) { _ in [] }.isEmpty, "a new address of a place it knows is not a new place")
    }

    @Test func colorsStayWithTheirApp() {
        var b = NetBook(); for i in 0..<12 { let k = "/\(i)"; b.apps[k] = NetApp(key: k, name: k); b.days[k] = [Bytes(rx: UInt64(1000 - i), tx: 0)] }
        for (k, s) in NetFacts.slots(b) { b.apps[k]?.slot = s }; #expect((0..<5).map { b.apps["/\($0)"]?.slot } == [0, 1, 2, 3, 4])
        b.days["/7"] = [Bytes(rx: 9999, tx: 0)]; #expect(NetFacts.slots(b).isEmpty, "all five are still busy, so nobody changes color")
        b.days["/2"] = nil; let s = NetFacts.slots(b); #expect(s["/2"] == .some(nil)); #expect(s["/7"] == 2)
    }

    @Test func wording() {
        #expect(NetFacts.rate(1_200_000) == "1.2 MB/s"); #expect(NetFacts.rate(210_000) == "210 KB/s"); #expect(NetFacts.rate(3) == "<1 KB/s"); #expect(NetFacts.rate(0) == "0")
        #expect(NetFacts.maker(NetApp(key: "a", name: "a", maker: .company("Google LLC"))) == "Google, signed"); #expect(NetFacts.maker(NetApp(key: "a", name: "a", maker: .company("OpenJS Foundation"), startedBy: "Terminal")) == "Started by Terminal, signed"); #expect(NetFacts.maker(NetApp(key: "a", name: "a", maker: .unsigned)) == "Maker unknown, not signed")
        #expect(NetFacts.whereIs(NetPlace(name: "x", city: "San Francisco", region: "California", country: "United States", code: "US")) == "San Francisco, US"); #expect(NetFacts.whereIs(NetPlace(name: "x", city: "Dublin", country: "Ireland", code: "IE")) == "Dublin, Ireland"); #expect(NetFacts.whereIs(NetPlace(name: "x")) == "")
        #expect(NetFacts.ago(now.addingTimeInterval(-430 * 86400), now: now) == "14 months ago"); #expect(NetFacts.ago(now.addingTimeInterval(-480), now: now) == "8 min ago")
        for m in [NetApp.Maker.macOS, .apple, .store, .company("A B"), .unnamed, .unsigned, .unknown, .unchecked] { #expect(NetApp.Maker(code: m.code) == m) }
    }
    @Test func appsKeepTheirNameThroughUpdates() {
        #expect(AppID.of(path: "/Applications/Google Chrome.app/Contents/Frameworks/X/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper", process: "h") == AppID(key: "/Applications/Google Chrome.app", name: "Google Chrome"))
        #expect(AppID.of(path: "/opt/homebrew/Cellar/node/22.1.0/bin/node", process: "node").key == AppID.of(path: "/opt/homebrew/Cellar/node/23.0.2/bin/node", process: "node").key); #expect(AppID.of(path: "/usr/libexec/cloudd", process: "cloudd").name == "iCloud Drive")
        #expect(AppID.of(path: "/Users/x/cloudd", process: "cloudd").name == "cloudd", "only macOS's own program is iCloud"); #expect(AppID.of(path: "/private/var/folders/ab/T/AppTranslocation/0F3A2B1C-1234/d/Tool.app/Contents/MacOS/Tool", process: "Tool").key == "/Downloaded/Tool.app")
    }
}
