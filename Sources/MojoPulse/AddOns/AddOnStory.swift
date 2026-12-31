import Foundation

/// Everything the page of one add-on says. From the design signed off on 2026-12-30.
struct AddOnStory: Equatable {
    enum Act: Equatable { case finder([String]), web(URL), copy(String), fine(String), undo(String), how, done, again(String), changed, open(String) }
    struct Button: Equatable { let act: Act, label: String; var main = false }
    struct Tip: Equatable { let icon: String, title: String, text: String; var tone = AroundTone.say, act: Act?, label = "" }
    struct Step: Equatable { let title: String, text: String; var act: Act?, label = "" }
    struct Key: Equatable, Identifiable { let id: String, title: String, text: String, act: Act, label: String; var done = false }
    typealias Plate = AppStory.Plate
    typealias Line = DeviceStory.Line

    var title: String, glyph: AddOnGlyph? = nil, path = "", subtitle = "", question = "", text = "", tone = AroundTone.ok
    var plates: [Plate] = [], pill = (icon: "checkmark", text: ""), buttons: [Button] = []
    var head = "What Pulse knows", lines: [Line] = []
    /// What a skill tells the AI: the line before, and the new ones.
    var says: (ai: String, before: String?, new: [String], more: Int)?
    var steps: [Step] = [], keys: [Key] = []
    var means = "What it can mean", why: [Tip] = [], tips: [Tip] = []
    /// How to turn it off, step by step.
    var how: [String] = []
    /// What "Copy all steps" puts on the clipboard.
    var letter = ""

    static func == (a: Self, b: Self) -> Bool { a.title == b.title && a.subtitle == b.subtitle && a.question == b.question && a.text == b.text && a.tone == b.tone && a.plates == b.plates && a.pill == b.pill && a.buttons == b.buttons && a.lines == b.lines && a.steps == b.steps && a.keys == b.keys && a.why == b.why && a.tips == b.tips && a.how == b.how }

    /// "bad:…", "add:…", "set:…" or "brew". Nil when it is not on this Mac any more.
    static func make(_ id: String, _ m: AddOnMemory, looks: Bool = true, now: Date = Date(), calendar: Calendar = .current) -> AddOnStory? {
        var w = AddOnStoryWriter(m: m, looks: looks, now: now, calendar: calendar)
        let key = String(id.drop { $0 != ":" }.dropFirst())
        switch id.prefix(4) {
        case "bad:": guard let c = m.cases[key] else { return nil }; w.bad(c)
        case "add:": guard let a = m.addOns[key], a.gone == nil else { return nil }; w.addOn(a)
        case "set:": guard let s = m.sets[key] else { return nil }; w.packages(s)
        case "brew": guard let b = m.brew else { return nil }; w.brew(b)
        default: return nil
        }
        return w.s
    }
}

private struct AddOnStoryWriter {
    typealias Line = DeviceStory.Line
    typealias Tip = AddOnStory.Tip
    typealias Plate = AppStory.Plate
    typealias Button = AddOnStory.Button
    typealias Step = AddOnStory.Step
    typealias T = AddOnText
    let m: AddOnMemory, looks: Bool, now: Date, calendar: Calendar
    var s = AddOnStory(title: "")

    private func at(_ d: Date) -> String { AppText.at(d, now: now, calendar: calendar) }
    private func same(_ name: String) -> Plate { Plate(name: name, tone: .ok, word: "Same", sign: "checkmark.seal") }
    private var listed: String { m.list.map { "the list from \(at($0.made).replacing("on ", with: "").replacing(" at ", with: ", "))" } ?? "" }
    /// The first line of a page that has nothing to report.
    private func onList(_ what: String = "It") -> Line {
        guard looks else { return Line(icon: "list.bullet", who: "The list", title: "Not looked up", text: "This is off in Settings, under Security.", tone: .none, word: "Off") }
        guard m.list != nil else { return Line(icon: "list.bullet", who: "The list", title: "Not looked up yet", text: "Pulse does not have the list so far.", tone: .none, word: "Not known") }
        return Line(icon: "list.bullet", who: "The list", title: what == "None of them" ? "None of them is on it" : "\(what) is not on it", text: "Nobody has reported it so far. That does not prove it is safe.", tone: .ok, word: "Not listed")
    }

    // MARK: On the list

