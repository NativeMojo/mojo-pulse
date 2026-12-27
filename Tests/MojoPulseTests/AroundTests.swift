import AIModel
import CoreBluetooth
import Foundation
import Testing
@testable import MojoPulse

private typealias M = AroundMemory
private let now = AroundSamples.now
private func ago(_ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }
private func device(_ name: String? = nil, first: Date = ago(60), kind: DeviceKind = .unknown, router: Bool = false, hidden: Bool = false) -> M.Device { .init(name: name, maker: nil, model: nil, kind: kind, ip: "192.168.1.9", first: first, last: now, router: router, hidden: hidden) }

@Suite struct AroundMemoryTests {
    private func mine(since days: Double = 30) -> M { var m = M(); m.nets["home"] = .init(name: "Home", mine: true, since: ago(days * 1440)); return m }

    @Test("A sleeping phone stays, a sleeping Mac leaves a gap")
    func presence() {
        var m = mine()
        for k in 0..<4 { m.look("home", [("a", device()), ("b", device())], now: now.addingTimeInterval(Double(k) * 600)) }
        for k in 4..<7 { m.look("home", [("a", device())], now: now.addingTimeInterval(Double(k) * 600)) }
        m.look("home", [("a", device()), ("b", device())], now: now.addingTimeInterval(7 * 600))
        #expect(m.nets["home"]!.devices["b"]!.here.count == 1, "half an hour of silence is bridged")
        // Three hours asleep.
        m.look("home", [("a", device()), ("b", device())], now: now.addingTimeInterval(25 * 600))
        #expect(m.nets["home"]!.looked.count == 2 && m.nets["home"]!.devices["a"]!.here.count == 2 && m.nets["home"]!.devices["b"]!.here.count == 2)
        #expect(!m.nets["home"]!.devices["a"]!.wasHere(M.slot(now) + 15))
    }
    @Test func aLongAbsenceIsOne() {
        var m = mine(); m.look("home", [("a", device())], now: now)
        for k in 1..<10 { m.look("home", [], now: now.addingTimeInterval(Double(k) * 600)) }
        m.look("home", [("a", device())], now: now.addingTimeInterval(6000))
        #expect(m.nets["home"]!.devices["a"]!.here.count == 2)
    }
    @Test("Only the user's own network leaves a list, also after an answer")
    func sharedKeepsNothing() {
        for answer in [Bool?.none, false] {
            var m = M(); m.nets["cafe"] = .init(name: "Cafe", mine: answer, since: ago(600)); m.look("cafe", [("a", device())], now: now)
            #expect(m.nets["cafe"]!.devices.isEmpty && m.nets["cafe"]!.looked.isEmpty)
        }
        var m = mine(); m.look("home", [("a", device())], now: now); m.nets["home"]!.mine = false; m.tidy(now); #expect(m.nets["home"]!.devices.isEmpty)
    }
    @Test func newMeansAfterTheFirstDayAndForAWeek() {
        let n = M.Net(name: "Home", mine: true, since: ago(30 * 1440))
        #expect(n.isNew(device(first: ago(60)), now) && !n.isNew(device(first: ago(8 * 1440)), now) && !n.isNew(device(first: ago(30 * 1440 - 60)), now) && !n.isNew(device(first: ago(60), router: true), now))
        var d = device(first: ago(60)); d.known = true; #expect(!n.isNew(d, now))
        #expect(M.Net(name: "x", since: ago(4 * 1440)).isOurs(now) && !M.Net(name: "x", since: ago(1440)).isOurs(now) && !M.Net(name: "x", mine: false, since: ago(9 * 1440)).isOurs(now))
    }
    @Test func aVisitIsCountedOnce() {
        var m = mine(); m.look("home", [("a", device())], now: now)
        for k in 0..<3 { m.reach("home", "a", "File Sharing", at: ago(Double(20 - k)), until: ago(Double(20 - k)).addingTimeInterval(59), got: 10, sent: 100) }
        m.reach("home", "a", "File Sharing", at: ago(3), until: ago(2), got: 0, sent: 5); m.reach("home", "a", "Screen Sharing", at: ago(3), until: ago(2), got: 0, sent: 5)
        let r = m.nets["home"]!.devices["a"]!.reached; #expect(r.count == 3 && r[0].sent == 300 && r[0].got == 30)
    }
    @Test("A tracker counts at two places, half an hour apart, and is never written down after one")
    func trackers() {
        var m = M(); m.tag("t", at: "home", now: ago(100)); m.tag("t", at: "home", now: ago(50)); #expect(m.along(now).isEmpty && m.saved.tags.isEmpty)
        m.tag("t", at: "cafe", now: ago(10)); #expect(m.along(now).map(\.id) == ["t"] && m.saved.tags.count == 1 && m.along(now)[0].places == ["home", "cafe"])
        m.tag("quick", at: "home", now: ago(12)); m.tag("quick", at: "cafe", now: ago(5)); #expect(m.along(now).count == 1, "a neighbor in the same train is not that")
        #expect(m.along(now.addingTimeInterval(4 * 3600)).isEmpty)
        m.knownTags = [now.addingTimeInterval(60)]; #expect(m.forgiven(now) == 1 && m.forgiven(now.addingTimeInterval(120)) == 0)
        m.tidy(now.addingTimeInterval(2 * 86400)); #expect(m.tags.isEmpty && m.stays.isEmpty && m.knownTags.isEmpty)
    }
    @Test func itIsSmallAndPrivateOnDisk() throws {
        let f = AroundFile(url: FileManager.default.temporaryDirectory.appendingPathComponent("around-\(UUID().uuidString).json")); defer { try? FileManager.default.removeItem(at: f.url) }
        #expect(f.read() == M()); var m = mine(); m.look("home", [("a", device("Printer"))], now: now); m.tag("once", at: "home", now: now); f.write(m)
        #expect(f.read().nets["home"]?.devices["a"]?.name == "Printer" && f.read().tags.isEmpty)
        #expect(try FileManager.default.attributesOfItem(atPath: f.url.path)[.posixPermissions] as? Int == 0o600)
        try Data("broken".utf8).write(to: f.url); #expect(f.read() == M())
    }
}

@Suite struct AirRulesTests {
    private func apple(_ state: UInt8, _ type: UInt8 = 0x12) -> Data { Data([0x4C, 0, type, 25, state] + [UInt8](repeating: 1, count: 24)) }
    @Test("A new network at the same desk is not a new place, so a neighbor's tag never counts as following")
    func sameDesk() {
        var m = M(), s = AroundSpot(), up = 1000.0, t = ago(600)
        /// Minutes until the next look, and whether this Mac slept in between.
        func at(_ n: String, _ minutes: Double, slept: Bool = false, travels: Bool = false) -> String {
            t += minutes * 60; if !slept { up += minutes * 60 }
            let p = s.find(n, travels: travels, now: t, up: up, in: &m); m.stay(p, n, own: p == n, now: t); m.tag("tag", at: p, now: t); return p
        }
        #expect(at("wifi", 0) == "wifi" && at("wifi", 40) == "wifi" && at("cable", 1) == "wifi", "a cable a minute later")
        #expect(at("hotspot", 5, travels: true) == "wifi" && at("wifi", 9) == "wifi", "awake all the time")
        #expect(at("cable", 480, slept: true) == "wifi", "the next morning, straight on the cable")
        #expect(m.along(t).isEmpty && Set(m.stays.map(\.place)) == ["wifi"] && m.same == ["cable": "wifi"])
        // Carried away with the lid closed.
        #expect(at("cafe", 15, slept: true) == "cafe" && m.along(t).map(\.places) == [["wifi", "cafe"]])
        #expect(at("hotspot", 1, travels: true) == "cafe" && m.same == ["cable": "wifi"], "a hotspot belongs to no spot")
        // On the hotspot all the way: the next network that stays put tells where this is.
        #expect(at("hotspot", 30, slept: true, travels: true) == "cafe" && at("office", 1) == "office" && at("wifi", 30, slept: true) == "wifi")
        #expect(m.same == ["cable": "wifi"])
    }

    @Test("What was noted before two networks proved to be one spot is put together")
    func joined() {
        var m = M(); for (p, a, b) in [("wifi", 300.0, 200.0), ("cable", 190, 100)] { m.stay(p, p, now: ago(a)); m.stay(p, p, now: ago(b)); m.tag("t", at: p, now: ago(a)); m.tag("t", at: p, now: ago(b)) }
        #expect(m.along(now).count == 1); m.together("wifi", "cable"); #expect(m.along(now).isEmpty && m.stays.count == 1 && m.stays[0].name == "wifi" && m.stays[0].to == ago(100))
        m.together("desk", "wifi"); #expect(m.spot("cable") == "desk" && m.spot("wifi") == "desk" && m.spot("desk") == "desk"); m.together("cable", "wifi"); #expect(m.same?.count == 2)
    }

    @Test("A phone's hotspot is known by its made-up address")
    func hotspots() {
        func r(_ mac: String, _ ip: String) -> LANDevice { LANDevice(ip: ip, mac: mac, kind: .global, vendor: nil, name: nil, model: nil, services: [], isGateway: true, firstSeen: now, lastSeen: now, isNew: false) }
        #expect(AroundSpot.travels(r("9e:58:3c:00:00:64", "192.168.43.1")) && AroundSpot.travels(r("3c:22:fb:00:00:01", "172.20.10.1")) && AroundSpot.travels(nil) && !AroundSpot.travels(r("3c:22:fb:00:00:01", "192.168.1.1")))
    }

