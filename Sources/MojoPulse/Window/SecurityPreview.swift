#if DEBUG
import Foundation

/// States of the three Security pages. The data here is made up.
@MainActor enum SecurityPreviews {
    static func apply(_ state: String, _ page: PulsePage, _ router: PulseRouter) async {
        // The pages read these when they are made, so make the page again.
        router.page = .settings; try? await Task.sleep(for: .milliseconds(200))
        SecurityPage.preview = nil; PortsPage.preview = nil; AppCheckFile.preview = nil
        switch page {
        case .security: SecurityPage.preview = security(state)
        case .ports: PortsPage.preview = ports(state)
        case .appCheck: appCheck(state, router)
        default: break
        }
        router.page = page
    }

    private static func incident(_ key: String, _ signature: String, _ context: [String: String], _ severity: IncidentSeverity = .watch, detector: String = "") -> Incident {
        Incident(category: .security, severity: severity, detectorID: detector, templateKey: key, context: context, signature: signature, startedAt: Date(timeIntervalSince1970: 1_797_484_216))
    }
    /// The drawn ones: gap, good, serious, unread, loading, layer. The rest are what else can happen.
    private static func security(_ state: String) -> SecurityPage.Sample? {
        guard !state.isEmpty else { return nil }
        let now = Date(), day = { (n: Double) in now.addingTimeInterval(-n * 86_400) }
        func past(_ key: String, _ days: Double, _ severity: IncidentSeverity = .watch, _ context: [String: String] = [:], cat: IncidentCategory = .security, signature: String? = nil) -> IncidentRecord {
            IncidentRecord(id: UUID(), signature: signature ?? key, category: cat, severity: severity, detectorID: key, templateKey: key, startedAt: day(days), endedAt: day(days).addingTimeInterval(600), context: context)
        }
        var s = SecuritySnapshot.empty
        if state == "loading" { return .init(snapshot: s, sharing: SharingState(on: nil, waiting: true)) }
        s.scanned = true; s.fileVault = .ok; s.sip = .ok; s.gatekeeper = .ok; s.firewall = .problem; s.autoLogin = .ok; s.guestAccount = .ok
        s.xprotect.automaticScans = true
        s.unrecognizedProcesses = ["node", "python3.12", "redis-server", "postgres", "livekit-server"].map { finding($0) } + (1...8).map { finding("tool-\($0)") }
        s.unexpectedListeners = [52685, 52688, 52754].map { ListenerItem(process: AlertPreviews.server, port: $0, path: "/x/\(AlertPreviews.server)") }
        var rows = [past("security.persistenceNew", 4, signature: "sh.brew.redis"), past("network.offline", 45, cat: .network)]
        var out = SecurityPage.Sample(snapshot: s, sharing: SharingState(on: [:]), allowed: ["sh.brew.redis", "security:listeners:\(djb2(ToolIdentity.listenerKey(process: AlertPreviews.server, path: "/x/\(AlertPreviews.server)", command: nil, scriptPath: nil)))"], checked: now.addingTimeInterval(-125))
        let fake = incident("security.impersonation", "i1", ["name": "Google Chrome", "brand": "Google Chrome", "path": NSHomeDirectory() + "/Downloads/Google Chrome.app/Contents/MacOS/Google Chrome"], .issue)
        let server = incident("security.unexpectedListener", "l1", ["process": AlertPreviews.server, "path": "/x/\(AlertPreviews.server)", "port": Film.on ? "8096" : "52685, 52688, 52754"], detector: "security.unexpectedListener")
        let startups = ["sh.brew.redis", "sh.brew.postgresql@17", "com.example.a", "com.example.b", "com.example.c", "com.example.d", "com.example.e"].map { incident("security.persistenceNew", $0, AlertPreviews.item($0, $0.hasPrefix("sh.brew.") ? "/opt/homebrew/opt/x/bin/x" : NSHomeDirectory() + "/bin/\($0)", .nobody)) }
        let odd = incident("security.suspectProcess", "i2", ["name": "a-very-long-tool-name-from-some-build-folder-that-goes-on-and-on-aarch64-apple-darwin", "reasons": "unsigned, running from your Downloads folder, first seen in the last day"])
        switch state {
        case "good", "clear": out.snapshot.firewall = .ok
        case "serious": out.incidents = [fake]; out.checked = now; rows.insert(past("security.impersonation", 0, .issue, ["brand": "Google Chrome"]), at: 0)
        case "unread": out.snapshot.firewall = .ok; out.snapshot.gatekeeper = .unknown; out.snapshot.unread = [.gatekeeper]; out.wifi = .unread("macOS did not say how this Wi-Fi is protected. Pulse will ask again soon.")
        case "why": out = security("unread")!; out.showsGaps = true; return out
        case "layer": out.layer = .network
        case "layer.apps": out.layer = .apps
        case "layer.macos": out.layer = .macOS
        case "layer.files": out.layer = .files
        case "allowed": out.allowed.insert("security:firewall:off")
        case "allowed.layer": out.allowed.insert("security:firewall:off"); out.layer = .network
        case "two": out.incidents = [server]; out.allowed = []
        case "startup": out.snapshot.firewall = .ok; out.allowed = []
            out.incidents = ["website", "team1", "team2", "team3"].map { incident("security.persistenceNew", $0, AlertPreviews.item("com.example.maestro.v4.\($0)", NSHomeDirectory() + "/.local/share/maestro/\($0)/run.py", by: "python3.14", .nobody, login: "python3.14")) }
        case "review": out.snapshot.firewall = .ok; out.incidents = startups; out.allowed = []
        case "checking": out.snapshot.firewall = .ok; out.sharing = SharingState(on: nil, waiting: true); out.wifi = .checking; out.record = nil
        case "gapunread": out.snapshot.fileVault = .unknown; out.snapshot.unread = [.fileVault]
        case "blind":
            out.snapshot = .empty; out.snapshot.scanned = true; out.snapshot.unread = Set(SecurityRead.allCases); out.sharing = SharingState(on: nil); out.wifi = .unread("macOS did not say how this Wi-Fi is protected. Pulse will ask again soon."); out.updates = .unread
            out.checked = nil; out.record = .make(nil, allowed: []); return out
        case "many", "many.apps", "many.network":
            out.snapshot.sip = .problem; out.sharing = SharingState(on: ["Screen sharing": [5900], "Remote login": [22]]); out.updates = .waiting(3)
            out.incidents = [server, fake, odd, incident("security.riskyNetwork.arp", "i3", ["ssid": "Cafe Guest"], .issue), incident("security.insecureWifi", "i4", ["ssid": "Cafe Guest"])] + startups
            out.layer = state == "many.apps" ? .apps : state == "many.network" ? .network : nil
            rows = [past("security.impersonation", 0, .issue, ["brand": "Google Chrome"]), past("security.riskyNetwork.arp", 3, .issue, ["ssid": "Cafe Guest"])] + (1...6).map { past("security.persistenceNew", Double($0) * 2.4, signature: "p\($0)") }
        case "off": out.off = true
        case "nohistory": out.record = .make(nil, allowed: []); return out
        case "newhistory": rows = [past("security.unexpectedListener", 2, signature: "a"), past("security.persistenceNew", 6, signature: "b")]
        default: break   // "gap", as drawn
        }
        if state != "checking" { out.record = .make(rows, allowed: out.allowed) }
        return out
    }
    private static func finding(_ name: String) -> TrustFinding {
        TrustFinding(key: name, name: name, path: "/opt/homebrew/bin/\(name)", bundleID: nil, signer: "Ad-hoc", signerShort: "Ad-hoc", teamID: nil, notarized: false, signals: [], hasNetwork: false, firstSeen: nil, ignoreKey: name, groupKey: name)
    }

