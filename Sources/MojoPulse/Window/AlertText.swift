import Foundation

// The words on the Alerts and History pages, and the rules that group alerts.
// Pure functions, so they can be tested without a screen.

/// One row in the Alerts list. Startup items are decided together, so they share
/// a row; everything else has its own.
struct AlertGroup: Identifiable, Equatable {
    let id: String
    var incidents: [Incident]
    var lead: Incident { incidents[0] }
    var key: String { lead.templateKey }
    var context: [String: String] { lead.context }
    var isSerious: Bool { incidents.contains { $0.severity == .issue } }

    static let startup = "group:startup"

    /// When it wants the user: right away, today, or whenever.
    enum Place: Int, CaseIterable, Comparable {
        case now, needs, time
        static func < (a: Place, b: Place) -> Bool { a.rawValue < b.rawValue }
        var title: String { switch self { case .now: "Do this now"; case .needs: "Needs you"; case .time: "When you have time" } }
    }

    var place: Place {
        if isSerious { return .now }
        if lead.severity == .info { return .time }
        switch key {
        case "security.unexpectedListener", "security.devServerExposed": return context["away"] == nil ? .time : .needs
        case "event.crash": return (Int(context["count"] ?? "1") ?? 1) > 1 ? .needs : .time
        case "event.panic": return context["times"] == nil ? .time : .needs
        case "security.persistenceNew", "system.updatesPending", "security.firewallOff", "security.guestOn", "security.exposedService", "battery.serviceNeeded", "battery.health",
             "network.lan.newDevice", "network.degrade.rough", "network.connNewCountry", "ai.newTool", "engine.neural", "network.guestsApart", "network.speedtest", "network.egress.change", "around.camera", "around.popups", "around.copy": return .time
        case "around.flag": return ["used", "door"].contains(context["what"]) ? .needs : .time
        default: return .needs
        }
    }

    /// Most pressing first, then the engine's order: oldest first. A battery
    /// running down can't wait behind older alerts, so it leads the rest.
    static func make(_ incidents: [Incident]) -> [AlertGroup] {
        var out: [AlertGroup] = []
        for i in incidents {
            let id = i.templateKey == "security.persistenceNew" ? startup : i.signature
            if let at = out.firstIndex(where: { $0.id == id }) { out[at].incidents.append(i) } else { out.append(AlertGroup(id: id, incidents: [i])) }
        }
        return Place.allCases.flatMap { p in
            let mine = out.filter { $0.place == p }
            return mine.filter { $0.key == "battery.charger" } + mine.filter { $0.key != "battery.charger" }
        }
    }

    /// How many want something from the user soon: the number in the side menu.
    static func pressing(_ groups: [AlertGroup]) -> Int { groups.filter { $0.place < .time }.count }

    static func summary(_ groups: [AlertGroup]) -> String {
        let serious = groups.filter { $0.place == .now }.count, rest = groups.filter { $0.place == .needs }.count
        switch (serious, rest) {
        case (0, 0): return groups.isEmpty ? "Nothing needs you" : "Nothing needs you now"
        case (0, _): return "\(rest) need\(rest == 1 ? "s" : "") you, none serious"
        case (_, 0): return "\(serious) serious"
        default: return "\(serious) serious, \(rest) more need\(rest == 1 ? "s" : "") you"
        }
    }

    var tone: PKTone { switch place { case .now: .serious; case .needs: .watch; case .time: .neutral } }

    var icon: String {
        switch key {
        case "security.unexpectedListener", "security.devServerExposed", "security.exposedService", "security.exposedServiceRisky": "powerplug"
        case "security.persistenceNew": "power"
        case "system.updatesPending": "arrow.down.to.line"
        case "security.impersonation": "exclamationmark.triangle"
        case "security.suspectProcess", "security.unsignedApp": "checkmark.square"
        default: AlertWords.icon(lead.category, key)
        }
    }
}

/// What Pulse found out about an alert's program while the alert is open.
struct AlertLive: Equatable, Sendable {
    var pid: Int?
    /// nil until looked at.
    var running: Bool?
    var openedAt: Date?
    var signer: Signer?
    var startedBy: String?
    /// The real app is installed, and its maker's signature is on it.
    var realOne: Bool?

    enum Signer: Equatable, Sendable { case nobody, unknown, known(String) }
}

/// What else is true of this Mac now, as far as an alert's advice depends on it.
struct AlertScene: Equatable {
    var network: String?
    var onWiFi = true
    /// Anyone nearby can join this Wi-Fi.
    var isOpenWiFi = false
    /// Apps that are open and can be quit like any other app.
    var open: Set<String> = []
    /// Since when a macOS update is waiting.
    var update: Date?
    var uptime: TimeInterval?
    /// Reports of restarts that are on this Mac.
    var reports = 0
    /// This was never on this Mac before today, as far as Pulse remembers.
    var isFirst = false
}

struct AlertFact: Equatable, Identifiable { let name: String, value: String; var full: String?; var id: String { name } }

struct AlertText: Equatable {
    struct Block: Equatable, Identifiable { let title: String, text: String; var id: String { title } }

    /// The list row, then the open alert.
    var row: String, sub: String, title: String, when: String, what: String
    var matters: String?
    /// The one thing to do first, and why.
    var step: String, why: String
    /// What to try after that.
    var then: [String] = []
    var thenTitle = "If that does not help"
    /// Said under its own headings.
    var more: [Block] = []
    /// Nothing is wrong, as far as Pulse can tell.
    var isFine = false