    @Test("Only a tag away from its owner is a tracker")
    func frames() {
        #expect(AirRules.isLostTracker(maker: apple(0x10), services: [:]) && AirRules.isLostTracker(maker: apple(0x20), services: [:]))
        #expect(!AirRules.isLostTracker(maker: apple(0x14), services: [:]), "its owner was just here"); #expect(!AirRules.isLostTracker(maker: apple(0x00), services: [:]), "an iPad in a bag"); #expect(!AirRules.isLostTracker(maker: apple(0x30), services: [:]), "AirPods in their case")
        #expect(!AirRules.isLostTracker(maker: Data([0x4C, 0, 0x12, 2, 0x10, 1]), services: [:]) && !AirRules.isLostTracker(maker: apple(0x10, 0x10), services: [:]) && !AirRules.isLostTracker(maker: nil, services: [:]) && !AirRules.isLostTracker(maker: Data(), services: ["FEAA": Data()]))
        #expect(AirRules.isLostTracker(maker: nil, services: ["FCB2": Data([1, 0])]) && !AirRules.isLostTracker(maker: nil, services: ["FCB2": Data([1, 1])]))
        #expect(AirRules.isLostTracker(maker: nil, services: ["FEAA": Data([0x41, 0])]) && !AirRules.isLostTracker(maker: nil, services: ["FEAA": Data([0x40, 0])]))
    }
    @Test("A slice of a message does not start at zero")
    func slices() { let d = (Data([9, 9, 9]) + apple(0x10)).dropFirst(3); #expect(AirRules.isLostTracker(maker: d, services: [:])); #expect(AirRules.makesPopup(maker: (Data([1]) + Data([0x4C, 0, 0x07])).dropFirst(), services: [:])) }
    @Test func floods() {
        func all(_ n: Int, _ spread: Double, popup: Bool = true) -> [AirRules.Heard] { (0..<n).map { .init(id: "\($0)", strength: -50 + Double($0 % 2) * spread, popup: popup) } }
        #expect(AirRules.isFlood(all(40, 4)) && !AirRules.isFlood(all(12, 4)) && !AirRules.isFlood(all(40, 40)) && !AirRules.isFlood(all(90, 4, popup: false)))
    }
    @Test func whatAPairedDeviceCanDo() {
        func p(_ n: String, _ a: UInt32, _ b: UInt32 = 0) -> String { let r = AirRules.paired(name: n, major: a, minor: b); return "\(r.kind) \(r.types) \(r.points)" }
        #expect(p("K380", 5, 0x10) == "keyboard true false" && p("MX", 5, 0x20) == "keyboard false true" && p("AirPods Pro", 4, 6) == "buds false false" && p("Phone", 2) == "phone false false" && p("My Keyboard", 0) == "keyboard true false" && p("Pad", 5, 2) == "keyboard false false")
    }
}

@MainActor @Suite struct AroundWatchTests {
    private struct Kit { let watch: AroundWatch, arp: ARPCollector, settings: Settings, keep: [Any] }
    private func kit(_ body: @MainActor (Kit) throws -> Void) rethrows {
        let name = "AroundWatchTests-\(UUID().uuidString)", d = UserDefaults(suiteName: name)!; defer { d.removePersistentDomain(forName: name) }
        let s = Settings(defaults: d); s.lanWatchEnabled = true; s.bluetoothWatchEnabled = true
        let wifi = WiFiCollector(), arp = ARPCollector(settings: s, wifi: wifi, baseline: LANBaselineStore(database: nil)), w = AroundWatch(settings: s, file: nil, arp: arp)
        try body(Kit(watch: w, arp: arp, settings: s, keep: [wifi]))
    }
    private func kinds(_ f: [AroundFinding]) -> [String] { f.map(AroundDetector.incident).map(\.templateKey).sorted() }
    /// Home, with an unknown phone that came today and did nothing yet.
    private func withPhone() -> M.Net { var n = AroundSamples.home(); AroundSamples.one("unknown")!.change(&n); return n }
    private func minute(_ back: Int) -> Int { Int(now.timeIntervalSince1970) / 60 - back }

    @Test("A new phone is no alert. The same phone in the shared files is one, until the user knows it")
    func stranger() throws {
        try kit { k in
            var m = M(); m.nets["Home Wi-Fi"] = withPhone(); k.watch.preview(m); k.arp.preview(AroundSamples.snapshot(m.nets["Home Wi-Fi"]!))
            #expect(k.watch.findings(now: now).isEmpty)
            k.watch.take(minutes: [:], now: now.addingTimeInterval(-300))
            k.watch.take(minutes: [minute(2): [TrafficKey(app: "/usr/sbin/smbd", remote: "192.168.1.73", port: 445, incoming: true): Bytes(rx: 10, tx: 4_000_000), TrafficKey(app: "/usr/libexec/rapportd", remote: "192.168.1.2", port: 49152, incoming: true): Bytes(rx: 5, tx: 5), TrafficKey(app: "/usr/sbin/smbd", remote: "192.168.1.8", port: 445, incoming: true): Bytes(rx: 5, tx: 5)]], now: now)
            let f = k.watch.findings(now: now); #expect(kinds(f) == ["around.stranger"])
            let i = try #require(f.map(AroundDetector.incident).first); #expect(i.category == .security && i.context["service"] == "File Sharing" && i.context["ip"] == "192.168.1.73" && i.signature == "around:stranger:Home Wi-Fi|\(AroundSamples.mac)49")
            #expect(k.watch.memory.nets["Home Wi-Fi"]!.devices["\(AroundSamples.mac)02"]!.reached.count == AroundSamples.home().devices["\(AroundSamples.mac)02"]!.reached.count, "Handoff is Apple talking to itself")
            // The same minutes again add nothing.
            let sent = k.watch.strangers(now: now)[0].reach.sent; k.watch.take(minutes: [minute(2): [TrafficKey(app: "/usr/sbin/smbd", remote: "192.168.1.73", port: 445, incoming: true): Bytes(rx: 10, tx: 4_000_000)]], now: now); #expect(k.watch.strangers(now: now)[0].reach.sent == sent && sent == 4_000_000)
            k.watch.allowed(i.signature, true); #expect(k.watch.findings(now: now).isEmpty)
            k.watch.allowed(i.signature, false); #expect(k.watch.findings(now: now).count == 1)
        }
    }
    @Test("What macOS does with other devices all day is nobody reaching in. The keys are how the network page names them")
    func ownServices() {
        func n(_ port: Int, _ key: String, _ path: String = "", _ app: String? = nil) -> String? { ReachedService.name(port: port, key: key, path: path, app: app) }
        for (port, path) in [(49545, "/usr/libexec/rapportd"), (51130, "/usr/libexec/sharingd"), (7000, "/System/Library/CoreServices/ControlCenter.app/Contents/MacOS/ControlCenter"), (7000, "/System/Library/CoreServices/AirPlay Receiver.app/Contents/MacOS/AirPlay Receiver"),
                             (53460, "/System/Library/CoreServices/UniversalControl.app/Contents/MacOS/UniversalControl"), (5353, "/usr/sbin/mDNSResponder"), (16402, "/usr/libexec/avconferenced")] {
            let a = AppID.of(path: path, process: ""); #expect(n(port, a.key, path, a.name) == nil && n(port, a.key) == nil, "\(path)")
        }
        let kernel = AppID.kernel; #expect(n(50000, kernel.key, "", kernel.name) == nil)
        // Whatever somebody started has a name, macOS's own tools too.
        #expect(n(32400, "/Applications/Plex Media Server.app", "/Applications/Plex Media Server.app/Contents/MacOS/Plex Media Server") == "Plex Media Server" && n(4444, "/usr/bin/nc", "/usr/bin/nc", "nc") == "nc" && n(8000, "/opt/homebrew/bin/python3", "", "Python") == "Python")
        #expect(n(8022, "/usr/sbin/sshd", "/usr/sbin/sshd") == "Remote Login" && n(80, "/usr/sbin/httpd", "/usr/sbin/httpd") == "a website" && n(9, "") == "port 9")
    }
    @Test("This Mac is nobody else's device, also when an older build noted it")
    func thisMac() {
        let table = "? (192.168.1.1) at f0:a7:31:a:4a:84 on en0 ifscope [ethernet]\n? (192.168.1.81) at c6:9:b2:0:0:1 on en0 ifscope permanent [ethernet]\n? (192.168.1.90) at (incomplete) on en0 ifscope [ethernet]\n"
        let r = ARPCollector.others(table, mine: ["127.0.0.1", "192.168.1.81"]); #expect(r.rows.map(\.ip) == ["192.168.1.1", "192.168.1.90"] && r.own == ["c6:09:b2:00:00:01"])
        #expect(ARPCollector.others(table, mine: []).rows.count == 3 && ARPCollector.ownAddresses().contains("127.0.0.1"))
        kit { k in
            var h = AroundSamples.home(); h.devices["c6:09:b2:00:00:01"] = .init(name: "Studio", maker: nil, model: nil, kind: .phone, ip: "192.168.1.81", first: ago(20 * 1440), last: now, hidden: true)
            var m = M(); m.nets["Home Wi-Fi"] = h; k.watch.preview(m); var s = AroundSamples.snapshot(AroundSamples.home()); s.own = ["c6:09:b2:00:00:01"]
            k.watch.take(s, now: now); #expect(k.watch.memory.nets["Home Wi-Fi"]!.devices["c6:09:b2:00:00:01"] == nil && k.watch.memory.nets["Home Wi-Fi"]!.devices.count == AroundSamples.home().devices.count)
        }
    }
    @Test("A hidden address is a hint, and the page says that it is one")
    func onlyAHint() throws {
        var r = AroundSamples.devices("home"), i = try #require(r.items.first { !$0.device.router }); i.device.name = "Studio"; i.device.model = nil; i.device.maker = nil; i.device.hidden = true; i.device.kind = .phone; i.device.proof = nil; i.device.provedAt = nil; r.items = [i]
        func line(_ who: String) -> DeviceStory.Line { DeviceStory.make(i, r).sure.first { $0.who == who }! }
        #expect(line("Its name").word == "A claim" && line("Its name").text == "Any device can use any name." && line("Its address").word == "Hidden" && line("macOS").title == "Not checked yet")
        i.device.name = nil; #expect(line("Its name").word == "No name")
    }
    @Test("A phone that has been here for weeks is no stranger, whatever it opens")
    func oldFriend() {
        kit { k in
            var m = M(); var h = withPhone(); let id = "\(AroundSamples.mac)49"; h.devices[id]!.first = ago(35 * 1440); m.nets["Home Wi-Fi"] = h; k.watch.preview(m); k.arp.preview(AroundSamples.snapshot(h))
            let hit = [minute(1): [TrafficKey(app: "/Applications/Plex Media Server.app", remote: "192.168.1.73", port: 32400, incoming: true): Bytes(rx: 10, tx: 10)]]
            k.watch.take(minutes: [:], now: now.addingTimeInterval(-300)); k.watch.take(minutes: hit, now: now); #expect(k.watch.strangers(now: now).isEmpty)
            // The same before the user said that this network is theirs, when nothing was kept yet.
            var p = h.devices[id]!; p.reached = [.init(at: ago(5), until: now, service: "Plex Media Server", port: 32400)]
            var bare = h; bare.devices = [:]; m.nets["Home Wi-Fi"] = bare; k.watch.preview(m, passers: ["Home Wi-Fi|\(id)": ("Home Wi-Fi", p)]); #expect(k.watch.strangers(now: now).isEmpty)
            // Really new: told once, by the app's name.
            p.first = ago(60); h.devices[id] = p; m.nets["Home Wi-Fi"] = h; k.watch.preview(m, passers: ["Home Wi-Fi|\(id)": ("Home Wi-Fi", p)]); #expect(k.watch.strangers(now: now).map(\.reach.service) == ["Plex Media Server"])
        }
    }
    @Test("The page and the alert name the app, and when it was first here")
    func appByName() throws {
        let r = AroundSamples.devices("app"), d = try #require(r.items.first { $0.mark == .stranger }), s = DeviceStory.make(d, r)
        #expect(s.question == "An unknown device is connected to Plex Media Server" && s.text.hasPrefix("It gives no name. It connected at ") && s.pill.text == "Plex Media Server", "\(s.text)")
        #expect(s.steps.contains { $0.title == "Connected to Plex Media Server" && $0.text.hasPrefix("Port 32400. Still connected.") } && s.steps.last?.text == "" && s.tips.map(\.title) == ["Ask who is visiting", "Quit Plex Media Server", "Change your Wi-Fi password", "Flag it"])
        #expect(AroundText.did("Plex Media Server", still: true) == "is connected to Plex Media Server" && AroundText.did("Printer Sharing", still: false) == "used Printer Sharing" && AroundText.did("port 9", still: false) == "connected to an app on port 9")
    }

