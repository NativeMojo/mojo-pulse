import Foundation

/// The sign on glass that stands for a kind of add-on.
enum AddOnGlyph: String, Sendable {
    case box, puzzle, spark, book, loop, mug
    var icon: String { switch self { case .box: "cube"; case .puzzle: "puzzlepiece.extension"; case .spark: "sparkles"; case .book: "book"; case .loop: "arrow.triangle.2.circlepath"; case .mug: "mug" } }
    var colors: (UInt32, UInt32) { switch self { case .box: (0x8aa8c4, 0x44607d); case .puzzle: (0x8ac0ff, 0x3f7fe0); case .mug: (0xa9b6c4, 0x5c6b7c); default: (0xcfa9ff, 0x7650c9) } }
    init(_ k: AddOn.Kind) { self = switch k { case .tool: .spark; case .skill: .book; case .start: .loop; case .editor: .puzzle } }
    /// Nil for a Mac app: it has an icon of its own.
    init?(_ k: BadCase.Kind) { switch k { case .package: self = .box; case .editor: self = .puzzle; case .tool: self = .spark; case .skill: self = .book; case .app: return nil } }
}

/// Words about add-ons that many places share.
enum AddOnText {
    /// "package", in "This package is known to be bad".
    static func noun(_ k: BadCase.Kind, _ n: Int = 1) -> String { let one = switch k { case .package: "package"; case .editor: "extension"; case .tool: "AI tool"; case .skill: "AI skill"; case .app: "app" }; return one + (n == 1 ? "" : "s") }
    static func noun(_ k: AddOn.Kind) -> String { switch k { case .tool: "AI tool"; case .skill: "AI skill"; case .start: "AI tool"; case .editor: "extension" } }
    static func an(_ s: String) -> String { ("aeiouAEIOU".contains(s.first ?? "x") ? "an " : "a ") + s }
    static func quoted(_ s: String) -> String { "\u{201C}\(s)\u{201D}" }
    static func full(_ n: Int, _ one: String, _ many: String? = nil) -> String { "\(n.formatted()) \(n == 1 ? one : many ?? one + "s")" }
    /// "December 28".
    static func long(_ d: Date) -> String { d.formatted(.dateTime.month(.wide).day()) }

    /// When something runs with an AI: "each time Claude starts".
    static func moment(_ event: String?, _ ai: String) -> String {
        switch event?.lowercased() ?? "" {
        case "sessionstart", "startup": "each time \(ai) starts"
        case "userpromptsubmit", "beforesubmitprompt", "beforeagent": "each time you write to \(ai)"
        case "pretooluse", "posttooluse", "beforetool", "aftertool", "beforeshellexecution", "aftershellexecution", "beforemcpexecution", "aftermcpexecution", "afterfileedit", "beforereadfile", "permissionrequest": "each time \(ai) does something"
        case "stop", "subagentstop", "sessionend", "afteragent": "each time \(ai) is done"
        case "statusline": "again and again, for the line under \(ai)"
        default: "at times, together with \(ai)"
        }
    }

    // MARK: Where a case is

    /// "in your project “shop-website”".
    static func place(_ c: BadCase) -> String {
        guard let p = c.places.first else { return "on this Mac" }
        if c.kind == .app { return "on this Mac" }; if c.kind != .package { return "in \(p.name)" }
        if c.places.count > 1 { let n = c.places.count { $0.isProject }; return n == c.places.count ? "in \(n) of your projects" : "in \(c.places.count) places" }
        return p.isProject ? "in your project \(quoted(p.name))" : "on this Mac, for all projects"
    }
    static func named(_ c: BadCase) -> String { c.version.map { "\(c.name) \($0)" } ?? c.name }

    // MARK: Alerts

