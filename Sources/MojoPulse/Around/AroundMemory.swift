import Foundation

/// What Pulse remembers about the user's own networks and about the places this
/// Mac was. A network the user shares with strangers leaves no list here.
struct AroundMemory: Codable, Equatable, Sendable {
    /// Time is kept in steps of ten minutes.
    static let step: TimeInterval = 600
    static let daysKept = 8, learning: TimeInterval = 86400, newFor: TimeInterval = 7 * 86400
    static func slot(_ d: Date) -> Int { Int((d.timeIntervalSince1970 / step).rounded(.down)) }
    static func date(_ slot: Int) -> Date { Date(timeIntervalSince1970: Double(slot) * step) }

    /// Steps in a row, the last one included.
    struct Span: Codable, Equatable, Sendable { var from: Int, to: Int }

    /// Something that opened a connection to this Mac.
    struct Reach: Codable, Equatable, Sendable, Identifiable {
        /// `service` is a name from System Settings, or the app it connected to.
        var at: Date, until: Date, service: String
        var port: Int? = nil
        /// What it sent to this Mac, and what this Mac sent to it.
        var got: UInt64 = 0, sent: UInt64 = 0
        var id: String { "\(service)|\(at.timeIntervalSince1970)" }
    }

    struct Device: Codable, Equatable, Sendable {
        var name: String?, maker: String?, model: String?, kind: DeviceKind, ip: String
        var first: Date, last: Date
        var router = false, hidden = false
        /// The user said so.
        var known = false
        var here: [Span] = [], reached: [Reach] = []
        /// What the user answered, and when. Older files only say that it is known.
        var whose: Whose?, saidAt: Date?
        /// What macOS found out about it, and when it last did.
        var proof: Proof?, provedAt: Date?
        /// Since when it has this address, so a note about the one before it does not count.
        var ipSince: Date?
        /// What it says it can do, such as "Spotify". Never a name.
        var services: [String]?
        /// The user gave it this name.
        var named: Bool?
        /// What the user's last scan of it found.
        var scan: Scan?
        /// What it calls itself, also when the user gave it another name.
        var says: String?
        /// What the user said it is, after unplugging it.
        var chosen: DeviceKind?
        /// The user is worried about this one.
        var flag: Flag?

        /// macOS or the user vouched for it.
        var isSettled: Bool { isVouched || proof != nil || router }
        /// The user said whose it is, or gave it a name.
        var isVouched: Bool { known || named == true }
        var isGuest: Bool { known && whose == .guest }
        /// Only the chip in it is known: a gadget without a name that nobody has vouched for.
        var isRiddle: Bool { !isSettled && name == nil && [.gadget, .plug, .lamp].contains(kind) }
        /// What it opened here that nobody has answered for. A guest's device is
        /// let in once, not for everything it does later.
        var unanswered: Reach? { reached.last.flatMap { r in !isSettled || isGuest && r.at > (saidAt ?? .distantPast) ? r : nil } }

        func wasHere(_ slot: Int) -> Bool { here.contains { $0.from <= slot && slot <= $0.to } }

        /// What was known about it on another network of the same router.
        mutating func carry(_ o: Device) {
            first = min(first, o.first); known = o.known; whose = o.whose; saidAt = o.saidAt; proof = o.proof; provedAt = o.provedAt; scan = o.scan; chosen = o.chosen; flag = o.flag; services = services ?? o.services; says = says ?? o.says; model = model ?? o.model
            if name == nil || o.named == true { name = o.name; named = o.named }
            if let c = o.chosen { kind = c } else if kind == .unknown { kind = o.kind }
            // It has another address on every network.
            if flag?.had.contains(ip) == false { flag!.had.append(ip) }
        }
    }

    enum Whose: String, Codable, Sendable { case mine, guest }
    /// Signed in to the user's own Apple Account, or somebody in their Family group.
    enum Proof: String, Codable, Sendable { case owner, family }
    /// One scan the user asked for: which doors were tried, and which stood open.
    struct Scan: Codable, Equatable, Sendable {
        struct Door: Codable, Equatable, Sendable { var port: Int, title: String? = nil }
        var at: Date, took: TimeInterval, tried: Int, open: [Door]
        var isDeep: Bool { tried > 24 }
    }

