import AIModel
import Foundation

/// What the network pages say, worked out by plain functions.
enum NetFacts {
    // MARK: Numbers

    /// "1.2 MB/s", "210 KB/s", "0"
    static func rate(_ v: UInt64) -> String { v >= 999_500 ? String(format: "%.1f MB/s", Double(v) / 1e6) : v >= 500 ? "\(Int((Double(v) / 1000).rounded())) KB/s" : v > 0 ? "<1 KB/s" : "0" }
    static func size(_ v: UInt64) -> String { AIFacts.size(v) }
    static func amount(_ v: UInt64) -> String { v < 950_000 && v > 0 ? "<1 MB" : v == 0 ? "0" : AIFacts.size(v) }
    /// "1.1 million", for nothing smaller than a kilobyte.
    static func total(_ all: some Sequence<NetUse>) -> Bytes { all.reduce(into: Bytes()) { $0.add($1.bytes) } }

    /// "14 months ago", "yesterday", "8 min ago", "now".
    static func ago(_ d: Date?, now: Date = Date()) -> String {
        guard let d else { return "" }; let s = now.timeIntervalSince(d), days = Int(s / 86400)
        if s < 90 { return "Now" }; if s < 3600 { return "\(Int(s / 60)) min ago" }
        if Calendar.current.isDate(d, inSameDayAs: now) { let h = Int(s / 3600); return h == 1 ? "1 hour ago" : "\(h) hours ago" }
        if Calendar.current.isDateInYesterday(d), Calendar.current.isDateInToday(now) || days < 2 { return "Yesterday" }
        if days < 14 { return "\(max(2, days)) days ago" }; if days < 60 { return "\(days / 7) weeks ago" }
        return "\(days / 30) months ago"
    }
    /// "14 months", "3 days", "2 hr": how long something has been known.
    static func span(_ d: Date, now: Date) -> String {
        let s = max(0, now.timeIntervalSince(d)), days = Int(s / 86400)
        return days >= 60 ? "\(days / 30) months" : days >= 14 ? "\(days / 7) weeks" : days >= 1 ? NetText.count(days, "day", "days") : s < 60 ? "Now" : NetText.span(s)
    }
    static func since(_ d: Date?, now: Date = Date()) -> String { d.map { Calendar.current.isDate($0, inSameDayAs: now) ? "Today, \(NetText.clock($0))" : ago($0, now: now) } ?? "" }

    // MARK: Names

    /// The thing to check a signature on: the app, not one file inside it.
    static func file(_ path: String) -> String { path.range(of: ".app/").map { String(path[..<$0.lowerBound]) + ".app" } ?? path }

    static func shortCompany(_ c: String) -> String {
        var s = c
        for end in [", Inc.", " Inc.", " Inc", ", LLC", " LLC", " Corporation", " Corp.", " Corp", " GmbH", " Ltd.", " Ltd", ", PBC", " PBC", " AB", " S.A.", " B.V.", " Limited", ", L.L.C."] where s.hasSuffix(end) { s = String(s.dropLast(end.count)) }
        return s
    }
    static func maker(_ a: NetApp, short: Bool = false) -> String {
        let made: String
        switch a.maker {
        case .unchecked: made = a.key.hasPrefix("macos:") ? "Part of macOS" : ""
        case .macOS: made = "Part of macOS"
        case .apple: made = "Apple, signed"
        case .store: made = "From the App Store"
        case .company(let c): made = a.startedBy == nil ? "\(shortCompany(c)), signed" : "signed"
        case .unnamed: made = "no known maker"
        case .unsigned: made = "not signed"
        case .unknown: made = "maker unknown"
        }
        if let s = a.startedBy, a.maker != .macOS { return made.isEmpty || short ? "Started by \(s)" : "Started by \(s), \(made)" }
        return a.maker == .unsigned ? "Maker unknown, not signed" : made.prefix(1).uppercased() + made.dropFirst()
    }