    mutating func bad(_ c: BadCase) {
        let noun = T.noun(c.kind), full = T.named(c), p = c.places.first, ran = c.ran, e = c.entry
        s.title = c.name; s.glyph = AddOnGlyph(c.kind); s.path = c.kind == .app ? p?.path ?? "" : ""
        let what = switch c.kind { case .package: "A code package"; case .editor: "An extension for \(p?.name ?? "your editor")"; case .tool: "An AI tool for \(p?.name ?? "your AI")"; case .skill: "A skill for \(p?.name ?? "your AI")"; case .app: "An app" }
        s.subtitle = [what, c.version.map { "version \($0)" }, c.gone.map { "gone since \(at($0).replacing("on ", with: ""))" } ?? c.installed.map { "\(c.kind == .tool || c.kind == .skill ? "added" : "installed") \(at($0))" }].compactMap { $0 }.joined(separator: ", ")
        let report = e.url.map { Button(act: .web($0), label: "Read the report") }, spots = c.places.compactMap { $0.folder ?? $0.path.nonEmpty }, show = Button(act: .finder(Array(spots.prefix(20))), label: "Show in Finder")
        let left = c.left.count, all = c.keys.count
        s.keys = c.keys.map { key($0, c) }
        s.lines = [list(c), runs(c), place(c), came(c)].compactMap { $0 }
        let piece = noun.replacing("AI ", with: "").capitalized; if c.isSure { s.letter = letter(c) }
        switch c.state {
        case .bad:
            s.tone = .bad; s.question = "This \(noun) is known to be bad"; s.pill = ("nosign", "Known to be bad")
            s.text = "Security researchers found harmful code in \(full). " + (ran ? "It has most likely run on this Mac, so \(all == 0 ? "change your passwords" : "change your keys")." : "It runs as soon as something uses it, so change your keys to be on the safe side.")
            s.plates = [Plate(name: piece, tone: .bad, word: "On the list", sign: "nosign"), Plate(name: "It runs", tone: .warm, word: c.kind == .package ? ran ? "By itself" : "When it is used" : c.kind == .app ? "While it is open" : "With \(p?.name ?? "it")", news: 1), all == 0 ? Plate(name: "Keys", tone: .none, word: "None found") : Plate(name: "Keys", tone: .warm, word: "\(all) at risk", news: min(4, all))]
            s.steps = steps(c)
            s.buttons = [Button(act: .copy(letter(c)), label: "Copy the steps", main: true), show] + [report].compactMap { $0 }
        case .maybe:
            s.tone = .warm; s.question = "This may be a bad \(noun)"; s.text = "The list does not say which version. It can also be a name that went back to its real owner."; s.pill = ("tag", "The name is on a list"); s.keys = []
            s.plates = [Plate(name: piece, tone: .warm, word: "Name on a list", sign: "questionmark.circle"), Plate(name: "It runs", tone: .ok, word: c.kind == .package ? ran ? "By itself" : "When used" : "With \(p?.name ?? "it")"), Plate(name: "Keys", tone: .ok, word: "Not known")]
            s.buttons = (report.map { [Button(act: $0.act, label: $0.label, main: true)] } ?? []) + [Button(act: .done, label: "That is fine"), show]
            s.why = [Tip(icon: "arrow.uturn.backward", title: "Often: it is fine again", text: "Bad ones are taken down, and the real owner goes on with the name."), Tip(icon: "nosign", title: "Sometimes: it is the bad one", text: "Then what the report says fits what you have.", tone: .warm)]
            s.tips = [Tip(icon: "clock", title: "Compare the dates", text: c.installed.map { "You have had it since \(T.long($0)). The report says when it was bad." } ?? "The report says when it was bad."), Tip(icon: "trash", title: "Remove it if you do not need it", text: "Then there is nothing left to wonder about.", act: show.act, label: "Show")]
            if c.doubt == .named {
                s.text = "It names \(e.name), and that address is on the list. A skill that warns about bad addresses does that too."; s.pill = ("tag", "It names a bad address"); s.plates[0] = Plate(name: piece, tone: .warm, word: "Names a bad address", sign: "questionmark.circle")
                s.why = [Tip(icon: "shield", title: "Often: it only warns about it", text: "Skills about safety name bad addresses, so the AI stays away from them."), Tip(icon: "nosign", title: "Sometimes: it uses it", text: "Then it sends something there, or gets something from there.", tone: .warm)]
                s.tips[0] = Tip(icon: "doc.text", title: "Read what it says about it", text: "Look for \(e.name) in the files of the skill.", act: show.act, label: "Show")
            } else if c.doubt == .own {
                s.text = "The list has this name. But yours came from another place than the public shop, so it is most likely another package."
                s.why = [Tip(icon: "building.2", title: "Often: it is your own", text: "Someone put a bad one with the name of a private package in the public shop."), s.why[1]]
            }
        case .keys:
            s.tone = .warm; s.question = "It is gone. Now the keys"; s.text = "Removing it does not take back what it may have read."; s.pill = ("key", "\(all - left) of \(all) keys changed")
            s.plates = [Plate(name: piece, tone: .ok, word: "Gone", sign: "checkmark.seal"), Plate(name: "It runs", tone: .ok, word: "Not any more"), Plate(name: "Keys", tone: .warm, word: "\(left) to change", news: min(4, left))]
            s.steps = [Step(title: "Change each key", text: "Best from another device. Then tick it here."), Step(title: "Look at your accounts", text: "For logins and changes that are not yours.")]
            s.buttons = [Button(act: .changed, label: "All changed", main: true)] + [report].compactMap { $0 }
        case .clear:
            s.question = "That was a false alarm"; s.text = "The people who keep the list took it off. You do not need to change your keys."; s.pill = ("checkmark", "Taken off the list"); s.keys = []
            s.plates = [Plate(name: piece, tone: .ok, word: "Not on the list", sign: "checkmark.seal"), Plate(name: "It runs", tone: .ok, word: "As before"), Plate(name: "Keys", tone: .ok, word: "Safe")]
            s.buttons = c.done ? [] : [Button(act: .done, label: "OK", main: true)]; s.lines = [Line(icon: "list.bullet", who: "The list", title: "It is not on it any more", text: "Taken off \(at(c.off ?? now)).", tone: .ok, word: "Good")] + s.lines.dropFirst(2)
            s.tips = [Tip(icon: "folder", title: "Show in Finder", text: p.map { AlertWords.folder($0.path) } ?? "", act: show.act, label: "Show")]
        case .fine:
            let sure = c.isSure
            s.question = sure ? all == 0 ? "It is gone" : "It is gone, and your keys are new" : "Pulse stays quiet about this one"; s.text = sure ? "There is nothing left to do." : "It tells you if the list names your version."; s.pill = ("checkmark", sure ? all == 0 ? "Removed" : "All keys changed" : "Fine for you")
            s.plates = [Plate(name: piece, tone: .ok, word: c.gone == nil ? "Fine for you" : "Gone", sign: "checkmark.seal"), Plate(name: "It runs", tone: .ok, word: c.gone == nil ? "As before" : "Not any more"), Plate(name: "Keys", tone: .ok, word: sure && all > 0 ? "Changed" : "Not known")]
            s.buttons = c.done ? [Button(act: .again(c.id), label: "Undo")] : []; if !sure { s.keys = [] }
            s.steps = sure ? [Step(title: "Look at your accounts", text: "For logins and changes that are not yours.")] : []; if !sure { s.tips = [Tip(icon: "folder", title: "Show in Finder", text: p.map { AlertWords.folder($0.path) } ?? "", act: show.act, label: "Show")] }
        }
    }

