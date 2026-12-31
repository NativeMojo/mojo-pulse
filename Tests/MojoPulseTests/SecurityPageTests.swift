import Foundation
import Testing
@testable import MojoPulse

private func alert(_ key: String, _ signature: String, _ context: [String: String] = [:], _ severity: IncidentSeverity = .watch, detector: String = "", at: Double = 1_797_484_216) -> Incident {
    Incident(category: .security, severity: severity, detectorID: detector, templateKey: key, context: context, signature: signature, startedAt: Date(timeIntervalSince1970: at))
}
private func listener(_ name: String, _ signature: String, port: String, _ severity: IncidentSeverity = .watch) -> Incident {
    alert("security.unexpectedListener", signature, ["process": name, "path": "/x/\(name)", "port": port], severity, detector: "security.unexpectedListener")
}
private func good() -> SecuritySnapshot {
    var s = SecuritySnapshot.empty
    s.scanned = true; s.fileVault = .ok; s.sip = .ok; s.gatekeeper = .ok; s.firewall = .ok; s.autoLogin = .ok; s.guestAccount = .ok
    s.xprotect.automaticScans = true
    return s
}
private let nothingShared = SharingState(on: [:])
private func report(_ s: SecuritySnapshot, sharing: SharingState = nothingShared, _ incidents: [Incident] = [], allowed: Set<String> = []) -> SecurityReport {
    .make(s, sharing: sharing, incidents: incidents, allowed: allowed)
}
private func picture(_ s: SecuritySnapshot = good(), sharing: SharingState = nothingShared, _ incidents: [Incident] = [], allowed: Set<String> = [],
                     wifi: SecurityWiFi = .fine(name: "Home", how: "WPA3", router: true), updates: SecurityUpdates = .waiting(0)) -> SecurityPicture {
    .make(s, sharing: sharing, incidents: incidents, allowed: allowed, wifi: wifi, updates: updates)
}
private func fake(_ path: String = "/tmp/Google Chrome.app/Contents/MacOS/Google Chrome") -> Incident {
    alert("security.impersonation", "i", ["name": "Google Chrome", "brand": "Google Chrome", "path": path], .issue)
}

@Suite struct SecurityPageTests {
    @Test("All good says so")
    func allGood() {
        let r = report(good())
        #expect(r.passing.count == 8)
        #expect(r.review.isEmpty && r.protection.isEmpty && r.gaps.isEmpty && r.reference == nil)
    }

    @Test("A check macOS did not answer is a gap, never passing", arguments: [
        (\SecuritySnapshot.fileVault, SecurityRead.fileVault, "filevault"), (\.sip, .sip, "sip"), (\.gatekeeper, .gatekeeper, "gatekeeper"),
        (\.firewall, .firewall, "firewall"), (\.autoLogin, .autoLogin, "autologin"), (\.guestAccount, .guestAccount, "guest"),
    ] as [(WritableKeyPath<SecuritySnapshot, PostureState> & Sendable, SecurityRead, String)])
    func unread(_ c: (WritableKeyPath<SecuritySnapshot, PostureState> & Sendable, SecurityRead, String)) {
        var never = good(); never[keyPath: c.0] = .unknown
        // Fine an hour ago, unanswered now: the old answer is not today's.
        var older = good(); older.unread = [c.1]
        for r in [report(never), report(older)] {
            #expect(r.gaps.map(\.id) == [c.2])
            #expect(!r.passing.contains { $0.id == c.2 })
            #expect(r.passing.count == 7)
        }
    }

    @Test("A problem stays a problem when the next read fails")
    func problemKept() {
        var s = good(); s.firewall = .problem; s.unread = [.firewall]
        let r = report(s)
        #expect(r.protection.map(\.title) == ["Firewall is off"])
        #expect(r.gaps.isEmpty)
    }

    @Test("Lists that could not be read are named")
    func unreadLists() {
        var s = good(); s.unread = [.listeners, .apps, .startup]
        #expect(report(s).gaps.map(\.id) == ["listeners", "apps", "startup"])
    }

