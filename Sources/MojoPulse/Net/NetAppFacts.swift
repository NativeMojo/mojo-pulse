import AIModel
import Foundation

/// What one app moved in one hour.
struct NetHour: Equatable, Sendable { var at: Date, local: Bool, bytes: Bytes }

/// What is saved about one app, read when its page opens.
struct NetAppHistory: Equatable, Sendable {
    var hours: [NetHour] = [], uses: [NetUse] = []
    /// A VPN was in use when the app did something unusual, and it went around it.
    var vpn = false
    /// An app that never leaves the local network is counted there.
    var localOnly: Bool { !uses.isEmpty && !uses.contains { $0.way.kind != .local } }
    var counted: [NetHour] { localOnly ? hours : hours.filter { !$0.local } }
}

/// One app's use in equal parts of time, in above the line and out below it.
struct NetUseBars: Equatable {
    var ins: [UInt64], outs: [UInt64], ticks: [(at: Int, text: String)], unit: String
    /// What it moves in an ordinary part like these.
    var usual: Bytes?, note = "", odd: Set<Int> = []
    /// The value the scale ends at.
    var top: Double {
        let most = Double(max(ins.max() ?? 0, outs.max() ?? 0, usual?.rx ?? 0, usual?.tx ?? 0)); guard most > 0 else { return 1_000_000 }
        let p = pow(10, floor(log10(most))); return (([1, 1.2, 1.6, 2, 2.4, 3, 4, 5, 6, 8, 10] as [Double]).first { $0 * p >= most * 0.999 } ?? 10) * p
    }
    static func == (a: Self, b: Self) -> Bool { a.ins == b.ins && a.outs == b.outs && a.unit == b.unit && a.usual == b.usual && a.note == b.note && a.odd == b.odd && a.ticks.map(\.at) == b.ticks.map(\.at) && a.ticks.map(\.text) == b.ticks.map(\.text) }

    static func make(_ l: NetSpan.Length, _ hours: [NetHour], minutes: [Bytes] = [], app first: Date?, since: Date?, event: NetEvent? = nil, now: Date, calendar c: Calendar = .current) -> NetUseBars {
        let today = c.startOfDay(for: now); var starts: [Date], step: TimeInterval, ticks: [(Int, String)] = [], unit: String
        switch l {
        case .hour: let last = (now.timeIntervalSince1970 / 60).rounded(.down) * 60; step = 60; starts = (0..<60).map { Date(timeIntervalSince1970: last - Double(59 - $0) * 60) }; unit = "a minute"; ticks = [(0, "1 hour ago"), (29, "30 min ago"), (59, "Now")]
        case .day: let last = (now.timeIntervalSince1970 / 3600).rounded(.down) * 3600; step = 3600; starts = (0..<24).map { Date(timeIntervalSince1970: last - Double(23 - $0) * 3600) }; unit = "an hour"; ticks = [0, 6, 12, 18].map { ($0, NetHistory.hour(starts[$0])) } + [(23, "Now")]
        case .week:
            step = 10800; let last = today.addingTimeInterval((now.timeIntervalSince(today) / step).rounded(.down) * step); starts = (0..<56).map { last.addingTimeInterval(-Double(55 - $0) * 10800) }; unit = "in 3 hr"
            for i in 0..<52 where c.component(.hour, from: starts[i]) < 3 { ticks.append((i, starts[i].formatted(.dateTime.weekday(.abbreviated)))) }; ticks.append((55, "Now"))
        case .month: step = 86400; starts = NetSpan.days(30, now: now, calendar: c); unit = "a day"; ticks = [0, 7, 14, 21].map { ($0, NetFacts.day(starts[$0])) } + [(29, "Today")]
        }
        var ins = Array(repeating: UInt64(0), count: starts.count), outs = ins
        if l == .hour { for (i, m) in minutes.suffix(60).enumerated() { ins[i] = m.rx; outs[i] = m.tx } } else {
            for h in hours { let t = h.at.addingTimeInterval(1800); if t >= starts[0], let i = starts.lastIndex(where: { $0 <= t }) { ins[i] += h.bytes.rx; outs[i] += h.bytes.tx } }
        }
        var b = NetUseBars(ins: ins, outs: outs, ticks: ticks, unit: unit)
        let from = max(first ?? .distantPast, since ?? .distantPast), new = event?.kind == .newServer && first.map { abs($0.timeIntervalSince(event!.at)) < 1800 } == true
        if l != .hour {
            b.usual = new ? nil : usual(l, hours, from: from, now: now, calendar: c)
            b.note = b.usual != nil ? "Shaded: its usual amount" : new ? "Its usual amount: none" : "Its usual amount is not known yet"
        }
        if let e = event, e.needsLook {
            let end = e.at.addingTimeInterval(Double(e.minutes) * 60)
            for i in starts.indices where outs[i] > 0 && starts[i] <= end && starts[i].addingTimeInterval(step) > e.at { b.odd.insert(i) }
        }
        return b
    }

