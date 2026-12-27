import CoreBluetooth
import SwiftUI

/// What the page "Near you" says. Worked out from what was heard, by plain functions.
struct AirReading: Equatable {
    enum State: Equatable { case off, denied, poweredOff, looking, ready }
    /// How Pulse knows something: paired with this Mac, or by its name on the user's own
    /// network, where macOS or the user vouched for it, or nobody has yet.
    enum Tie: Equatable { case paired, account, network, said, guest, unsaid }
    /// Something in reach. `level` is how near it seems, 1 to 4.
    struct Near: Identifiable, Equatable { var id: String, name: String, kind: DeviceKind, height: Double, yours: Bool, sub = "Yours", tie: Tie?, level = 2, since: Date? = nil, what = "", device: String? = nil, glasses = false, flagged: Date? = nil }
    struct Tracker: Equatable { var id: String, places: Int, from: Date, until: Date, height: Double, level = 2 }
    struct Stop: Equatable { var name: String, from: Date, to: Date, with = false }
    struct Card: Identifiable, Equatable { var id: String, name: String, kind: DeviceKind, used: String, at = Date.distantPast, can: [Can], new = false, first = Date(), types = false }
    enum Can: Equatable { case sound, hear, net, type, click
        var word: String { switch self { case .sound: "Plays sound"; case .hear: "Can hear you"; case .net: "Shares its internet"; case .type: "Can type"; case .click: "Can click" } }
        var icon: String { switch self { case .sound: "speaker.wave.2"; case .hear: "mic"; case .net: "wifi"; case .type: "keyboard"; case .click: "computermouse" } }
    }
    struct Verdict: Equatable { var title: String, text: String, warm = false, note = "" }
    enum AirDrop: Equatable { case nobody, contacts, everyone
        init?(_ s: String?) { switch s { case "Off": self = .nobody; case "Contacts Only": self = .contacts; case "Everyone": self = .everyone; default: return nil } }
    }

    var state = State.looking, asked = false, now = Date()
    var near: [Near] = [], unnamed: [Near] = [], others: [Dot3D] = [], othersCount = 0, glasses = 0
    /// Went along with the user, and nobody they know.
    var tracker: Tracker?, trackers = 0
    /// The one whose page is open.
    var one: AirOne?, open: String?
    var stops: [Stop] = [], cards: [Card] = [], visible: Bool?, airDrop: AirDrop?

    struct Known: Equatable { var kind: DeviceKind, tie = Tie.network, what = "", device: String?
        init(_ kind: DeviceKind, _ tie: Tie = .network, what: String = "", device: String? = nil) { self.kind = kind; self.tie = tie; self.what = what; self.device = device }
        /// What the memory of the user's own networks says about somebody. The network this Mac is on wins.
        static func all(_ m: AroundMemory, here: String) -> [String: Known] {
            var out: [String: Known] = [:]
            for (k, n) in m.nets.sorted(by: { ($0.key == here ? 1 : 0, $0.key) < ($1.key == here ? 1 : 0, $1.key) }) where n.mine == true {
                for (id, d) in n.devices.sorted(by: { $0.key < $1.key }) { if let name = d.name?.lowercased() { out[name] = Known(d.kind, d.isGuest ? .guest : d.proof == .owner ? .account : d.isSettled ? .network : .unsaid, what: AroundText.what(d), device: k == here ? id : nil) } }
            }
            return out
        }
    }

    struct Source {
        var on = true, access = CBManagerAuthorization.allowedAlways, denied = false, poweredOff = false, listened = true
        var heard: [NearbyBluetoothDevice] = [], paired: [PairedBluetoothDevice] = [], memory = AroundMemory()
        /// Names on the user's own network, and what is known about them.
        var own: [String: Known] = [:]
        var visible: Bool?, airDrop: String?
        /// Whose page is open, and more about that one.
        var open: String?, signals: [String: [AirSignal]] = [:], scans: [String: AroundMemory.AirScan] = [:], batteries: [PeripheralBatteryDevice] = []
    }