    /// The user is worried about one device, so Pulse says more about it.
    struct Flag: Codable, Equatable, Sendable {
        enum What: String, Codable, Sendable { case used, name, address, left, back, door }
        struct Event: Codable, Equatable, Sendable, Identifiable {
            /// `text` is the service, the new name or address, or the port.
            var at: Date, what: What, text: String? = nil, away: TimeInterval? = nil
            /// The user said that it is fine.
            var done: Bool? = nil
            var id: String { "\(what.rawValue)-\(Int(at.timeIntervalSince1970))" }
        }
        var at: Date
        /// A new name or address, leaving and coming back, and doors that open. The last one needs a scan a day.
        var changes = true, moves = true, doors = false
        var events: [Event] = []
        /// Names, addresses and open doors it already had. Going back to one is no news.
        var had: [String] = []
        private static func door(_ port: Int) -> String { "door:\(port)" }
        /// What a new scan found. A gadget misses a knock now and then, so a door that was
        /// open before is no news after that. `tells` when Pulse scanned it by itself.
        mutating func scanned(_ before: Scan?, _ now: Scan, tells: Bool) {
            had += (before?.open ?? []).map { Self.door($0.port) }.filter { !had.contains($0) }
            let new = now.open.filter { !had.contains(Self.door($0.port)) }; had += new.map { Self.door($0.port) }
            guard tells, doors, let before else { return }
            for o in new where Doors.place(o.port, of: before.tried) != nil { add(.init(at: now.at, what: .door, text: String(o.port))) }
        }
        /// Since when it is away, once that is sure.
        var left: Date? = nil
        /// When Pulse last scanned it by itself.
        var scannedAt: Date? = nil

        mutating func add(_ e: Event) { guard !events.contains(where: { $0.id == e.id }) else { return }; events.append(e); if events.count > 20 { events.removeFirst(events.count - 20) } }
        mutating func done(_ id: String, _ yes: Bool) { if let i = events.firstIndex(where: { $0.id == id }) { events[i].done = yes ? true : nil } }
        /// What still wants a word: the last of each sort, and no goodbye once it is back.
        func open(_ now: Date) -> [Event] {
            var out: [Event] = [], seen: Set<What> = []
            for e in events.reversed() where seen.insert(e.what).inserted && e.done != true {
                if e.what == .left ? left == nil : e.what == .back ? left != nil : false { continue }
                if now.timeIntervalSince(e.at) < (e.what == .used || e.what == .back ? 86400 : 7 * 86400) { out.append(e) }
            }
            return out
        }
    }

    /// Something in the air that the user said something about. Everybody else is forgotten when they leave.
    struct Air: Codable, Equatable, Sendable {
        var name: String, kind: DeviceKind, maker: String? = nil, last: Date
        var whose: Whose? = nil, saidAt: Date? = nil, flag: Flag? = nil, scan: AirScan? = nil
        /// How many listens in a row did not hear it.
        var missed = 0
    }
    /// What it told about itself when the user had it scanned.
    struct AirScan: Codable, Equatable, Sendable { var at: Date, took: TimeInterval, maker: String? = nil, model: String? = nil, version: String? = nil }

    struct Net: Codable, Equatable, Sendable {
        var name: String
        /// Whether it belongs to the user. Nil until they said.
        var mine: Bool?
        /// When Pulse first saw it.
        var since: Date
        var devices: [String: Device] = [:]
        /// When this Mac was awake and on it.
        var looked: [Span] = []
        /// The user has seen that there is a camera here.
        var cameraSeen: Bool?
        /// Every device that was the router here. Networks that share one are one home.
        var routers: [String]?

        /// Whether it is worth an alert when it opens something: somebody new, a guest, or a gadget nobody knows.
        func isWatched(_ d: Device, _ now: Date) -> Bool { isNew(d, now) || d.isGuest || d.isRiddle }

        /// Until the user says otherwise, a network this Mac was on for days is theirs.
        func isOurs(_ now: Date) -> Bool { mine ?? (now.timeIntervalSince(since) > 3 * 86400) }
        func isLearning(_ now: Date) -> Bool { now.timeIntervalSince(since) < AroundMemory.learning }
        /// It came after the first day, nobody vouched for it, and it is not old news.
        func isNew(_ d: Device, _ now: Date) -> Bool {
            !d.isSettled && d.first.timeIntervalSince(since) >= AroundMemory.learning && now.timeIntervalSince(d.first) < AroundMemory.newFor
        }
    }

