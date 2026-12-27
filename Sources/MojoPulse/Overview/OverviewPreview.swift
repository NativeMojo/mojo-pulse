#if DEBUG
import Foundation

/// Made-up readings for drawing Network overview to files: one for each board
/// of the design, and a few it does not show.
extension NetSamples {
    static func resetOverview(_ router: PulseRouter) { now = nil; names = nil; hints = nil; tests = nil; run = nil; signalHour = nil; nameless = nil; spots = nil; past = nil; openCheck = nil; router.overview = OverviewWhere() }

    private static func link(_ rssi: Int, _ rate: Double = 1080, channel: Int = 36, band: WiFiBand = .five, width: Int = 80) -> AirLink { AirLink(rssi: rssi, noise: -95, rate: rate, band: band, channel: channel, width: width, kind: "Wi-Fi 6") }
    private static func near(_ l: AirLink, crowd: Bool = true) -> AirRead {
        var o = [(1, -66), (2, -78), (6, -58), (6, -72), (11, -75)].map { AirNet(band: .two, channel: $0.0, rssi: $0.1, name: nil) }
        if crowd { o += [(36, 80, -61), (40, 80, -67), (44, 80, -70), (36, 80, -74), (36, 20, -64), (48, 80, -78)].map { AirNet(band: .five, channel: $0.0, width: $0.1, rssi: $0.2, name: nil) } } else { o.append(AirNet(band: .five, channel: 40, width: 80, rssi: -76, name: nil)) }
        o.append(AirNet(band: .six, channel: 53, width: 160, rssi: -74, name: nil))
        let usable = [1, 6, 11].map { AirChannel(band: .two, number: $0) } + [36, 40, 44, 48, 52, 100, 149, 153, 157, 161].map { AirChannel(band: .five, number: $0) } + [5, 21, 37].map { AirChannel(band: .six, number: $0) }
        return AirRead(link: l, name: "Home Wi-Fi", others: o, usable: Set(usable))
    }
    private static func live(_ g: Double?, _ p: Double?, _ i: Double?) -> PathLive { PathLive(rounds: (0..<8).map { .init(at: Date().addingTimeInterval(Double($0 - 8) * 4), router: g, provider: p, internet: i) }) }

    // MARK: Tests, as in the design

    static func facts(_ kind: String) -> TestFacts {
        var f = TestFacts(); f.link = link(-52); f.bestRate = 1080; f.sharing = 1; f.idle = StepDelay(router: 6, provider: 11, internet: 18); f.usualDelay = 21
        f.down = StepDelay(router: 16, provider: 20, internet: 41); f.up = StepDelay(router: 12, provider: 18, internet: 36)
        f.routerLoss = Loss(lost: 0, sent: 190); f.internetLoss = Loss(lost: 0, sent: 190); f.downMbps = 640; f.upMbps = 84; f.usualDown = 640; f.usualUp = 84; f.bestDown = 655; f.resolver = "192.168.1.1"; f.dnsMs = 14; f.others = 2; f.usedMB = 910
        switch kind {
        case "wifi": f.link = link(-67, 480); f.sharing = 6; f.free = AirFree(channel: 149, others: 0); f.downMbps = 312; f.down = StepDelay(router: 80, provider: 87, internet: 98); f.up = StepDelay(router: 50, provider: 58, internet: 66); f.usedMB = 740
        case "line": f.downMbps = 618; f.up = StepDelay(router: 9, provider: 228, internet: 240); f.internetLoss = Loss(lost: 1, sent: 250); f.others = 1
        case "good": f.link = link(-52, 1200, channel: 149); f.bestRate = 1200; f.sharing = 0; f.downMbps = 648; f.down = StepDelay(router: 15, provider: 26, internet: 40); f.usedMB = 980
        case "fail": f.block = .servers; f.vpn = true; f.vpnName = "Work VPN"; f.downMbps = nil; f.upMbps = nil; f.down = StepDelay(); f.up = StepDelay(); f.usedMB = nil
        case "quick": f.quick = true; f.downMbps = nil; f.upMbps = nil; f.down = StepDelay(); f.up = StepDelay(); f.usedMB = nil; f.others = nil
        case "weak": f.link = link(-79, 200); f.downMbps = 95; f.down = StepDelay(router: 130, provider: 137, internet: 150); f.sharing = 2
        case "band": f.link = link(-55, 144, channel: 6, band: .two, width: 20); f.faster = .five; f.sharing = 4; f.free = AirFree(channel: 11, others: 1); f.downMbps = 78; f.down = StepDelay(router: 70, provider: 78, internet: 90)
        case "cable": f.wifi = false; f.link = AirLink(); f.sharing = nil; f.cable = CableSpeed(now: 100, can: 1000); f.downMbps = 94; f.usualDown = nil; f.usualUp = nil; f.down = StepDelay(router: 9, provider: 15, internet: 25); f.idle.router = 1
        case "provider": f.idle = StepDelay(router: 5, provider: 160, internet: 172); f.down = StepDelay(router: 14, provider: 170, internet: 190); f.up = f.down; f.downMbps = 210
        case "loss": f.internetLoss = Loss(lost: 15, sent: 190); f.downMbps = 260
        case "offline": f.block = .offline; f.idle = StepDelay(router: 6); f.downMbps = nil; f.upMbps = nil; f.down = StepDelay(); f.up = StepDelay()
        case "router": f.block = .router; f.idle = StepDelay(); f.downMbps = nil; f.upMbps = nil; f.down = StepDelay(); f.up = StepDelay()
        case "busy": f.others = 240; f.otherApp = "Dropbox"; f.downMbps = 330
        case "vpn": f.vpn = true; f.vpnName = "Work VPN"; f.idle = StepDelay(router: 5, provider: nil, internet: 140); f.down = StepDelay(router: 14, provider: nil, internet: 160); f.up = f.down; f.downMbps = 90
        case "dns": f.dnsMs = 260; f.resolver = "192.168.1.1"
        case "signin": f.block = .signIn; f.idle = StepDelay(router: 6); f.downMbps = nil; f.upMbps = nil; f.down = StepDelay(); f.up = StepDelay()
        default: break
        }
        return f
    }
    static func test(_ f: TestFacts, _ at: Date, ssid: String? = "Home Wi-Fi") -> SpeedTestResult {
        SpeedTestEngine.result(f, TestStory(f), at: at, wifi: WiFiSnapshot(interfaceName: "en0", ssid: ssid, security: .wpa3, rssi: f.link.rssi, vpn: f.vpn ? .web : .none, vpnInterface: nil), gateway: ("192.168.1.1", "en0"), hop: nil, isp: "Example Fiber", server: nil)
    }
    private static var before: [SpeedTestResult] {
        var a = facts(""), b = facts(""), c = facts("line"); a.down.internet = 41; b.downMbps = 655; b.down.internet = 39; c.usualDown = 640
        return [test(a, today(20, 10, daysAgo: 1)), test(b, today(9, 31, daysAgo: 3)), test(c, today(19, 45, daysAgo: 6))]
    }