    private static func port(_ name: String, _ port: Int, _ exposure: PortExposure, apple: Bool = false) -> OpenPort {
        OpenPort(process: name, pid: 1, port: port, address: exposure == .network ? "*" : "127.0.0.1", exposure: exposure, isAppleSystem: apple, path: nil)
    }
    private static func ports(_ state: String) -> OpenPortsModel? {
        guard !state.isEmpty else { return nil }
        let m = OpenPortsModel()
        let few = [port(AlertPreviews.server, Film.on ? 8096 : 52685, .network), port("rapportd", 51130, .network, apple: true), port("postgres", 5432, .loopback)]
        switch state {
        case "loading": break
        case "failed": m.show(nil)
        case "stale": m.show(PortReading(ports: few, complete: true)); m.show(nil)
        case "empty": m.show(PortReading(ports: [], complete: true))
        case "few": m.show(PortReading(ports: few + [port("launchd", 5900, .network, apple: true), port("node", 3000, .loopback), port("Figma", 44950, .loopback)], complete: true))
        case "partial": m.show(PortReading(ports: few, complete: false))
        case "many":
            m.show(PortReading(ports: few + [port("launchd", 22, .network, apple: true), port("launchd", 5900, .network, apple: true)]
                + (0..<60).map { port("a-very-long-server-name-from-some-build-folder-that-goes-on-and-on", 9000 + $0, .loopback) } + (0..<110).map { port("tool-\($0)", 3000 + $0, .loopback) }, complete: true))
        default: break
        }
        return m
    }