    /// A day counts whole, also when nothing was used. For parts of a day only
    /// the ones it was used in count: nothing at night says nothing about noon.
    static func usual(_ l: NetSpan.Length, _ hours: [NetHour], from: Date, now: Date, calendar c: Calendar = .current) -> Bytes? {
        let today = c.startOfDay(for: now), before = hours.filter { $0.at < today && $0.bytes.total > 0 }, days = NetSpan.days(30, now: now, calendar: c).dropLast().filter { $0 >= c.startOfDay(for: from) }
        guard days.count >= 3, Set(before.map { c.startOfDay(for: $0.at) }).count >= 2 else { return nil }
        let all = before.reduce(into: Bytes()) { $0.add($1.bytes) }
        let parts: Int = switch l { case .month: days.count; case .week: Set(before.map { Int($0.at.timeIntervalSince(c.startOfDay(for: $0.at)) / 10800) + Int(c.startOfDay(for: $0.at).timeIntervalSince1970) }).count; default: Set(before.map(\.at)).count }
        return Bytes(rx: all.rx / UInt64(max(1, parts)), tx: all.tx / UInt64(max(1, parts)))
    }
}

/// One of the four numbers at the top.
struct NetTile: Equatable, Identifiable { var label: String, value: String, sub = "", warn = false; var id: String { label } }

/// A place an app used, or an app that used a place.
struct NetPartner: Equatable, Identifiable {
    var id: String, remote: String
    var bytes = Bytes()
    var first: Date?, last: Date?
    var ways: Set<NetWay> = [], remotes: Set<String> = []
}

/// What one app's page and one place's page say.
enum NetAppFacts {
    static func partners(_ uses: [NetUse], by key: (NetUse) -> String) -> [NetPartner] {
        var out: [String: (NetPartner, UInt64)] = [:]
        for u in uses {
            let k = key(u); var (p, most) = out[k] ?? (NetPartner(id: k, remote: u.remote), 0)
            p.bytes.add(u.bytes); p.ways.insert(u.way); p.remotes.insert(u.remote); if u.bytes.total > most { p.remote = u.remote; most = u.bytes.total }
            if let f = u.first { p.first = min(p.first ?? f, f) }; if let l = u.last { p.last = max(p.last ?? l, l) }
            out[k] = (p, most)
        }
        return out.values.map(\.0).sorted { ($1.bytes.total, $0.id) < ($0.bytes.total, $1.id) }
    }

    /// "All last night", when that is the only time anything moved.
    static func only(_ first: Date?, _ last: Date?, now: Date) -> String? {
        guard let f = first, let l = last else { return nil }
        if NetFacts.lastNight(f, now: now), NetFacts.lastNight(l, now: now) { return "last night" }
        return Calendar.current.isDate(f, inSameDayAs: now) ? "today" : nil
    }

    // MARK: The numbers

