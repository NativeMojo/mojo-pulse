#if DEBUG
import AIModel
import Foundation

/// Made-up apps and traffic for drawing the network pages, the same as in the
/// signed-off drawings. It goes through the real storage and the real rules.
@MainActor enum NetSampleData {
    static let now: Date = { if Film.on { return Calendar.current.date(bySettingHour: 14, minute: 59, second: 40, of: Date())! }; var c = DateComponents(); c.year = 2026; c.month = 12; c.day = 23; c.hour = 14; c.minute = 59; c.second = 40; return Calendar.current.date(from: c)! }()
    static let vpn = NetWay(kind: .vpn, name: "Work VPN"), wifi = NetWay(kind: .direct, name: "Home Wi-Fi")
    static let ways = ["en0": wifi, "utun5": vpn]

    struct App { let k: String, name: String, maker: NetApp.Maker; var by: String?; var slot: Int?; var today: Double, month: Double, out: Double }
    /// Megabytes today and in 30 days, and the share of it that goes out.
    static let apps: [App] = [
        App(k: "/Applications/Microsoft Teams.app", name: "Microsoft Teams", maker: .company("Microsoft Corporation"), slot: 2, today: 640, month: 9800, out: 0.45), App(k: "/opt/node", name: "node", maker: .company("OpenJS Foundation"), by: "Terminal", today: 112, month: 2100, out: 0.12),
        App(k: Film.on ? "/Applications/Google Chrome.app" : "/Applications/Chrome.app", name: "Google Chrome", maker: .company("Google LLC"), slot: 1, today: 3300, month: 61000, out: 0.06), App(k: Film.on ? "/Applications/Claude.app" : "/Applications/Claude Sample.app", name: "Claude", maker: .company("Anthropic, PBC"), slot: 3, today: 246, month: 4400, out: 0.6),
        App(k: "macos:icloud drive", name: "iCloud Drive", maker: .macOS, slot: 0, today: 1200, month: 14000, out: 0.92), App(k: Film.on ? "/System/Applications/Music.app" : "/Applications/Spotify.app", name: Film.on ? "Music" : "Spotify", maker: Film.on ? .macOS : .company("Spotify AB"), slot: 4, today: 96, month: 3000, out: 0.02), App(k: "macos:mail", name: "Mail ", maker: .macOS, today: 14, month: 420, out: 0.1),
    ]
    static let small = ["Slack", "Dropbox", "Notes", "Calendar", "Zoom", "Xcode", "Weather widget", Film.on ? "Podcasts" : "Music", "Push notifications"]
    static let teams = apps[0].k, node = apps[1].k, chrome = apps[2].k, claude = apps[3].k, icloud = apps[4].k, spotify = apps[5].k, mail = apps[6].k, tm = "macos:time machine", helper = "/Users/x/Library/Application Support/PDF Tools/PDF Tools Helper"
    static func p(_ n: String, _ s: Place.Sure, _ city: String, _ region: String, _ country: String, _ code: String, _ la: Double, _ lo: Double, host: String? = nil, org: String? = nil, rented: Bool = false) -> NetPlace {
        NetPlace(name: n, sure: s, city: city, region: region, country: country, code: code, lat: la, lon: lo, org: org ?? n, host: host, rented: rented, checked: true)
    }
    static let places: [String: NetPlace] = [
        "52.114.132.46": p("Microsoft", .company, "Dublin", "Leinster", "Ireland", "IE", 53.3, -6.3), "52.113.194.132": p("Microsoft", .company, "Dublin", "Leinster", "Ireland", "IE", 53.3, -6.3),
        "140.82.112.4": p("GitHub", .service, "Virginia", "Virginia", "United States", "US", 39, -77.5, host: "github.com"), "104.16.132.229": p("Cloudflare", .cloud, "San Francisco", "California", "United States", "US", 37.4, -121.9), "104.18.32.7": p("Cloudflare", .cloud, "San Francisco", "California", "United States", "US", 37.4, -121.9, host: "registry.npmjs.org"),
        "142.250.72.110": p("Google", .cloud, "Mountain View", "California", "United States", "US", 37.4, -121.9, host: "youtube.com"), "142.250.189.14": p("Google", .cloud, "Mountain View", "California", "United States", "US", 37.4, -121.9, host: "google.com"),
        "160.79.104.10": p("Anthropic", .company, "San Francisco", "California", "United States", "US", 37.4, -121.9, host: "api.anthropic.com"), "17.248.193.12": p("Apple", .company, "Cupertino", "California", "United States", "US", 37.4, -121.9, host: "icloud.com"), "35.186.224.25": Film.on ? p("Akamai SE", .cloud, "Stockholm", "Stockholm", "Sweden", "SE", 59.3, 18.1, host: "music.apple.com") : p("Spotify", .company, "Stockholm", "Stockholm", "Sweden", "SE", 59.3, 18.1, host: "spotify.com"),
        "162.125.1.1": p("Dropbox", .company, "Portland", "Oregon", "United States", "US", 44.6, -120.5), "54.239.1.1": p("Amazon cloud", .cloud, "Portland", "Oregon", "United States", "US", 44.6, -120.5), "3.80.1.1": p("Slack", .company, "Ashburn", "Virginia", "United States", "US", 39, -77.5), "172.64.1.1": p("Cloudflare SG", .cloud, "Singapore", "Singapore", "Singapore", "SG", 1.35, 103.8), "151.101.1.1": p("Fastly", .cloud, "Tokyo", "Tokyo", "Japan", "JP", 35.7, 139.7),
        "203.0.113.66": p("203.0.113.66", .unknown, "Frankfurt", "Hesse", "Germany", "DE", 50.1, 8.7, org: "", rented: true), "192.168.1.20": NetPlace(name: "Studio NAS", sure: .service, local: true),
    ].merging((1...8).map { ("198.51.100.\($0)", p(["Notion", "Akamai", "Zoom", "Sentry", "Stripe", "Figma", "DigiCert", "Datadog"][$0 - 1], .company, "Ashburn", "Virginia", "United States", "US", 39, -77.5)) }) { a, _ in a }