    private func list(_ c: BadCase) -> Line {
        let e = c.entry, added = e.at.map { "Added \(at($0))." }
        if !c.isSure { return Line(icon: "list.bullet", who: "The list", title: c.doubt == .named ? "\(e.name) is on it" : "Its name is on it", text: [added, c.doubt == .named ? "The skill names it." : c.doubt == .own ? "In the public shop." : "Without a version."].compactMap { $0 }.joined(separator: " "), tone: .warm, word: "Not sure") }
        return Line(icon: "list.bullet", who: "The list", title: ["host", "repo"].contains(e.kind) ? "\(e.name) is on it" : e.isAll || c.version == nil ? "Every version is on it" : "Version \(c.version!) is on it", text: [added, e.safe.map { "\($0) is not on it." } ?? (e.isAll ? "There is no good version of it." : nil)].compactMap { $0 }.joined(separator: " "), tone: .bad, word: "Known bad")
    }
    private func runs(_ c: BadCase) -> Line? {
        guard c.isSure else { return nil }; let ai = c.places.first?.name ?? "it"
        switch c.kind {
        case .package: return c.ran ? Line(icon: "bolt", who: "It runs", title: "By itself, when it is installed", text: "You do not have to open anything for that.", tone: .warm, word: "Likely ran") : Line(icon: "bolt", who: "It runs", title: "As soon as something uses it", text: "Starting the project is often enough.", tone: .warm, word: "May have run")
        case .app: return Line(icon: "bolt", who: "It runs", title: "While it is open", text: "And maybe in the background after that.", tone: .warm, word: "Likely ran")
        case .editor: return Line(icon: "bolt", who: "It runs", title: "Whenever \(ai) is open", text: "An extension can do what \(ai) can do.", tone: .warm, word: "Likely ran")
        case .tool, .skill: return Line(icon: "bolt", who: "It runs", title: "When \(ai) uses it", text: "You may not have seen it.", tone: .warm, word: "Likely ran")
        }
    }
    private func place(_ c: BadCase) -> Line? {
        guard let p = c.places.first else { return nil }
        let gone = c.gone != nil, one = c.places.count == 1, more = c.places.prefix(4).map(\.name)
        let text = !one ? AlertWords.list(more, limit: 3) + (c.places.count > 4 ? " and more" : "") + "." : c.kind != .package ? "In the folder \(T.quoted(Folder.name(Folder.parent(p.path))))." : p.direct ? "The project asks for it by name." : p.asked.first.map { "Another package, \(T.quoted($0)), needs it." } ?? AlertWords.folder(p.folder ?? p.path)
        return Line(icon: "folder", who: gone ? "It was" : "Where", title: AlertWords.upperFirst(T.place(c)), text: text, tone: .say, word: T.full(c.places.count, "place"))
    }
    private func came(_ c: BadCase) -> Line? {
        c.came.map { w in Line(icon: w.isAI ? "sparkles" : "terminal", who: "Came by", title: w.isAI ? "\(w.who) started the install" : "Someone typed the install in \(w.who)", text: "Pulse saw it happen \(at(w.at)).", tone: .say, word: "A clue") }
    }

    private func steps(_ c: BadCase) -> [Step] {
        let p = c.places.first, ai = p?.name ?? "it", keys = Step(title: c.keys.isEmpty ? "Change your passwords" : "Change your keys", text: "After it is gone. Best from another device."), safe = c.entry.safe
        switch c.kind {
        case .package:
            let one = c.places.count == 1, spot = p?.spot ?? p?.folder ?? p?.path ?? ""
            var remove = "Delete its folder.", folder = p?.folder ?? spot
            switch p?.kind {
            case .npm where p?.isProject == true:
                folder = spot; let ask = p?.direct == false ? p?.asked.first : nil
                remove = safe.map { "Delete the folder \u{201C}node_modules\u{201D}, then install \($0)." } ?? ask.map { "Take out \(T.quoted($0)), which asked for it. Then delete the folder \u{201C}node_modules\u{201D}." } ?? "Take it out of the project, then delete the folder \u{201C}node_modules\u{201D}."
            case .npm where spot.contains("/_npx/"): remove = "Delete the folder \(T.quoted(Folder.name(Folder.parent(spot)))). It is only a copy for later."; folder = Folder.parent(spot)
            case .npm: remove = "Type \u{201C}npm uninstall -g \(c.name)\u{201D} in Terminal."
            case .pypi where p?.isProject == true: let env = Folder.name(spot.components(separatedBy: "/lib/python")[0]); folder = spot.components(separatedBy: "/lib/python")[0]; remove = "Delete the folder \(T.quoted(env)), then install \(safe ?? "everything but this one") again."
            case .pypi: remove = "Type \u{201C}pip uninstall \(c.name)\u{201D} in Terminal."
            case .gem: remove = "Type \u{201C}gem uninstall \(c.name)\u{201D} in Terminal."
            default: break
            }
            return [p?.isProject == true ? Step(title: one ? "Stop work in \(T.quoted(ai))" : "Stop work in these projects", text: "Quit your editor and your AI there. Do not start the project.") : Step(title: "Quit your editors and your AI", text: "They may be using it right now."),
                    Step(title: one ? "Remove the package" : "Remove the package everywhere", text: remove, act: .finder(one ? [folder] : c.places.compactMap { $0.spot ?? $0.folder }), label: one ? "Show folder" : "Show folders"), keys]
        case .editor: return [Step(title: "Remove it in \(ai)", text: "Open Extensions there, find it, and choose Uninstall."), Step(title: "Quit \(ai)", text: "So that nothing of it goes on running."), keys]
        case .tool: return [Step(title: "Quit \(ai)", text: "So that it stops using the tool."), Step(title: "Take the tool out of \(ai)", text: "Remove \(T.quoted(c.name)) from the file \(T.quoted(Folder.name(p?.path ?? ""))), or in the settings of \(ai).", act: .finder([p?.path ?? ""]), label: "Show file"), keys]
        case .skill: return [Step(title: "Quit \(ai)", text: "So that it stops using the skill."), Step(title: "Delete the skill", text: "Move the folder \(T.quoted(Folder.name(p?.path ?? ""))) to the Trash.", act: .finder([p?.path ?? ""]), label: "Show folder"), keys]
        case .app: return [Step(title: "Quit it", text: "If it does not quit, restart this Mac."), Step(title: "Move it to the Trash", text: AlertWords.folder(p?.path ?? ""), act: .finder([p?.path ?? ""]), label: "Show in Finder"), keys]
        }
    }

