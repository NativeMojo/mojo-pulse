import Foundation

/// How sure something is, and the color that goes with it: vouched for, only said,
/// not known, or worth a look.
enum AroundTone: Equatable { case ok, say, none, warm, bad }

/// Everything about one device: whose it is, how Pulse knows, what it did, and what
/// to do. From the design signed off on 2026-12-27.
struct DeviceStory: Equatable {
    /// Where a scan is. What it found is kept with the device.
    /// `unflagged` is right after the user took a flag away.
    enum Stage: Equatable { case none, unflagged, first, running(tried: Int, of: Int, open: [Int]), silent, refused }
    enum Act: Equatable { case scan, deeper, scanNow, cancel, stop, mine, guest, change, copy, name, sharing, network, other(String), find, away, flag, unflag, undo, know, fine(String) }
    struct Button: Equatable { var act: Act, label: String; var main = false }
    struct Pill: Equatable { var icon: String, text: String }
    enum Ring: Equatable { case plain, doors(of: Int, done: Int, open: [Int], odd: [Int]) }
    /// One line of "How sure is Pulse?" and of "What the scan found".
    struct Line: Equatable { var icon: String, who = "", title: String, text: String, tone: AroundTone, word: String }
    struct Step: Equatable { var time: String, title: String, text: String, warm = false }
    struct Tip: Equatable { var icon: String, warm = false, good = false, title: String, text: String, act: Act? = nil, label = "" }

    /// A gadget nobody knows says less about whose it is and more about what it could do.
    enum Layout: Equatable { case plain, gadget, flagged }
    /// What the user is told about a flagged device. Nil: always.
    enum Rule: String, Equatable, CaseIterable { case used, changes, moves, doors }

    var layout = Layout.plain, could: [Tip] = [], days: DevicesReading.Row?
    var title: String, subtitle = "", question = "", text = "", note = "", tone = AroundTone.say
    var picture = "", ghost: String?, pill = Pill(icon: "tag", text: ""), ring = Ring.plain
    var buttons: [Button] = [], sure: [Line] = [], found: [Line] = [], steps: [Step] = [], tips: [Tip] = []

