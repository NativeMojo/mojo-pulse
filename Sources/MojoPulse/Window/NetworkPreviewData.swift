#if DEBUG
import Foundation

/// Made-up readings for drawing the Network pages to files. Only
/// `PagePreview` sets these; the app never does. Drawing with them keeps the
/// checks away from the network, the radio and the lookup service.
@MainActor enum NetSamples {
    static var network: NetworkReading?, networkPlot: NetPlot?, networkDrops: NetDrops?
    static var deviceStage: DeviceStory.Stage?, devices: DevicesReading?, bluetooth: AirReading?
    /// Opens the Network chart on a tab, with real history from the database copy.
    static var networkTab: (NetMetric, NetRange)?
    static var lookup: LookupReading?
    // Network overview, see OverviewPreview.
    struct Now { var live = PathLive(), air: AirRead?, cable: CableSpeed?, usualRouter: Double? }
    static var hunt: Hunt?, airHunt: AirHunt?, airStage: NearStory.Stage?, now: Now?, names: PathNames?, hints: NetHints?, tests: [SpeedTestResult]?, run: TestRun?, signalHour: [MetricSample]?, nameless: Bool?, spots: SpotReading?, past: PastReading?, openCheck: String?

    /// Sets up a named state and reopens the page so it starts fresh.
    /// Returns false when the page is not one of these four.
    static func apply(_ state: String, _ page: PulsePage, _ router: PulseRouter) async -> Bool {
        guard [.network, .devices, .bluetooth, .lookup].contains(page) else { return false }
        network = nil; networkPlot = nil; networkTab = nil; networkDrops = nil; hunt = nil; airHunt = nil; airStage = nil; devices = nil; deviceStage = nil; bluetooth = nil; lookup = nil; resetOverview(router)
        switch page {
        case .network: setOverview(state, router)
        case .devices:
            // "week", "list" and "past" are places in the page, the rest is what it shows.
            let what = ["week": "stranger", "one": "stranger", "past": "home", "oneapp": "app", "list": "new", "listnone": "new", "listshared": "away", "onehit": "hit", "listflags": "flags", "weekflags": "flags"][state] ?? state, one = AroundSamples.one(state)
            devices = state.isEmpty ? nil : AroundSamples.devices(what); deviceStage = one?.stage; hunt = AroundSamples.hunt(state)
            router.around = AroundWhere(devices: state.hasPrefix("week") ? .week : state.hasPrefix("list") ? .list : .live, device: one?.id ?? ["one": AroundSamples.phone, "oneapp": AroundSamples.phone, "onehit": "p1"][state], part: hunt != nil ? .find : state == "away2" ? .away : .page)
            router.kept["devices.find"] = state == "listnone" ? AnyHashable("lamp") : nil
            router.kept["devices.moment"] = state == "past" ? AnyHashable(Optional(AroundMemory.slot(AroundSamples.today(3, 12)))) : nil
        case .bluetooth:
            // "trail" and "paired" are places in the page, the rest is what it shows.
            let what = ["trail": "tracker", "paired": "near", "added": "tracker", "stayed": "near", "list": "near", "listall": "near", "listtracker": "tracker"][state] ?? state
            let one = AroundSamples.nearOne(state)
            bluetooth = state.isEmpty ? nil : one?.reading ?? AroundSamples.air(what); airStage = one?.stage; airHunt = one?.hunt
            router.around = AroundWhere(air: ["trail": .along, "stayed": .along, "paired": .paired, "added": .paired][state] ?? (state.hasPrefix("list") ? .list : .nearby), near: one?.reading.one?.id, part: airHunt != nil ? .find : .page)
            router.kept["air.everyone"] = state == "listall" ? AnyHashable(true) : nil
        default: lookup = state.isEmpty ? nil : sampleLookup(state)
        }
        router.page = .settings
        try? await Task.sleep(for: .milliseconds(80))
        router.page = page
        return true
    }

    static func today(_ h: Int, _ m: Int, daysAgo: Int = 0) -> Date {
        let c = Calendar.current
        return c.date(byAdding: .day, value: -daysAgo, to: c.date(bySettingHour: h, minute: m, second: 0, of: Date())!)!
    }
    /// A steady line with small wobbles and bumps, the same every time.
    static func wave(_ n: Int, _ base: Double, _ wobble: Double, bumps: [(Int, Double)] = []) -> [Double?] {
        (0..<n).map { i in
            let x = Double(i)
            return base + wobble * (sin(x * 0.9) * 0.5 + sin(x * 2.3 + 1) * 0.3 + sin(x * 0.31) * 0.4) + bumps.reduce(0) { $0 + $1.1 * exp(-pow((x - Double($1.0)) / 2.6, 2)) }
        }
    }