    // MARK: States

    static func setOverview(_ state: String, _ router: PulseRouter) {
        guard !state.isEmpty else { return }
        setNetwork(["fine": "", "slow": "normal", "out": "offline", "outrouter": "offlinerouter", "learn": "learning", "cable": "wired", "vpnsome": "vpnsome"][state] ?? (networkState(state) ? state : "normal"))
        if network == nil, networkTab == nil { setNetwork("normal") }
        names = PathNames(mac: "MacBook Pro", network: network?.name ?? "Home Wi-Fi", wifi: network?.onWiFi ?? true, linkSub: "5 GHz, channel 36", router: "192.168.1.1", provider: "Example Fiber")
        hints = NetHints(sender: "iCloud Drive", sent: 1_100_000_000, wasStrong: "this morning", tested: true)
        now = Now(live: live(6, 11, 18), air: near(link(-52), crowd: false), usualRouter: 6)
        let y = today(9, 12, daysAgo: 1); networkDrops = networkDrops ?? NetDrops(items: [Outage(start: y, end: y.addingTimeInterval(1680), offline: true)], total: 1680, known: true)
        switch state {
        case "slow":
            network?.lossPct = 2; network?.signal = -74; now = Now(live: live(48, 53, 61), air: near(link(-74, 200), crowd: false), usualRouter: 6)
            networkPlot = NetPlot(first: wave(91, 20, 4, bumps: []).enumerated().map { i, v in v! + (i > 48 ? 38 : i > 40 ? Double(i - 40) * 4.7 : 0) }, second: wave(91, 7, 2).enumerated().map { i, v in v! + (i > 48 ? 40 : i > 40 ? Double(i - 40) * 5 : 0) }, top: 120, topLabel: "120 ms")
        case "learn":
            names?.network = "Cafe Guest"; names?.linkSub = "5 GHz, channel 44"; names?.router = "Looking"; names?.provider = "Not reached yet"; now = Now(air: near(link(-62, channel: 44), crowd: false))
            network?.name = "Cafe Guest"; network?.signal = -62; network?.security = "Open, no password"; network?.localAddress = "10.0.4.112"; network?.publicAddress = nil; network?.hostName = nil; network?.internetMs = nil
        case "cable": names?.linkSub = "USB network adapter"; now = Now(live: live(1, 8, 14), cable: CableSpeed(now: 100, can: 1000), usualRouter: 1); network?.down = 11.2 * 1_048_576; network?.up = 180 * 1024
        case "wired": names?.linkSub = "Thunderbolt Ethernet"; now = Now(live: live(1, 8, 14), cable: CableSpeed(now: 1000, can: 1000), usualRouter: 1)
        case "far": now = Now(live: live(6, 150, 164), air: near(link(-52), crowd: false), usualRouter: 6)
        case "new": router.overview.tab = .test; tests = []
        case "running":
            router.overview.tab = .test; run = TestRun(stage: .download, progress: 0.52, secondsLeft: 14, link: link(-52), sharing: 6, now: StepDelay(router: 31, provider: 39, internet: 46), idle: 18, dnsMs: 14, down: 612, usualDown: 640, line: [3, 40, 160, 310, 430, 505, 560, 590, 604, 598, 612, 606, 615] + Array(repeating: nil, count: 8))
        case "running1": router.overview.tab = .test; run = TestRun(stage: .path, progress: 0.06, secondsLeft: 27, link: link(-52), sharing: 1)
        case "running3": router.overview.tab = .test; run = TestRun(stage: .upload, progress: 0.8, secondsLeft: 6, link: link(-52), sharing: 1, now: StepDelay(router: 12, provider: 190, internet: 204), idle: 18, dnsMs: 14, down: 612, up: 82, usualDown: 640, line: [nil, nil, nil, 60, 70, 78, 82, 84, 83, 84, 82] + Array(repeating: nil, count: 10))
        case "good": router.overview.tab = .test; names?.linkSub = "5 GHz, channel 149"; tests = [test(facts("good"), today(15, 20)), test(facts("wifi"), today(14, 58))] + before
        case "air", "airask", "airquiet", "airslow":
            router.overview.tab = .wifi; nameless = state == "airask"
            now?.air = state == "airslow" ? near(link(-58, 144, channel: 6, band: .two, width: 20)) : near(link(-52), crowd: state != "airquiet")
            let n = Date(); signalHour = wave(60, -57, 3, bumps: [(21, -17), (36, -5)]).enumerated().map { i, v in MetricSample(timestamp: n.addingTimeInterval(Double(i - 60) * 60), value: v!) }
        case "airnone": router.overview.tab = .wifi; network?.onWiFi = false; network?.name = "Ethernet"
        case "spot", "spot0":
            router.overview = OverviewWhere(tab: .wifi, spot: true); let n = Date()
            func s(_ name: String, _ min: Double, _ r: Int) -> Spot { Spot(name: name, at: n.addingTimeInterval(-min * 60), rssi: r, network: nil) }
            var w = SpotReading(now: link(-56), name: state == "spot" ? "Desk" : "Spot 1", saved: state == "spot" ? [s("Kitchen", 2, -50), s("Sofa", 3, -71), s("Bedroom", 4, -79)] : [])
            w.walk = [-81, -80, -79, -79, -76, -73, -71, -72, -71, -71, -65, -58, -52, -49, -50, -49, -49, -50, -53, -55, -57, -56, -55, -56].enumerated().map { (n.addingTimeInterval(Double($0.offset - 23) * 10), $0.element) }; spots = w
        case "past":
            router.overview.tab = .history; var p = PastReading(downtime: 1740, tests: [test(facts("good"), today(15, 20)), test(facts("wifi"), today(14, 58))] + before, usual: 21); let n = Date(), a = today(10, 50), b = today(9, 12), c = today(22, 15, daysAgo: 1)
            p.plots[.response] = NetPlot(first: wave(145, 19, 4, bumps: [(43, 40), (75, 18)]).enumerated().map { i, v in i > 108 && i < 112 ? nil : v! + (i > 116 && i < 126 ? 68 : 0) }, second: wave(145, 6, 2, bumps: [(43, 28)]), top: 120, topLabel: "120 ms", from: n.addingTimeInterval(-86_400), to: n)
            p.events = [NetTrouble(start: a, end: a.addingTimeInterval(4800), kind: .line(up: true), from: 18, to: 90, app: "iCloud Drive", bytes: 1_100_000_000), NetTrouble(start: b, end: b.addingTimeInterval(1680), kind: .outage(router: true)), NetTrouble(start: c, end: c.addingTimeInterval(540), kind: .wifi(weak: true), from: 18, to: 60)]
            p.bands = [(0.752, 0.772, true), (0.80, 0.86, false)]; _ = n; past = p
        case "pastnew": router.overview.tab = .history; past = PastReading(started: today(14, 10))
        case let t where t.hasPrefix("test"):
            router.overview.tab = .test; var kind = String(t.dropFirst(4)); if kind.hasSuffix("+") { kind.removeLast(); openCheck = "delay" }
            let f = facts(kind == "ok" ? "" : kind); if !f.wifi { names?.wifi = false; names?.linkSub = "USB network adapter" }
            tests = [test(f, kind == "line" ? today(19, 45) : today(14, 58), ssid: f.wifi ? "Home Wi-Fi" : nil)] + before; if kind == "fail" { names?.linkSub = "5 GHz, channel 36" }
        default: break
        }
    }
    private static func networkState(_ s: String) -> Bool { ["offline", "offlinerouter", "nolink", "learning", "paused", "wired", "response7", "loss", "dns", "traffic", "traffic5"].contains(s) }
}
#endif