    /// A stop on this Mac's way: one network, for as long as it stayed.
    struct Stay: Codable, Equatable, Sendable { var place: String, name: String, from: Date, to: Date }

    /// A tracker away from its owner. Its number changes about once a day, so there
    /// is nothing to keep for longer.
    struct Tag: Codable, Equatable, Sendable {
        struct At: Codable, Equatable, Sendable { var place: String, from: Date, to: Date }
        var id: String, at: [At] = []
        var first: Date { at.first?.from ?? .distantPast }
        var last: Date { at.last?.to ?? .distantPast }
        var places: [String] { var seen: [String] = []; for a in at where !seen.contains(a.place) { seen.append(a.place) }; return seen }
    }

    struct Paired: Codable, Equatable, Sendable {
        var name: String, kind: DeviceKind, types: Bool, points: Bool, first: Date
        /// The user said so, or it was there before Pulse looked.
        var known: Bool
    }

    var nets: [String: Net] = [:]
    var stays: [Stay] = [], tags: [String: Tag] = [:]
    /// Until when one tracker that goes along is somebody the user knows.
    var knownTags: [Date] = []
    /// Which numbers those trackers had when the user said so, each until then.
    var knownIDs: [String: Date]?
    /// By address. Nil until Pulse looked for the first time.
    var paired: [String: Paired]?
    /// Until when the notes of macOS were read.
    var macRead: Date?
    /// Devices heard over Bluetooth that the user answered for or flagged, by the number macOS gives them.
    var air: [String: Air]?
    /// Networks used at one spot, such as Wi-Fi and a cable on one desk, each with the first of them.
    var same: [String: String]?

    // MARK: Who is here

    /// Marks devices as here now. Short silences of a sleeping phone are bridged; a
    /// Mac that was asleep saw nothing, and that stays a gap.
    mutating func look(_ key: String, _ found: [(id: String, device: Device)], now: Date) {
        guard nets[key]?.mine == true else { return }
        let slot = Self.slot(now), before = nets[key]!.looked
        Self.mark(&nets[key]!.looked, slot)
        let gates = found.filter(\.device.router).map(\.id); if !gates.isEmpty { let all = nets[key]!.routers ?? []; nets[key]!.routers = all + gates.filter { !all.contains($0) } }
        for (id, f) in found {
            if var d = nets[key]!.devices[id] {
                if d.flag != nil { Self.watch(&d, f, now) }
                d.name = f.name ?? d.name; d.maker = f.maker ?? d.maker; d.model = f.model ?? d.model; d.kind = d.chosen ?? (f.kind == .unknown || f.name == nil && d.kind != .unknown ? d.kind : f.kind); d.says = f.says ?? d.says
                if d.ip != f.ip || d.ipSince == nil { d.ipSince = now }; d.services = f.services ?? d.services; if f.name != nil { d.named = f.named }
                d.ip = f.ip; d.last = now; d.router = f.router; d.hidden = f.hidden; d.first = min(d.first, f.first)
                if let was = d.here.last, slot - was.to > 1, slot - was.to <= 4, (was.to...(slot - 1)).allSatisfy({ s in before.contains { $0.from <= s && s <= $0.to } }) { d.here[d.here.count - 1].to = slot } else { Self.mark(&d.here, slot) }
                nets[key]!.devices[id] = d
            } else {
                var d = f; d.last = now; d.ipSince = now; d.here = [Span(from: slot, to: slot)]; if let old = elsewhere(key, id) { d.carry(old) }; nets[key]!.devices[id] = d
            }
        }
        missed(key, Set(found.map(\.id)), now)
        // Mesh points take turns as the router: only the one that answers now is it.
        let routers = Set(found.filter(\.device.router).map(\.id))
        if !routers.isEmpty { for id in nets[key]!.devices.keys where !routers.contains(id) { nets[key]!.devices[id]!.router = false } }
    }

    private static func mark(_ spans: inout [Span], _ slot: Int) {
        guard let last = spans.last else { spans = [Span(from: slot, to: slot)]; return }
        if slot <= last.to { return }
        if slot == last.to + 1 { spans[spans.count - 1].to = slot } else { spans.append(Span(from: slot, to: slot)) }
    }

