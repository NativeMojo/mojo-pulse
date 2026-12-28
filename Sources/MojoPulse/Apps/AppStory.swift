import Foundation

/// Everything one app's page says: who made it, what changed, and what to do.
/// From the design signed off on 2026-12-28.
struct AppStory: Equatable {
    enum Act: Equatable { case look(String), fine(String), undo(String), quit, copy, settings(AppAbility?), finder, again, check }
    struct Button: Equatable { enum Kind { case plain, main, danger }; let act: Act, label: String; var kind = Kind.plain }
    struct Tip: Equatable { let icon: String, title: String, text: String; var tone = AroundTone.say, act: Act?, label = "" }
    /// One glass plate of the picture: what it stands for, what is on it, and how many new things stand on it.
    struct Plate: Equatable { let name: String, tone: AroundTone, word: String; var sign = "", news = 0 }
    struct Dot: Equatable { let version: String, day: String, at: Date; var tone = AroundTone.ok }
    /// What is only known once the page is open: whether Apple checked it, where it came from, whether it runs.
    struct More: Equatable { var apple: Bool?, asked = false, host: String?, agent: String?, came: Date?, running = false }

    var title: String, subtitle = "", question = "", text = "", tone = AroundTone.ok
    var plates: [Plate] = [], pill = (icon: "checkmark", text: ""), buttons: [Button] = []
    var head = "", lines: [DeviceStory.Line] = [], dots: [Dot] = [], means = "", why: [Tip] = [], tips: [Tip] = []

    static func == (a: Self, b: Self) -> Bool { a.title == b.title && a.subtitle == b.subtitle && a.question == b.question && a.text == b.text && a.tone == b.tone && a.plates == b.plates && a.pill == b.pill && a.buttons == b.buttons && a.head == b.head && a.lines == b.lines && a.dots == b.dots && a.why == b.why && a.tips == b.tips }

    static func make(_ r: AppRecord, _ m: AppMemory, _ x: More = More(), now: Date = Date(), calendar: Calendar = .current) -> AppStory {
        var w = AppStoryWriter(r: r, state: m.state(r, now: now), x: x, now: now, calendar: calendar); w.write(); return w.s
    }

    /// What "Copy it" puts on the clipboard: for the maker, in plain words.
    static func letter(_ r: AppRecord, _ c: AppChange) -> String {
        let files = c.files.map { "- a scrambled file, \u{201C}\($0.name)\u{201D}, \(AppText.size($0.size))" }, can = c.can.map { "- code that can \($0.can.replacing("your Mac\u{2019}s", with: "a Mac\u{2019}s").replacing("your ", with: "the user\u{2019}s "))" }
        return "Hello,\n\nI use \(r.name) on my Mac. Version \(AppText.number(c.to)) brought something that version \(AppText.number(c.from)) did not have:\n\n\((files + can).joined(separator: "\n"))\n\nCan you tell me what this is for, what it sends, and where to?\n\nThank you"
    }
}

/// Writes the page of one app.
private struct AppStoryWriter {
    typealias Line = DeviceStory.Line
    typealias Tip = AppStory.Tip
    typealias Plate = AppStory.Plate
    typealias Button = AppStory.Button
    let r: AppRecord, state: AppMemory.State, x: AppStory.More, now: Date, calendar: Calendar
    var s = AppStory(title: "")
    private var v: AppVersion { r.now }
    private var signs: [AppAbility] { [.keyboard, .screen, .camera, .microphone].filter { v.can.contains($0) } }
    init(r: AppRecord, state: AppMemory.State, x: AppStory.More, now: Date, calendar: Calendar) { self.r = r; self.state = state; self.x = x; self.now = now; self.calendar = calendar }

    // MARK: Parts that more than one page has

