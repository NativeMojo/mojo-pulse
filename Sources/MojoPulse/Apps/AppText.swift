import Foundation

/// Where in App Check the window is.
struct AppWhere: Hashable, Sendable {
    enum Tab: String, CaseIterable, Sendable { case apps, updates, addOns, file }
    var tab = Tab.apps
    /// The app whose page is open.
    var app: String?
    /// The add-on whose page is open: "bad:…", "add:…", "set:…" or "brew".
    var addOn: String?
    /// The step-by-step parts of Add-ons: the tour, the guide for a bad one, the same as practice, and the help for one that changed.
    enum Spot: Hashable, Sendable { case tour(Int), fix(Int), practice(Int), decide, off }
    var spot: Spot?
    /// The tour has its own way back and on, so it does not count.
    var isInside: Bool { if case .practice = spot { return true }; return app != nil || addOn != nil }
    init(tab: Tab = .apps, app: String? = nil) { self.tab = tab; self.app = app }
    init(addOn: String?, _ spot: Spot? = nil) { tab = .addOns; self.addOn = addOn; self.spot = spot }
}

extension AppAbility {
    /// A sign, what it can do, and what that means.
    var icon: String {
        switch self {
        case .keyboard, .counts: "keyboard"; case .screen: "display"; case .camera: "video"; case .microphone: "mic"; case .serial: "number"; case .hardware: "cpu"
        case .browser: "globe"; case .contacts: "person.crop.circle"; case .location: "location"; case .photos: "photo"; case .calendar: "calendar"; case .control: "cursorarrow.rays"
        case .report: "list.bullet.rectangle"; case .guards: "shield"; case .testMac: "desktopcomputer"; case .proof: "checkmark.seal"; case .bluetooth: "bluetooth"
        }
    }
    /// After "It can".
    var can: String {
        switch self {
        case .keyboard: "watch your keyboard"; case .screen: "see your screen"; case .camera: "use your camera"; case .microphone: "use your microphone"
        case .counts: "count your key presses and clicks"; case .serial: "read your Mac\u{2019}s serial number"; case .hardware: "read your Mac\u{2019}s hardware number"; case .browser: "find what your browser keeps"
        case .contacts: "read your contacts"; case .location: "see where you are"; case .photos: "read your photos"; case .calendar: "read your calendar"; case .control: "control other apps"
        case .report: "read what is in your Mac"; case .guards: "see which protections are on"; case .testMac: "tell a test Mac from a real one"; case .proof: "ask Apple to prove your Mac is real"; case .bluetooth: "find Bluetooth devices"
        }
    }
    var title: String {
        switch self {
        case .keyboard: "Watch the keyboard"; case .camera: "Use the camera"; case .microphone: "Use the microphone"; case .counts: "Count key presses and clicks"; case .serial: "Read the serial number of this Mac"
        case .hardware: "Read the hardware number of this Mac"; case .report: "Read what is in this Mac"; case .proof: "Ask Apple to prove this Mac is real"
        default: AlertWords.upperFirst(can)
        }
    }
    /// macOS asks the user before an app may do this.
    var asks: Bool { switch self { case .keyboard, .screen, .camera, .microphone, .contacts, .location, .photos, .calendar, .control, .bluetooth: true; default: false } }
    var note: String {
        switch self {
        case .counts: "How many, not which ones."
        case .serial: "A maker can recognise your Mac with it, even after you reinstall."
        case .hardware: "It never changes, so a maker can recognise your Mac with it."
        case .browser: "Cookies and logins are there. It can also be for the app\u{2019}s own browser extension."
        case .report: "Its parts and settings, as in System Information."
        case .guards: "Like FileVault, and the protection of macOS itself."
        case .testMac: "Some apps behave differently while somebody tests them."
        case .proof: "Makers use it to keep out fake accounts."
        default: "macOS asks you first. You can say no."
        }
    }
    /// The five in the list of apps. Counting keys shows as the keyboard.
    static let shown: [AppAbility] = [.keyboard, .screen, .camera, .microphone, .serial]
    static func signs(_ all: [AppAbility]) -> [AppAbility] { shown.filter { all.contains($0) || $0 == .keyboard && all.contains(.counts) } }
}