    static func make(_ g: AlertGroup, scene: AlertScene = AlertScene(), live: AlertLive? = nil, now: Date = Date(), calendar: Calendar = .current) -> AlertText {
        let c = g.context, lead = g.lead
        func v(_ k: String) -> String? { AlertWords.value(c, k) }
        func moment(_ d: Date) -> String { AlertWords.moment(d, now: now, calendar: calendar, inSentence: true) }
        let since = "Since " + moment(lead.startedAt), found = "Found " + AlertWords.ago(lead.startedAt, now: now, calendar: calendar)
        let lasted = "For " + AlertWords.span(now.timeIntervalSince(lead.startedAt))
        let net = v("net") ?? "this network", ssid = v("ssid") ?? "this network"
        func t(_ row: String, _ sub: String, _ title: String? = nil, what: String, matters: String? = nil, step: String, _ why: String, then: [String] = [], thenTitle: String = "If that does not help", more: [Block] = [], fine: Bool = false, when: String? = nil) -> AlertText {
            AlertText(row: row, sub: sub, title: title ?? row, when: when ?? since, what: what, matters: matters, step: step, why: why, then: then, thenTitle: thenTitle, more: more, isFine: fine)
        }
        /// "Usually 52 ms, now 140 ms"
        func change() -> String { v("from").flatMap { a in v("to").map { "Usually \(a) ms, now \($0) ms" } } ?? net }
        let testing = "It shows which part is slow: your Wi-Fi, your router or your provider.", router = "Restart the router. Unplug it, wait 10 seconds, and plug it in again."

        // Said only to someone who may count on it.
        let noShield = v("vpn") == VPNUse.web.rawValue ? " A VPN does not stop that." : ""

        switch g.key {
        // MARK: Programs others can reach
        case "security.unexpectedListener", "security.devServerExposed":
            let project = v("project"), name = project ?? v("process") ?? "A program", n = AlertWords.portCount(v("port")), here = scene.onWiFi ? "this Wi-Fi" : "this network"
            let ports = n < 2 ? "" : ", on \(n) ports"
            let what = project != nil || v("fix") != nil
                ? "A server\(project.map { " in your \($0) folder" } ?? "") answers other devices on \(here), not just this Mac\(ports). Many developer tools do this by default."
                : "\(name) accepts connections from other devices on \(here)\(ports)."
            let start = live?.openedAt.map { "Started " + AlertWords.midSentence(AlertWords.moment($0, now: now, calendar: calendar)) } ?? since
            let by = (v("runBy").map { AlertWords.startedBy($0).components(separatedBy: ", from ").last! } ?? live?.startedBy).flatMap { $0 == "Nothing you have open" ? nil : $0 }
            let when = start + (by.map { ", from \($0)" } ?? "")
            let local = AlertText.Block(title: "To keep it to this Mac", text: project != nil || v("fix") != nil ? "Start the server on 127.0.0.1 in place of 0.0.0.0." : "Look in its settings for sharing or network access, and turn that off.")
            if g.isSerious || v("away") != nil {
                return t(name, "Open on Wi-Fi that is not secure", "\(name) is open to this Wi-Fi", what: what, matters: "Yes, here. Anyone nearby can connect to it. At home it is usually fine.",
                         step: "Stop it while you are here", "This Wi-Fi is not secure, so anyone nearby can reach \(name)." + noShield, more: [local], when: when)
            }
            let mine = project != nil
            return t(name, "Open to your network", "\(name) is open to your network", what: what,
                     step: mine ? "Nothing to fix while you are at home" : "Allow it if you use it",
                     mine ? "This looks like your own project. Allow it once and Pulse stops asking, for every script in the project." : "Allow it once and Pulse stops asking. If you do not know it, stop it.",
                     more: [Block(title: "When it would matter", text: "On public Wi-Fi, anyone nearby could open it. If you join one while \(name) is running, Pulse tells you again, even if you allowed it."), local], fine: true, when: when)
        case "security.exposedService", "security.exposedServiceRisky":
            let name = v("services") ?? "A sharing service", risky = g.key.hasSuffix("Risky")
            return t(name, "Open to your network", "\(name) is open to your network",
                     what: "\(name) accepts connections from other devices" + (risky ? ". You are on Wi-Fi that is not secure." : " on your network."),
                     matters: risky ? "Yes. Anyone nearby can try to connect." + noShield : "It is handy at home. On a network you do not trust, it is a way in.",
                     step: risky ? "Turn it off while you are here" : "Turn it off if you do not use it", "You find it in System Settings, under General, Sharing.")

        // MARK: Startup items, updates
        case "security.persistenceNew":
            let n = g.incidents.count, one = n == 1, name = AlertWords.startupName(v("name"))
            let when = g.incidents.map(\.startedAt).max().map { (one ? "Found " : "Latest found ") + moment($0) }
            return t(one ? "1 new startup item" : "\(n) new startup items", one ? "It runs when you log in" : "They run when you log in",
                     what: one ? "\(name) was added to this Mac. It now runs by itself." : "These were added to this Mac. They now run by themselves.",
                     matters: "Usually not, if you just installed something. Unwanted software also starts this way, so check anything you do not know.",
                     step: one ? "Do you know \(name)?" : "Do you know these?", one ? "If it came with something you installed, allow it and Pulse stops asking." : "If they came with something you installed, allow them and Pulse stops asking.",
                     then: ["Turn off what you do not know in Login Items. It stops running at the next login.", "Not sure? Search the web for its name before you remove it."], thenTitle: "If you do not know \(one ? "it" : "one")", when: when)
        case "system.updatesPending":
            let n = v("count") ?? "Some"
            return t("\(n) software update\(n == "1" ? "" : "s")", "Ready to install from Apple",
                     what: "\(n) update\(n == "1" ? " is" : "s are") ready to install from Apple.",
                     matters: "It helps. Updates usually fix known security holes, so install them soon.",
                     step: n == "1" ? "Install the update" : "Install the updates", "Save your work first. The Mac may restart.", when: "Found " + moment(lead.startedAt))

        // MARK: Apps that quit, Macs that restart
        case "event.crash":
            let app = v("app") ?? "An app", n = Int(v("count") ?? "1") ?? 1
            let last = lead.evidenceAt ?? lead.startedAt, at = AlertWords.moment(last, now: now, calendar: calendar, at: true)
            let what = "\(app) quit by itself\(n > 1 ? " \(n) times" : "") in the last 24 hours." + (v("reason").map { " \(n > 1 ? "Latest cause" : "Cause"): \(AlertWords.lowerFirst(AlertWords.crashReason($0)))." } ?? "")
            if n > 1 {
                return t("\(app) keeps quitting", "\(n) times since yesterday", what: what, matters: "It can. You may lose work in \(app) that is not saved.",
                         step: "Update \(app)", "Repeated failures usually mean a bad update, a damaged settings file or a failing extension.",
                         then: ["Delete \(app) and install it again.", "Still happening? Send the report to its maker. It says what failed."], when: "\(n) times, last \(at)")
            }
            return t("\(app) quit", AlertWords.moment(last, now: now, calendar: calendar), "\(app) quit unexpectedly", what: what, matters: "Usually not. Once is normally harmless.",
                     step: "Open \(app) again", "If it quits again, Pulse tells you what to try.", fine: true, when: "Once, \(at)")
        case "event.panic":
            let last = AlertWords.moment(lead.evidenceAt ?? lead.startedAt, now: now, calendar: calendar), n = v("times").flatMap(Int.init) ?? 1, days = v("days").flatMap(Int.init) ?? 1
            let span = days == 1 ? "in 1 day" : "in \(days) days", fix = "Updates often fix this kind of crash."
            let waiting = scene.update.map { AlertWords.days(since: $0, now: now, calendar: calendar) }
            let step = scene.update == nil ? "Check for a macOS update" : "Install the macOS update"
            let why = (waiting.map { $0 == 0 ? "One arrived today. " : "An update has been waiting for \($0) day\($0 == 1 ? "" : "s"). " } ?? "") + fix
            guard n > 1 else {
                return t("Restarted by itself", last, "This Mac restarted by itself", what: "macOS stopped working and had to restart.", matters: "Once is usually nothing. If it happens again, something is wrong, and you can lose work that is not saved.",
                         step: step, why, then: ["Remember what you were doing, and what was plugged in. If it happens again, that helps to find the cause."], thenTitle: "Also", when: last)
            }
            let times = AlertWords.number(n)
            return t("Restarted by itself", "\(n) times \(span)", "This Mac restarted by itself \(n) times \(span)", what: "macOS stopped working and had to restart.",
                     matters: "Yes. Once is usually nothing. \(AlertWords.upperFirst(times)) times \(span) means something is wrong, and you can lose work that is not saved.",
                     step: step, why,
                     then: ["Unplug docks, hubs and displays for a day. If the restarts stop, plug them back in one at a time.", "Still happening? Show the crash reports to Apple Support." + (scene.reports >= n ? " All \(n) are on this Mac." : "")],
                     when: "Last time \(AlertWords.midSentence(last))")
        case "event.diskFailing":
            let disk = v("disk") ?? "The internal disk"
            return t("Disk may be failing", disk, what: "\(disk) reports that it is failing. This comes from the drive's own health check.", matters: "Yes. You could lose your files.",
                     step: "Back up your files now", "Use Time Machine, or copy them to another disk.", then: ["Have the drive checked or replaced.", "Do not install updates or big apps until then."], thenTitle: "Then")

        // MARK: Suspicious programs
        case "security.impersonation":
            let brand = v("brand") ?? "another app", gone = live?.running == false
            return t(gone ? "A fake app was running" : "A fake app is running", "Calls itself \(brand)", what: "An app using the name \(brand) \(gone ? "was" : "is") running. The real one is signed by \(AlertWords.maker(of: brand)).",
                     matters: AlertWords.isBrowser(brand) ? "Yes. Fake browsers are made to steal passwords and card numbers." : "Yes. Apps that borrow a well-known name are often malware.",
                     step: gone ? "Move it to the Trash" : "Quit it, then move it to the Trash", "Do not type a password into it. If you already did, change that password on another device.",
                     then: ["Check this Mac with a virus scanner you trust.", "Empty the Trash when the check is done."], thenTitle: "Then",
                     when: live?.openedAt.map { "Opened " + AlertWords.midSentence(AlertWords.moment($0, now: now, calendar: calendar)) } ?? found)
        case "security.suspectProcess", "security.unsignedApp":
            let name = v("name") ?? "A program"
            let signs = g.key == "security.unsignedApp" ? ["has no signature"] : AlertWords.reasons(v("reasons"))
            let first = signs.first { $0.hasPrefix("is running from") } ?? signs.first
            let sub = first.map { s in s.hasPrefix("is ") ? AlertWords.upperFirst(String(s.dropFirst(3))) : s.hasPrefix("has ") ? AlertWords.upperFirst(String(s.dropFirst(4))) : AlertWords.upperFirst(s) }
            let what = signs.isEmpty ? "\(name) shows several signs that rarely go together in normal software." : "\(name) \(AlertWords.list(signs, limit: 5))."
            if g.isSerious {
                return t(name, sub ?? "Has a disguised name", "\(name) has a disguised name", what: what, matters: "It can. Normal software does not hide its name.",
                         step: "Quit it, then look where it is", "If you do not know what it is, move it to the Trash.", then: ["Check this Mac with a virus scanner you trust."], thenTitle: "Then", when: found)
            }
            return t(name, sub ?? "Looks unusual", "\(name) looks unusual", what: what, matters: "Not always. One sign proves nothing, but unwanted software often shows several. Your own tools can look like this too.",
                     step: "Do you know \(name)?", "If you or a tool you use started it, ignore it. If not, quit it.", when: found)
        case "security.connFlagged":
            let name = v("name") ?? "An app"
            return t(name, "Connected to a flagged server", "\(name) is connected to a flagged server",
                     what: "\(name) keeps a connection open to \(v("ip") ?? "an address")\(v("place").map { " in \($0)" } ?? ""). That address has a bad record.",
                     matters: "It can. Normal services sometimes share servers with bad ones, but a lasting connection is worth a look.", step: "Do you know \(name)?", "If not, quit it. That ends the connection.")
        case "network.connNewCountry":
            let name = v("name") ?? "An app", place = v("place") ?? "a new country"
            return t(name, "First connection to \(place)", "\(name) connected to a new country", what: "\(name) is connected to \(place). It has not connected there before on this Mac.",
                     matters: "Usually not. It is often an update server or a change of region.", step: "Nothing to do if you know \(name)", "Apps often move to a server in another country.", fine: true)
        case "security.xprotectDetection":
            return t("macOS found malware", v("plugin").map { "Found by \($0)" } ?? "Found by Apple's scanner",
                     what: "Apple's built-in scanner\(v("plugin").map { " (\($0))" } ?? "") reported \"\(v("status") ?? "a threat")\"\(v("when").map { " on \($0)" } ?? ""). This is a record macOS does not normally show you.",
                     matters: "macOS usually removes what it finds by itself.", step: "Delete downloads and apps you do not know", "Start with what you installed last.", then: ["Install the macOS updates, so the scanner knows the newest threats.", "Details are in Console if you want them."], thenTitle: "Then")

        // MARK: Protection
        case "security.firewallOff":
            return t("Firewall is off", "Other devices can reach open ports", what: "Other devices can reach open ports on this Mac.",
                     matters: "Many Macs have it off, because macOS ships that way. On shared or public networks it is safer on.", step: "Turn on the firewall", "It is one switch in System Settings.")
        case "security.filevaultOff":
            return t("Disk encryption is off", "Files can be read without your password", what: "FileVault is off. Anyone who has this Mac's drive can read your files.",
                     matters: "It does if this Mac is lost or stolen. A login password alone does not protect the files.", step: "Turn on FileVault", "It runs in the background. Keep the recovery key somewhere safe.")
        case "security.sipOff":
            return t("System protection is off", "System files can be changed", what: "System Integrity Protection is off. You can change core system files, and so can malware.",
                     matters: "Yes, unless you turned it off on purpose. It is on by default and rarely needs to be off.", step: "Turn it on in Recovery", "Start this Mac in Recovery, open Terminal there and run csrutil enable.")
        case "security.gatekeeperOff":
            return t("App checks are off", "Any app can open without a warning", what: "Gatekeeper is off. Apps that Apple has not checked can open without a warning.",
                     matters: "Yes. It is one of the main defenses against malware.", step: "Turn on app checks", "Do it in Privacy & Security, or run sudo spctl --master-enable in Terminal.")
        case "security.autoLoginOn":
            return t("Automatic login is on", "No password at startup", what: "This Mac logs in at startup without a password.",
                     matters: "It can. Anyone who restarts this Mac gets into your account.", step: "Turn off automatic login", "It is in Users & Groups. You then type your password after a restart.")
        case "security.guestOn":
            return t("Guest account is on", "Anyone can log in as a guest", what: "Anyone can log in to this Mac as a guest, without a password.",
                     matters: "It is one more way into this Mac. It is off by default.", step: "Turn off the guest account", "It is in Users & Groups. Leave it on only if you need it.")

        // MARK: Networks
        case "security.riskyNetwork.arp", "security.riskyNetwork.dns", "security.riskyNetwork.tls":
            let vpn = v("vpn") == "on", step = vpn ? "Leave this network when you can" : "Leave this network, or turn on a VPN"
            let why = vpn ? "Your VPN protects your traffic for now, but do not trust anything on this network." : "Do not type a password until you do. Your phone's hotspot is safer.", then = ["Did you type a password here? Change it later, on another network."]
            func r(_ row: String, _ title: String, _ what: String, _ matters: String) -> AlertText { t(row, "On \(ssid)", title, what: what, matters: matters, step: step, why, then: then, thenTitle: "Then") }
            switch g.key {
            case "security.riskyNetwork.arp": return r("Router is being copied", "Another device is posing as your router", "On \(ssid), another device answers as the router. Your traffic may be going through it.", "Yes. This is a common way to spy on a network.")
            case "security.riskyNetwork.dns": return r("Site lookups are redirected", "Site lookups are redirected", "On \(ssid), site names return wrong addresses. A site you type could open a fake one.", "Yes. A fake site can look real and take your password.")
            default: return r("Secure sites may be read", "Secure connections may be read", "On \(ssid), secure sites show certificates macOS does not trust. Someone may be reading traffic that should be private.", "Yes. Passwords and messages could be seen.")
            }
        case "network.guestsApart":
            return t("Guests are kept apart", "On \(ssid)", "\(AlertWords.upperFirst(ssid)) hides guests from each other", what: "One device answers for every address on this Wi-Fi. That can look like a fake router. Pulse checked: the real router is answering.",
                     step: "Nothing to do", "Hotels and offices do this to protect their guests.", fine: true)
        case "security.insecureWifi":
            let kind = v("security").map(AlertWords.lowerFirst)
            let here = "You are on \(ssid)\(kind.map { " (\($0))" } ?? "")"
            if v("vpn") == VPNUse.some.rawValue {
                return t("Wi-Fi is not secure", kind.map { "\(ssid), \($0)" } ?? ssid, what: "\(here). Your VPN is on, but it carries only some traffic. Web pages go straight out over this Wi-Fi.",
                         matters: "It can. Others on this Wi-Fi may be able to see traffic that is not encrypted.", step: "Send your web pages through a VPN too", "Many VPN apps have a setting for that. If yours does not, keep banking and passwords for a network you trust.")
            }
            return t("Wi-Fi is not secure", kind.map { "\(ssid), \($0)" } ?? ssid, what: "\(here) and no VPN is on.",
                     matters: "It can. Others on this Wi-Fi may be able to see traffic that is not encrypted.", step: "Turn on a VPN", "Or keep banking and passwords for a network you trust.")
        case "network.lan.gatewayMAC":
            if g.isSerious {
                return t("Router was taken over", "On \(ssid)", "Another device took over from your router", what: "A device that was already on \(ssid) now also answers as the router (\(v("gatewayIP") ?? "address unknown")). Your traffic may be going through it.",
                         matters: "Yes. This is a common way to spy on a network.", step: "Leave this network, or turn on a VPN", "Do not type a password until you do. Your phone's hotspot is safer.")
            }
            return t("Your router changed", "On \(ssid)", "Your router is a different one now", what: "The router on \(ssid) (\(v("gatewayIP") ?? "address unknown")) now answers from different hardware.",
                     matters: "Not if you replaced it. If nobody did, another device could be posing as your router.", step: "Did you replace your router?", "If you did, dismiss this. If not, turn on a VPN and check the router.")
        case "network.lan.newDevice":
            let who = v("who") ?? "Unknown device"
            return t("New device joined", who, "New device on \(ssid)", what: "\(who) joined \(ssid)\(v("ip").map { " at \($0)" } ?? "").", matters: "Usually not. Most new devices are a guest's phone, a new gadget or one of yours coming back.",
                     step: "Do you know this device?", "Allow it and Pulse stops asking.", then: ["Look for it in the list of devices of your router.", "Change the Wi-Fi password. That puts everything off the network until it has the new one."], thenTitle: "If you do not know it", fine: true, when: "First seen " + moment(lead.startedAt))
        case "network.offline":
            return t("No internet", lasted, what: "This Mac cannot reach the internet. macOS reports no working Wi-Fi or Ethernet connection." + AlertWords.before(v("parts"), now: g.key),
                     matters: "Nothing online works until it is back. Pulse is still watching this Mac.", step: "Turn Wi-Fi off and on", "Or plug in an Ethernet cable.", then: [router, "Still nothing? Ask your provider if there is an outage."], when: lasted)
        case "network.degraded":
            return t("Internet is not getting through", lasted, what: "This Mac is connected, but its checks to the internet are failing.", matters: "It can. The usual causes are weak Wi-Fi, a sign-in page or a problem at your provider.",
                     step: "Open a site you know", "If a sign-in page comes up, sign in there first.", then: ["Turn Wi-Fi off and on.", router], when: lasted)
        case "network.degrade.latency":
            return t("Internet is slow to respond", change(), what: "Replies from the internet on \(net) have been slower than usual for \(v("mins") ?? "several") minutes. \(change()).", matters: "Pages and calls may lag. The usual cause is a busy Wi-Fi, router or provider.",
                     step: "Test your network", testing, then: ["Pause big downloads and uploads.", router], when: lasted)
        case "network.degrade.loss":
            return t("Some data is getting lost", v("pct").map { "\($0)% lost on \(net)" } ?? net, what: "\(v("pct").map { "\($0)%" } ?? "Some") of checks to the internet are getting lost on \(net). This has lasted \(v("mins") ?? "several") minutes.",
                     matters: "Calls can break up and pages can stall. It is usually Wi-Fi interference or a problem past your router.", step: "Test your network", "It shows where the data is lost: at your Wi-Fi, your router or your provider.", then: ["Move closer to the router, or use a cable.", router], when: lasted)
        case "network.degrade.bloat":
            return t("Internet lags when busy", v("delta").map { "\($0) ms slower when busy" } ?? net, what: "When this Mac sends or receives a lot, replies on \(net) slow down\(v("delta").map { " by about \($0) ms" } ?? "").",
                     matters: "Calls can stutter while something uploads or downloads.", step: "Pause big downloads and uploads", "The lag ends when they do.", then: ["Turn on a router setting called SQM or QoS. It usually fixes this for good."], when: lasted)
        case "network.degrade.gateway":
            return t("Your router is slow to respond", change(), what: "Your router on \(net) is slower to answer than usual. \(change()).", matters: "It can slow everything online. The cause is inside your home, such as Wi-Fi interference or a busy router.",
                     step: "Move closer to the router", "Or use a cable. If it gets faster, the Wi-Fi is the problem.", then: [router, "Try another Wi-Fi band, such as 5 GHz."], when: lasted)
        case "network.degrade.rough":
            let loss = v("loss").flatMap(Double.init).flatMap { $0 >= 1 ? " and \(v("loss")!)% of data is lost" : nil } ?? ""
            return t("This network is slow", v("rtt").map { "\($0) ms on \(net)" } ?? net, what: "Replies on \(net) have taken about \(v("rtt") ?? "?") ms since you joined\(loss). Nothing is getting worse.",
                     matters: "Video calls may lag and pages may start slowly. Downloads can still be fast.", step: "Test your network", testing)
        case "network.degrade.dns":
            return t("Site lookups are slow", change(), what: "The server that turns site names into addresses is slower than usual. \(change()).", matters: "Every new site waits for it, so browsing feels slow.",
                     step: "Test your network", "It times the lookups and compares them.", then: ["Use another lookup server, such as 1.1.1.1 or 9.9.9.9. You set it in Wi-Fi settings, under DNS."], when: lasted)

        // MARK: This Mac
        case "memory.warn", "memory.critical", "swap.heavy", "swap.severe", "cpu.sustained.watch", "cpu.sustained.issue", "thermal.serious", "thermal.critical":
            return load(g, scene, lasted: lasted, now: now, t: { row, sub, title, what, matters, step, why, then in t(row, sub, title, what: what, matters: matters, step: step, why, then: then, when: lasted) })
        case "cpu.runaway":
            let name = v("name") ?? "A program", pct = v("pct").map { "\($0)%" } ?? "a lot of", by = v("launchedBy"), alone = v("launch") == "standalone"
            let usual = v("usual").flatMap(TimeInterval.init).map { max(60, $0) }, went = AlertWords.span(v("busy").flatMap(TimeInterval.init) ?? now.timeIntervalSince(lead.startedAt))
            return t(name, usual == nil ? v("pct").map { "Using \($0)% CPU" } ?? "Using a lot of CPU" : "Busy far longer than usual", usual == nil ? "\(name) is using a lot of CPU" : "\(name) is busy far longer than usual",
                     what: "\(name) has used \(pct) CPU for \(went)." + (usual.map { " It usually stops within \(AlertWords.span($0, up: true))." } ?? "") + (by.map { " It was started by \($0)." } ?? (alone ? " It is not part of any app you have open." : "")),
                     matters: by.map { "Not if \($0) is working for you, such as on a build or an export. It then stops when the job ends." }
                        ?? (alone ? "It can. It may be a background service, or the app that started it has quit. A stuck program drains the battery and heats the Mac." : "It can. A stuck program drains the battery and heats the Mac, even when the Mac still feels fast."),
                     step: "Quit \(name) if it looks stuck", "If it is working for you, let it finish.", when: "For \(went)")
        case "engine.neural":
            return t("Neural Engine is busy", v("mins").map { "For \($0) minutes" } ?? "In the background", "The Neural Engine is busy in the background",
                     what: "It has been working for \(v("mins") ?? "several") minutes\(v("watts").map { " (\($0))" } ?? "") while the CPU is quiet.",
                     matters: "Usually not. Photos, Spotlight and Apple Intelligence do this. It can make an idle Mac feel warm.", step: "Nothing to do", "It stops when the work is done.", then: ["Look in Processes for photoanalysisd or mediaanalysisd."], thenTitle: "If it never stops", fine: true)
        case "battery.low", "battery.critical":
            let low = g.key == "battery.low", pct = v("pct").map { "\($0)%" } ?? (low ? "Under 20%" : "Under 10%"), left = v("timeRemaining").map { ", about \($0) left" } ?? ""
            return t(low ? "Battery is low" : "Battery is almost empty", pct + left, what: "The battery is at \(AlertWords.lowerFirst(pct))\(left).", matters: low ? nil : "Yes. The Mac will go to sleep soon.",
                     step: low ? "Plug in soon" : "Plug in now", low ? "Within the next 10 to 15 minutes is fine." : "Save your work first.", when: pct + left)
        case "battery.charger", "battery.chargerCritical":
            let bad = g.key == "battery.chargerCritical", pct = v("pct").map { "\($0)%" }, minutes = v("left").flatMap(Int.init)
            let left = minutes.map { ", about \(AlertWords.length(Double($0) * 60)) left" } ?? "", more = "This Mac is using more power than its charger can give, so the battery"
            let start = moment(lead.startedAt), from = v("from"), size = v("advice").map { "\($0) W" }
            if bad {
                let sub = (pct ?? "Under 10%") + left
                return t("Battery is almost empty", sub, what: more + " is still running down." + (from.map { "It was at \($0)% \(calendar.isDate(lead.startedAt, inSameDayAs: now) ? "at " + start : AlertWords.moment(lead.startedAt, now: now, calendar: calendar, at: true))." }.map { " " + $0 } ?? ""),
                         matters: "Yes. The Mac will go to sleep \(minutes.map { "in about " + ($0 < 60 ? "\($0) minute\($0 == 1 ? "" : "s")" : AlertWords.length(Double($0) * 60)) } ?? "soon"), even though it is plugged in.",
                         step: "Save your work, then quit your busiest apps", "That slows the drain at once.", then: [size.map { "Use a charger of \($0) or more. That would stop this." } ?? "Use a bigger charger, or plug this one straight into the Mac."], thenTitle: "Then", when: sub + ", and plugged in")
            }
            let falling = pct.map { "\($0) and falling" } ?? "The battery is falling"
            return t("Your charger can't keep up", falling, what: more + " makes up the rest." + (from.flatMap { a in pct.map { " It has gone from \(a)% to \($0) since \(start)." } } ?? ""),
                     matters: "Yes, if you keep working like this. The battery will \(minutes.map { "be empty in about \(AlertWords.length(Double($0) * 60))" } ?? "run out"), even though the Mac is plugged in.",
                     step: size.map { "Use a charger of \($0) or more" } ?? "Plug the charger straight into the Mac",
                     size == nil ? "A hub or a thin cable can hold the power back." : "If yours is already that big, try another cable, or plug it straight into the Mac and not through a hub.",
                     then: ["Pause your busiest apps."], thenTitle: "Until then", when: falling + left)
        case "battery.serviceNeeded", "battery.health":
            let health = v("health")
            return t("Battery is wearing out", health.map { "\($0)% of its original capacity" } ?? v("condition") ?? "Check its health",
                     what: health.map { "The battery holds about \($0)% of what it did when new\(v("cycles").map { ", after \($0) charge cycles" } ?? "")." } ?? "macOS reports the battery condition as \(v("condition") ?? "worn").",
                     matters: "It is not urgent. The Mac runs for less time, and may turn off suddenly under load.", step: "Plan a visit to Apple", "They can test the battery and replace it.")
        case "disk.low", "disk.critical":
            let full = g.key.hasSuffix("critical"), free = v("freeGB").map { "\($0) GB free" }
            return t(full ? "Disk is almost full" : "Disk is getting full", free ?? since, what: "This disk has \(free ?? "little space left")\(v("freePct").map { ", \($0)% of the total" } ?? "").",
                     matters: full ? "Yes. Apps can fail and updates may not install." : "It can. macOS needs free space for updates and memory.",
                     step: "Empty the Trash", "Files in it still take up space.", then: ["Clear your Downloads folder.", "Look for big files you no longer need."])

        // MARK: AI
        case "ai.newPlace":
            let ai = v("name") ?? "An AI", program = v("program") ?? ai, place = v("place") ?? "a new address"
            return t("\(program) is sending a lot", "To a new address, \(place)", program == ai ? "\(ai) is sending a lot to a new address" : "\(ai) started a program that is sending a lot to a new address",
                     what: "\(program) sent over \(v("sent") ?? "50 MB") to \(place) within 10 minutes.", matters: "It might. No AI on this Mac has used that address before.",
                     step: "Did you ask for this?", "If you are uploading something, allow it. If not, see what started it and quit \(program).")
        case "ai.newTool":
            let ai = v("name") ?? "An AI", tool = v("tool") ?? "a tool", screen = v("screen") == "yes"
            return t("\(ai) added a tool", tool, "\(ai) added a tool, \(tool)", what: screen ? "\(ai) can now see and control the screen with it." : "\(ai) can use it from now on.",
                     matters: "Not if you added it. A tool can read or change whatever it is connected to.", step: "Did you add \(tool)?", "If you did, allow it. If not, remove it in the settings of \(ai).")

        case let k where k.hasPrefix("around.") || k.hasPrefix("apps.") || k.hasPrefix("addons."):
            if let a = AroundText.alert(g, now: now, calendar: calendar) ?? AppText.alert(g, now: now, calendar: calendar) ?? AddOnText.alert(g, now: now, calendar: calendar) { return a }
            fallthrough
        default:
            let copy = IncidentTemplates.render(lead)
            return t(AlertWords.plain(copy.title), IncidentTemplates.summary(templateKey: g.key, context: c).map(AlertWords.plain) ?? since, what: AlertWords.plain(copy.what), matters: copy.why.map(AlertWords.plain),
                     step: "Nothing to do now", copy.action.map(AlertWords.plain) ?? "This is only good to know.", fine: true)
        }
    }