    static func make(_ x: Source, now: Date) -> AirReading { var r = all(x, now: now); r.open = x.open; if let id = x.open { r.one = AirOne.make(id, x, r, now: now) }; return r }
    private static func all(_ x: Source, now: Date) -> AirReading {
        var r = AirReading(); r.now = now; r.asked = x.access != .notDetermined; r.visible = x.visible; r.airDrop = AirDrop(x.airDrop)
        guard x.on else { r.state = .off; return r }
        if x.denied || x.access == .denied || x.access == .restricted { r.state = .denied; return r }
        r.cards = cards(x, now: now); r.stops = stops(x.memory)
        if x.poweredOff { r.state = .poweredOff; return r }
        let end = x.heard.map(\.lastSeen).max() ?? now, heard = x.heard.filter { end.timeIntervalSince($0.lastSeen) < 60 && now.timeIntervalSince($0.lastSeen) < 900 }
        r.state = x.listened || !heard.isEmpty ? .ready : .looking

        let along = x.memory.strangers(now), loud = Dictionary(heard.map { ($0.id.uuidString, $0.rssi) }) { a, _ in a }
        r.trackers = along.count
        if let t = along.first {
            r.tracker = Tracker(id: t.id, places: t.places.count, from: t.first, until: t.last, height: loud[t.id].map(AirRules.height) ?? 0.4, level: loud[t.id].map(level) ?? 2)
            for i in r.stops.indices { r.stops[i].with = t.at.contains { a in a.from <= r.stops[i].to && a.to >= r.stops[i].from && x.memory.stays.contains { $0.place == a.place && $0.from == r.stops[i].from } } }
        }

        // The Mac's own list knows how strong a connected device is, the air knows the others.
        let paired = Set(x.paired.map { $0.name.lowercased() }), follows = Set(along.map(\.id))
        for d in x.paired where d.connected {
            let own = x.own[d.name.lowercased()], k = AirRules.paired(name: d.name, major: d.major, minor: d.minor).kind
            r.near.append(Near(id: d.address, name: d.name, kind: k, height: AirRules.height(d.strength.map(Double.init) ?? -55), yours: true, sub: r.cards.contains { $0.id == d.address && $0.new } ? "Just added" : "Yours", tie: .paired, level: level(d.strength.map(Double.init) ?? -45), what: own?.what ?? k.word))
        }
        for d in heard where !follows.contains(d.id.uuidString) {
            let name = d.name?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty, low = name?.lowercased(), h = AirRules.height(d.rssi), known = low.flatMap { x.own[$0] }, pair = d.isPairedToThisMac || low.map(paired.contains) == true, said = x.memory.air?[d.id.uuidString], tie: Tie? = pair ? .paired : said?.whose.map { $0 == .mine ? .said : .guest } ?? known?.tie, mine = [.paired, .account, .network, .said].contains(tie)
            let glasses = d.companyID.map { AirRules.glasses[$0] != nil } ?? false; if glasses { r.glasses += 1 }
            if let low, r.near.contains(where: { $0.name.lowercased() == low }) { continue }   // one device often sends under several numbers
            if !mine { r.othersCount += 1 }
            if let name = name ?? (said != nil ? said?.name : nil), mine || !d.isTracker {
                let k = known.flatMap { $0.kind == .unknown ? nil : $0.kind } ?? kind(d, name)
                r.near.append(Near(id: d.id.uuidString, name: name, kind: k, height: h, yours: mine, sub: said?.flag != nil ? "You flagged it" : mine ? "Yours" : tie == .guest ? "A guest\u{2019}s" : tie == .unsaid ? "On your network" : "Not yours", tie: tie, level: level(d.rssi), since: d.firstSeen, what: known?.what.nonEmpty ?? k.word, device: known?.device, glasses: glasses, flagged: said?.flag?.at)) }
            else {
                if r.others.count < 60 { r.others.append(dot(d.id, h)) }
                r.unnamed.append(Near(id: d.id.uuidString, name: d.isTracker ? "Tracker passing by" : d.maker.map { "\($0) device" } ?? "Unnamed device", kind: d.isTracker ? .tracker : kind(d, ""), height: h, yours: false, sub: "", tie: nil, level: level(d.rssi), since: d.firstSeen, what: kind(d, "").word, glasses: glasses))
            }
        }
        r.unnamed.sort { ($1.level, $0.id) < ($0.level, $1.id) }
        r.near.sort { ($0.yours ? 0 : 1, -($0.height * 4).rounded(), $0.name, $0.id) < ($1.yours ? 0 : 1, -($1.height * 4).rounded(), $1.name, $1.id) }
        return r
    }

