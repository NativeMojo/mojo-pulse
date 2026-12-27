import CoreBluetooth
import SwiftUI

/// How near something was at one moment, 0 for far and 1 for right here.
struct AirSignal: Equatable, Sendable { var at: Date, near: Double }

/// One device heard over Bluetooth, and everything this Mac knows about it.
struct AirOne: Equatable {
    var id: String, name: String, named = true, kind = DeviceKind.unknown, what = "", tie: AirReading.Tie?
    /// 1 to 4. 0 when it is not heard.
    var level = 0, since: Date?, last: Date?, maker: String?, device: String?
    var connected = false, glasses = false, lost = false, along: AirReading.Tracker?, places: [String] = [], own = false
    var card: AirReading.Card?, said: AroundMemory.Air?, scan: AroundMemory.AirScan?, signals: [AirSignal] = []
    var battery: (text: String, at: Date?)?

    static func == (a: AirOne, b: AirOne) -> Bool {
        a.id == b.id && a.name == b.name && a.named == b.named && a.kind == b.kind && a.what == b.what && a.tie == b.tie && a.level == b.level && a.since == b.since && a.last == b.last && a.maker == b.maker && a.device == b.device
            && a.connected == b.connected && a.glasses == b.glasses && a.lost == b.lost && a.along == b.along && a.places == b.places && a.own == b.own && a.card == b.card && a.said == b.said && a.scan == b.scan && a.signals == b.signals && a.battery?.text == b.battery?.text
    }

    /// Phones, watches, computers and glasses belong to a person. Pulse leaves them alone.
    var isPerson: Bool { glasses || [.phone, .tablet, .mac, .watch].contains(kind) }
    /// Heard under one number for longer than any phone keeps one.
    func isSteady(_ now: Date) -> Bool { said != nil || since.map { (last ?? now).timeIntervalSince($0) > 1200 } ?? false }
    /// Whether a scan, a flag and "Find it" are fair.
    func isOpen(_ now: Date) -> Bool { !isPerson && !lost && along == nil && (named || isSteady(now)) }
    var isYours: Bool { [.paired, .account, .network, .said].contains(tie) }

    static func make(_ id: String, _ x: AirReading.Source, _ r: AirReading, now: Date) -> AirOne? {
        let real = id == "tracker" ? r.tracker?.id ?? id : id, along = r.tracker.flatMap { $0.id == real ? $0 : nil }
        let said = x.memory.air?[real], pair = x.paired.first { $0.address == real }
        // A paired device is often heard under its name too.
        let low = pair?.name.lowercased(), heard = x.heard.filter { $0.id.uuidString == real || low != nil && $0.name?.lowercased() == low }, d = heard.max { $0.lastSeen < $1.lastSeen }
        guard d != nil || pair != nil || said != nil || along != nil else { return nil }
        let name = pair?.name ?? d?.name?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty ?? said?.name, near = r.near.first { $0.id == real } ?? r.unnamed.first { $0.id == real }
        let own = name.flatMap { x.own[$0.lowercased()] }, card = r.cards.first { $0.id == real } ?? name.flatMap { n in r.cards.first { $0.name.lowercased() == n.lowercased() } }
        var o = AirOne(id: real, name: "", tie: nil)
        o.glasses = d?.companyID.map { AirRules.glasses[$0] != nil } ?? false; o.lost = d?.isTracker ?? false; o.along = along; o.card = card; o.said = said; o.device = own?.device
        o.tie = card != nil ? .paired : said?.whose.map { $0 == .mine ? .said : .guest } ?? own?.tie; o.own = own != nil
        o.kind = along != nil || o.lost ? .tracker : card?.kind ?? said?.kind ?? own.flatMap { $0.kind == .unknown ? nil : $0.kind } ?? d.map { AirReading.kind($0, name ?? "") } ?? .unknown
        o.named = name != nil && along == nil && !o.lost; o.maker = d?.maker ?? said?.maker
        o.name = along != nil ? "A tracker, not yours" : o.lost ? "Tracker passing by" : o.glasses ? "Camera glasses" : name ?? near?.name ?? o.maker.map { "\($0) device" } ?? "Unnamed device"
        o.what = own?.what ?? near?.what ?? ""
        o.connected = pair?.connected == true; o.since = along?.from ?? heard.map(\.firstSeen).min(); o.last = o.connected ? now : d?.lastSeen ?? said?.last ?? card.flatMap { $0.at == .distantPast ? nil : $0.at }
        // A listen comes every few minutes, so somebody counts as here a little longer than that.
        let end = x.heard.map(\.lastSeen).max() ?? now
        if o.connected { o.level = pair?.strength.map { AirReading.level(Double($0)) } ?? 4 } else if let d, end.timeIntervalSince(d.lastSeen) < 60, now.timeIntervalSince(d.lastSeen) < 900 { o.level = AirReading.level(d.rssi) }
        o.scan = said?.scan ?? x.scans[real]
        o.signals = (Set(heard.map(\.id.uuidString)).union([real])).flatMap { x.signals[$0] ?? [] }.sorted { $0.at < $1.at }
        if let along { o.places = x.memory.tags[along.id]?.places.map { p in x.memory.stays.last { $0.place == p }?.name ?? x.memory.nets[p]?.name ?? "another network" } ?? [] }
        if o.tie == .paired, let b = x.batteries.first(where: { $0.name.lowercased() == o.name.lowercased() }), !b.components.isEmpty {
            o.battery = (AlertWords.upperFirst(b.components.map { c in ((c.label.map { "\($0.lowercased()) " }) ?? "") + "\(c.percent)%" }.joined(separator: ", ")), b.updatedAt)
        }
        return o
    }
}