    static func make(_ i: DevicesReading.Item, _ r: DevicesReading, _ stage: Stage = .none, calendar: Calendar = .current) -> DeviceStory {
        let d = i.device, now = r.now, ours = r.state == .ours, noun = AroundText.noun(d), early = d.first.timeIntervalSince(r.since) < AroundMemory.learning, portable = [.phone, .tablet, .mac, .watch, .unknown].contains(d.kind)
        // The first stay began when it was first seen, later ones are known to ten minutes.
        let joined = d.here.count > 1 || early ? d.here.last.map { AroundMemory.date($0.from) } ?? d.first : d.first
        let scan = d.freshScan(now), odd = scan.map { Doors.unusual($0, on: d.kind, settled: d.isSettled) } ?? []
        func at(_ t: Date) -> String { AroundText.at(t, now: now, calendar: calendar) }
        func checked(_ t: Date) -> String { "\(calendar.isDate(t, inSameDayAs: now) ? "today " : "")\(at(t))" }

        var s = DeviceStory(title: i.name)
        s.subtitle = !ours ? "On \(r.network), a shared network" : !i.here ? "Last seen \(at(d.last))" : now.timeIntervalSince(joined) < 86400 && !early && d.here.count < 2 ? "On \(r.network) since \(NetText.clock(joined))" : "On \(r.network) now, first seen \(calendar.isDate(d.first, inSameDayAs: now) ? at(d.first) : calendar.isDateInYesterday(d.first) ? "yesterday" : "on \(AlertWords.day(d.first, now: now, calendar: calendar))")"
        s.picture = DeviceKind.picture(d.kind, warm: i.warm, plain: d.name == nil && d.kind != .phone); s.tone = i.warm ? .warm : d.isSettled && !d.isGuest ? .ok : .say

        if ours, let g = d.flag { flagged(&s, i, r, g, scan: scan, odd: odd, at: at, checked: checked, calendar); busy(&s, stage); return s }

        // What it is, why Pulse thinks so, and what to press.
        let mine = Button(act: .mine, label: "It is mine"), guest = Button(act: .guest, label: "It is a guest\u{2019}s"), look = Button(act: .scan, label: "Scan this device"), copy = Button(act: .copy, label: "Copy address")
        func main(_ b: Button) -> Button { var b = b; b.main = true; return b }
        let gives = d.name == nil ? "It gives no name." : "It says it is \(i.name).", foreign = d.maker.map { !d.hidden && $0 != "Apple" } ?? false
        if i.mark == .stranger, let v = d.reached.last {
            let still = now.timeIntervalSince(v.until) < 300, gap = v.at.timeIntervalSince(d.first)
            s.question = "\(d.name == nil && AroundText.hint(d) == nil ? "An unknown device" : i.name) \(AroundText.did(v.service, still: still))"
            s.text = "\(!ours ? "You share this network with strangers." : d.isGuest ? "You said that it is a guest\u{2019}s." : d.name == nil ? "It gives no name." : "Nothing confirms its name.") It connected \(at(v.at))\(ours && gap >= 60 && gap < 86400 ? ", \(AlertWords.span(gap)) after it joined" : "")."
            s.buttons = (AroundText.isShared(v.service) ? [Button(act: .sharing, label: "Open Sharing settings")] : []) + (ours ? [look, mine, guest] : [Button(act: .mine, label: "I know this device"), copy]); s.pill = .init(icon: "square.on.square", text: i.reached ?? "")
        } else if let t = i.twin {
            s.question = "Another device calls itself \(t.name)"
            s.text = t.proof != nil ? "macOS checked the one you know\(t.provedAt.map { " \(at($0))" } ?? ""). It has not checked this one." : "\(t.isKnown ? "You know the other one." : "The other one was here first.") Nothing confirms this one."
            s.buttons = [Button(act: .other(t.id), label: "Show the one I know"), look, Button(act: .mine, label: "This one is mine too")]; s.pill = .init(icon: "square.on.square", text: "Not the one you know"); s.ghost = t.picture
        } else if !d.isSettled, !odd.isEmpty {
            let w = Doors.word(odd[0]), many = plural(d.kind), more = odd.count > 1 ? " \(odd.count - 1 == 1 ? "One more door is" : "\(odd.count - 1) more doors are") unusual too." : ""
            s.question = many.map { "\(w.name) is open. \($0) do not do that." } ?? "\(w.name) is open here"
            s.text = (d.kind == .unknown || d.kind == .mac ? w.says : "This may be a small computer that looks like \(AroundText.a(noun)).") + more + " If nobody at home knows it, take it off your Wi-Fi."
            s.buttons = [mine, guest, Button(act: .scan, label: "Scan again")]
        } else if d.router {
            s.question = "This is your router"; s.text = "Everything between this Mac and the internet goes through it. If another device takes its place, Pulse tells you right away."
            s.buttons = [copy]; s.pill = .init(icon: "wifi", text: "Your own network")
        } else if d.isGuest {
            s.question = "This is a guest\u{2019}s \(noun)"; s.text = "Pulse stays quiet, unless it opens something on this Mac."
            s.buttons = [mine, Button(act: .change, label: "Change my answer")]; s.pill = .init(icon: "person", text: "A guest\u{2019}s")
        } else if let p = d.proof {
            s.question = p == .owner ? "This is your \(noun)" : "This belongs to your family"
            s.text = p == .owner ? "macOS checked it when it used Handoff with this Mac. Its name alone would not be enough." : "macOS checked it. Its owner is in your Family group."
            s.buttons = [copy]; s.pill = .init(icon: "checkmark.shield", text: "Checked by macOS")
        } else if d.isVouched {
            s.question = "You know this \(noun)"; s.text = "\(!d.known ? "You gave it a name." : d.saidAt.map { "You said so \(at($0))." } ?? "You said so.") Pulse stays quiet about it."
            s.buttons = (d.known ? [Button(act: .change, label: "Change my answer")] : []) + [copy]; s.pill = .init(icon: "person", text: d.known ? "You said so" : "You named it")
        } else if ours, d.isRiddle {
            riddle(&s, i, r, scan: scan, odd: odd, at: at, calendar)
            busy(&s, stage); return s
        } else if let scan, now.timeIntervalSince(scan.at) < 86400 {
            let name = Button(act: .name, label: "Name it")
            if scan.open.isEmpty { s.question = "Nothing is open"; s.text = "That is normal for \(d.kind == .unknown ? "many devices" : AroundText.a(noun)). Is it \(portable ? "a guest\u{2019}s" : "yours, or a guest\u{2019}s")?"; s.buttons = [mine, guest] }
            else {
                let p = scan.open.map(\.port), n = "\(p.count) of \(scan.tried) doors \(p.count == 1 ? "is" : "are") open"
                s.question = d.kind == .unknown ? n : "This looks like \(AroundText.a(d.kind == .phone && p.contains(62078) && d.name == nil ? "iPhone or iPad" : noun))"
                s.text = [Doors.sentence(p), d.kind == .unknown ? "Nothing about that is unusual." : "That is normal for \(AroundText.a(noun))."].filter { !$0.isEmpty }.joined(separator: " "); s.buttons = [main(mine)] + (portable ? [guest] : []) + [name]
            }
        } else if let h = AroundText.hint(d) {
            s.question = "This looks like \(AroundText.a(h))"; s.text = "\(d.maker ?? "") made it\(h == "Amazon Echo" ? ", and it plays Spotify" : ""). It gives no name of its own, so Pulse goes by the maker."
            s.buttons = [main(look), mine, guest]; s.pill = .init(icon: "number", text: "Known by its maker")
        } else if ours, i.mark != .new {
            s.question = early ? "It has been here from the start" : "It has been here for \(long(now.timeIntervalSince(d.first)))"
            s.text = "\(d.reached.isEmpty ? "It opened nothing on this Mac." : i.opened(now)) Say whose it is, and Pulse is sure."; s.buttons = [main(look), mine, guest]; s.pill = .init(icon: "clock", text: "Often here")
        } else {
            let phone = d.name == nil && d.hidden && [.phone, .unknown].contains(d.kind)
            s.question = phone ? "Is this a guest\u{2019}s phone?" : "Is this yours, or a guest\u{2019}s?"
            s.text = phone ? "It hides its address the way phones do. \(i.opened(now))" : d.name != nil && foreign ? "\(gives.dropLast()), and its maker is \(d.maker ?? ""). macOS checks Apple devices only." : d.name != nil ? "It is new here, and it says it is \(i.name). \(i.opened(now))" : "\(gives.dropLast())\(d.maker.map { ", and its maker is \($0)" } ?? ""). \(i.opened(now))"
            s.buttons = [main(look), mine, guest]; s.pill = d.name != nil ? .init(icon: "tag", text: "Only its word") : foreign || d.maker != nil && !d.hidden ? .init(icon: "number", text: "Known by its maker") : .init(icon: "questionmark.circle", text: "Says nothing")
            if d.name == nil, scan == nil { s.note = "Pulse only listens. A scan knocks on 24 doors of this one device." }
        }
        if s.tone == .warm, !s.buttons.contains(where: \.main) { s.buttons[0].main = true }

        // What the scan found, with the circle of doors around the device.
        if let scan, i.mark != .stranger, i.twin == nil {
            let p = scan.open.map(\.port), n = scan.tried
            s.ring = .doors(of: n, done: n, open: p, odd: odd)
            s.pill = .init(icon: "door.left.hand.open", text: i.warm && !odd.isEmpty ? "\(odd.count) of \(n) doors \(odd.count == 1 ? "is" : "are") unusual" : p.isEmpty ? "All \(n) closed" : p.count == 1 ? "1 door open" : "\(p.count) doors open")
        }
        if let scan {
            var same: [(name: String, bad: Bool, doors: [AroundMemory.Scan.Door])] = []
            for o in scan.open.sorted(by: { a, b in odd.contains(a.port) != odd.contains(b.port) ? odd.contains(a.port) : a.port < b.port }) {
                let n = Doors.word(o.port).name, bad = odd.contains(o.port)
                if let k = same.firstIndex(where: { $0.name == n && $0.bad == bad }) { same[k].doors.append(o) } else { same.append((n, bad, [o])) }
            }
            s.found = same.map { g in Line(icon: Doors.word(g.doors[0].port).icon, title: g.name, text: Doors.text(g.doors), tone: g.bad ? .warm : .say, word: g.bad ? "Unusual" : "Common") }
            let shut = scan.tried - scan.open.count
            s.found.append(Line(icon: "door.left.hand.closed", title: scan.open.isEmpty ? "All \(shut) doors are closed" : "\(shut) other doors are closed", text: "Scanned \(at(scan.at)), in \(NetText.count(max(1, Int(scan.took.rounded())), "second", "seconds")).", tone: .ok, word: "Good"))
        }
        s.sure = sure(i, r, checked: checked, at: at)
        s.steps = steps(i, r, joined: joined, early: early, calendar)
        s.tips = tips(i, r, scan: scan, odd: !odd.isEmpty)
        busy(&s, stage)
        return s
    }

