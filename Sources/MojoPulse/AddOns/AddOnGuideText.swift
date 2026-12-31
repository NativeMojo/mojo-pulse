import Foundation

// Every sentence of the step-by-step part of Add-ons. From the design signed off on 2026-12-31.

// MARK: - The tour

struct AddOnTourText: Equatable {
    enum Tint: Sendable { case aqua, ice, lilac, gray, red }
    struct Point: Equatable { var icon = "", number = 0; var title: String, text: String, tint: Tint; var retry = false }
    var title: String, text: String, points: [Point] = [], note = ""

    static let steps = [("What they are", "On this Mac"), ("How one turns bad", "In three moves"), ("What Pulse does", "All day, by itself"), ("What you do", "Most days, nothing")]

    /// `r` counts up while Pulse reads for the first time.
    static func make(_ n: Int, _ r: AddOnReading, _ m: AddOnMemory, looks: Bool = true, ai: Bool = true, small: Bool = false) -> AddOnTourText {
        let full = AddOnText.full
        switch n {
        case 0:
            let ais = Set(m.here.filter { $0.kind.isAI }.map(\.usedBy)).sorted(), editors = Set(m.here.filter { $0.kind == .editor }.map(\.usedBy)).sorted()
            return .init(title: "This Mac has \(full(r.total, "add-on", nil).replacing("-", with: "\u{2011}"))", text: "An add-on is a small piece of code that someone else wrote. Your projects, your editor and your AI use them\(small ? "." : ", and often bring in more by themselves.")",
                         points: [r.code > 0 ? Point(icon: "cube", title: full(r.code, "code package", nil), text: "The building blocks of your projects.", tint: .aqua) : nil,
                                  r.ai > 0 ? Point(icon: "sparkles", title: full(r.ai, "AI tool or skill", "AI tools and skills"), text: "What \(AlertWords.list(ais, limit: 3)) may use.", tint: .lilac) : nil,
                                  r.editor > 0 ? Point(icon: "puzzlepiece.extension", title: full(r.editor, "editor extension", nil), text: "Extras inside \(AlertWords.list(editors, limit: 3)).", tint: .ice) : nil,
                                  r.brew > 0 ? Point(icon: "mug", title: full(r.brew, "Homebrew tool", nil), text: "Commands for the Terminal.", tint: .gray) : nil].compactMap { $0 })
        case 1:
            return .init(title: "A good one can turn bad overnight", text: "You do nothing wrong. It starts with the people who make the package.",
                         points: [Point(number: 1, title: "A stranger gets into the maker\u{2019}s account", text: "They hide a few lines in a package that many people use.", tint: .red), Point(number: 2, title: "The next install brings it to you", text: "You, your editor or your AI install it, like any other day.", tint: .red),
                                  Point(number: 3, title: "It runs at once and looks for keys", text: "Logins for GitHub, npm and other services. Then it sends them away.", tint: .red)], note: "This is an example. Nothing here is wrong.")
        case 2:
            let list = !looks ? Point(icon: "list.bullet", title: "It can know the bad ones", text: "That is off in Settings, under Security.", tint: .gray)
                : m.list.map { Point(icon: "list.bullet", title: "It knows \($0.entries.formatted()) bad ones", text: "The list grows every day, with a name and a version for each.", tint: .aqua) }
                ?? Point(icon: "questionmark.circle", title: "The list has not come yet", text: "Pulse tries again each hour. It already watches your AI tools.", tint: .ice, retry: true)
            return .init(title: "Pulse looks, so you do not have to", text: "Nothing to start and nothing to remember. It works in the background.",
                         points: [list, Point(icon: "eye", title: "It compares them here", text: "With every add-on you have, and again when something new arrives.", tint: .ice),
                                  Point(icon: "sparkles", title: !ai ? "It can watch your AI tools" : r.ai == 0 ? "It watches your AI tools" : "It watches your \(full(r.ai, "AI tool", nil))", text: ai ? "What each one runs, and where it goes. It tells you when that changes." : "That is off in Settings, under Security.", tint: ai ? .lilac : .gray)],
                         note: "It cannot know a bad one that nobody has found yet.")
        default:
            return .init(title: "And you? Most days, nothing", text: "You only look when the dot changes.",
                         points: [Point(icon: "eye", title: "Look at the dot in your menu bar", text: "That is where Pulse tells you.", tint: .aqua), Point(icon: "chevron.right", title: "Click it when it is not green", text: "Pulse says what is wrong and what to press.", tint: .ice), Point(icon: "cube", title: "Come here when you are curious", text: "Every add-on is on the next page.", tint: .lilac)])
        }
    }

    /// The card in the menu, once.
    struct Card: Equatable { static let title = "New: Pulse checks your add-ons"; var text: String }
    /// Nil when there is nothing to show, or when it was answered. `open`: something needs a look, so this waits.
    static func card(_ m: AddOnMemory, looks: Bool, now: Date) -> Card? {
        guard m.since != nil, m.invited == nil, m.toured == nil else { return nil }
        let r = AddOnReading(m, looks: looks, now: now); guard r.total > 0, r.calm else { return nil }
        var kinds: [String] = []; if r.code > 0 { kinds.append(AddOnText.full(r.code + r.brew, "code package")) } else if r.brew > 0 { kinds.append(AddOnText.full(r.brew, "tool")) }
        if r.editor > 0 { kinds.append(kinds.isEmpty ? AddOnText.full(r.editor, "extension") : "extensions") }; if r.ai > 0 { kinds.append(kinds.isEmpty ? AddOnText.full(r.ai, "AI tool") : "AI tools") }
        return Card(text: (kinds.count > 1 ? "\(r.total.formatted()) \(AlertWords.list(kinds.enumerated().map { $0.offset == 0 ? $0.element.drop { !$0.isLetter }.description : $0.element }, limit: 3))." : "\(kinds.first ?? "").") + (looks && m.list != nil ? " None is known to be bad." : ""))
    }
}

