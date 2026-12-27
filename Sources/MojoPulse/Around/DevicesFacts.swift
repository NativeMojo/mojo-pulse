import AIModel
import Foundation

/// What the page "On your network" says. Worked out from what was heard, by plain
/// functions, so every sentence can be tested.
struct DevicesReading: Equatable {
    enum State: Equatable { case off, looking, unreadable, noNetwork, ask, ours, shared }
    /// The first three need a look: it opened something here, it uses a name the user
    /// knows, or a scan found something unusual. `open` means nobody said whose it is.
    /// `flagged` is one the user worries about. It needs a look only when it opened something.
    enum Mark: Int, Equatable { case stranger, copy, odd, new, open, known, flagged }
    /// The device that had a copied name first.
    struct Twin: Equatable { var id: String, name: String, noun: String, picture: String, proof: AroundMemory.Proof?, provedAt: Date?, at: Date, isKnown = true }

    struct Item: Identifiable, Equatable {
        var id: String, device: AroundMemory.Device, mark = Mark.known, here = true
        /// How much it moves right now, 0 to 3.
        var flow = 0.0
        var twin: Twin?
        /// What a flagged one did that the user has not answered for.
        var news: [AroundMemory.Flag.Event] = []
        var name: String { AroundText.name(device) }
        var sub: String { AroundText.sub(device, yours: isChecked) }
        /// It gets a check mark: macOS or the user said whose it is.
        var isChecked: Bool { device.isSettled && !device.router }
        /// Why it stands out, for the line under its name. Nil when it does not.
        var look: String? { switch mark { case .stranger: reached; case .copy: "Uses a name you know"; case .odd: "Something unusual is open"; case .new: "New here"; case .flagged: news.contains { $0.what == .used } ? "It opened something here" : nil; default: nil } }
        /// What a stranger opened here: "In your shared files".
        var reached: String? { mark != .stranger ? nil : device.reached.last.map { $0.service == "File Sharing" ? "In your shared files" : AlertWords.upperFirst(AroundText.to($0.service)) } }
        var warm: Bool { mark.rawValue < Mark.new.rawValue || mark == .flagged && news.contains { $0.what == .used } }
        var picture: String { mark == .flagged ? DeviceKind.picture(device.kind, flagged: true) : DeviceKind.picture(device.kind, warm: warm, plain: device.name == nil) }
        var hidesName: Bool { device.name == nil && !device.router }
    }
    struct Verdict: Equatable { var title: String, text: String, warm = false, note = "" }

    var state = State.looking, network = "", key = "", since = Date(), now = Date(), learning = false
    var items: [Item] = [], strangers: [AroundFinding.Stranger] = [], camera: AroundFinding.Camera?
    /// On a shared network: how many others there are, and whether this Mac is closed to them.
    var others = 0, firewall: Bool?, sharing: [String]?
    /// When this Mac was awake and on the network.
    var looked: [AroundMemory.Span] = []
    var day: AroundDay?, namesBlocked = false, namesOff = false
    /// What came of asking macOS whom it checked.
    var mac = AroundWatch.MacWord.answered

    // MARK: From what was heard

    struct Source {
        var on = true, scanned = true, waited = false, linked = true
        var snapshot = LANSnapshot.empty, net: AroundMemory.Net?, strangers: [AroundFinding.Stranger] = [], passers: [String: AroundMemory.Device] = [:]
        var copies: [String: (known: String, at: Date)] = [:], mac = AroundWatch.MacWord.answered
        var flows: [String: Bytes] = [:], outside = Bytes(), firewall: Bool?, sharing: [String]?
    }