/// Words for something heard over Bluetooth.
enum AirText {
    static func noun(_ k: DeviceKind) -> String {
        switch k { case .phone: "phone"; case .tablet: "tablet"; case .mac: "computer"; case .tv: "TV"; case .speaker: "speaker"; case .watch: "watch"; case .buds: "headphones"; case .keyboard: "keyboard"; case .tracker: "tracker"; case .printer: "printer"; case .camera: "camera"; case .console: "game console"; case .plug: "plug"; case .lamp: "lamp"; case .router: "router"; case .nas: "drive"; case .gadget, .unknown: "device" }
    }
}

/// What the page of one Bluetooth device says. From the design signed off on 2026-12-27.
struct NearStory: Equatable {
    enum Act: Equatable { case find, settings, scan, scanNow, cancel, stop, mine, change, flag, unflag, network(String), joined, know, added, list }
    struct Button: Equatable { var act: Act, label: String; var main = false }
    struct Tip: Equatable { var icon: String, tone = PKTone.neutral, title: String, text: String, act: Act? = nil, label = "" }
    /// A scan the user started: the question before the first one, while it runs, and no answer.
    enum Stage: Equatable { case none, asks, running(Double), failed }

    var title: String, subtitle = "", picture = "unknown", tone = AroundTone.say, level = 0, pill = DeviceStory.Pill(icon: "waveform", text: "")
    var question = "", text = "", buttons: [Button] = [], note = "", head = "What Pulse knows", lines: [DeviceStory.Line] = [], tips: [Tip] = [], progress: Double?