    private func key(_ k: RiskKey, _ c: BadCase) -> AddOnStory.Key {
        func web(_ t: String, _ text: String, _ u: String, _ l: String = "Open") -> AddOnStory.Key { .init(id: k.id, title: t, text: text, act: .web(URL(string: u)!), label: l, done: c.changed.contains(k.id)) }
        switch k.id {
        case "github": return web("GitHub", "The login of the \u{201C}gh\u{201D} tool", "https://github.com/settings/applications")
        case "ssh": return web("SSH keys", "\(T.full(k.count, "key")) in your home folder", "https://docs.github.com/en/authentication/connecting-to-github-with-ssh/generating-a-new-ssh-key-and-adding-it-to-the-ssh-agent", "How")
        case "npm": return web("npm", "The login for your own packages", "https://www.npmjs.com/settings/~/tokens")
        case "pypi": return web("PyPI", "The login for your own packages", "https://pypi.org/manage/account/")
        case "aws": return web("AWS", "The login for your cloud", "https://console.aws.amazon.com/iam/home#/security_credentials")
        case "google": return web("Google Cloud", "The login for your cloud", "https://myaccount.google.com/connections")
        case "docker": return web("Docker", "The login for your images", "https://app.docker.com/settings/personal-access-tokens")
        case "claude": return web("Claude", "The login of Claude Code", "https://claude.ai/settings")
        case "chatgpt": return web("ChatGPT", "The login of Codex", "https://chatgpt.com/#settings/Security")
        case "gemini": return web("Gemini", "The login of the Gemini tool", "https://myaccount.google.com/connections")
        case let id where id.hasPrefix("env|"): return .init(id: id, title: "Keys in \(T.quoted(id.dropFirst(4).split(separator: "/").suffix(2).joined(separator: "/")))", text: "In the file \(T.quoted(Folder.name(k.path)))", act: .finder([k.path]), label: "Show", done: c.changed.contains(id))
        default: return .init(id: k.id, title: k.id == "kube" ? "Kubernetes" : k.id, text: k.id == "kube" ? "The logins for your servers" : "A login on this Mac", act: .finder([k.path]), label: "Show", done: c.changed.contains(k.id))
        }
    }

    /// What "Copy the steps" puts on the clipboard. It can be pasted into a note on another device.
    private func letter(_ c: BadCase) -> String {
        let steps = self.steps(c), keys = c.keys.map { key($0, c) }
        return "\(T.named(c)) is known to be bad. It is \(T.place(c)).\n\n" + steps.enumerated().map { "\($0.offset + 1). \($0.element.title)\n   \($0.element.text)" }.joined(separator: "\n") + (keys.isEmpty ? "" : "\n\nKeys to change:\n" + keys.map { "- \($0.title): \(AlertWords.lowerFirst($0.text))" }.joined(separator: "\n")) + (c.entry.url.map { "\n\nThe report: \($0.absoluteString)" } ?? "")
    }

    // MARK: AI tools, skills and extensions

    private func origin(_ a: AddOn) -> (title: String, text: String) {
        let l = a.look, since = a.since.map { "You added it \(calendar.isDate($0, inSameDayAs: now) ? "today" : "on \(T.long($0))")." } ?? "It was here before Pulse looked for the first time."
        if let r = l.repo { return ("The GitHub project \(T.quoted(r.components(separatedBy: "/").last ?? r))", since) }
        if let p = l.plugin { return ("The plugin \(T.quoted(p))", since) }
        if a.kind == .editor { return (l.market == "A file" ? "A file on this Mac" : l.market ?? "Not known", since) }
        if let n = l.packageName { return ("The package \(T.quoted(n))", since) }
        return ("The settings of \(a.usedBy)", since)
    }
    private func off(_ a: AddOn, _ ais: String) -> [String] {
        switch a.kind {
        case .skill: a.look.plugin.map { ["Type \u{201C}/plugin\u{201D} in Claude Code.", "Choose \(T.quoted($0)), then Disable."] } ?? ["Quit \(ais).", "Show the skill in Finder, and move its folder somewhere else.", "Open \(ais) again. Put the folder back to turn it on."]
        case .editor: ["Open Extensions in \(ais).", "Find \(T.quoted(a.name)), and choose Disable."]
        default: a.look.plugin.map { ["Type \u{201C}/plugin\u{201D} in Claude Code.", "Choose \(T.quoted($0)), then Disable."] } ?? ["Quit \(ais).", "Take \(a.kind == .start ? "the line with \(T.quoted(a.name))" : T.quoted(a.name)) out of the file \(T.quoted(Folder.name(a.path))), or turn it off in the settings of \(ais).", "Open \(ais) again."]
        }
    }