    static func make(_ x: Source, now: Date) -> DevicesReading {
        var r = DevicesReading(); let s = x.snapshot
        r.now = now; r.network = s.ssid ?? "this network"; r.key = s.networkKey; r.namesBlocked = s.discovery == .denied; r.namesOff = s.discovery == .off; r.mac = x.mac; r.firewall = x.firewall; r.sharing = x.sharing
        guard x.on else { r.state = .off; return r }
        guard x.linked else { r.state = .noNetwork; return r }
        guard x.scanned, !s.networkKey.isEmpty else { r.state = x.waited ? .unreadable : .looking; return r }
        r.since = x.net?.since ?? now; r.strangers = x.strangers
        guard let mine = x.net?.mine else { r.state = .ask; return r }
        let odd = Set(x.strangers.map(\.id))
        if !mine {
            r.state = .shared; r.others = s.devices.count { !$0.isGateway }
            // Only somebody who touched this Mac is shown by name.
            r.items = x.passers.filter { odd.contains($0.key) }.map { id, d in Item(id: id, device: d, mark: .stranger, here: s.devices.contains { $0.id == id }) }.sorted { ($0.device.first, $0.id) < ($1.device.first, $1.id) }
            if let n = x.net, n.cameraSeen != true {
                let c = s.devices.filter { CameraMakers.isCamera($0.vendor) }
                if let one = c.first { r.camera = .init(key: s.networkKey, network: r.network, count: c.count, maker: MakerName.short(one.vendor) ?? "", at: one.firstSeen) }
            }
            return r
        }
        r.state = .ours
        guard let n = x.net else { return r }
        r.learning = n.isLearning(now); r.looked = n.looked
        let there = Set(s.devices.map(\.id))
        r.items = n.devices.map { id, d in
            let twin = d.isSettled ? nil : x.copies[id].flatMap { c in n.devices[c.known].map { k in Twin(id: c.known, name: AroundText.name(k), noun: AroundText.noun(k), picture: DeviceKind.picture(k.kind, warm: false, plain: false), proof: k.proof, provedAt: k.provedAt, at: c.at, isKnown: k.isSettled) } }
            let unusual = d.freshScan(now).map { !Doors.unusual($0, on: d.kind, settled: d.isSettled).isEmpty } ?? false
            return Item(id: id, device: d, mark: d.flag != nil ? .flagged : odd.contains(id) ? .stranger : twin != nil ? .copy : d.isSettled ? .known : unusual ? .odd : n.isNew(d, now) ? .new : .open, here: there.contains(id), flow: flow(d.router ? x.outside : x.flows[d.ip] ?? Bytes(), router: d.router), twin: twin, news: d.flag?.open(now) ?? [])
        }.sorted { a, b in a.device.router != b.device.router ? a.device.router : (a.device.first, a.id) < (b.device.first, b.id) }
        let warm = r.items.filter { $0.here && $0.warm }, new = r.items.filter { $0.here && $0.mark == .new }
        r.day = day(n, now: now, odd: (warm.isEmpty ? new : warm).map(\.device.first).max()); r.day?.isWarm = !warm.isEmpty
        return r
    }

    /// What it moved in the past two minutes, in three steps.
    static func flow(_ b: Bytes, router: Bool) -> Double {
        let k: Double = router ? 10 : 1, t = Double(b.total)
        return t < 20_000 * k ? 0 : t < 2_000_000 * k ? 1 : t < 50_000_000 * k ? 2 : 3
    }

    static func day(_ n: AroundMemory.Net, now: Date, odd: Date?) -> AroundDay? {
        let end = AroundMemory.slot(now), first = end - 144
        let v = (first...end).map { t -> Int? in n.looked.contains { $0.from <= t && t <= $0.to } ? n.devices.values.count { $0.wasHere(t) } : nil }
        guard v.contains(where: { $0 != nil }) else { return nil }
        return AroundDay(values: v, end: end, odd: odd.map(AroundMemory.slot).flatMap { $0 >= first ? $0 : nil })
    }

    // MARK: What it says