    /// While a scan is asked for, runs, or came to nothing, the page is about that.
    private static func busy(_ s: inout DeviceStory, _ stage: Stage) {
        func say(_ q: String, _ t: String, _ icon: String, _ pill: String, _ b: [Button], ring: Ring = .plain, picture: String? = nil) { s.question = q; s.text = t; s.note = ""; s.pill = .init(icon: icon, text: pill); s.buttons = b; s.ring = ring; s.ghost = nil; s.tone = .say; s.picture = picture ?? (s.picture.hasSuffix("_w") ? String(s.picture.dropLast(2)) : s.picture) }
        switch stage {
        case .none: return
        case .unflagged: say("Pulse treats it like the others", "It tells you only when a stranger would worry you too.", "flag", "No flag", [.init(act: .undo, label: "Undo")])
        case .first: say("Pulse will send something", "Until now it only listened. A scan knocks on 24 doors of this one device, and it may notice.", "eye", "Only listening", [.init(act: .scanNow, label: "Scan it", main: true), .init(act: .cancel, label: "Cancel")])
        case .running(let tried, let n, let open): say("Scanning this device", open.isEmpty ? "Nothing is open so far." : "\(open.count) \(open.count == 1 ? "is" : "are") open so far.", "door.left.hand.open", "\(tried) of \(n)", [.init(act: .stop, label: "Stop")], ring: .doors(of: n, done: tried, open: open, odd: []))
        case .silent: say("It did not answer", "It may be asleep, or it just left. Nothing is wrong with that.", "questionmark.circle", "No answer", [.init(act: .scan, label: "Scan again")], picture: "unknown")
        case .refused: say("macOS does not let Pulse scan", "Allow Mojo Pulse in System Settings, under Privacy and Security, Local Network.", "exclamationmark.triangle", "Not allowed", [.init(act: .network, label: "Open System Settings", main: true)], picture: "unknown")
        }
        s.found = []
    }