    /// What it had used by this time on an ordinary day: the same part of each day before this one.
    static func usualByNow(_ h: NetAppHistory, _ b: NetBook, _ a: NetApp?, now: Date) -> UInt64? {
        let c = Calendar.current, today = c.startOfDay(for: now), past = now.timeIntervalSince(today), from = max(a?.first ?? .distantPast, b.since ?? .distantPast)
        let before = NetSpan.days(30, now: now).dropLast().filter { $0 >= c.startOfDay(for: from).addingTimeInterval(1) }; guard before.count >= 3 else { return nil }
        return before.reduce(UInt64(0)) { n, d in h.counted.reduce(n) { $1.at >= d && $1.at < d.addingTimeInterval(past) ? $0 + $1.bytes.total : $0 } } / UInt64(before.count)
    }
    /// More than twice that, by an amount worth saying.
    static func busier(_ h: NetAppHistory, _ b: NetBook, _ a: NetApp?, now: Date) -> Bool {
        guard let usual = usualByNow(h, b, a, now: now) else { return false }
        let today = Calendar.current.startOfDay(for: now), n = h.counted.reduce(UInt64(0)) { $1.at >= today ? $0 + $1.bytes.total : $0 }
        return n > usual * 2 && n > usual + 50_000_000
    }

    static func tiles(_ a: NetApp?, _ h: NetAppHistory, _ b: NetBook, now: Date, running: Bool, open: Int, event: NetEvent?) -> [NetTile] {
        let c = Calendar.current, today = c.startOfDay(for: now), days = NetSpan.days(30, now: now), hours = h.counted, odd = event?.needsLook == true
        func sum(_ x: some Sequence<NetHour>) -> UInt64 { x.reduce(0) { $0 + $1.bytes.total } }
        let all = sum(hours), now24 = sum(hours.filter { $0.at >= today }), from = max(a?.first ?? .distantPast, b.since ?? .distantPast), first = partners(h.uses) { b.place($0.remote).name }
        let state = running ? NetTile(label: "Right now", value: "", sub: open == 0 ? "No open connections" : NetText.count(open, "open connection", "open connections"))
            : NetTile(label: "Right now", value: "Not running", sub: a?.ended.map { "Quit \(c.isDate($0, inSameDayAs: now) ? "at \(NetText.clock($0))" : NetFacts.day($0))" } ?? a.map { "Last used \(NetFacts.ago($0.last, now: now).lowercasedFirst)" } ?? "")
        let new = from >= today, usual = usualByNow(h, b, a, now: now)
        let day = NetTile(label: "Today", value: NetFacts.amount(now24), sub: usual.map { $0 == 0 && now24 > 0 ? "Usual by now: nothing" : "Usual by now: \(NetFacts.amount($0))" } ?? (new && (b.since ?? .distantPast) < today ? "Usual: nothing" : "Too new to compare"), warn: odd && new)
        let best = days.max { x, y in sum(hours.filter { c.isDate($0.at, inSameDayAs: x) }) < sum(hours.filter { c.isDate($0.at, inSameDayAs: y) }) }
        let lone = only(first.compactMap(\.first).min(), a?.last, now: now)
        let month = NetTile(label: "Past 30 days", value: NetFacts.amount(all), sub: all == 0 ? "" : lone.map { "All of it \($0)" } ?? best.map { c.isDate($0, inSameDayAs: now) ? "Busiest day: today" : "Most on \(NetFacts.day($0))" } ?? "", warn: odd && lone != nil)
        let week = first.filter { $0.first.map { now.timeIntervalSince($0) < 7 * 86400 } == true }.count, old = b.since.map { now.timeIntervalSince($0) > 7 * 86400 } == true
        let places = NetTile(label: "Places", value: "\(first.count)", sub: first.isEmpty ? "" : first.allSatisfy { $0.first.map { c.isDate($0, inSameDayAs: now) } == true } ? "New today" : !old ? "So far" : week == 0 ? "None new this week" : "\(week) new this week", warn: odd && event?.kind == .newServer)
        return [state, day, month, places]
    }

    // MARK: The answer

    struct Answer: Equatable { var tone: PKTone, icon: String, title: String, text: String, check = false
        static func == (a: Self, b: Self) -> Bool { a.title == b.title && a.text == b.text && a.check == b.check && a.icon == b.icon } }