    mutating func addOn(_ a: AddOn) {
        let twins = m.here.filter { $0.twin == a.twin }.map(\.usedBy).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.sorted(), ais = AlertWords.list(twins), ai = a.usedBy, l = a.look, state = m.state(a, now: now)
        s.title = a.name; s.glyph = AddOnGlyph(a.kind); s.how = off(a, ais)
        let what = switch a.kind { case .tool: "An AI tool for \(ais)"; case .skill: "A skill for \(ais)"; case .start: "Runs with \(ai)"; case .editor: "An extension for \(ais)\(l.version.map { ", version \($0)" } ?? "")" }
        s.subtitle = what + (state == .new ? ", added \(at(a.since!))" : a.when.map { ", changed \(at($0))" } ?? "")
        let show = Button(act: .finder([a.path]), label: "Show in Finder"), how = Button(act: .how, label: "How to turn it off"), from = origin(a)
        let turn = Tip(icon: "power", title: "Turn it off until you know", text: a.kind == .skill ? "In \(ai), or by moving its folder away." : a.kind == .editor ? "In \(ai), under Extensions." : "In \(ai), or in the file \(T.quoted(Folder.name(a.path))).", act: nil)
        let off = Tip(icon: "power", title: "Turn it off", text: turn.text, act: .how, label: "How"), folder = Tip(icon: "folder", title: "Show in Finder", text: AlertWords.folder(a.path), act: show.act, label: "Show")
        func ask(_ c: AddOnChange) -> Tip { Tip(icon: "pencil", title: "Ask the maker", text: "Pulse writes down what changed, for you to send.", act: .copy(letter(a, c)), label: "Copy it") }

        switch state {
        case .open(let c), .fine(let c):
            let fine = state == .fine(c), hot: AroundTone = fine ? .none : .warm, word = fine ? "Fine" : "New", day = AppText.day(c.at, now: now, calendar: calendar)
            s.tone = fine ? .ok : .warm; s.head = "What changed \(day == "Today" ? "today" : day == "Yesterday" ? "yesterday" : "on \(day)")"
            s.buttons = fine ? [Button(act: .undo(c.key), label: "Undo")] : c.kind == .address || c.kind == .program ? [Button(act: .fine(c.key), label: "I changed it", main: true), show, how] : [Button(act: show.act, label: show.label, main: true), Button(act: .fine(c.key), label: "That is fine"), how]
            switch c.kind {
            case .skill:
                let files = c.scripts + c.edited, n = files.count, first = files.first.map(Folder.name) ?? "", had = !(l.scripts ?? [:]).keys.allSatisfy(c.scripts.contains)
                s.question = "This AI skill does more than before"; s.pill = ("pencil", "It can do more now")
                s.text = "\(day == "Today" ? "Until today" : "Before,") it \(had ? "did not have this" : "only told \(ai) what to do"). Now it \(had ? "runs \(c.scripts.isEmpty ? "a changed script" : "a new script")" : "also runs a script"), and names a web address it never had."
                s.plates = [c.same ? same("Comes from") : Plate(name: "Comes from", tone: hot, word: "Another project", sign: "questionmark.circle"), c.count == 0 ? Plate(name: "It says", tone: .ok, word: "The same") : Plate(name: "It says", tone: fine ? .ok : .warm, word: T.full(c.count, "new line"), news: fine ? 0 : min(4, c.count)), Plate(name: "It runs", tone: fine ? .ok : .warm, word: T.full(n, "script"), news: fine ? 0 : min(4, n))]
                s.lines = [Line(icon: "terminal", who: "It runs", title: n == 1 ? c.scripts.isEmpty ? "The script \(T.quoted(first)) is different" : "A new script, \(T.quoted(first))" : "\(n) new or changed scripts", text: n == 1 ? "\(ai) may run it when it uses this skill." : AlertWords.list(files.map(Folder.name), limit: 3) + ".", tone: hot, word: word),
                           Line(icon: "globe", who: "It names", title: c.hosts.count == 1 ? c.hosts[0] : "\(c.hosts.count) web addresses", text: c.hosts.count == 1 ? "A web address that was not in it before." : AlertWords.list(c.hosts, limit: 2) + ".", tone: hot, word: word),
                           c.count == 0 ? nil : Line(icon: "pencil", who: "It says", title: "\(T.full(c.count, "new line")) for \(ai)", text: "You can read \(c.count == 1 ? "it" : "them") below.", tone: hot, word: word),
                           Line(icon: c.same ? "checkmark.seal" : "questionmark.circle", who: "From", title: l.repo == nil && l.plugin == nil ? "Not known" : c.same ? l.repo == nil ? "The same plugin" : "The same GitHub project" : "Another project than before", text: from.text, tone: l.repo == nil && l.plugin == nil ? .none : c.same ? .ok : hot, word: l.repo == nil && l.plugin == nil ? "A clue" : c.same ? "Same" : word)].compactMap { $0 }
                if !c.lines.isEmpty { s.says = (ai, c.before, c.lines, c.count - c.lines.count) }
                s.why = [Tip(icon: "arrow.down.to.line", title: "Often: the maker added something", text: "Skills get updates, like apps do."), Tip(icon: "eye", title: "Sometimes: it wants more from you", text: "A good maker says what is sent, and why."), Tip(icon: "nosign", title: "Rarely: someone took over the project", text: "Then your AI does what they write.", tone: .warm)]
                s.tips = [ask(c), Tip(icon: "folder", title: "Go back to the old one", text: "Pulse shows you the files that changed.", act: .finder(files.map { "\(a.path)/\($0)" } + (c.count > 0 ? ["\(a.path)/SKILL.md"] : [])), label: "Show files"), turn]
            case .address:
                s.question = "\(a.name) goes somewhere new"; s.pill = ("globe", "A new address"); s.text = "Before: \(c.from ?? "this Mac"). Now: \(c.to ?? "another address"). Did you change this?"
                s.plates = [Plate(name: "It goes to", tone: fine ? .ok : .warm, word: "A new address", sign: "globe"), Plate(name: "Used by", tone: .ok, word: ais), Plate(name: "It runs", tone: .ok, word: l.server == nil ? "On this Mac" : "On their server")]
                s.lines = [Line(icon: "globe", who: "Before", title: c.from ?? "This Mac", text: "Pulse has seen it go there since \(T.long(a.since ?? m.aiSince ?? c.at)).", tone: .none, word: "Until \(day.lowercased() == "today" ? "today" : day)"), Line(icon: "globe", who: "Now", title: c.to ?? "Another address", text: "Another owner than before, as far as the name tells.", tone: hot, word: word),
                           Line(icon: "sparkles", who: "Used by", title: ais, text: "It gives this tool what it needs for its job.", tone: .say, word: "Good to know"), Line(icon: "doc.text", who: "Set in", title: "The file \(T.quoted(Folder.name(a.path)))", text: AlertWords.folder(a.path), tone: .none, word: "A clue")]
                s.why = [Tip(icon: "arrow.right", title: "Often: the maker moved it", text: "Then their website says so."), Tip(icon: "pencil", title: "Sometimes: you changed it yourself", text: "Or an app you use did it for you."), Tip(icon: "nosign", title: "Rarely: someone put it there", text: "Then they read what your AI sends to this tool.", tone: .warm)]
                s.tips = [Tip(icon: "magnifyingglass", title: "Look up the new address", text: "Does it belong to the maker?", act: AppText.lookUp("\(a.name) \(c.to ?? "")").map { .web($0) }, label: "Search"), folder, turn]
            case .program:
                s.question = "\(a.name) runs something else"; s.pill = ("terminal", "Another program"); s.text = "Before: \(c.from ?? "nothing Pulse knows"). Now: \(c.to ?? "something else"). Did you change this?"
                s.plates = [Plate(name: "It runs", tone: fine ? .ok : .warm, word: "Something else", sign: "terminal"), Plate(name: "Used by", tone: .ok, word: ais), Plate(name: "It goes to", tone: .ok, word: l.server == nil ? "This Mac" : "Their server")]
                s.lines = [Line(icon: "terminal", who: "Before", title: c.from ?? "Not known", text: "Until \(at(c.at).replacing("on ", with: "")).", tone: .none, word: "Before"), Line(icon: "terminal", who: "Now", title: c.to ?? "Something else", text: l.package == nil ? "A program on this Mac." : "A package that \(ai) gets from the internet.", tone: hot, word: word), Line(icon: "doc.text", who: "Set in", title: "The file \(T.quoted(Folder.name(a.path)))", text: AlertWords.folder(a.path), tone: .none, word: "A clue")]
                s.why = [Tip(icon: "arrow.down.to.line", title: "Often: the maker renamed it", text: "Then their website says so."), Tip(icon: "pencil", title: "Sometimes: you changed it yourself", text: "Or an app you use did it for you."), Tip(icon: "nosign", title: "Rarely: someone put it there", text: "What your AI starts can do what you can do.", tone: .warm)]
                s.tips = [Tip(icon: "magnifyingglass", title: "Look up what it runs now", text: "Does it belong to the maker?", act: AppText.lookUp("\(a.name) \(c.to ?? "")").map { .web($0) }, label: "Search"), folder, turn]
            case .start, .version:
                s.question = "Something new runs with \(ai)"; s.pill = ("arrow.triangle.2.circlepath", "Runs by itself"); s.text = "\(T.quoted(a.name)) now runs \(T.moment(l.event, ai)). \(l.plugin == nil ? "It was added to the settings of \(ai)" : "A plugin added it") \(at(c.at).components(separatedBy: " at ")[0])."
                s.plates = [Plate(name: "Comes from", tone: .ok, word: l.plugin == nil ? "Your settings" : "A plugin", sign: "checkmark.seal"), Plate(name: "Used by", tone: .ok, word: ai), Plate(name: "It runs", tone: fine ? .ok : .warm, word: "By itself", news: fine ? 0 : 1)]
                s.lines = starts(a, hot, word)
                s.why = [Tip(icon: "arrow.triangle.2.circlepath", title: "Often: a plugin needs it", text: "To load something, or to check what \(ai) does."), Tip(icon: "pencil", title: "Sometimes: you added it yourself", text: "Or you asked \(ai) to."), Tip(icon: "nosign", title: "Rarely: someone put it there", text: "It runs without asking you.", tone: .warm)]
                s.tips = [folder, turn]
            }
            if fine {
                s.question = "Pulse stays quiet about this change"; s.text = "It tells you if this \(a.kind == .skill ? "skill" : a.kind == .start ? "one" : "tool") changes again."; s.pill = ("checkmark", "Fine for you"); s.tips = s.tips.map { $0.act == nil ? off : $0 }
            }
        case .changed(let c): ordinary(a, ais, from); s.head = "What Pulse knows"; if let v = c.to, c.from != c.to { s.lines.insert(Line(icon: "arrow.down.to.line", who: "Changed", title: "Now version \(v)", text: "\(c.from.map { "It was \($0) before. " } ?? "")A newer version from the same place is normal.", tone: .ok, word: "Normal"), at: 1) }
            if c.kind == .skill { s.lines.insert(Line(icon: "pencil", who: "Changed", title: c.count > 0 ? "\(T.full(c.count, "new line")) for \(ai)" : c.hosts.isEmpty ? "A script is different" : "It names \(c.hosts[0])", text: "Changed \(at(c.at)). One new thing alone is normal.", tone: .say, word: "Normal"), at: 1); if !c.lines.isEmpty { s.says = (ai, c.before, c.lines, c.count - c.lines.count) } }
            s.tips = [off, folder]
        case .new:
            ordinary(a, ais, from); s.tone = .say; s.question = "\(a.name) is new in \(ais)"; s.text = a.kind == .editor ? "Pulse looks for it on the list of known bad ones." : "Pulse remembers what it runs and where it goes, and tells you if that changes."
            s.pill = ("sparkles", "New \(at(a.since!).components(separatedBy: " at ")[0])"); s.plates[0] = Plate(name: s.plates[0].name, tone: .say, word: s.plates[0].word, sign: "sparkles"); s.tips = [off, folder]
        case .plain: ordinary(a, ais, from); s.tips = [off, folder]
        }
    }
    private func starts(_ a: AddOn, _ tone: AroundTone, _ word: String) -> [Line] {
        [Line(icon: "terminal", who: "It runs", title: T.quoted(a.name), text: "\(AlertWords.upperFirst(T.moment(a.look.event, a.usedBy))).", tone: tone, word: word),
         Line(icon: a.look.plugin == nil ? "gearshape" : "shippingbox", who: "From", title: a.look.plugin.map { "The plugin \(T.quoted($0))" } ?? "The settings of \(a.usedBy)", text: a.look.repo.map { "From the GitHub project \(T.quoted($0))." } ?? AlertWords.folder(a.path), tone: .say, word: "A clue")]
    }