    // MARK: A Mac that is overloaded

    /// Memory, processor and heat, told as one story about the part that explains
    /// the rest.
    private static func load(_ g: AlertGroup, _ scene: AlertScene, lasted: String, now: Date,
                             t: (_ row: String, _ sub: String, _ title: String, _ what: String, _ matters: String?, _ step: String, _ why: String, _ then: [String]) -> AlertText) -> AlertText {
        let c = g.context, family = String(g.key.prefix { $0 != "." })
        func v(_ k: String) -> String? { AlertWords.value(c, k) }
        let app = AlertWords.busiest(c), size = AlertWords.size(c), canQuit = app.map(scene.open.contains) ?? false
        var also = Set((v("parts") ?? "").split(separator: ",").map(String.init))
        also.subtract(family == "memory" || family == "swap" ? ["memory", "swap"] : [family])
        let rest = [also.contains("memory") || also.contains("swap") ? "the full memory" : nil, also.contains("cpu") ? "the busy processor" : nil, also.contains("thermal") ? "the heat" : nil].compactMap { $0 }
        let once = rest.isEmpty ? "" : " \(AlertWords.upperFirst(AlertWords.list(rest))) \(rest.count == 1 ? "comes" : "come") from the same cause, so Pulse tells you once, not \(rest.count == 1 ? "twice" : "three times")."
        let restart = "Restart the Mac." + (scene.uptime.map { $0 >= 2 * 86400 ? " It has been on for \(Int($0 / 86400)) days." : "" } ?? "")

        if family == "memory" || family == "swap" {
            let full = g.key == "memory.critical" || g.key == "swap.severe"
            let step = app.map { canQuit ? "Quit \($0) if you are not using it" : "See what \($0) is doing" } ?? "Quit apps you are not using"
            let why = app.map { a in size.map { "It holds \($0), more than any other app." } ?? "It uses the most memory." } ?? "Browser tabs often use the most."
            return t(full ? "Memory is full" : "Memory is running low", app.map { "\($0) uses the most" } ?? v("used").flatMap { u in v("total").map { "\(u) of \($0) GB in use" } } ?? lasted,
                     full ? "Memory is full, so this Mac is slow" : "Memory is running low",
                     (full ? "Memory ran out, so macOS is using the disk in its place, which is much slower." : "This Mac has little free memory left. macOS makes room by moving some of it to the disk, which is slower.") + once,
                     nil, step, why + (canQuit ? " Save your work first." : ""), [AlertWords.memoryTip(app, open: canQuit, holds: size.flatMap { $0.hasSuffix(" GB") ? Double($0.dropLast(3)) : nil } ?? 0), restart])
        }
        if family == "cpu" {
            let full = g.key.hasSuffix("issue"), pct = v("pct").map { "\($0)%" }
            return t(full ? "CPU is at its limit" : "CPU is busy", app.map { "Mostly \($0)" } ?? pct ?? lasted, full ? "The CPU is at its limit" : "The CPU is busy",
                     "All cores together have been at \(pct ?? "a high level")." + (app.map { " \($0) uses the most." } ?? "") + once,
                     "Not if you are running something heavy, such as a build or an export. Otherwise something may be stuck.",
                     app.map { canQuit ? "Quit \($0) if it looks stuck" : "See what \($0) is doing" } ?? "See what keeps it busy", "If it is working for you, let it finish.", [restart])
        }
        let critical = g.key.hasSuffix("critical"), source = AlertWords.heat(c)
        return t(critical ? "Mac is overheating" : "Mac is running hot", app.map { "\($0) works the hardest" } ?? "Slowing down to cool off", critical ? "Your Mac is overheating" : "Your Mac is running hot",
                 (critical ? "The heat is critical. macOS is slowing this Mac a lot to protect it." : "This Mac is hot. It is slowing down to cool off.") + (source.map { " \($0)." } ?? "") + once,
                 critical ? "Yes. It stays slow until it cools." : "It can. The Mac is slower until it cools.",
                 app.map { canQuit ? (critical ? "Quit \($0) now" : "Quit \($0) if you are not using it") : "See what \($0) is doing" } ?? (critical ? "Quit heavy apps now" : "Close heavy apps"),
                 critical ? "Save your work first. The Mac cools down within a few minutes." : "Or give it a few minutes to finish and cool down.",
                 ["Lift the Mac so that air can flow under it, and keep it out of the sun.", "Unplug accessories that feel hot."])
    }