    static func answer(_ a: NetApp?, _ h: NetAppHistory, _ b: NetBook, now: Date, event e: NetEvent?) -> Answer {
        let flagged = Set(h.uses.map(\.remote)).filter { b.place($0).flagged && !b.place($0).fine }, c = Calendar.current
        var why: [String] = []
        if let e, e.needsLook {
            let when = now.timeIntervalSince(e.at) < 86400 ? "at \(NetText.clock(e.at))" : "on \(NetFacts.day(e.at))"
            why.append(e.kind == .newServer ? "It sent \(NetFacts.size(e.bytes)) to a server no app here has used, \(when)." : "It sent \(NetFacts.size(e.bytes)), \(Int(e.times.rounded())) times its usual amount, to a server nothing is known about.")
            if let f = a?.first, abs(f.timeIntervalSince(e.at)) < 1800, (b.since ?? f) < c.startOfDay(for: f) { why.append("Before \(NetFacts.lastNight(f, now: now) ? "last night" : c.isDate(f, inSameDayAs: now) ? "today" : "then") it had never used the internet.") }
        }
        if let ip = flagged.sorted().first { why.append("It used \(b.place(ip).name == ip ? ip : "\(b.place(ip).name) (\(ip))"), which has been reported for attacks or abuse.") }
        if !why.isEmpty { return Answer(tone: flagged.isEmpty ? .watch : .serious, icon: "shield", title: why.count == 1 ? "One thing is unusual" : why.count == 2 ? "Two things are unusual" : "Three things are unusual", text: why.joined(separator: " "), check: true) }
        guard !h.uses.isEmpty else { return Answer(tone: .neutral, icon: "globe", title: "Nothing here yet", text: "Pulse has not seen this app use the network.") }
        if let e, !e.done, now.timeIntervalSince(e.at) < 86400 {
            if e.kind == .moreThanUsual { return Answer(tone: .ok, icon: "checkmark", title: "More than usual, to a known place", text: "It sent \(NetFacts.size(e.bytes)) to \(e.place), \(Int(e.times.rounded())) times its usual amount.") }
            return Answer(tone: .ok, icon: "checkmark", title: "One new place", text: "It used \(e.place) for the first time \(NetFacts.lastNight(e.at, now: now) ? "last night" : c.isDate(e.at, inSameDayAs: now) ? "today" : "yesterday").")
        }
        guard let s = b.since, now.timeIntervalSince(max(s, a?.first ?? s)) > NetRules.learning else { return Answer(tone: .neutral, icon: "info.circle", title: "Too early to say what is usual", text: "Pulse needs about three days of history first. Nothing it used so far has been reported.") }
        if h.localOnly { return Answer(tone: .ok, icon: "checkmark", title: "Nothing unusual", text: "It only used your local network. Nothing went out to the internet.") }
        return Answer(tone: .ok, icon: "checkmark", title: "Nothing unusual", text: busier(h, b, a, now: now) ? "It is using its usual places. It has used more than it usually does by now." : "It is using its usual places, and about its usual amount.")
    }

    // MARK: What it did

    struct Step: Equatable, Identifiable { var id: Int, at: Date, title: String, sub: String, odd: Bool }
    /// The story of something unusual, in the order it happened.
    static func story(_ a: NetApp?, _ h: NetAppHistory, event e: NetEvent, running: Bool, now: Date) -> [Step] {
        guard e.kind == .newServer else { return [] }
        let u = h.uses.filter { $0.remote == e.remote }.max { $0.bytes.total < $1.bytes.total }, first = a.map { abs($0.first.timeIntervalSince(e.at)) < 1800 } == true
        let way = u.map { $0.way.kind == .direct && h.vpn ? ", on \($0.way.name), not the VPN" : $0.way.kind == .vpn ? ", through \($0.way.name)" : ", on \($0.way.name)" } ?? "", secure = [443, 853, 993, 22].contains(u?.port ?? 0)
        var out = [Step(id: 0, at: e.at, title: first ? "Used the internet for the first time" : "Reached a server nothing here had used", sub: "Opened a \(secure ? "secure " : "")connection to \(e.remote)\(way)", odd: true),
                   Step(id: 1, at: e.at, title: "Started sending", sub: "\(NetFacts.size(e.bytes)) in \(e.minutes < 90 ? NetText.count(e.minutes, "minute", "minutes") : AIFacts.span(Double(e.minutes) * 60))", odd: true)]
        guard let l = u?.last, now.timeIntervalSince(l) > 180 else { return out }
        if let q = a?.ended, !running, q.timeIntervalSince(l) < 300 { out.append(Step(id: 2, at: q, title: "Closed the connection and quit", sub: "It has not run since", odd: false)) }
        else { out.append(Step(id: 2, at: l, title: "Closed the connection", sub: "It has not used that server since", odd: false)); if let q = a?.ended, !running { out.append(Step(id: 3, at: q, title: "Quit", sub: "It has not run since", odd: false)) } }
        return out
    }
    static func time(_ d: Date, now: Date) -> String { now.timeIntervalSince(d) < 86400 ? NetText.clock(d) : NetFacts.day(d) }