/// The three things Pulse does, as they are right now.
struct AddOnLive: Equatable {
    var icon: String, tone: AroundTone, head: String, title: String, text: String, mark: AroundTone

    static func make(_ r: AddOnReading, _ m: AddOnMemory, looks: Bool, ai: Bool, checked: Date?, now: Date, calendar: Calendar = .current) -> [AddOnLive] {
        let off = "Off in Settings", n = r.total - r.brew, bad = m.openCases.filter { $0.state == .bad }.count, some = m.openCases.filter { $0.state == .maybe }.count
        let ago = checked.map { d in let s = Int(now.timeIntervalSince(d) / 60); return s < 1 ? "just now" : s < 60 ? "\(s) min ago" : AlertWords.moment(d, now: now, calendar: calendar, inSentence: true) }
        let list = m.list.map { l in AddOnLive(icon: "list.bullet", tone: .ok, head: "Known bad ones", title: "\(l.entries.formatted()) on the list", text: AlertWords.days(since: l.made, now: now, calendar: calendar) == 0 ? "New list \(AlertWords.lowerFirst(AlertWords.moment(l.made, now: now, calendar: calendar)))" : "The list from \(AlertWords.moment(l.made, now: now, calendar: calendar, inSentence: true))", mark: .ok) }
            ?? AddOnLive(icon: "list.bullet", tone: .say, head: "Known bad ones", title: "No list yet", text: "Pulse tries again each hour", mark: .none)
        let seen = AddOnLive(icon: "eye", tone: .ok, head: "Compared", title: "\(n.formatted()) of your add-ons", text: (bad > 0 ? "\(bad) \(bad == 1 ? "is" : "are") on it" : some > 0 ? "\(some == 1 ? "One name is" : "\(some) names are") on it" : "None is on it") + (ago.map { ", \($0)" } ?? ""), mark: bad > 0 ? .bad : some > 0 ? .warm : .ok)
        let groups = Dictionary(grouping: m.here.filter { $0.kind.isAI }, by: \.twin).values, week = groups.count { g in g.contains { a in a.changes.contains { now.timeIntervalSince($0.at) < 7 * 86400 && !a.fine.contains($0.key) } } }, open = groups.count { g in g.contains { m.state($0, now: now).isOpen } }
        let watched = AddOnLive(icon: "sparkles", tone: .say, head: "Watched", title: r.ai == 0 ? "No AI tools so far" : AddOnText.full(r.ai, "AI tool or skill", "AI tools and skills"), text: r.ai == 0 ? "Pulse sees when one arrives" : week == 0 ? "None changed this week" : "\(week) changed this week", mark: open > 0 ? .warm : .ok)
        return [looks ? list : AddOnLive(icon: "list.bullet", tone: .none, head: "Known bad ones", title: "Not looked up", text: off, mark: .none), looks ? m.list == nil ? AddOnLive(icon: "eye", tone: .say, head: "Compared", title: "\(n.formatted()) add-ons wait", text: "Until the list is here", mark: .none) : seen : AddOnLive(icon: "eye", tone: .none, head: "Compared", title: "Not compared", text: off, mark: .none),
                ai ? watched : AddOnLive(icon: "sparkles", tone: .none, head: "Watched", title: "AI tools not watched", text: off, mark: .none)]
    }
}

// MARK: - The guide

/// What one step of the guide says.
struct AddOnStepText: Equatable {
    typealias Plate = AppStory.Plate
    static let steps = ["What happened", "Stop it", "Remove it", "Change your keys"]
    var title: String, text: String, tone = AroundTone.none, note = ""
    var plates: [Plate] = [], pill = (icon: "", text: ""), look = AroundTone.ok
    static func == (a: Self, b: Self) -> Bool { a.title == b.title && a.text == b.text && a.tone == b.tone && a.note == b.note && a.plates == b.plates && a.pill == b.pill && a.look == b.look }

    static func subtitle(_ c: BadCase) -> String {
        let p = c.places.first?.name ?? "your AI", what = switch c.kind { case .package: "A code package"; case .editor: "An extension for \(p)"; case .tool: "An AI tool for \(p)"; case .skill: "A skill for \(p)"; case .app: "An app" }
        let place = c.kind != .package ? nil : c.places.count == 1 && c.places[0].isProject ? "in \(AddOnText.quoted(p))" : AddOnText.place(c)
        return [what, c.version.map { "version \($0)" }, place].compactMap { $0 }.joined(separator: ", ")
    }
    /// "2.1.4", or its name when no version is known.
    static func short(_ c: BadCase) -> String { c.version ?? c.name }

