import Foundation

/// Where in "On your network" or "Near you" the window is.
struct AroundWhere: Hashable, Sendable {
    enum Devices: String, CaseIterable, Sendable { case live, list, week }
    enum Air: String, CaseIterable, Sendable { case nearby, list, along, paired }
    /// `near` is one device heard over Bluetooth.
    enum Goal: Hashable, Sendable { case devices, device(String), air(Air), near(String)
        var page: PulsePage { switch self { case .air, .near: .bluetooth; default: .devices } }
    }
    /// What is open inside the page of a device: finding it, or keeping it away.
    enum Part: Hashable, Sendable { case page, find, away }
    var devices = Devices.live, air = Air.nearby
    var device: String? { didSet { if device != oldValue { part = .page } } }
    var near: String? { didSet { if near != oldValue { part = .page } } }
    var part = Part.page
    var isInside: Bool { device != nil || near != nil }

    /// The view used last on each page. A click in the side menu opens it again.
    @MainActor static func last(_ d: UserDefaults = .standard) -> AroundWhere { PageDrawing.on ? AroundWhere() : AroundWhere(devices: d.string(forKey: "aroundDevicesView").flatMap(Devices.init) ?? .live, air: d.string(forKey: "aroundAirView").flatMap(Air.init) ?? .nearby) }
    @MainActor static func remember(_ v: Devices) { if !PageDrawing.on { UserDefaults.standard.set(v.rawValue, forKey: "aroundDevicesView") } }
    @MainActor static func remember(_ v: Air) { if !PageDrawing.on { UserDefaults.standard.set(v.rawValue, forKey: "aroundAirView") } }
    init(devices: Devices = .live, device: String? = nil, air: Air = .nearby, near: String? = nil, part: Part = .page) { self.devices = devices; self.device = device; self.air = air; self.near = near; self.part = part }
    init(_ goal: Goal) { switch goal { case .devices: break; case .device(let id): device = id; case .air(let a): air = a; case .near(let id): near = id } }
}

