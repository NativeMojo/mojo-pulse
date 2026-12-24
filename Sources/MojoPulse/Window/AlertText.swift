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

    /// Keeps the engine's order: serious first, then oldest first. A battery
    /// running down can't wait behind older alerts, so it leads the rest.
    static func make(_ incidents: [Incident]) -> [AlertGroup] {
        var out: [AlertGroup] = []
        for i in incidents {
            let id = i.templateKey == "security.persistenceNew" ? startup : i.signature
            if let at = out.firstIndex(where: { $0.id == id }) { out[at].incidents.append(i) } else { out.append(AlertGroup(id: id, incidents: [i])) }
        }
        if let at = out.firstIndex(where: { $0.key == "battery.charger" }), let first = out.firstIndex(where: { !$0.isSerious }), first < at { out.insert(out.remove(at: at), at: first) }
        return out
    }

    static func summary(_ groups: [AlertGroup]) -> String {
        let serious = groups.filter(\.isSerious).count, rest = groups.count - serious
        if groups.isEmpty { return "Nothing to review" }
        if serious == 0 { return "\(rest) to review, none serious" }
        return rest == 0 ? "\(serious) serious" : "\(serious) serious, \(rest) to review"
    }

    var tone: PKTone { isSerious ? .serious : lead.severity == .info || lead.category == .app ? .neutral : .watch }

    var icon: String {
        switch key {
        case "security.unexpectedListener", "security.devServerExposed", "security.exposedService", "security.exposedServiceRisky": "powerplug"
        case "security.persistenceNew": "power"
        case "system.updatesPending": "arrow.down.to.line"
        case "security.impersonation", "security.suspectProcess", "security.unsignedApp": "checkmark.square"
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
    var connections: Connections?

    enum Signer: Equatable, Sendable { case nobody, unknown, known(String) }
    enum Connections: Equatable, Sendable { case failed, count(Int, flagged: Int, unchecked: Int) }
}

struct AlertFact: Equatable, Identifiable { let name: String, value: String; var full: String?; var id: String { name } }

struct AlertText: Equatable {
    /// The list row, then the open alert.
    var row: String, sub: String, title: String, when: String, what: String
    var matters: String?
    var fixTitle = "What to do", fix: String?
    var note: String?
    static func make(_ g: AlertGroup, network: String? = nil, live: AlertLive? = nil, now: Date = Date(), calendar: Calendar = .current) -> AlertText {
        let c = g.context, lead = g.lead
        func v(_ k: String) -> String? { AlertWords.value(c, k) }
        let since = "Since " + AlertWords.moment(lead.startedAt, now: now, calendar: calendar, inSentence: true)
        let net = v("net") ?? "this network", ssid = v("ssid") ?? "this network"
        let undo = "Always ignore covers this kind of event. You can undo it in Settings."
        func t(_ row: String, _ sub: String, _ title: String? = nil, what: String, matters: String?, _ fixTitle: String = "What to do", fix: String?, when: String? = nil, note: String? = nil) -> AlertText {
            AlertText(row: row, sub: sub, title: title ?? row, when: when ?? since, what: what, matters: matters, fixTitle: fixTitle, fix: fix, note: note ?? undo)
        }
        /// "52 ms is now 140 ms"
        func change() -> String { v("from").flatMap { a in v("to").map { "Usually \(a) ms, now \($0) ms" } } ?? net }

        switch g.key {
        // MARK: Drawn in the design
        case "security.unexpectedListener", "security.devServerExposed":
            let name = v("process") ?? "A program", n = AlertWords.portCount(v("port"))
            let place = network.map { "other devices on \($0)" } ?? "other devices on your network"
            let fix = v("fix") != nil ? "Replace 0.0.0.0 with 127.0.0.1 in its command, then restart it." : "Set the server to listen on 127.0.0.1, then restart it."
            return t(name, "Open to your network", "\(name) is open to your network",
                     what: "This app accepts connections from \(place)" + (n == 0 ? "." : n == 1 ? ", on 1 port." : ", on \(n) ports."),
                     matters: (g.isSerious ? "Yes. This Wi-Fi is not secure and no VPN is on, so anyone nearby could connect to it." : "Usually not on your own network. On public Wi-Fi, anyone nearby could connect to it.") + " Development servers often do this by default.",
                     "To close it", fix: fix, note: "Allow covers every port this app opens. You can undo it in Settings.")
        case "security.persistenceNew":
            let n = g.incidents.count
            let when = g.incidents.map(\.startedAt).max().map { (n == 1 ? "Found " : "Latest found ") + AlertWords.moment($0, now: now, calendar: calendar, inSentence: true) }
            return t(n == 1 ? "1 new startup item" : "\(n) new startup items", n == 1 ? "It runs when you log in" : "They run when you log in",
                     what: n == 1 ? "\(AlertWords.startupName(v("name"))) was added to this Mac. It now runs by itself." : "These were added to this Mac. They now run by themselves.",
                     matters: "Usually not, if you just installed something. Unwanted software also starts this way, so check anything you do not know.",
                     fix: nil, when: when, note: n == 1 ? "Allow covers this item. You can undo it in Settings." : "Allow covers these \(n) items. You can undo it in Settings.")
        case "system.updatesPending":
            let n = v("count") ?? "Some"
            return t("\(n) software update\(n == "1" ? "" : "s")", "Ready to install",
                     what: "\(n) update\(n == "1" ? " is" : "s are") ready to install from Apple.",
                     matters: "It helps. Updates usually fix known security holes, so install them soon.", fix: nil,
                     when: "Found " + AlertWords.moment(lead.startedAt, now: now, calendar: calendar, inSentence: true),
                     note: "Not now hides these updates. Pulse tells you again when a new one arrives.")
        case "event.crash":
            let app = v("app") ?? "An app", n = Int(v("count") ?? "1") ?? 1
            let last = lead.evidenceAt ?? lead.startedAt
            let at = AlertWords.moment(last, now: now, calendar: calendar, at: true)
            return t("\(app) quit", AlertWords.moment(last, now: now, calendar: calendar), n > 1 ? "\(app) keeps quitting" : "\(app) quit unexpectedly",
                     what: "\(app) quit by itself\(n > 1 ? " \(n) times" : "") in the last 24 hours." + (v("reason").map { " \(n > 1 ? "Latest cause" : "Cause"): \(AlertWords.lowerFirst(AlertWords.crashReason($0)))." } ?? ""),
                     matters: n > 1 ? "It can. Repeated failures usually mean a bad update, a damaged settings file or a failing extension." : "Usually not. Once is normally harmless.",
                     "If it keeps happening", fix: "Update the app or install it again. The report says what failed.",
                     when: n > 1 ? "\(n) times, last \(at)" : "Once, \(at)", note: "Dismiss clears this. Pulse tells you again only if it quits again.")
        case "security.impersonation":
            let brand = v("brand") ?? "app", place = AlertWords.place(v("path"))
            let signed: String = switch live?.signer ?? AlertWords.signer(v("signer")) {
            case .nobody: v("signer") == "Ad-hoc" ? "This one has no known developer." : "This one has no signature."
            case .known(let who): "This one is signed by \(who)."
            case .unknown: "Pulse cannot tell who signed this one."
            }
            let found = AlertWords.ago(lead.startedAt, now: now, calendar: calendar)
            return t("Fake \(brand)", place.map { "Running from \($0.short)" } ?? "Not signed by its maker", "This is not the real \(brand)",
                     what: "An app using the name \(brand) is running\(place.map { " from \($0.long)" } ?? ""). The real one is signed by \(AlertWords.maker(of: brand)). \(signed)",
                     matters: "Yes. Apps that borrow a well-known name are often malware. Do not type a password into it.", fix: nil,
                     when: "Found \(found)" + (live?.running.map { $0 ? ", still running" : ", not running now" } ?? ""),
                     note: live?.running == false ? "To remove it, move it to the Trash in Finder." : "Quitting stops it now. To remove it, move it to the Trash in Finder.")

        // MARK: Programs
        case "security.suspectProcess", "security.unsignedApp":
            let name = v("name") ?? "A program"
            let signs = g.key == "security.unsignedApp" ? ["has no signature"] : AlertWords.reasons(v("reasons"))
            let first = signs.first { $0.hasPrefix("is running from") } ?? signs.first
            let sub = first.map { s in s.hasPrefix("is ") ? AlertWords.upperFirst(String(s.dropFirst(3))) : s.hasPrefix("has ") ? AlertWords.upperFirst(String(s.dropFirst(4))) : AlertWords.upperFirst(s) }
            return t(name, sub ?? "Looks unusual", g.isSerious ? "\(name) has a disguised name" : "\(name) looks unusual",
                     what: signs.isEmpty ? "\(name) shows several signs that rarely go together in normal software." : "\(name) \(AlertWords.list(signs, limit: 5)).",
                     matters: g.isSerious ? "It can. Normal software does not do this." : "Not always. One sign proves nothing, but unwanted software often shows several. Your own tools can look like this too.",
                     fix: "Check where it is, what it runs and who started it. If you do not know it, quit it.", when: "Found " + AlertWords.ago(lead.startedAt, now: now, calendar: calendar),
                     note: "Ignored programs stay listed in Security. You can undo it in Settings.")
        case "security.connFlagged":
            let name = v("name") ?? "An app"
            return t(name, "Connected to a flagged server", "\(name) is connected to a flagged server",
                     what: "\(name) keeps a connection open to \(v("ip") ?? "an address")\(v("place").map { " in \($0)" } ?? ""). That address has a bad record.",
                     matters: "It can. Normal services sometimes share servers with bad ones, but a lasting connection is worth a look.", fix: "Look at the app and its connections. If you do not know it, quit it.")
        case "network.connNewCountry":
            let name = v("name") ?? "An app", place = v("place") ?? "a new country"
            return t(name, "First connection to \(place)", "\(name) connected to a new country",
                     what: "\(name) is connected to \(place). It has not connected there before on this Mac.",
                     matters: "Usually not. It is often an update server or a change of region.", fix: nil, note: "Always ignore covers every new country for this app. You can undo it in Settings.")
        case "cpu.runaway":
            let name = v("name") ?? "A program", pct = v("pct").map { "\($0)%" } ?? "a lot of"
            let by = v("launchedBy"), alone = v("launch") == "standalone"
            return t(name, v("pct").map { "Using \($0)% CPU" } ?? "Using a lot of CPU", "\(name) is using a lot of CPU",
                     what: "\(name) has used \(pct) CPU for over a minute." + (by.map { " It was started by \($0)." } ?? (alone ? " It is not part of any app you have open." : "")),
                     matters: by.map { "Not if \($0) is working for you, such as on a build or an export. It then stops when the job ends. If nothing is going on, it may be stuck." }
                        ?? (alone ? "It can. It may be a background service, or the app that started it has quit. A stuck program drains the battery and heats the Mac." : "It can. A stuck program drains the battery and heats the Mac, even when the Mac still feels fast."),
                     fix: "If you expect this, choose Always ignore. If not, look at the program and quit it if you do not know it.")

        // MARK: Protection
        case "security.firewallOff":
            return t("Firewall is off", "Other devices can reach open ports", what: "Other devices can reach open ports on this Mac.",
                     matters: "Many Macs have it off, because macOS ships that way. On shared or public networks it is safer on.", "To turn it on", fix: "Open Firewall settings and switch it on.", note: "Leave it off hides this alert. You can undo it in Settings.")
        case "security.filevaultOff":
            return t("Disk encryption is off", "Files can be read without your password", what: "FileVault is off. Anyone who has this Mac's drive can read your files.",
                     matters: "It does if this Mac is lost or stolen. A login password alone does not protect the files.", "To turn it on", fix: "Turn on FileVault in Privacy & Security. It runs in the background.")
        case "security.sipOff":
            return t("System protection is off", "System files can be changed", what: "System Integrity Protection is off. You can change core system files, and so can malware.",
                     matters: "Yes, unless you turned it off on purpose. It is on by default and rarely needs to be off.", "To turn it on", fix: "Start this Mac in Recovery and run csrutil enable.")
        case "security.gatekeeperOff":
            return t("App checks are off", "Any app can open without a warning", what: "Gatekeeper is off. Apps that Apple has not checked can open without a warning.",
                     matters: "Yes. It is one of the main defenses against malware.", "To turn it on", fix: "Turn it on in Privacy & Security, or run sudo spctl --master-enable in Terminal.")
        case "security.autoLoginOn":
            return t("Automatic login is on", "No password at startup", what: "This Mac logs in at startup without a password.",
                     matters: "It can. Anyone who restarts this Mac gets into your account.", "To turn it off", fix: "Turn off automatic login in Users & Groups.")
        case "security.guestOn":
            return t("Guest account is on", "Anyone can log in as a guest", what: "Anyone can log in to this Mac as a guest, without a password.",
                     matters: "It is one more way into this Mac. It is off by default.", "To turn it off", fix: "Turn off the guest user in Users & Groups, unless you need it.")
        case "security.exposedService", "security.exposedServiceRisky":
            let name = v("services") ?? "A sharing service", risky = g.key.hasSuffix("Risky")
            return t(name, "Open to your network", "\(name) is open to your network",
                     what: "\(name) accepts connections from other devices" + (risky ? ". You are on Wi-Fi that is not secure, with no VPN." : " on your network."),
                     matters: risky ? "Yes. Anyone nearby can try to connect." : "It is handy at home. On a network you do not trust, it is a way in.",
                     "To close it", fix: risky ? "Turn it off in General, Sharing, or turn on a VPN until you are on a network you trust." : "If you do not need it, turn it off in General, Sharing.")
        case "security.xprotectDetection":
            return t("macOS found malware", v("plugin").map { "Found by \($0)" } ?? "Found by Apple's scanner",
                     what: "Apple's built-in scanner\(v("plugin").map { " (\($0))" } ?? "") reported \"\(v("status") ?? "a threat")\"\(v("when").map { " on \($0)" } ?? "").",
                     matters: "macOS usually removes what it finds by itself. This is the record it does not normally show you.", fix: "Details are in Console if you want them.")

        // MARK: Risky networks
        case "security.riskyNetwork.arp", "security.riskyNetwork.dns", "security.riskyNetwork.tls":
            let fix = v("vpn") == "on" ? "Leave this network when you can. Your VPN protects your traffic for now, but do not trust anything on this network." : "Leave this network, or turn on a VPN now. Avoid anything sensitive while you are here."
            switch g.key {
            case "security.riskyNetwork.arp":
                return t("Router is being copied", "On \(ssid)", "Another device is posing as your router", what: "On \(ssid), another device answers as the router. Your traffic may be going through it.", matters: "Yes. This is a common way to spy on a network.", fix: fix)
            case "security.riskyNetwork.dns":
                return t("Site lookups are redirected", "On \(ssid)", what: "On \(ssid), site names return wrong addresses. A site you type could open a fake one.", matters: "Yes. A fake site can look real and take your password.", fix: fix)
            default:
                return t("Secure sites may be read", "On \(ssid)", "Secure connections may be read", what: "On \(ssid), secure sites show certificates macOS does not trust. Someone may be reading traffic that should be private.", matters: "Yes. Passwords and messages could be seen.", fix: fix)
            }
        case "security.insecureWifi":
            return t("Wi-Fi is not secure", v("security").map { "\(ssid), \(AlertWords.lowerFirst($0))" } ?? ssid, what: "You are on \(ssid)\(v("security").map { " (\(AlertWords.lowerFirst($0)))" } ?? "") and no VPN is on.",
                     matters: "It can. Others on this Wi-Fi may be able to see traffic that is not encrypted.", fix: "Turn on a VPN, or avoid anything sensitive until you are on a network you trust.")
        case "network.lan.gatewayMAC":
            return t("Your router changed", "On \(ssid)", "Your router's address changed", what: "The router on \(ssid) (\(v("gatewayIP") ?? "address unknown")) now answers from different hardware.",
                     matters: "Yes, unless you just restarted or replaced it. Another device could be posing as your router.", fix: "On public Wi-Fi, disconnect or use a VPN. On your own network, check the router.")
        case "network.lan.newDevice":
            let who = v("who") ?? "Unknown device"
            return t("New device joined", who, "New device on \(ssid)", what: "\(who) joined \(ssid)\(v("ip").map { " at \($0)" } ?? "").",
                     matters: "Usually not. Most new devices are a guest's phone, a new gadget or one of yours coming back.", fix: "If you do not know it, check your router and consider a new Wi-Fi password.",
                     when: "First seen " + AlertWords.moment(lead.startedAt, now: now, calendar: calendar, inSentence: true), note: "Always ignore covers this device. You can undo it in Settings.")

        // MARK: Connection
        case "network.offline":
            return t("No internet", since, what: "This Mac cannot reach the internet. macOS reports no working Wi-Fi or Ethernet connection.",
                     matters: "Nothing online works until it is back. Pulse is still watching this Mac.", "To fix it", fix: "Check Wi-Fi, turn it off and on, or plug in an Ethernet cable.")
        case "network.degraded":
            return t("Internet is not getting through", since, what: "This Mac is connected, but its checks to the internet are failing.",
                     matters: "It can. The usual causes are weak Wi-Fi, a sign-in page or a problem at your provider.", "To fix it", fix: "Open a site you know. If it does not load, turn Wi-Fi off and on or check your router.")
        case "network.degrade.latency":
            return t("Internet is slow to respond", change(), what: "Replies from the internet on \(net) have been slower than usual for \(v("mins") ?? "several") minutes. \(change()).",
                     matters: "Pages and calls may lag. The usual cause is a busy Wi-Fi, router or provider.", "To find the cause", fix: "Test your network. It shows which part is slow.")
        case "network.degrade.loss":
            return t("Some data is getting lost", v("pct").map { "\($0)% lost on \(net)" } ?? net, what: "\(v("pct").map { "\($0)%" } ?? "Some") of checks to the internet are getting lost on \(net). This has lasted \(v("mins") ?? "several") minutes.",
                     matters: "Calls can break up and pages can stall. It is usually Wi-Fi interference or a problem past your router.", "To find the cause", fix: "Test your network. It shows where data is lost.")
        case "network.degrade.bloat":
            return t("Internet lags when busy", v("delta").map { "\($0) ms slower when busy" } ?? net, what: "When this Mac sends or receives a lot, replies on \(net) slow down\(v("delta").map { " by about \($0) ms" } ?? "").",
                     matters: "Calls can stutter while something uploads or downloads.", "To find the cause", fix: "Test your network. A router setting called SQM usually fixes this.")
        case "network.degrade.gateway":
            return t("Your router is slow to respond", change(), what: "Your router on \(net) is slower to answer than usual. \(change()).",
                     matters: "It can slow everything online. The cause is inside your home, such as Wi-Fi interference or a busy router.", "To find the cause", fix: "Test your network to confirm, or try another Wi-Fi band.")
        case "network.degrade.rough":
            let loss = v("loss").flatMap(Double.init).flatMap { $0 >= 1 ? " and \(v("loss")!)% of data is lost" : nil } ?? ""
            return t("This network is slow", v("rtt").map { "\($0) ms on \(net)" } ?? net, what: "Replies on \(net) have taken about \(v("rtt") ?? "?") ms since you joined\(loss). Nothing is getting worse.",
                     matters: "Video calls may lag and pages may start slowly. Downloads can still be fast.", "To see more", fix: "Test your network for the full picture.", note: "Always ignore covers this network. You can undo it in Settings.")
        case "network.degrade.dns":
            return t("Site lookups are slow", change(), what: "The server that turns site names into addresses is slower than usual. \(change()).",
                     matters: "Every new site waits for it, so browsing feels slow.", "To fix it", fix: "Test your network to time it. Switching to 1.1.1.1 or 9.9.9.9 usually helps.")

        // MARK: This Mac
        case "thermal.serious", "thermal.critical":
            let critical = g.key.hasSuffix("critical"), source = AlertWords.heat(c)
            return t(critical ? "Mac is overheating" : "Mac is running hot", source ?? "Slowing down to cool off", critical ? "Your Mac is overheating" : "Your Mac is running hot",
                     what: (critical ? "The heat is critical. macOS is slowing this Mac a lot to protect it." : "This Mac is hot. It is starting to slow down to cool off.") + (source.map { " \($0)." } ?? ""),
                     matters: critical ? "Yes. It stays slow until it cools." : "It can. The Mac is slower until it cools.", "To cool it down",
                     fix: critical ? "Quit heavy apps now, unplug hot accessories and move somewhere cooler if you can." : "Close heavy apps you are not using, or give it a minute.")
        case "engine.neural":
            return t("Neural Engine is busy", v("mins").map { "For \($0) minutes" } ?? "In the background", "The Neural Engine is busy in the background",
                     what: "It has been working for \(v("mins") ?? "several") minutes\(v("watts").map { " (\($0))" } ?? "") while the CPU is quiet.",
                     matters: "Usually not. Photos, Spotlight and Apple Intelligence do this. It can make an idle Mac feel warm.", "If it never stops", fix: "Look in Processes for photoanalysisd or mediaanalysisd.")
        case "cpu.sustained.watch", "cpu.sustained.issue":
            let top = v("topProcess"), full = g.key.hasSuffix("issue"), pct = v("pct").map { "\($0)%" } ?? "a high level"
            return t(full ? "CPU is at its limit" : "CPU is busy", [v("pct").map { "\($0)%" }, top.map { "mostly \($0)" }].compactMap { $0 }.joined(separator: ", ").nonEmpty ?? since,
                     what: "The CPU has been at \(pct) for \(full ? "the last minute" : "about 30 seconds")." + (top.map { " \($0) is using the most." } ?? ""),
                     matters: full ? "Everything may feel slow until it settles." : "Not if you are running something heavy, such as a build. Otherwise something may be stuck.", fix: full ? "Open Processes and quit the busiest app if you do not know it." : "Open Processes to see what is using it.")
        case "memory.warn", "memory.critical":
            let full = g.key.hasSuffix("critical"), use = v("used").flatMap { u in v("total").map { "\(u) of \($0) GB in use" } }
            return t(full ? "Memory is almost full" : "Memory is running low", use ?? since,
                     what: (full ? "This Mac is almost out of memory." : "This Mac is running low on memory.") + (use.map { " \($0)." } ?? "") + (v("topProcess").map { " \($0) is using the most." } ?? ""),
                     matters: full ? "Yes. Apps can become very slow." : "Apps may feel slow.", fix: full ? "Quit heavy apps now, such as browsers, Xcode or video editors." : "Quit apps you are not using. Browser tabs often use the most.")
        case "swap.heavy", "swap.severe":
            let full = g.key.hasSuffix("severe")
            return t(full ? "Using disk as memory" : "Memory is spilling to disk", v("used").map { "\($0) on disk" } ?? since,
                     what: "This Mac is out of free memory, so \(v("used") ?? "some") of it is kept on disk.", matters: full ? "Yes. The disk is much slower than memory, so everything slows down." : "Apps may feel slow and the battery drains faster.",
                     fix: full ? "Quit your heaviest apps. Restart the Mac if it does not improve." : "Close apps you do not need.")
        case "battery.low", "battery.critical":
            let low = g.key == "battery.low", pct = v("pct").map { "\($0)%" } ?? (low ? "Under 20%" : "Under 10%")
            let left = v("timeRemaining").map { ", about \($0) left" } ?? ""
            return t(low ? "Battery is low" : "Battery is almost empty", pct + left, what: "The battery is at \(AlertWords.lowerFirst(pct))\(left).",
                     matters: low ? nil : "Yes. The Mac will sleep soon.", fix: low ? "Plug in within the next 10 to 15 minutes." : "Plug in now. Save your work first.")
        case "battery.charger", "battery.chargerCritical":
            let bad = g.key == "battery.chargerCritical", pct = v("pct").map { "\($0)%" }, minutes = v("left").flatMap(Int.init)
            let left = minutes.map { ", about \(AlertWords.length(Double($0) * 60)) left" } ?? "", more = "This Mac is using more power than its charger can give, so the battery"
            let start = AlertWords.moment(lead.startedAt, now: now, calendar: calendar, inSentence: true), from = v("from")
            let size = v("advice").map { "\($0) W" }
            if bad {
                let sub = (pct ?? "Under 10%") + left
                return t("Battery is almost empty", sub, what: more + " is still running down." + (from.map { "It was at \($0)% \(calendar.isDate(lead.startedAt, inSameDayAs: now) ? "at " + start : AlertWords.moment(lead.startedAt, now: now, calendar: calendar, at: true))." }.map { " " + $0 } ?? ""),
                         matters: "Yes. The Mac will go to sleep \(minutes.map { "in about " + ($0 < 60 ? "\($0) minute\($0 == 1 ? "" : "s")" : AlertWords.length(Double($0) * 60)) } ?? "soon"), even though it is plugged in.",
                         fix: "Save your work first, then pause or quit your busiest apps." + (size.map { " A charger of \($0) or more would stop this." } ?? ""),
                         when: sub + ", and plugged in", note: "This clears by itself once the battery starts rising.")
            }
            let falling = pct.map { "\($0) and falling" } ?? "The battery is falling"
            return t("Your charger can't keep up", falling, what: more + " makes up the rest." + (from.flatMap { a in pct.map { " It has gone from \(a)% to \($0) since \(start)." } } ?? ""),
                     matters: "Yes, if you keep working like this. The battery will \(minutes.map { "be empty in about \(AlertWords.length(Double($0) * 60))" } ?? "run out"), even though the Mac is plugged in.",
                     fix: (size.map { "Use a charger of \($0) or more. If yours is already that big, try" } ?? "Try") + " another cable, or plug \(size == nil ? "the charger" : "it") straight into the Mac and not through a hub. Until then, pause your busiest apps.",
                     when: falling + left, note: "Dismiss clears this. Pulse tells you again if the battery reaches 10%.")
        case "battery.serviceNeeded", "battery.health":
            let health = v("health")
            return t("Battery is wearing out", health.map { "\($0)% of its original capacity" } ?? v("condition") ?? "Check its health",
                     what: health.map { "The battery holds about \($0)% of what it did when new\(v("cycles").map { ", after \($0) charge cycles" } ?? "")." } ?? "macOS reports the battery condition as \(v("condition") ?? "worn").",
                     matters: "It is not urgent. The Mac runs for less time, and may turn off suddenly under load.", fix: "See Battery Health in Battery settings, and plan a visit to Apple.")
        case "disk.low", "disk.critical":
            let full = g.key.hasSuffix("critical"), free = v("freeGB").map { "\($0) GB free" }
            return t(full ? "Disk is almost full" : "Disk is getting full", free ?? since, what: "This disk has \(free ?? "little space left")\(v("freePct").map { ", \($0)% of the total" } ?? "").",
                     matters: full ? "Yes. Apps can fail and updates may not install." : "It can. macOS needs free space for updates and memory.", "To free space", fix: "Empty the Trash, clear Downloads, or find big files in Storage settings.")
        case "event.diskFailing":
            return t("Disk may be failing", v("disk") ?? "The internal disk", what: "\(v("disk") ?? "The internal disk") reports that it is failing. This comes from the drive's own health check.",
                     matters: "Yes. You could lose your files.", fix: "Back up now, with Time Machine or another copy. Then have the drive checked or replaced.")
        case "event.panic":
            let at = AlertWords.moment(lead.evidenceAt ?? lead.startedAt, now: now, calendar: calendar)
            return t("Mac restarted by itself", at, "Your Mac restarted by itself", what: "macOS stopped working and had to restart.",
                     matters: "Once is worth noting. If it repeats, a driver, an accessory or the hardware may be at fault.", "If it happens again", fix: "Note what you were doing, and look for updates to macOS and your accessories.", when: at,
                     note: "Dismiss clears this. Pulse tells you again only if it happens again.")

        case "ai.newPlace":
            let ai = v("name") ?? "An AI", program = v("program") ?? ai, place = v("place") ?? "a new address"
            return t("\(program) is sending a lot", "To a new address, \(place)", program == ai ? "\(ai) is sending a lot to a new address" : "\(ai) started a program that is sending a lot to a new address",
                     what: "\(program) sent over \(v("sent") ?? "50 MB") to \(place) within 10 minutes.",
                     matters: "It might. No AI on this Mac has used that address before.",
                     fix: "See what started it on the AI activity page. If you do not expect it, quit \(program).", note: "Allow covers this address for every AI on this Mac. You can undo it in Settings.")
        case "ai.newTool":
            let ai = v("name") ?? "An AI", tool = v("tool") ?? "a tool", screen = v("screen") == "yes"
            return t("\(ai) added a tool", tool, "\(ai) added a tool, \(tool)", what: screen ? "\(ai) can now see and control the screen with it." : "\(ai) can use it from now on.",
                     matters: "Not if you added it. A tool can read or change whatever it is connected to.", fix: "If you do not know it, remove it in the settings of \(ai).", note: "Allow covers this tool for \(ai). You can undo it in Settings.")

        default:
            let copy = IncidentTemplates.render(lead)
            return t(AlertWords.plain(copy.title), IncidentTemplates.summary(templateKey: g.key, context: c).map(AlertWords.plain) ?? since, what: AlertWords.plain(copy.what), matters: copy.why.map(AlertWords.plain), fix: copy.action.map(AlertWords.plain))
        }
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
        let connected: String = switch live?.connections {
        case .count(let n, let flagged, let unchecked):
            n == 0 ? "Nothing right now" : "\(n) address\(n == 1 ? "" : "es")" + (flagged > 0 ? ", \(flagged) flagged" : unchecked > 0 ? ", not checked" : ", none flagged")
        case .failed: "Could not check"
        case nil: live == nil ? checking : live?.running == false ? "Not running now" : "Unknown"
        }
        switch g.key {
        case "security.unexpectedListener", "security.devServerExposed":
            return [f("Ports", v("port")), f("Made by", madeBy("No known developer")), f("Started by", started), f("Location", path.map(AlertWords.folder), full: path)].compactMap { $0 }
        case "security.impersonation":
            let opened: AlertFact? = if let by = v("runBy").map(AlertWords.startedBy) {
                f("Opened by", [by, live?.openedAt.map { AlertWords.moment($0, now: now, calendar: calendar, inSentence: true) }].compactMap { $0 }.joined(separator: ", "))
            } else { f("Opened", live?.openedAt.map { AlertWords.moment($0, now: now, calendar: calendar) } ?? (live == nil ? checking : "Unknown")) }
            return [f("Signed by", madeBy("Nobody")), f("Location", path.map(AlertWords.shortApp), full: path), opened, f("Connected to", connected)].compactMap { $0 }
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
}

// MARK: - Buttons

/// What a button under an alert does. The page carries it out.
enum AlertAct: Equatable { case quit, allow, dismiss, remind, ignoreMenu, showProcess, processes, battery, finder, connections, report, speedTest, networkSafety, ai, open(URL) }
struct AlertButton: Equatable, Identifiable {
    enum Look { case plain, main, danger }
    let act: AlertAct, label: String; var look = Look.plain
    var id: String { label }
    init(_ act: AlertAct, _ label: String, _ look: Look = .plain) { self.act = act; self.label = label; self.look = look }

    static func row(for g: AlertGroup, live: AlertLive?, hasReport: Bool = false) -> [AlertButton] {
        let running = live?.pid != nil, hasPath = g.context["path"]?.hasPrefix("/") == true
        let quit = AlertButton(.quit, "Quit it now", .danger), dismiss = AlertButton(.dismiss, "Dismiss"), remind = AlertButton(.remind, "Remind me in 1 hour"), ignore = AlertButton(.allow, "Always ignore")
        let show = AlertButton(.showProcess, "Show process")
        switch g.key {
        case "security.unexpectedListener", "security.devServerExposed":
            return [AlertButton(.allow, "Allow this app", .main), dismiss, remind, show]
        case "security.impersonation":
            return (running ? [quit] : []) + (hasPath ? [AlertButton(.finder, "Show in Finder")] : []) + (running ? [AlertButton(.connections, "See connections")] : []) + [AlertButton(.allow, "I trust this app")]
        case "security.suspectProcess", "security.unsignedApp":
            if g.isSerious { return (running ? [quit] : []) + [show, dismiss, AlertButton(.allow, "I trust this app")] }
            return [AlertButton(.showProcess, "Show process", .main), dismiss, AlertButton(.ignoreMenu, "Ignore")] + (running ? [AlertButton(.quit, "Quit it now")] : [])
        case "security.persistenceNew":
            return [AlertButton(.allow, g.incidents.count == 1 ? "Allow it" : "Allow all \(g.incidents.count)", .main), dismiss, remind] + (IncidentTemplates.loginItemsURL.map { [AlertButton(.open($0), "Open Login Items")] } ?? [])
        case "system.updatesPending":
            return (IncidentTemplates.softwareUpdateURL.map { [AlertButton(.open($0), "Open Software Update", .main)] } ?? []) + [AlertButton(.dismiss, "Not now"), remind, ignore]
        case "event.crash":
            return (hasReport ? [AlertButton(.report, "See report", .main)] : []) + [dismiss, remind, ignore]
        case "security.firewallOff":
            return (IncidentTemplates.firewallURL.map { [AlertButton(.open($0), "Open Firewall settings", .main)] } ?? []) + [dismiss, remind, AlertButton(.allow, "Leave it off")]
        case "battery.charger", "battery.chargerCritical":
            return [AlertButton(.battery, "See battery", .main), AlertButton(.processes, "Show busiest apps"), dismiss, remind]
        case "ai.newPlace", "ai.newTool":
            return [AlertButton(.ai, g.key == "ai.newTool" ? "See access" : "See AI activity", .main), AlertButton(.allow, "Allow"), dismiss, remind]
        default:
            var out: [AlertButton] = []
            if let url = IncidentTemplates.render(g.lead).actionURL {
                switch (url.scheme, url.host) {
                case ("mojopulse", "speedtest"): out.append(AlertButton(.speedTest, "Test my network", .main))
                case ("mojopulse", "networksafety"): out.append(AlertButton(.networkSafety, "Open Network Safety", .main))
                case ("mojopulse", _): out.append(g.context["name"] != nil ? AlertButton(.showProcess, "Show process", .main) : AlertButton(.processes, "Open Processes", .main))
                default: out.append(AlertButton(.open(url), AlertWords.settingsLabel(url), .main))
                }
            }
            out += [dismiss, remind, ignore]
            if running, g.context["name"] != nil { out.append(AlertButton(.quit, "Quit it now")) }
            return out
        }
    }
}

// MARK: - Small words

enum AlertWords {
    static func value(_ c: [String: String], _ k: String) -> String? { c[k]?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty }

    static func icon(_ category: IncidentCategory, _ key: String) -> String {
        switch key {
        case "network.lan.newDevice", "network.lan.gatewayMAC": return "laptopcomputer.and.iphone"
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
    /// "16 Dec", with the year only when it is not this one.
    static func day(_ d: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        format(calendar.isDate(d, equalTo: now, toGranularity: .year) ? "d MMM" : "d MMM yyyy", d, calendar)
    }
    static func weekday(_ d: Date, short: Bool = false, calendar: Calendar = .current) -> String { format(short ? "EEE" : "EEEE", d, calendar) }

    /// "Today, 9:10 PM", "Yesterday, 6:58 PM", "16 Dec, 9:10 PM". Inside a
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