    /// Around the Mac by its number, so it stays put. Only the distance means something.
    private static func dot(_ id: UUID, _ h: Double) -> Dot3D {
        let b = id.uuid, turn = Double(UInt16(b.0) << 8 | UInt16(b.1)) / 65_536
        return Dot3D(angle: turn * 2 * .pi, radius: 1.58 - 0.7 * h, high: 0.05 + 0.1 * h)
    }
    static func kind(_ d: NearbyBluetoothDevice, _ name: String) -> DeviceKind {
        let g = DeviceKind.guess(name: name, model: nil, services: [], maker: nil, hidden: false, gateway: false); if g != .unknown { return g }
        switch d.kind { case .audio: return .buds; case .wearable: return .watch; case .input: return .keyboard; case .tv: return .tv; default: return .unknown }
    }

    /// Today's way, the last five stops. A name in a row is one stop.
    private static func stops(_ m: AroundMemory) -> [Stop] { m.stays.suffix(5).map { Stop(name: AlertWords.upperFirst($0.name), from: $0.from, to: $0.to) } }

    private static func cards(_ x: Source, now: Date) -> [Card] {
        x.paired.map { d in
            let k = AirRules.paired(name: d.name, major: d.major, minor: d.minor), m = x.memory.paired?[d.address]
            var can: [Can] = []
            if [.buds, .speaker, .tv].contains(k.kind) { can.append(.sound) }; if k.kind == .buds { can.append(.hear) }; if k.kind == .phone { can.append(.net) }; if k.types { can.append(.type) }; if k.points { can.append(.click) }
            let new = m.map { !$0.known && (k.types || k.points) && now.timeIntervalSince($0.first) < 7 * 86400 } ?? false
            return Card(id: d.address, name: d.name, kind: k.kind, used: d.connected ? "In use" : used(d.lastUsed, now), at: d.connected ? now : d.lastUsed ?? .distantPast, can: can, new: new, first: m?.first ?? now, types: k.types)
        }.sorted { a, b in a.new != b.new ? a.new : a.at != b.at ? a.at > b.at : (a.name.lowercased(), a.id) < (b.name.lowercased(), b.id) }
    }
    static func used(_ d: Date?, _ now: Date, calendar: Calendar = .current) -> String {
        guard let d, d.timeIntervalSince1970 > 0 else { return "Not used lately" }
        let gone = now.timeIntervalSince(d); if gone < 60 { return "Used just now" }; if gone < 3600 { return "Used \(NetText.count(Int(gone / 60), "minute", "minutes")) ago" }
        switch AlertWords.days(since: d, now: now, calendar: calendar) {
        case 0: let h = calendar.component(.hour, from: d); return "Used \(h < 12 ? "this morning" : h < 18 ? "this afternoon" : "this evening")"
        case 1: return "Used yesterday"
        case let n where n < 7: return "Used last \(AlertWords.weekday(d, short: false, calendar: calendar))"
        default: return "Used on \(AlertWords.day(d, now: now, calendar: calendar))"
        }
    }

    // MARK: What it says

    var yours: Int { near.count(where: \.yours) }
    var new: Card? { cards.first(where: \.new) }
    private static let quiet = "Pulse only listens. Height is signal strength, not direction."

    var nearSubtitle: String {
        switch state {
        case .off: return "Not watching yet"
        case .denied: return "No access"
        case .poweredOff: return "Bluetooth is off"
        case .looking: return "Listening"
        case .ready:
            if trackers > 0 { return trackers == 1 ? "1 tracker is staying with you" : "\(trackers) trackers are staying with you" }
            if yours == 0, othersCount == 0 { return "What is close by, over Bluetooth: nothing right now" }
            return "What is close by, over Bluetooth: " + [yours == 0 ? nil : "\(yours) of yours", othersCount == 0 ? nil : "\(othersCount) passing by"].compactMap { $0 }.joined(separator: ", ")
        }
    }
    var pairedSubtitle: String {
        let new = cards.count(where: \.new)
        return cards.isEmpty ? "Nothing is paired" : "\(NetText.count(cards.count, "device is", "devices are")) paired" + (new > 0 ? ", \(new) \(new == 1 ? "is" : "are") new" : "")
    }