    static func country(_ p: NetPlace) -> String { p.code == "US" ? "US" : p.country ?? p.code ?? "" }
    /// "Dublin, Ireland", "San Francisco, US". Empty when that is not known.
    static func whereIs(_ p: NetPlace) -> String {
        if p.local { return "On your local network" }
        return [p.city ?? (p.code == "US" ? p.region : nil), country(p)].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: ", ")
    }

    static func place(_ ip: String, _ n: Place, _ g: GeoInfo?, old: NetPlace?) -> NetPlace {
        var p = NetPlace(name: n.name, sure: n.sure); p.fine = old?.fine ?? false; p.host = old?.host; p.flagged = n.flagged
        if let g {
            p.city = g.city; p.region = g.region; p.country = g.countryName ?? n.country; p.code = g.countryCode; p.org = g.asnOrg ?? g.isp; p.rented = g.isDatacenter || g.isCloud; p.checked = true
            if let la = g.latitude, let lo = g.longitude, abs(la) > 0.01 || abs(lo) > 0.01 { p.lat = la; p.lon = lo }
            p.flagged = p.flagged || g.isKnownAttacker || g.isKnownAbuser || g.isThreat
        } else if let o = old, o.checked { p.city = o.city; p.region = o.region; p.country = o.country; p.code = o.code; p.org = o.org; p.rented = o.rented; p.checked = true; p.lat = o.lat; p.lon = o.lon; p.flagged = p.flagged || o.flagged }
        else { p.country = n.country }
        return p
    }
    /// Somebody answers for this address. A rented server could be anyone's.
    static func isKnown(_ p: NetPlace) -> Bool { p.fine || p.local || !p.flagged && (p.sure == .service || p.sure == .cloud || p.sure == .company && !p.rented) }

    static func port(_ n: Int) -> String {
        switch n { case 443: "Web, secure"; case 80: "Web, not secure"; case 22: "Remote login"; case 53: "Name lookup"; case 853: "Name lookup, secure"; case 445, 139: "File sharing"; case 548: "Apple file sharing"; case 993, 143: "Mail"; case 465, 587, 25: "Sending mail"
        case 5223: "Push notifications"; case 123: "Clock"; case 3478...3481, 19302...19309: "Calls"; case 5900: "Screen sharing"; case 0: "Many"; default: "Port \(n)" }
    }

    // MARK: Colors

    /// The five busiest apps each have a color, and keep it for as long as they
    /// are still among the busy ones.
    static func slots(_ b: NetBook) -> [String: Int?] {
        let use = b.days.mapValues { $0.reduce(UInt64(0)) { $0 + $1.total } }.filter { $0.value > 0 && b.apps[$0.key] != nil }.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map(\.key)
        var out: [String: Int?] = [:], taken: [Int: String] = [:]; let still = Set(use.prefix(10))
        for a in b.apps.values.sorted(by: { $0.key < $1.key }) { if let s = a.slot { if still.contains(a.key), taken[s] == nil { taken[s] = a.key } else { out[a.key] = .some(nil) } } }
        for k in use.prefix(5) where !taken.values.contains(k) { if let free = (0..<5).first(where: { taken[$0] == nil }) { taken[free] = k; out[k] = free } }
        return out
    }
}

/// What counts as out of the ordinary.
enum NetRules {
    static let learning: TimeInterval = 3 * 86400, bigSend: UInt64 = 50_000_000, muchToday: UInt64 = 200_000_000
    private static let browsers = ["Google Chrome", "Safari", "Firefox", "Arc", "Brave Browser", "Microsoft Edge", "Opera", "Vivaldi", "Orion", "DuckDuckGo", "Zen", "Comet", "Dia", "ChatGPT Atlas"]
    static func isBrowser(_ a: NetApp) -> Bool { browsers.contains(a.name) || a.path.contains("Chromium") }