    // MARK: A gadget nobody knows

    private static func find(_ label: String = "Find out what it is") -> Button { Button(act: .find, label: label, main: true) }
    private static let know = Button(act: .know, label: "I know what it is")

    private static func riddle(_ s: inout DeviceStory, _ i: DevicesReading.Item, _ r: DevicesReading, scan: AroundMemory.Scan?, odd: [Int], at: (Date) -> String, _ calendar: Calendar) {
        let d = i.device, tuya = scan?.open.contains { $0.port == 6668 } == true, flag = Button(act: .flag, label: "Flag it")
        s.layout = .gadget; s.days = r.row(i, calendar: calendar)
        if tuya {
            s.question = "It talks like a smart plug or lamp"; s.text = "Door 6668 is open. \(Doors.word(6668).says)"; s.buttons = [find("Find out which one"), flag, know]; s.pill = .init(icon: "door.left.hand.open", text: "Smart home door open")
        } else {
            s.question = "What is this gadget?"; s.text = "Chips like this are in many smart plugs, lamps and sensors, and in things people build themselves. It gives no name."
            s.buttons = [find(), flag, know]; s.pill = .init(icon: "cpu", text: d.maker == nil ? "Says nothing" : "Only its chip is known")
        }
        s.sure = gadget(i, r, scan: scan, at: at, calendar)
        s.could = [Tip(icon: "eye", title: "Look around on your Wi-Fi", text: "It can reach your other devices, like everything on this network."),
                   Tip(icon: "globe", title: "Send things to the internet", text: "Whatever its sensors pick up. Your router sees that. This Mac cannot."),
                   Tip(icon: "laptopcomputer", good: true, title: "Knock on this Mac", text: "Pulse sees that, and tells you if anything opens.")]
        s.tips = ways(scan, d)
    }

    /// Finding it, keeping it away, blocking it, and a scan while that can still tell something.
    private static func ways(_ scan: AroundMemory.Scan?, _ d: AroundMemory.Device) -> [Tip] {
        (d.isRiddle ? [Tip(icon: "powerplug", title: "Find out what it is", text: "Unplug things one by one. Pulse sees when it goes away.", act: .find, label: "Start")] : [])
            + [Tip(icon: "number", title: "Put it on its own", text: "Your router can keep it away from your other devices.", act: .away, label: "Show me how"), Tip(icon: "nosign", title: "Block it", text: "In your router. Then see what stops working at home.", act: .away, label: "Show me how")]
            + (scan?.isDeep == true ? [] : [Tip(icon: "magnifyingglass", title: scan == nil ? "Scan this device" : "Deeper scan", text: scan == nil ? "To see which doors are open on it. It may notice." : "\(ActiveProber.deepPorts.count - ActiveProber.standardPorts.count) more doors. The device may notice.", act: scan == nil ? .scan : .deeper, label: "Scan it")])
    }