/// The words for everything that is around this Mac.
enum AroundText {
    static let localNetworkURL = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_LocalNetwork")
    static let bluetoothURL = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings"), bluetoothPrivacyURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth")

    static func name(_ d: AroundMemory.Device) -> String { d.name?.nonEmpty ?? (d.router ? "Router" : hint(d) ?? ([.gadget, .plug, .lamp].contains(d.kind) ? "Unknown gadget" : d.maker?.nonEmpty.map { "\($0) device" } ?? "Unknown device")) }
    /// What a device without a name must be, going by its maker and what it plays.
    static func hint(_ d: AroundMemory.Device) -> String? {
        guard d.name?.nonEmpty == nil, !d.router else { return nil }
        if d.maker == "Amazon", d.services?.contains("Spotify") == true { return "Amazon Echo" }
        return d.maker == "Sony" && d.kind == .console ? "PlayStation" : nil
    }
    /// Whose it is, once macOS or the user said so.
    static func whose(_ d: AroundMemory.Device) -> String? {
        if d.isGuest { return "A guest\u{2019}s" }
        return d.proof == .owner || d.router || d.known && d.whose == .mine ? "Yours" : d.proof == .family ? "Family" : d.isVouched ? "You know it" : nil
    }
    /// "iPhone", "MacBook Air", "printer": what to call it in a sentence.
    static func noun(_ d: AroundMemory.Device) -> String {
        for p in ["MacBook Air", "MacBook Pro", "MacBook", "Mac mini", "Mac Studio", "iMac", "iPhone", "iPad", "Apple TV", "HomePod", "Apple Watch", "PlayStation", "Xbox", "Echo"] where d.name?.localizedCaseInsensitiveContains(p) == true { return p }
        if let m = model(d.model) ?? hint(d) { return m }
        switch d.kind { case .mac: return "computer"; case .tv: return "TV"; case .nas: return "shared drive"; case .unknown: return "device"; case .buds: return "headset"; case .gadget: return "gadget"; case .plug: return d.name == nil ? "gadget" : "plug"; case .lamp: return d.name == nil ? "gadget" : "lamp"; default: return d.kind.word.lowercased() }
    }
    static func a(_ noun: String) -> String { ("AEIOUaeiou".contains(noun.prefix(1)) ? "an " : "a ") + noun }
    /// The line under a name in the list.
    static func what(_ d: AroundMemory.Device) -> String {
        d.router ? "Your way to the internet" : model(d.model) ?? (d.kind == .nas ? "Shared drive" : d.kind.word.nonEmpty) ?? (d.hidden ? "Hides its address" : "Does not say what it is")
    }
    /// The line under a name: what it is or who made it.
    static func sub(_ d: AroundMemory.Device, yours: Bool = false) -> String {
        if d.router { return name(d) == "Router" ? d.maker ?? "" : "Router" }
        if yours, let w = whose(d) { return w }
        if let m = model(d.model), d.name?.localizedCaseInsensitiveContains(m) != true { return m }
        if d.name == nil, d.kind == .gadget { return d.maker.map { "\($0) chip" } ?? d.ip }
        if d.name == nil { return d.kind == .unknown || d.hidden && d.kind == .phone ? (d.hidden ? "Hides its address" : d.ip) : d.kind.word }
        return d.maker ?? d.kind.word.nonEmpty ?? d.ip
    }
    static func model(_ m: String?) -> String? {
        guard let m else { return nil }
        for (k, w) in [("AppleTV", "Apple TV"), ("AudioAccessory", "HomePod"), ("iPhone", "iPhone"), ("iPad", "iPad"), ("MacBook", "MacBook"), ("Macmini", "Mac mini"), ("iMac", "iMac"), ("Mac", "Mac"), ("Watch", "Apple Watch")] where m.hasPrefix(k) { return w }
        return nil
    }
    static func list(_ names: [String]) -> String {
        names.count < 2 ? names.first ?? "" : names.count > 3 ? "\(names[0]), \(names[1]) and \(names.count - 2) more" : names.dropLast().joined(separator: ", ") + " and " + names.last!
    }
    static func devices(_ n: Int) -> String { NetText.count(n, "device", "devices") }

    /// "is in your shared files", or what it did a while ago.
    static func did(_ service: String, still: Bool) -> String {
        switch service {
        case "File Sharing": still ? "is in your shared files" : "was in your shared files"
        case "Screen Sharing", "Remote Management": still ? "is connected to your screen" : "was connected to your screen"
        case "Remote Login": still ? "is logged in, or trying to" : "tried to log in to this Mac"
        case "a website": still ? "is on a website this Mac runs" : "opened a website this Mac runs"
        case let s where isShared(s): still ? "is using \(s)" : "used \(s)"
        default: still ? "is connected to \(to(service))" : "connected to \(to(service))"
        }
    }
    static func to(_ service: String) -> String { service.hasPrefix("port ") ? "an app on \(service)" : service }
    /// Whether macOS has a switch for it.
    static func isShared(_ service: String) -> Bool { ReachedService.shared.contains(service) }
    /// The app to quit, when it has a name.
    static func app(_ service: String) -> String? { isShared(service) || service == "a website" || service.hasPrefix("port ") ? nil : service }

    /// "at 2:02 PM", "yesterday at 9:12 AM", "on Dec 16".
    static func at(_ d: Date, now: Date, calendar: Calendar = .current) -> String {
        switch AlertWords.days(since: d, now: now, calendar: calendar) { case 0: "at \(AlertWords.clock(d, calendar: calendar))"; case 1: "yesterday at \(AlertWords.clock(d, calendar: calendar))"; default: "on \(AlertWords.day(d, now: now, calendar: calendar))" }
    }
    static func hours(_ t: TimeInterval) -> String { let h = Int(t / 3600); return h < 1 ? "less than an hour" : h == 1 ? "an hour" : h < 48 ? "\(h) hours" : "\(h / 24) days" }
    static func size(_ b: UInt64) -> String { AIFacts.size(b) }

    // MARK: Alerts

    static func alert(_ g: AlertGroup, now: Date, calendar: Calendar) -> AlertText? {
        let c = g.context, when = AlertWords.moment(g.lead.startedAt, now: now, calendar: calendar, inSentence: true)
        func v(_ k: String) -> String? { AlertWords.value(c, k) }
        func time(_ k: String) -> String? { v(k).flatMap(TimeInterval.init).map { at(Date(timeIntervalSince1970: $0), now: now, calendar: calendar) } }
        let net = v("ssid") ?? "this network"
        func t(_ row: String, _ sub: String, _ title: String? = nil, what: String, matters: String, step: String, _ why: String, then: [String] = [], thenTitle: String = "If you do not know it", fine: Bool = false) -> AlertText {
            AlertText(row: row, sub: sub, title: title ?? row, when: AlertWords.upperFirst(when), what: what, matters: matters, step: step, why: why, then: then, thenTitle: thenTitle, isFine: fine)
        }
        switch g.key {
        case "around.stranger":
            let service = v("service") ?? "File Sharing", who = v("who").flatMap { $0 == "Unknown device" ? nil : $0 }, joined = time("joined")
            let still = v("until").flatMap(TimeInterval.init).map { now.timeIntervalSince1970 - $0 < 600 } ?? true
            let files = service == "File Sharing", row = files ? "A stranger \(still ? "is" : "was") in your shared files" : "A stranger reached this Mac"
            return t(row, joined.map { "It joined \(net) \($0)" } ?? "On \(net)", "\(who.map { "\u{201C}\($0)\u{201D}" } ?? "An unknown device") \(did(service, still: still))",
                     what: "\(who ?? "A device") at \(v("ip") ?? "an address") on \(net) connected to \(to(service)) on this Mac\(joined.map { ". It joined \($0)" } ?? "").",
                     matters: files ? "It can. It may see or copy what you share. A guest you let in is the most common reason." : "It can. Someone on this network may be trying what this Mac lets in.",
                     step: "Do you know this device?", "Ask who is visiting. If it is yours or a guest's, say so and Pulse stops asking.",
                     then: [isShared(service) ? "Turn off \(service) in System Settings, under General, Sharing." : "Quit \(app(service) ?? "the app that lets others in"), or turn on the firewall.", "Change your Wi-Fi password. Every device then has to sign in again."])
        case "around.copy":
            let name = v("who") ?? "A device you know"
            let makers = v("other") != nil && v("maker") != nil && v("other") != v("maker")
            return t("Two devices use one name", name, "A second device calls itself \u{201C}\(name)\u{201D}", what: makers ? "\u{201C}\(name)\u{201D} on \(net) is made by \(v("other")!). Now a device made by \(v("maker")!) uses the same name." : "The \u{201C}\(name)\u{201D} you know is on \(net). Now a second device uses the same name, and nothing confirms it.",
                     matters: "Not often. But a copy can make you send something to the wrong device.", step: "Did you add a device with that name?", "If you did, say you know it. If not, do not send anything to \u{201C}\(name)\u{201D} for now.",
                     then: ["Look for it in the list of devices of your router.", "Change your Wi-Fi password."])
        case "around.camera":
            let n = Int(v("count") ?? "1") ?? 1
            return t(n == 1 ? "There is a camera on this network" : "There are \(n) cameras on this network", "\(net), made by \(v("maker") ?? "a camera maker")", what: "Pulse knows it by its maker, \(v("maker") ?? "a company that makes cameras"). It cannot tell where the camera is or what it sees.",
                     matters: "Usually not. Most of them watch a lobby or a shop.", step: "If you sleep here, look around your room", "Cameras hide best in things that belong there: a smoke alarm, a clock, a charger, a lamp.",
                     then: ["Turn off the lights and shine your phone's light around slowly. A lens gives a small, bright reflection.", "Look at what points at the bed or the bathroom.", "Found one? Do not touch it. Take a picture, leave, and tell the police."], thenTitle: "Where to look")
        case "around.tracker":
            let n = Int(v("places") ?? "2") ?? 2, first = v("first"), long = v("hours").flatMap(Int.init).map { hours(Double($0) * 3600) } ?? "a while"
            return t("A tracker has stayed with you", "At \(n) places with you", "A tracker has stayed with you for \(long)", what: "An AirTag or similar was near this Mac at \(n) places\(first.map { ", since \($0)" } ?? ""). It is not yours, as far as Pulse can tell, and its owner is not near it.",
                     matters: "It can. It tells its owner where it is, and so where you are.", step: "Look for it close to you", "In your bag, coat pockets, laptop sleeve, and under the car seat.",
                     then: ["Hold your phone to its white side. It shows the number of the tracker, and how to turn it off.", "Do you feel unsafe? Go where other people are, and call the police. Keep the tracker."], thenTitle: "When you find it")
        case "around.input":
            let kind = v("types") == "no" ? "mouse" : "keyboard", name = v("name") ?? "It"
            return t("A new \(kind) was added", kind == "mouse" ? "It can click anything on this Mac" : "It can type anything on this Mac", what: "\u{201C}\(name)\u{201D} is now paired with this Mac over Bluetooth.",
                     matters: kind == "mouse" ? "Not if you added it. If not, someone nearby could move your pointer and click." : "Not if you added it. If not, someone nearby could type on this Mac, even commands.",
                     step: "Did you add it?", "If you did, say so. If not, remove it in Bluetooth settings now.", then: ["Open Bluetooth settings, find \u{201C}\(name)\u{201D}, and choose Forget This Device.", "Lock this Mac when you walk away from it."], thenTitle: "If you did not add it")
        case "around.flag": return flag(c, net, t: t, clock: time)
        case "around.popups":
            return t("Someone sends fake pop-ups", "Over Bluetooth, near you", "Someone near you sends a flood of fake pop-ups", what: "Pulse heard about \(v("count") ?? "30") devices at once that all want to be paired. They are one sender pretending.",
                     matters: "It is mostly a prank. It fills phones with pop-ups, and this Mac is fine.", step: "Say no to anything that wants to pair", "It ends when the sender leaves, or when you do.", then: ["Turn off Bluetooth on your phone for a while."], thenTitle: "If your phone keeps asking", fine: true)
        default: return nil
        }
    }

    /// The gadget, speaker or phone the user flagged did something.
    private static func flag(_ c: [String: String], _ net: String, t: (String, String, String?, String, String, String, String, [String], String, Bool) -> AlertText, clock: (String) -> String?) -> AlertText {
        func v(_ k: String) -> String? { AlertWords.value(c, k) }
        let row = flagRow(c), noun = v("noun") ?? "device", at = clock("evidence_ts") ?? "just now", new = v("text") ?? "", away = v("away").flatMap(TimeInterval.init).map(hours)
        let find = "Find out what it is: unplug things one by one while Pulse watches.", block = "Block it in the app of your router."
        switch v("what") {
        case "used":
            return t(row, "It connected to \(to(new)) \(at)", nil, "The \(noun) you flagged is at \(v("ip") ?? "an address") on \(net). It connected to \(to(new)) on this Mac \(at).", new == "File Sharing" ? "It can. It may see or copy what you share." : "It can. Someone may be trying what this Mac lets in.",
                     isShared(new) ? "Turn off \(new) if you do not need it" : "Quit \(app(new) ?? "the app that lets others in")", isShared(new) ? "It is in System Settings, under General, Sharing. Then nobody can use it." : "Or turn on the firewall, so nobody else gets in.", [find, block], "What else you can do", false)
        case "name":
            return t(row, "It now calls itself \u{201C}\(new)\u{201D}", nil, "The \(noun) you flagged on \(net) has a new name, \u{201C}\(new)\u{201D}.", "Usually not. An update or a reset can change a name. It can also mean that somebody changed it.", "Did somebody at home change it?", "If so, nothing is wrong. If not, find out what it is.", [find, block], "If nobody did", true)
        case "address":
            return t(row, "It is now at \(new)", nil, "The \(noun) you flagged on \(net) is now at \(new).", "Usually not. Routers hand out new addresses now and then.", "Nothing to do now", "Look at it if other things changed too.", [find, block], "If you do not trust it", true)
        case "left":
            return t(row, "It was last here \(at)", nil, "Pulse has not seen the \(noun) you flagged on \(net) for more than an hour.", "Usually not. Somebody may have unplugged it, or its battery is empty.", "Did you unplug something?", "Then that was probably it.", [], "", true)
        case "back" where v("key") == "air":
            return t(row, away.map { "It was away for \($0)" } ?? "It is near this Mac", nil, "This Mac hears the \(noun) you flagged again, over Bluetooth\(away.map { ", after \($0)" } ?? "").", "Usually not. It cannot use this Mac unless you pair it.", "Look at who is near you", "\u{201C}Find it\u{201D} on its page shows how close it is.", [], "", true)
        case "back":
            return t(row, away.map { "It was away for \($0)" } ?? "It joined \(net) again", nil, "The \(noun) you flagged is on \(net) again\(away.map { ", after \($0)" } ?? "").", "Usually not. Somebody may have plugged it in again.", "Did you plug something in?", "Then that was probably it.", [find, block], "If nobody did", true)
        default:
            let w = Doors.word(Int(new) ?? 0)
            return t(row, "Door \(new) is open, \(AlertWords.lowerFirst(w.name))", nil, "The scan of today found an open door on the \(noun) you flagged that was closed before. \(w.says)", "It can. Something changed on it.", "See what is open on it", "An update can open a door. So can somebody who changed it.", [find, block], "If you do not trust it", false)
        }
    }
    static func flagRow(_ c: [String: String]) -> String {
        let n = "The flagged \(c["noun"] ?? "device")"
        switch c["what"] { case "used": return "\(n) used this Mac"; case "name": return "\(n) has a new name"; case "address": return "\(n) has a new address"; case "left": return "\(n) left"; case "back": return "\(n) is back"; default: return "\(n) opened a door" }
    }

    /// The same event, once it is over.
    static func past(_ key: String, _ c: [String: String]) -> (title: String, sub: String)? {
        let net = AlertWords.value(c, "ssid").map { "On \($0)" } ?? "On this network"
        switch key {
        case "around.stranger": return ("A stranger \(did(c["service"] ?? "File Sharing", still: false))", net)
        case "around.copy": return ("Two devices used one name", AlertWords.value(c, "who") ?? net)
        case "around.camera": return ("A camera was on the network", net)
        case "around.tracker": return ("A tracker stayed with you", "At \(AlertWords.value(c, "places") ?? "2") places")
        case "around.input": return ("A new \(c["types"] == "no" ? "mouse" : "keyboard") was added", AlertWords.value(c, "name") ?? "Over Bluetooth")
        case "around.popups": return ("Someone sent fake pop-ups", "Over Bluetooth")
        case "around.flag": return (flagRow(c).replacingOccurrences(of: " is back", with: " came back").replacingOccurrences(of: " has a new", with: " got a new"), AlertWords.value(c, "key") == "air" ? "Over Bluetooth" : net)
        default: return nil
        }
    }

    static func buttons(_ g: AlertGroup) -> [AlertButton] {
        let c = g.context, look = AlertButton(.around(.device(c["id"] ?? "")), "See this device")
        switch g.key {
        case "around.stranger": return [AlertButton(.allow, "I know this device", .main), look] + (c["flag"] == "yes" ? [AlertButton(.flag(c["id"] ?? ""), "Flag it")] : []) + (isShared(c["service"] ?? "") ? IncidentTemplates.sharingURL.map { [AlertButton(.open($0), "Open Sharing settings")] } ?? [] : [])
        case "around.copy": return [AlertButton(.allow, "I know it", .main), look]
        case "around.camera": return [AlertButton(.around(.devices), "See this network", .main)]
        case "around.tracker": return [AlertButton(.around(.air(.along)), "See where it joined you", .main), AlertButton(.allow, "I know whose it is")]
        case "around.flag":
            let page = AlertButton(.around(c["key"] == "air" ? .near(c["id"] ?? "") : .device(c["id"] ?? "")), "See details", .main)
            return [page] + (c["what"] != "used" ? [AlertButton(.allow, "That is fine")] : isShared(c["text"] ?? "") ? IncidentTemplates.sharingURL.map { [AlertButton(.open($0), "Sharing settings")] } ?? [] : [])
        case "around.input": return [AlertButton(.allow, "I added it", .main)] + (bluetoothURL.map { [AlertButton(.open($0), "Open Bluetooth settings")] } ?? [])
        default: return []
        }
    }

    /// The large picture in the menu's list.
    static func picture(_ g: AlertGroup) -> String? { g.key == "around.flag" ? g.context["picture"] ?? "unknown_w" : picture(g.key) }
    static func picture(_ key: String) -> String? {
        switch key { case "around.flag": "unknown_w"; case "around.stranger", "around.copy": "unknown_w"; case "around.camera": "camera_w"; case "around.tracker": "tracker_w"; case "around.input": "keyboard_w"; default: nil }
    }
}

