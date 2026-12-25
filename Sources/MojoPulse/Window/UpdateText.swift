import Foundation

enum UpdateAct: Equatable { case install, anyway, stop, notNow, skip, see, seen, disk, website, wrong }

/// The words for one state of an update, the same in the menu and on the
/// Alerts page. They come from the signed-off design (2026-12-24).
struct UpdateCardText: Equatable {
    struct Button: Equatable { let label: String, act: UpdateAct; var main = false }
    enum Bar: Equatable { case part(Double), moving }
    /// `ice` is for something under way, which is neither good nor bad.
    enum Look: Equatable { case tone(PKTone), ice }
    let icon: String, look: Look, title: String, text: String
    var bar: Bar?, buttons: [Button] = []
    /// There is more to read about it than fits here.
    var hasMore = false

    static func make(_ card: UpdateCard, found: PulseVersion?, have: String, now: Date = Date(), calendar: Calendar = .current) -> UpdateCardText {
        let new = found?.short ?? "the new version", mine = PulseVersion.short(have)
        let again = Button(label: "Try again", act: .install), web = Button(label: "Get it from our website", act: .website)
        switch card {
        case .ready:
            return .init(icon: "pulse", look: .tone(.ok), title: "Mojo Pulse \(new) is ready", text: "You have \(mine). It takes a few seconds.", buttons: [Button(label: "Update now", act: .install, main: true), Button(label: "Not now", act: .notNow)], hasMore: true)
        case .getting(let part, let all):
            return .init(icon: "arrow.down.to.line", look: .ice, title: "Getting Mojo Pulse \(new)", text: amount(part, all), bar: all > 0 ? .part(min(1, Double(part) / Double(all))) : .moving, buttons: [Button(label: "Stop", act: .stop)])
        case .installing: return .init(icon: "pulse", look: .tone(.ok), title: "Installing \(new)", text: "Pulse closes now and opens again by itself", bar: .moving)
        case .waiting: return .init(icon: "clock", look: .ice, title: "\(upper(new)) installs after the network test", text: "So the test is not cut short", buttons: [Button(label: "Update now anyway", act: .anyway)])
        case .done(let d):
            let see = Button(label: "See what is new", act: .see), ok = Button(label: "OK", act: .seen)
            return .init(icon: "checkmark", look: .tone(.ok), title: d.byItself ? "Pulse updated itself to \(d.now.short)" : "Mojo Pulse is now \(d.now.short)", text: d.byItself ? when(d.at, now: now, calendar: calendar) : "Everything is as you left it", buttons: [see, ok], hasMore: true)
        case .failed(.noInternet): return .init(icon: "wifi", look: .tone(.watch), title: "Could not get the update", text: "No internet. Pulse tries again when you are back.", buttons: [again])
        case .failed(.download): return .init(icon: "arrow.down.to.line", look: .tone(.watch), title: "Could not get the update", text: "The download did not finish.", buttons: [again])
        case .failed(.noRoom): return .init(icon: "internaldrive", look: .tone(.watch), title: "No room for \(new)", text: "It needs about 150 MB for a moment", buttons: [Button(label: "See what uses the disk", act: .disk)])
        case .failed(.notSigned): return .init(icon: "shield", look: .tone(.serious), title: "Pulse stopped this update", text: "It was not signed by Native Mojo, so it was deleted. You still have \(mine), and it is safe.", buttons: [web])
        case .failed(.notReplaced): return .init(icon: "exclamationmark.triangle", look: .tone(.watch), title: "Pulse could not replace itself", text: "You still have \(mine), and it works as before.", buttons: [again, web])
        }
    }

    private static func upper(_ s: String) -> String { AlertWords.upperFirst(s) }

    /// "8 of 21 MB".
    static func amount(_ part: UInt64, _ all: UInt64) -> String {
        func mb(_ v: UInt64) -> Int { Int((Double(v) / 1_000_000).rounded()) }
        return all > 0 ? "\(mb(part)) of \(max(1, mb(all))) MB" : "\(mb(part)) MB"
    }