    private func at(_ d: Date) -> String { AppText.at(d, now: now, calendar: calendar) }
    private let same = Plate(name: "Maker", tone: .ok, word: "Same", sign: "checkmark.seal"), can = Plate(name: "It can do", tone: .ok, word: "Same"), inside = Plate(name: "Inside", tone: .ok, word: "Same")
    private let finder = Button(act: .finder, label: "Show in Finder"), quit = Button(act: .quit, label: "Quit it for now")
    private let use = Tip(icon: "eye", title: "See what it may use", text: "Screen, keyboard, camera and files, in System Settings.", act: .settings(nil), label: "Open")
    private func search(_ more: String = "") -> AppStory.Act { .look("\(r.name) Mac app \(v.maker.kind == .developer ? v.maker.name : "")\(more)") }
    private func apple(_ good: String) -> Line? {
        switch x.apple {
        case true?: Line(icon: "checkmark.shield", who: "Apple", title: "Apple has checked \(good)", text: "It \(v.maker.kind != .developer ? "" : v.maker.isPerson ? "knows who \(v.maker.name) is, and " : "knows who signed it, and ")found no known malware.", tone: .ok, word: "Good")
        case false?: Line(icon: "xmark.shield", who: "Apple", title: "Apple has not checked \(good)", text: "macOS does not vouch for it.", tone: .warm, word: "Careful")
        case nil: x.asked ? Line(icon: "questionmark.circle", who: "Apple", title: "macOS gave no answer", text: "Pulse cannot tell if Apple checked it.", tone: .none, word: "Not known") : Line(icon: "ellipsis", who: "Apple", title: "Asking macOS", text: "This takes a moment.", tone: .none, word: "Wait")
        }
    }
    private func from() -> Line? {
        guard x.host != nil || x.agent != nil else { return nil }
        return Line(icon: "globe", who: "From", title: x.host ?? "The internet", text: "Downloaded\(x.agent.map { " with \($0)" } ?? "")\(x.came.map { " \(at($0))" } ?? "").", tone: .none, word: "A clue")
    }
    private func maker(_ tone: AroundTone, _ word: String) -> Line {
        let w = AppText.company(v.maker)
        return Line(icon: w.icon, who: "Maker", title: w.name, text: v.maker.isPerson ? "A person\u{2019}s name, not a company." : v.maker.kind == .developer ? "A company." : v.maker.kind == .nobody ? "It carries no maker\u{2019}s name." : v.maker.isApple ? "It comes from the App Store." : v.maker.kind == .store ? "Apple knows who made it." : "Pulse cannot read its signature.", tone: tone, word: word)
    }
    private func list(_ a: [AppAbility]) -> String { AlertWords.upperFirst(a.enumerated().map { $0.offset == 0 ? $0.element.title : AlertWords.lowerFirst($0.element.title) }.joined(separator: ", ").replacing("the camera, use the microphone", with: "the camera and the microphone")) }
    private func files(_ f: [HiddenFile], _ tone: AroundTone, _ word: String) -> Line {
        let all = AppText.size(f.reduce(0) { $0 + $1.size })
        return Line(icon: "qrcode", who: "Inside", title: f.count == 1 ? "A new scrambled file" : "\(f.count) new scrambled files", text: f.count == 1 ? "\u{201C}\(f[0].name)\u{201D}, \(all). Nobody can read it without the key." : "\u{201C}\(f[0].name)\u{201D} and \(f.count - 1) more, \(all). Nobody can read them without the key.", tone: tone, word: word)
    }
    private func news(_ c: AppChange, _ tone: AroundTone, _ word: String = "New") -> [Line] {
        let most = c.can.count > 4 ? 3 : 4
        return (c.files.isEmpty ? [] : [files(c.files, tone, word)]) + c.can.prefix(most).map { Line(icon: $0.icon, who: "It can do", title: $0.title, text: $0.note, tone: tone, word: word) }
            + (c.can.count > most ? [Line(icon: "bolt", who: "It can do", title: "And \(c.can.count - most) more", text: list(Array(c.can.dropFirst(most))) + ".", tone: tone, word: word)] : [])
    }
    private func still(_ c: AppChange) -> Line {
        Line(icon: "checkmark.seal", who: "Maker", title: v.maker.kind == .nobody ? "Still nobody" : "Still \(AppText.who(c.to.maker))", text: v.maker.kind == .nobody ? "It never had a signature." : x.apple == true ? "The same signature as before, and Apple has checked it." : "The same signature as before.", tone: v.maker.kind == .nobody ? .none : .ok, word: "Same")
    }
    private func heading(_ c: AppChange) -> String { c.from.version != c.to.version && !c.from.version.isEmpty && !c.to.version.isEmpty ? "What changed from \(c.from.version) to \(c.to.version)" : "What changed in this update" }
    private mutating func mark(_ c: AppChange, _ tone: AroundTone) { if let i = r.versions.lastIndex(where: { $0 == c.to }), s.dots.indices.contains(i) { s.dots[i].tone = tone } }
    private func plates(_ c: AppChange, _ tone: AroundTone) -> [Plate] {
        [same, c.can.isEmpty ? can : Plate(name: "It can do", tone: tone, word: "\(c.can.count) new", news: c.can.count), c.files.isEmpty ? inside : Plate(name: "Inside", tone: tone, word: "\(c.files.count) new file\(c.files.count == 1 ? "" : "s")", news: c.files.count)]
    }