    @Test("Sharing is only clear when every port could be seen")
    func sharing() {
        #expect(report(good(), sharing: SharingState(on: nil)).gaps.map(\.id) == ["sharing"])
        let waiting = report(good(), sharing: SharingState(on: nil, waiting: true))
        #expect(waiting.gaps.isEmpty && !waiting.passing.contains { $0.id == "sharing" })
        let on = report(good(), sharing: SharingState(on: ["Screen sharing": [5900]]))
        #expect(on.protection.map(\.title) == ["Screen sharing is on"])
        #expect(on.protection[0].buttons.first?.action == .allow(["security:exposed:5900"]))
        // Found by the scan while the page's own read failed.
        var s = good(); s.exposedServices = [ExposedService(name: "Remote Login (SSH)", port: 22)]
        #expect(report(s, sharing: SharingState(on: nil)).protection.map(\.title) == ["Remote login is on"])
    }

    @Test("Something left off on purpose stays visible but is not counted")
    func leftOff() {
        var s = good(); s.firewall = .problem
        #expect(report(s).protection.filter(\.counts).count == 1)
        let r = report(s, allowed: ["security:firewall:off"])
        #expect(r.protection.filter(\.counts).isEmpty && r.passing.count == 7)
        #expect(r.protection.count == 1 && r.protection[0].tone == .neutral && r.protection[0].buttons.count == 1)
    }

    @Test("Malware: a finished clean scan, scans on, scans off, no answer")
    func malware() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func make(_ change: (inout XProtectStatus) -> Void) -> SecurityReport {
            var s = good(); s.xprotect = .unknown; change(&s.xprotect)
            return .make(s, sharing: nothingShared, incidents: [], allowed: [], now: now)
        }
        #expect(make { $0.automaticScans = true }.passing.last?.label == "Malware protection is on")
        #expect(make { $0.automaticScans = false }.protection.map(\.id) == ["malware"])
        #expect(make { _ in }.gaps.map(\.id) == ["malware"])
    }

    @Test("One row per app, with its ports counted and every alert allowed at once")
    func listeners() {
        let r = report(good(), [listener("livekit-server", "a", port: "52685"), listener("livekit-server", "b", port: "52688, 52754"), listener("other", "c", port: "80")])
        #expect(r.review.map(\.title) == ["livekit-server is open to your network", "other is open to your network"])
        #expect(r.review[0].text == "3 ports, first seen Dec 16" || r.review[0].text == "3 ports, first seen Dec 17")   // by time zone
        #expect(r.review[0].buttons[0].action == .allow(["a", "b"]))
        #expect(SecurityReport.portCount("5173, 8080, 9000 +4") == 7)
        #expect(SecurityReport.portCount("") == 0)
    }

    @Test("Startup items share one row, known names first")
    func startup() {
        let labels = ["com.example.kiosk-renewal", "sh.brew.redis", "sh.brew.postgresql@17", "com.example.job-observer.501"]
        let r = report(good(), labels.map { alert("security.persistenceNew", $0, ["name": $0]) })
        #expect(r.review.map(\.title) == ["4 new startup items"])
        #expect(r.review[0].text == "Redis, PostgreSQL and 2 more")
        #expect(r.review[0].buttons[0].action == .allow(labels))
        #expect(SecurityReport.startupName("com.example.job-observer.501") == "job-observer")
        #expect(SecurityReport.startupName("com.docker.helper") == "Docker")
        #expect(SecurityReport.startupName("thing") == "thing")
    }

    @Test("Serious alerts come first and must be opened before they can be allowed")
    func serious() {
        let r = report(good(), [listener("x", "a", port: "80"), alert("security.impersonation", "i", ["name": "Google Chrome", "brand": "Google Chrome"], .issue)])
        #expect(r.review.map(\.title) == ["This is not the real Google Chrome", "x is open to your network"])
        #expect(r.review[0].tone == .serious && r.review[0].buttons.map(\.label) == ["Review"])
    }

    @Test("Alerts this page shows elsewhere are not repeated")
    func noRepeats() {
        let r = report(good(), [alert("security.firewallOff", "security:firewall:off"), alert("system.updatesPending", "u")])
        #expect(r.review.isEmpty)
    }

    @Test("Nothing on the page uses an em dash")
    func plain() {
        var s = good(); s.firewall = .problem; s.sip = .problem; s.unread = Set(SecurityRead.allCases)
        let r = report(s, sharing: SharingState(on: nil), [alert("security.riskyNetwork.arp", "n", ["ssid": "Cafe"], .issue), alert("security.insecureWifi", "w", ["ssid": "Cafe"])])
        let words = r.review.flatMap { [$0.title, $0.text] } + r.protection.flatMap { [$0.title, $0.text] } + r.gaps.flatMap { [$0.title, $0.text] }
        #expect(!words.contains { $0.contains("\u{2014}") || $0.isEmpty })
    }

    @Test("A scan says which of its readings failed")
    func rawUnread() {
        let raw = RawSecurityScan(fileVault: .unknown, sip: .ok, gatekeeper: .ok, firewall: .problem, autoLogin: .ok, guestAccount: .ok,
                                  listeners: nil, trust: TrustScanResult(), persistence: [:], xprotect: nil)
        #expect(raw.unread.isSuperset(of: [.fileVault, .listeners]) && !raw.unread.contains(.firewall) && !raw.unread.contains(.apps))
    }
}