    /// The four things Pulse knows about it, and what each is worth.
    private static func gadget(_ i: DevicesReading.Item, _ r: DevicesReading, scan: AroundMemory.Scan?, at: (Date) -> String, _ calendar: Calendar) -> [Line] {
        let d = i.device, now = r.now; var out: [Line] = []
        out.append(d.maker.map { Line(icon: "cpu", who: "Its chip", title: "Made by \($0)", text: "That is the maker of the chip inside, not of the gadget.", tone: .say, word: "A clue") } ?? Line(icon: "cpu", who: "Its chip", title: "Its maker is not known", text: "Its address does not name a company.", tone: .none, word: "No maker"))
        let seen = i.presence(r.looked), first = calendar.isDate(d.first, inSameDayAs: now) ? "today" : calendar.isDateInYesterday(d.first) ? "yesterday" : AlertWords.day(d.first, now: now, calendar: calendar)
        if now.timeIntervalSince(d.first) < 2 * 86400 || seen.looked < 24 { out.append(Line(icon: "clock", who: "Its days", title: "First seen \(at(d.first))", text: "In a few days Pulse can tell you more.", tone: .none, word: "Not yet")) }
        else if seen.share > 0.97 { out.append(Line(icon: "clock", who: "Its days", title: "Here day and night since \(first)", text: "So it is plugged in, and it stays in one place.", tone: .say, word: "A clue")) }
        else { out.append(Line(icon: "clock", who: "Its days", title: "It comes and goes", text: "It may have a battery, or somebody switches it off.", tone: .say, word: "A clue")) }
        if let scan {
            let p = scan.open.map(\.port)
            out.append(p.isEmpty ? Line(icon: "door.left.hand.closed", who: "The scan", title: "All \(scan.tried) doors are closed", text: "Nobody can log in to it that way. What it sends stays hidden.", tone: .ok, word: "Nothing open")
                : Line(icon: "door.left.hand.open", who: "The scan", title: p.count == 1 ? "Door \(p[0]) is open" : "\(p.count) of \(scan.tried) doors are open", text: Doors.sentence(p).nonEmpty ?? Doors.word(p[0]).says, tone: .say, word: p.contains(6668) ? "A clue" : "Common"))
        } else { out.append(Line(icon: "door.left.hand.closed", who: "The scan", title: d.scan == nil ? "Not scanned yet" : "Last scanned \(at(d.scan!.at))", text: "A scan shows which doors are open on it.", tone: .none, word: d.scan == nil ? "Not yet" : "Too old")) }
        out.append(d.reached.isEmpty ? Line(icon: "laptopcomputer", who: "This Mac", title: "It opened nothing here", text: "Pulse would tell you.", tone: .ok, word: "Good") : Line(icon: "laptopcomputer", who: "This Mac", title: "It connected to \(AroundText.to(d.reached.last!.service))", text: "\(AlertWords.upperFirst(at(d.reached.last!.at))).", tone: .warm, word: "Careful"))
        return out
    }

    // MARK: One the user flagged

    /// "It has a new name, “Hallway”, since 2:40 PM." Nil for what has its own words.
    static func news(_ e: AroundMemory.Flag.Event, now: Date, calendar: Calendar = .current) -> String? {
        let t = AroundText.at(e.at, now: now, calendar: calendar), n = e.text ?? ""
        switch e.what {
        case .used, .left: return nil
        case .name: return "It changed its name to \u{201C}\(n)\u{201D} \(t)."
        case .address: return "It moved to \(n) \(t)."
        case .back: return "It came back \(t)\(e.away.map { ", after \(AroundText.hours($0))" } ?? "")."
        case .door: return "Door \(n) opened on it, seen \(t)."
        }
    }