    var nearVerdict: Verdict {
        if let t = tracker {
            let all = stops.count(where: \.with) == placesSince ? t.places == 2 ? "both places" : "all \(t.places) places" : nil
            return Verdict(title: "A tracker has stayed with you for \(AroundText.hours(t.until.timeIntervalSince(t.from)))", text: "It is not yours, and its owner is not near it. It was at \(all.map { "\($0) you went\(sameDay(t.from) ? " today" : "")" } ?? "\(t.places) places with you").", warm: true)
        }
        if near.isEmpty, othersCount == 0 { return Verdict(title: "Nothing is near you", text: "No device sent a signal in the last minute.") }
        let mine = yours == 0 ? "Nothing of yours is near." : yours == 1 ? "1 thing near you is yours or known." : "\(yours) things near you are yours or known."
        return Verdict(title: "Nothing is following you", text: mine + (othersCount == 0 ? "" : othersCount == 1 ? " 1 other is just passing by." : " \(othersCount) others are just passing by."), note: Self.quiet)
    }
    private func sameDay(_ d: Date) -> Bool { Calendar.current.isDate(d, inSameDayAs: now) }
    /// Stops from where the tracker joined until now.
    private var placesSince: Int { stops.firstIndex(where: \.with).map { stops.count - $0 } ?? 0 }

    var alongVerdict: Verdict {
        if let t = tracker, let i = stops.firstIndex(where: \.with) {
            let n = placesSince, all = stops.count(where: \.with) == n
            return Verdict(title: "It has been with you since \(stops[i].name)", text: "An AirTag or similar, not yours. \(all ? "You went to \(n) places, and so did it." : "It was at \(t.places) places with you.")", warm: true)
        }
        if let t = tracker { return Verdict(title: "A tracker has been with you since \(NetText.clock(t.from))", text: "An AirTag or similar, not yours. It was at \(t.places) places with you.", warm: true) }
        if stops.count > 1 { return Verdict(title: "Nothing went along with you", text: "You were at \(stops.count) places, and no tracker was at more than one of them.") }
        return Verdict(title: stops.isEmpty ? "Nothing to compare yet" : "You stayed in one place", text: "When you go somewhere else, Pulse checks if a tracker goes along. It knows a place by its Wi-Fi.")
    }
    var alongSubtitle: String { trackers > 0 ? nearSubtitle : stops.count > 1 ? "\(stops.count) places in the past day" : state == .ready ? "No tracker is with you" : nearSubtitle }

    /// "until 9:05 AM", "9:20 to 10:40 AM", "since 1:50 PM".
    func when(_ i: Int) -> String {
        let s = stops[i]
        if i == stops.count - 1 { return stops.count == 1 && now.timeIntervalSince(s.from) > 43200 ? "since \(NetText.when(s.from, now: now, alwaysTime: true))" : "since \(NetText.clock(s.from))" }
        if i == 0 { return "until \(NetText.clock(s.to))" }
        let a = NetText.clock(s.from), b = NetText.clock(s.to), half = { (t: String) in t.split(whereSeparator: \.isWhitespace) }
        return half(a).count == 2 && half(a).last == half(b).last ? "\(half(a)[0]) to \(b)" : "\(a) to \(b)"
    }

    // MARK: The list

    enum Whose: String, Hashable, CaseIterable { case all, yours, others }
    enum Column: String, Hashable { case device, whose, near, heard }
    static let words = ["Far", "Further away", "Same room", "Arm\u{2019}s reach"]
    static func level(_ rssi: Double) -> Int { rssi >= -50 ? 4 : rssi >= -65 ? 3 : rssi >= -80 ? 2 : 1 }

    /// One line of the list. `short` is for a narrow window, `goal` is whose page it opens.
    struct Line: Identifiable, Equatable {
        var id: String, name: String, sub: String, picture: String, title: String, why: String?, short: String?, ok = false, ask = false, level: Int, heard: String, warm = false, goal: String
        var since: Date?, flagged: Date?
    }