    /// app, link, address, in and out in KB/s, and when in the past hour.
    static let lines: [(String, String, String, Double, Double, [ClosedRange<Int>])] = [
        (teams, "utun5", "52.114.132.46", 210, 188, [20...59]), (node, "utun5", "140.82.112.4", 12, 3, [30...59]), (node, "utun5", "104.18.32.7", 26, 2, [44...59]), (chrome, "en0", "142.250.72.110", 1200, 64, [0...59]), (chrome, "en0", "104.16.132.229", 84, 9, [0...18, 33...59]),
        (claude, "en0", "160.79.104.10", 40, 96, [4...59]), (icloud, "en0", "17.248.193.12", 6, 420, [36...59]), (spotify, "en0", "35.186.224.25", 38, 1, [0...24, 41...59]), (mail, "en0", "142.250.189.14", 9, 0, [0...59]), (tm, "en0", "192.168.1.20", 20, 3100, [47...59]),
    ]
    static func live(odd: Bool = false, quiet: Bool = false) -> NetLive {
        var l = NetLive(); l.taken = now; l.started = now.addingTimeInterval(-7200); l.ways = ways; var r = Dice(21)
        var all = lines + small.enumerated().map { i, n in ("/Applications/\(n).app", "en0", i < 8 ? "198.51.100.\(i + 1)" : "3.80.1.1", 1.8, 0.7, [0...59]) } + [("/Applications/Slack.app", "en0", "3.80.1.1", 0.6, 0.1, [0...59]), ("/Applications/Dropbox.app", "en0", "162.125.1.1", 2, 0.2, [0...59]), ("/Applications/Xcode.app", "en0", "151.101.1.1", 1, 0.1, [0...59]), ("/Applications/Zoom.app", "en0", "54.239.1.1", 1, 0.1, [0...59])]
        if odd { all.append((helper, "en0", "203.0.113.66", 4, 2100, [55...59])) }
        if quiet { l.minutes[20][TrafficKey(app: chrome, remote: "142.250.72.110")] = Bytes(rx: 5000, tx: 100); return l }
        for (a, link, ip, i, o, on) in all {
            let k = TrafficKey(app: a, remote: ip, port: ip.hasPrefix("192") ? 445 : 443, link: link)
            for m in 0..<60 where on.contains(where: { $0.contains(m) }) { let f = i > 500 ? r.next(0.5, 1.25) : 1; l.minutes[m][k] = Bytes(rx: UInt64(i * 60_000 * f), tx: UInt64(o * 60_000 * r.next(0.75, 1.15))) }
            if on.last!.upperBound == 59 { l.rates[k] = Bytes(rx: UInt64(i * 1000), tx: UInt64(o * 1000)) }
        }
        for (i, (ip, m, rx, tx)) in [("142.250.72.110", 12.0, 412e6, 9e6), ("104.16.132.229", 6, 18e6, 2e6), ("142.250.189.14", 2, 1.1e6, 4e5)].enumerated() { l.open.append(OpenConnection(key: TrafficKey(app: chrome, remote: ip), process: "Google Chrome Helper", pid: pid_t(900 + i), opened: now.addingTimeInterval(-m * 60), bytes: Bytes(rx: UInt64(rx), tx: UInt64(tx)))) }
        for i in 0..<20 { l.open.append(OpenConnection(key: TrafficKey(app: chrome, remote: "142.250.189.14", port: 443), process: "Google Chrome Helper", pid: 950, opened: now.addingTimeInterval(-Double(i) * 200 - 300), bytes: Bytes(rx: 20_000, tx: 4000))) }
        return l
    }