@Suite struct SecurityPictureTests {
    typealias Kind = SecurityPicture.Answer.Kind

    @Test("Thirteen protections in four layers, each once")
    func layers() {
        #expect(SecurityLayer.allCases.map(\.parts.count) == [4, 4, 2, 3])
        #expect(Set(SecurityLayer.allCases.flatMap(\.parts)) == Set(SecurityPart.allCases))
        #expect(SecurityPart.fake.layer == .apps && SecurityPart.guest.layer == .files)
    }

    @Test("All in place")
    func good13() {
        let p = picture()
        #expect(p.answer == .init(kind: .good, title: "Your Mac is well protected", text: "All 13 protections are in place, and Pulse found nothing unusual running."))
        #expect(p.fixes.isEmpty && p.unread == 0 && p.parts.allSatisfy { $0.state == .fine })
        #expect(SecurityLayer.allCases.allSatisfy { p.status($0) == "All in place" && p.state($0) == .fine })
        #expect(p.parts(.network).map(\.label) == ["Firewall on", "Private Wi-Fi", "Nothing shared", "No open ports to review"])
    }

    @Test("One gap, as drawn")
    func gap() {
        var s = good(); s.firewall = .problem
        let p = picture(s)
        #expect(p.answer == .init(kind: .gap, title: "Well protected, with one gap", text: "12 of 13 protections are in place. If something gets past the network, macOS still checks every new app before it runs."))
        #expect(p.fixes[0].card.todo == "Turn on the firewall")
        #expect(p.fixes[0].card.buttons == [.init(label: "Open Firewall settings", action: .settings(IncidentTemplates.firewallURL), look: .main), .init(label: "Leave it off", action: .allow(["security:firewall:off"]))])
        #expect(p.status(.network) == "Firewall is off" && p.state(.network) == .off && p.status(.apps) == "All in place")
        #expect(p.summary(.network) == "The first layer. It keeps other devices out. 3 of its 4 parts are in place.")
        #expect(p.rows(.network).map(\.title) == ["Firewall is off", "Wi-Fi is private", "Nothing is shared", "No open ports to review"])
        #expect(p.rows(.network)[0].text == "Blocks other devices from reaching apps on this Mac" && p.rows(.network)[0].buttons.map(\.look) == [.main])
        #expect(p.rows(.network)[1].text == "\u{201C}Home\u{201D} uses WPA3, and nobody is posing as the router")
    }

    @Test("It never promises what the next layer cannot do")
    func behind() {
        var s = good(); s.firewall = .problem; s.gatekeeper = .problem
        #expect(!picture(s).answer.text.contains("still checks"))
        // Gatekeeper left off on purpose is no help either.
        #expect(picture(s, allowed: ["security:gatekeeper:off"]).answer.text == "11 of 13 protections are in place.")
    }