    // MARK: Facts

    static func facts(_ g: AlertGroup, live: AlertLive?, now: Date = Date(), calendar: Calendar = .current) -> [AlertFact] {
        let c = g.context
        func v(_ k: String) -> String? { AlertWords.value(c, k) }
        func f(_ name: String, _ value: String?, full: String? = nil) -> AlertFact? { value.map { AlertFact(name: name, value: $0, full: full) } }
        let path = v("path").flatMap { $0.hasPrefix("/") && !$0.contains("*") ? $0 : nil }
        let checking = "Checking"
        func madeBy(_ nobody: String) -> String {
            switch live?.signer ?? v("signer").map({ AlertWords.signer($0) }) { case .nobody: nobody; case .known(let who): who; case .unknown: "Unknown"; case nil: path == nil ? "Unknown" : checking }
        }
        let started = v("runBy").map(AlertWords.startedBy) ?? live?.startedBy ?? (live == nil ? checking : "Unknown")
        switch g.key {
        case "security.suspectProcess", "security.unsignedApp":
            return [f("Made by", madeBy("No known developer")), f("Started by", started), f("Location", path.map(AlertWords.folder), full: path), f("Command", v("cmd"), full: v("cmd")), f("Processes", v("procs"))].compactMap { $0 }
        case "security.persistenceNew":
            return g.incidents.map { i in
                let p = AlertWords.value(i.context, "path")
                return AlertFact(name: AlertWords.startupName(i.context["name"]), value: "\(AlertWords.startupSource(p)), \(AlertWords.day(i.startedAt, calendar: calendar))", full: [i.context["name"], p].compactMap { $0 }.joined(separator: "\n"))
            }
        case "event.crash":
            return [f("Error code", v("rawReason").map(AlertWords.plain)), f("Failed in", v("crashedIn")), f("Version", v("version"))].compactMap { $0 }
        case "security.connFlagged":
            return [f("Address", v("ip")), f("Place", v("place")), f("Listed as", v("tags"))].compactMap { $0 }
        case "around.stranger":
            return [f("Address", v("ip")), f("Hardware address", v("mac")), f("What it opened", v("service").map { AlertWords.upperFirst(AroundText.to($0)) })].compactMap { $0 }
        case "apps.maker", "apps.hidden", "apps.person":
            return [f("Signed by", c["nobody"] == "yes" ? "Nobody" : v("maker")), f("Before", v("before")), f("Version", v("version")), f("Location", path.map(AlertWords.folder), full: path)].compactMap { $0 }
        case let k where k.hasPrefix("addons."):
            return [f("Name", v("name")), f("Version", v("version")), f("Where", v("place").map(AlertWords.upperFirst)), f("Used by", v("ai")), f("Before", v("from")), f("Now", v("to")), f("Script", v("script")), f("Location", path.map(AlertWords.folder), full: path)].compactMap { $0 }
        case "around.flag":
            return [f("Address", v("ip")), f("Hardware address", v("key") == "air" ? nil : v("id"))].compactMap { $0 }
        case "network.lan.newDevice":
            return [f("Address", v("ip")), f("Hardware address", v("mac"))].compactMap { $0 }
        case let k where k.hasPrefix("security.riskyNetwork"):
            return [f("What Pulse saw", v("evidence").map(AlertWords.plain), full: v("evidence").map(AlertWords.plain))].compactMap { $0 }
        case "battery.charger", "battery.chargerCritical":
            let given = v("in").map { "\($0) W" }, used = v("used").map { "\($0) W" }
            let short = v("used").flatMap(Int.init).flatMap { u in v("in").flatMap(Int.init).map { "\(u - $0) W" } }
            return [f("Charger", v("charger").map { "\($0) W" + (given.map { ", giving \($0)" } ?? "") } ?? given.map { "Giving \($0)" }), f("This Mac is using", used), f("From the battery", short),
                    f("Busiest apps", v("apps").map { AlertWords.list($0.components(separatedBy: "\n"), limit: 3) })].compactMap { $0 }
        case "cpu.runaway":
            return [f("Started by", v("launchedBy") ?? (v("launch") == "standalone" ? "Nothing you have open" : nil)), f("Chain", v("launchChain"), full: v("launchChain"))].compactMap { $0 }
        default: return []
        }
    }
    /// Why Pulse is sure an app is a fake. Only what was really looked at.
    static func proof(_ g: AlertGroup, scene: AlertScene, live: AlertLive?) -> [Block] {
        guard g.key == "security.impersonation" else { return [] }
        let brand = AlertWords.value(g.context, "brand") ?? "another app", maker = AlertWords.maker(of: brand), path = AlertWords.value(g.context, "path")
        var out: [Block] = []
        switch live?.signer ?? AlertWords.signer(AlertWords.value(g.context, "signer")) {
        case .nobody: out.append(Block(title: "It calls itself \(brand), but \(maker) did not sign it", text: "The real \(AlertWords.shortBrand(brand)) always carries \(maker)'s signature"))
        case .known(let who): out.append(Block(title: "It calls itself \(brand), but \(who) signed it", text: "The real \(AlertWords.shortBrand(brand)) is signed by \(maker)"))
        case .unknown: out.append(Block(title: "It calls itself \(brand), but its signature cannot be checked", text: "The real \(AlertWords.shortBrand(brand)) always carries \(maker)'s signature"))
        }
        if let place = AlertWords.place(path), place.short != "Applications" { out.append(Block(title: "It runs from \(place.long)", text: "Apps you install run from Applications")) }
        if scene.isFirst { out.append(Block(title: "This Mac has never run it before today", text: live?.realOne == true ? "Your real \(AlertWords.shortBrand(brand)) is still in Applications, and it is fine" : "At least not since Pulse was installed")) }
        return out
    }
}