    /// The same numbers every time.
    struct Dice { var x: UInt64; init(_ s: UInt64) { x = s &* 0x9E3779B97F4A7C15 }
        mutating func next(_ a: Double, _ b: Double) -> Double { x = x &* 6364136223846793005 &+ 1442695040888963407; return a + Double(x >> 33) / Double(UInt64(1) << 31) * (b - a) } }

    /// Thirty days of history in a file of its own.
    static func store(first: Bool = false, helper withHelper: Bool = true) throws -> NetStore {
        let s = try NetStore(at: FileManager.default.temporaryDirectory.appendingPathComponent("pulse-sample-\(UUID().uuidString).sqlite3")), t = now.timeIntervalSince1970, last = Int(t) / 600, dayStart = Calendar.current.startOfDay(for: now), today = Int(dayStart.timeIntervalSince1970) / 600
        var all: [Int: [TrafficKey: Bytes]] = [:], r = Dice(5), seen: [String: AppSeen] = [:]
        func know(_ k: String, _ n: String, _ by: String? = nil) { seen[k] = AppSeen(id: AppID(key: k, name: n), path: k.hasPrefix("/") ? k : "", startedBy: by) }
        /// How much of a day's use falls in each step.
        func shape(_ k: String, _ h: Double, _ day: Int) -> Double {
            let work = Double(9) <= h && h < 18, we = [6, 7].contains((30 - day) % 7), v = r.next(0.4, 1.2)
            switch k { case teams: return we ? 0.001 : (10..<11 ~= h || 14..<15 ~= h || 16..<17 ~= h ? v : 0.0005); case claude: return (9..<18.5 ~= h ? v : 0.01) * (we ? 0.25 : 1); case spotify: return 9..<13 ~= h || 18..<20 ~= h ? v : 0; case node: return we ? 0 : (13..<15 ~= h || 16..<18 ~= h ? v : 0)
            case icloud: return day == 29 && 13.5..<14.34 ~= h ? 30 * r.next(0.9, 1.08) : v * (r.next(0, 1) < 0.3 ? 1 : 0.05); default: return v * (work ? 1 : 18..<23 ~= h ? 0.75 + (20..<21.6 ~= h ? 0.8 : 0) : 0.05) }
        }
        let who: [(String, [(String, Double)])] = [(teams, [("52.114.132.46", 0.8), ("52.113.194.132", 0.2)]), (node, [("140.82.112.4", 0.7), ("104.18.32.7", 0.3)]), (chrome, [("142.250.72.110", 0.6), ("142.250.189.14", 0.17), ("104.16.132.229", 0.12), ("54.239.1.1", 0.08), ("172.64.1.1", 0.02), ("151.101.1.1", 0.01)]), (claude, [("160.79.104.10", 0.9), ("104.16.132.229", 0.1)]), (icloud, [("17.248.193.12", 1)]), (spotify, [("35.186.224.25", 0.96), ("151.101.1.1", 0.04)]), (mail, [("142.250.189.14", 0.7), ("17.248.193.12", 0.3)])]
        let list = apps + small.enumerated().map { App(k: "/Applications/\($1).app", name: $1, maker: .company("\($1) Inc."), today: 30 - Double($0) * 2, month: 700 - Double($0) * 40, out: 0.3) }
        for a in list {
            know(a.k, a.name, a.by)
            for day in (first ? 29 : 0)..<30 {
                let from = today - (29 - day) * 144, to = day == 29 ? last : from + 143, steps = from...to, w = steps.map { shape(a.k, Double($0 - from) / 6, day) }, sum = w.reduce(0, +); guard sum > 0 else { continue }
                var mb = day == 29 ? a.today : (a.month - a.today) / 29 * r.next(0.6, 1.4); if a.k == icloud { mb = day == 11 ? 2900 : day == 29 ? a.today : 360 * r.next(0.7, 1.2) }
                for (i, st) in steps.enumerated() where w[i] > 0 && (!first || st > last - 16) {
                    let b = mb * 1e6 * w[i] / sum
                    for (ip, share) in who.first(where: { $0.0 == a.k })?.1 ?? [(["198.51.100.1", "198.51.100.2", "198.51.100.3", "3.80.1.1", "162.125.1.1"][abs(a.name.count) % 5], 1)] { if ip == "104.18.32.7", st < last - 2 { continue }; all[st, default: [:]][TrafficKey(app: a.k, remote: ip, link: a.k == teams || a.k == node ? "utun5" : "en0")] = Bytes(rx: UInt64(b * share * (1 - a.out)), tx: UInt64(b * share * a.out)) }
                }
            }
        }
        know(tm, "Time Machine"); for h in [2, 14] where !first { for k in 0..<4 { all[today + h * 6 + k, default: [:]][TrafficKey(app: tm, remote: "192.168.1.20", port: 445)] = Bytes(rx: 40_000_000, tx: 4_700_000_000) } }
        if withHelper, !first { know(helper, "PDF Tools Helper"); for (i, mb) in [118.0, 122].enumerated() { all[today + 19 + i, default: [:]][TrafficKey(app: helper, remote: "203.0.113.66")] = Bytes(rx: 500_000, tx: UInt64(mb * 1e6)) } }
        for one in all.sorted(by: { $0.key < $1.key }) { try s.save([one.key: one.value], apps: seen, way: { NetLinks.way($0.link, to: $0.remote, ways) }, now: now) }
        for (ip, q) in places { try s.set(q, ip: ip) }
        for a in list { try s.set(maker: a.maker, startedBy: a.by, app: a.k); try s.set(slot: a.slot, app: a.k) }
        try s.set(maker: .macOS, startedBy: nil, app: tm); try s.set(maker: .unsigned, startedBy: nil, app: helper); try s.set(ended: dayStart.addingTimeInterval(3 * 3600 + 31 * 60), app: helper)
        try s.age(first ? [:] : ["Google": 430, "Cloudflare": 430, "Microsoft": 430, "GitHub": 340, "Anthropic": 250, "Apple": 430, "Spotify": 395, "Studio NAS": 280, "Fastly": 36, "Dropbox": 275, "Amazon cloud": 395, "Cloudflare SG": 62], since: first ? now.addingTimeInterval(-9600) : now.addingTimeInterval(-430 * 86400), now: now, exact: withHelper && !first ? (helper, dayStart.addingTimeInterval(3 * 3600 + 12 * 60), dayStart.addingTimeInterval(3 * 3600 + 31 * 60)) : nil, fresh: (node, "104.18.32.7", now.addingTimeInterval(-820)))
        if !first {
            if withHelper { try s.note(NetEvent(kind: .newServer, app: helper, place: "203.0.113.66", remote: "203.0.113.66", at: dayStart.addingTimeInterval(3 * 3600 + 12 * 60), minutes: 19, bytes: 240_000_000, unknown: true)) }
            try s.note(NetEvent(kind: .moreThanUsual, app: icloud, place: "Apple", remote: "17.248.193.12", at: dayStart.addingTimeInterval(13.5 * 3600), minutes: 50, bytes: 1_100_000_000, times: 3)); try s.note(NetEvent(kind: .newPlace, app: node, place: "Cloudflare", remote: "104.18.32.7", at: now.addingTimeInterval(-820), bytes: 9))
            try s.note(NetEvent(kind: .newPlace, app: spotify, place: "Fastly", remote: "151.101.1.1", at: now.addingTimeInterval(-11 * 86400), bytes: 9)); try s.note(NetEvent(kind: .moreThanUsual, app: icloud, place: "Apple", remote: "17.248.193.12", at: now.addingTimeInterval(-18 * 86400), minutes: 90, bytes: 2_900_000_000, times: 8))
        }
        return s
    }