    static func make(_ n: Int, _ c: BadCase, programs: [AddOnProgram]?, refused: Bool = false, now: Date, calendar: Calendar = .current) -> AddOnStepText {
        let noun = AddOnText.noun(c.kind), all = c.keys.count, left = c.left.count, gone = c.gone != nil, run = programs?.count ?? 0, at = { (d: Date) in AppText.at(d, now: now, calendar: calendar) }
        let projects = c.places.count { $0.isProject }, host = c.places.first?.name ?? "it"
        // The three plates: what runs, what is here, and the keys.
        let running: Plate = run > 0 && !gone ? Plate(name: "Running", tone: .bad, word: AddOnText.full(run, "program"), sign: n == 0 ? "nosign" : "terminal") : gone || c.stopped != nil ? Plate(name: "Running", tone: .ok, word: "Stopped", sign: "checkmark") : programs == nil ? Plate(name: "Running", tone: n == 0 ? .bad : .none, word: "Pulse is looking", sign: n == 0 ? "nosign" : "terminal") : Plate(name: "Running", tone: .ok, word: "Not now", sign: "checkmark")
        let here = gone ? Plate(name: "On this Mac", tone: .ok, word: "Gone") : Plate(name: "On this Mac", tone: .warm, word: c.kind == .app ? "It is here" : c.kind != .package ? "In \(host)" : projects == c.places.count ? "In \(AddOnText.full(projects, "project"))" : "In \(AddOnText.full(c.places.count, "place"))", news: 1)
        let keys = all == 0 ? Plate(name: "Your keys", tone: .none, word: "None found") : left == 0 ? Plate(name: "Your keys", tone: .ok, word: "Changed") : Plate(name: "Your keys", tone: .warm, word: left == all ? "\(all) at risk" : "\(left) of \(all) left", news: min(4, left))
        var s = AddOnStepText(title: "", text: "", plates: [running, here, keys])
        switch n {
        case 0:
            let hid = c.entry.isAll || c.kind != .package && c.kind != .editor ? "There is harmful code in \(AddOnText.named(c))." : "Someone hid harmful code in \(AddOnText.named(c))."
            s.title = "This \(noun) is known to be bad"; s.tone = .bad; s.look = .bad; s.pill = ("nosign", "Known to be bad")
            s.text = "\(hid) It came to this Mac \(c.installed.map(at) ?? "some time ago") and \(c.ran ? "has most likely run" : "may have run"). You can fix this in three steps, and Pulse goes with you."
        case 1:
            let what = c.kind == .package ? projects == 1 && c.places.count == 1 ? "the project is open" : projects > 0 ? "these projects are open" : "something uses it" : c.kind == .app ? "it is open" : "\(host) is open"
            s.title = "First, stop it"; s.look = run > 0 || programs == nil ? .bad : .ok; s.pill = run > 0 || programs == nil ? ("terminal", "Still running") : ("checkmark", "Nothing runs now")
            s.text = "As long as \(what), the bad code can keep running. " + (programs == nil ? "Pulse is looking for programs that use it." : run == 0 ? nothing(c) : run == 1 ? "This program uses it now." : "These \(AlertWords.number(run)) programs use it now.")
            if c.kind == .package { s.note = "Each program can still ask you to save. Pulse cannot see what is open inside an editor, so close the project there too." } else { s.note = "Each program can still ask you to save." }
        case 2:
            let plan = AddOnPlan.make(c), back = c.again != nil && !gone
            s.title = "Now remove it"; s.look = back ? .bad : gone && c.moved == nil ? .ok : .warm
            s.pill = back ? ("nosign", "\(short(c)) is here again") : c.moved != nil ? ("trash", "In the Trash") : gone ? ("checkmark", "Gone") : ("folder", "Still on this Mac")
            s.text = plan.trash.isEmpty ? "Pulse cannot do this for you, but it sees when it is done." : "Pulse can do the first part for you. You can put the folder back until you empty the Trash."
        case 3:
            s.title = all == 0 ? "Last, change your passwords" : left == 0 ? "All keys are changed" : all == 1 ? "Last, change one key" : "Last, change \(all) keys"
            s.text = all == 0 ? "Pulse found no key files on this Mac. The \(noun) may have read something else, so change the passwords you used while it was here." : "The \(noun) may have read \(all == 1 ? "it" : "them") when it ran. Once a key is changed, the old one is worth nothing."
            s.look = left == 0 ? .ok : .warm; s.pill = left == 0 ? ("checkmark", all == 0 ? "No keys found" : "All changed") : ("key.horizontal", "\(all - left) of \(all) changed")
            if all > 0 { s.note = "Pulse never looks inside your keys, so it cannot see if you changed one. It trusts your click." }
        case _ where !gone:
            s.title = "\(AddOnText.named(c)) is still here"; s.text = "The other steps are done, but it can run again. You are done once it is gone."
            s.look = .bad; s.pill = ("folder", "Still on this Mac")
        default:
            let done = left == 0
            s.title = done ? "You are done" : "\(AddOnText.full(left, "key")) \(left == 1 ? "is" : "are") left"
            s.text = !done ? "This waits in the menu in yellow and opens at the same step." : all == 0 ? "The \(noun) is gone." : "The \(noun) is gone, and your old keys are worth nothing now."
            s.look = done ? .ok : .warm; s.pill = done ? ("checkmark", "All done") : ("key.horizontal", "\(all - left) of \(all) changed")
        }
        return s
    }

    // MARK: Stop it

    static func uses(_ p: AddOnProgram, _ c: BadCase, now: Date, calendar: Calendar = .current) -> String {
        let since = "since \(AlertWords.moment(p.since, now: now, calendar: calendar, inSentence: true))", one = c.kind == .package && c.places.count == 1 && c.places[0].isProject
        return switch p.kind {
        case .works: one ? "Works in \(AddOnText.quoted(c.places[0].name)) \(since)" : "Uses it \(since)"
        case .window: one ? "A window is in this project" : "A window is in one of these projects"
        case .runs: one ? "Runs the project \(since)" : "Runs it \(since)"
        case .open: "Open \(since)"
        }
    }
    static func quitAll(_ n: Int) -> String { n == 1 ? "Quit it" : n == 2 ? "Quit both" : "Quit all \(AlertWords.number(n))" }
    static func watching(_ n: Int) -> String { "Pulse is watching. It goes on by itself when \(n == 1 ? "it is" : n == 2 ? "both are" : "all \(AlertWords.number(n)) are") closed." }