/// One alert for each thing the rules found.
@MainActor final class AroundDetector: MultiDetector {
    let id = "around"
    private weak var watch: AroundWatch?
    init(_ watch: AroundWatch?) { self.watch = watch }

    func evaluateAll(signals: Signals) -> [Incident] { (watch?.findings(now: signals.timestamp) ?? []).map(Self.incident) }

    static func incident(_ f: AroundFinding) -> Incident {
        // Those that are told right away count as security. The others wait in the menu.
        func make(_ kind: String, _ told: Bool, _ sig: String, _ at: Date, reopen: TimeInterval = 86400, _ c: [String: String?]) -> Incident {
            var ctx = c.compactMapValues { $0 }; ctx["evidence_ts"] = ctx["evidence_ts"] ?? String(Int(at.timeIntervalSince1970))
            return Incident(category: told ? .security : .network, severity: .watch, detectorID: "around.\(kind)", templateKey: "around.\(kind)", context: ctx, signature: "around:\(kind):\(sig)", startedAt: at, reopenWindow: reopen)
        }
        switch f {
        case .stranger(let s): return make("stranger", true, "\(s.key)|\(s.id)", s.reach.at, ["who": s.name, "id": s.id, "ip": s.ip, "mac": s.mac, "ssid": s.network, "service": s.reach.service, "until": String(Int(s.reach.until.timeIntervalSince1970)), "joined": s.joined.map { String(Int($0.timeIntervalSince1970)) }, "flag": s.canFlag ? "yes" : nil])
        case .copy(let s): return make("copy", false, "\(s.key)|\(s.id)", s.at, ["who": s.name, "id": s.id, "ssid": s.network, "maker": s.maker.nonEmpty, "other": s.other.nonEmpty])
        case .camera(let s): return make("camera", false, s.key, s.at, ["ssid": s.network, "count": String(s.count), "maker": s.maker])
        case .tracker(let t): return make("tracker", true, t.id, t.from, ["places": String(t.places.count), "first": t.places.first, "hours": String(max(1, Int(t.until.timeIntervalSince(t.from) / 3600)))])
        case .input(let p): return make("input", true, p.address, p.at, ["name": p.name, "types": p.types ? "yes" : "no"])
        case .flagged(let f):
            let e = f.event
            // One alert for all its visits. Everything else happens once.
            return make("flag", true, "\(f.key)|\(f.id)|\(e.what == .used ? "used" : e.id)", e.at, ["key": f.key, "id": f.id, "who": f.name, "noun": f.noun, "picture": f.picture, "ssid": f.network.nonEmpty, "ip": f.ip.nonEmpty, "what": e.what.rawValue, "text": e.text, "away": e.away.map { String(Int($0)) }, "until": f.until.map { String(Int($0.timeIntervalSince1970)) }])
        case .popups(let at, let n): return make("popups", false, "air", at, reopen: 3600, ["count": String(n / 10 * 10)])
        }
    }
}

extension AroundWatch {
    /// An answer to an alert, or one that was taken back.
    func allowed(_ signature: String, _ yes: Bool) {
        let p = signature.components(separatedBy: ":"); guard p.count >= 3, p[0] == "around" else { return }
        let rest = p.dropFirst(2).joined(separator: ":")
        switch p[1] {
        case "stranger", "copy": if let i = rest.lastIndex(of: "|") { setKnown(String(rest[..<i]), String(rest[rest.index(after: i)...]), yes) }
        case "camera": setCameraSeen(rest, yes)
        case "tracker": yes ? knowTracker(rest) : askAgain(rest)
        case "input": setPairedKnown(rest, yes)
        case "flag": let f = rest.components(separatedBy: "|"); if f.count >= 3 { flagDone(f.dropLast(2).joined(separator: "|"), f[f.count - 2], f[f.count - 1], yes) }
        default: break
        }
    }
}