    /// Adds to what a device did here. The same service again within ten minutes is one visit.
    mutating func reach(_ key: String, _ id: String, _ service: String, port: Int? = nil, at: Date, until: Date, got: UInt64, sent: UInt64) {
        guard var d = nets[key]?.devices[id] else { return }
        let old = d.reached.last { $0.service == service }?.until
        Self.add(&d.reached, service, port: port, at: at, until: until, got: got, sent: sent)
        // Every new visit counts, not every minute of one.
        if let g = d.flag, until > g.at, old.map({ at.timeIntervalSince($0) >= 600 || $0 < g.at }) ?? true { d.flag!.add(.init(at: at, what: .used, text: service)) }
        nets[key]!.devices[id] = d
    }
    static func add(_ all: inout [Reach], _ service: String, port: Int? = nil, at: Date, until: Date, got: UInt64, sent: UInt64) {
        if let i = all.lastIndex(where: { $0.service == service }), at.timeIntervalSince(all[i].until) < 600 {
            all[i].at = min(all[i].at, at); all[i].until = max(all[i].until, until); all[i].got += got; all[i].sent += sent
        } else {
            all.append(Reach(at: at, until: until, service: service, port: port, got: got, sent: sent)); if all.count > 80 { all.removeFirst(all.count - 80) }
        }
    }

    // MARK: Flags

    /// The same device on another network of the same router: what the user said there counts here.
    private func elsewhere(_ key: String, _ id: String) -> Device? {
        guard let mine = nets[key]?.routers, !mine.isEmpty else { return nil }
        return nets.filter { $0.key != key && $0.value.mine == true && !Set($0.value.routers ?? []).isDisjoint(with: mine) }.compactMap { $0.value.devices[id] }.max { $0.last < $1.last }
    }
    /// The user flags a device, on every network of theirs it is on. False when it is on none.
    @discardableResult mutating func raise(_ id: String, now: Date) -> Bool {
        var any = false
        for k in nets.keys where nets[k]!.mine == true { if let d = nets[k]!.devices[id] { any = true; nets[k]!.devices[id]!.flag = Flag(at: now, had: [d.says, d.name, d.ip].compactMap { $0 }) } }
        return any
    }
    /// Changes a flag wherever the user has this device. Nil takes it away.
    mutating func flag(_ id: String, _ work: (inout Flag?) -> Void) {
        for k in nets.keys where nets[k]!.mine == true && nets[k]!.devices[id] != nil { work(&nets[k]!.devices[id]!.flag) }
    }

    /// What is new about a flagged device that is here.
    private static func watch(_ d: inout Device, _ f: Device, _ now: Date) {
        guard var g = d.flag else { return }
        if let n = f.says, n != d.says, !g.had.contains(n) { g.had.append(n); if g.changes { g.add(.init(at: now, what: .name, text: n)) } }
        if f.ip != d.ip, !g.had.contains(f.ip) { g.had.append(f.ip); if g.changes { g.add(.init(at: now, what: .address, text: f.ip)) } }
        if g.had.count > 60 { g.had.removeFirst(g.had.count - 60) }
        if let t = g.left { g.left = nil; if g.moves { g.add(.init(at: now, what: .back, away: now.timeIntervalSince(t))) } }
        d.flag = g
    }
    /// It is away when this Mac looked for it for more than an hour, and for longer than it was ever silent before.
    private mutating func missed(_ key: String, _ found: Set<String>, _ now: Date) {
        let looked = nets[key]!.looked
        func seen(_ a: Int, _ b: Int) -> Int { looked.reduce(0) { $0 + max(0, min($1.to, b) - max($1.from, a) + 1) } }
        for (id, d) in nets[key]!.devices where !found.contains(id) {
            guard let g = d.flag, g.moves, g.left == nil, now.timeIntervalSince(d.last) > 3600 else { continue }
            let usual = zip(d.here, d.here.dropFirst()).map { seen($0.to + 1, $1.from - 1) }.max() ?? 0
            guard seen(Self.slot(d.last) + 1, Self.slot(now)) > max(5, usual) else { continue }
            nets[key]!.devices[id]!.flag!.left = d.last; nets[key]!.devices[id]!.flag!.add(.init(at: d.last, what: .left))
        }
    }