    private func things(_ p: Plate) -> Plate {
        if !v.read, p.name == "Inside" ? v.hidden.isEmpty : v.can.isEmpty { return Plate(name: p.name, tone: .none, word: "Not read") }
        return Plate(name: p.name, tone: .ok, word: p.name == "Inside" ? v.maker.isApple ? "By Apple" : v.hidden.isEmpty ? "All fine" : "\(v.hidden.count) scrambled" : v.can.isEmpty ? "Nothing special" : v.can.count == 1 ? "1 thing" : "\(v.can.count) things")
    }

    // MARK: The pages

    mutating func write() {
        s.title = r.name
        let fresh = r.since.map { r.versions.count == 1 && now.timeIntervalSince($0) < AppMemory.recent } ?? false
        s.subtitle = fresh ? "New on this Mac \(at(r.since!))" : v.version.isEmpty ? "Updated \(at(v.at))" : "Version \(v.version), updated \(at(v.at))"
        if r.versions.count > 1 { s.dots = r.versions.map { AppStory.Dot(version: AppText.number($0), day: AppText.day($0.at, now: now, calendar: calendar), at: $0.at) } }
        switch state {
        case .hidden(let c):
            let n = AppText.number(c.to), was = AppText.number(c.from)
            s.tone = .warm; s.question = "This update brought something hidden"
            s.text = "\(r.name) \(n) has \(AppText.scrambled(c.files.count)), and its code can now \(c.can[0].can). \(c.from.version == c.to.version ? "Before, it" : "Version \(was)") had neither."
            s.plates = plates(c, .warm); s.pill = ("qrcode", c.from.version == c.to.version ? "Not like before" : "\(n) is not like \(was)")
            s.buttons = [Button(act: search(" \(n) update"), label: "Look it up", kind: .main), Button(act: .fine(c.answer), label: "That is fine"), quit]
            s.head = heading(c); s.lines = news(c, .warm) + [still(c)]; mark(c, .warm)
            s.means = "What it can mean"
            s.why = [Tip(icon: "checkmark.shield", title: "Often: protection against fraud", text: "Banks, games and AI apps try to spot fake accounts this way.", tone: .ok), Tip(icon: "eye", title: "Sometimes: it learns more about you", text: "Then the maker should say so. Many do not."),
                     Tip(icon: "square.on.square", title: "Rarely: someone broke into the maker", text: "The signature would still look right.", tone: .warm)]
            s.tips = [Tip(icon: "pencil", title: "Ask the maker", text: "Pulse writes down what it found, for you to send.", act: .copy, label: "Copy it"), use, Tip(icon: "clock", title: "Wait a few days", text: "Pulse keeps this page, and tells you if it changes again.")]
        case .maker(let c):
            let n = AppText.number(c.to), was = AppText.number(c.from), nobody = c.to.maker.kind == .nobody, person = c.to.maker.isPerson, old = c.from.maker, company = old.kind == .developer && !old.isPerson
            let earlier = r.versions.filter { !$0.maker.isAnother(than: old) && $0.at <= c.from.at }.map(AppText.number).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            let what = old.isPerson ? "A person." : old.kind == .developer ? "A company." : "It came from the App Store."
            s.tone = .warm; s.question = nobody ? "\(r.name) has lost its maker" : "\(r.name) has a new maker"
            s.text = nobody ? "\(AlertWords.upperFirst(AppText.who(old))) signed it before. Now nobody does, so Pulse cannot tell who made this version." : "Until \(at(c.to.at).components(separatedBy: " at ")[0].replacing("on ", with: "")) \(company ? "a company" : old.isPerson ? old.name : AppText.who(old)) signed it. Now it is \(person ? "one person" : c.to.maker.kind == .developer ? c.to.maker.name : AppText.who(c.to.maker)). Apps get sold, but Pulse cannot tell if that is what happened."
            s.plates = [Plate(name: "Maker", tone: .warm, word: nobody ? "Nobody now" : AppText.day(c.to.at, now: now, calendar: calendar) == "Today" ? "New today" : "New", sign: nobody ? "nosign" : person ? "person" : "checkmark.seal")] + plates(c, .warm).dropFirst()
            s.pill = (nobody ? "nosign" : person ? "person" : "checkmark.seal", nobody ? "No maker any more" : "Another maker signs it")
            s.buttons = [Button(act: search(nobody ? "" : " new owner"), label: "Look it up", kind: .main), Button(act: .fine(c.answer), label: "I know about this"), quit]
            s.head = "Who signs it"; mark(c, .warm)
            s.lines = [Line(icon: AppText.company(old).icon, who: "Before", title: AlertWords.upperFirst(AppText.who(old)), text: "\(what) It signed version\(earlier.count == 1 ? "" : "s") \(AlertWords.list(earlier, limit: 3)).", tone: .none, word: "Until \(was)"),
                       Line(icon: nobody ? "nosign" : person ? "person" : "checkmark.seal", who: "Now", title: nobody ? "Nobody" : AlertWords.upperFirst(AppText.who(c.to.maker)), text: nobody ? "Version \(n) carries no maker\u{2019}s name." : person ? "A person\u{2019}s name, not a company." : c.to.maker.kind == .developer ? "Another company than before." : "It comes from the App Store now.", tone: .warm, word: "New")]
                + (nobody ? [] : [apple("this version")].compactMap { $0 }) + news(c, .warm)
                + (signs.filter { !c.can.contains($0) }.isEmpty ? [] : [Line(icon: signs[0].icon, who: "It can do", title: list(signs.filter { !c.can.contains($0) }), text: nobody ? "macOS should ask you again, because the signature is gone." : "macOS should ask you again, because the maker is new.", tone: .none, word: "As before")])
            s.means = "What it can mean"
            s.why = nobody ? [Tip(icon: "pencil", title: "Often: somebody changed it", text: "An app loses its signature when its files are changed.", tone: .warm), Tip(icon: "hammer", title: "Sometimes: it is a test version", text: "Some makers hand those out without a signature.")]
                : [Tip(icon: "square.on.square", title: "Often: the app was sold", text: "The new owner now sends the updates."), Tip(icon: "person", title: "Sometimes: only the name changed", text: "A maker moved to a new company, or to their own name."), Tip(icon: "nosign", title: "Rarely: a copy took its place", text: "It may come from a website that is not the maker\u{2019}s.", tone: .warm)]
            let one = signs.first { $0 == .screen } ?? signs.first
            s.tips = [nobody ? Tip(icon: "arrow.down.to.line", title: "Get it again", text: "From the maker\u{2019}s own website, or the App Store.", act: search(" official website"), label: "Search") : Tip(icon: "magnifyingglass", title: "Look for news about a sale", text: "A good maker tells its users.", act: search(" sold acquired"), label: "Search"),
                      Tip(icon: "eye", title: "Take away what it may do", text: one.map { "Turn off \(["screen": "the screen", "keyboard": "the keyboard", "camera": "the camera"][$0.rawValue] ?? "the microphone") for it in System Settings." } ?? "Turn off what it does not need, in System Settings.", tone: .warm, act: .settings(one), label: "Open"),
                      Tip(icon: "folder", title: "Remove it", text: "If you cannot find out who this is.", act: .finder, label: "Show in Finder")]
        case .person:
            let watch = [AppAbility.keyboard, .screen].filter { v.own.contains($0) }
            s.tone = .warm; s.question = "One person made this, and it can \(watch[0].can)"
            s.text = "Many good Mac apps are made by one person. This one is new here and can do a lot, so be sure you know where it came from."
            s.plates = [Plate(name: "Maker", tone: .say, word: "One person", sign: "person"), Plate(name: "It can do", tone: .warm, word: "\(watch.count) to look at", news: watch.count), v.hidden.isEmpty ? Plate(name: "Inside", tone: .ok, word: "All fine") : Plate(name: "Inside", tone: .say, word: "\(v.hidden.count) scrambled")]
            s.pill = ("bolt", "New, and it can do a lot"); s.buttons = [Button(act: .fine("person"), label: "I know this app", kind: .main), Button(act: search(), label: "Look it up"), quit]
            s.head = "What Pulse knows"
            s.lines = [maker(.say, "A person"), apple("it"), Line(icon: watch[0].icon, who: "It can do", title: watch.count == 2 ? "Watch the keyboard, see the screen" : watch[0].title, text: "macOS asks you first. You can say no.", tone: .warm, word: "Careful"),
                       from() ?? Line(icon: "globe", who: "From", title: "Not known", text: "macOS kept no note of where it came from.", tone: .none, word: "A clue")].compactMap { $0 }
            s.means = "Before you allow anything"
            s.why = [Tip(icon: "bolt", title: "Does it need this for its job?", text: "An app that moves windows does. A calculator does not."), Tip(icon: "globe", title: "Is this the maker\u{2019}s own website?", text: "Copies often come from ads and search results.")]
            s.tips = [Tip(icon: "eye", title: "See what it may use", text: "Turn off anything it does not need.", act: .settings(watch[0]), label: "Open"), Tip(icon: "folder", title: "Remove it", text: "If you did not mean to install it.", act: .finder, label: "Show in Finder")]
        case .fake(let brand):
            let real = AlertWords.maker(of: brand)
            s.tone = .bad; s.question = "This is not the real \(brand)"; s.text = "It uses that name, but \(real) did not sign it."
            s.plates = [Plate(name: "Maker", tone: .bad, word: "Not \(real)", sign: "nosign"), things(can), things(inside)]
            s.pill = ("square.on.square", "Not signed by \(real)"); s.buttons = [Button(act: .quit, label: "Quit it now", kind: .danger), finder]
            s.head = "What Pulse knows"; s.lines = [maker(.bad, "Not \(AppText.short(AppMaker(kind: .developer, name: real)))"), apple("it"), from()].compactMap { $0 }
            s.means = "What it can mean"; s.why = [Tip(icon: "key", title: "Often: it wants your passwords", text: "Do not type one into it. If you did, change it on another device.", tone: .warm), Tip(icon: "globe", title: "Copies come from ads and search results", text: "Get the real one from its maker\u{2019}s own website.")]
            s.tips = [Tip(icon: "trash", title: "Move it to the Trash", text: "Quit it first.", tone: .warm, act: .finder, label: "Show in Finder")]
        default: ordinary()
        }
    }