/// Words that many places share.
enum AppText {
    static func company(_ m: AppMaker) -> (name: String, sub: String, icon: String) {
        switch m.kind {
        case .developer: m.isPerson ? (m.name, "A person", "person") : (m.name, "A company", "checkmark.seal")
        case .store: m.isApple ? ("Apple", "App Store", "checkmark.shield") : ("App Store", "Apple knows the maker", "checkmark.shield")
        case .apple: ("Apple", "It made this Mac too", "checkmark.shield")
        case .nobody: ("Nobody", "No signature", "nosign")
        case .unknown: ("Not known", "Pulse cannot read the signature", "questionmark.circle")
        }
    }
    /// The maker in a sentence.
    static func who(_ m: AppMaker) -> String { switch m.kind { case .developer: m.name; case .store, .apple: m.isApple ? "Apple" : "a maker from the App Store"; case .nobody: "nobody"; case .unknown: "someone Pulse cannot name" } }
    /// "Brightside Software", for a small card.
    static func short(_ m: AppMaker) -> String { who(m).replacing(/,? (Inc|LLC|Ltd|GmbH|PBC|Corp|Corporation|Limited)\.?$/, with: "") }
    static func size(_ b: UInt64) -> String { AIFacts.size(b) }
    static func scrambled(_ n: Int) -> String { n == 1 ? "a scrambled file" : "\(n) scrambled files" }
    /// "4.1", or "this version" when it has no number.
    static func number(_ v: AppVersion) -> String { v.version.nonEmpty ?? "this version" }

    /// "Today", "Yesterday", "Dec 22".
    static func day(_ d: Date, now: Date, calendar: Calendar = .current) -> String { switch AlertWords.days(since: d, now: now, calendar: calendar) { case 0: "Today"; case 1: "Yesterday"; default: AlertWords.day(d, now: now, calendar: calendar) } }
    /// "today at 9:12 AM", "on Dec 22".
    static func at(_ d: Date, now: Date, calendar: Calendar = .current) -> String { AlertWords.days(since: d, now: now, calendar: calendar) < 2 ? AlertWords.moment(d, now: now, calendar: calendar, at: true) : "on \(AlertWords.day(d, now: now, calendar: calendar))" }

    static func lookUp(_ words: String) -> URL? { var c = URLComponents(string: "https://duckduckgo.com/"); c?.queryItems = [URLQueryItem(name: "q", value: words)]; return c?.url }
    static let privacyURL = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension")
    static func privacyURL(_ a: AppAbility?) -> URL? {
        let pane: String? = switch a { case .keyboard: "Privacy_ListenEvent"; case .screen: "Privacy_ScreenCapture"; case .camera: "Privacy_Camera"; case .microphone: "Privacy_Microphone"; default: nil }
        return pane.flatMap { URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?\($0)") } ?? privacyURL
    }
}

// MARK: - Alerts

extension AppText {
    static func alert(_ g: AlertGroup, now: Date, calendar: Calendar) -> AlertText? {
        let c = g.context, when = AlertWords.moment(g.lead.startedAt, now: now, calendar: calendar, inSentence: false)
        func v(_ k: String) -> String? { AlertWords.value(c, k) }
        let name = v("name") ?? "An app", version = v("version") ?? "this version", new = v("maker") ?? "Someone else", old = v("before") ?? "another maker", person = c["person"] == "yes"
        let leave = "Take away what it may use, in System Settings under Privacy & Security.", trash = "Move it to the Trash if you cannot find out who this is."
        func t(_ row: String, _ sub: String, _ title: String? = nil, what: String, matters: String, step: String, _ why: String, then: [String], thenTitle: String) -> AlertText {
            AlertText(row: row, sub: sub, title: title ?? row, when: when, what: what, matters: matters, step: step, why: why, then: then, thenTitle: thenTitle)
        }
        switch g.key {
        case "apps.maker" where c["nobody"] == "yes":
            return t("\(name) has lost its maker", "Nobody signs it now, not \(v("short") ?? old)", what: "\(old) signed every version Pulse has seen. Nobody signed \(version), so Pulse cannot tell who made it.",
                     matters: "It can. An app loses its signature when somebody changes it.", step: "Get it again from its own website", "Do not type a password into this one until then.", then: [leave, "Move this one to the Trash."], thenTitle: "Until then")
        case "apps.maker":
            return t("\(name) has a new maker", person ? "A person signs it now, not \(v("short") ?? old)" : "\(new) signs it now, not \(v("short") ?? old)", what: "\(AlertWords.upperFirst(old)) signed the versions before. \(new) signed \(version)\(person ? ", and that is a person\u{2019}s name, not a company" : "").",
                     matters: "Usually not. Apps get sold, and makers change their name. But a copy can also take the place of an app.", step: "Do you know about this?", "If you do, say so. If not, look it up before you use it again.", then: [leave, trash], thenTitle: "If you cannot find out")
        case "apps.hidden":
            let can = v("can") ?? "do something new"
            return t("\(name) hides something new", "Its update brought a scrambled file, and \(v("does") ?? "can \(can)")", what: "\(name) \(version) has a scrambled file\(v("file").map { ", \u{201C}\($0)\u{201D}," } ?? "") and its code can now \(can). The version before had neither.",
                     matters: "Usually not. Banks, games and AI apps try to spot fake accounts this way. The maker should say so, and many do not.", step: "Look it up, or ask the maker", "Pulse writes down what it found, for you to send.", then: ["Do not use it for a few days. Pulse tells you if it changes again.", leave], thenTitle: "If you do not trust it")
        case "apps.person":
            let can = v("can") ?? "watch your keyboard"
            return t("\(name) is new here", "One person made it, and it can \(can)", "One person made \(name), and it can \(can)", what: "\(name) came to this Mac \(at(g.lead.startedAt, now: now, calendar: calendar)). \(v("maker") ?? "A person") signed it, not a company.",
                     matters: "Usually not. Many good Mac apps are made by one person. But this one can see a lot, so be sure you know where it came from.", step: "Did you mean to install it?", "macOS asks you before it may watch the keyboard or the screen. Say no until you are sure.", then: ["Look at where it came from. Copies often come from ads and search results.", "Move it to the Trash if you did not mean to install it."], thenTitle: "If you are not sure")
        default: return nil
        }
    }