    /// The first builds took what a device plays for its name.
    mutating func forgetServiceNames() { for k in nets.keys { for (id, d) in nets[k]!.devices where d.name.map(ServiceName.isOne) == true { nets[k]!.devices[id]!.name = nil } } }

    // MARK: Who macOS checked

    /// Notes what macOS found out. `mac` finds a device by an address that is only its
    /// own. A short address is handed from one device to the next, so it counts only
    /// while the device had it and this Mac was here since `from`.
    mutating func prove(_ key: String, _ all: [MacChecks.Check], from: Date, mac: (String) -> String?) {
        guard nets[key]?.mine == true else { return }
        for c in all {
            let id = c.ip.contains(":") ? mac(c.ip) : c.at < from ? nil : nets[key]!.devices.first { $0.value.ip == c.ip && ($0.value.ipSince ?? .distantFuture) <= c.at }?.key
            guard let id, var d = nets[key]!.devices[id], !d.router, d.provedAt.map({ c.at > $0 }) ?? true else { continue }
            d.proof = c.proof; d.provedAt = c.at; nets[key]!.devices[id] = d
        }
    }

    // MARK: Where this Mac was

    /// `own` is false while the spot is known by the name of another network.
    mutating func stay(_ place: String, _ name: String, own: Bool = true, now: Date) {
        guard !place.isEmpty else { return }
        if let last = stays.last, last.place == place, now.timeIntervalSince(last.to) < 4 * 3600 {
            stays[stays.count - 1].to = max(last.to, now); if own { stays[stays.count - 1].name = name }
        } else { stays.append(Stay(place: place, name: own ? name : nets[place]?.name ?? name, from: now, to: now)) }
    }

    func spot(_ network: String) -> String { same?[network] ?? network }
    /// Two networks at one spot. What was noted under the second counts for the first.
    mutating func together(_ a: String, _ b: String) {
        let r = spot(a), o = spot(b); guard r != o, !r.isEmpty, !o.isEmpty else { return }
        var s = (same ?? [:]).mapValues { $0 == o ? r : $0 }; s[o] = r; same = s
        var joined: [Stay] = []
        for var x in stays {
            if x.place == o { x.place = r; x.name = joined.last { $0.place == r }?.name ?? x.name }
            if let l = joined.last, l.place == x.place, x.from.timeIntervalSince(l.to) < 4 * 3600 { joined[joined.count - 1].to = max(l.to, x.to) } else { joined.append(x) }
        }
        stays = joined
        for id in tags.keys { for i in tags[id]!.at.indices where tags[id]!.at[i].place == o { tags[id]!.at[i].place = r } }
    }

    mutating func tag(_ id: String, at place: String, now: Date) {
        guard !place.isEmpty else { return }
        var t = tags[id] ?? Tag(id: id)
        if let last = t.at.last, last.place == place { t.at[t.at.count - 1].to = now } else { t.at.append(.init(place: place, from: now, to: now)) }
        tags[id] = t
    }

    /// Trackers that went along: heard at two places or more, half an hour apart, and heard in the past few hours.
    func along(_ now: Date) -> [Tag] {
        tags.values.filter { t in t.places.count >= 2 && t.last.timeIntervalSince(t.first) >= 1800 && now.timeIntervalSince(t.last) < 3 * 3600 }.sorted { ($0.first, $0.id) < ($1.first, $1.id) }
    }
    /// How many of them the user has already called somebody they know.
    func forgiven(_ now: Date) -> Int { knownTags.filter { $0 > now }.count }
    /// Those the user has not answered for. The very tracker they know goes first. Only
    /// when none has its number any more, which changes daily, one other takes its place.
    func strangers(_ now: Date) -> [Tag] {
        let all = along(now), known = Set((knownIDs ?? [:]).filter { $0.value > now }.keys), rest = all.filter { !known.contains($0.id) }
        return Array(rest.dropFirst(max(0, forgiven(now) - (all.count - rest.count))))
    }
    mutating func know(_ tag: String, until: Date) { knownTags.append(until); knownIDs = (knownIDs ?? [:]).merging([tag: until]) { _, b in b } }
    mutating func askAgain(_ tag: String) { if !knownTags.isEmpty { knownTags.removeLast() }; knownIDs?[tag] = nil }

    // MARK: Keeping it small