    static func make(_ o: AirOne, _ stage: Stage = .none, now: Date, carried: Bool = true) -> NearStory {
        typealias Line = DeviceStory.Line
        let noun = AirText.noun(o.kind), many = o.kind == .buds || o.glasses, them = many ? "them" : "it", they = many ? "They" : "It", are = many ? "are" : "is"
        var s = NearStory(title: o.name); s.level = o.level
        s.picture = o.said?.flag != nil ? DeviceKind.picture(o.kind, flagged: true) : o.glasses ? "glasses" : o.along != nil ? "tracker_w" : o.kind == .mac ? "mac2" : o.kind == .unknown && o.isPersonal ? "phone" : o.kind.rawValue
        s.pill = o.level > 0 ? .init(icon: "waveform", text: AirReading.words[o.level - 1]) : .init(icon: "questionmark.circle", text: o.isYours || o.said?.flag != nil ? "No signal" : "Gone")
        s.subtitle = subtitle(o, now)
        let open = o.isOpen(now)
        let find = carried ? [Button(act: .find, label: "Find it")] : [], flag = Button(act: .flag, label: "Flag it"), mine = Button(act: .mine, label: "It is mine"), scan = Button(act: .scan, label: "Scan this device", main: true)
        func first(_ b: [Button]) -> [Button] { var b = b; if !b.isEmpty { b[0].main = true }; return b }

        // What is worth knowing about anybody.
        let pairedLine = Line(icon: "link", who: "This Mac", title: "Not paired", text: "It cannot play, type or read anything here.", tone: .ok, word: "Good")
        let nameLine = !o.named ? Line(icon: "tag", who: "Its name", title: "It gives no name", text: o.isPersonal ? "Most phones and watches do this." : "Many small devices do this.", tone: .none, word: "No name")
            : o.own ? Line(icon: "tag", who: "Its name", title: o.name, text: "The same name is on your network.", tone: .say, word: "A clue") : Line(icon: "tag", who: "Its name", title: o.name, text: "Any device can use any name.", tone: .say, word: "A claim")
        let makerLine = o.maker.map { Line(icon: "building.2", who: "Its maker", title: $0, text: "Its signal says so.", tone: .say, word: "A clue") } ?? Line(icon: "building.2", who: "Its maker", title: "It does not say", text: open ? "A scan may tell you." : "Its signal names no company.", tone: .none, word: open ? "Not yet" : "Not known")
        let numberLine: Line = o.isSteady(now) ? (o.isPerson || o.isPersonal ? Line(icon: "number", who: "Its number", title: "The same since \(when(o.since, now))", text: "So it stays close by, and is not just passing.", tone: .say, word: "A clue") : Line(icon: "number", who: "Its number", title: "Always the same", text: "Phones change theirs all the time. This is no phone.", tone: .say, word: "A clue"))
            : o.isPerson || o.isPersonal ? Line(icon: "number", who: "Its number", title: "Changes every few minutes", text: "So nobody can follow it. Pulse cannot either.", tone: .none, word: "On purpose") : Line(icon: "number", who: "Its number", title: "The same so far", text: "A phone changes its number after about 15 minutes.", tone: .none, word: "Not yet")
        s.lines = [pairedLine, nameLine, makerLine, numberLine]
        let calm = Tip(icon: "checkmark", tone: .ok, title: "You do not need to do anything", text: "Pulse forgets \(them) when \(they.lowercased()) leave\(many ? "" : "s").")
        let pair = Tip(icon: "link", title: many ? "Are they yours?" : "Is it yours?", text: [.speaker, .buds, .tv].contains(o.kind) ? "Pair \(them) with this Mac to play sound on \(them)." : o.kind == .keyboard ? "Pair it with this Mac to type with it." : "Pair \(them) with this Mac to use \(them).", act: .settings, label: "Open Bluetooth settings")
        let ask = Tip(icon: "person", title: "Ask who brought \(them)", text: "Somebody at home, or a guest.")
        s.tips = [calm, ask, pair]

        if let t = o.along {
            s.tone = .warm; s.question = "This tracker has stayed with you for \(AroundText.hours(t.until.timeIntervalSince(t.from)))"
            s.text = "It is not yours, and its owner is not near it.\(o.level == 4 ? " Right now it is within reach of this Mac." : o.level == 3 ? " Right now it is in the same room." : o.level > 0 ? " Right now it is near this Mac." : "")"
            s.buttons = first(find + [Button(act: .joined, label: "See where it joined you"), Button(act: .know, label: "I know whose it is")])
            s.lines = [Line(icon: "point.topleft.down.to.point.bottomright.curvepath", who: "Places", title: "With you at \(t.places) places", text: (o.places.count < 4 ? o.places.dropLast().joined(separator: ", ") + (o.places.count > 1 ? " and " : "") + (o.places.last ?? "") : AlertWords.list(o.places)) + ".", tone: .warm, word: "Careful"), Line(icon: "tag", who: "What it is", title: "An AirTag or similar", text: "It sends the signal of a lost item.", tone: .say, word: "A clue"),
                       Line(icon: "person", who: "Its owner", title: "Not near it", text: "Its signal says so.", tone: .warm, word: "Careful"), Line(icon: "number", who: "Its number", title: "The same since \(when(t.from, now))", text: "So it is one tracker, not several.", tone: .say, word: "A clue")]
            s.tips = [Tip(icon: "magnifyingglass", tone: .watch, title: "Look close to you", text: "Bag, coat pockets, laptop sleeve, and under the car seat."), Tip(icon: "iphone.radiowaves.left.and.right", title: "Hold your phone to it", text: "The white side shows its number, and how to turn it off."), Tip(icon: "exclamationmark.shield", tone: .watch, title: "Do you feel unsafe?", text: "Go where other people are, and call the police. Keep the tracker.")]
        } else if let f = o.said?.flag {
            s.tone = .warm; s.question = "You flagged \(many ? "these" : "this") \(noun)"
            let back = f.open(now).first { $0.what == .back }
            s.text = (back.map { "\(they) came back \(AroundText.at($0.at, now: now))\($0.away.map { ", after \(AroundText.hours($0))" } ?? ""). " } ?? "") + "Pulse tells you when \(they.lowercased()) \(are) near again. That works because \(many ? "their" : "its") number stays the same."
            s.buttons = [Button(act: .unflag, label: "Remove the flag")] + find + (o.scan == nil && o.level > 0 ? [Button(act: .scan, label: "Scan this device")] : []); s.pill.icon = o.level > 0 ? "flag" : s.pill.icon
            s.tips = [ask, pair]
        } else if let c = o.card {
            s.tone = .ok
            if c.new {
                s.tone = .warm; s.picture = "keyboard_w"; let k = c.types ? "keyboard" : "mouse"
                s.question = "Is this \(k) yours?"; s.text = "It was paired \(Calendar.current.isDate(c.first, inSameDayAs: now) ? "today " : "")\(AroundText.at(c.first, now: now)). A \(k) can \(c.types ? "type anything on this Mac" : "move your pointer and click on anything")."
                s.buttons = [Button(act: .added, label: "I added it", main: true), Button(act: .settings, label: "Remove it in settings")]
            } else if o.level == 0, o.last.map({ now.timeIntervalSince($0) < 86400 }) ?? false {
                s.question = "Pulse does not hear \(them)"; s.text = o.kind == .buds ? "They may be in their case, or the battery is empty. They were last \(o.signals.isEmpty ? "used" : "heard") \(AroundText.at(o.last!, now: now))." : "It may be off, or too far away. It was last \(o.signals.isEmpty ? "used" : "heard") \(AroundText.at(o.last!, now: now))."
                s.buttons = first(find + [Button(act: .settings, label: "Open Bluetooth settings")])
            } else {
                s.question = "\(many ? "These are" : "This is") your \(noun)"
                s.text = "\(they) \(are) paired with this Mac\(o.connected ? ", and connected right now" : ", but not connected right now")."
                s.buttons = first(find + [Button(act: .settings, label: "Open Bluetooth settings")])
            }
            s.lines = [Line(icon: "link", who: "This Mac", title: "Paired", text: "It may use this Mac. You can end that in Bluetooth settings.", tone: c.new ? .warm : .ok, word: c.new ? "New" : "Yours")]
            if c.can.contains(.hear) { s.lines.append(Line(icon: "mic", who: "It can", title: "Play sound, and hear you", text: "Apps ask you before they use the microphone.", tone: .ok, word: "Allowed")) }
            else if c.can.contains(.sound) { s.lines.append(Line(icon: "speaker.wave.2", who: "It can", title: "Play sound", text: "Only when you choose it as your output.", tone: .ok, word: "Allowed")) }
            else if c.can.contains(.type) { s.lines.append(Line(icon: "keyboard", who: "It can", title: c.can.contains(.click) ? "Type and click" : "Type", text: "Whatever it types counts as typed by you.", tone: c.new ? .warm : .ok, word: c.new ? "Careful" : "Allowed")) }
            else if c.can.contains(.click) { s.lines.append(Line(icon: "computermouse", who: "It can", title: "Move the pointer, and click", text: "Whatever it clicks counts as clicked by you.", tone: c.new ? .warm : .ok, word: c.new ? "Careful" : "Allowed")) }
            else if c.can.contains(.net) { s.lines.append(Line(icon: "wifi", who: "It can", title: "Share its internet", text: "Only when you choose it in the Wi-Fi menu.", tone: .ok, word: "Allowed")) }
            if let b = o.battery { s.lines.append(Line(icon: "battery.75percent", who: "Battery", title: b.text, text: b.at.map { let m = Int(now.timeIntervalSince($0) / 60); return m < 1 ? "Heard just now." : m == 1 ? "Heard a minute ago." : m < 60 ? "Heard \(m) minutes ago." : "Heard \(AroundText.at($0, now: now))." } ?? "Read just now.", tone: low(b.text) ? .warm : .ok, word: low(b.text) ? "Low" : "Good")) }
            else { s.lines.append(Line(icon: "clock", who: "Last used", title: o.connected ? "In use right now" : c.used, text: "macOS keeps track of this.", tone: .ok, word: "Fine")) }
            s.tips = (carried ? [Tip(icon: "scope", title: "If you lose it", text: "Click Find it, and walk around with this Mac.")] : []) + [Tip(icon: "link", title: "If it is no longer yours", text: "Remove it in Bluetooth settings, so that it cannot connect.")]
        } else if o.level == 0, stage == .none {
            s.question = "Pulse does not hear \(them) any more"; s.text = "\(they) \(many ? "were" : "was") last heard \(o.last.map { AroundText.at($0, now: now) } ?? "a while ago"). \(they) may be off, or too far away."; s.buttons = [Button(act: .list, label: "Back to the list")]; s.tips = [calm]
        } else if o.tie == .account || o.tie == .network && o.own {
            let what = o.what.contains("Apple TV") ? "Apple TV" : noun; s.tone = .ok
            s.question = "\(many ? "These are" : "This is") your \(what)"; s.text = o.tie == .account ? "It has the name of the \(what) that macOS checked on your network." : "You know it from your own network."
            s.buttons = o.device.map { [Button(act: .network($0), label: "See it on your network")] } ?? []; s.tips = [Tip(icon: "checkmark", tone: .ok, title: "You do not need to do anything", text: "Pulse stays quiet about it.")]
        } else if o.tie == .said || o.tie == .guest {
            s.tone = .ok; s.question = o.tie == .said ? "You know \(many ? "these" : "this") \(noun)" : "\(many ? "These" : "This") \(noun) belong\(many ? "" : "s") to a guest"
            s.text = "You said so\(o.said?.saidAt.map { " \(day($0, now))" } ?? " on your network"). Pulse stays quiet about it."
            s.buttons = o.said != nil ? find + [Button(act: .change, label: "Change my answer")] : o.device.map { [Button(act: .network($0), label: "See it on your network")] } ?? []; s.tips = [pair]
        } else if o.tie == .unsaid {
            s.question = "This \(noun) is on your network too"; s.text = "Pulse found the same name there. On its page you can say whose it is."
            s.buttons = o.device.map { [Button(act: .network($0), label: "See it on your network", main: true)] } ?? []; s.tips = [calm, ask]
        } else if o.glasses {
            s.question = "Somebody wears camera glasses"; s.text = "They may not be recording. A small light on the frame should show when they do."
            s.tips = [calm, Tip(icon: "person", title: "Ask who wears them", text: "It is fine to ask somebody to put them away.")]
            s.lines[1] = Line(icon: "eyeglasses", who: "What it is", title: "Glasses with a camera", text: "Pulse knows the common makes.", tone: .say, word: "A clue")
        } else if o.lost {
            s.question = "A tracker, and it is not with you"; s.text = "It sends the signal of a lost item. Pulse tells you if it comes along to the next place."; s.buttons = find
            s.lines[1] = Line(icon: "tag", who: "What it is", title: "An AirTag or similar", text: "It sends the signal of a lost item.", tone: .say, word: "A clue"); s.lines[3] = Line(icon: "number", who: "Its number", title: "The same for a day", text: "So Pulse can tell if it goes where you go.", tone: .say, word: "A clue")
            s.tips = [calm, Tip(icon: "iphone.radiowaves.left.and.right", title: "Did you find it?", text: "Hold your phone to the white side. It can show how to reach the owner.")]
        } else if o.isPerson || o.isPersonal {
            s.question = o.named ? "Somebody\u{2019}s \(noun), \(o.isSteady(now) ? "close by" : "passing by")" : o.isSteady(now) ? "\(o.maker == "Apple" ? "An Apple device" : "A device"), close by" : "Somebody\u{2019}s phone or watch, passing by"
            s.text = o.named ? "It cannot use this Mac. Any device can use any name." : "It gives no name, and that is good for its owner. It cannot use this Mac."
            s.note = "Pulse does not scan phones. A question could pop up on them."; s.tips = [calm, Tip(icon: "person", title: "Could it be your own?", text: "Your iPhone hides its name too, until it is paired with this Mac.")]
        } else if o.kind == .keyboard {
            s.question = "This offers to be a keyboard"; s.text = "It can only type on this Mac if you pair it. Say no if macOS asks you."; s.buttons = [mine] + find + [flag, Button(act: .scan, label: "Scan this device")]
        } else {
            s.question = o.kind == .unknown ? "This device is not yours" : "\(many ? "These" : "This") \(noun) \(are) not yours"
            s.text = "\(they) cannot use this Mac. \(o.kind == .unknown ? "Nobody has said whose it is." : "A guest\u{2019}s or a neighbor\u{2019}s \(noun) look\(many ? "" : "s") just like this.")"
            if open { s.buttons = [scan, mine] + find + [flag]; s.note = "Pulse only listens. A scan connects to this one device for a few seconds." } else { s.note = "Pulse does not scan it yet, because it could be somebody\u{2019}s phone." }
        }

        if let x = o.scan, open, stage == .none, o.level > 0, o.along == nil, o.card == nil { found(&s, o, x, now, mine: mine, find: find, flag: flag) }
        switch stage {
        case .none: break
        case .asks: s.question = "Pulse will connect to it"; s.text = "Until now it only listened. A scan reads its maker, model and version. The device may notice."; s.buttons = [Button(act: .scanNow, label: "Scan it", main: true), Button(act: .cancel, label: "Cancel")]; s.note = ""
        case .running(let p): s.question = "Scanning this device"; s.text = "It stops by itself after 8 seconds."; s.buttons = [Button(act: .stop, label: "Stop")]; s.note = ""; s.progress = p; s.pill = .init(icon: "waveform", text: "Connecting")
        case .failed: s.question = "It did not let Pulse in"; s.text = "Many devices only talk to the one they are paired with. Nothing is wrong with that."; s.buttons = [Button(act: .scan, label: "Scan again")] + (o.said == nil ? [mine] : []) + find; s.note = ""; s.pill = .init(icon: "questionmark.circle", text: "No answer")
        }
        return s
    }