    func here(_ moment: Int?) -> [Item] { items.filter { i in moment.map(i.device.wasHere) ?? i.here } }
    /// Who is on the picture: at another time, those who are here now stay as shadows.
    func shown(_ moment: Int?) -> [Item] { items.filter { i in i.here || moment.map(i.device.wasHere) == true } }
    private func clock(_ slot: Int) -> String { NetText.clock(AroundMemory.date(slot)) }

    func subtitle(_ moment: Int?) -> String {
        switch state {
        case .off: return "Not watching yet"
        case .looking, .unreadable: return AlertWords.upperFirst(network)
        case .noNetwork: return "No network"
        case .ask: return AlertWords.upperFirst(network)
        case .shared: return "\(AlertWords.upperFirst(network)), a shared network"
        case .ours:
            let n = here(moment).count, all = here(nil), warm = all.count(where: \.warm), new = all.count { $0.mark == .new }, flagged = all.count { $0.mark == .flagged }
            if let moment { return "Who shared \(network) with this Mac at \(clock(moment)): \(AroundText.devices(n))" }
            return "Who shares \(network) with this Mac: \(AroundText.devices(n))" + (warm > 0 ? ", \(warm) to look at" : new > 0 ? ", \(new) new" : flagged > 0 ? ", \(flagged) flagged" : "")
        }
    }

    func verdict(_ moment: Int?) -> Verdict {
        if let moment { return past(moment) }
        if let s = strangers.first {
            let who = s.name == "Unknown device" ? "An unknown device" : "\u{201C}\(s.name)\u{201D}", did = AroundText.did(s.reach.service, still: now.timeIntervalSince(s.reach.until) < 300)
            let went = "connected to \(AroundText.to(s.reach.service)) \(AroundText.at(s.reach.at, now: now))."
            return Verdict(title: "\(who) \(did)", text: s.joined.map { "It joined \(network) \(AroundText.at($0, now: now)) and \(went)" } ?? "It is on \(network) too, and \(went)", warm: true)
        }
        if state == .shared { return shared }
        let here = here(nil), new = here.filter { $0.mark == .new }
        // A copied name, or an unusual door: the same words as on its own page.
        if let i = here.first(where: \.warm) { let d = DeviceStory.make(i, self); return Verdict(title: d.question, text: d.text, warm: true) }
        if here.allSatisfy(\.device.router) { return Verdict(title: "No other devices found", text: "Some networks, such as guest Wi-Fi, hide devices from each other.") }
        if learning { return Verdict(title: "Getting to know this network", text: "\(AroundText.devices(here.count)) so far. From tomorrow, a new one stands out.", note: Self.quiet) }
        if let n = new.first {
            if new.count > 1 { return Verdict(title: "\(new.count) new devices are here, and all is quiet", text: "None of them has opened anything on this Mac.", note: Self.marks) }
            let says = AroundText.hint(n.device).map { "It looks like \(AroundText.a($0))." } ?? (n.device.name == nil ? "It gives no name." : "It says it is \(n.name).")
            return Verdict(title: "A new device is here, and all is quiet", text: "\(says) \(n.opened(now))", note: Self.marks)
        }
        let flagged = here.filter { $0.mark == .flagged }
        if let f = flagged.first {
            let quiet = flagged.allSatisfy { $0.news.isEmpty }, one = flagged.count == 1
            return Verdict(title: "All is quiet, even the \(one ? "one" : String(flagged.count)) you flagged", text: one ? "The \(AroundText.noun(f.device)) you flagged is here. \(f.news.first.flatMap { DeviceStory.news($0, now: now) } ?? f.opened(now, since: f.device.flag?.at))" : quiet ? "None of them opened anything on this Mac." : "Some of them changed. None opened anything on this Mac.", note: Self.quiet)
        }
        let rest = here.count { !$0.device.isSettled }
        if rest == 0 { return Verdict(title: "Everyone here belongs", text: "You know \(here.count == 2 ? "both" : "all \(here.count)") devices on \(network). No stranger has reached this Mac.", note: Self.marks) }
        return Verdict(title: "All is quiet here", text: "No stranger has reached this Mac. Nobody has said yet whose \(rest == 1 ? "1 of the \(here.count) devices is" : rest == here.count ? "these \(rest) devices are" : "\(rest) of the \(here.count) devices are").", note: Self.marks)
    }
    private static let marks = "A check mark means that macOS checked it, or that you said so."
    private static let quiet = "Pulse only listens. It sends nothing to them."