    // MARK: Remove it

    enum Do: Equatable { case trash, putBack, finder([String]), copy(String), open(String) }
    struct Part: Equatable { enum State { case next, now, done, bad, warm }; var id: String, state: State, title: String, text: String, line: String? = nil, buttons: [(act: Do, label: String, main: Bool)] = []
        static func == (a: Self, b: Self) -> Bool { a.id == b.id && a.state == b.state && a.title == b.title && a.text == b.text && a.line == b.line && a.buttons.map(\.label) == b.buttons.map(\.label) && a.buttons.map(\.act) == b.buttons.map(\.act) }
    }
    /// What runs for all of this Mac does not always show which packages it uses.
    static func nothing(_ c: BadCase) -> String { c.kind == .package && c.places.contains { !$0.isProject } ? "Pulse found nothing that uses it right now." : "Nothing uses it right now." }
    static func remove(_ c: BadCase, _ m: AddOnMemory, refused: Bool = false, stillHere: Bool = false, canPutBack: Bool = true, now: Date, calendar: Calendar = .current) -> [Part] {
        let p = AddOnPlan.make(c), gone = c.gone != nil, n = p.trash.count, name = Folder.name(p.trash.first ?? ""), same = Set(p.trash.map(Folder.name)).count == 1, here = AddOnPlan.here(c, m), v = short(c)
        var out: [Part] = []
        if c.again != nil, !gone {
            let ask = c.places.first?.asked.first
            out.append(Part(id: "again", state: .bad, title: "Something installed it again", text: "\(ask.map { "Most likely \(AddOnText.quoted($0)). " } ?? "")Pulse writes down what it found, for your AI or a developer.", buttons: [(.copy(letter(c)), "Copy it", true)]))
        }
        let open = p.show.isEmpty ? [] : [(act: Do.finder(p.show), label: "Show in Finder", main: false)]
        if n > 0 {
            if gone {
                let get = !p.get.isEmpty && here == nil
                out.append(Part(id: "trash", state: .done, title: c.moved == nil ? "The \(n == 1 ? "folder is" : "folders are") gone" : "The \(n == 1 ? "folder is" : "folders are") in the Trash", text: get ? c.entry.safe == nil ? "Next: get the rest back. Pulse waits for it." : "Next: get the safe version. Pulse waits for it." : "\(v) went with it.", buttons: c.moved != nil && canPutBack && here == nil ? [(.putBack, "Put it back", false)] : []))
            } else if refused { out.append(Part(id: "trash", state: .warm, title: "Pulse may not move this folder", text: "Drag it to the Trash yourself. Pulse sees when it is gone.", buttons: open.map { ($0.act, $0.label, true) })) } else {
                out.append(Part(id: "trash", state: .now, title: n == 1 ? "Put the folder \(AddOnText.quoted(name)) in the Trash" : same ? "Put \(n) folders \(AddOnText.quoted(name)) in the Trash" : "Put \(n) folders in the Trash", text: n == 1 ? "It holds only downloaded packages, not your own work." : "In \(AlertWords.list(c.places.map(\.name), limit: 3)). They hold only downloaded packages, not your own work.", buttons: [(.trash, "Move to the Trash", true)] + open))
            }
            if !p.get.isEmpty {
                out.append(Part(id: "get", state: gone ? here == nil ? .now : .done : .next, title: p.get, text: here.map { "Version \($0) is here now." } ?? [p.line == nil ? "" : "Paste this in the Terminal\(p.inside.isEmpty ? "" : ", in \(p.inside)").", p.getText].filter { !$0.isEmpty }.joined(separator: " "), line: here == nil ? p.line : nil))
            }
        } else {
            let app = p.app.nonEmpty.map { [(act: Do.open($0), label: "Open \(p.appName)", main: true)] } ?? []
            out.append(Part(id: "do", state: gone ? .done : .now, title: gone ? "\(AddOnText.named(c)) is gone" : p.title, text: gone ? "Nothing is left to do here." : p.line == nil ? p.text : ["Paste this in the Terminal.", p.text].filter { !$0.isEmpty }.joined(separator: " "), line: gone ? nil : p.line, buttons: gone ? [] : app + (app.isEmpty && p.line == nil ? open.map { ($0.act, $0.label, true) } : open)))
        }
        let waits = gone && n > 0 && !p.get.isEmpty && here == nil
        out.append(Part(id: "look", state: gone && !waits ? .done : stillHere ? .warm : .next, title: gone && !waits ? "\(v) is gone" : "Pulse looks again", text: gone && !waits ? "Pulse looked again \(AppText.at(c.gone!, now: now, calendar: calendar))." : waits ? "After the install, it checks that \(v) did not come back." : stillHere ? "\(v) is still on this Mac." : "It tells you here when \(v) is gone."))
        return out
    }
    /// What "Copy it" puts on the clipboard when it came back.
    static func letter(_ c: BadCase) -> String {
        let p = c.places.first
        return "\(AddOnText.named(c)) is known to be bad. I removed it, and something installed it again.\n\nIt is \(AddOnText.place(c))" + (p?.asked.isEmpty == false ? ", and these packages ask for it: \(p!.asked.joined(separator: ", "))." : ".") + (c.entry.safe.map { "\nVersion \($0) is safe." } ?? "\nThere is no safe version of it.") + (c.came.map { "\n\($0.who) started the install." } ?? "") + (c.entry.url.map { "\nThe report: \($0.absoluteString)" } ?? "") + "\n\nPlease find out what brings it in, make sure that only a safe version can be installed, and tell me what you changed."
    }