// MARK: - Buttons

/// What a button under an alert does. The page carries it out.
enum AlertAct: Equatable {
    /// `flag` keeps a closer eye on a device, `app` opens the page of an app, `addOn` that of an add-on.
    case around(AroundWhere.Goal), flag(String), app(String), addOn(String), quit, quitApp(String), allow, dismiss, remind, tomorrow, normal(String), quiet, ignoreMenu, showProcess, processes, memory, battery, disk, finder, report, reports, speedTest, networkSafety, ai, open(URL)
}

struct AlertButton: Equatable, Identifiable {
    enum Look { case plain, main, danger }
    let act: AlertAct, label: String; var look = Look.plain
    var id: String { label }
    init(_ act: AlertAct, _ label: String, _ look: Look = .plain) { self.act = act; self.label = label; self.look = look }

    /// With the first step: the button that does it, then one that shows more.
    static func first(for g: AlertGroup, scene: AlertScene = AlertScene(), live: AlertLive? = nil, hasReport: Bool = false) -> [AlertButton] {
        let c = g.context, running = live?.pid != nil, hasPath = c["path"]?.hasPrefix("/") == true
        func settings(_ url: URL?, _ label: String? = nil) -> [AlertButton] { url.map { [AlertButton(.open($0), label ?? AlertWords.settingsLabel($0), .main)] } ?? [] }
        let finder = hasPath ? [AlertButton(.finder, "Show in Finder")] : [], test = AlertButton(.speedTest, "Test my network", .main)
        var out: [AlertButton]
        switch g.key {
        case "security.unexpectedListener", "security.devServerExposed":
            let name = c["project"] ?? c["process"] ?? "it", stop = running ? [AlertButton(.quit, "Stop it")] : []
            if g.isSerious || c["away"] != nil { out = (running ? [AlertButton(.quit, "Stop it", .danger)] : []) + [AlertButton(.showProcess, "Show the process")] } else {
                out = [AlertButton(.allow, "Allow \(AlertWords.clip(name))", .main)] + stop
            }
        case "security.impersonation": out = (running ? [AlertButton(.quit, "Quit it now", .danger)] : []) + finder
        case "security.suspectProcess", "security.unsignedApp":
            if g.isSerious { out = (running ? [AlertButton(.quit, "Quit it now", .danger)] : []) + finder + (running ? [] : [AlertButton(.showProcess, "Show the process")]) } else {
                out = [AlertButton(.showProcess, "Show the process", .main)] + (running ? [AlertButton(.quit, "Quit it now")] : [])
            }
        case "security.connFlagged", "network.connNewCountry", "cpu.runaway":
            out = [AlertButton(.showProcess, "Show the process", .main)] + (running && g.key != "network.connNewCountry" ? [AlertButton(.quit, "Quit it now")] : [])
        case "security.persistenceNew":
            out = [AlertButton(.allow, g.incidents.count == 1 ? "Allow it" : "Allow all \(g.incidents.count)", .main)] + (IncidentTemplates.loginItemsURL.map { [AlertButton(.open($0), "Open Login Items")] } ?? [])
        case "system.updatesPending": out = settings(IncidentTemplates.softwareUpdateURL, "Open Software Update")
        case "event.crash": out = hasReport ? [AlertButton(.report, "See the report", .main)] : []
        case "event.panic": out = settings(IncidentTemplates.softwareUpdateURL, "Open Software Update") + (scene.reports > 0 ? [AlertButton(.reports, scene.reports == 1 ? "See the crash report" : "See the crash reports")] : [])
        case "security.exposedService", "security.exposedServiceRisky": out = settings(IncidentTemplates.sharingURL)
        case "security.autoLoginOn", "security.guestOn": out = settings(IncidentTemplates.usersGroupsURL)
        case "security.firewallOff": out = settings(IncidentTemplates.firewallURL)
        case "security.filevaultOff": out = settings(IncidentTemplates.fileVaultURL)
        case "security.gatekeeperOff": out = settings(IncidentTemplates.privacySecurityURL)
        case "security.riskyNetwork.arp", "security.riskyNetwork.dns", "security.riskyNetwork.tls": out = [AlertButton(.networkSafety, "Open Network Safety", .main)] + settings(IncidentTemplates.wifiSettingsURL).map { AlertButton($0.act, $0.label) }
        case "security.insecureWifi": out = settings(IncidentTemplates.wifiSettingsURL)
        case "network.lan.gatewayMAC": out = g.isSerious ? settings(IncidentTemplates.wifiSettingsURL) : [AlertButton(.networkSafety, "Check this network", .main)]
        case let k where k.hasPrefix("around."): out = AroundText.buttons(g)
        case let k where k.hasPrefix("apps."): out = AppText.buttons(g)
        case let k where k.hasPrefix("addons."): out = AddOnText.buttons(g)
        case "network.lan.newDevice": out = [AlertButton(.allow, "I know it", .main)]
        case "network.offline": out = settings(IncidentTemplates.wifiSettingsURL) + [AlertButton(.speedTest, "Test my network")]
        case let k where k == "network.degraded" || k.hasPrefix("network.degrade."): out = [test]
        case "memory.warn", "memory.critical", "swap.heavy", "swap.severe", "cpu.sustained.watch", "cpu.sustained.issue", "thermal.serious", "thermal.critical":
            let app = AlertWords.busiest(c).flatMap { scene.open.contains($0) ? $0 : nil }, memory = g.key.hasPrefix("memory") || g.key.hasPrefix("swap")
            let see = AlertButton(memory ? .memory : .processes, memory ? "See what uses memory" : "See what is busy", app == nil ? .main : .plain)
            out = (app.map { [AlertButton(.quitApp($0), "Quit \(AlertWords.clip($0))", .main)] } ?? []) + [see]
        case "battery.charger": out = [AlertButton(.battery, "See battery", .main), AlertButton(.processes, "Show busiest apps")]
        case "battery.chargerCritical": out = [AlertButton(.processes, "Show busiest apps", .main), AlertButton(.battery, "See battery")]
        case "battery.low", "battery.critical", "battery.serviceNeeded", "battery.health": out = [AlertButton(.battery, "See battery", .main)]
        case "disk.low", "disk.critical": out = settings(IncidentTemplates.storageSettingsURL) + [AlertButton(.disk, "See what uses space")]
        case "ai.newPlace", "ai.newTool": out = [AlertButton(.ai, g.key == "ai.newTool" ? "See access" : "See AI activity", .main), AlertButton(.allow, "Allow")]
        case "engine.neural": out = [AlertButton(.processes, "Open Processes", .main)]
        default: out = []
        }
        return out
    }

