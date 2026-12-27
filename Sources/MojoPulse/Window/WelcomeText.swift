import Foundation

/// The words of the welcome window, signed off on 2026-12-26.
enum WelcomeText {
    /// One row, before and after.
    struct Row: Equatable { let icon: String, title: String, sub: String }

    static func offer(_ t: WelcomeThing) -> Row {
        switch t {
        case .login: Row(icon: "power", title: "Open at login", sub: "So it is there when something goes wrong.")
        case .updates: Row(icon: "arrow.triangle.2.circlepath", title: "Let Pulse update itself", sub: "While you are away. It then tells you what changed.")
        case .notices: Row(icon: "bell", title: "Notifications", sub: "Serious problems and security events. macOS asks you too.")
        case .places: Row(icon: "globe", title: "Check where your apps connect", sub: "Places on the map, and a warning about harmful servers. Sends the public addresses, never which app.")
        case .macs: Row(icon: "macs", title: ShareText.name, sub: "Fewer false alarms. Shares a few counts once a week.")
        }
    }

    static func done(_ t: WelcomeThing, asking: Bool = false) -> Row {
        let icon = offer(t).icon
        return switch t {
        case .login: Row(icon: icon, title: "Opens at login", sub: asking ? "You can change this in Settings." : offer(t).sub)
        case .updates: Row(icon: icon, title: "Updates itself", sub: asking ? "While you are away." : offer(t).sub)
        case .notices: Row(icon: icon, title: "Tells you about problems", sub: "Serious ones and security events, nothing else.")
        case .places: Row(icon: icon, title: "Checks where your apps connect", sub: "Sends the public addresses, never which app.")
        case .macs: Row(icon: icon, title: "Learns from other Macs", sub: "Shares a few counts once a week.")
        }
    }

    /// Chosen, but something else has to happen first.
    static func held(_ t: WelcomeThing, _ s: WelcomeState) -> Row {
        let icon = offer(t).icon
        return switch t {
        case .login: Row(icon: icon, title: "macOS holds back Open at login", sub: "Switch on Mojo Pulse in Login Items.")
        case .notices: Row(icon: icon, title: "macOS is blocking notifications", sub: "Turn on Allow notifications for Mojo Pulse.")
        case .macs where s.macs == .unreachable: Row(icon: icon, title: "Could not reach MojoVerify", sub: "\(s.offline ? "No internet. " : "")Nothing was sent. Pulse tries again by itself.")
        case .macs: Row(icon: icon, title: ShareText.name, sub: ShareText.row(s.macs).text)
        case .updates, .places: offer(t)
        }
    }

    static func chip(_ t: WelcomeThing) -> String {
        switch t { case .login: "Open at login"; case .updates: "Updates itself"; case .notices: "Notifications"; case .places: "Where apps connect"; case .macs: "Other Macs" }
    }

    /// "where your apps connect, and other Macs. You find both in Settings."
    static func left(_ all: [WelcomeThing]) -> String? {
        let names = all.map { t in
            switch t { case .login: "opening at login"; case .updates: "updating itself"; case .notices: "notifications"; case .places: "where your apps connect"; case .macs: "other Macs" }
        }
        guard let last = names.last else { return nil }
        let list = names.count == 1 ? last : names.dropLast().joined(separator: ", ") + ", and " + last
        return "\(list). You find \(names.count == 1 ? "it" : names.count == 2 ? "both" : "them all") in Settings."
    }

    // MARK: The left side, and the head of each page

    struct Head: Equatable { let title: String, text: String }

    static func side(_ page: WelcomeModel.Page, isNew: Bool, held: [WelcomeThing]) -> Head {
        guard page == .result else {
            return isNew || page == .disk ? Head(title: "Welcome to Mojo Pulse", text: "It keeps an eye on your Mac and speaks up only when something needs you.")
                : Head(title: "Pulse can do more", text: "Some useful things are still off on this Mac. Turn on what you like.")
        }
        guard !held.isEmpty else { return Head(title: "You are all set", text: "You can close this and forget about it. Pulse waits in the menu bar.") }
        let few = held.count == 1 ? "One extra is" : "A few extras are"
        return Head(title: "Almost done", text: "Pulse is running and watching. \(few) waiting for \(held.contains { $0 != .macs } ? "macOS" : "MojoVerify").")
    }

    static func head(_ page: WelcomeModel.Page, isNew: Bool, isHeld: Bool) -> Head {
        switch page {
        case .disk: Head(title: "Put Pulse in Applications first", text: "It is running from the disk you downloaded.")
        case .choose: isNew ? Head(title: "Set it up once", text: "Nothing changes until you press Start Pulse.") : Head(title: "What is still off", text: "Nothing changes until you press Turn on.")
        case .explain(.macs): Head(title: ShareText.question, text: ShareText.about)
        case .explain: Head(title: "Check where your apps connect?", text: "Your Mac talks to servers all day, but it only knows their numbers. MojoVerify tells Pulse where each one is and who runs it, so the map makes sense and Pulse can warn you about a harmful one.")
        case .asking: Head(title: "macOS has one question", text: "It wants to hear from you that Pulse may send notifications.")
        case .result: Head(title: "Pulse is running", text: isHeld ? "You can finish these now or leave them. Settings shows them too." : "It will not ask again.")
        }
    }

    static func know(_ t: WelcomeThing) -> [String] {
        t == .macs ? ShareText.know + [ShareText.stopping] : ["MojoVerify sees your own internet address, as every website you visit does.", "Pulse keeps the answers on this Mac, so it seldom asks twice.",
                                                             "In Settings these are two switches: Look up addresses, and Watch where apps connect."]
    }

    static let stays = ["macOS cannot open it at login.", "It cannot update itself.", "It is gone when you eject the disk."]

    // MARK: What the first check found

    /// The same answer as the head of the menu, never more than was checked.
    static func check(_ r: HomeReading, isFirst: Bool, now: Date = Date()) -> HomeHead {
        let h = r.head(now: now)
        guard r.state != .offline else { return h }
        guard r.securityOn else { return HomeHead(tone: h.tone, title: h.title, text: "Security checks are off.") }
        guard !r.checking, let s = r.security, !s.parts.contains(where: { $0.state == .checking }) else {
            let text = "The \(isFirst ? "first " : "")check is still running."
            return r.state == .clear || r.state == .checking ? HomeHead(tone: .neutral, title: "Checking your Mac", text: text) : HomeHead(tone: h.tone, title: h.title, text: text)
        }
        let first = isFirst ? "The first check is done. " : ""
        guard h.tone == .ok else {
            return HomeHead(tone: h.tone, title: h.title, text: first + "Press Look around to see \(r.state == .serious ? "what to do" : h.title.hasPrefix("1 ") ? "it" : "them").")
        }
        let all = s.parts.count, open = s.parts.count { $0.state == .off || $0.state == .serious }, ok = all - open - s.unread
        let text = ok == all ? "All \(all) security checks passed." : "\(ok) of \(all) security checks passed\(s.unread > 0 ? ", \(s.unread) had no answer" : ". The rest can wait")."
        return HomeHead(tone: .ok, title: h.title, text: first + text)
    }

    // MARK: The card in the menu

    static let more = "Pulse can do more for you"
    static func more(_ n: Int) -> String { n == 1 ? "1 useful thing is still off." : "\(n) useful things are still off." }
}