    private static func found(_ s: inout NearStory, _ o: AirOne, _ x: AroundMemory.AirScan, _ now: Date, mine: Button, find: [Button], flag: Button) {
        typealias Line = DeviceStory.Line
        let what = [x.maker, x.model].compactMap { $0 }.joined(separator: " "), said = DeviceKind.guess(name: x.model, model: nil, services: [], maker: x.maker, hidden: false, gateway: false)
        let named = DeviceKind.guess(name: o.name, model: nil, services: [], maker: nil, hidden: false, gateway: false), odd = said != .unknown && named != .unknown && said != named, fits = said != .unknown && said == named
        s.head = "What the scan found"
        if o.said == nil {
            s.question = "It says it is a\(what.first.map { "aeiou".contains($0.lowercased()) } == true ? "n" : "") \(what.nonEmpty ?? "device without a name")"
            s.text = fits ? "That is a \(AirText.noun(said)), so it fits its name. Pulse found nothing unusual." : odd ? "That is a \(AirText.noun(said)), and its name says something else. It can still be harmless." : "It says so itself, and Pulse cannot check it. It found nothing unusual."
            var m = mine; m.main = true; s.buttons = [m] + find + [flag, Button(act: .scan, label: "Scan again")]; s.note = ""
        }
        let model = [x.model, x.version.map { "\(x.model == nil ? "V" : "v")ersion \($0)" }].compactMap { $0 }.joined(separator: ", ")
        s.lines = [Line(icon: "building.2", who: "Its maker", title: x.maker ?? "It does not say", text: x.maker == nil ? "Many devices leave this out." : "It says so itself.", tone: x.maker == nil ? .none : .say, word: x.maker == nil ? "Not known" : "A clue"),
                   Line(icon: "tag", who: "Its model", title: model.nonEmpty ?? "It does not say", text: model.isEmpty ? "Many devices leave this out." : odd ? "This does not fit the name \u{201C}\(o.name)\u{201D}." : fits ? "This fits the name \u{201C}\(o.name)\u{201D}." : "It says so itself.", tone: model.isEmpty ? .none : odd ? .warm : .say, word: model.isEmpty ? "Not known" : odd ? "Does not fit" : fits ? "It fits" : "A clue"),
                   Line(icon: "checkmark", who: "The scan", title: "Finished \(AroundText.at(x.at, now: now)), in \(NetText.count(max(1, Int(x.took.rounded())), "second", "seconds"))", text: "Pulse is not connected to it any more.", tone: .ok, word: "Done")]
    }