    static func setNetwork(_ state: String) {
        guard !state.isEmpty else { return }
        if let tab = ["response7": (NetMetric.response, NetRange.days), "loss": (.loss, .hours), "dns": (.dns, .days), "traffic": (.traffic, .days), "traffic5": (.traffic, .live)][state] { networkTab = tab; return }
        var r = NetworkReading()
        r.name = "Home Wi-Fi"; r.state = .normal; r.internetMs = 18; r.routerMs = 6; r.usualMs = 21; r.lossPct = 0
        r.down = 28 * 1024; r.up = 16 * 1024; r.verdict = .safe; r.vpn = .web; r.vpnPlace = "Chicago"; r.security = "WPA3"; r.signal = -52
        r.localAddress = "192.168.1.24"; r.publicAddress = "203.0.113.40"; r.hostName = "my-mac.local"
        var p = NetPlot(first: wave(91, 18, 2.6, bumps: [(38, 34), (63, 17)]), second: wave(91, 7, 1.2, bumps: [(38, 28), (63, 12)]), top: 80, topLabel: "80 ms")
        let y = today(9, 12, daysAgo: 1)
        var d = NetDrops(items: [Outage(start: y, end: y.addingTimeInterval(28 * 60), offline: true), Outage(start: y.addingTimeInterval(-17 * 60), end: y.addingTimeInterval(-17 * 60 + 10), offline: true), Outage(start: y.addingTimeInterval(-18 * 60), end: y.addingTimeInterval(-18 * 60 + 52), offline: false)], total: 29 * 60 + 2, known: true)
        switch state {
        case "offline", "offlinerouter":
            r.offline = true; r.offlineSince = today(14, 14); r.state = .offline; r.router = state == "offline" ? .answers(6) : .silent
            p = NetPlot(first: wave(91, 19, 3).enumerated().map { $0 < 60 ? $1 : nil }, second: wave(91, 7, 1.2).enumerated().map { state == "offline" || $0 < 60 ? $1 : nil }, top: 80, topLabel: "80 ms", bandFrom: 0.652)
        case "nolink":
            r.hasLink = false; r.name = "Network"; p = NetPlot(first: wave(91, 19, 3).enumerated().map { $0 < 60 ? $1 : nil }, second: [], top: 80, topLabel: "80 ms", bandFrom: 0.652)
        case "vpnsome": r.vpn = .some; r.vpnPlace = nil
        case "slow": r.state = .degraded; r.internetMs = 74; r.lossPct = 2.4; r.trouble = SentinelFinding(kind: .latency, network: "Home Wi-Fi", from: 21, to: 74, since: Date()); r.verdict = .caution; r.vpn = .none
        case "learning":
            r.state = .learning; r.name = "A Very Long Hotel Network Name That Keeps Going On Floor 12 Guest"; r.usualMs = nil; r.routerMs = nil; r.lossPct = nil; r.verdict = nil; r.vpn = .none; r.signal = nil; r.publicAddress = "2001:0db8:85a3:0000:0000:8a2e:0370:7334"; r.hostName = "someones-very-long-computer-name-in-the-office.local"
            p = NetPlot(top: 80, topLabel: "80 ms"); d = NetDrops(known: true)
        case "paused": r.state = .paused; r.reason = "on battery power"; r.internetMs = nil; r.routerMs = nil; r.usualMs = nil; r.lossPct = nil; p = NetPlot(top: 80, topLabel: "80 ms"); d = NetDrops()
        case "wired": r.onWiFi = false; r.name = "Ethernet"; r.vpn = .none; d = NetDrops(items: (0..<9).map { Outage(start: today(8, 0, daysAgo: $0 / 2).addingTimeInterval(Double(-$0) * 900), end: today(8, 0, daysAgo: $0 / 2).addingTimeInterval(Double(-$0) * 900 + 40), offline: $0 % 3 == 0) }, total: 360, known: true)
        default: break
        }
        network = r; networkPlot = p; networkDrops = d
    }

    private static func geo(_ ip: String, _ d: [String: Any]) -> GeoInfo { GeoInfo(ip: ip, data: d) }

    private static func sampleLookup(_ state: String) -> LookupReading {
        let google = geo("8.8.8.8", ["country_name": "United States", "country_code": "US", "timezone": "America/Chicago", "connection_type": "corporate", "asn": "AS15169", "asn_org": "Google LLC", "is_datacenter": true])
        let recent = [RecentLookup(query: "8.8.8.8", about: "Google LLC, nothing bad known", mark: .fine, at: today(9, 38)), RecentLookup(query: "github.com", about: "GitHub, Inc.", mark: .none, at: today(9, 0, daysAgo: 1))]
        switch state {
        case "failed": return LookupReading(text: "example.com", shown: .failed("example.com", .network), recent: recent, online: true, lastWorked: today(9, 40))
        case "domain":
            let d: [String: Any] = ["domain": "example.com", "is_available": ["available": false], "whois": ["registrar": "Example Registrar, Inc.", "creation_date": 808372800, "expiration_date": 1818129600, "name_servers": ["a.iana-servers.net", "b.iana-servers.net"], "dnssec": "signed", "org": "Example Organization"],
                                    "dns": ["a": ["192.0.2.10"]], "email_security": ["score": 82, "security_level": "good", "spf": ["status": "configured", "valid": true]], "ssl": ["issuer": "Example CA", "valid_until": 1803859200, "days_remaining": 68]]
            return LookupReading(text: "example.com", shown: .domain(DomainReport(domain: "example.com", data: d)))
        case "bad": return LookupReading(text: "198.51.100.7", shown: .address(geo("198.51.100.7", ["country_name": "Netherlands", "asn": "64500", "asn_org": Film.on ? "Unlisted Hosting B.V." : "A Hosting Company With A Very Long Registered Business Name That Goes On B.V.", "is_known_attacker": true, "is_vpn": true, "is_proxy": true]), mine: false))
        case "mine": return LookupReading(text: "203.0.113.40", shown: .address(geo("203.0.113.40", ["country_name": "United States", "isp": "Example Fiber", "threat_level": "high", "connection_type": "residential", "timezone": "America/Chicago"]), mine: true))
        case "local": return LookupReading(text: "192.168.1.1", shown: .message("192.168.1.1 is a local address", "It only means something inside your own network, so there is nothing to look up. Nothing was sent."), recent: recent)
        case "idle": return LookupReading(recent: recent)
        default: return LookupReading(text: "8.8.8.8", shown: .address(google, mine: false))
        }
    }
}
#endif