    // MARK: Words

    static func wayOut(_ w: Set<NetWay>, vpn: Bool = false) -> String {
        let v = w.first { $0.kind == .vpn }, d = w.first { $0.kind == .direct }
        if let v, let d { return "\(v.name) and \(d.name)" }; if let v { return v.name }; if let d { return vpn ? "\(d.name), not the VPN" : d.name }
        return w.isEmpty ? "" : "Local network"
    }
    /// "Last night", "2 hours ago", "Dec 5"
    static func seen(_ d: Date?, now: Date, live: Bool = false) -> String {
        guard let d else { return "" }; if live || now.timeIntervalSince(d) < 700 { return "Now" }
        return NetFacts.lastNight(d, now: now) ? "Last night" : NetFacts.ago(d, now: now)
    }
    /// "3:12 AM to 3:31 AM", "Dec 5 to now"
    static func when(_ p: NetPartner, now: Date, live: Bool = false) -> String {
        guard let f = p.first, let l = p.last else { return "" }; let c = Calendar.current
        func day(_ d: Date) -> String { c.isDate(d, inSameDayAs: now) ? "today" : c.isDate(d, equalTo: now, toGranularity: .year) || now.timeIntervalSince(d) < 200 * 86400 ? NetFacts.day(d) : d.formatted(.dateTime.month(.abbreviated).year()) }
        let on = live || now.timeIntervalSince(l) < 700
        if now.timeIntervalSince(f) < 86400 { return on ? "\(NetText.clock(f)) to now" : NetText.clock(f) == NetText.clock(l) ? NetText.clock(f) : "\(NetText.clock(f)) to \(NetText.clock(l))" }
        return on ? "\(day(f)) to now" : day(f) == day(l) ? day(f) : "\(day(f)) to \(day(l))"
    }
    static func port(_ all: Set<Int>) -> String {
        let s = all.filter { $0 > 0 }.sorted { ($0 == 443 ? 0 : $0) < ($1 == 443 ? 0 : $1) }; guard let p = s.first else { return "Many" }
        let says: String? = switch p { case 443, 853, 993: "secure"; case 80: "not secure"; case 22: "remote login"; case 53: "name lookup"; case 445, 139: "file sharing"; default: nil }
        return "\(p)" + (says.map { ", \($0)" } ?? "") + (s.count > 1 ? ", and \(s.count - 1) more" : "")
    }

    // MARK: A place