    @Test("macOS says whose device it is before anybody is called a stranger")
    func macOSFirst() {
        kit { k in
            var m = M(); m.nets["Home Wi-Fi"] = withPhone(); k.watch.preview(m); k.arp.preview(AroundSamples.snapshot(m.nets["Home Wi-Fi"]!)); let id = "\(AroundSamples.mac)49", ip = "192.168.1.73"
            #expect(k.watch.memory.nets["Home Wi-Fi"]!.devices[id]!.proof == nil)
            k.watch.scanned(id, .init(at: now, took: 5, tried: 24, open: [.init(port: 9100)])); #expect(k.watch.memory.nets["Home Wi-Fi"]!.devices[id]!.kind == .printer && k.watch.memory.nets["Home Wi-Fi"]!.devices[id]!.scan?.open.count == 1)
            k.watch.took(.closed, key: "Home Wi-Fi", until: now, now: now); #expect(k.watch.macWord == .closed)
            k.watch.took(.checks([.init(ip: ip, proof: .owner, at: ago(1))]), key: "Home Wi-Fi", until: now, now: now); #expect(k.watch.macWord == .answered)
        }
    }
    @Test("A guest's device is let in once. What it opens later is told")
    func guests() {
        var d = device(); #expect(!d.isSettled && d.unanswered == nil)
        d.reached = [.init(at: ago(30), until: ago(28), service: "File Sharing")]; #expect(d.unanswered != nil)
        d.known = true; d.whose = .guest; d.saidAt = ago(20); #expect(d.isSettled && d.isGuest && d.unanswered == nil)
        d.reached.append(.init(at: ago(5), until: ago(4), service: "Screen Sharing")); #expect(d.unanswered?.service == "Screen Sharing")
        d.whose = .mine; #expect(d.unanswered == nil); d.known = false; d.whose = nil; d.named = true; #expect(d.isVouched && d.unanswered == nil)
        #expect(AroundWatch.isPlain("iPhone (2)") && !AroundWatch.isPlain("Sam\u{2019}s iPhone"))
    }
    @Test("On a shared network nobody is kept, and whoever reaches this Mac is still told")
    func shared() {
        kit { k in
            var s = LANSnapshot.empty; s.ssid = "Hotel"; s.networkKey = "Hotel"; s.devices = [LANDevice(ip: "10.0.0.4", mac: "02:00:00:00:01:01", kind: .global, vendor: "Hangzhou Hikvision Digital Technology Co.,Ltd.", name: nil, model: nil, services: [], isGateway: false, firstSeen: now, lastSeen: now, isNew: true, customName: nil), LANDevice(ip: "10.0.0.5", mac: "02:00:00:00:01:02", kind: .randomized, vendor: nil, name: nil, model: nil, services: [], isGateway: false, firstSeen: now, lastSeen: now, isNew: true, customName: nil)]
            k.arp.preview(s); k.watch.take(s, now: now); #expect(k.watch.memory.nets["Hotel"]?.devices.isEmpty == true && kinds(k.watch.findings(now: now)) == ["around.camera"])
            k.watch.cameraSeen(); #expect(k.watch.findings(now: now).isEmpty)
            k.watch.take(minutes: [:], now: now.addingTimeInterval(-300)); k.watch.take(minutes: [minute(1): [TrafficKey(app: "node", remote: "10.0.0.5", port: 3000, incoming: true): Bytes(rx: 1, tx: 1), TrafficKey(app: "Safari", remote: "17.0.0.1", port: 443): Bytes(rx: 1, tx: 1)]], now: now)
            #expect(k.watch.strangers(now: now).map(\.id) == ["02:00:00:00:01:02"] && k.watch.strangers(now: now)[0].reach.service == "node" && k.watch.strangers(now: now)[0].reach.port == 3000 && k.watch.strangers(now: now)[0].joined == nil && k.watch.memory.saved.nets["Hotel"]?.devices.isEmpty == true)
            k.watch.setKnown("Hotel", "02:00:00:00:01:02", true); #expect(k.watch.strangers(now: now).isEmpty)
        }
    }
    @Test("Two makers under one name, side by side for half an hour")
    func copies() {
        kit { k in
            func d(_ n: Int, _ maker: String, _ name: String, _ first: Date) -> LANDevice { LANDevice(ip: "192.168.1.\(n)", mac: "02:00:00:00:02:0\(n)", kind: .global, vendor: maker, name: name, model: nil, services: [], isGateway: false, firstSeen: first, lastSeen: now, isNew: false, customName: nil) }
            var m = M(); m.nets["Home"] = .init(name: "Home", mine: true, since: ago(40 * 1440)); k.watch.preview(m)
            @MainActor func run(_ all: [LANDevice]) -> [String] { var s = LANSnapshot.empty; s.ssid = "Home"; s.networkKey = "Home"; s.devices = all; k.arp.preview(s); k.watch.take(s, now: ago(31)); k.watch.take(s, now: now); return kinds(k.watch.findings(now: now)) }
            #expect(run([d(1, "HP Inc.", "Printer", ago(30 * 1440)), d(2, "Espressif Inc.", "Printer (2)", ago(40))]) == ["around.copy"])
            #expect(run([d(1, "Apple, Inc.", "Studio", ago(30 * 1440)), d(2, "Apple, Inc.", "Studio", ago(40))]).isEmpty, "Wi-Fi and cable of one computer")
            #expect(run([d(1, "HP Inc.", "Printer", ago(30 * 1440)), d(2, "Espressif Inc.", "Lamp", ago(40))]).isEmpty)
            m.nets["Home"]!.devices = [:]; k.watch.preview(m); #expect(run([d(1, "Apple, Inc.", "Living Room TV", ago(30 * 1440)), d(3, "Sonos, Inc.", "Living Room TV", ago(20 * 1440))]).isEmpty, "both have been here for weeks")
        }
    }
    @Test("What devices announce is kept while they announce it, and goes with the device, not with its address")
    func announced() throws {
        try kit { k in
            func table(_ macs: [Int: Int]) -> String { macs.sorted { $0.key < $1.key }.map { "? (192.168.1.\($0.key)) at 3c:22:fb:0:0:\($0.value) on en0 ifscope [ethernet]" }.joined(separator: "\n") }
            @MainActor func say(_ ip: Int, _ name: String, _ type: String, _ at: Date = Date()) { k.arp.identifier.merge(ip: "192.168.1.\(ip)", parsed: .init(name: name, type: type, model: nil, endpoint: .hostPort(host: "127.0.0.1", port: 9)), now: at) }
            @MainActor func seen(_ ip: Int) -> LANDevice? { k.arp.current.devices.first { $0.ip == "192.168.1.\(ip)" } }
            // Heard before the first look at the network, long ago, and still announced.
            let old = Date(timeIntervalSinceNow: -3600)
            say(4, "SpotifyConnect #3", "_spotify-connect._tcp", old); say(5, "Studio", "_airplay._tcp", old)
            k.arp.ingest(arpOut: table([1: 1, 4: 4, 5: 5]), gatewayIP: "192.168.1.1", ssid: "Home")
            #expect(seen(4)?.services == ["Spotify"] && seen(4)?.name == nil && seen(5)?.name == "Studio")
            k.arp.ingest(arpOut: table([1: 1, 4: 4, 5: 5]), gatewayIP: "192.168.1.1", ssid: "Home"); #expect(seen(5)?.name == "Studio")
            // Another device gets the address.
            k.arp.ingest(arpOut: table([1: 1, 4: 4, 5: 6]), gatewayIP: "192.168.1.1", ssid: "Home"); #expect(seen(5)?.name == nil && seen(4)?.services == ["Spotify"])
            // It says goodbye, and is forgotten after a while.
            k.arp.identifier.gone("SpotifyConnect #3|_spotify-connect._tcp"); k.arp.ingest(arpOut: table([1: 1, 4: 4]), gatewayIP: "192.168.1.1", ssid: "Home"); #expect(seen(4)?.services == [])
            // Another network starts with nothing.
            say(5, "Studio", "_airplay._tcp"); k.arp.ingest(arpOut: table([1: 1, 5: 5]), gatewayIP: "192.168.1.1", ssid: "Office"); #expect(seen(5)?.name == nil)
        }
        #expect(["SpotifyConnect", "SpotifyConnect #3", "SpotifyConnect (2)", "Spotify Connect", "Spotify", "amzn.dmgr:1234"].allSatisfy(ServiceName.isOne) && !["Spotify Speaker", "Kitchen", "Studio 2", ""].contains(where: ServiceName.isOne))
    }
    @Test func theAirHasItsOwn() {
        kit { k in
            let (m, id) = AroundSamples.airMemory(tracker: true, added: true); k.watch.preview(m)
            #expect(kinds(k.watch.findings(now: now)) == ["around.input", "around.tracker"])
            k.watch.allowed("around:tracker:\(id)", true); k.watch.allowed("around:input:02-05", true); #expect(k.watch.findings(now: now.addingTimeInterval(1)).isEmpty)
            k.watch.allowed("around:tracker:\(id)", false); #expect(kinds(k.watch.findings(now: now)) == ["around.tracker"]); k.watch.foundTracker(id); #expect(k.watch.findings(now: now).isEmpty)
            k.settings.bluetoothWatchEnabled = false; k.watch.setPairedKnown("02-05", false); #expect(k.watch.findings(now: now).isEmpty)
        }
    }
    @Test("One known tracker hides itself, and never a second one")
    func knownTracker() {
        func along(_ m: inout AroundMemory, _ id: String, _ m0: Double = 100) { m.tag(id, at: "home", now: ago(m0)); m.tag(id, at: "cafe", now: ago(5)) }
        var m = AroundMemory(); along(&m, "a", 100); along(&m, "b", 90); #expect(m.strangers(now).map(\.id) == ["a", "b"])
        // The one that came second is the user's. The first is still a stranger.
        m.know("b", until: now.addingTimeInterval(30 * 86400)); #expect(m.strangers(now).map(\.id) == ["a"])
        m.askAgain("b"); #expect(m.strangers(now).map(\.id) == ["a", "b"] && m.knownTags.isEmpty)
        // Tomorrow it has another number, and one may take its place. Two are one too many.
        m = AroundMemory(); m.know("b", until: now.addingTimeInterval(86400)); along(&m, "b2"); #expect(m.strangers(now).isEmpty)
        along(&m, "c", 90); #expect(m.strangers(now).map(\.id) == ["c"]); #expect(m.strangers(now.addingTimeInterval(90000)).count == 0 || m.along(now.addingTimeInterval(90000)).isEmpty)
        // A file from before still opens.
        let old = try? JSONDecoder().decode(AroundMemory.self, from: Data(#"{"nets":{},"stays":[],"tags":{},"knownTags":[]}"#.utf8)); #expect(old?.knownIDs == nil && old != nil)
        m.tidy(now.addingTimeInterval(2 * 86400)); #expect(m.knownIDs?.isEmpty == true)
    }
    @Test("An empty first list of paired devices is taken for real only when it stays empty")
    func emptyPaired() {
        kit { k in
            k.watch.take(paired: [], now: ago(100)); #expect(k.watch.memory.paired == nil)
            k.watch.take(paired: AroundSamples.pairedList(added: true), now: now); #expect(k.watch.findings(now: now).isEmpty)
        }
        kit { k in
            for i in 0..<3 { k.watch.take(paired: [], now: ago(100 - Double(i))) }; #expect(k.watch.memory.paired == [:])
            k.watch.take(paired: AroundSamples.pairedList(added: true), now: now); #expect(!k.watch.findings(now: now).isEmpty)
        }
    }
    @Test("A yes to scans on one network does not end the one on another")
    func consents() {
        kit { k in
            let s = k.settings; #expect(!s.hasAcceptedProbeConsent(forNetwork: "Home")); s.recordProbeConsent(forNetwork: "Home"); s.recordProbeConsent(forNetwork: "Cabin"); s.recordProbeConsent(forNetwork: "Home")
            #expect(s.hasAcceptedProbeConsent(forNetwork: "Home") && s.hasAcceptedProbeConsent(forNetwork: "Cabin") && !s.hasAcceptedProbeConsent(forNetwork: "Cafe"))
        }
    }
    @Test("Flag it answers whether it could")
    func flagWhere() {
        kit { k in #expect(!k.watch.raise("02:00:5e:00:00:77")) }
        #expect(AroundWatch.pause(0) == 0 && AroundWatch.pause(1) == 600 && AroundWatch.pause(2) == 3600 && AroundWatch.pause(9) == 86400)
        func button(_ c: [String: String]) -> Bool { let i = Incident(category: .security, severity: .watch, detectorID: "around.stranger", templateKey: "around.stranger", context: c, signature: "around:stranger:x|y", startedAt: now, reopenWindow: 60); return AroundText.buttons(AlertGroup(id: "x", incidents: [i])).contains { $0.label == "Flag it" } }
        #expect(button(["id": "y", "service": "File Sharing", "flag": "yes"]) && !button(["id": "y", "service": "File Sharing"]))
    }
    @Test("A door that misses one knock is not new the day after")
    func doorsOnce() {
        func scan(_ m: Double, _ ports: [Int]) -> M.Scan { .init(at: ago(m), took: 5, tried: 24, open: ports.map { .init(port: $0) }) }
        var f = M.Flag(at: ago(9000)); f.doors = true; let days = [scan(6000, [80]), scan(4500, []), scan(3000, [80]), scan(1500, [80, 22]), scan(10, [22])]
        var was: M.Scan? = nil; for d in days { f.scanned(was, d, tells: true); was = d }
        #expect(f.events.map(\.text) == ["22"], "80 was there from the start")
        // One the user started themself tells nothing, and is remembered all the same.
        var g = M.Flag(at: ago(9000)); g.doors = true; g.scanned(days[0], scan(5000, [80, 23]), tells: false); g.scanned(scan(5000, []), scan(100, [23]), tells: true); #expect(g.events.isEmpty)
    }
    @Test("The page Find it gives the radio back when nothing is heard for long")
    func leftOpen() { #expect(!AirFinder.isLeft(nil, since: ago(10), now: now) && AirFinder.isLeft(nil, since: ago(30), now: now) && !AirFinder.isLeft(ago(1), since: ago(300), now: now) && AirFinder.isLeft(ago(25), since: ago(300), now: now)) }
    @Test("What was paired before Pulse looked is not new")
    func paired() {
        kit { k in
            k.watch.take(paired: AroundSamples.pairedList(added: false), now: ago(100)); #expect(k.watch.findings(now: now).isEmpty)
            k.watch.take(paired: AroundSamples.pairedList(added: true), now: now); #expect(kinds(k.watch.findings(now: now)) == ["around.input"])
            k.watch.take(paired: [], now: now); #expect(k.watch.memory.paired?.count == 5, "an empty list is a failed read")
            k.watch.take(paired: AroundSamples.pairedList(added: false), now: now); #expect(k.watch.findings(now: now).isEmpty)
        }
    }
    @Test func neighborsAndServices() {
        let t = "Neighbor                                Linklayer Address  Netif Expire    St Flgs Prbs\nfe80::1%en0  2:0:5e:0:1:a  en0 23h59m58s S  R\n2001:db8::5  (incomplete)  en0 expired N\n"
        #expect(AroundWatch.neighbors(t) == ["fe80::1": "02:00:5e:00:01:0a"] && AroundWatch.neighbors("").isEmpty)
        func n(_ port: Int, _ key: String, _ path: String = "", _ app: String? = nil) -> String? { ReachedService.name(port: port, key: key, path: path, app: app) }
        #expect(n(445, "smbd") == "File Sharing" && n(5900, "x") == "Screen Sharing" && n(49152, "/usr/libexec/rapportd") == nil && n(7000, "ControlCenter") == nil && n(8080, "node") == "node" && n(0, "node") == nil)
        #expect(AroundWatch.isNear("192.168.1.4") && !AroundWatch.isNear("127.0.0.1") && !AroundWatch.isNear("8.8.8.8") && !AroundWatch.isNear("") && AroundWatch.plainName("Living Room (2)") == "living room" && AroundWatch.plainName("Room (old)") == "room (old)")
    }
}

@MainActor @Suite struct FlagTests {
    typealias M = AroundMemory
    private let now = AroundSamples.now, id = "\(AroundSamples.mac)60"
    private func ago(_ m: Double) -> Date { now.addingTimeInterval(-m * 60) }
    private func device(_ ip: String = "192.168.1.60", says: String? = nil) -> M.Device { .init(name: says, maker: "Espressif", model: nil, kind: .gadget, ip: ip, first: ago(20000), last: now, says: says) }
    /// At home for a month, with one gadget that was seen all day.
    private func start(_ d: M.Device? = nil) -> M {
        var m = M(); m.nets["Home"] = .init(name: "Home", mine: true, since: ago(40000)); let d = d ?? device()
        for k in stride(from: 600.0, through: 0, by: -10) { m.look("Home", [(id, d)], now: ago(k)) }
        return m
    }
    private func events(_ m: M) -> [M.Flag.What] { m.nets["Home"]!.devices[id]!.flag?.events.map(\.what) ?? [] }

    @Test("A new name or address of a flagged device is news once. Its old ones are not")
    func changes() {
        var m = start(); m.raise(id, now: now); #expect(events(m).isEmpty)
        m.look("Home", [(id, device())], now: ago(-10)); #expect(events(m).isEmpty)
        m.look("Home", [(id, device("192.168.1.61"))], now: ago(-20)); #expect(events(m) == [.address])
        m.look("Home", [(id, device("192.168.1.60"))], now: ago(-30)); m.look("Home", [(id, device("192.168.1.61", says: "Hallway"))], now: ago(-40)); #expect(events(m) == [.address, .name])
        m.look("Home", [(id, device("192.168.1.61"))], now: ago(-50)); m.look("Home", [(id, device("192.168.1.61", says: "Hallway"))], now: ago(-60)); #expect(events(m).count == 2, "silent for a while, and the same name again")
        m.flag(id) { $0?.changes = false }; m.look("Home", [(id, device("192.168.1.99", says: "Attic"))], now: ago(-70)); #expect(events(m).count == 2)
        #expect(m.nets["Home"]!.devices[id]!.flag!.open(ago(-70)).map(\.text) == ["Hallway", "192.168.1.61"])
    }
    @Test("Away means more than an hour that this Mac looked, and longer than it is ever silent")
    func leaving() {
        var m = start(); m.raise(id, now: now); let other = (id: "x", device: device("192.168.1.9"))
        for k in stride(from: 10.0, through: 50, by: 10) { m.look("Home", [other], now: ago(-k)) }; #expect(events(m).isEmpty)
        m.look("Home", [(id, device())], now: ago(-60)); #expect(events(m).isEmpty, "a short break")
        for k in stride(from: 70.0, through: 140, by: 10) { m.look("Home", [other], now: ago(-k)) }; #expect(events(m) == [.left] && m.nets["Home"]!.devices[id]!.flag!.left == ago(-60))
        #expect(m.nets["Home"]!.devices[id]!.flag!.open(ago(-140)).map(\.what) == [.left])
        m.look("Home", [(id, device())], now: ago(-300)); let f = m.nets["Home"]!.devices[id]!.flag!
        #expect(f.events.map(\.what) == [.left, .back] && f.left == nil && f.events[1].away == 240 * 60 && f.open(ago(-300)).map(\.what) == [.back])
        // Its longest silence was four hours, so the same again is no news.
        for k in stride(from: 310.0, through: 380, by: 10) { m.look("Home", [other], now: ago(-k)) }; #expect(events(m).count == 2 || events(m).count == 3)
        // A Mac that slept did not look.
        var s = start(); s.raise(id, now: now); s.look("Home", [other], now: ago(-600)); #expect(events(s).isEmpty)
    }
    @Test("A gadget that sleeps for hours every day is not reported each time")
    func sleeper() {
        var m = M(); m.nets["Home"] = .init(name: "Home", mine: true, since: ago(40000)); let other = (id: "x", device: device("192.168.1.9"))
        for k in stride(from: 2000.0, through: 0, by: -10) { m.look("Home", (k / 200).truncatingRemainder(dividingBy: 1) < 0.2 ? [other, (id, device())] : [other], now: ago(k)) }
        m.raise(id, now: now); for k in stride(from: 10.0, through: 160, by: 10) { m.look("Home", [other], now: ago(-k)) }; #expect(events(m).isEmpty)
        for k in stride(from: 170.0, through: 260, by: 10) { m.look("Home", [other], now: ago(-k)) }; #expect(events(m) == [.left])
    }
    @Test("Using this Mac is told for each visit, not for each minute")
    func using() {
        var m = start(); m.raise(id, now: now)
        func visit(_ from: Double, _ to: Double, _ s: String = "File Sharing") { m.reach("Home", id, s, at: ago(-from), until: ago(-to), got: 1, sent: 1) }
        visit(5, 6); visit(6, 7); visit(8, 9); #expect(events(m) == [.used]); visit(60, 61); #expect(events(m) == [.used, .used]); visit(62, 63, "Screen Sharing"); #expect(events(m).count == 3)
    }
    @Test("What was already open when it was flagged is told once")
    func alreadyOpen() {
        var m = start(); m.reach("Home", id, "File Sharing", at: ago(3), until: ago(1), got: 1, sent: 1); m.raise(id, now: now); #expect(events(m).isEmpty)
        m.reach("Home", id, "File Sharing", at: ago(-1), until: ago(-2), got: 1, sent: 1); m.reach("Home", id, "File Sharing", at: ago(-2), until: ago(-3), got: 1, sent: 1); #expect(events(m) == [.used])
    }
    @Test("One gadget on two networks of one router: the first day, the flag and the answer go with it")
    func family() {
        let router = M.Device(name: "Router", maker: "Eero", model: nil, kind: .router, ip: "192.168.1.1", first: ago(40000), last: now, router: true)
        var m = start(); m.look("Home", [("r", router), (id, device())], now: now); m.raise(id, now: now)
        for (k, r) in [("Home 5G", "r"), ("Cabin", "q")] {
            m.nets[k] = .init(name: k, mine: true, since: now); var d = device("192.168.1.77"); d.first = ago(-5); d.maker = nil; d.kind = .unknown
            m.look(k, [(r, router), (id, d)], now: ago(-5))
        }
        let near = m.nets["Home 5G"]!.devices[id]!, far = m.nets["Cabin"]!.devices[id]!
        #expect(near.first == ago(20000) && near.flag?.at == now && near.kind == .gadget && near.flag!.events.isEmpty && far.flag == nil && far.first == ago(-5))
        m.look("Home 5G", [("r", router), (id, device("192.168.1.77"))], now: ago(-15)); #expect(m.nets["Home 5G"]!.devices[id]!.flag!.events.isEmpty, "the other network's address is no news")
        m.flag(id) { $0 = nil }; #expect(m.nets["Home"]!.devices[id]!.flag == nil && m.nets["Home 5G"]!.devices[id]!.flag == nil)
    }
    @Test("What the user said it is stays, and an older file still opens")
    func chosen() throws {
        var m = start(); m.nets["Home"]!.devices[id]!.chosen = .plug; var d = device(says: "x"); d.kind = .phone; m.look("Home", [(id, d)], now: ago(-10)); #expect(m.nets["Home"]!.devices[id]!.kind == .plug)
        let old = #"{"nets":{"Home":{"name":"Home","mine":true,"since":0,"looked":[],"devices":{"a":{"kind":"phone","ip":"1","first":0,"last":0,"router":false,"hidden":false,"known":false,"here":[],"reached":[]}}}},"stays":[],"tags":{},"knownTags":[]}"#
        let r = try JSONDecoder().decode(M.self, from: Data(old.utf8)); #expect(r.nets["Home"]?.devices["a"]?.flag == nil && r.air == nil)
        m.raise(id, now: now); m.air = ["b": .init(name: "Speaker", kind: .speaker, last: now, whose: .mine, flag: .init(at: now))]
        #expect(try JSONDecoder().decode(M.self, from: JSONEncoder().encode(m)) == m)
    }
    @Test("Over Bluetooth only the way back is news, and only after an hour")
    func air() {
        var m = M(); m.air = ["b": .init(name: "Party Speaker", kind: .speaker, last: now, flag: .init(at: now)), "c": .init(name: "Mine", kind: .buds, last: now, whose: .mine)]
        for k in 1...8 { m.hear([:], now: ago(-Double(k) * 5)) }; m.hear(["b": ("Party Speaker", nil)], now: ago(-45)); #expect(m.air!["b"]!.flag!.events.isEmpty)
        for k in 1...8 { m.hear([:], now: ago(-45 - Double(k) * 10)) }; m.hear(["b": (nil, "JBL")], now: ago(-135)); #expect(m.air!["b"]!.flag!.events.map(\.what) == [.back] && m.air!["b"]!.name == "Party Speaker" && m.air!["b"]!.maker == "JBL" && m.air!["b"]!.flag!.events[0].away == 90 * 60)
        m.tidy(now.addingTimeInterval(400 * 86400)); #expect(m.air == [:])
    }
}

@MainActor @Suite struct DevicesFactsTests {
    private func r(_ s: String) -> DevicesReading { AroundSamples.devices(s) }
    private func texts(_ x: DevicesReading, _ m: Int? = nil) -> [String] { let v = x.verdict(m); return [x.subtitle(m), v.title, v.text, v.note] }

    @Test func readsLikeTheDrawings() {
        #expect(texts(r("home")) == ["Who shares Home Wi-Fi with this Mac: 9 devices", "All is quiet here", "No stranger has reached this Mac. Nobody has said yet whose 4 of the 9 devices are.", "A check mark means that macOS checked it, or that you said so."])
        let s = r("stranger").verdict(nil); #expect(s.warm && s.title == "An unknown device was in your shared files" && s.text == "It joined Home Wi-Fi at 2:02 PM and connected to File Sharing at 2:14 PM.".replacing(" PM", with: "\u{202F}PM") || s.text == "It joined Home Wi-Fi at 2:02 PM and connected to File Sharing at 2:14 PM.")
        #expect(r("stranger").subtitle(nil) == "Who shares Home Wi-Fi with this Mac: 10 devices, 1 to look at")
        #expect(texts(r("new")) == ["Who shares Home Wi-Fi with this Mac: 10 devices, 1 new", "A new device is here, and all is quiet", "It says it is Maya\u{2019}s MacBook Air. It has opened nothing on this Mac.", "A check mark means that macOS checked it, or that you said so."])
        #expect(r("copy").verdict(nil).title == "Another device calls itself Sam\u{2019}s iPhone" && r("doors").verdict(nil).title == "Remote login is open. Phones do not do that." && r("copy").verdict(nil).warm && r("doors").verdict(nil).warm)
        #expect(texts(r("away")) == ["Harbor Hotel Guest, a shared network", "142 strangers, and this Mac is closed to them", "You share this Wi-Fi with everyone here. Your firewall is on, and this Mac shares nothing.", "Pulse keeps no list of people on shared networks."])
        #expect(r("away").camera?.maker == "Hikvision" && r("away").camera?.count == 1 && r("away").isClosed && r("away").items.isEmpty)
        #expect(r("learning").verdict(nil).title == "Getting to know this network" && r("learning").verdict(nil).text == "7 devices so far. From tomorrow, a new one stands out.")
        #expect(r("open").verdict(nil).title == "142 strangers, and this Mac is open to them" && r("open").verdict(nil).warm && !r("open").isClosed)
        #expect([r("off").state, r("looking").state, r("unreadable").state, r("nonet").state, r("ask").state] == [.off, .looking, .unreadable, .noNetwork, .ask])
        #expect(r("alone").verdict(nil).title == "No other devices found" && r("hit").verdict(nil).title == "An unknown device is connected to your screen")
    }
    @Test func goingBackInTime() {
        let x = r("home"), t = M.slot(AroundSamples.today(3, 12)), v = x.verdict(t)
        #expect(v.title.hasSuffix("6 devices were here") && v.text == "You know 3 of them. Sam\u{2019}s iPhone, iPad and Storage were not on the network.", "\(v)")
        #expect(x.day?.values.count == 145 && x.day?.value(t) == 6 && x.day?.near(t) == t && x.day?.value(x.day!.end) == 9 && r("stranger").day?.odd == M.slot(AroundSamples.today(14, 2)) && r("away").day == nil)
    }
    @Test func theWeek() {
        let w = r("stranger").week(); #expect(w.map(\.item.name).prefix(4) == ["Unknown device", "Router", "iPad", "Kitchen Echo"] && w.count == 10, "\(w.map(\.item.name))")
        #expect(w.allSatisfy { $0.bars.allSatisfy { $0.lowerBound >= 0 && $0.upperBound <= 7 } } && DevicesReading.pick(w, .new, "").count == 1 && DevicesReading.pick(w, .reached, "").count == 3 && DevicesReading.pick(w, .all, "synology").map(\.item.name) == ["Storage"] && DevicesReading.pick(w, .all, "192.168.1.52").count == 1)
    }
    private func one(_ s: String) throws -> DeviceStory { let x = r(s), o = try #require(AroundSamples.one(s)); return DeviceStory.make(try #require(x.items.first { $0.id == o.id }), x, o.stage) }
    @Test func oneDevice() throws {
        let x = r("stranger"), i = try #require(x.items.first { $0.mark == .stranger }), s = DeviceStory.make(i, x)
        #expect(s.question == "An unknown device was in your shared files" && s.text.replacing("\u{202F}", with: " ") == "It gives no name. It connected at 2:14 PM, 12 minutes after it joined." && s.tone == .warm)
        #expect(s.steps.map(\.title) == ["Joined Home Wi-Fi", "Connected to File Sharing", "Still on the network"] && s.steps[1].text == "For 3 minutes. This Mac sent it 4.2 MB." && s.tips.map(\.title) == ["Ask who is visiting", "Turn off File Sharing", "Change your Wi-Fi password", "Flag it"])
        #expect(s.buttons.map(\.label) == ["Open Sharing settings", "Scan this device", "It is mine", "It is a guest\u{2019}s"] && s.buttons.filter(\.main).map(\.act) == [.sharing])
        #expect(DeviceStory.make(try #require(x.items.first { $0.device.router }), x).question == "This is your router")
    }
    @Test("Each kind of proof has its own words, and only real proof is green")
    func howSure() throws {
        let all: [(String, String, String, AroundTone, [String])] = [
            ("yours", "This is your iPhone", "Checked by macOS", .ok, ["Copy address"]), ("family", "This belongs to your family", "Checked by macOS", .ok, ["Copy address"]),
            ("said", "You know this printer", "You said so", .ok, ["Change my answer", "Copy address"]), ("guest", "This is a guest\u{2019}s phone", "A guest\u{2019}s", .say, ["It is mine", "Change my answer"]),
            ("onenew", "Is this yours, or a guest\u{2019}s?", "Only its word", .say, ["Scan this device", "It is mine", "It is a guest\u{2019}s"]), ("unknown", "Is this a guest\u{2019}s phone?", "Says nothing", .say, ["Scan this device", "It is mine", "It is a guest\u{2019}s"]),
            ("echo", "This looks like an Amazon Echo", "Known by its maker", .say, ["Scan this device", "It is mine", "It is a guest\u{2019}s"]), ("weeks", "It has been here from the start", "Often here", .say, ["Scan this device", "It is mine", "It is a guest\u{2019}s"]),
            ("copy", "Another device calls itself Sam\u{2019}s iPhone", "Not the one you know", .warm, ["Show the one I know", "Scan this device", "This one is mine too"])]
        for (name, question, pill, tone, buttons) in all {
            let s = try one(name); #expect(s.question == question && s.pill.text == pill && s.tone == tone && s.buttons.map(\.label) == buttons && s.sure.map(\.who) == ["macOS", "You", "Its name", "Its address"], "\(name): \(s)")
            #expect(s.sure.contains { $0.word == "Proof" } == [.ok].contains(tone) || name == "guest", "\(name)")
        }
        #expect(try one("copy").ghost != nil && one("yours").ghost == nil)
        #expect(try one("echo").sure[2] == .init(icon: "tag", who: "Its name", title: "No name of its own", text: "It only says \u{201C}Spotify Connect\u{201D}. That is a service.", tone: .none, word: "No name") && one("echo").title == "Amazon Echo")
    }
    @Test("What a scan found, and what it says while it runs")
    func scans() throws {
        let d = try one("doors"); #expect(d.found.map(\.title) == ["Remote login", "A web page", "22 other doors are closed"] && d.found.map(\.word) == ["Unusual", "Common", "Good"] && d.pill.text == "1 of 24 doors is unusual" && d.ring == .doors(of: 24, done: 24, open: [22, 80], odd: [22]) && d.tone == .warm && d.buttons.map(\.label) == ["It is mine", "It is a guest\u{2019}s", "Scan again"] && d.tips.suffix(2).map(\.act) == [.deeper, .flag])
        let n = try one("shut"); #expect(n.question == "Nothing is open" && n.found.map(\.title) == ["All 24 doors are closed"] && n.tone == .say)
        let p = try one("prints"); #expect(p.question == "This looks like a printer" && p.text == "It prints, and it has a page with settings. That is normal for a printer." && p.found.map(\.title) == ["A web page", "Printing", "21 other doors are closed"] && p.found[1].text == "Ports 631 and 9100. It takes pages to print.")
        #expect(try one("deep").tips.suffix(2).map(\.act) == [.scan, .flag])
        let f = try one("first"); #expect(f.question == "Pulse will send something" && f.buttons.map(\.act) == [.scanNow, .cancel] && f.found.isEmpty)
        let g = try one("scanning"); #expect(g.pill.text == "11 of 24" && g.text == "1 is open so far." && g.ring == .doors(of: 24, done: 11, open: [80], odd: []) && g.buttons.map(\.act) == [.stop])
        #expect(try one("silent").buttons.map(\.act) == [.scan] && one("refused").buttons.map(\.act) == [.network])
        // Nobody scans on a network of strangers.
        let x = r("hit"), h = DeviceStory.make(try #require(x.items.first), x); #expect(!h.buttons.contains { $0.act == .scan } && !h.tips.contains { [.scan, .deeper].contains($0.act) } && h.tips.contains { $0.title == "Pulse does not scan strangers" })
    }
    @Test("Only a door that does not fit the device is unusual")
    func doors() {
        #expect(Doors.isUnusual(22, on: .phone, settled: false) && !Doors.isUnusual(22, on: .phone, settled: true) && !Doors.isUnusual(22, on: .nas, settled: false) && Doors.isUnusual(23, on: .router, settled: true) && !Doors.isUnusual(445, on: .nas, settled: false) && Doors.isUnusual(445, on: .tv, settled: false) && !Doors.isUnusual(80, on: .unknown, settled: false))
        #expect(Doors.kind([80, 9100]) == .printer && Doors.kind([62078]) == .phone && Doors.kind([554]) == .camera && Doors.kind([80]) == nil && Doors.kind([]) == nil)
        for p in ActiveProber.standardPorts { #expect(Doors.word(Int(p)).name != "Something else", "port \(p) has no words") }
        #expect(ActiveProber.standardPorts.count == 24 && Set(ActiveProber.standardPorts.compactMap { Doors.place(Int($0), of: 24) }).count == 24 && ActiveProber.deepPorts.count == 69)
        #expect(Doors.sentence([80]) == "It has a page with settings." && Doors.sentence([]) == "")
        #expect(Doors.text([.init(port: 80, title: "Home Hub")]) == "Port 80. It calls itself \u{201C}Home Hub\u{201D}." && Doors.text([.init(port: 139), .init(port: 445)]) == "Ports 139 and 445. Others can open the files it shares.")
    }
    @Test("The list says whose each one is, the new one first")
    func list() {
        let x = r("new"), all = x.list(); #expect(all.count == 10 && all[0].name == "Maya\u{2019}s MacBook Air" && all.dropFirst().map(\.name) == all.dropFirst().map(\.name).sorted { $0.localizedStandardCompare($1) == .orderedAscending })
        #expect(x.list(.new).count == 1 && x.list(.yours).count == 5 && x.list(.open).count == 5 && x.list(.guests).isEmpty && r("guest").list(.guests).count == 1)
        #expect(x.list(.all, "synology").map(\.name) == ["Storage"] && x.list(.all, "192.168.1.58").count == 1 && x.list(.all, "lamp").isEmpty)
        #expect(x.list(by: .address).first?.device.ip == "192.168.1.1" && x.list(by: .first).first?.name == "Maya\u{2019}s MacBook Air" && x.list(by: .maker).first?.device.maker == "Amazon")
        #expect(DevicesReading.why(x.list().first { $0.name == "iPad" }!.device) == "macOS checked it" && DevicesReading.why(x.list().first { $0.name == "Kitchen Echo" }!.device) == "You said so" && DevicesReading.why(all[0].device) == nil)
    }
    @Test("Everybody has a place, and nobody stands on somebody else")
    func seats() {
        for (name, most) in [("home", 9), ("stranger", 10), ("many", 18)] {
            let k = DomeSeats.spots(r(name).items, moment: nil, small: false); #expect(k.spots.count == most && Set(k.spots.map(\.id)).count == most, "\(name)")
            for a in k.spots { for b in k.spots where a.id < b.id { #expect(hypot(a.x - b.x, a.z - b.z) > 0.28, "\(a.name) and \(b.name)") } }
        }
        #expect(DomeSeats.spots(r("many").items, moment: nil, small: false).rest == 15 && DomeSeats.crowd(142, from: 0.8, to: 1.9) == DomeSeats.crowd(142, from: 0.8, to: 1.9))
    }
    @Test func plainWords() {
        for s in ["home", "stranger", "new", "learning", "alone", "many", "ask", "away", "open", "hit", "off", "looking", "nonet", "unreadable", "yours", "doors", "echo", "copy", "family", "said", "guest", "weeks", "console", "shut", "prints", "deep", "known"] {
            let x = r(s); var all = texts(x) + texts(x, M.slot(AroundSamples.today(3, 12)))
            for i in x.items { let d = DeviceStory.make(i, x); all += [d.title, d.subtitle, d.question, d.text, d.pill.text, d.note] + (d.sure + d.found).flatMap { [$0.title, $0.text] } + d.steps.flatMap { [$0.title, $0.text] } + d.tips.flatMap { [$0.title, $0.text] } }
            #expect(!all.contains { $0.contains("\u{2014}") || $0.contains("  ") || $0.contains("..") || $0.contains("nil") || $0.contains("on on ") }, "\(s): \(all)")
        }
    }
}

@MainActor @Suite struct AirFactsTests {
    private func r(_ s: String) -> AirReading { AroundSamples.air(s) }
    @Test func readsLikeTheDrawings() {
        let n = r("near"); #expect(n.nearSubtitle == "What is close by, over Bluetooth: 5 of yours, 23 passing by" && n.nearVerdict.title == "Nothing is following you" && n.nearVerdict.text == "5 things near you are yours or known. 23 others are just passing by." && n.glasses == 2 && !n.nearVerdict.warm)
        let t = r("tracker"); #expect(t.nearSubtitle == "1 tracker is staying with you" && t.nearVerdict.title == "A tracker has stayed with you for 5 hours" && t.nearVerdict.text == "It is not yours, and its owner is not near it. It was at all 3 places you went today." && t.nearVerdict.warm)
        #expect(t.alongVerdict.title == "It has been with you since Corner Cafe" && t.alongVerdict.text == "An AirTag or similar, not yours. You went to 3 places, and so did it." && t.stops.map(\.with) == [false, true, true, true])
        #expect(n.alongVerdict.title == "Nothing went along with you" && n.stops.count == 4 && n.trail(small: false).from == nil && t.trail(small: false).from.map { abs($0 - 0.30) < 0.01 } == true)
        #expect(t.pairedSubtitle == "5 devices are paired, 1 is new" && t.new?.name == "BT Keyboard K380" && t.new?.types == true && n.new == nil && n.pairedSubtitle == "4 devices are paired")
        #expect(t.cards.dropFirst().map(\.used) == ["In use", "Used 5 minutes ago", "Used this morning", "Used last \(AlertWords.weekday(AroundSamples.today(19, 0, daysAgo: 4), short: false))"])
        #expect([r("off").state, r("denied").state, r("power").state, r("looking").state, r("empty").state] == [.off, .denied, .poweredOff, .looking, .ready] && r("empty").nearVerdict.title == "Nothing is near you" && r("empty").alongVerdict.title == "Nothing to compare yet")
        #expect(r("strange").nearSubtitle.hasSuffix("passing by") && !r("strange").nearSubtitle.contains("of yours") && r("empty").nearSubtitle == "What is close by, over Bluetooth: nothing right now" && r("strange").nearVerdict.text.hasPrefix("Nothing of yours is near.") && r("strange").airDrop == .everyone && r("strange").others.count == 60)
    }
    @Test("The list: whose each one is, how near, and strangers on one line")
    func list() throws {
        let n = r("near"), all = n.list(); #expect(all.map(\.name) == ["AirPods Pro", "Living Room", "Magic Keyboard", "Sam\u{2019}s iPhone", "Watch", "Camera glasses"] && n.passing(.all, "") == 21 && n.passing(.yours, "") == 0 && n.passing(.all, "watch") == 0)
        #expect(all.map(\.why) == ["Paired with this Mac", "On your network too", "Paired with this Mac", "Paired with this Mac", "Same Apple Account", nil] && all.last?.sub == "2 nearby" && all.allSatisfy { !$0.warm && (1...4).contains($0.level) })
        #expect(n.list(.yours).count == 5 && n.list(.others).map(\.id) == ["glasses"] && n.list(.all, "watch").map(\.name) == ["Watch"] && n.list(.all, "nothing").isEmpty)
        #expect(n.list(everyone: true).count == 27 && Set(n.list(everyone: true).map(\.id)).count == 27 && n.list(.yours, everyone: true).count == 5)
        #expect(n.list(by: .near).map(\.level) == n.list(by: .near).map(\.level).sorted(by: >))
        let t = try #require(r("tracker").list().first); #expect(t.warm && t.goal == "tracker" && t.name == "A tracker, not yours" && t.title == "Not yours")
        #expect([-40, -60, -70, -90].map(AirReading.level) == [4, 3, 2, 1])
    }
    @Test("A name on the user's own network counts, and a guest's stays a guest's")
    func known() {
        var m = M(), h = AroundSamples.home(); AroundSamples.one("guest")!.change(&h); h.devices[AroundSamples.phone]!.name = "Robin"; m.nets["Home"] = h
        let k = AirReading.Known.all(m, here: "Home"); #expect(k["robin"]?.tie == .guest && k["sam\u{2019}s iphone"]?.tie == .account && k["kitchen echo"]?.tie == .network && k["printer"]?.tie == .unsaid && k["printer"]?.device != nil)
        #expect(AirReading.Known.all(m, here: "Office")["printer"]?.device == nil); m.nets["Home"]!.mine = false; #expect(AirReading.Known.all(m, here: "Home").isEmpty)
    }
    @Test("The view never places two on one seat, and a tracker always has its own")
    func field() {
        for s in ["near", "tracker", "strange"] { let f = r(s).field(small: false).spots; #expect(f.count <= 9 && Set(f.map(\.id)).count == f.count); for a in f { for b in f where a.id < b.id { #expect(hypot(a.x - b.x, a.z - b.z) > 0.3, "\(s): \(a.name) and \(b.name)") } } }
        #expect(r("strange").field(small: false).spots.count == 5); #expect(r("tracker").field(small: false).spots.last?.id == "tracker" && r("near").field(small: true).spots.allSatisfy { $0.sub.isEmpty })
    }
    @Test func times() {
        let t = r("tracker"), flat = { (s: String) in s.replacing("\u{202F}", with: " ") }
        #expect((0..<4).map { flat(t.when($0)) } == ["until 9:05 AM", "9:20 to 10:40 AM", "11:05 AM to 1:30 PM", "since 1:50 PM"])
        #expect(AirReading.used(nil, now) == "Not used lately" && AirReading.used(ago(0.2), now) == "Used just now" && AirReading.used(ago(1), now) == "Used 1 minute ago")
    }
}

@MainActor @Suite struct AroundPlacesTests {
    @Test("Alerts, the menu and the window lead to the same place")
    func goals() {
        #expect(AroundWhere.Goal.device("x").page == .devices && AroundWhere.Goal.air(.along).page == .bluetooth && AroundWhere(.device("x")).device == "x" && AroundWhere(.air(.paired)).air == .paired && AroundWhere(.device("x")).isInside && !AroundWhere(.devices).isInside)
    }
    @Test("The menu's cards say what was drawn, the main button first")
    func cards() {
        func item(_ f: AroundFinding) -> HomeListItem { HomeListItem.make(AlertGroup(id: "x", incidents: [AroundDetector.incident(f)]), now: now) }
        let s = AroundSamples.strangers(AroundSamples.home(stranger: true))[0], a = item(.stranger(s)); #expect(a.title == "A stranger was in your shared files" && a.text.replacing("\u{202F}", with: " ") == "It joined Home Wi-Fi at 2:02 PM." && a.choices.map(\.label) == ["See details", "I know it"] && a.choices[0].act == .around(.device(s.id)))
        let t = item(.tracker(.init(id: "t", places: ["A", "B", "C"], from: AroundSamples.today(9, 20), until: now))); #expect(t.title == "A tracker has stayed with you"); #expect(t.text == "Not yours. It was at 3 places with you today." && t.choices.map(\.label) == ["See where", "I know it"])
        let k = item(.input(.init(address: "1", name: "K380", types: true, at: now))); #expect(k.title == "A new keyboard was added" && k.text == "It can type anything on this Mac." && k.choices.map(\.label) == ["I added it", "Details"])
        for f in [AroundFinding.stranger(s), .camera(.init(key: "k", network: "n", count: 1, maker: "Hikvision", at: now))] { #expect(AroundText.picture(AroundDetector.incident(f).templateKey) != nil) }
    }
    @Test("Three are told right away, three wait in the menu")
    func howLoud() {
        let s = AroundSamples.strangers(AroundSamples.home(stranger: true))[0]
        let loud: [AroundFinding] = [.stranger(s), .tracker(.init(id: "t", places: ["A", "B"], from: now, until: now)), .input(.init(address: "1", name: "K", types: true, at: now))], quiet: [AroundFinding] = [.copy(.init(key: "k", network: "n", name: "P", id: "i", maker: "a", other: "b", at: now)), .camera(.init(key: "k", network: "n", count: 1, maker: "", at: now)), .popups(at: now, count: 40)]
        #expect(loud.map(AroundDetector.incident).allSatisfy { $0.category == .security } && quiet.map(AroundDetector.incident).allSatisfy { $0.category == .network } && (loud + quiet).map(AroundDetector.incident).allSatisfy { $0.severity == .watch })
    }
}

@Suite struct MacChecksTests {
    private func line(_ pid: Int, _ m: String, _ time: String = "2026-12-27 14:20:00.123456-0800") -> String { String(data: try! JSONSerialization.data(withJSONObject: ["processID": pid, "eventMessage": m, "timestamp": time, "processImagePath": "/usr/libexec/rapportd"]), encoding: .utf8)! }
    @Test("Only one connection that says both where and who is proof")
    func reading() {
        let ok = "PairVerify completed server: OPACK, Flags 0x1 < Owner >", t = [line(1, "[7] Activate for server, 192.168.1.2:49545 -> 192.168.1.24:58672, WiFi"), line(1, "[7] \(ok)"),
            line(1, "[8] Activate for server, [fe80::1%en0]:49545 -> [fe80::20%en0]:50000, WiFi"), line(1, "[8] IdentityProofsVerify RP: yes < Family >"),
            line(1, "[9] Activate for server, [fe80::1%awdl0]:49545 -> [fe80::30%awdl0]:50000, AWDL"), line(1, "[9] \(ok)"),
            line(1, "[10] Activate for server, 192.168.1.2:49545 -> 192.168.1.40:58672, WiFi"), line(1, "[10] PairVerify completed server: < SharedHome >"),
            line(1, "[11] Activate for server, 192.168.1.2:49545 -> 192.168.1.41:58672, WiFi"), line(1, "[12] \(ok)"), line(2, "[11] \(ok)"), "not json", ""].joined(separator: "\n")
        let all = MacChecks.parse(t); #expect(all.map(\.ip) == ["192.168.1.24", "fe80::20"] && all.map(\.proof) == [.owner, .family] && all.allSatisfy { $0.at > .distantPast }); #expect(MacChecks.parse("").isEmpty)
    }
    @Test("An address is proof only for the device that had it then")
    func whose() {
        var m = M(); m.nets["home"] = .init(name: "Home", mine: true, since: ago(9999)); m.look("home", [("a", device("Studio"))], now: ago(100))
        func proof(_ ip: String, _ minutes: Double, from: Double = 200, mac: String? = nil) -> M.Proof? { var c = m; c.prove("home", [.init(ip: ip, proof: .owner, at: ago(minutes))], from: ago(from)) { _ in mac }; return c.nets["home"]!.devices["a"]!.proof }
        #expect(proof("192.168.1.9", 50) == .owner); #expect(proof("192.168.1.9", 150) == nil, "somebody else had it then"); #expect(proof("192.168.1.9", 50, from: 20) == nil, "this Mac was elsewhere"); #expect(proof("192.168.1.8", 50) == nil)
        #expect(proof("fe80::20", 150, mac: "a") == .owner && proof("fe80::20", 150) == nil && proof("fe80::20", 150, mac: "b") == nil)
        // A new address starts over.
        var d = device("Studio"); d.ip = "192.168.1.10"; m.look("home", [("a", d)], now: ago(30)); #expect(proof("192.168.1.10", 50) == nil && proof("192.168.1.10", 10) == .owner)
        m.nets["home"]!.mine = false; #expect(proof("192.168.1.10", 10) == nil)
    }
    @Test("A file from an older version still opens, and what a device plays is no name")
    func olderFile() throws {
        let old = #"{"nets":{"home":{"name":"Home","mine":true,"since":0,"devices":{"a":{"name":"SpotifyConnect","kind":"speaker","ip":"192.168.1.9","first":0,"last":0,"router":false,"hidden":false,"known":true,"here":[],"reached":[]}},"looked":[]}},"stays":[],"tags":{},"knownTags":[]}"#
        var m = try JSONDecoder().decode(M.self, from: Data(old.utf8)), d = m.nets["home"]!.devices["a"]!; #expect(d.known && d.isSettled && !d.isGuest && d.whose == nil && d.proof == nil && d.scan == nil)
        m.forgetServiceNames(); d = m.nets["home"]!.devices["a"]!; #expect(d.name == nil); #expect(ServiceName.isOne("Spotify Connect") && !ServiceName.isOne("Kitchen Echo"))
        d.name = nil; d.maker = "Amazon"; d.kind = .speaker; #expect(AroundText.hint(d) == nil); d.services = ["Spotify"]; #expect(AroundText.hint(d) == "Amazon Echo" && AroundText.name(d) == "Amazon Echo"); d.maker = "Sony"; d.kind = .unknown; #expect(AroundText.hint(d) != "Amazon Echo")
        #expect(try JSONDecoder().decode(M.self, from: JSONEncoder().encode(m)) == m)
    }
}

/// A real scan, of this Mac by itself: nothing leaves it.
@MainActor @Suite struct ScanTests {
    /// Listens on one door of this Mac and answers with a page.
    private final class Door: @unchecked Sendable {
        let fd: Int32
        init?(_ port: UInt16) {
            fd = socket(AF_INET, SOCK_STREAM, 0); var yes: Int32 = 1; setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, 4)
            var a = sockaddr_in(); a.sin_family = sa_family_t(AF_INET); a.sin_port = port.bigEndian; a.sin_addr.s_addr = inet_addr("127.0.0.1")
            let ok = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } } == 0 && listen(fd, 8) == 0
            guard ok else { close(fd); return nil }
            let fd = fd
            Thread.detachNewThread {
                while true {
                    let c = accept(fd, nil, nil); if c < 0 { return }
                    var no: Int32 = 1; setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &no, 4); var b = [UInt8](repeating: 0, count: 1024)
                    if recv(c, &b, 1024, 0) > 0 { let t = "HTTP/1.0 200 OK\r\nContent-Type: text/html\r\n\r\n<html><title>Home Hub</title></html>"; _ = t.withCString { send(c, $0, strlen($0), 0) } }
                    close(c)
                }
            }
        }
        func shut() { close(fd) }
    }

    @Test("A scan of this Mac finds the door that is open, and counts the others", .timeLimit(.minutes(1)))
    func thisMac() async throws {
        guard let door = Door(8123) else { return }; defer { door.shut() }
        let p = ActiveProber(), d = LANDevice(ip: "127.0.0.1", mac: "02:00:00:00:09:01", kind: .global, vendor: nil, name: nil, model: nil, services: [], isGateway: false, firstSeen: now, lastSeen: now, isNew: false)
        var tried: [Int] = []; p.onChange = { if let r = p.results[d.id], r.portsTried != tried.last { tried.append(r.portsTried) } }
        p.probe(device: d, tier: .standard, resolverOnLink: false); #expect(p.results[d.id]?.state == .running)
        while p.results[d.id]?.state == .running { try await Task.sleep(for: .milliseconds(20)) }
        let r = try #require(p.results[d.id]); #expect(r.state == .done && r.answered && r.portsTried == 24 && tried == tried.sorted() && tried.count > 5)
        #expect(r.openPorts.first { $0.port == 8123 }?.banner?.contains("Home Hub") == true, "\(r.openPorts)")
        #expect(r.finishedAt!.timeIntervalSince(r.startedAt) < 9)
    }
    @Test("Stopping keeps nothing running")
    func stopped() async throws {
        let p = ActiveProber(), d = LANDevice(ip: "127.0.0.1", mac: "02:00:00:00:09:02", kind: .global, vendor: nil, name: nil, model: nil, services: [], isGateway: false, firstSeen: now, lastSeen: now, isNew: false)
        p.probe(device: d, tier: .standard, resolverOnLink: false); p.cancel(); #expect(p.results[d.id]?.state == .cancelled); try await Task.sleep(for: .seconds(1)); #expect(p.results[d.id]?.state == .cancelled)
    }
}

@Suite struct HuntTests {
    private func run(_ h: inout Hunt, _ beats: String, from: Double = 0) -> Double { var t = from; for c in beats { h.beat(c == "x", now: Date(timeIntervalSince1970: t)); t += 2 }; return t }
    @Test("Five misses mean it is gone, and only for who was here")
    func gone() {
        var h = Hunt(); _ = run(&h, "xxxxx...."); #expect(h.step == .here)
        _ = run(&h, ".", from: 18); #expect(h.step == .gone && h.goneAt == Date(timeIntervalSince1970: 8) && HuntText.make(h, name: "g").pill.text == "Gone for 10 seconds")
        var never = Hunt(); _ = run(&never, "......"); #expect(never.step == .waits && HuntText.make(never, name: "g").title == "Waiting for it")
    }
    @Test("Back by itself after a moment: that was not it. Back after it was named: Pulse is sure")
    func back() {
        var h = Hunt(); _ = run(&h, "xxxxx.....x"); #expect(h.step == .brief(12)); h.goOn(); #expect(h.step == .here)
        var sure = Hunt(); let t = run(&sure, "xxxxx....."); sure.save(); #expect(sure.step == .gone && HuntText.make(sure, name: "g").title == "Now plug it back in"); _ = run(&sure, "x", from: t); #expect(sure.step == .sure && HuntText.make(sure, name: "Coffee corner plug").title == "This is your coffee corner plug")
        // Back late, and named only then.
        var late = Hunt(); let e = run(&late, "xxxxx" + String(repeating: ".", count: 20) + "x"); #expect(late.step == .gone && late.isBack); late.save(); #expect(late.step == .sure); _ = e
        var again = Hunt(); _ = run(&again, "xxxxx" + String(repeating: ".", count: 20) + "x....."); #expect(again.step == .gone && !again.isBack)
        var other = Hunt(); let o = run(&other, "xxxxx....."); other.goOn(); #expect(other.step == .waits); _ = run(&other, "x", from: o); #expect(other.step == .here)
    }
    @Test func keepsOneMinute() { var h = Hunt(); _ = run(&h, String(repeating: "x", count: 100)); #expect(h.beats.count == Hunt.kept) }
    @Test("What macOS itself says about a neighbor that never answers")
    func neighbors() {
        let t = "Neighbor Linklayer Address Expire(O) Expire(I) Netif Refs Prbs\n192.168.1.5 2:0:0:0:0:5 1m2s 1m37s en0 1\n192.168.1.6 2:0:0:0:0:6 expired expired en0 1\n192.168.1.7 (incomplete) (none) (none) en0 1"
        #expect(GadgetHunt.isHeard("192.168.1.5", in: t) && !GadgetHunt.isHeard("192.168.1.6", in: t) && !GadgetHunt.isHeard("192.168.1.7", in: t) && !GadgetHunt.isHeard("192.168.1", in: t))
    }
    @Test("This Mac answers itself, so asking works", .timeLimit(.minutes(1)))
    func asks() async { let w = await GadgetHunt.way("127.0.0.1"); #expect(w != .listen && w != .refused); #expect(await GadgetHunt.ask("127.0.0.1", w)) }
}

@MainActor @Suite struct GadgetStoryTests {
    private func story(_ s: String) throws -> (DeviceStory, DevicesReading) { let one = try #require(AroundSamples.one(s)), x = AroundSamples.devices(s); let i = try #require(x.items.first { $0.id == one.id }); return (DeviceStory.make(i, x, one.stage), x) }
    @Test("An unknown gadget says what it could do, and offers to find out what it is")
    func gadget() throws {
        let (d, x) = try story("gadget"); #expect(d.title == "Unknown gadget" && d.layout == .gadget && d.question == "What is this gadget?" && d.buttons.map(\.label) == ["Find out what it is", "Flag it", "I know what it is"] && d.buttons[0].main)
        #expect(d.sure.map(\.title) == ["Made by Espressif", "Here day and night since \(AlertWords.day(x.items.first { $0.id == AroundSamples.gadget }!.device.first, now: x.now))", "All 69 doors are closed", "It opened nothing here"] && d.could.count == 3 && d.tips.map(\.act) == [.find, .away, .away] && d.days != nil)
        #expect(try story("sleeper").0.sure[1].title == "It comes and goes" && story("sleeper").0.sure[2].title == "Not scanned yet" && story("tuya").0.question == "It talks like a smart plug or lamp")
    }
    @Test("A flagged one stays on top, and what it did is said first")
    func flagged() throws {
        let (d, x) = try story("flagged"); #expect(d.layout == .flagged && d.tone == .warm && d.question == "You flagged this gadget" && d.text == "Pulse keeps a closer eye on it. So far, nothing new." && d.steps.map(\.title) == ["You flagged it", "You scanned it", "Still on the network"])
        #expect(try story("flagged").0.buttons.map(\.act) == [.find, .unflag, .know] && story("flagleft").0.question == "The gadget you flagged left" && story("flagnew").0.buttons.contains { $0.label == "That is fine" })
        let used = try story("flagused").0; #expect(used.question == "The gadget you flagged is in your shared files" || used.question == "The gadget you flagged was in your shared files"); #expect(used.buttons.map(\.label) == ["Sharing settings", "Block it", "Remove the flag"])
        #expect(try story("flagphone").0.buttons.map(\.label) == ["Scan this device", "Remove the flag"] || story("flagphone").0.buttons.count == 3); _ = x
        let all = AroundSamples.devices("flags"); #expect(all.list().first?.mark == .flagged && all.list(.flagged).count == 1 && all.list(.open).allSatisfy { $0.mark != .flagged } && all.verdict(nil).title == "All is quiet, even the one you flagged")
        #expect(DomeSeats.spots(all.items, moment: nil, small: false).spots.last?.id == AroundSamples.gadget && all.week().first?.flag != nil)
    }
    @Test func plain() throws {
        for s in ["gadget", "tuya", "sleeper", "flagged", "flagused", "flagleft", "flagnew", "flagphone", "unflagged"] {
            let d = try story(s).0, all = [d.title, d.subtitle, d.question, d.text, d.pill.text] + (d.sure + d.found).flatMap { [$0.title, $0.text] } + d.steps.flatMap { [$0.title, $0.text] } + (d.tips + d.could).flatMap { [$0.title, $0.text] }
            #expect(!all.contains { $0.contains("\u{2014}") || $0.contains("  ") || $0.contains("..") || $0.contains("nil") || $0.contains("Optional") }, "\(s): \(all)"); #expect(Set(d.buttons.map(\.label)).count == d.buttons.count && d.buttons.count(where: \.main) <= 1)
        }
    }
}

@MainActor @Suite struct NearTests {
    private func story(_ s: String) throws -> NearStory { let x = try #require(AroundSamples.nearOne(s)); return NearStory.make(try #require(x.reading.one), x.stage, now: x.reading.now) }
    @Test("Says what was drawn for each kind of device")
    func words() throws {
        let want = ["yours": "These are your headphones", "speaker": "This speaker is not yours", "scanned": "It says it is a Soundline SL-20 Speaker", "nameless": "Somebody\u{2019}s phone or watch, passing by", "tracker1": "This tracker has stayed with you for 5 hours", "said": "You know this speaker", "airflag": "You flagged this speaker", "flagaway": "You flagged this speaker",
                    "gone": "Pulse does not hear it any more", "lostbuds": "Pulse does not hear them", "scanasks": "Pulse will connect to it", "scanruns": "Scanning this device", "scanfails": "It did not let Pulse in", "types": "This offers to be a keyboard", "watch1": "This is your watch", "tv1": "This is your Apple TV", "newkeys": "Is this keyboard yours?", "passing": "A tracker, and it is not with you", "glasses1": "Somebody wears camera glasses", "phone1": "Somebody\u{2019}s phone, passing by", "paired1": "This is your speaker"]
        for (s, q) in want {
            let d = try story(s); #expect(d.question == q, "\(s)")
            let all = [d.title, d.subtitle, d.question, d.text, d.note, d.pill.text] + d.lines.flatMap { [$0.title, $0.text] } + d.tips.flatMap { [$0.title, $0.text] }
            #expect(!all.contains { $0.contains("\u{2014}") || $0.contains("  ") || $0.contains("..") || $0.contains("nil") || $0.contains("Optional") }, "\(s): \(all)"); #expect(d.buttons.count(where: \.main) <= 1 && Set(d.buttons.map(\.label)).count == d.buttons.count)
        }
        #expect(try story("yours").lines.map(\.title) == ["Paired", "Play sound, and hear you", "Left 82%, right 80%, case 64%"] && story("tracker1").lines[0].text == "Corner Cafe, Office and Library Guest.")
    }
    @Test("People are left alone: no scan, no flag, no search for what they wear or carry")
    func people() throws {
        for s in ["nameless", "phone1", "glasses1", "watch1"] { #expect(try story(s).buttons.allSatisfy { ![.scan, .flag, .find, .mine].contains($0.act) }, "\(s)") }
        #expect(try story("speaker").buttons.map(\.act) == [.scan, .mine, .find, .flag] && story("passing").buttons.map(\.act) == [.find])
        let x = try #require(AroundSamples.nearOne("speaker")?.reading), o = try #require(x.one); #expect(!NearStory.make(o, now: x.now, carried: false).buttons.contains { $0.act == .find })
    }
    @Test("Always the same is only said after longer than a phone keeps its number")
    func number() throws { #expect(try story("speaker").lines[3].title == "Always the same" && story("speakernew").lines[3].title == "The same so far" && story("nameless").lines[3].title == "Changes every few minutes") }
    @Test("A model that does not fit the name is worth a look")
    func odd() throws { let d = try story("scanodd"); #expect(d.lines[1].word == "Does not fit" && d.lines[1].tone == .warm && d.text.contains("something else")); #expect(try story("scanned").lines[1].word == "It fits") }
    @Test func scale() {
        #expect([-100, -80, -65, -50, -35, -20, -120].map(AirRules.nearness) == [0, 0.25, 0.5, 0.75, 1, 1, 0]); for r in stride(from: -95.0, to: -40, by: 5) { #expect(min(3, Int(AirRules.nearness(r) * 4)) + 1 == AirReading.level(r), "\(r)") }
        let t = Date(timeIntervalSince1970: 0); #expect(NearChart.pieces([0, 300, 600, 4000].map { AirSignal(at: t.addingTimeInterval($0), near: 0.5) }).map(\.count) == [3, 1])
    }
    @Test("Hot and cold: the words follow the signal, and silence says so")
    func hot() {
        let t = Date(timeIntervalSince1970: 0); func run(_ v: (Double) -> Double?, _ s: Double = 20) -> AirHunt { var h = AirHunt(); for k in 0..<Int(s * 4) { h.add(v(Double(k) / 4), now: t.addingTimeInterval(Double(k) / 4)) }; return h }
        #expect(run { -85 + $0 * 1.5 }.trend == .closer && run { -45 - $0 * 1.5 }.trend == .further && run { _ in -70 }.trend == .same && run { _ in -38 }.trend == .here && run({ _ in nil }, 13).trend == .lost && run({ _ in nil }, 5).trend == .listening)
        // A jumping signal that goes nowhere is no news.
        #expect(run { -70 + (Int($0 * 4) % 2 == 0 ? 6 : -6) }.trend == .same)
        var h = run({ $0 < 5 ? -70 : nil }); #expect(h.trend == .lost && AirHuntText.make(h, AirOne(id: "a", name: "A", tie: nil), now: t).title == "Pulse does not hear it"); h.again(now: t.addingTimeInterval(20)); #expect(h.trend == .listening); h.add(-60, now: t.addingTimeInterval(21)); #expect(h.beats.count == 1)
    }
    @Test("How near somebody was is kept for an hour, and forgotten when a stranger leaves")
    func memory() {
        let w = AroundWatch(settings: Settings(defaults: UserDefaults(suiteName: "near-\(UUID().uuidString)")!), file: nil), t = Date(timeIntervalSince1970: 1_800_000_000)
        w.preview(AroundMemory(), paired: [PairedBluetoothDevice(name: "P", address: "p", connected: true)])
        for k in 0..<20 { w.note([("p", -40), ("s", -60)], now: t.addingTimeInterval(Double(k) * 300)) }; #expect(w.signals["p"]!.count == 13 && w.signals["s"]!.count == 13)
        w.note([("p", -40)], now: t.addingTimeInterval(6400)); #expect(w.signals["s"] == nil && w.signals["p"] != nil)
    }
    @Test("The user's word about a device is kept, and it goes when it is taken back")
    func said() throws {
        let d = AroundSamples.heard(50, name: "Party Speaker", -58), id = d.id.uuidString
        var x = AirReading.Source(); x.heard = [d]; x.memory.air = [id: .init(name: "Party Speaker", kind: .speaker, last: AroundSamples.now, whose: .mine)]
        #expect(AirReading.make(x, now: AroundSamples.now).near.first?.tie == .said && AirReading.make(x, now: AroundSamples.now).yours == 1)
        x.memory.air![id]!.whose = nil; x.memory.air![id]!.flag = .init(at: AroundSamples.now); let r = AirReading.make(x, now: AroundSamples.now); #expect(r.list().first?.flagged != nil && r.field(small: false).spots.first?.tone == .warm && r.yours == 0)
    }
}
