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

@Suite struct SecurityPageTests {
    @Test("All good says so")
    func allGood() {
        let r = report(good())
        #expect(r.subtitle == "Nothing to review, 8 checks passing")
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
            #expect(r.subtitle == "7 passing, 1 not checked")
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
        #expect(report(s).subtitle == "1 to review, 7 checks passing")
        let r = report(s, allowed: ["security:firewall:off"])
        #expect(r.subtitle == "Nothing to review, 7 checks passing")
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
        #expect(r.review[0].text == "3 ports, first seen 16 Dec" || r.review[0].text == "3 ports, first seen 17 Dec")   // by time zone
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
        let words = r.review.flatMap { [$0.title, $0.text] } + r.protection.flatMap { [$0.title, $0.text] } + r.gaps.flatMap { [$0.title, $0.text] } + [r.subtitle]
        #expect(!words.contains { $0.contains("\u{2014}") || $0.isEmpty })
    }

    @Test("A scan says which of its readings failed")
    func rawUnread() {
        let raw = RawSecurityScan(fileVault: .unknown, sip: .ok, gatekeeper: .ok, firewall: .problem, autoLogin: .ok, guestAccount: .ok,
                                  listeners: nil, trust: TrustScanResult(), persistence: [:], xprotect: nil)
        #expect(raw.unread.isSuperset(of: [.fileVault, .listeners]) && !raw.unread.contains(.firewall) && !raw.unread.contains(.apps))
    }
}