    mutating func tidy(_ now: Date) {
        let old = Self.slot(now) - Self.daysKept * 144
        for k in nets.keys {
            nets[k]!.looked.removeAll { $0.to < old }
            if nets[k]!.mine != true { nets[k]!.devices = [:]; nets[k]!.looked = [] }
            for id in nets[k]!.devices.keys {
                nets[k]!.devices[id]!.here.removeAll { $0.to < old }
                nets[k]!.devices[id]!.reached.removeAll { $0.until < Self.date(old) }
                if now.timeIntervalSince(nets[k]!.devices[id]!.last) > (nets[k]!.devices[id]!.flag == nil ? 90 : 365) * 86400 { nets[k]!.devices[id] = nil }
            }
        }
        stays.removeAll { now.timeIntervalSince($0.to) > 86400 }
        tags = tags.filter { now.timeIntervalSince($0.value.last) < 86400 }
        knownTags.removeAll { $0 < now }; knownIDs = knownIDs?.filter { $0.value > now }
        air = air?.filter { now.timeIntervalSince($0.value.last) < 365 * 86400 }
    }

    // MARK: In the air

    /// Who of those the user spoke about was heard, and who was not. A flagged one that
    /// comes back after more than an hour is news.
    mutating func hear(_ there: [String: (name: String?, maker: String?)], now: Date) {
        for (id, a) in air ?? [:] {
            var a = a
            if let h = there[id] {
                if a.missed >= 6, now.timeIntervalSince(a.last) > 3600, a.flag?.moves == true { a.flag!.add(.init(at: now, what: .back, away: now.timeIntervalSince(a.last))) }
                a.last = now; a.missed = 0; a.name = h.name ?? a.name; a.maker = h.maker ?? a.maker
            } else { a.missed += 1 }
            air![id] = a
        }
    }

    /// What goes to the disk. A tracker that did not go along is nobody's business tomorrow.
    var saved: AroundMemory { var m = self; m.tags = tags.filter { $0.value.places.count >= 2 }; return m }
}

/// Where this Mac is. A new network alone is no move: at one desk people change
/// from Wi-Fi to a cable, or to the hotspot of a phone. Only who closed the lid,
/// or was away from any network for a while, can be somewhere else.
struct AroundSpot: Equatable, Sendable {
    private var network = "", spot = "", at = Date.distantPast, awake = 0.0, travels = false
    /// On a network that travels, after a break: the next one tells where this is.
    private var unsure = false

    /// `up` counts only while this Mac is awake. `travels`: a phone's hotspot, or a router nobody could read.
    mutating func find(_ n: String, travels t: Bool, now: Date, up: TimeInterval, in m: inout AroundMemory) -> String {
        guard !n.isEmpty else { return "" }
        defer { (network, at, awake, travels) = (n, now, up, t) }
        let gap = now.timeIntervalSince(at), short = gap < 120, stayed = short || gap < 720 && up - awake > gap - 20
        if spot.isEmpty {
            // Pulse just started. Moments ago it may have been here already.
            if let l = m.stays.last, now.timeIntervalSince(l.to) < 120 { spot = l.place } else { spot = m.spot(n) }
        } else if n == network { if t, !stayed { unsure = true } } else if stayed, !unsure {
            // Remembered only when it was quick and both stay where they are.
            if short, !t, !travels { m.together(spot, n); spot = m.spot(n) }
        } else { spot = m.spot(n); unsure = false }
        return spot
    }

    /// Phones make up the address of the hotspot they open. iPhones always use the same range.
    static func travels(_ router: LANDevice?) -> Bool {
        guard let r = router, let first = r.mac.split(separator: ":").first.flatMap({ Int($0, radix: 16) }) else { return true }
        return first & 2 != 0 || r.ip.hasPrefix("172.20.10.")
    }
}

/// Reads and writes it. Only the owner of this Mac can open the file.
struct AroundFile: Sendable {
    let url: URL
    static func standard() -> AroundFile? { (try? Database.storageURL()).map { AroundFile(url: $0.deletingLastPathComponent().appendingPathComponent("around.json")) } }
    func read() -> AroundMemory { (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(AroundMemory.self, from: $0) } ?? AroundMemory() }
    func write(_ m: AroundMemory) {
        guard let d = try? JSONEncoder().encode(m.saved) else { return }
        do { try d.write(to: url, options: .atomic); try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path) } catch { NSLog("MojoPulse: could not save what is around: \(error.localizedDescription)") }
    }
}