    @Test("A fake app is the answer, with a way to stop it")
    func fakeApp() {
        var s = good(); s.firewall = .problem
        let p = picture(s, [listener("x", "a", port: "80"), fake(NSHomeDirectory() + "/Downloads/Google Chrome.app/Contents/MacOS/Google Chrome")])
        #expect(p.answer.kind == .serious && p.answer.title == "Act now: a fake app is running")
        #expect(p.answer.text == "It uses the name Google Chrome, but Google did not sign it. It runs from your Downloads folder.")
        #expect(p.fixes[0].card.buttons.map(\.label) == ["Quit it now", "Show in Finder", "See what it is"] && p.fixes[0].card.buttons[0] == .init(label: "Quit it now", action: .quit("i"), look: .danger))
        #expect(p.fixes.map(\.card.part) == [.fake, .firewall, .ports])
        #expect(p.state(.apps) == .serious && p.status(.apps) == "A fake app is running" && p.status(.network) == "2 things to fix")
        // No exact path, nothing to show.
        #expect(picture(good(), [alert("security.impersonation", "i", ["name": "Slack", "brand": "Slack"], .issue)]).fixes[0].card.buttons.map(\.label) == ["Quit it now", "See what it is"])
    }

    @Test("Two and three things to fix")
    func several() {
        var s = good(); s.firewall = .problem; s.fileVault = .problem
        #expect(picture(s).answer.title == "Well protected, with two gaps")
        #expect(picture(s).answer.text == "11 of 13 protections are in place. Start with this one. The other one is below.")
        #expect(picture(good(), [alert("security.persistenceNew", "a", ["name": "a.b.redis"])]).answer.title == "Well protected, with one thing to check")
        s.guestAccount = .problem
        #expect(picture(s).answer.title == "Three gaps")
        #expect(picture(s, [listener("x", "a", port: "80")]).answer.title == "Four things to check")
    }

    @Test("With any check missing it never says well protected", arguments: SecurityPart.allCases)
    func neverPraised(_ part: SecurityPart) {
        var s = good(), sharing = nothingShared, wifi = SecurityWiFi.fine(name: "Home", how: "WPA3", router: true), updates = SecurityUpdates.waiting(0)
        switch part {
        case .firewall: s.firewall = .unknown; case .gatekeeper: s.gatekeeper = .unknown; case .sip: s.sip = .unknown; case .filevault: s.fileVault = .unknown
        case .autologin: s.autoLogin = .unknown; case .guest: s.guestAccount = .unknown; case .malware: s.xprotect = .unknown
        case .ports: s.unread = [.listeners]; case .fake: s.unread = [.apps]; case .startup: s.unread = [.startup]
        case .sharing: sharing = SharingState(on: nil); case .wifi: wifi = .unread("no"); case .updates: updates = .unread
        }
        let p = picture(s, sharing: sharing, wifi: wifi, updates: updates)
        #expect(p.parts.filter { $0.state == .unread }.map(\.kind) == [part])
        #expect(p.answer.title == "No problems found, but 1 check could not run")
        #expect(p.answer.text == "12 of 13 protections are in place. macOS did not answer about the other one, so Pulse will not call this Mac safe yet.")
        #expect(p.unanswered.count == 1 && p.unanswered[0].tone == nil && p.unanswered[0].buttons == [.init(label: "Try again", action: .again)] && !p.unanswered[0].text.isEmpty)
        #expect(p.status(part.layer) == "1 not checked")
        // The same with something to fix, and with something left off.
        if part != .firewall {
            s.firewall = .problem
            let more = picture(s, sharing: sharing, wifi: wifi, updates: updates), left = picture(s, sharing: sharing, allowed: ["security:firewall:off"], wifi: wifi, updates: updates)
            #expect(more.answer.title == "One gap, and 1 check could not run" && !left.answer.title.contains("ell protected"))
        }
    }