    /// A monitor showing one of the drawn states.
    static func fill(_ net: NetMonitor, _ state: String) {
        guard let s = try? store(first: state == "first", helper: state != "nohelper") else { return }
        let home = (lon: -93.3, lat: 41.6); guard var b = try? s.book(now: now) else { return }
        for (ip, q) in places where b.places[ip] == nil { b.places[ip] = q }
        for n in small where b.apps["/Applications/\(n).app"] == nil { b.apps["/Applications/\(n).app"] = NetApp(key: "/Applications/\(n).app", name: n) }
        b.apps[mail]?.name = "Mail"; var on = Dictionary(uniqueKeysWithValues: (apps.map(\.k) + small.map { "/Applications/\($0).app" } + [tm]).map { ($0, pid_t(100)) })
        switch state {
        case "loading": net.preview(now: now, live: nil, book: b, feed: .starting, home: home, store: s)
        case "failed": net.preview(now: now, live: nil, book: b, feed: .failed(lastGood: now.addingTimeInterval(-1120)), home: home, store: s)
        case "quiet": net.preview(now: now, live: live(quiet: true), book: b, running: on, home: home, store: s)
        case "odd": on[helper] = 101; b.apps[helper]?.ended = nil; if let i = b.events.firstIndex(where: { $0.app == helper }) { b.events[i].at = now.addingTimeInterval(-300) }; net.preview(now: now, live: live(odd: true), book: b, running: on, home: home, store: s)
        case "off": for k in b.places.keys where b.places[k]?.local != true { b.places[k] = NetPlace(name: k) }; net.preview(now: now, live: live(), book: b, running: on, lookups: .off, store: s)
        case "lookups": net.preview(now: now, live: live(), book: b, running: on, lookups: .failed(.notAuthorized), waiting: 2, lastWorked: Calendar.current.date(bySettingHour: 9, minute: 40, second: 0, of: now), home: home, store: s)
        default: net.preview(now: now, live: live(), book: b, running: on, home: home, store: s)
        }
    }
}