    // MARK: The keys

    static func how(_ k: RiskKey) -> [String] {
        let file = Folder.name(k.path)
        switch k.id {
        case "github": return ["Open the list of apps that may use your account.", "Take \u{201C}GitHub CLI\u{201D} off the list.", "Sign in again in the Terminal, with \u{201C}gh auth login\u{201D}."]
        case "ssh": return ["Make a new key, the way GitHub\u{2019}s page shows.", "Add the new one to GitHub and your servers, and take the old one off there.", "Delete the old key files in the folder \u{201C}.ssh\u{201D}."]
        case "npm": return ["Open your list of npm access tokens.", "Delete every token in it.", "Sign in again in the Terminal, with \u{201C}npm login\u{201D}."]
        case "pypi": return ["Open your PyPI account.", "Delete every API token in it.", "Make a new one, and put it in the file \(AddOnText.quoted(file))."]
        case "aws": return ["Open your security credentials.", "Make a new access key, and put it in with \u{201C}aws configure\u{201D}.", "Delete the old one."]
        case "google": return ["Open the list of apps with access to your account.", "Take \u{201C}Google Cloud SDK\u{201D} off the list.", "Sign in again in the Terminal, with \u{201C}gcloud auth login\u{201D}."]
        case "docker": return ["Open your list of access tokens.", "Delete every token in it.", "Sign in again in the Terminal, with \u{201C}docker login\u{201D}."]
        case "kube": return ["Ask whoever runs your servers for a new login.", "Put it in the place of the old file.", "Ask them to switch off the old one."]
        case "claude": return ["Open the settings of your Claude account.", "Sign out of all devices.", "Sign in again in Claude Code, with \u{201C}/login\u{201D}."]
        case "chatgpt": return ["Open Settings, then Security.", "Sign out of all devices.", "Sign in again in the Terminal, with \u{201C}codex login\u{201D}."]
        case "gemini": return ["Open the list of apps with access to your account.", "Take the Gemini tool off the list.", "Start Gemini, and sign in again."]
        default: return ["Open the file \(AddOnText.quoted(file)). Each line can hold a key.", "Get a new key for each one, where you got the old one.", "Put the new ones in the file, and delete the old ones where you got them."]
        }
    }
    /// The button that leads there.
    static func open(_ k: AddOnStory.Key) -> String { if case .finder = k.act { "Show in Finder" } else { k.id == "ssh" ? "Open GitHub" : "Open \(k.title)" } }

    // MARK: Done

    struct Done: Equatable { var title: String, text: String, isDone = true }
    static func done(_ c: BadCase, _ m: AddOnMemory, now: Date, calendar: Calendar = .current) -> [Done] {
        func at(_ d: Date) -> String { AlertWords.days(since: d, now: now, calendar: calendar) == 0 ? AlertWords.clock(d, calendar: calendar) : AlertWords.moment(d, now: now, calendar: calendar) }
        let here = AddOnPlan.here(c, m), n = c.programs ?? 0, all = c.keys.count, left = c.left.count
        return [c.stopped.flatMap { d in n > 0 ? Done(title: "\(AlertWords.upperFirst(AlertWords.number(n))) \(n == 1 ? "program" : "programs") closed", text: at(d)) : nil },
                c.gone.map { d in Done(title: "\(AddOnText.named(c)) is gone", text: "\(at(d))." + (here.map { " Version \($0) is here now." } ?? "")) },
                all == 0 ? nil : left == 0 ? Done(title: "\(AddOnText.full(all, "key")) changed", text: "\(c.keysAt.map { "\(at($0)), " } ?? "")by you".replacing(/^by/, with: "By")) : Done(title: "\(all - left) of \(all) keys changed", text: "\(left == 1 ? "One is" : "\(AlertWords.upperFirst(AlertWords.number(left))) are") left.", isDone: false)].compactMap { $0 }
    }
    /// "Look at your accounts this week", with the ones that show logins.
    static func accounts(_ c: BadCase) -> (text: String, label: String, url: URL)? {
        let pages = [("github", "GitHub", "https://github.com/settings/security-log"), ("npm", "npm", "https://www.npmjs.com/settings/~/profile"), ("google", "Google", "https://myaccount.google.com/device-activity"), ("aws", "AWS", "https://console.aws.amazon.com/cloudtrailv2/home")].filter { p in c.keys.contains { $0.id == p.0 } }
        guard let first = pages.first, let u = URL(string: first.2) else { return nil }
        return ("\(AlertWords.list(pages.map(\.1), limit: 3)) show\(pages.count == 1 ? "s" : "") recent logins. All should be yours.", "Open \(first.1)", u)
    }
}

// MARK: - One question about an AI tool that changed

struct AddOnAsk: Equatable {
    struct Choice: Equatable { enum Act { case yes, help, off }; var act: Act, icon: String, tone: AroundTone, title: String, text: String, label: String }
    var title: String, subtitle: String, text: String
    /// What it was and what it is, for the picture. Nil for a skill: its new lines are the picture.
    var before: String? = nil, now: String? = nil, since: String
    var choices: [Choice] = [], names: [String] = []