    private static func flagged(_ s: inout DeviceStory, _ i: DevicesReading.Item, _ r: DevicesReading, _ g: AroundMemory.Flag, scan: AroundMemory.Scan?, odd: [Int], at: (Date) -> String, checked: (Date) -> String, _ calendar: Calendar) {
        let d = i.device, now = r.now, noun = AroundText.noun(d), off = Button(act: .unflag, label: "Remove the flag"), block = Button(act: .away, label: "Block it")
        func main(_ b: Button) -> Button { var b = b; b.main = true; return b }
        s.layout = .flagged; s.tone = .warm; s.picture = DeviceKind.picture(d.kind, flagged: true); s.days = r.row(i, calendar: calendar)
        s.subtitle = "\(i.here ? "On \(r.network) now" : "Last seen \(at(d.last))"), flagged \(checked(g.at))"
        s.pill = .init(icon: "flag", text: "You flagged it")
        if let e = i.news.first(where: { $0.what == .used }), let v = e.text {
            let still = d.reached.last { $0.service == v }.map { now.timeIntervalSince($0.until) < 300 } ?? false, shared = AroundText.isShared(v)
            s.question = "The \(noun) you flagged \(AroundText.did(v, still: still))"; s.text = "It connected to \(AroundText.to(v)) \(at(e.at))."
            s.buttons = (shared ? [main(Button(act: .sharing, label: "Sharing settings")), block] : [main(block)]) + [off]
            s.pill = .init(icon: "folder.badge.person.crop", text: v == "File Sharing" ? "In your shared files" : AlertWords.upperFirst(AroundText.to(v)))
        } else if !i.here {
            s.question = "The \(noun) you flagged left"; s.text = g.moves ? "Pulse tells you when it comes back." : "It is not on the network right now."
            s.buttons = [off]; s.pill = .init(icon: "flag", text: "Gone since \(calendar.isDate(d.last, inSameDayAs: now) ? NetText.clock(d.last) : AlertWords.day(d.last, now: now, calendar: calendar))")
        } else {
            let new = i.news.compactMap { e in news(e, now: now, calendar: calendar).map { (e, $0) } }.first
            s.question = "You flagged this \(noun)"; s.text = "Pulse keeps a closer eye on it. \(odd.first.map { "\(Doors.word($0).name) is open. \(Doors.word($0).says)" } ?? new?.1 ?? "So far, nothing new.")"
            s.buttons = [d.isRiddle ? find() : main(Button(act: .scan, label: "Scan this device"))] + (new.map { [Button(act: .fine($0.0.id), label: "That is fine")] } ?? []) + [off] + (d.isRiddle ? [know] : d.isSettled ? [] : [Button(act: .mine, label: "It is mine")])
        }
        s.tips = ways(scan, d)
        // Since the flag: what changed, what it opened here, and the scans.
        var all: [(at: Date, step: Step)] = []
        func time(_ t: Date) -> String { calendar.isDate(t, inSameDayAs: now) ? NetText.clock(t) : AlertWords.day(t, now: now, calendar: calendar) }
        func add(_ t: Date, _ title: String, _ text: String = "", warm: Bool = false) { all.append((t, Step(time: time(t), title: title, text: text, warm: warm))) }
        for e in g.events {
            switch e.what {
            case .used: continue
            case .name: add(e.at, "It has a new name", "\u{201C}\(e.text ?? "")\u{201D}", warm: true)
            case .address: add(e.at, "It has a new address", e.text ?? "", warm: true)
            case .left: add(e.at, "Left \(r.network)")
            case .back: add(e.at, "Came back", e.away.map { "After \(AroundText.hours($0))." } ?? "")
            case .door: add(e.at, "Door \(e.text ?? "") opened on it", Int(e.text ?? "").map { Doors.word($0).name + "." } ?? "", warm: true)
            }
        }
        for v in d.reached where v.until > g.at { add(max(v.at, g.at), "Connected to \(AroundText.to(v.service))", "For \(AlertWords.span(v.until.timeIntervalSince(v.at) + 1)).", warm: true) }
        if let x = d.scan, x.at > g.at { add(x.at, g.scannedAt.map { abs($0.timeIntervalSince(x.at)) < 180 } == true ? "Pulse scanned it" : "You scanned it", x.open.isEmpty ? "All \(x.tried) doors are closed." : "\(x.open.count) of \(x.tried) doors \(x.open.count == 1 ? "is" : "are") open.") }
        s.steps = [Step(time: time(g.at), title: "You flagged it", text: "", warm: true)] + all.sorted { $0.at < $1.at }.suffix(5).map(\.step)
        if i.here { s.steps.append(Step(time: "now", title: "Still on the network", text: d.reached.contains { $0.until > g.at } ? "" : "It opened nothing on this Mac.")) }
    }

    // MARK: How sure is Pulse?