    /// The same event, once it is over.
    static func past(_ key: String, _ c: [String: String]) -> (title: String, sub: String)? {
        let name = AlertWords.value(c, "name") ?? "An app", version = AlertWords.value(c, "version").map { "In version \($0)" }
        switch key {
        case "apps.maker": return c["nobody"] == "yes" ? ("\(name) lost its maker", version ?? "Nobody signed it") : ("\(name) got a new maker", AlertWords.value(c, "maker").map { "\($0) signs it now" } ?? version ?? "Somebody else signs it now")
        case "apps.hidden": return ("\(name) hid something new", version ?? "In an update")
        case "apps.person": return ("\(name) was new here", "Made by one person")
        default: return nil
        }
    }

    static func yes(_ key: String) -> String { switch key { case "apps.maker": "I know about this"; case "apps.hidden": "That is fine"; default: "I know this app" } }
    static func buttons(_ g: AlertGroup) -> [AlertButton] { [AlertButton(.app(g.context["id"] ?? ""), "See details", .main), AlertButton(.allow, yes(g.key))] }
    /// The card in the menu, with the app's own icon.
    static func card(_ g: AlertGroup) -> (path: String, name: String)? { g.key.hasPrefix("apps.") ? g.context["path"].map { ($0, g.context["name"] ?? "") } : nil }
}

/// One alert for each app the rules found something in.
@MainActor final class AppDetector: MultiDetector {
    let id = "apps"
    private weak var watch: AppWatch?
    init(_ watch: AppWatch?) { self.watch = watch }
    func evaluateAll(signals: Signals) -> [Incident] { (watch?.findings(now: signals.timestamp) ?? []).map(Self.incident) }

    static func incident(_ f: AppFinding) -> Incident {
        let v = f.version, best = f.change?.can.first ?? [.keyboard, .screen].first { v.own.contains($0) }
        let c: [String: String?] = [
            "id": f.id, "name": f.name, "path": f.path, "version": AppText.number(v), "evidence_ts": String(Int(f.at.timeIntervalSince1970)), "maker": v.maker.kind == .nobody ? nil : AppText.who(v.maker),
            "person": v.maker.isPerson ? "yes" : nil, "nobody": v.maker.kind == .nobody ? "yes" : nil, "before": f.kind == .maker ? f.change.map { AppText.who($0.from.maker) } : nil, "short": f.kind == .maker ? f.change.map { AppText.short($0.from.maker) } : nil,
            "can": f.kind == .maker ? nil : best?.can, "does": f.kind == .hidden && best == .serial ? "reads your serial number" : nil, "file": f.kind == .hidden ? f.change?.files.first?.name : nil,
        ]
        return Incident(category: .security, severity: .watch, detectorID: "apps.\(f.kind.rawValue)", templateKey: "apps.\(f.kind.rawValue)", context: c.compactMapValues { $0 }, signature: f.signature, startedAt: f.at, reopenWindow: 30 * 86400)
    }
}