    private func line(_ d: Near) -> Line {
        let (title, why, short): (String, String?, String?) = switch d.tie {
        case .paired: ("Yours", "Paired with this Mac", "Paired")
        case .account: ("Yours", "Same Apple Account", "Same account")
        case .network: ("Yours", "On your network too", "On your network")
        case .said: ("Yours", "You said so", "You said so")
        case .guest: ("A guest\u{2019}s", "You said so", "You said so")
        case .unsaid: ("Not said yet", "On your network too", "On your network")
        case nil: ("Not yours", nil, nil)
        }
        return Line(id: d.id, name: d.name, sub: d.what.nonEmpty ?? "Does not say what it is", picture: d.flagged != nil ? DeviceKind.picture(d.kind, flagged: true) : d.kind == .mac ? "mac2" : d.kind.rawValue, title: title, why: why, short: short, ok: d.yours || d.tie == .guest, ask: d.tie == .unsaid, level: d.level, heard: d.since.map { heard($0) } ?? "In use", goal: d.id, since: d.since, flagged: d.flagged)
    }
    private func heard(_ t: Date) -> String {
        let gone = now.timeIntervalSince(t)
        return gone < 60 ? "Just now" : gone < 3600 ? "For \(NetText.count(Int(gone / 60), "minute", "minutes"))" : gone < 86400 ? "Since \(NetText.clock(t))" : "Always"
    }

    /// The user's own things first, then whoever has a name. People passing by share
    /// one line, unless somebody wants to see them.
    func list(_ show: Whose = .all, _ query: String = "", by c: Column = .device, everyone: Bool = false) -> [Line] {
        let q = query.trimmingCharacters(in: .whitespaces); var out: [Line] = []
        if show != .yours {
            if let t = tracker { out.append(Line(id: "tracker", name: "A tracker, not yours", sub: "With you for \(AroundText.hours(t.until.timeIntervalSince(t.from)))", picture: "tracker_w", title: "Not yours", why: nil, short: nil, level: t.level, heard: heard(t.from), warm: true, goal: "tracker", since: t.from)) }
            let all = (near + unnamed).filter(\.glasses)
            if let one = all.max(by: { $0.level < $1.level }) { let from = all.compactMap(\.since).min(); out.append(Line(id: "glasses", name: "Camera glasses", sub: "\(all.count) nearby", picture: "glasses", title: "Not yours", why: nil, short: nil, level: one.level, heard: from.map(heard) ?? "Just now", goal: one.id, since: from)) }
        }
        out += near.filter { !$0.glasses && (show == .all || $0.yours == (show == .yours)) }.map(line)
        if everyone, show != .yours { out += unnamed.filter { !$0.glasses }.map(line) }
        let nameless = Set(unnamed.map(\.id)), long = Date.distantPast
        func rank(_ l: Line) -> Int { l.warm || l.flagged != nil ? 0 : l.ok ? 1 : l.ask ? 2 : l.id == "glasses" ? 3 : nameless.contains(l.id) ? 5 : 4 }
        return out.filter { l in q.isEmpty || [l.name, l.sub].contains { $0.localizedCaseInsensitiveContains(q) } }.sorted { a, b in
            switch c {
            case .device: if rank(a) != rank(b) { return rank(a) < rank(b) }
            case .whose: if a.title != b.title { return a.ok != b.ok ? a.ok : a.title < b.title }
            case .near: if a.level != b.level { return a.level > b.level }
            case .heard: if (a.since ?? long) != (b.since ?? long) { return (a.since ?? long) < (b.since ?? long) }
            }
            if rank(a) != rank(b) { return rank(a) < rank(b) }
            // Those without a name: the nearest first.
            if nameless.contains(a.id), a.level != b.level { return a.level > b.level }
            let o = a.name.localizedStandardCompare(b.name); return o == .orderedSame ? a.id < b.id : o == .orderedAscending
        }
    }
    /// How many share the last line.
    func passing(_ show: Whose, _ query: String) -> Int { show == .yours || !query.trimmingCharacters(in: .whitespaces).isEmpty ? 0 : unnamed.count { !$0.glasses } }