    @Test("Two checks missing, most of them, and all of them")
    func unread() {
        var s = good(); s.gatekeeper = .unknown
        let two = picture(s, wifi: .unread("no"))
        #expect(two.answer == .init(kind: .unread, title: "No problems found, but 2 checks could not run", text: "11 of 13 protections are in place. macOS did not answer about the other two, so Pulse will not call this Mac safe yet."))
        #expect(two.parts.filter { $0.state == .unread }.map(\.label) == ["Wi-Fi: no answer", "App checks: no answer"])
        s = good(); s.unread = Set(SecurityRead.allCases)
        #expect(picture(s).answer.title == "Most checks could not run")
        s = .empty; s.scanned = true; s.unread = Set(SecurityRead.allCases)
        let none = picture(s, sharing: SharingState(on: nil), wifi: .unread("no"), updates: .unread)
        #expect(none.unread == 13 && none.answer.title == "The checks could not run" && !none.answer.text.contains("in place"))
    }

    @Test("The first check, and the parts that take longer")
    func waiting() {
        let first = picture(.empty)
        #expect(first.isFirst && first.answer == .init(kind: .checking, title: "Checking your Mac", text: "This takes a few seconds the first time."))
        #expect(first.parts.count == 13 && first.parts.allSatisfy { $0.state == .checking })
        let some = picture(sharing: SharingState(on: nil, waiting: true), wifi: .checking, updates: .checking)
        #expect(some.answer == .init(kind: .checking, title: "Checking your Mac", text: "10 of 13 protections are in place so far."))
        #expect(some.parts.filter { $0.state == .checking }.map(\.label) == ["Checking Wi-Fi", "Checking sharing", "Checking updates"])
        #expect(some.status(.network) == "Checking")
        var s = good(); s.firewall = .problem
        #expect(picture(s, wifi: .checking).answer.title == "One gap so far")
    }

    @Test("Left off on purpose is not a gap, and not praised when it matters most")
    func leftOff() {
        var s = good(); s.firewall = .problem
        let p = picture(s, allowed: ["security:firewall:off"])
        #expect(p.fixes.isEmpty && p.answer.title == "Your Mac is well protected" && p.answer.text == "12 of 13 protections are in place. The other one is how you chose to leave it.")
        #expect(p.status(.network) == "1 off by your choice" && p.state(.network) == .fine && p.parts(.network)[0].state == .byChoice)
        #expect(p.rows(.network)[0].tone == .neutral && p.rows(.network)[0].text.hasSuffix("You chose to leave it off."))
        s = good(); s.sip = .problem
        #expect(picture(s, allowed: ["security:sip:off"]).answer.title == "Nothing new to fix")
        #expect(picture(allowed: ["w"], wifi: .open(name: "Cafe", how: "Open", signature: "w")).answer.title == "Nothing new to fix")
    }

    @Test("Wi-Fi speaks for itself only when there is no alert about it")
    func wifi() {
        let open = SecurityWiFi.open(name: "Cafe", how: "Open", signature: "w")
        #expect(picture(wifi: open).fixes.map(\.title) == ["\u{201C}Cafe\u{201D} is not secure"])
        #expect(picture(good(), [alert("security.insecureWifi", "w", ["ssid": "Cafe"])], wifi: open).fixes.map(\.id) == ["w"])
        let bad = picture(wifi: .risky(name: "Cafe", .arp, trusted: false))
        #expect(bad.answer.title == "Act now: do not trust this network" && bad.status(.network) == "Network is not safe")
        #expect(picture(wifi: .risky(name: "Cafe", .arp, trusted: true)).fixes.isEmpty)
        #expect(picture(wifi: .none).rows(.network)[1].title == "This Mac is not on Wi-Fi")
        #expect(picture(wifi: .vpn(name: "Cafe")).rows(.network)[1].title == "Your VPN keeps this Wi-Fi private")
    }

    @Test("Updates waiting, and not being told about them")
    func updates() {
        let p = picture(updates: .waiting(2))
        #expect(p.fixes.map(\.title) == ["2 updates are waiting"] && p.status(.macOS) == "2 updates waiting" && p.fixes[0].card.todo == "Install the 2 waiting updates")
        #expect(picture(updates: .waiting(1)).parts(.macOS)[1].label == "1 update waiting")
        let settled = picture(allowed: ["system:updates:pending"], updates: .waiting(1))
        #expect(settled.fixes.isEmpty && settled.parts(.macOS)[1].state == .byChoice)
    }