    private static func appCheck(_ state: String, _ router: PulseRouter) {
        // Real checks of files on this Mac; `file` takes the path from PULSE_PREVIEW_FILE.
        let real = ["calculator": "/System/Applications/Calculator.app", "report": "/System/Applications/Calculator.app", "folder": "/System/Applications", "file": ProcessInfo.processInfo.environment["PULSE_PREVIEW_FILE"] ?? ""]
        AppCheckFile.previewReport = state == "report"
        if let path = real[state] { router.checkURL = URL(fileURLWithPath: path); return }
        router.apps.tab = .file
        guard state != "start" else { return }
        let target = AppCheckTarget(url: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads/Notely.app"), kind: .app, displayName: "Notely.app", executableURL: nil, bundleID: nil, version: nil, flatSizeBytes: nil)
        var f = AppCheckFacts(target: target)
        if state != "checking" {
            let fake = state == "fake"
            f.target = fake ? AppCheckTarget(url: target.url.deletingLastPathComponent().appendingPathComponent("Google Chrome.app"), kind: .app, displayName: "Google Chrome.app", executableURL: nil, bundleID: nil, version: nil, flatSizeBytes: nil) : target
            let s = AppCheckSigning(trust: TrustInfo(label: fake ? .unsigned : .developerID("Example Software (ABCDE12345)"), teamID: fake ? nil : "ABCDE12345", hardenedRuntime: true, notarized: false), chain: [], signedOn: nil, identifier: nil)
            f.signing = s; f.integrity = AppCheckIntegrity(intact: fake ? nil : true, detail: ""); f.gatekeeper = AppCheckGatekeeper(accepted: false, sourceNote: "Unnotarized Developer ID")
            f.caps = AppCheckCapabilities(entries: ["Camera", "Microphone", "Automation (controls other apps)"].map { AppCheckPrivacyEntry(name: $0, reason: nil, sensitive: true) }, sandboxed: false, networkClient: false, networkServer: false)
            f.inside = AppCheckInside(architectures: [], techStack: nil, frameworks: [], xpcServices: 0, appExtensions: 0, loginItems: 0, privilegedHelpers: 0, bundleSizeBytes: 48_000_000)
            f.verdict = AppCheckEngine.verdict(target: f.target!, signing: s, integrity: f.integrity!, gatekeeper: f.gatekeeper!, quarantine: nil, caps: f.caps!, inside: f.inside!, running: nil)
        }
        AppCheckFile.preview = f
    }
}
#endif