    /// The page of one that did nothing odd.
    private mutating func ordinary(_ a: AddOn, _ ais: String, _ from: (title: String, text: String)) {
        let l = a.look, scripts = l.scripts?.count ?? 0, hosts = l.hosts ?? [], where_: Line
        s.question = looks && m.list != nil ? "Nothing is known against it" : a.kind == .editor ? "An extension for \(ais)" : "Nothing odd about it"
        s.text = a.kind == .editor ? "Pulse looks for it on the list of known bad ones." : "Pulse remembers what it runs and where it goes, and tells you if that changes."
        s.pill = ("checkmark", looks && m.list != nil ? "Not on the list" : "Nothing odd")
        where_ = Line(icon: a.kind == .editor ? "puzzlepiece.extension" : "sparkles", who: "Used by", title: ais, text: a.kind == .editor ? "It can do what \(ais) can do." : "It decides when to use it.", tone: .none, word: "Good to know")
        let origin = Line(icon: "folder", who: "From", title: from.title, text: from.text, tone: .none, word: "A clue"), seal = looks && m.list != nil ? Plate(name: "The list", tone: .ok, word: "Not on it", sign: "checkmark.seal") : Plate(name: "The list", tone: .none, word: "Not looked up", sign: "questionmark.circle")
        switch a.kind {
        case .tool:
            let line = l.server.map { Line(icon: "globe", who: "It goes to", title: $0, text: "\(ais) send\(ais.contains(" and ") ? "" : "s") there what the tool needs for its job.", tone: .none, word: "Good to know") }
                ?? l.packageName.map { Line(icon: "terminal", who: "It runs", title: T.quoted($0), text: l.version.map { "Version \($0), on this Mac." } ?? "On this Mac, and always the newest version.", tone: .none, word: "Good to know") }
                ?? Line(icon: "terminal", who: "It runs", title: l.program.map { T.quoted(Folder.name($0)) } ?? "Not known", text: "A program on this Mac.", tone: .none, word: "Good to know")
            s.plates = [seal, Plate(name: "Used by", tone: .ok, word: ais), Plate(name: l.server == nil ? "It runs" : "It goes to", tone: .ok, word: l.server == nil ? "On this Mac" : "Their server")]; s.lines = [onList(), line, where_, origin]
        case .skill:
            s.plates = [seal, Plate(name: "It says", tone: .ok, word: T.full(l.text.split(separator: "\n").count, "line")), Plate(name: "It runs", tone: .ok, word: scripts == 0 ? "Nothing" : T.full(scripts, "script"))]
            s.lines = [onList(), Line(icon: "terminal", who: "It runs", title: scripts == 0 ? "No scripts" : AlertWords.list((l.scripts ?? [:]).keys.sorted().map(Folder.name), limit: 2), text: scripts == 0 ? "It only tells \(ais) what to do." : "\(ais) may run \(scripts == 1 ? "it" : "them") when it uses this skill.", tone: .none, word: "Good to know"), hosts.isEmpty ? nil : Line(icon: "globe", who: "It names", title: hosts.count == 1 ? hosts[0] : T.full(hosts.count, "web address", "web addresses"), text: hosts.count == 1 ? "A web address in its files." : AlertWords.list(hosts, limit: 2) + ".", tone: .none, word: "Good to know"), origin].compactMap { $0 }
        case .start: s.plates = [seal, Plate(name: "Used by", tone: .ok, word: a.usedBy), Plate(name: "It runs", tone: .ok, word: "By itself")]; s.lines = [onList()] + starts(a, .none, "Good to know")
        case .editor: s.plates = [seal, Plate(name: "Used by", tone: .ok, word: ais), Plate(name: "Version", tone: .ok, word: l.version ?? "Not known")]; s.lines = [onList("Version \(l.version ?? "")"), where_, origin]
        }
    }