    private static func low(_ t: String) -> Bool { t.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }.contains { $0 <= 10 } }
    private static func when(_ d: Date?, _ now: Date) -> String { guard let d else { return "a while" }; return Calendar.current.isDate(d, inSameDayAs: now) ? NetText.clock(d) : Calendar.current.isDateInYesterday(d) ? "yesterday" : AlertWords.day(d, now: now) }
    private static func day(_ d: Date, _ now: Date) -> String { Calendar.current.isDate(d, inSameDayAs: now) ? "today" : "on \(AlertWords.day(d, now: now))" }

    private static func subtitle(_ o: AirOne, _ now: Date) -> String {
        if let t = o.along { return "With you since \(when(t.from, now))" }
        if o.connected { return "In use now, over Bluetooth" }
        if o.level == 0 { return o.last.map { "Last \(o.card != nil && o.signals.isEmpty ? "used" : "heard") \(AroundText.at($0, now: now))" } ?? o.card.map { $0.used } ?? "Not heard lately" }
        guard let s = o.since else { return "Heard over Bluetooth just now" }
        let gone = now.timeIntervalSince(s)
        return gone < 60 ? "Heard over Bluetooth just now" : gone < 1200 ? "Heard over Bluetooth for \(NetText.count(Int(gone / 60), "minute", "minutes"))" : "Heard over Bluetooth since \(when(s, now))"
    }
}