    /// The step's button in the menu: only one that is safe without the page's
    /// explanation. Otherwise the row leads to the page.
    static func menu(for g: AlertGroup, scene: AlertScene) -> AlertButton? {
        guard let b = first(for: g, scene: scene).first else { return nil }
        switch b.act {
        case .quit, .ignoreMenu, .report, .showProcess: return nil
        case .allow where g.incidents.count > 1: return nil
        default: return b
        }
    }

    /// At the end: later, never, or not again for this.
    static func foot(for g: AlertGroup, scene: AlertScene = AlertScene(), live: AlertLive? = nil, wasAsked: Bool = false) -> [AlertButton] {
        let c = g.context, dismiss = AlertButton(.dismiss, "Dismiss"), hour = AlertButton(.remind, "Remind me in 1 hour"), day = AlertButton(.tomorrow, "Remind me tomorrow"), ignore = AlertButton(.allow, "Always ignore")
        let out: [AlertButton] = switch g.key {
        case "security.unexpectedListener", "security.devServerExposed": g.isSerious || c["away"] != nil ? [hour, dismiss] : [dismiss, AlertButton(.showProcess, "Show the process")]
        case "security.impersonation": [AlertButton(.allow, "I know this app")]
        case "security.suspectProcess", "security.unsignedApp": g.isSerious ? [dismiss, AlertButton(.allow, "I know this app")] : [dismiss, AlertButton(.ignoreMenu, "Ignore")]
        case "security.persistenceNew", "event.panic": [day, dismiss]
        case "system.updatesPending": [day, AlertButton(.dismiss, "Not now"), ignore]
        case "event.crash": [dismiss, ignore]
        case "security.firewallOff": [day, dismiss, AlertButton(.allow, "Leave it off")]
        case "security.filevaultOff", "security.sipOff", "security.gatekeeperOff", "security.autoLoginOn", "security.guestOn", "security.exposedService", "battery.serviceNeeded", "battery.health", "disk.low", "disk.critical": [day, dismiss, ignore]
        case "around.camera": [AlertButton(.allow, "Hide this for \(AlertWords.clip(c["ssid"] ?? "this network"))"), dismiss]
        case "around.stranger", "around.tracker", "around.input", "around.flag": [hour, dismiss]
        case "apps.maker", "apps.hidden", "apps.person", "addons.address", "addons.program", "addons.skill", "addons.start", "addons.maybe", "addons.keys": [dismiss]
        case "addons.bad": []
        case "around.copy", "around.popups": [dismiss]
        case "network.lan.newDevice", "network.lan.gatewayMAC", "security.xprotectDetection", "network.guestsApart", "event.diskFailing": [dismiss]
        case "cpu.runaway": [hour, dismiss, AlertButton(.allow, "This is normal for \(AlertWords.clip(c["name"] ?? "it"))")]
        case "memory.warn", "memory.critical", "swap.heavy", "swap.severe", "cpu.sustained.watch", "cpu.sustained.issue", "thermal.serious", "thermal.critical":
            [hour, dismiss] + (AlertWords.busiest(c).map { [AlertButton(.normal($0), "This is normal for \(AlertWords.clip($0))")] } ?? [ignore])
        case "network.degrade.rough": [hour, dismiss, AlertButton(.allow, "This is normal here")]
        case "battery.low", "battery.critical", "battery.charger", "battery.chargerCritical", "ai.newPlace", "ai.newTool", "network.offline", "network.degraded": [hour, dismiss]
        default: [hour, dismiss, ignore]
        }
        // It only came up because of "Alert me".
        return wasAsked ? out + [AlertButton(.quiet, "Keep this quiet again")] : out
    }
}