    /// On a network of strangers it matters whether this Mac is closed.
    private var shared: Verdict {
        let note = "Pulse keeps no list of people on shared networks.", open = sharing ?? []
        let who = others == 0 ? "You share this Wi-Fi with strangers" : others == 1 ? "1 stranger" : "\(others) strangers"
        guard others > 0 else { return Verdict(title: "Nobody else shows up here", text: "Some networks, such as guest Wi-Fi, hide devices from each other.", note: note) }
        if !open.isEmpty { return Verdict(title: "\(who), and this Mac is open to them", text: "\(AroundText.list(open)) \(open.count == 1 ? "is" : "are") on. Anyone here can try to connect.", warm: true, note: note) }
        if firewall == false { return Verdict(title: "\(who), and your firewall is off", text: "This Mac shares nothing, but any app that waits for connections can be reached.", warm: true, note: note) }
        if firewall == true, sharing != nil { return Verdict(title: "\(who), and this Mac is closed to \(others == 1 ? "it" : "them")", text: "You share this Wi-Fi with everyone here. Your firewall is on, and this Mac shares nothing.", note: note) }
        return Verdict(title: "\(who) on this network", text: "You share this Wi-Fi with everyone here.", note: note)
    }
    /// "Closed to all of them", while that is known.
    var isClosed: Bool { firewall == true && sharing == [] && strangers.isEmpty && others > 0 }

    private func past(_ slot: Int) -> Verdict {
        let then = here(slot), gone = items.filter { $0.here && !$0.device.wasHere(slot) }, odd = then.filter { $0.warm || $0.mark == .new }, known = then.count(where: \.device.isSettled)
        let who = odd.isEmpty ? known == then.count ? then.count == 1 ? "You know it." : "You know all of them." : known == 0 ? "Nobody has said whose they are." : "You know \(known) of them." : odd.count == 1 ? "\(odd[0].name == "Unknown device" ? "One of them" : "\u{201C}\(odd[0].name)\u{201D}") was new." : "\(odd.count) of them were new."
        let names = gone.map { $0.name == "Unknown device" ? "One unknown device" : $0.name }, list = names.count > 3 ? "\(names[0]), \(names[1]) and \(names.count - 2) more" : AroundText.list(names)
        return Verdict(title: "At \(clock(slot)), \(AroundText.devices(then.count)) \(then.count == 1 ? "was" : "were") here", text: then.isEmpty ? "Nobody else was on the network." : who + (gone.isEmpty ? "" : " \(list) \(names.count == 1 ? "was" : "were") not on the network."), warm: odd.contains(where: \.warm))
    }

    // MARK: The week

    /// `flag` is when the user flagged it, if that was this week.
    struct Row: Identifiable, Equatable { var item: Item, bars: [ClosedRange<Double>], reached: [Double], flag: Double? = nil; var id: String { item.id } }
    enum Show: String, Hashable, CaseIterable { case all, new, reached }