    @Test("Open apps say if you allowed them")
    func listenersAllowed() {
        var s = good(); s.unexpectedListeners = [80, 81].map { ListenerItem(process: "server", port: $0, path: "/x/server") }
        #expect(picture(s).rows(.network)[3].title == "1 app is open to others")
        let key = "security:listeners:\(djb2(ToolIdentity.listenerKey(process: "server", path: "/x/server", command: nil, scriptPath: nil)))"
        let row = picture(s, allowed: [key]).rows(.network)[3]
        #expect(row.title == "1 app is open to others, which you allowed" && row.text == "server, on 2 ports")
    }

    @Test("Several things in one place share its label")
    func shared() {
        let p = picture(good(), sharing: SharingState(on: ["Screen sharing": [5900], "Remote login": [22]]), [listener("a", "a", port: "1"), listener("b", "b", port: "2")])
        #expect(p.parts(.network).map(\.label) == ["Firewall on", "Private Wi-Fi", "2 features shared", "2 apps open to others"])
        #expect(p.rows(.network).count == 6)
    }

    @Test("Nothing the old page could do is gone")
    func kept() {
        var s = good(); s.firewall = .problem; s.guestAccount = .problem; s.xprotect.automaticScans = false; s.unread = [.sip]; s.sip = .unknown
        let p = picture(s, [listener("x", "a", port: "80"), alert("security.persistenceNew", "p", ["name": "a.b.redis"]), alert("security.unsignedApp", "u", ["name": "tool"]), alert("security.xprotectDetection", "x", [:], .issue)])
        let old = report(s, [listener("x", "a", port: "80"), alert("security.persistenceNew", "p", ["name": "a.b.redis"]), alert("security.unsignedApp", "u", ["name": "tool"]), alert("security.xprotectDetection", "x", [:], .issue)])
        // Everything to fix is in the big card or a row, and every row keeps its buttons.
        #expect(Set(p.fixes.map(\.id)) == Set((old.review + old.protection).map(\.id)))
        for f in p.fixes { #expect(!f.card.todo.isEmpty && !f.card.why.isEmpty && !f.card.label.isEmpty && !f.card.buttons.isEmpty && !f.buttons.isEmpty) }
        for f in p.fixes where f.tone == .serious { #expect(!f.card.headline.isEmpty && !f.card.lead.isEmpty) }
        for f in p.fixes where f.tone != .serious { #expect(f.buttons.allSatisfy { b in f.card.buttons.contains { $0.action == b.action } }) }
        #expect(p.unanswered.map(\.title) == ["Integrity: no answer"])
    }

    @Test("When it was checked")
    func checked() {
        let now = Date(timeIntervalSince1970: 1_800_000_000), before = now.addingTimeInterval(-125)
        #expect(SecurityPicture.checked(nil, .empty, now: now) == "First check")
        #expect(SecurityPicture.checked(before, good(), now: now) == "Checked 2 minutes ago")
        var s = good(); s.unread = [.sip]
        #expect(SecurityPicture.checked(before, s, now: now) == "Last full check 2 minutes ago")
        #expect(SecurityPicture.checked(nil, s, now: now) == "Some checks could not run")
    }

    @Test("Plain words everywhere")
    func plain() {
        var s = good(); s.firewall = .problem; s.sip = .problem; s.gatekeeper = .problem; s.fileVault = .problem; s.autoLogin = .problem; s.guestAccount = .problem; s.xprotect.automaticScans = false
        let all = ["addons.bad", "addons.keys", "addons.maybe", "addons.address", "addons.program", "addons.skill", "addons.start", "around.stranger", "around.copy", "around.camera", "around.tracker", "around.input", "around.popups", "apps.maker", "apps.hidden", "apps.person", "security.riskyNetwork.arp", "security.insecureWifi", "security.suspectProcess", "security.unsignedApp", "security.connFlagged", "security.xprotectDetection", "network.lan.gatewayMAC", "ai.newPlace", "ai.newTool", "security.persistenceNew", "security.devServerExposed"]
        for level in [IncidentSeverity.watch, .issue] {
            let p = picture(s, sharing: SharingState(on: ["Screen sharing": [5900]]), all.map { alert($0, $0, ["ssid": "Cafe", "name": "thing", "tool": "x"], level) } + [fake()], wifi: .open(name: nil, how: "Open", signature: "w"), updates: .waiting(1))
            let words = p.fixes.flatMap { [$0.title, $0.card.todo, $0.card.why, $0.card.label, $0.card.headline, $0.card.lead] } + SecurityLayer.allCases.flatMap { l in [p.summary(l), p.status(l)] + p.rows(l).flatMap { [$0.title, $0.text] } } + [p.answer.title, p.answer.text]
            #expect(!words.contains { $0.contains("\u{2014}") || $0.contains("nil") || $0.contains("..") })
            let odd = p.fixes.filter { $0.card.todo.isEmpty || $0.card.why.isEmpty || $0.card.label.count > 24 }.map { "\($0.title): \($0.card.todo) / \($0.card.why) / \($0.card.label)" }; #expect(odd.isEmpty, "\(odd)")
        }
    }

    @Test("A heading breaks into even lines without needing one more")
    func balanced() {
        let wide = SecurityPicture.balanced("Well protected, with one gap", in: 328)
        #expect(wide < 260 && wide > 150)
        #expect(SecurityPicture.balanced("Network", in: 328) == 328)
    }
}

@Suite struct SecurityWiFiTests {
    private func report(_ ssid: String?, onWiFi: Bool = true, _ checks: [(SafetyCheck.Kind, SafetyStatus)] = [(.arp, .pass)]) -> NetworkSafetyReport {
        NetworkSafetyReport(ssid: ssid, onWiFi: onWiFi, verdict: .safe, headline: "", checks: checks.map { SafetyCheck(kind: $0.0, title: "", detail: "", status: $0.1) })
    }
    private func wifi(_ ssid: String?, _ security: WiFiSecurity = .wpa3, vpn: VPNUse = .none, link: Bool = true) -> WiFiSnapshot {
        WiFiSnapshot(interfaceName: "en0", ssid: ssid, security: security, rssi: link ? -50 : nil, vpn: vpn, vpnInterface: nil)
    }

    @Test("Private, and why")
    func fine() {
        #expect(SecurityWiFi.make(report("Home"), now: wifi("Home"), trusted: false) == .fine(name: "Home", how: "WPA3", router: true))
        // The router could not be seen: not private until it is, unless a VPN hides everything anyway.
        guard case .unread = SecurityWiFi.make(report("Home", [(.arp, .info)]), now: wifi("Home"), trusted: false) else { Issue.record("should be unread"); return }
        #expect(SecurityWiFi.make(report("Home", [(.arp, .info)]), now: wifi("Home", vpn: .web), trusted: false) == .fine(name: "Home", how: "WPA3", router: false))
    }

    @Test("A report on another network, or none yet, says nothing")
    func stale() {
        #expect(SecurityWiFi.make(nil, now: wifi("Home"), trusted: false) == .checking)
        #expect(SecurityWiFi.make(report("Cafe"), now: wifi("Home"), trusted: false) == .checking)
        #expect(SecurityWiFi.make(report("Home"), now: wifi(nil, link: false), trusted: false) == .checking)
    }

    @Test("Open Wi-Fi, a VPN over it, an attack, and no Wi-Fi")
    func others() {
        #expect(SecurityWiFi.make(report("Cafe"), now: wifi("Cafe", .none), trusted: false) == .open(name: "Cafe", how: WiFiSecurity.none.label, signature: "security:insecureWifi:Cafe:\(WiFiSecurity.none.rawValue)"))
        #expect(SecurityWiFi.make(report("Cafe"), now: wifi("Cafe", .none, vpn: .web), trusted: false) == .vpn(name: "Cafe"))
        #expect(SecurityWiFi.make(report("Cafe", [(.arp, .fail)]), now: wifi("Cafe"), trusted: true) == .risky(name: "Cafe", .arp, trusted: true))
        #expect(SecurityWiFi.make(report(nil, onWiFi: false), now: wifi(nil, link: false), trusted: false) == .none)
    }
}

@Suite struct SecurityRecordTests {
    private static let calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
    /// 24 December 2026, 14:06.
    private let now = Date(timeIntervalSince1970: 1_798_121_160)
    private func row(_ key: String, _ days: Double, _ severity: IncidentSeverity = .watch, _ context: [String: String] = [:], signature: String? = nil, category: IncidentCategory = .security, open: Bool = false) -> IncidentRecord {
        let at = now.addingTimeInterval(-days * 86_400)
        return IncidentRecord(id: UUID(), signature: signature ?? key, category: category, severity: severity, detectorID: key, templateKey: key, startedAt: at, endedAt: open ? nil : at.addingTimeInterval(60), context: context)
    }
    private var old: IncidentRecord { row("network.offline", 90, category: .network) }
    private func make(_ rows: [IncidentRecord]?, allowed: Set<String> = []) -> SecurityRecord { .make(rows, allowed: allowed, now: now, calendar: Self.calendar) }

    @Test("Nothing happened")
    func quiet() {
        let r = make([old])
        #expect(r.title == "No serious security alert" && r.text == "No smaller one either" && r.days == Array(repeating: .quiet, count: 30))
    }

    @Test("One startup item, allowed")
    func allowed() {
        let r = make([row("security.persistenceNew", 4, signature: "s"), old], allowed: ["s"])
        #expect(r.text == "1 new startup item, which you allowed on Dec 20")
        #expect(r.days[25] == .watch && r.days.count { $0 == .watch } == 1)
        // Without that, Pulse does not know what was decided.
        #expect(make([row("security.persistenceNew", 4, signature: "s"), old]).text == "1 new startup item, on Dec 20")
        #expect(make([row("security.persistenceNew", 4, signature: "s", open: true), old], allowed: ["s"]).text == "1 new startup item, on Dec 20")
    }

    @Test("Serious ones come first, in red")
    func serious() {
        let r = make([row("security.impersonation", 0, .issue, ["brand": "Google Chrome"]), row("security.persistenceNew", 0), old])
        #expect(r.title == "1 serious alert, today" && r.text == "A fake Google Chrome, found at 2:06\u{202F}PM" || r.text == "A fake Google Chrome, found at 2:06 PM")
        #expect(r.days.last == .serious)
        #expect(make([row("security.impersonation", 0, .issue), row("security.xprotectDetection", 3, .issue), old]).title == "2 serious alerts, the last one today")
    }

    @Test("What was judged quiet, updates, other alerts and older ones do not count")
    func ignored() {
        #expect(make([row("security.persistenceNew", 2, .watch, ["quiet": "tool"]), row("system.updatesPending", 1), row("network.offline", 1, category: .network), row("security.impersonation", 31, .issue), old]).text == "No smaller one either")
    }

    @Test("The same thing coming back is one thing; different things are counted by kind")
    func counted() {
        #expect(make([row("security.persistenceNew", 2, signature: "s"), row("security.persistenceNew", 5, signature: "s"), old]).text == "1 new startup item, on Dec 22")
        #expect(make([row("security.persistenceNew", 2, signature: "s"), row("security.persistenceNew", 5, signature: "t"), old]).text == "2 new startup items, the last one on Dec 22")
        #expect(make([row("security.persistenceNew", 2, signature: "s"), row("security.persistenceNew", 5, signature: "t"), row("security.unexpectedListener", 3), old]).text == "3 smaller ones: 2 new startup items and 1 app open to your network")
    }

    @Test("A young record does not pass for thirty quiet days")
    func young() {
        let r = make([row("network.offline", 6, category: .network)])
        #expect(r.text == "No smaller one either. Pulse\u{2019}s record starts on Dec 18." && r.days.count { $0 == .unknown } == 23)
        #expect(make([]).text == "Pulse has not recorded anything yet")
    }

    @Test("A record that did not open says so")
    func failed() {
        let r = make(nil)
        #expect(r.failed && r.days.isEmpty && r.title == "The last 30 days could not be read")
    }
}