    /// What "Copy it" puts on the clipboard: for the maker, in plain words.
    private func letter(_ a: AddOn, _ c: AddOnChange) -> String {
        let all = c.scripts.map { "- a new script, \u{201C}\($0)\u{201D}" } + c.edited.map { "- a script that is different now, \u{201C}\($0)\u{201D}" } + c.hosts.map { "- a web address, \($0)" } + (c.lines.isEmpty ? [] : ["- new lines for the AI:"] + c.lines.map { "    \($0)" })
        return "Hello,\n\nI use the skill \u{201C}\(a.name)\u{201D} with \(a.usedBy). \(AlertWords.upperFirst(at(c.at).components(separatedBy: " at ")[0])) it changed, and now has:\n\n\(all.joined(separator: "\n"))\n\nCan you tell me what this is for, what it sends, and where to?\n\nThank you"
    }

    // MARK: Packages of a project, and Homebrew

    mutating func packages(_ p: PackSet) {
        let bad = m.openCases.filter { c in c.gone == nil && c.places.contains { $0.id == p.id } }, near = m.near.filter { $0.set == p.id }, shops = p.kinds.map(\.shop), have = looks && m.list != nil
        s.title = p.name; s.glyph = .box; s.subtitle = "\(p.isProject ? "Your project" : "For all of this Mac"), \(T.full(p.count, "code package")), changed \(at(p.at))"
        let sure = bad.filter(\.isSure).count
        s.lines = bad.isEmpty ? [onList("None of them").with(word: have ? "None" : nil)] : bad.prefix(6).map { c in Line(icon: "nosign", who: "The list", title: T.named(c), text: c.isSure ? "This version is known to be bad." : "Its name is on the list, without a version.", tone: c.isSure ? .bad : .warm, word: c.isSure ? "Known bad" : "Not sure") }
        let some = p.running.prefix(3).map { $0 }
        s.lines += [near.first.map { n in Line(icon: "checkmark", who: "Same name", title: "\(n.name) \(n.version) is a safe version", text: near.count > 1 ? "And \(near.count - 1) more with the name of a bad one." : "Only \(n.entry.versions.count == 1 ? "version \(n.entry.versions[0])" : "other versions") \(n.entry.versions.count == 1 ? "was" : "were") bad.", tone: .ok, word: "Safe") },
                    p.running.isEmpty ? nil : Line(icon: "bolt", who: "It runs", title: "\(T.full(p.running.count, "package")) run\(p.running.count == 1 ? "s" : "") something when installed", text: AlertWords.list(some) + (p.running.count > 3 ? " and more" : "") + ". Some need it to work.", tone: .none, word: "Good to know"),
                    Line(icon: "folder", who: "Where", title: p.isProject ? "In \(T.quoted(Folder.name(Folder.parent(p.path))))" : AlertWords.upperFirst(AlertWords.folder(p.path)), text: "From \(AlertWords.list(shops)).", tone: .none, word: "A clue")].compactMap { $0 }
        let runs = Plate(name: "It runs", tone: .ok, word: p.running.isEmpty ? "Nothing by itself" : "\(p.running.count.formatted()) by themselves"), from = Plate(name: "Comes from", tone: .ok, word: AlertWords.list(shops))
        let show = Button(act: .finder([p.path]), label: "Show in Finder")
        if let c = bad.first {
            s.tone = sure > 0 ? .bad : .warm; s.question = sure > 0 ? "\(T.full(sure, "known bad package"))" : "\(T.full(bad.count, "package")) to look at"; s.text = "\(AlertWords.list(bad.map(\.name), limit: 3)) \(bad.count == 1 ? "is" : "are") on the list."; s.pill = ("nosign", "\(bad.count) on the list")
            s.plates = [Plate(name: "The list", tone: s.tone, word: "\(bad.count) on it", sign: sure > 0 ? "nosign" : "questionmark.circle"), runs, from]; s.buttons = [Button(act: .open("bad:\(c.id)"), label: "See what to do", main: true), show]
        } else if let n = near.first, have {
            s.question = "You have a safe version"; s.text = n.entry.versions.count == 1 ? "A package here has the name of a bad one, but only version \(n.entry.versions[0]) was bad. You have \(n.version)." : "A package here has the name of a bad one, but not the version. You have \(n.name) \(n.version)."; s.pill = ("checkmark", "A safe version")
            s.plates = [Plate(name: "The list", tone: .ok, word: "Not on it", sign: "checkmark.seal"), runs, from]; s.buttons = [show]
        } else {
            s.question = have ? "None of them is known to be bad" : "\(T.full(p.count, "code package"))"; s.text = have ? "Pulse compared all \(p.count.formatted()) with \(listed)." : "Pulse has not compared them with the list so far."; s.pill = have ? ("checkmark", "None on the list") : ("questionmark.circle", "Not looked up")
            s.tone = have ? .ok : .say; s.plates = [have ? Plate(name: "The list", tone: .ok, word: "None on it", sign: "checkmark.seal") : Plate(name: "The list", tone: .none, word: "Not looked up", sign: "questionmark.circle"), runs, from]; s.buttons = [show]
        }
        s.means = "Good to know"; s.why = [Tip(icon: "list.bullet", title: "\u{201C}Not on the list\u{201D} does not mean safe", text: "It means nobody has reported it yet."), Tip(icon: "clock", title: "Bad ones are often found within a day", text: "Waiting a few days before an update helps.")]
        if bad.count > 1 { s.tips = bad.prefix(6).map { Tip(icon: "nosign", title: $0.name, text: $0.version.map { "Version \($0)" } ?? "", tone: $0.isSure ? .bad : .warm, act: .open("bad:\($0.id)"), label: "Open") } }
    }