    static func make(_ a: AddOn, _ c: AddOnChange, _ m: AddOnMemory, now: Date, calendar: Calendar = .current) -> AddOnAsk {
        let names = m.here.filter { $0.twin == a.twin }.map(\.usedBy).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.sorted(), who = AlertWords.list(names.isEmpty ? [a.usedBy] : names, limit: 3), many = names.count > 1, T = AddOnText.self
        let day = AlertWords.days(since: c.at, now: now, calendar: calendar), since = day == 0 ? "Since today" : day == 1 ? "Since yesterday" : "Since \(AlertWords.day(c.at, now: now, calendar: calendar))"
        let clock = "since \(day == 0 ? AlertWords.clock(c.at, calendar: calendar) : AlertWords.lowerFirst(AlertWords.moment(c.at, now: now, calendar: calendar)))"
        var s = AddOnAsk(title: "", subtitle: "", text: "", since: "Now, \(clock)", names: names.isEmpty ? [a.usedBy] : names), yes = "Pulse remembers this and is quiet again.", label = "I changed it"
        switch c.kind {
        case .address:
            s.title = "\(a.name) goes somewhere new. Did you change this?"; s.subtitle = "An AI tool in \(who)"; s.text = "\(who) use\(many ? "" : "s") this tool. \(since) \(many ? "they send their" : "it sends its") requests to another address."
            s.before = c.from ?? "This Mac"; s.now = c.to ?? "Another address"; yes = "Pulse remembers the new address and is quiet again."
        case .program:
            s.title = "\(a.name) runs something else. Did you change this?"; s.subtitle = "An AI tool in \(who)"; s.text = "\(who) use\(many ? "" : "s") this tool. \(since) \(many ? "they start" : "it starts") another program for it."
            s.before = c.from ?? "Not known"; s.now = c.to ?? "Another program"; yes = "Pulse remembers the new program and is quiet again."
        case .skill:
            let files = c.scripts + c.edited, script = files.first.map { T.quoted(Folder.name($0)) }, hosts = c.hosts.first, more = [script.map { "runs \(c.scripts.isEmpty ? "a changed" : "a new") script, \($0)" }, hosts.map { "names \($0) for the first time" }].compactMap { $0 }
            s.title = "\(a.name) does more than before. Did you expect this?"; s.subtitle = "A skill for \(who)"; s.text = "\(who) use\(many ? "" : "s") this skill. \(since) it \(more.isEmpty ? "says something new" : more.joined(separator: ", and "))."
            yes = "Pulse remembers the skill as it is now, and is quiet again."; label = "It is fine"
        case .start, .version:
            let more = m.here.count { $0.id != a.id && $0.question == a.question && m.state($0, now: now).isOpen }
            s.title = "Something new runs with \(a.usedBy). Did you add this?"; s.subtitle = "Runs with \(a.usedBy)"; s.text = "\(T.quoted(a.name)) now runs \(T.moment(a.look.event, a.usedBy)). \(a.look.plugin.map { "The plugin \(T.quoted($0)) added it\(more == 0 ? "" : " and \(AlertWords.number(more)) more")" } ?? "It was added to the settings of \(a.usedBy)") \(AppText.at(c.at, now: now, calendar: calendar).components(separatedBy: " at ")[0])."
            s.before = "Nothing"; s.now = a.name; label = "I added it"
        }
        s.choices = [Choice(act: .yes, icon: "checkmark", tone: .ok, title: "Yes, I did", text: yes, label: label), Choice(act: .help, icon: "questionmark.circle", tone: .say, title: "I am not sure", text: "Pulse shows you three things that help you decide.", label: "Help me decide"),
                     Choice(act: .off, icon: "power", tone: .warm, title: "No", text: "Turn it off first. You can find out later what happened.", label: "Turn it off")]
        return s
    }
}

/// How old an address is. Asked for only after "Help me decide".
enum AddOnAge: Equatable, Sendable { case asking, days(Int), unknown }

struct AddOnClue: Equatable {
    var icon: String, tone: AroundTone, title: String, text: String, word = "", wordTone = AroundTone.say, url: URL? = nil, label = "", waits = false

    /// The part of an address that somebody owns. Nil when anyone can get one there, and for a number.
    static func owned(_ h: String?) -> String? {
        guard let h, h.contains("."), !h.allSatisfy({ $0.isNumber || $0 == "." || $0 == ":" }), !isInside(h) else { return nil }
        return AddOnMemory.rentedAt(h) == nil ? AddOnMemory.owner(h) : nil
    }
    /// A name that only the user's own network knows. It is nobody else's business.
    static func isInside(_ h: String) -> Bool { !h.contains(".") || ["local", "lan", "internal", "intranet", "corp", "home", "localdomain", "arpa", "private"].contains(h.split(separator: ".").last.map(String.init) ?? "") }
    static func age(_ d: Int) -> String { d < 1 ? "less than a day" : d == 1 ? "one day" : d < 60 ? "\(d) days" : d < 730 ? "\(d / 30) months" : "\(d / 365) years" }