    /// Everyone from the past seven days, with their days on a line from 0 to 7.
    func week(calendar: Calendar = .current) -> [Row] {
        items.compactMap { row($0, calendar: calendar) }.sorted { a, b in
            if a.item.rank != b.item.rank { return a.item.rank < b.item.rank }
            if a.item.device.router != b.item.device.router { return a.item.device.router }
            if a.item.isChecked != b.item.isChecked { return a.item.isChecked }
            if a.item.hidesName != b.item.hidesName { return !a.item.hidesName }
            let c = a.item.name.localizedStandardCompare(b.item.name); return c == .orderedSame ? a.id < b.id : c == .orderedAscending
        }
    }
    /// The days of one device. Nil when it was not here this week.
    func row(_ i: Item, calendar: Calendar = .current) -> Row? {
        let start = calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: now))!
        func x(_ d: Date) -> Double {
            let day = calendar.dateComponents([.day], from: start, to: calendar.startOfDay(for: d)).day ?? 0, begin = calendar.startOfDay(for: d), end = calendar.date(byAdding: .day, value: 1, to: begin)!
            return Double(day) + d.timeIntervalSince(begin) / end.timeIntervalSince(begin)
        }
        let bars = i.device.here.compactMap { s -> ClosedRange<Double>? in
            let a = max(AroundMemory.date(s.from), start), b = min(AroundMemory.date(s.to + 1), now); return b > a ? x(a)...max(x(a), x(b)) : nil
        }
        guard !bars.isEmpty else { return nil }
        var dots: [Double] = []; for r in i.device.reached where r.at >= start { let v = x(r.at); if dots.last.map({ v - $0 > 0.06 }) ?? true { dots.append(v) } }
        return Row(item: i, bars: bars, reached: dots, flag: i.device.flag.flatMap { $0.at >= start ? x(min($0.at, now)) : nil })
    }
    static func pick(_ rows: [Row], _ show: Show, _ query: String) -> [Row] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return rows.filter { r in
            (show == .all || (show == .new ? r.item.isNews : !r.reached.isEmpty)) && (q.isEmpty || [r.item.name, r.item.sub, r.item.device.maker ?? "", r.item.device.ip, r.id].contains { $0.localizedCaseInsensitiveContains(q) })
        }
    }
}

extension AroundMemory.Device {
    /// What a scan found counts for a week. Devices change.
    func freshScan(_ now: Date) -> AroundMemory.Scan? { scan.flatMap { now.timeIntervalSince($0.at) < 7 * 86400 ? $0 : nil } }
}

extension DevicesReading.Item {
    /// Those to look at come first, then the new ones, then everybody else.
    var rank: Int { warm ? 0 : mark == .flagged ? 1 : mark == .new ? 2 : 3 }
    /// Something to look at, or somebody new.
    var isNews: Bool { warm || mark == .new }
    /// "It has opened nothing on this Mac.", or when it last did.
    func opened(_ now: Date, since: Date? = nil) -> String {
        if let since, device.reached.last.map({ $0.until < since }) ?? true { return "It opened nothing on this Mac." }
        guard let r = device.reached.last(where: { now.timeIntervalSince($0.until) < 7 * 86400 }) else { return "It has opened nothing on this Mac." }
        return "It last used \(r.service == "File Sharing" ? "your shared files" : AroundText.to(r.service)) \(AroundText.at(r.until, now: now))."
    }
}

// MARK: - The list

extension DevicesReading {
    enum Whose: String, Hashable, CaseIterable { case all, flagged, new, yours, guests, open }
    enum Column: String, Hashable { case device, whose, maker, first, address }

    /// Everyone here now, one per line.
    func list(_ show: Whose = .all, _ query: String = "", by c: Column = .device) -> [Item] {
        let q = query.trimmingCharacters(in: .whitespaces)
        func has(_ i: Item, _ w: Whose) -> Bool {
            switch w { case .all: true; case .flagged: i.mark == .flagged; case .new: i.isNews; case .yours: i.device.isSettled && !i.device.isGuest; case .guests: i.device.isGuest; case .open: !i.device.isSettled && i.mark != .flagged }
        }
        func by(_ a: String, _ b: String) -> Bool? { let o = a.localizedStandardCompare(b); return o == .orderedSame ? nil : o == .orderedAscending }
        return here(nil).filter { i in has(i, show) && (q.isEmpty || [i.name, AroundText.what(i.device), i.device.maker ?? "", i.device.ip, i.id].contains { $0.localizedCaseInsensitiveContains(q) }) }.sorted { a, b in
            let first: Bool? = switch c {
            case .device: a.rank == b.rank ? nil : a.rank < b.rank
            case .whose: by(AroundText.whose(a.device) ?? "\u{10FFFD}", AroundText.whose(b.device) ?? "\u{10FFFD}")
            case .maker: by(a.device.maker ?? "\u{10FFFD}", b.device.maker ?? "\u{10FFFD}")
            case .first: a.device.first == b.device.first ? nil : a.device.first > b.device.first
            case .address: by(a.device.ip, b.device.ip)
            }
            return first ?? by(a.name, b.name) ?? (a.id < b.id)
        }
    }
    /// Why somebody has a check mark.
    static func why(_ d: AroundMemory.Device) -> String? { d.isGuest ? "You said so" : d.proof != nil ? "macOS checked it" : d.router ? "Your own network" : d.known ? "You said so" : d.isVouched ? "You named it" : nil }
}