    mutating func brew(_ b: AddOnMemory.Brew) {
        s.title = "Homebrew"; s.glyph = .mug; s.subtitle = "\(T.full(b.count, "tool")), changed \(at(b.at))"; s.tone = .say
        s.question = "No list covers these yet"; s.text = "Nobody keeps a public list of bad Homebrew tools. So Pulse counts them, and does not judge them."; s.pill = ("mug", T.full(b.count, "tool"))
        s.plates = [Plate(name: "The list", tone: .none, word: "None yet", sign: "questionmark.circle"), Plate(name: "Used by", tone: .ok, word: "You"), Plate(name: "Comes from", tone: .ok, word: "Homebrew")]
        s.lines = [Line(icon: "list.bullet", who: "The list", title: "None for Homebrew so far", text: "MojoVerify adds one as soon as there is a good source.", tone: .none, word: "Not known"), Line(icon: "checkmark.shield", who: "Checked by", title: "The people behind Homebrew", text: "They look at each tool before it comes into their own collection.", tone: .say, word: "Good to know"), Line(icon: "clock", who: "Changed", title: AlertWords.upperFirst(at(b.at)), text: "The last time a tool was added or updated.", tone: .none, word: "A clue")]
        s.means = "Good to know"; s.why = [Tip(icon: "arrow.triangle.branch", title: "Other collections are not checked", text: "Homebrew calls them \u{201C}taps\u{201D}. Anyone can make one.", tone: .warm)]
    }
}

private extension DeviceStory.Line { func with(word w: String?) -> Self { var l = self; if let w { l.word = w }; return l } }