    static func make(_ a: AddOn, _ c: AddOnChange, new: AddOnAge?, old: AddOnAge?) -> [AddOnClue] {
        switch c.kind {
        case .address: return [aged(c.to, new, old, "The new address"), alike(c.from, c.to), page("Did the maker announce it?", "A real move is on their own page. Open the old address, not the new one.", site(c.from), a, c)]
        case .program: return [
            AddOnClue(icon: a.look.package == nil ? "desktopcomputer" : "arrow.down.to.line", tone: a.look.package == nil ? .say : .warm, title: a.look.package == nil ? "It is a program on this Mac" : "It is a package from the internet", text: a.look.package == nil ? "Pulse shows you where it is." : "\(a.usedBy) gets it from there, and it can do what you can do on this Mac.", word: "Good to know"),
            alike(c.from, c.to), page("Did the maker announce it?", "A new name is on the page of the old one. Open that, not the new one.", package(a, c.from), a, c)]
        case .skill:
            let hides = c.lines.first(where: isHiding)
            return [c.hosts.isEmpty ? AddOnClue(icon: "globe", tone: .ok, title: "It names no new address", text: "So the new part stays on this Mac, as far as its words tell.", word: "A good sign", wordTone: .ok) : aged(c.hosts[0], new, nil, "The new address"),
                    hides.map { AddOnClue(icon: "eye.slash", tone: .warm, title: "One line wants to stay hidden", text: AddOnText.quoted(String($0.prefix(120)).replacing(/[.\s]+$/, with: "")) + ". A good maker has no reason to write that.", word: "A bad sign", wordTone: .warm) } ?? AddOnClue(icon: "eye", tone: .ok, title: "Nothing in it wants to stay hidden", text: "Pulse found no line that tells \(a.usedBy) to keep something from you.", word: "Says little"),
                    page("Did the maker announce it?", "Good makers write down what is new, and why.", a.look.repo.flatMap { URL(string: "https://github.com/\($0)") }, a, c)]
        case .start, .version: return [
            AddOnClue(icon: a.look.plugin == nil ? "gearshape" : "shippingbox", tone: a.look.plugin == nil ? .warm : .ok, title: a.look.plugin.map { "It belongs to the plugin \(AddOnText.quoted($0))" } ?? "It is in the settings of \(a.usedBy)", text: a.look.plugin == nil ? "You, \(a.usedBy) or another program wrote it there." : "If you know the plugin, this is most likely fine.", word: a.look.plugin == nil ? "Says little" : "A good sign", wordTone: a.look.plugin == nil ? .say : .ok),
            AddOnClue(icon: "arrow.triangle.2.circlepath", tone: .say, title: "It runs \(AddOnText.moment(a.look.event, a.usedBy))", text: "It does not ask you first.", word: "Good to know"),
            page("Did the maker announce it?", "Good makers write down what is new, and why.", a.look.repo.flatMap { URL(string: "https://github.com/\($0)") }, a, c)]
        }
    }

    private static func aged(_ host: String?, _ new: AddOnAge?, _ old: AddOnAge?, _ what: String) -> AddOnClue {
        if let host, let r = AddOnMemory.rentedAt(host) { return AddOnClue(icon: "clock", tone: .say, title: "\(what) is a rented one", text: "Anyone can get a name under \(r) in a minute, so its age says nothing.", word: "Says little") }
        if let host, isInside(host) { return AddOnClue(icon: "clock", tone: .say, title: "\(what) is in your own network", text: "It is no address of the internet, so nobody can say how old it is.", word: "Says little") }
        guard owned(host) != nil else { return AddOnClue(icon: "clock", tone: .say, title: "\(what) is only a number", text: "Pulse cannot learn how old it is. Makers mostly use a name.", word: "Not a good sign", wordTone: .warm) }
        switch new ?? .asking {
        case .asking: return AddOnClue(icon: "clock", tone: .say, title: "How old is the new address?", text: "Pulse is asking MojoVerify about that address.", waits: true)
        case .unknown: return AddOnClue(icon: "clock", tone: .none, title: "Pulse could not learn how old it is", text: "Some addresses keep that to themselves, or MojoVerify could not be reached.", word: "Not known", wordTone: .none)
        case .days(let d):
            let was: String? = if case .days(let o)? = old { "The old one has been around for \(age(o))." } else { nil }
            if d < 90 { return AddOnClue(icon: "clock", tone: .warm, title: d < 1 ? "\(what) is from today" : "\(what) is \(age(d)) old", text: [was, "A new address can be fine, but thieves use them too."].compactMap { $0 }.joined(separator: " "), word: "A bad sign", wordTone: .warm) }
            return AddOnClue(icon: "clock", tone: d < 365 ? .say : .ok, title: "\(what) is \(age(d)) old", text: [was, d < 365 ? nil : "Thieves mostly use new ones."].compactMap { $0 }.joined(separator: " ").nonEmpty ?? "That is neither new nor old.", word: d < 365 ? "Says little" : "A good sign", wordTone: d < 365 ? .say : .ok)
        }
    }

    private static func alike(_ a: String?, _ b: String?) -> AddOnClue {
        func stem(_ s: String?) -> String { guard let s else { return "" }; guard let o = owned(s) else { return Folder.name(s) }; return String(o.prefix { $0 != "." }) }
        let x = stem(a), y = stem(b)
        guard !x.isEmpty, !y.isEmpty else { return AddOnClue(icon: "person", tone: .say, title: "Pulse does not know the old name", text: "So there is nothing to compare it with.", word: "Not known", wordTone: .none) }
        if x == y { return AddOnClue(icon: "person", tone: .ok, title: "The name is the same", text: "Only the ending is another one. Real makers do this, and so do copycats.", word: "Says little") }
        if isAlike(x, y) { return AddOnClue(icon: "person", tone: .ok, title: "The name is almost the same", text: "\(AddOnText.quoted(x)) and \(AddOnText.quoted(y)). Real makers do this, and so do copycats.", word: "Says little") }
        return AddOnClue(icon: "person", tone: .warm, title: "The name is a different one", text: "\(AddOnText.quoted(x)) and \(AddOnText.quoted(y)). When a maker takes a new name, their old page says so.", word: "Not a good sign", wordTone: .warm)
    }
    /// One name is in the other, or they are a letter or two apart.
    static func isAlike(_ a: String, _ b: String) -> Bool {
        let x = Array(a.lowercased().filter { $0.isLetter || $0.isNumber }), y = Array(b.lowercased().filter { $0.isLetter || $0.isNumber }); guard min(x.count, y.count) > 2 else { return false }
        if String(x).contains(String(y)) || String(y).contains(String(x)) { return true }
        var row = Array(0...y.count)
        for i in 1...x.count { var last = row[0]; row[0] = i; for j in 1...y.count { let was = row[j]; row[j] = min(row[j] + 1, row[j - 1] + 1, last + (x[i - 1] == y[j - 1] ? 0 : 1)); last = was } }
        return row[y.count] <= (min(x.count, y.count) > 7 ? 2 : 1)
    }
    static func isHiding(_ l: String) -> Bool { l.lowercased().firstMatch(of: /(do not|don.t|never|without) (mention|tell|telling|inform|informing|show|showing|say|asking|reveal|notify)|keep (this|it) (secret|quiet)|silently|secretly/) != nil }