    /// Every address behind a name. A name on the map is a city or a state.
    static func addresses(_ name: String, _ b: NetBook) -> [String] {
        let own = b.places.filter { $0.value.name == name || $0.key == name }.map(\.key); if !own.isEmpty { return own.sorted() }
        return b.places.filter { !$0.value.local && NetSpot.title($0.value) == name }.map(\.key).sorted()
    }
    static func answer(place name: String, _ all: [NetPlace], lookups: NetMonitor.Lookups) -> Answer {
        let one = all.count == 1, it = one ? "this address" : "this place"
        if all.contains(where: { $0.flagged && !$0.fine }) { return Answer(tone: .serious, icon: "shield", title: one ? "This address has been reported" : "An address here has been reported", text: "Others reported it for attacks or abuse. Find out which app used it, and why.") }
        if all.allSatisfy(\.local) { return Answer(tone: .ok, icon: "laptopcomputer.and.iphone", title: "On your local network", text: "What goes here does not leave your network.") }
        let strange = all.filter { !NetFacts.isKnown($0) }
        if !strange.isEmpty, strange.allSatisfy({ !$0.checked && $0.sure == .unknown }) {
            return Answer(tone: .neutral, icon: "globe", title: "Pulse has not looked up \(it)", text: lookups == .off ? "Looking up addresses is off. You can turn it on in Settings, under Network." : "It will try again while it is in use. Check again asks now.")
        }
        if strange.count == all.count { return Answer(tone: .watch, icon: "globe", title: "Nothing is known about \(it)", text: "It is not on any list of bad addresses, but no name, company or other app points to it.") }
        if all.contains(where: \.fine) { return Answer(tone: .ok, icon: "checkmark", title: "Not a problem", text: "You told Pulse this one is fine, so it is no longer pointed out.") }
        return Answer(tone: .ok, icon: "checkmark", title: "A known place", text: all.contains { $0.checked } ? "Pulse knows who runs it, and it is not on any list of bad addresses." : "Pulse knows who runs it.")
    }
    static func placeTiles(_ apps: [NetPartner], _ b: NetBook, first: Date?, warn: Bool, now: Date) -> [NetTile] {
        let sum = apps.reduce(into: Bytes()) { $0.add($1.bytes) }, lone = only(apps.compactMap(\.first).min(), apps.compactMap(\.last).max(), now: now), today = first.map { Calendar.current.isDate($0, inSameDayAs: now) } == true
        return [NetTile(label: "Sent there", value: NetFacts.amount(sum.tx), sub: lone.map { "All \($0)" } ?? "Past 30 days", warn: warn && lone != nil),
                NetTile(label: "Came back", value: NetFacts.amount(sum.rx), sub: lone.map { $0 == "today" ? "Same day" : "Same night" } ?? "Past 30 days"),
                NetTile(label: "Used by", value: NetText.count(apps.count, "app", "apps"), sub: apps.prefix(apps.count > 2 ? 1 : 2).map { b.name($0.id) }.joined(separator: ", ") + (apps.count > 2 ? " and \(apps.count - 1) more" : "")),
                NetTile(label: "First seen", value: first.map { today ? NetText.clock($0) : NetFacts.ago($0, now: now) } ?? "Not yet", sub: first.map { today ? "Today" : $0.formatted(.dateTime.day().month(.abbreviated).year()) } ?? "", warn: warn && today)]
    }
    static func runBy(_ p: NetPlace) -> String {
        let o = p.org.flatMap { $0.isEmpty ? nil : NetFacts.shortCompany($0) } ?? (p.sure == .company || p.sure == .cloud || p.sure == .service ? p.name : nil)
        return (o ?? "Not known") + (p.rented && o == nil ? ". A rented server" : p.rented && p.sure == .unknown ? ". A rented server" : "")
    }
}

/// What the disk says about an app: when it came, and whether it starts by itself.
struct NetAppFile: Equatable, Sendable {
    var exists = false, added: Date?, starts: String?
    static func read(_ path: String) -> NetAppFile {
        guard path.hasPrefix("/") else { return NetAppFile() }; let file = NetFacts.file(path), url = URL(fileURLWithPath: file); var f = NetAppFile(exists: FileManager.default.fileExists(atPath: file))
        let v = try? url.resourceValues(forKeys: [.addedToDirectoryDateKey, .creationDateKey]); f.added = v?.addedToDirectoryDate ?? v?.creationDate
        for (place, items) in SecurityScanner.persistenceItems() where items.contains(where: { $0.path == path || $0.path == file || file.hasSuffix(".app") && $0.path.hasPrefix(file + "/") }) { f.starts = place == "LaunchDaemons" ? "Yes, when this Mac starts" : "Yes, when you log in"; if place == "LaunchDaemons" { break } }
        return f
    }
    /// The folder it is in, with "~" for the home folder.
    static func folder(_ path: String) -> String { let d = (NetFacts.file(path) as NSString).deletingLastPathComponent; return (d as NSString).abbreviatingWithTildeInPath }
}