    private static func sure(_ i: DevicesReading.Item, _ r: DevicesReading, checked: (Date) -> String, at: (Date) -> String) -> [Line] {
        let d = i.device, noun = AroundText.noun(d), foreign = !d.hidden && d.maker != nil && d.maker != "Apple"
        var out: [Line] = []
        func add(_ icon: String, _ who: String, _ title: String, _ text: String, _ tone: AroundTone, _ word: String) { out.append(Line(icon: icon, who: who, title: title, text: text, tone: tone, word: word)) }

        let shield = "checkmark.shield"
        if let p = d.proof { add(shield, "macOS", p == .owner ? "It is signed in to your Apple Account" : "It belongs to your Family group", d.provedAt.map { "Checked \(checked($0)), through Handoff." } ?? "Checked through Handoff.", .ok, "Proof") }
        else if let t = i.twin { add(shield, "macOS", "Not checked", t.provedAt.map { "The one you know was checked \(checked($0))." } ?? (t.isKnown ? "You vouched for the other one, not for this one." : "The other one was here first."), .warm, "Careful") }
        else if foreign { add(shield, "macOS", "macOS cannot check this one", "It checks Apple devices only.", .none, "Not possible") }
        else if r.mac == .closed { add(shield, "macOS", "Pulse cannot see macOS\u{2019}s checks", "Only an administrator of this Mac can.", .none, "No check here") }
        else if r.mac == .waiting { add(shield, "macOS", "Asking macOS what it knows", "The answer shows up in a few seconds.", .none, "One moment") }
        else { add(shield, "macOS", "Not checked yet", "It happens when it uses Handoff with this Mac.", .none, "Not yet") }

        let said = d.saidAt.map { "You said so \(at($0)). " } ?? ""
        if d.router { add("person", "You", "You said that this network is yours", "The router belongs to it.", .ok, "Proof") }
        else if d.isVouched, !d.known { add("person", "You", "You know it", "You gave it a name.", .ok, "Proof") }
        else if d.known { add("person", "You", d.whose == .guest ? "It is a guest\u{2019}s" : d.whose == .mine ? "It is yours" : "You know it", "\(said)Your answer counts as much as a check.", .ok, "Proof") }
        else if d.proof != nil { add("person", "You", "You do not need to say anything", "macOS already knows this one.", .none, "Not needed") }
        else { add("person", "You", "You have not said yet", "Your answer counts as much as a check.", .none, "Not yet") }

        if let n = d.name?.nonEmpty {
            if d.named == true { add("tag", "Its name", n, "You gave it this name.", .ok, "Yours") } else if i.twin != nil { add("tag", "Its name", n, "The same name as a device you know.", .warm, "Careful") } else { add("tag", "Its name", n, "Any device can use any name.", .say, "A claim") }
        } else if d.services?.contains("Spotify") == true { add("tag", "Its name", "No name of its own", "It only says \u{201C}Spotify Connect\u{201D}. That is a service.", .none, "No name") }
        else if r.namesBlocked { add("tag", "Its name", "macOS does not let Pulse ask", "Allow Mojo Pulse under Privacy and Security, Local Network.", .none, "No name") }
        else if r.namesOff { add("tag", "Its name", "Pulse does not ask for names", "You can turn that on in Settings.", .none, "No name") }
        else { add("tag", "Its name", "It gives no name", [.phone, .tablet, .unknown].contains(d.kind) && d.hidden ? "Phones often do this." : "Many devices do not.", .none, "No name") }

        if d.hidden { add("number", "Its address", d.ip, "Its maker is hidden. Phones do this on purpose.", .none, "Hidden") }
        else if let m = d.maker {
            // An adapter can be made by anybody, a phone only by its maker.
            let apple = ["iPhone", "iPad", "Apple TV", "HomePod", "Apple Watch"].contains(noun)
            if apple, m != "Apple" { add("number", "Its address", "\(d.ip), made by \(m)", "That does not fit \(AroundText.a(noun)).", .warm, "Careful") }
            else { add("number", "Its address", "\(d.ip), made by \(m)", noun == "device" ? "The maker does not say what it is." : d.kind == .mac && m != "Apple" && noun != "computer" ? "Its network adapter is made by them." : "That fits \(AroundText.a(noun == "Amazon Echo" ? "Echo" : noun)).", .say, "A clue") }
        } else { add("number", "Its address", d.ip, "It does not name a company.", .none, "No maker") }
        return out
    }

    // MARK: What it did

    /// Coming, going, checks, scans, and every time it opened something here. The last six.
    private static func steps(_ i: DevicesReading.Item, _ r: DevicesReading, joined: Date, early: Bool, _ calendar: Calendar) -> [Step] {
        let d = i.device, now = r.now
        // Of one that belongs here only today matters, not every time it came home.
        let from = d.isSettled && i.mark == .known ? calendar.startOfDay(for: now) : now.addingTimeInterval(-2 * 86400); var all: [(at: Date, step: Step)] = []
        func time(_ t: Date) -> String { calendar.isDate(t, inSameDayAs: now) ? NetText.clock(t) : AlertWords.weekday(t, short: true, calendar: calendar) + " " + t.formatted(.dateTime.hour()) }
        func add(_ t: Date, _ title: String, _ text: String, warm: Bool = false) { if t >= from { all.append((t, Step(time: time(t), title: title, text: text, warm: warm))) } }
        if r.state == .ours {
            for (n, s) in d.here.enumerated() {
                // The first moment of a stay is exact only for the very first one.
                let first = n == 0 && !early && AroundMemory.slot(d.first) >= s.from - 1, start = first ? d.first : AroundMemory.date(s.from), end = AroundMemory.date(s.to + 1)
                if !early || n > 0 { add(start, "Joined \(r.network)", first ? "For the first time." : "") }
                if n < d.here.count - 1 || !i.here { add(min(end, now), "Left \(r.network)", "") }
            }
            if let t = d.provedAt { add(t, "macOS checked it", "It used Handoff with this Mac.") }
            if let t = i.twin { add(t.at, "Used a name you know", "\(t.name) was here at the same time.", warm: true) }
            if let s = d.scan { add(s.at, "You scanned it", s.open.isEmpty ? "All \(s.tried) doors are closed." : "\(s.open.count) of \(s.tried) doors \(s.open.count == 1 ? "is" : "are") open.") }
        }
        var still = false
        for v in d.reached {
            let long = v.until.timeIntervalSince(v.at) + 1, on = now.timeIntervalSince(v.until) < 180, sent = v.sent > 200_000 ? " This Mac sent it \(AroundText.size(v.sent))." : "", got = v.got > 200_000 ? " It sent \(AroundText.size(v.got)) to this Mac." : ""
            if on { still = true }
            add(v.at, "Connected to \(AroundText.to(v.service))", (AroundText.isShared(v.service) ? "" : v.port.map { "Port \($0). " } ?? "") + (on ? "Still connected." : "For \(AlertWords.span(long)).") + sent + got, warm: i.mark == .stranger)
        }
        all.sort { $0.at < $1.at }; var out = all.suffix(5).map(\.step)
        // Nothing for days: at least when it came.
        if out.isEmpty, r.state == .ours, !early { out = [Step(time: AlertWords.day(d.first, now: now, calendar: calendar), title: "Joined \(r.network)", text: "For the first time.")] }
        if i.here { out.append(Step(time: "now", title: r.state == .ours ? "Still on the network" : "Still here", text: d.reached.isEmpty ? "It opened nothing on this Mac." : still || all.last?.step.title.hasPrefix("Connected") != true ? "" : "Nothing since then.")) }
        return out
    }