    // MARK: The pictures

    private static let seats = [2.98, -0.20, 2.18, -2.12, -1.16, 1.36, -2.72, -0.66]
    func field(small: Bool) -> FieldScene {
        var f = FieldScene(); f.crowd = others
        if small { f.middle = UnitPoint(x: 0.5, y: 0.6); f.scale = 0.33 }
        if tracker != nil, !small { f.middle = UnitPoint(x: 0.477, y: 0.62) }
        let k = small ? 0.72 : 1
        // Everything of the user's has a place. A few others with a name fill it up, the rest are lights.
        let mine = near.filter { $0.yours || $0.flagged != nil }.prefix(Self.seats.count), rest = near.filter { !$0.yours && $0.flagged == nil }, some = rest.prefix(max(mine.count < Self.seats.count ? 1 : 0, 5 - mine.count))
        f.crowd += rest.dropFirst(some.count).prefix(20).compactMap { d in UUID(uuidString: d.id).map { Self.dot($0, d.height) } }
        f.spots = zip(mine + some, Self.seats).map { d, a in
            Spot3D(id: d.id, picture: d.flagged != nil ? DeviceKind.picture(d.kind, flagged: true) : d.kind == .mac ? "mac2" : d.kind == .unknown && !d.yours ? "unknown_g" : d.kind.rawValue, angle: a, radius: max(a > 0.9 && a < 2 ? 1.2 : 0.72, 1.42 - 0.84 * d.height), size: (d.kind == .keyboard ? 104 : 91) * k, name: d.name.count > 20 ? d.name.prefix(18) + "\u{2026}" : d.name, sub: small ? "" : d.id == some.first?.id && d.tie == nil ? "Not yours. Click for more" : d.sub, tone: d.flagged != nil ? .warm : d.yours || d.tie != nil ? .calm : .gray, checked: !small && d.yours && d.flagged == nil, height: 0.14 + 0.34 * d.height)
        }
        if let t = tracker { f.spots.append(Spot3D(id: "tracker", picture: "tracker_w", angle: 0.52, radius: 1.12, size: 122 * k, name: "A tracker, not yours", sub: small ? "" : "With you for \(AroundText.hours(t.until.timeIntervalSince(t.from)))", tone: .warm, picked: true, height: 0.46, width: 0.135, beat: 1.8)) }
        return f
    }
    static func asleep(small: Bool) -> FieldScene {
        var f = FieldScene(); f.asleep = true; f.macName = ""; f.rings = f.rings.map { ($0.r, "", $0.at) }
        f.middle = small ? UnitPoint(x: 0.6, y: 0.74) : UnitPoint(x: 0.665, y: 0.555); f.scale = 0.277
        f.spots = [(2.9, 0.7, 0.30), (-2.3, 0.8, 0.26), (-0.6, 0.8, 0.32), (1.9, 0.8, 0.2)].map { Spot3D(id: "", picture: "unknown_g", angle: $0.0, radius: $0.1, size: 90, name: "", tone: .gray, off: true, height: $0.2) }
        return f
    }
    /// The flat field: nothing near, or Bluetooth is off or not allowed. The Mac stays lit while Pulse can listen.
    static func quiet(small: Bool, lit: Bool) -> FieldScene {
        var f = asleep(small: small); f.asleep = !lit; f.spots = []; f.rings = []; return f
    }
    func trail(small: Bool) -> TrailScene {
        var t = TrailScene(); let at = TrailScene.spots(stops.count), first = stops.firstIndex(where: \.with)
        t.stops = stops.enumerated().map { i, s in .init(name: s.name.count > 20 ? s.name.prefix(18) + "\u{2026}" : s.name, sub: small ? "" : when(i), x: at[i].x, z: at[i].z, wide: i == stops.count - 1 ? 0.34 : 0.27, warm: i == stops.count - 1 && first != nil, with: s.with) }
        if let first, stops.count > 1 { t.from = max(0, Double(first) / Double(stops.count - 1) - 0.033); t.meet = ("It joined you here", NetText.clock(max(tracker!.from, stops[first].from))) }
        if small { t.scale = 0.27; t.mac = 0.5 }
        return t
    }
}