extension AirOne {
    /// No name, and from a company that makes phones: most likely one of those.
    var isPersonal: Bool { !named && !lost && along == nil && kind == .unknown && ["Apple", "Samsung", "Google", "Xiaomi", "Microsoft"].contains(maker) }
}

// MARK: - Finding it

/// Hot or cold: whether the signal gets stronger while the user walks.
struct AirHunt: Equatable {
    enum Trend: Equatable { case listening, closer, further, same, here, lost }
    static let kept: TimeInterval = 30, silence: TimeInterval = 12
    var beats: [AirSignal] = [], trend = Trend.listening
    /// Since when nothing was heard, and when it last was.
    var quiet: Date?, last: Date?, at: Date?
    private var changed = Date.distantPast

    /// Now, and a few seconds before. The signal jumps, so both are averages.
    func mean(_ from: Double, _ to: Double, now: Date) -> Double? { let v = beats.filter { let a = now.timeIntervalSince($0.at); return a >= from && a < to }.map(\.near); return v.isEmpty ? nil : v.reduce(0, +) / Double(v.count) }
    var value: Double { beats.last.flatMap { mean(0, 2.5, now: $0.at) } ?? 0 }
    var before: Double? { beats.last.flatMap { mean(5, 10, now: $0.at) } }

    mutating func add(_ strength: Double?, now: Date) {
        if quiet == nil { quiet = now }
        at = now; beats.removeAll { now.timeIntervalSince($0.at) > Self.kept }
        guard let strength else { if now.timeIntervalSince(quiet!) >= Self.silence { trend = .lost }; return }
        beats.append(.init(at: now, near: AirRules.nearness(strength))); quiet = now; last = now
        // One word stays for two seconds, so nobody has to read a flicker.
        guard now.timeIntervalSince(changed) >= 2 || trend == .lost else { return }
        let next: Trend = value >= 0.82 ? .here : before.map { value - $0 > 0.05 ? .closer : value - $0 < -0.05 ? .further : .same } ?? .listening
        if next != trend { trend = next; changed = now }
    }
    /// The user wants to go on after a silence.
    mutating func again(now: Date) { quiet = now; trend = .listening; beats = [] }
}