    /// The pages that ask for nothing: one new thing, an answer, or an app as it should be.
    private mutating func ordinary() {
        let person = v.maker.isPerson, nobody = v.maker.kind == .nobody
        let sealed = nobody ? Plate(name: "Maker", tone: .warm, word: "Nobody", sign: "nosign") : person ? Plate(name: "Maker", tone: .say, word: "One person", sign: "person") : Plate(name: "Maker", tone: .ok, word: v.maker.isApple ? "Apple" : v.maker.kind == .store ? "App Store" : "A company", sign: v.maker.kind == .developer ? "checkmark.seal" : "checkmark.shield")
        s.plates = [sealed, things(can), things(inside)]
        let whole = Tip(icon: "doc.text.magnifyingglass", title: "Read the full report", text: "Signature, Apple\u{2019}s check, and what it asks for.", act: .check, label: "Open"), show = Tip(icon: "folder", title: "Show in Finder", text: AlertWords.folder(r.path), act: .finder, label: "Show")
        s.tips = [use, whole, show]
        let most = v.can.count > 6 ? 5 : 6, rest = v.can.dropFirst(most)
        s.means = "What its code can do"; s.why = v.can.prefix(most).map { Tip(icon: $0.icon, title: $0.title, text: $0.note) } + (rest.isEmpty ? [] : [Tip(icon: "bolt", title: "And \(rest.count) more", text: list(Array(rest)) + ".")])

        switch state {
        case .fine(let c):
            let n = AppText.number(c.to)
            s.question = "Pulse stays quiet about \(n)"; s.text = "It tells you if a later version brings something new again."; s.pill = ("checkmark", "Fine for you")
            s.buttons = [Button(act: .undo(c.answer), label: "Undo")]; s.head = c.maker ? "Who signs it" : heading(c)
            s.lines = c.maker ? [maker(.ok, "Fine")] : news(c, .none, "Fine") + [still(c)]; s.plates = [c.maker ? sealed : same, can, inside]
        case .one(let c):
            s.tone = .say; s.pill = ("bolt", c.count == 1 ? "1 new thing" : "\(c.count) new things"); s.plates = plates(c, .say); mark(c, .say)
            if let a = c.can.first { s.question = c.can.count == 1 ? "It can now \(a.can)" : "It can do \(c.can.count) new things"; s.text = c.can.count == 1 ? "One new ability is normal in an update. \(a.asks ? "macOS asks you before it may use it." : a.note)" : "That is normal in an update. Pulse only lists it." } else {
                s.question = c.files.count == 1 ? "It has a new scrambled file" : "It has \(c.files.count) new scrambled files"; s.text = "Often this is artwork. One new thing alone is normal in an update, so Pulse only lists it."
            }
            s.head = heading(c); s.lines = news(c, .say, "New") + [still(c)]
        case .nobody:
            s.tone = .warm; s.question = "Nobody signed this app"; s.text = "So Pulse cannot tell who made it, or if someone changed it."; s.pill = ("person", "No maker")
            s.buttons = [Button(act: .fine("nobody"), label: "I know this app"), finder]; knows(.warm, "Careful")
        case .closed:
            s.tone = .say; s.question = "This app keeps its files closed"; s.text = "Pulse can see who signed it, but not what is inside."; s.pill = ("eye", "Not read")
            s.buttons = [Button(act: .again, label: "Try again", kind: .main)]; knows(person ? .say : .ok, person ? "A person" : "Good"); s.why = []; s.plates = [sealed, Plate(name: "It can do", tone: .none, word: "Not read"), Plate(name: "Inside", tone: .none, word: "Not read")]
        default:
            let new = r.since.map { now.timeIntervalSince($0) < AppMemory.look } ?? false
            if nobody {
                s.question = "You know this app"; s.text = "Nobody signed it, so Pulse cannot tell if someone changes it."; s.pill = ("checkmark", "Fine for you"); s.buttons = [Button(act: .undo("nobody"), label: "Undo")]; knows(.none, "You know it")
            } else if person {
                let said = r.fine.contains("person")
                s.question = said || !new ? "Made by one person, and that is right" : "Made by one person"; s.pill = ("person", said || !new ? "The real one" : "One person")
                s.text = said ? "You know this app. \(v.maker.name) signed it." : new ? "\(v.maker.name) signed it. It cannot watch your keyboard or see your screen." : "Pulse knows this app. It always was signed by \(v.maker.name)."
                s.buttons = said ? [Button(act: .undo("person"), label: "Undo")] : []; knows(.say, "A person")
            } else {
                s.question = v.maker.kind == .unknown ? "Pulse cannot read its signature" : v.maker.isApple ? "Made by Apple" : v.maker.kind == .store ? "It comes from the App Store" : "Made by \(AppText.short(v.maker))"
                s.text = v.maker.kind == .unknown ? "So it cannot tell who made this app." : v.maker.isApple ? "Pulse does not look inside the apps of Apple." : v.maker.kind == .store ? "Apple knows the maker, and looks at every version." : r.versions.count > 1 ? "The same company signed every version Pulse has seen." : "A company signed it. From the next update on, Pulse compares it with this version."
                s.tone = v.maker.kind == .unknown ? .say : .ok; s.pill = v.maker.kind == .unknown ? ("questionmark.circle", "Not known") : ("checkmark", r.versions.count > 1 ? "Same maker" : "Nothing odd"); knows(v.maker.kind == .unknown ? .none : .ok, v.maker.kind == .unknown ? "Not known" : "Good")
            }
        }
    }

    /// What Pulse knows, when nothing changed.
    private mutating func knows(_ tone: AroundTone, _ word: String) {
        s.head = "What Pulse knows"
        s.lines = [maker(tone, word), v.maker.kind == .nobody ? nil : apple("it"), signs.isEmpty ? nil : Line(icon: signs[0].icon, who: "It can do", title: list(signs), text: "macOS asks you first. You can say no.", tone: .none, word: "Good to know"),
                   v.hidden.isEmpty ? nil : Line(icon: "qrcode", who: "Inside", title: v.hidden.count == 1 ? "A scrambled file" : "\(v.hidden.count) scrambled files", text: "Often this is artwork. Pulse tells you when a new one comes with a new ability.", tone: .none, word: "Good to know"), from()].compactMap { $0 }
    }
}