    static func alert(_ g: AlertGroup, now: Date, calendar: Calendar) -> AlertText? {
        let c = g.context, when = AlertWords.moment(g.lead.startedAt, now: now, calendar: calendar, inSentence: false)
        func v(_ k: String) -> String? { AlertWords.value(c, k) }
        let name = v("name") ?? "An add-on", full = [name, v("version")].compactMap { $0 }.joined(separator: " "), ai = v("ai") ?? "An AI", noun = v("noun") ?? "package", place = v("place") ?? "on this Mac"
        func t(_ row: String, _ sub: String, what: String, matters: String, step: String, _ why: String, then: [String], thenTitle: String) -> AlertText { AlertText(row: row, sub: sub, title: row, when: when, what: what, matters: matters, step: step, why: why, then: then, thenTitle: thenTitle) }
        let keys = "Change the keys and logins it could have read. The page lists them."
        switch g.key {
        case "addons.bad":
            let row = noun == "extension" ? "A bad extension is in \(v("app") ?? "your editor")" : noun == "app" ? "\(name) is known to be bad" : "A bad \(noun) is on this Mac"
            let sub = noun == "package" ? "\(full), \(v("short") ?? place). Change your keys." : noun == "app" ? "Quit it, and move it to the Trash." : "\(full) is known to be bad. Remove it."
            return t(row, sub, what: "\(full) is \(place). Security researchers found harmful code in it.", matters: "Yes. It has most likely run already, and could read the keys and logins on this Mac.",
                     step: "Open the page of this \(noun)", "It has the steps, one after the other.", then: ["Stop using it now.", keys], thenTitle: "What is on the page")
        case "addons.keys":
            return t(v("left").map { "\(AlertWords.upperFirst($0)) \($0.hasPrefix("1 ") ? "is" : "are") left" } ?? "Some keys are left", "\(name) is gone, but it could have read \(v("left")?.hasPrefix("1 ") == true ? "this one" : "these").", what: "\(full) is not on this Mac any more. Removing it does not take back what it may have read.", matters: "It can. Whoever has your old keys can use them until you change them.",
                     step: "Change each key, then tick it on the page", "Best from another device.", then: ["Look for logins and changes that are not yours."], thenTitle: "Afterwards")
        case "addons.maybe":
            let named = v("doubt") == "named", own = v("doubt") == "own"
            return t("This may be a bad \(noun)", named ? "\(name) names an address that is on a list." : own ? "The name of \(name) is on a list." : "The name of \(name) is on a list, without a version.", what: "\(full) is \(place). " + (named ? "It names an address that is on the list of known bad ones." : own ? "Its name is on the list of known bad ones, but yours came from another place." : "Its name is on the list of known bad ones, but the list does not say which version."), matters: "Pulse cannot tell. " + (named ? "A skill that warns about bad addresses names them too." : own ? "It is most likely another package with the same name." : "It can also be a name that went back to its real owner."),
                     step: "Read the report", "It says what was wrong, and when.", then: ["Remove it if you do not need it."], thenTitle: "If you are not sure")
        case "addons.address":
            return t("\(name) goes somewhere new", "\(ai) now sends its requests to another address.", what: "Before, \(name) went to \(v("from") ?? "this Mac"). Now it goes to \(v("to") ?? "another address").", matters: "Usually not. Makers move their services. But everything \(ai) gives this tool now goes there.",
                     step: "Did you change this?", "If you did, say so. If not, look at the page.", then: ["Turn the tool off until you know."], thenTitle: "If you did not change it")
        case "addons.program":
            return t("\(name) runs something else", "\(ai) now starts \(v("to").map(quoted) ?? "another program") for it.", what: "Before, \(name) started \(v("from").map(quoted) ?? "another program"). Now it starts \(v("to").map(quoted) ?? "something else").", matters: "Usually not. But what \(ai) starts can do what you can do on this Mac.",
                     step: "Did you change this?", "If you did, say so. If not, look at the page.", then: ["Turn the tool off until you know."], thenTitle: "If you did not change it")
        case "addons.skill":
            return t("An AI skill does more now", "\(name) runs a new script and names a new address.", what: "\(name) is a skill for \(ai). It now has \(v("script").map { "the script \(quoted($0))" } ?? "a new script"), and names \(v("to") ?? "a web address") for the first time.", matters: "Usually not. Skills get updates, like apps do. But \(ai) does what a skill says.",
                     step: "Read what it tells \(ai) now", "The page shows the new lines.", then: ["Ask the maker. Pulse writes down what changed.", "Turn the skill off until you know."], thenTitle: "If it looks wrong")
        case "addons.start":
            return t("Something new runs with \(ai)", "\(quoted(name)) now runs \(moment(v("event"), ai)).", what: "\(quoted(name)) now runs \(moment(v("event"), ai)). \(v("plugin").map { "The plugin \(quoted($0)) added it." } ?? "It was added to the settings of \(ai).")", matters: "Usually not. Many plugins do this. But it runs by itself, without asking you.",
                     step: "Do you know where it came from?", "If you do, say so. If not, look at the page.", then: ["Turn off the plugin, or take the line out of the settings."], thenTitle: "If you do not know it")
        default: return nil
        }
    }