extension DeviceKind {
    /// The picture of a kind. A warning about something without a name shows the unknown device.
    static func picture(_ k: DeviceKind, warm: Bool, plain: Bool) -> String {
        let n = k == .mac ? "mac2" : k == .gadget ? "chip" : k.rawValue
        guard warm else { return n }
        return plain && k != .gadget ? "unknown_w" : (inOrange.contains(n) ? n : "unknown") + "_w"
    }
    private static let inOrange: Set = ["tracker", "camera", "keyboard", "phone", "chip", "speaker", "plug", "lamp"]
    /// One the user flagged. It is orange when there is such a picture, and itself when not.
    static func picture(_ k: DeviceKind, flagged: Bool) -> String { let n = picture(k, warm: false, plain: false); return flagged && (inOrange.contains(n) || n == "unknown") ? n + "_w" : n }
    /// How large it stands in the live view.
    var size: Double { switch self { case .router: 100; case .tv: 98; case .printer, .nas: 94; case .speaker: 88; case .camera: 86; case .mac: 104; case .keyboard: 104; case .tracker: 122; default: 92 } }
}

// MARK: - Where they stand

/// The places in the dome. Everybody keeps the same one while the page is open.
enum DomeSeats {
    static let nine: [(a: Double, r: Double)] = [(-2.02, 1.08), (2.95, 0.66), (0.50, 0.74), (-2.66, 1.12), (-0.98, 1.06), (2.06, 1.04), (2.72, 1.12), (1.33, 1.06), (-0.24, 1.16)]
    /// Two sides of the inner circle, and the outer one all around. The middle stays free for this Mac.
    static let many: [(a: Double, r: Double)] = [(-2.02, 1.10), (2.95, 0.62), (0.30, 0.62), (0.95, 0.70), (2.25, 0.70)] + (0..<13).map { (-1.62 + Double($0) * 0.448, 1.12) }
    static let most = 18