    // MARK: What to do about it

    private static func tips(_ i: DevicesReading.Item, _ r: DevicesReading, scan: AroundMemory.Scan?, odd: Bool) -> [Tip] {
        let d = i.device, noun = AroundText.noun(d), service = i.mark == .stranger ? d.reached.last?.service : nil
        let wifi = Tip(icon: "wifi", warm: i.warm, title: "Change your Wi-Fi password", text: "If nobody knows this device. All devices sign in again.")
        let ask = Tip(icon: "person", title: "Ask who is visiting", text: odd ? "Someone may have brought a small computer." : "A guest\u{2019}s \(noun == "phone" ? noun : "device") is the most common reason.")
        let name = Tip(icon: "pencil", title: "Give it a name", text: AroundText.hint(d).map { "Such as Kitchen \($0 == "Amazon Echo" ? "Echo" : $0), so you can tell them apart." } ?? "So you know it the next time you look.", act: .name, label: "Name it")
        let again = scan.map { $0.isDeep ? Tip(icon: "magnifyingglass", title: "Scan it again", text: "To see if something changed.", act: .scan, label: "Scan it") : Tip(icon: "magnifyingglass", title: "Deeper scan", text: "\(ActiveProber.deepPorts.count - ActiveProber.standardPorts.count) more doors. The device may notice.", act: .deeper, label: "Scan it") }
        guard r.state == .ours else {
            return [Tip(icon: "wifi", warm: true, title: "Do not trust this network", text: "Anyone in reach of this Wi-Fi can try the same.")] + (service.map { [close($0)] } ?? []) + [Tip(icon: "person", title: "Pulse does not scan strangers", text: "These devices belong to other people. A scan only works on your own network.")]
        }
        let flag = Tip(icon: "flag", title: "Flag it", text: "If you do not trust it. Pulse then tells you what it does.", act: .flag, label: "Flag it")
        if d.isSettled, service == nil { return [name, again ?? Tip(icon: "magnifyingglass", title: "Scan what it has open", text: "Pulse asks this one device. Only then does it send something.", act: .scan, label: "Scan it")] }
        if let v = service { return [ask, close(v), wifi] + (again.map { [$0] } ?? []) + [flag] }
        if i.twin != nil { return [Tip(icon: "person", title: "Did you get a new \(noun)?", text: "A new one can carry the name of the old one."), wifi] + (again.map { [$0] } ?? []) + [flag] }
        if odd { return [wifi, ask] + (again.map { [$0] } ?? []) + [flag] }
        if i.mark == .new, AroundText.hint(d) == nil { return [ask, wifi] + (again.map { [$0] } ?? []) + [flag] }
        return [name] + (again.map { [$0] } ?? []) + [flag]
    }
    private static func close(_ v: String) -> Tip { AroundText.isShared(v) ? Tip(icon: "square.and.arrow.up", warm: true, title: "Turn off \(v)", text: "If you do not use it, nobody needs it.") : Tip(icon: "square.and.arrow.up", warm: true, title: "Quit \(AroundText.app(v) ?? "the app it reached")", text: "Or turn on the firewall, so nobody else gets in.") }

    private static func plural(_ k: DeviceKind) -> String? {
        switch k { case .phone: "Phones"; case .tablet: "Tablets"; case .tv: "TVs"; case .speaker: "Speakers"; case .printer: "Printers"; case .camera: "Cameras"; case .console: "Game consoles"; case .watch: "Watches"; default: nil }
    }
    private static func long(_ t: TimeInterval) -> String { let d = Int(t / 86400); return d < 14 ? d < 8 ? "a week" : "\(d) days" : d < 60 ? "\(d / 7) weeks" : "\(d / 30) months" }
}