// MARK: - Small words

enum AlertWords {
    /// "14 minutes", "2 hours", "3 days". `up` rounds a limit up, so "within" stays true.
    static func span(_ t: TimeInterval, up: Bool = false) -> String {
        func n(_ unit: Double, _ name: String) -> String { let k = max(1, Int(up ? (t / unit).rounded(.up) : t / unit)); return "\(k) \(name)\(k == 1 ? "" : "s")" }
        if t < 60 { return up || t >= 30 ? "a minute" : "a moment" }
        if t < 3600 { return n(60, "minute") }
        return t < 2 * 86400 ? n(3600, "hour") : n(86400, "day")
    }
    static func number(_ n: Int) -> String { n < 10 && n > 0 ? ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine"][n - 1] : "\(n)" }
    static func days(since d: Date, now: Date, calendar: Calendar = .current) -> Int { max(0, calendar.dateComponents([.day], from: calendar.startOfDay(for: d), to: calendar.startOfDay(for: now)).day ?? 0) }
    /// Names in buttons must not push everything else out of the row.
    static func clip(_ s: String) -> String { s.count > 22 ? s.prefix(20).trimmingCharacters(in: .whitespaces) + "…" : s }
    static func isBrowser(_ s: String) -> Bool { ["safari", "chrome", "firefox", "edge", "arc", "brave", "opera", "vivaldi"].contains { s.lowercased().split(separator: " ").contains(Substring($0)) } }
    /// "Google Chrome" is "Chrome" in a sentence about Google.
    static func shortBrand(_ s: String) -> String { ["Google Chrome": "Chrome", "Microsoft Edge": "Edge", "zoom.us": "Zoom"][s] ?? s }

    /// The app behind an overloaded Mac, and how much memory it holds.
    static func busiest(_ c: [String: String]) -> String? { value(c, "topMemory") ?? value(c, "topCPU") ?? value(c, "topProcess").map(appName) }
    /// "Docker (18 GB)" is "Docker".
    static func appName(_ top: String) -> String {
        guard top.hasSuffix(")"), let i = top.lastIndex(of: "(") else { return top }
        return top[..<i].trimmingCharacters(in: .whitespaces)
    }
    static func size(_ c: [String: String]) -> String? {
        guard let top = value(c, "topProcess"), top.hasSuffix("B)"), let i = top.lastIndex(of: "(") else { return nil }
        return String(top[top.index(after: i)...].dropLast()).replacingOccurrences(of: ".0 GB", with: " GB")
    }
    static func memoryTip(_ app: String?, open: Bool, holds: Double) -> String {
        guard let app, open else { return "Close other apps you are not using." }
        if app.hasPrefix("Docker") { return "In Docker, open Settings, Resources, and lower the memory limit\(holds > 9 ? " to 8 GB" : "")." }
        if app == "Xcode" { return "In Xcode, close projects and simulators you are not using." }
        return isBrowser(app) ? "In \(app), close tabs you are not using." : "Close other apps you are not using."
    }
    /// It was slow, then it dropped: one problem.
    static func before(_ parts: String?, now key: String) -> String {
        (parts ?? "").split(separator: ",").contains { $0 != key && $0.hasPrefix("network.degrade") } ? " It was slow before that. That is the same problem, so Pulse tells you once." : ""
    }

    static func value(_ c: [String: String], _ k: String) -> String? { c[k]?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty }

    static func icon(_ category: IncidentCategory, _ key: String) -> String {
        switch key {
        case "network.lan.newDevice", "network.lan.gatewayMAC": return "laptopcomputer.and.iphone"
        case "around.stranger", "around.copy": return "laptopcomputer.and.iphone"
        case "around.camera": return "web.camera"
        case "apps.maker": return "person.crop.circle.badge.questionmark"
        case "apps.hidden": return "qrcode"
        case let k where k.hasPrefix("addons."): return ["addons.keys": "key", "addons.bad": "nosign", "addons.maybe": "tag", "addons.address": "globe", "addons.program": "terminal", "addons.skill": "book"][k] ?? "arrow.triangle.2.circlepath"
        case "around.flag": return "flag"
        case "around.tracker": return "location.circle"
        case "around.input", "apps.person": return "keyboard"
        case "around.popups": return "wave.3.right"
        case "event.panic": return "arrow.triangle.2.circlepath"
        case "network.guestsApart": return "person"
        case "network.speedtest": return "gauge.with.needle"
        case "ai.newPlace", "ai.newTool": return "flow"
        case "network.connNewCountry", "security.connFlagged": return "map"
        case "security.filevaultOff": return "lock.open"
        case "security.firewallOff": return "flame"
        case "security.insecureWifi": return "wifi"
        default: break
        }
        if key.hasPrefix("security.riskyNetwork") { return "wifi" }
        return switch category {
        case .cpu: "cpu"; case .memory, .swap: "memorychip"; case .network: "wifi"; case .security: "shield"; case .battery: "battery.75percent"
        case .thermal: "thermometer.medium"; case .disk: "internaldrive"; case .app, .system: "exclamationmark.triangle"
        }
    }

    // Time

    private static func format(_ template: String, _ d: Date, _ cal: Calendar) -> String {
        let f = DateFormatter(); f.calendar = cal; f.timeZone = cal.timeZone; f.dateFormat = template; return f.string(from: d)
    }
    static func clock(_ d: Date, calendar: Calendar = .current) -> String {
        let f = DateFormatter(); f.calendar = calendar; f.timeZone = calendar.timeZone; f.dateStyle = .none; f.timeStyle = .short
        return f.string(from: d).replacingOccurrences(of: "\u{202f}", with: " ")
    }
    /// "Dec 16" or "16 Dec", in the order this Mac writes its dates. The year
    /// comes only when it is not this one.
    static func day(_ d: Date, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String {
        let f = DateFormatter(); f.locale = locale; f.calendar = calendar; f.timeZone = calendar.timeZone
        f.setLocalizedDateFormatFromTemplate(calendar.isDate(d, equalTo: now, toGranularity: .year) ? "MMMd" : "yMMMd")
        return f.string(from: d)
    }
    static func weekday(_ d: Date, short: Bool = false, calendar: Calendar = .current) -> String { format(short ? "EEE" : "EEEE", d, calendar) }

    /// "Today, 9:10 PM", "Yesterday, 6:58 PM", "Dec 16, 9:10 PM". Inside a
    /// sentence today is just the time; `at` writes "yesterday at 6:58 PM".
    static func moment(_ d: Date, now: Date = Date(), calendar: Calendar = .current, inSentence: Bool = false, at: Bool = false) -> String {
        let time = clock(d, calendar: calendar), glue = at ? " at " : ", "
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: d), to: calendar.startOfDay(for: now)).day ?? 0
        if days == 0 { return inSentence ? time : at ? "today at \(time)" : "Today, \(time)" }
        if days == 1 { return (inSentence || at ? "yesterday" : "Yesterday") + glue + time }
        return day(d, now: now, calendar: calendar) + glue + time
    }
    static func ago(_ d: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let s = Int(now.timeIntervalSince(d))
        if s < 60 { return "just now" }
        if s < 3600 { return s < 120 ? "1 minute ago" : "\(s / 60) minutes ago" }
        if s < 6 * 3600 { return s < 7200 ? "1 hour ago" : "\(s / 3600) hours ago" }
        return moment(d, now: now, calendar: calendar, inSentence: calendar.isDate(d, inSameDayAs: now), at: true)
    }
    /// "48 sec", "28 min", "2 hr 10 min", "3 days".
    static func length(_ t: TimeInterval) -> String {
        let s = max(0, Int(t))
        if s < 60 { return "\(s) sec" }
        if s < 3600 { return "\(s / 60) min" }
        if s < 86400 { return s % 3600 < 60 ? "\(s / 3600) hr" : "\(s / 3600) hr \(s % 3600 / 60) min" }
        return s < 2 * 86400 ? "1 day" : "\(s / 86400) days"
    }