    /// The same event, once it is over.
    static func past(_ key: String, _ c: [String: String]) -> (title: String, sub: String)? {
        let name = AlertWords.value(c, "name") ?? "An add-on", noun = AlertWords.value(c, "noun") ?? "package", full = [name, AlertWords.value(c, "version")].compactMap { $0 }.joined(separator: " "), ai = AlertWords.value(c, "ai") ?? "An AI"
        switch key {
        case "addons.bad": return ("\(AlertWords.upperFirst(an(noun))) was known to be bad", full)
        case "addons.keys": return ("Keys to change after \(name)", "It could have read them")
        case "addons.maybe": return ("The name of \(name) was on a list", "Without a version")
        case "addons.address": return ("\(name) went somewhere new", AlertWords.value(c, "to") ?? "Another address")
        case "addons.program": return ("\(name) ran something else", AlertWords.value(c, "to") ?? "Another program")
        case "addons.skill": return ("\(name) could do more", "A skill for \(ai) changed")
        case "addons.start": return ("Something new ran with \(ai)", name)
        default: return nil
        }
    }

    static func yes(_ key: String) -> String { key == "addons.keys" ? "All changed" : "That is fine" }
    static func buttons(_ g: AlertGroup) -> [AlertButton] {
        let see = AlertAct.addOn(g.context["id"] ?? "")
        switch g.key {
        case "addons.bad": return [AlertButton(see, "See what to do", .main)]
        case "addons.keys": return [AlertButton(see, "Go on", .main), AlertButton(.allow, "All changed")]
        default: return [AlertButton(see, "See details", .main), AlertButton(.allow, "That is fine")]
        }
    }
    /// The card in the menu, with the sign of the add-on. A Mac app has its own icon.
    static func card(_ g: AlertGroup) -> (glyph: AddOnGlyph?, path: String, name: String)? { g.key.hasPrefix("addons.") ? (g.context["glyph"].flatMap(AddOnGlyph.init), g.context["path"] ?? "", g.context["name"] ?? "") : nil }
}

/// One alert for each thing the rules found.
@MainActor final class AddOnDetector: MultiDetector {
    let id = "addons"
    private weak var watch: AddOnWatch?
    init(_ watch: AddOnWatch?) { self.watch = watch }
    func evaluateAll(signals: Signals) -> [Incident] { (watch?.findings(now: signals.timestamp) ?? []).map(Self.incident) }

    static func incident(_ f: AddOnFinding) -> Incident {
        var c: [String: String?] = ["evidence_ts": String(Int(f.at.timeIntervalSince1970))]
        if let b = f.bad {
            let p = b.places.first
            c["id"] = "bad:\(b.id)"; c["name"] = b.name; c["version"] = b.version; c["noun"] = AddOnText.noun(b.kind); c["place"] = AddOnText.place(b); c["glyph"] = AddOnGlyph(b.kind)?.rawValue; c["path"] = b.kind == .app ? p?.path : nil
            c["app"] = b.kind == .editor || b.kind == .tool || b.kind == .skill ? p?.name : nil
            c["short"] = b.kind == .package ? b.places.count == 1 && p?.isProject == true ? "in \(AddOnText.quoted(p!.name))" : AddOnText.place(b) : nil
            c["doubt"] = b.doubt?.rawValue; c["left"] = f.kind == .keys ? AddOnText.full(b.left.count, "key") : nil
        } else if let a = f.add {
            c["id"] = "add:\(a.id)"; c["name"] = a.name; c["ai"] = a.usedBy; c["glyph"] = AddOnGlyph(a.kind).rawValue; c["event"] = a.look.event; c["plugin"] = a.look.plugin
            c["from"] = f.change?.from; c["to"] = f.kind == .skill ? f.change?.hosts.first : f.kind == .start ? nil : f.change?.to; c["script"] = (f.change.map { $0.scripts + $0.edited } ?? []).first.map(Folder.name)
        }
        return Incident(category: .security, severity: f.kind == .bad ? .issue : .watch, detectorID: "addons.\(f.kind.rawValue)", templateKey: "addons.\(f.kind.rawValue)", context: c.compactMapValues { $0 }, signature: f.signature, startedAt: f.at, reopenWindow: 30 * 86400)
    }
}