    static func spots(_ items: [DevicesReading.Item], moment: Int?, small: Bool) -> (spots: [Spot3D], rest: Int) {
        let odd = items.filter { moment == nil && $0.warm }, few = items.count - odd.count <= nine.count + 1
        // The newest one stands inside, on the right, where it is seen first.
        let new = moment == nil && odd.isEmpty && few ? items.filter { $0.mark == .new }.max { ($0.device.first, $0.id) < ($1.device.first, $1.id) } : nil
        // Without one, the place belongs to whom the user flagged.
        let star = new ?? (moment == nil && odd.isEmpty && few ? items.first { $0.mark == .flagged } : nil)
        let calm = items.filter { i in i.id != star?.id && !odd.contains { $0.id == i.id } }
        // Named ones first when there is not room for everyone.
        let ranked = calm.count <= nine.count ? calm : calm.enumerated().sorted { a, b in (a.element.device.router ? 0 : a.element.hidesName ? 2 : 1, a.offset) < (b.element.device.router ? 0 : b.element.hidesName ? 2 : 1, b.offset) }.map(\.element)
        let seats = calm.count <= nine.count ? nine : many, scale = (small || calm.count > nine.count ? 0.72 : 1.0), words = !small && calm.count <= nine.count
        // The last of the nine makes room on the side where somebody new stands.
        var out = zip(ranked, seats).enumerated().map { n, p -> Spot3D in
            let i = p.0, flagged = i.mark == .flagged, s = calm.count > nine.count ? p.1 : star != nil ? [2: (a: 0.62, r: 0.70), 5: (a: 1.98, r: 1.04), 7: (a: 1.52, r: 1.04), 8: (a: -0.60, r: 1.10)][n] ?? p.1 : n == 8 && !odd.isEmpty ? (a: -0.56, r: 1.16) : p.1
            let off = moment.map { !i.device.wasHere($0) } ?? false
            return Spot3D(id: i.id, picture: i.device.router || !i.warm || flagged ? i.picture : DeviceKind.picture(i.device.kind, warm: true, plain: i.device.name == nil), angle: s.a, radius: s.r, size: i.device.kind.size * scale, name: words || i.name.count < 16 ? i.name : i.name.prefix(13).trimmingCharacters(in: .whitespaces) + "\u{2026}", sub: off ? "Not here" : words ? i.mark == .new && moment == nil ? "New here" : flagged ? "You flagged it" : i.sub : "", tone: off ? .calm : i.warm || flagged ? .warm : i.mark == .new ? .fresh : .calm, checked: words && !off && i.isChecked && !flagged,
                          flow: moment == nil ? i.flow : i.device.router && !off ? 2 : 0, off: off)
        }
        if let i = star { let f = i.mark == .flagged; out.append(Spot3D(id: i.id, picture: i.picture, angle: 0.03, radius: 1.05, size: (f ? 112 : 100) * (small ? 0.72 : 1), name: i.name, sub: small ? "" : f ? "You flagged it" : "New here", tone: f ? .warm : .fresh, flow: i.flow, picked: true)) }
        // Whoever needs a look stands outside, in front, where the circle is open.
        let places = [(0.16, 1.55), (0.62, 1.62), (-0.30, 1.66), (2.5, 1.62), (1.02, 1.58)]
        for (n, i) in odd.prefix(places.count).enumerated() {
            let hot = i.mark == .stranger
            out.append(Spot3D(id: i.id, picture: i.picture, angle: places[n].0, radius: places[n].1, size: (n == 0 ? 122 : 92) * (small ? 0.72 : 1), name: i.name, sub: small ? "" : i.look ?? i.sub, tone: .warm, flow: hot ? 2 : 0, outside: true, picked: n == 0))
        }
        return (out, max(0, calm.count - seats.count) + max(0, odd.count - places.count))
    }

    /// Lights for people nobody follows. The same crowd every time for the same number.
    static func crowd(_ n: Int, from: Double, to: Double) -> [Dot3D] {
        var x: UInt64 = 9; func r() -> Double { x = x &* 6364136223846793005 &+ 1442695040888963407; return Double(x >> 33) / Double(UInt64(1) << 31) }
        return (0..<min(n, 320)).map { _ in Dot3D(angle: r() * 2 * .pi, radius: (from * from + r() * (to * to - from * from)).squareRoot(), high: r()) }
    }
}

extension DevicesReading.Item {
    /// For how much of the time this Mac looked it was here, since it first was.
    func presence(_ looked: [AroundMemory.Span]) -> (looked: Int, share: Double) {
        let from = AroundMemory.slot(device.first)
        func both(_ a: [AroundMemory.Span], _ b: [AroundMemory.Span]) -> Int { a.reduce(0) { n, x in n + b.reduce(0) { $0 + max(0, min(x.to, $1.to) - max(x.from, $1.from, from) + 1) } } }
        let all = both(looked, looked), here = both(looked, device.here)
        return (all, all == 0 ? 0 : Double(here) / Double(all))
    }
}