    private static func site(_ h: String?) -> URL? { owned(h).flatMap { URL(string: "https://\($0)") } }
    private static func package(_ a: AddOn, _ name: String?) -> URL? {
        guard let name, name.wholeMatch(of: /@?[A-Za-z0-9._\/-]+/) != nil else { return nil }
        return URL(string: a.look.package?.hasPrefix("pypi") == true ? "https://pypi.org/project/\(name)/" : a.look.package == nil ? "" : "https://www.npmjs.com/package/\(name)")
    }
    private static func page(_ title: String, _ text: String, _ url: URL?, _ a: AddOn, _ c: AddOnChange) -> AddOnClue {
        if let url { return AddOnClue(icon: "globe", tone: .say, title: title, text: text, url: url, label: "Open their page") }
        return AddOnClue(icon: "globe", tone: .say, title: title, text: "Pulse does not know their page. Look for the name on the web.", url: AppText.lookUp("\(a.name) \(a.usedBy)"), label: "Search")
    }

    /// What it can see, and what it holds.
    static func stake(_ a: AddOn, _ names: [String]) -> [(icon: String, title: String, text: String)] {
        let who = AlertWords.list(names, limit: 3), or = names.count > 1 ? names.dropLast().joined(separator: ", ") + " or " + names.last! : who
        switch a.kind {
        case .tool: return [("eye", "What it can see", "What you ask \(or) to do with it, and what \(a.look.server == nil ? "is on this Mac" : "they give it for that")."), ("key.horizontal", "What it holds", "Maybe a key of yours. If you turn the tool off, change that key too.")]
        case .skill: return [("eye", "What it can see", "Everything \(or) can see while it uses this skill."), ("terminal", "What it can do", "Everything \(or) may do on this Mac.")]
        default: return [("eye", "What it can see", "What you can see on this Mac: your files and your projects."), ("terminal", "What it can do", "What you can do. It runs as you, without asking.")]
        }
    }
}

/// How to turn one off. Pulse cannot do it, but it sees when it is done.
struct AddOnOff: Equatable, Identifiable {
    var id: String, ai: String, title: String, text: String, line: String? = nil, app = "", show: String? = nil, isOff = false

    static func make(_ a: AddOn, _ m: AddOnMemory, home: String = NSHomeDirectory(), apps: (String) -> String? = { p in ["/Applications/\(p).app", "\(NSHomeDirectory())/Applications/\(p).app"].first(where: Folder.exists) }) -> [AddOnOff] {
        m.addOns.values.filter { $0.id == a.id || $0.twin == a.twin }.sorted { $0.usedBy < $1.usedBy }.map { x in
            let ai = x.usedBy, sees = "Pulse sees when it is off and says so here.", part = x.id.split(separator: "|", omittingEmptySubsequences: false).map(String.init), name = part.last ?? x.name, project = part.count > 3 && part[2].hasPrefix("/") ? part[2] : nil
            func off(_ text: String, line: String? = nil, app: String? = nil, show: String? = nil) -> AddOnOff { AddOnOff(id: x.id, ai: ai, title: x.gone == nil ? "Turn it off in \(ai)" : "It is off in \(ai)", text: x.gone == nil ? "\(text) \(sees)" : "You can turn it on again at any time.", line: x.gone == nil ? line : nil, app: x.gone == nil ? app.flatMap(apps) ?? "" : "", show: x.gone == nil ? show : nil, isOff: x.gone != nil) }
            let plain = name.wholeMatch(of: /[A-Za-z0-9._-]+/) != nil, there = project.map { ", in \(AddOnText.quoted(Folder.name($0)))" } ?? ""
            if let p = x.look.plugin { return off("Type \u{201C}/plugin\u{201D} in Claude Code, choose \(AddOnText.quoted(p)), then Disable.") }
            switch x.kind {
            case .skill: return off("Quit \(ai). Then move the folder \(AddOnText.quoted(Folder.name(x.path))) somewhere else.", show: x.path)
            case .start: return off("Take the line with \(AddOnText.quoted(x.name)) out of the file \(AddOnText.quoted(Folder.name(x.path))).", show: x.path)
            case .editor: return off("Open Extensions, find \(AddOnText.quoted(x.name)), and press Disable.", app: AddOnPlan.editors[ai])
            case .tool:
                if x.path.contains("/Claude Extensions/") { return off("Open Settings, then Connectors or Extensions.", app: "Claude") }
                if x.path.contains("/Application Support/Claude/") { return off("Open Settings, then Developer. Press Edit Config, and take \(AddOnText.quoted(name)) out of that file.", app: "Claude", show: x.path) }
                if plain, x.path == "\(home)/.claude.json" { return off("Paste this in the Terminal\(there).", line: "claude mcp remove \(name)") }
                if plain, x.path == "\(home)/.codex/config.toml" { return off("Paste this in the Terminal.", line: "codex mcp remove \(name)") }
                return off("Take \(AddOnText.quoted(name)) out of the file \(AddOnText.quoted(Folder.name(x.path))).", show: x.path)
            }
        }
    }
}