    // Lists and sentences

    /// "a", "a and b", "a, b and c", "a, b and 5 more".
    static func list(_ items: [String], limit: Int = 2) -> String {
        if items.count > limit + 1 || (items.count > limit && limit < 3) { return items.prefix(limit).joined(separator: ", ") + " and \(items.count - limit) more" }
        guard items.count > 1, let last = items.last else { return items.first ?? "" }
        return items.dropLast().joined(separator: ", ") + " and " + last
    }
    /// "today, 3:12 PM", but "Dec 17, 9:09 PM".
    static func midSentence(_ moment: String) -> String { moment.hasPrefix("Today") || moment.hasPrefix("Yesterday") ? lowerFirst(moment) : moment }
    static func lowerFirst(_ s: String) -> String {
        // Leaves "WEP" and other capitals alone.
        guard let f = s.first, s.count > 1, !s.dropFirst().first!.isUppercase else { return s }
        return f.lowercased() + s.dropFirst()
    }
    static func upperFirst(_ s: String) -> String { s.isEmpty ? s : s.prefix(1).uppercased() + s.dropFirst() }
    /// Older texts use dashes and dots as separators; the new design does not.
    static func plain(_ s: String) -> String {
        s.replacingOccurrences(of: " \u{2014} ", with: ", ").replacingOccurrences(of: "\u{2014}", with: "-").replacingOccurrences(of: " \u{00b7} ", with: ", ")
    }
    static func crashReason(_ s: String) -> String {
        if s.hasPrefix("Shut itself down after a ") { return upperFirst(String(s.dropFirst("Shut itself down after a ".count))) }
        return plain(s)
    }

    // Programs

    /// "5173, 8080, 9000 +4" is seven ports.
    static func portCount(_ s: String?) -> Int {
        guard let s else { return 0 }
        let parts = s.split(separator: "+")
        return (parts.first?.split(separator: ",").count ?? 0) + (parts.count > 1 ? Int(parts[1].trimmingCharacters(in: .whitespaces)) ?? 0 : 0)
    }
    static func signer(_ s: String?) -> AlertLive.Signer {
        switch s {
        case "Ad-hoc", "Unsigned": .nobody
        case nil, "Unknown", "": .unknown
        case let s?: .known(developer(s))
        }
    }
    /// "311 Labs, LLC. (7UURCYAQ8Y)" without the team code.
    static func developer(_ s: String) -> String {
        s.replacingOccurrences(of: #" \([A-Z0-9]{10}\)$"#, with: "", options: .regularExpression).replacingOccurrences(of: #" · Team [A-Z0-9]{10}$"#, with: "", options: .regularExpression)
    }
    /// "node ‹ Claude", nearest first.
    static func startedBy(_ chain: String) -> String {
        let names = chain.components(separatedBy: " ‹ ")
        if names == ["launchd"] { return "Nothing you have open" }
        return names.count > 1 ? "\(names[0]), from \(names.last!)" : names[0]
    }
    static func maker(of brand: String) -> String {
        if TrustEvaluator.appleBrands.contains(brand) { return "Apple" }
        if brand.hasPrefix("Microsoft") || brand == "OneDrive" { return "Microsoft" }
        if let ai = TrustEvaluator.aiApps.first(where: { $0.brand == brand }) { return ai.maker ?? "its own developer" }
        return ["Google Chrome": "Google", "Firefox": "Mozilla", "zoom.us": "Zoom", "Zoom": "Zoom", "Slack": "Slack", "Dropbox": "Dropbox", "1Password": "1Password", "Spotify": "Spotify", "TeamViewer": "TeamViewer"][brand] ?? "its own developer"
    }
    /// The Trust Engine's reasons, as the second half of a sentence.
    static func reasons(_ s: String?) -> [String] {
        guard let s, !s.isEmpty else { return [] }
        return s.replacingOccurrences(of: "running translocated \u{2014} launched from a disk image or quarantine, not installed", with: "running from a disk image")
            .components(separatedBy: ", ").map { r in
                switch r {
                case "no developer identity (ad-hoc signature)": "has no known developer"
                case "unsigned": "has no signature"
                case "unverifiable signature": "has a signature Pulse cannot check"
                case "first seen in the last day": "is new on this Mac"
                case "actively using the network": "is using the network"
                case "invisible characters in its name or path": "has hidden characters in its name"
                case let r where r.hasPrefix("presents itself as "): "uses the name " + r.dropFirst("presents itself as ".count)
                default: "is " + plain(r)
                }
            }
    }
    static func heat(_ c: [String: String], past: Bool = false) -> String? {
        let verb = past ? "was" : "is"
        return switch (value(c, "engine"), value(c, "topProcess")) {
        case let (e?, t?): "Most heat \(verb) from the \(e), and \(t) \(verb) busy"
        case let (e?, nil): "Most heat \(verb) from the \(e)"
        case let (nil, t?): "\(t) \(verb) the busiest app"
        default: nil
        }
    }

    // Places

    static func short(_ path: String) -> String {
        let home = NSHomeDirectory()
        return path == home || path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
    /// The app itself for something inside an app, otherwise the file.
    static func shortApp(_ path: String) -> String {
        let c = path.split(separator: "/").map(String.init)
        guard let i = c.firstIndex(where: { $0.hasSuffix(".app") }) else { return short(path) }
        return short("/" + c[...i].joined(separator: "/"))
    }
    static func folder(_ path: String) -> String {
        path.contains(".app/") ? shortApp(path) : short((path as NSString).deletingLastPathComponent)
    }
    /// Where a program runs from, for "Running from Downloads" and "from your
    /// Downloads folder".
    static func place(_ path: String?) -> (short: String, long: String)? {
        guard let path, path.hasPrefix("/") else { return nil }
        let p = short(path)
        if p.hasPrefix("~/Downloads/") { return ("Downloads", "your Downloads folder") }
        if p.hasPrefix("~/Desktop/") { return ("the Desktop", "your Desktop") }
        if p.hasPrefix("/Applications/") || p.hasPrefix("~/Applications/") { return ("Applications", "your Applications folder") }
        if p.hasPrefix("/Volumes/") { return ("another disk", "another disk or a disk image") }
        if p.contains("/AppTranslocation/") { return ("a disk image", "a disk image or a new download") }
        if p.hasPrefix("/tmp/") || p.hasPrefix("/private/tmp/") || p.hasPrefix("/private/var/folders/") || p.hasPrefix("/var/folders/") { return ("a temporary folder", "a temporary folder") }
        if p.hasPrefix("~/Library/") { return ("your Library folder", "your Library folder") }
        return p.hasPrefix("~/") ? ("your home folder", "your home folder") : ("an unusual folder", "an unusual folder")
    }

    /// "com.nativemojo.maestro-job-observer.501" is "maestro-job-observer".
    static func startupName(_ label: String?) -> String {
        guard let label, !label.isEmpty else { return "A new item" }
        var parts = label.split(separator: ".").map(String.init)
        while parts.count > 1, parts.last!.allSatisfy(\.isNumber) { parts.removeLast() }
        guard var name = parts.last else { return label }
        if label.hasPrefix("sh.brew.") || label.hasPrefix("homebrew.mxcl.") {
            let bits = parts.dropFirst(2).joined(separator: ".").split(separator: "@", maxSplits: 1).map(String.init)
            guard let formula = bits.first else { return label }
            let known = ["postgresql": "PostgreSQL", "mysql": "MySQL", "mongodb-community": "MongoDB", "nginx": "nginx", "php": "PHP"][formula] ?? upperFirst(formula)
            return bits.count > 1 ? "\(known) \(bits[1])" : known
        }
        let vague: Set<String> = ["agent", "daemon", "helper", "updater", "update", "service", "launcher", "app", "plist", "server", "xpc"]
        if parts.count > 2, vague.contains(name.lowercased()) { name = parts[parts.count - 2] + " " + name }
        return name
    }
    static func startupSource(_ path: String?) -> String {
        guard let path, path.hasPrefix("/") else { return "Unknown source" }
        if path.hasPrefix("/opt/homebrew/") || path.hasPrefix("/usr/local/Cellar/") || path.hasPrefix("/usr/local/opt/") { return "Homebrew" }
        if let app = path.split(separator: "/").first(where: { $0.hasSuffix(".app") }) { return String(app.dropLast(4)) }
        if path.hasPrefix(NSHomeDirectory() + "/") { return "From your home folder" }
        return "Runs \((path as NSString).lastPathComponent)"
    }

    static func settingsLabel(_ url: URL) -> String {
        let s = url.absoluteString
        for (part, label) in [("Firewall", "Open Firewall settings"), (".battery", "Open Battery settings"), (".Storage", "Open Storage settings"), ("wifi-settings", "Open Wi-Fi settings"), ("FileVault", "Open FileVault settings"), ("PrivacySecurity", "Open Privacy & Security"),
                              ("LoginItems", "Open Login Items"), ("Users-Groups", "Open Users & Groups"), ("Sharing", "Open Sharing settings"), ("Software-Update", "Open Software Update")] where s.contains(part) { return label }
        return "Open Settings"
    }
}

extension String { var nonEmpty: String? { isEmpty ? nil : self } }