    /// "Last night at 3:10 AM", "Today at 2:15 PM", "Dec 20 at 3:10 AM".
    static func when(_ d: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let hour = calendar.component(.hour, from: d), days = AlertWords.days(since: d, now: now, calendar: calendar)
        if (days == 0 && hour < 6) || (days == 1 && hour >= 21) { return "Last night at \(AlertWords.clock(d, calendar: calendar))" }
        return AlertWords.upperFirst(AlertWords.moment(d, now: now, calendar: calendar, at: true))
    }
}

/// The update's row in the list on the Alerts page.
struct UpdateRow: Equatable {
    let title: String, sub: String, icon: String, look: UpdateCardText.Look

    static func make(_ card: UpdateCard, found: PulseVersion?, now: Date = Date(), calendar: Calendar = .current) -> UpdateRow {
        func r(_ sub: String, _ icon: String = "pulse", _ look: UpdateCardText.Look = .tone(.ok)) -> UpdateRow { UpdateRow(title: found.map { "Mojo Pulse \($0.short)" } ?? "Mojo Pulse", sub: sub, icon: icon, look: look) }
        switch card {
        case .ready: return r("Ready to install")
        case .getting(let part, let all): return r("Getting it, \(UpdateCardText.amount(part, all))", "arrow.down.to.line", .ice)
        case .waiting: return r("After the network test", "clock", .ice)
        case .installing: return r("Installing")
        case .done(let d): return UpdateRow(title: "Updated to \(d.now.short)", sub: UpdateCardText.when(d.at, now: now, calendar: calendar), icon: "pulse", look: .tone(.ok))
        case .failed(let why):
            let t = UpdateCardText.make(card, found: found, have: "")
            let sub = switch why { case .noInternet: "No internet"; case .download: "The download did not finish"; case .noRoom: "No room for it"; case .notSigned: "Stopped, not signed by us"; case .notReplaced: "Could not be installed" }
            return r(sub, t.icon, t.look)
        }
    }
}

/// What the top of Settings says about versions, and its button.
struct UpdateHeader: Equatable {
    let text: String, button: String; var icon = "arrow.down.to.line", main = false, enabled = true, installs = false

    static func make(version: String?, found: PulseVersion?, phase: UpdatePhase, check: UpdateCheck) -> UpdateHeader {
        let name = SettingsText.version(version)
        if phase.isBusy, let found { return .init(text: "\(name). Version \(found.short) is on its way.", button: "Updating", icon: "clock", enabled: false) }
        if check == .checking { return .init(text: "Looking for a new version", button: "Checking", icon: "clock", enabled: false) }
        if case .failed(let offline) = check { return .init(text: "Could not check. " + (offline ? "There is no internet." : "Try again in a few minutes."), button: "Try again") }
        if let found { return .init(text: "\(name). Version \(found.short) is ready.", button: "Update to \(found.short)", main: true, installs: true) }
        if check == .newest, let version { return .init(text: "\(version) is the newest version.", button: "Check for updates") }
        return .init(text: name, button: "Check for updates")
    }
}

// MARK: - In the menu

/// Where the menu shows an update. A card when nothing presses, one quiet line
/// when something does.
enum HomeUpdate: Equatable { case card(UpdateCardText), line(icon: String, text: String, button: UpdateCardText.Button?) }

extension HomeReading {
    private var isUpdateWaiting: Bool { switch update { case nil, .done: false; default: true } }
    /// Alerts and the update together: what the head counts, and what the list
    /// holds. While something presses, only the alerts.
    var waiting: Int { groups.count + (isUpdateWaiting && state == .clear ? 1 : 0) }

    func homeUpdate(now: Date = Date(), calendar: Calendar = .current) -> HomeUpdate? {
        guard let update else { return nil }
        let t = UpdateCardText.make(update, found: found, have: version, now: now, calendar: calendar)
        if state == .clear { return .card(t) }
        // Trouble comes first: then an update is no news, unless it is already on its way.
        switch update {
        case .ready, .done: guard state == .review else { return nil }
        default: guard state != .checking else { return nil }
        }
        let first: UpdateCardText.Button? = switch update {
        case .ready: .init(label: "Update", act: .install)
        case .waiting: .init(label: "Update now", act: .anyway)
        default: t.buttons.first
        }
        let text = if case .getting(let part, let all) = update { "\(t.title), \(UpdateCardText.amount(part, all))" } else { t.title }
        return .line(icon: t.icon == "checkmark" ? "pulse" : t.icon, text: text, button: first)
    }
}