/// Reads the signal four times a second while the page is open.
@MainActor final class AirFinder: ObservableObject {
    @Published var hunt = AirHunt()
    private var task: Task<Void, Never>?
    /// Without a word from it for this long, the page was probably left open.
    static let patience: TimeInterval = 20 * 60
    /// `hold` keeps the radio on. A page nobody looks at gives it back, and takes it
    /// again when one of the short listens in the background hears the device.
    func start(_ read: @escaping () -> Double?, hold: @escaping (Bool) -> Void) {
        stop(); hunt = AirHunt(); hold(true)
        let began = Date()
        task = Task { [weak self] in
            var rests = false
            while !Task.isCancelled {
                do {
                    guard let self else { return }; hunt.add(read(), now: Date())
                    let left = Self.isLeft(hunt.last, since: began, now: Date()); if left != rests { rests = left; hold(!left) }
                }
                try? await Task.sleep(for: .milliseconds(rests ? 5000 : 250))
            }
        }
    }
    static func isLeft(_ last: Date?, since began: Date, now: Date) -> Bool { now.timeIntervalSince(max(last ?? began, began)) > patience }
    func stop() { task?.cancel(); task = nil }
}

struct AirHuntText: Equatable {
    var title: String, text: String, icon: String, good = false, word: String
    static func make(_ h: AirHunt, _ o: AirOne, now: Date) -> AirHuntText {
        let many = o.kind == .buds, them = many ? "them" : "it", word = AirReading.words[min(3, Int(h.value * 4))]
        switch h.trend {
        case .listening: return .init(title: "Listening", text: "Hold still for a moment. Then take a few steps with this Mac.", icon: "waveform", word: h.beats.isEmpty ? "" : word)
        case .closer: return .init(title: "Getting closer", text: "Take a few steps with this Mac, stop, and wait a moment. The ring fills up as you come closer.", icon: "arrow.up", good: true, word: word)
        case .further: return .init(title: "Getting further away", text: "Turn around, and try the other way. Then stop, and wait a moment.", icon: "arrow.down", word: word)
        case .same: return .init(title: "About the same", text: "Take a few steps with this Mac, stop, and wait a moment. The ring fills up as you come closer.", icon: "arrow.left.arrow.right", word: word)
        case .here: return .init(title: "Right here", text: "\(many ? "They are" : "It is") within arm\u{2019}s reach. Look under, behind and inside things.", icon: "checkmark", good: true, word: word)
        case .lost:
            let last = (h.last ?? o.last).map { " \(many ? "They were" : "It was") last heard \(AroundText.at($0, now: now))." } ?? ""
            return .init(title: "Pulse does not hear \(them)", text: (many ? "They may be in their case, or the battery is empty." : "It may be off, asleep or too far away.") + last, icon: "questionmark", word: "No signal")
        }
    }
}