    static func find(_ b: NetBook, pairs: [NetUse], day: [NetUse], now: Date, steps: (String) -> [NetCell]) -> [NetEvent] {
        guard let since = b.since else { return [] }
        var out: [NetEvent] = []; let watched = now.timeIntervalSince(since)
        // Addresses change all the time. A place with a name is known by its name.
        struct Seen { var first: Date, last: Date, apps: Set<String> }
        func key(_ ip: String) -> String { b.place(ip).name }
        var seen: [String: Seen] = [:], own: [String: [String: Date]] = [:]
        for p in pairs { guard let f = p.first, let l = p.last else { continue }; let k = key(p.remote); if var s = seen[k] { s.first = min(s.first, f); s.last = max(s.last, l); s.apps.insert(p.app); seen[k] = s } else { seen[k] = Seen(first: f, last: l, apps: [p.app]) }
            own[p.app, default: [:]][k] = min(own[p.app]?[k] ?? f, f) }

        for (app, uses) in Dictionary(grouping: day.filter({ !$0.remote.isEmpty && $0.way.kind != .local && !b.place($0.remote).local }), by: \.app) {
            guard let a = b.apps[app] else { continue }
            let places = Dictionary(grouping: uses) { key($0.remote) }; var told: Set<String> = []
            for (k, list) in places {
                let sum = NetFacts.total(list), most = list.max { $0.bytes.tx < $1.bytes.tx }!, p = b.place(most.remote); guard let s = seen[k], !p.fine else { continue }
                guard now.timeIntervalSince(s.first) < 86400, s.apps.count == 1, sum.tx >= bigSend, watched > 86400 || p.flagged else { continue }
                told.insert(k); out.append(NetEvent(kind: .newServer, app: app, place: k, remote: most.remote, at: s.first, minutes: max(1, Int(s.last.timeIntervalSince(s.first) / 60)), bytes: sum.tx, unknown: !NetFacts.isKnown(p)))
            }
            // Much more than this app sends on other days.
            let before = (b.days[app] ?? []).dropLast(), full = min(before.count, Int(now.timeIntervalSince(max(a.first, since)) / 86400)), usual = before.suffix(max(1, full)).reduce(UInt64(0)) { $0 + $1.tx } / UInt64(max(1, full)), today = b.days[app]?.last?.tx ?? 0
            if full >= 5, today >= muchToday, usual > 0, today / usual >= 3, let (k, list) = places.max(by: { NetFacts.total($0.value).tx < NetFacts.total($1.value).tx }), !told.contains(k) {
                let cells = steps(app).filter { $0.kind != .local }, top = cells.map(\.bytes.tx).max() ?? 0, big = cells.filter { $0.bytes.tx > top / 4 }, p = b.place(list.max { $0.bytes.tx < $1.bytes.tx }!.remote)
                out.append(NetEvent(kind: .moreThanUsual, app: app, place: k, remote: list.max { $0.bytes.tx < $1.bytes.tx }!.remote, at: big.map(\.at).min().map { NetSpan.make(.day, now: now).start($0) } ?? now, minutes: max(1, big.count) * 10, bytes: today, times: Double(today) / Double(usual), unknown: !NetFacts.isKnown(p)))
            }
            // A browser goes everywhere, and so does macOS.
            guard watched > learning, now.timeIntervalSince(a.first) > learning, !isBrowser(a), a.maker != .macOS, !a.key.hasPrefix("macos:") else { continue }
            let new = places.filter { k, list in !told.contains(k) && b.place(list[0].remote).sure != .unknown && (own[app]?[k]).map { now.timeIntervalSince($0) < 86400 } == true }
            if let (k, list) = new.max(by: { NetFacts.total($0.value).total < NetFacts.total($1.value).total }) {
                let most = list.max { $0.bytes.total < $1.bytes.total }!; out.append(NetEvent(kind: .newPlace, app: app, place: k, remote: most.remote, at: own[app]![k]!, bytes: NetFacts.total(list).total))
            }
        }
        return out
    }
}