extension NetSampleData {
    static func file(_ path: String) -> NetAppFile {
        path == helper ? NetAppFile(exists: true, added: Calendar.current.startOfDay(for: Date()).addingTimeInterval(-19_200), starts: "Yes, when you log in") : NetAppFile(exists: path.hasPrefix("/"), added: Date().addingTimeInterval(-430 * 86400))
    }
    /// Opens Network activity in one of the drawn states.
    static func open(_ state: String, _ router: PulseRouter, _ s: PulseServices) async {
        let p = state.split(separator: ".").map(String.init), view = p[0], data = p.count > 1 ? p[1] : ""
        router.page = .settings; try? await Task.sleep(for: .milliseconds(80))
        fill(s.net, data); s.networkInfo.objectWillChange.send()
        func pick(_ k: NetPick) { router.kept["net.picked"] = AnyHashable(NetPick?.some(k)) }
        router.kept = [:]; router.net = NetWhere()
        switch view {
        case "app": pick(.app(chrome))
        case "place": pick(.place("Cloudflare"))
        case "vpn": pick(.way(vpn))
        case "wifi": pick(.way(wifi))
        case "moreapps": pick(.moreApps)
        case "moreplaces": pick(.morePlaces)
        case "helper": pick(.app(helper))
        case "replay": router.kept["net.minute"] = AnyHashable(Int?.some(22))
        case "search": router.kept["net.query"] = AnyHashable("google")
        case "map": router.net.tab = .map
        case "mapplace": router.net.tab = .map; router.net.spot = "203.0.113.66"
        case "mapnow": router.net.tab = .map; router.kept["net.range"] = AnyHashable(NetMapRange.now)
        case "flat": router.net.tab = .map; router.kept["net.flat"] = AnyHashable(true)
        case "flatplace": router.net.tab = .map; router.kept["net.flat"] = AnyHashable(true); router.net.spot = "Microsoft"
        case "history": router.net.tab = .history
        case "historyheld": router.net.tab = .history; router.kept["net.held"] = AnyHashable(Int?.some(73))
        case "week": router.net.tab = .history; router.kept["net.length"] = AnyHashable(NetSpan.Length.week)
        case "month": router.net.tab = .history; router.kept["net.length"] = AnyHashable(NetSpan.Length.month)
        case "apps": router.net.tab = .apps
        case "apppage": router.net.app = chrome; router.net.appName = "Google Chrome"
        case "helperpage": router.net.app = helper; router.net.appName = "PDF Tools Helper"
        case "helperview": router.net.app = helper; router.net.appName = "PDF Tools Helper"; router.kept["view"] = AnyHashable(NetAppPage.Tab.overview)
        case "helpermore": router.net.app = helper; router.net.appName = "PDF Tools Helper"; router.kept["view"] = AnyHashable(NetAppPage.Tab.more)
        case "nodepage": router.net.app = node; router.net.appName = "node"
        case "nodeday": router.net.app = node; router.net.appName = "node"; router.kept["net.app.range"] = AnyHashable(NetSpan.Length?.some(.day))
        case "nodeweek": router.net.app = node; router.net.appName = "node"; router.kept["net.app.range"] = AnyHashable(NetSpan.Length?.some(.week))
        case "nodehour": router.net.app = node; router.net.appName = "node"; router.kept["net.app.range"] = AnyHashable(NetSpan.Length?.some(.hour))
        case "tmpage": router.net.app = tm; router.net.appName = "Time Machine"
        case "inspect": router.inspect = PreviewFakes.app(s)
        case "badplace": router.net.app = helper; router.net.appName = "PDF Tools Helper"; router.open(.activity) { $0.net.place = "203.0.113.66" }
        case "goodplace": router.net.place = "Google"
        case "cityplace": router.net.place = "California, US"
        case "localplace": router.net.place = "Studio NAS"
        default: break
        }
        router.page = .activity
    }
}

extension NetStore {
    /// Makes samples as old as they should look.
    func age(_ days: [String: Double], since: Date, now: Date, exact: (String, Date, Date)?, fresh: (String, String, Date)) throws {
        for (n, d) in days { try sample("UPDATE pairs SET first = ? WHERE addr IN (SELECT id FROM addrs WHERE name = ?)", now.addingTimeInterval(-d * 86400).timeIntervalSince1970, n) }
        try sample("UPDATE facts SET value = ? WHERE key = 'since'", since.timeIntervalSince1970)
        if !days.isEmpty { try sample("UPDATE pairs SET first = ? WHERE app = (SELECT id FROM apps WHERE key = ?) AND addr = (SELECT id FROM addrs WHERE ip = ?)", fresh.2.timeIntervalSince1970, fresh.0, fresh.1) }
        if let (k, a, b) = exact { try sample("UPDATE pairs SET first = ?, last = ? WHERE app = (SELECT id FROM apps WHERE key = ?)", a.timeIntervalSince1970, b.timeIntervalSince1970, k); try sample("UPDATE apps SET first = ?, last = ? WHERE key = ?", a.timeIntervalSince1970, b.timeIntervalSince1970, k) }
    }
}
#endif
