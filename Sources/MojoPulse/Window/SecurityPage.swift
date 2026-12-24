import AppKit
import SwiftUI

/// What needs a decision, what protects this Mac, and what could not be checked.
struct SecurityPage: View {
    let s: PulseServices
    @EnvironmentObject var router: PulseRouter
    var body: some View { SecurityContent(security: s.security, settings: s.settings, engine: s.engine, openMalwareInfo: s.openMalwareInfo) }

    #if DEBUG
    /// Stands in for this Mac in page previews.
    static var preview: (snapshot: SecuritySnapshot, sharing: SharingState, incidents: [Incident], allowed: Set<String>)?
    #endif
}

private struct SecurityContent: View {
    @ObservedObject var security: SecurityCollector
    @ObservedObject var settings: Settings
    @ObservedObject var engine: DetectorEngine
    let openMalwareInfo: () -> Void
    @EnvironmentObject private var router: PulseRouter
    @StateObject private var ports = OpenPortsModel()
    @State private var allowed: Set<String> = []

    private var report: SecurityReport {
        #if DEBUG
        if let p = SecurityPage.preview { return .make(p.snapshot, sharing: p.sharing, incidents: p.incidents, allowed: p.allowed) }
        #endif
        return .make(security.current, sharing: SharingState(ports), incidents: engine.activeIncidents, allowed: allowed)
    }
    private var scanned: Bool {
        #if DEBUG
        if let p = SecurityPage.preview { return p.snapshot.scanned }
        #endif
        return security.current.scanned
    }

    var body: some View {
        Group {
            if !settings.securityMonitoringEnabled {
                PKPage("Security", "Checks are off") {
                    PKEmpty("shield.slash", "Security checks are off", "Pulse is not looking at how this Mac is protected. Turn the checks on in Settings.") {
                        Button("Open Settings") { router.open(.settings) }.buttonStyle(.pkMain)
                    }
                }
            } else if !scanned {
                PKPage("Security", "Checking this Mac") { PKEmpty("shield", "Checking this Mac", "The first check takes a few seconds.", working: true) }
            } else {
                page(report)
            }
        }
        .onChange(of: engine.activeIncidents, initial: true) { allowed = engine.allowedForGood() }
        .task { while !Task.isCancelled { ports.refresh(); try? await Task.sleep(for: .seconds(60)) } }
    }

    private func page(_ r: SecurityReport) -> some View {
        PKPage("Security", r.subtitle) {
            PKTool("Check again", "arrow.clockwise", action: checkAgain).disabled(security.isScanning)
            PKTool("Check an app", "checkmark.square") { router.open(.appCheck) }
        } content: {
            if !r.review.isEmpty { items("To review", r.review) }
            if !r.protection.isEmpty { items("Protection", r.protection) }
            if !r.passing.isEmpty { passing(r.passing) }
            if !r.gaps.isEmpty {
                PKSection("Could not check") {
                    PKCard {
                        ForEach(r.gaps) { g in
                            PKRow(g.title, sub: g.text, last: g.id == r.gaps.last?.id) { question } trail: {
                                Button("Try again", action: checkAgain).buttonStyle(.pk).disabled(security.isScanning).accessibilityLabel("Try again, \(g.title)")
                            }
                        }
                    }
                }
            }
            if let ref = r.reference {
                PKSection("For reference") {
                    PKCard {
                        PKRow(ref.title, sub: ref.text, last: true) { question } trail: {
                            Button("Show") { router.open(.processes) { $0.processTab = .unverified } }.buttonStyle(.pk).accessibilityLabel("Show \(ref.title)")
                        }
                    }
                }
            }
        }
    }

    private var question: some View { PKIcon("questionmark.circle", size: 15).foregroundStyle(PK.ink3) }

    private func items(_ title: String, _ items: [SecurityReport.Item]) -> some View {
        PKSection(title) {
            PKCard {
                ForEach(items) { i in
                    PKRow(i.title, sub: i.text, last: i.id == items.last?.id) { PKTile(i.icon, i.tone) } trail: {
                        ForEach(i.buttons, id: \.label) { b in
                            Button(b.label) { run(b.action) }.buttonStyle(.pk).accessibilityLabel("\(b.label), \(i.title)")
                        }
                    }
                }
            }
        }
    }

    private func passing(_ checks: [SecurityReport.Pass]) -> some View {
        PKSection("Passing") {
            PKCard {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 0)], alignment: .leading, spacing: 0) {
                    ForEach(checks) { c in
                        Button { run(c.action) } label: {
                            HStack(spacing: 9) {
                                Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(PK.green).frame(width: 15)
                                Text(c.label).font(.system(size: 13)).foregroundStyle(PK.ink).lineLimit(1)
                            }
                            .padding(.horizontal, 14).padding(.vertical, 2).frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                        }
                        .buttonStyle(PKRowButtonStyle()).help(c.help).accessibilityLabel("\(c.label), passing").accessibilityHint(c.help)
                    }
                }
                .padding(.vertical, 5)
            }
        }
    }

    private func checkAgain() { security.forceRescan(); ports.refresh() }

    private func run(_ action: SecurityReport.Action) {
        switch action {
        case .allow(let signatures):
            signatures.forEach { engine.muteForever(signature: $0) }
            allowed = engine.allowedForGood()
        case .ports: router.open(.ports)
        case .alert(let signature): router.open(.alerts) { $0.alert = signature }
        case .settings(let url): SystemPane.open(url)
        case .malware: openMalwareInfo()
        }
    }
}

// MARK: - What the page says

/// Everything on the Security page, worked out from the last scan, the open
/// alerts and what the user allowed. No views and no reads, so it can be tested.
struct SecurityReport: Equatable {
    enum Action: Equatable { case allow([String]), ports, alert(String), settings(URL?), malware }
    struct Choice: Equatable { let label: String, action: Action }
    struct Item: Identifiable, Equatable {
        let id: String, icon: String
        var tone = PKTone.watch
        let title: String, text: String
        let buttons: [Choice]
        /// False for something off that the user chose to leave that way.
        var counts = true
    }
    struct Pass: Identifiable, Equatable { let id: String, label: String, action: Action
        var help: String { action == .malware ? "About malware protection" : "Open in System Settings" } }
    struct Gap: Identifiable, Equatable { let id: String, title: String; var text = "macOS did not answer. Pulse will ask again in a minute." }
    struct Reference: Equatable { let title: String, text: String }

    var review: [Item] = [], protection: [Item] = [], passing: [Pass] = [], gaps: [Gap] = [], reference: Reference?

    var subtitle: String {
        let n = review.count + protection.filter(\.counts).count, ok = passing.count
        if gaps.isEmpty { return "\(n == 0 ? "Nothing" : "\(n)") to review, \(ok) \(ok == 1 ? "check" : "checks") passing" }
        // With a check missing, "nothing to review" would be a claim too many.
        return (n == 0 ? "" : "\(n) to review, ") + "\(ok) passing, \(gaps.count) not checked"
    }

    static func make(_ s: SecuritySnapshot, sharing: SharingState, incidents: [Incident], allowed: Set<String>, now: Date = Date()) -> SecurityReport {
        var r = SecurityReport()
        r.review = review(incidents)

        // Settings that are simply on or off.
        for c in switches {
            switch s[keyPath: c.state] {
            case .problem:
                r.protection.append(item(c.id, c.icon, c.serious ? .serious : .watch, c.off, c.effect, [c.signature], leave: c.leave, open: c.open, url: c.url, allowed: allowed))
            case .ok where !s.unread.contains(c.read):
                r.passing.append(Pass(id: c.id, label: c.passing, action: .settings(c.url)))
            // Never read, or read before but not this time: not known now.
            case .ok, .unknown: r.gaps.append(Gap(id: c.id, title: c.name))
            }
        }

        // Sharing. What the scan found counts even when the page's own read failed.
        var on = sharing.on ?? [:]
        for e in s.exposedServices { if let n = SharingState.name(port: e.port), on[n]?.contains(e.port) != true { on[n, default: []].append(e.port) } }
        for name in on.keys.sorted() {
            r.protection.append(item("sharing.\(name)", "square.and.arrow.up", .watch, "\(name) is on", "Other devices can connect to this Mac",
                                     on[name]!.sorted().map { "security:exposed:\($0)" }, leave: "Leave it on", open: "Open Sharing settings", url: IncidentTemplates.sharingURL, allowed: allowed))
        }
        if sharing.on == nil {
            if !sharing.waiting { r.gaps.append(Gap(id: "sharing", title: "Sharing")) }
        } else if on.isEmpty {
            r.passing.append(Pass(id: "sharing", label: "Nothing shared", action: .settings(IncidentTemplates.sharingURL)))
        }

        malware(s.xprotect, now: now, into: &r)

        if s.unread.contains(.listeners) { r.gaps.append(Gap(id: "listeners", title: "Apps open to your network")) }
        if s.unread.contains(.apps) { r.gaps.append(Gap(id: "apps", title: "Who made the running apps")) }
        if s.unread.contains(.startup) { r.gaps.append(Gap(id: "startup", title: "Startup items", text: "Pulse could not read every startup folder. It will try again in a minute.")) }

        r.reference = reference(s.unrecognizedProcesses)
        return r
    }

    // MARK: Protection

    private struct Switch {
        let id: String, state: KeyPath<SecuritySnapshot, PostureState> & Sendable, read: SecurityRead
        let name: String, passing: String, icon: String, off: String, effect: String
        var serious = false
        let signature: String, leave: String, open: String, url: URL?
    }
    private static let switches: [Switch] = [
        Switch(id: "filevault", state: \.fileVault, read: .fileVault, name: "Disk encryption", passing: "Disk encryption", icon: "lock.open",
               off: "Disk encryption is off", effect: "Anyone who takes this Mac could read its files",
               signature: "security:filevault:off", leave: "Leave it off", open: "Open FileVault settings", url: IncidentTemplates.fileVaultURL),
        Switch(id: "sip", state: \.sip, read: .sip, name: "System integrity", passing: "System integrity", icon: "shield.slash",
               off: "System integrity is off", effect: "Other software can change protected parts of macOS", serious: true,
               signature: "security:sip:off", leave: "Leave it off", open: "How to turn it on", url: URL(string: "https://support.apple.com/102149")),
        Switch(id: "gatekeeper", state: \.gatekeeper, read: .gatekeeper, name: "App checks (Gatekeeper)", passing: "App checks (Gatekeeper)", icon: "hand.raised",
               off: "App checks (Gatekeeper) are off", effect: "Apps can open without being checked first", serious: true,
               signature: "security:gatekeeper:off", leave: "Leave them off", open: "Open Privacy & Security settings", url: IncidentTemplates.privacySecurityURL),
        Switch(id: "firewall", state: \.firewall, read: .firewall, name: "Firewall", passing: "Firewall is on", icon: "flame",
               off: "Firewall is off", effect: "Other devices can reach open ports on this Mac",
               signature: "security:firewall:off", leave: "Leave it off", open: "Open Firewall settings", url: IncidentTemplates.firewallURL),
        Switch(id: "autologin", state: \.autoLogin, read: .autoLogin, name: "Automatic login", passing: "Automatic login is off", icon: "person.badge.key",
               off: "Automatic login is on", effect: "Anyone who restarts this Mac gets into your account",
               signature: "security:autologin:on", leave: "Leave it on", open: "Open Users & Groups settings", url: IncidentTemplates.usersGroupsURL),
        Switch(id: "guest", state: \.guestAccount, read: .guestAccount, name: "Guest account", passing: "Guest account is off", icon: "person.2",
               off: "Guest account is on", effect: "Anyone can use this Mac without a password",
               signature: "security:guest:on", leave: "Leave it on", open: "Open Users & Groups settings", url: IncidentTemplates.usersGroupsURL),
    ]

    private static func item(_ id: String, _ icon: String, _ tone: PKTone, _ title: String, _ effect: String, _ signatures: [String],
                             leave: String, open: String, url: URL?, allowed: Set<String>) -> Item {
        let settled = signatures.allSatisfy(allowed.contains), settings = Choice(label: open, action: .settings(url))
        return settled
            ? Item(id: id, icon: icon, tone: .neutral, title: title, text: "\(effect). You chose to \(leave.lowercased()).", buttons: [settings], counts: false)
            : Item(id: id, icon: icon, tone: tone, title: title, text: effect, buttons: [Choice(label: leave, action: .allow(signatures)), settings])
    }

    /// macOS 26 no longer says what a scan found, so there the most that can be
    /// said is that its scans are switched on.
    private static func malware(_ x: XProtectStatus, now: Date, into r: inout SecurityReport) {
        guard x.detections.isEmpty else { return }   // these are alerts, listed under To review
        if x.automaticScans == false {
            r.protection.append(Item(id: "malware", icon: "ladybug", title: "Automatic malware scans are off", text: "macOS is not looking for known malware by itself",
                                     buttons: [Choice(label: "See details", action: .malware)]))
        } else if x.available, x.foundNothing, let last = x.lastScan {
            let f = RelativeDateTimeFormatter(); f.locale = Locale(identifier: "en_US")
            r.passing.append(Pass(id: "malware", label: "Malware scan, \(f.localizedString(for: last, relativeTo: now))", action: .malware))
        } else if x.automaticScans == true {
            r.passing.append(Pass(id: "malware", label: "Malware protection is on", action: .malware))
        } else {
            r.gaps.append(Gap(id: "malware", title: "Malware protection", text: "macOS did not answer. Pulse will ask again in a few hours."))
        }
    }

    // MARK: To review

    /// Alerts shown elsewhere on this page, or not about security.
    private static let elsewhere: Set<String> = ["system.updatesPending", "security.filevaultOff", "security.sipOff", "security.gatekeeperOff", "security.firewallOff",
                                                 "security.autoLoginOn", "security.guestOn", "security.exposedService", "security.exposedServiceRisky"]

    static func review(_ incidents: [Incident]) -> [Item] {
        let mine = incidents.filter { $0.category == .security && !elsewhere.contains($0.templateKey) }
        var serious: [Item] = [], other: [Item] = []

        // One row per app, whatever number of ports or alerts it has.
        var listeners: [(key: String, all: [Incident])] = []
        for i in mine where i.detectorID == "security.unexpectedListener" {
            let process = i.context["process"] ?? ""
            let key = ToolIdentity.isInterpreter(process) ? i.signature : i.context["path"] ?? process
            if let at = listeners.firstIndex(where: { $0.key == key }) { listeners[at].all.append(i) } else { listeners.append((key, [i])) }
        }
        for (key, all) in listeners {
            let name = all[0].context["process"] ?? "An app", red = all.contains { $0.severity == .issue }
            let ports = all.reduce(0) { $0 + portCount($1.context["port"] ?? "") }, first = all.map(\.startedAt).min()!
            let item = Item(id: "listener|\(key)", icon: "powerplug", tone: red ? .serious : .watch, title: "\(name) is open to your network",
                            text: (ports == 0 ? "" : "\(ports) \(ports == 1 ? "port" : "ports"), ") + "first seen \(day(first))",
                            buttons: [Choice(label: "Allow", action: .allow(all.map(\.signature))), Choice(label: "See ports", action: .ports)])
            if red { serious.append(item) } else { other.append(item) }
        }

        let startup = mine.filter { $0.templateKey == "security.persistenceNew" }
        if let first = startup.first {
            other.append(Item(id: "startup", icon: "power", title: startup.count == 1 ? "1 new startup item" : "\(startup.count) new startup items",
                              text: list(startupNames(startup.map { $0.context["name"] ?? "" })),
                              buttons: [Choice(label: startup.count == 1 ? "Allow" : "Allow all", action: .allow(startup.map(\.signature))), Choice(label: "Review", action: .alert(first.signature))]))
        }

        for i in mine where i.detectorID != "security.unexpectedListener" && i.templateKey != "security.persistenceNew" {
            let (icon, title, text) = words(i), red = i.severity == .issue, look = Choice(label: "Review", action: .alert(i.signature))
            // Something serious is worth reading before it can be allowed.
            let item = Item(id: i.signature, icon: icon, tone: red ? .serious : .watch, title: title, text: text,
                            buttons: red ? [look] : [Choice(label: "Allow", action: .allow([i.signature])), look])
            if red { serious.append(item) } else { other.append(item) }
        }
        return serious + other
    }

    private static func words(_ i: Incident) -> (icon: String, title: String, text: String) {
        let c = i.context, name = c["name"] ?? "An app"
        let network = c["ssid"].map { $0.hasPrefix("this ") ? $0 : "\u{201C}\($0)\u{201D}" } ?? "this network"
        func upper(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }
        switch i.templateKey {
        case "security.impersonation": return ("checkmark.square", "This is not the real \(c["brand"] ?? name)", "It uses that name, but its maker did not sign it")
        case "security.suspectProcess": return ("exclamationmark.triangle", "\(name) looks unusual", upper((c["reasons"] ?? "It has several unusual traits").replacingOccurrences(of: "no developer identity (ad-hoc signature)", with: "no known developer")))
        case "security.connFlagged": return ("network", "\(name) is connected to a flagged address", [c["ip"], c["place"]].compactMap { $0 }.joined(separator: ", "))
        case "security.xprotectDetection": return ("ladybug", "macOS found malware", [c["status"], c["when"]].compactMap { $0 }.joined(separator: ", "))
        case "security.insecureWifi": return ("wifi.exclamationmark", upper("\(network) is not encrypted"), "People nearby could read what you send")
        case "security.riskyNetwork.arp": return ("wifi.exclamationmark", "Do not trust \(network)", "Another device is posing as the router")
        case "security.riskyNetwork.dns": return ("wifi.exclamationmark", "Do not trust \(network)", "Website lookups are being sent somewhere else")
        case "security.riskyNetwork.tls": return ("wifi.exclamationmark", "Do not trust \(network)", "Secure connections are being opened on the way")
        case "network.lan.gatewayMAC": return ("wifi.router", upper("the router on \(network) changed"), "Expected if you replaced it. If not, someone may be posing as it")
        default: return ("exclamationmark.triangle", i.copyTitle, "")
        }
    }

    /// "5173, 8080, 9000 +4" is seven ports.
    static func portCount(_ s: String) -> Int {
        let parts = s.components(separatedBy: " +")
        return parts[0].split(separator: ",").filter { Int($0.trimmingCharacters(in: .whitespaces)) != nil }.count + (parts.count > 1 ? Int(parts[1]) ?? 0 : 0)
    }

    static func day(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_GB"); f.dateFormat = "d MMM"
        return f.string(from: d)
    }

    /// "Redis, PostgreSQL and 5 more".
    static func list(_ names: [String]) -> String {
        switch names.count {
        case 0: ""
        case 1: names[0]
        case 2: "\(names[0]) and \(names[1])"
        default: "\(names[0]), \(names[1]) and \(names.count - 2) more"
        }
    }

    /// Well-known names first: they say more than a label nobody has seen.
    static func startupNames(_ labels: [String]) -> [String] {
        let names = labels.map(startupName)
        return names.filter(famous.values.contains) + names.filter { !famous.values.contains($0) }
    }

    private static let famous = ["redis": "Redis", "postgresql": "PostgreSQL", "mysql": "MySQL", "mariadb": "MariaDB", "mongodb-community": "MongoDB", "docker": "Docker", "tailscale": "Tailscale"]
    private static let filler: Set<String> = ["agent", "daemon", "helper", "service", "xpcservice", "launcher", "updater", "update", "login", "check", "wake", "plist", "app", "macos"]

    /// The readable part of a startup label: "sh.brew.postgresql@17" is
    /// PostgreSQL, "com.nativemojo.maestro-job-observer.501" is maestro-job-observer.
    static func startupName(_ label: String) -> String {
        var parts = label.split(separator: ".").map(String.init)
        if let last = parts.last, last == "plist" { parts.removeLast() }
        let words = parts.count > 2 ? Array(parts.dropFirst()) : parts   // drop the "com"
        let word = words.last { Int($0) == nil && !filler.contains($0.lowercased()) } ?? parts.last ?? label
        let plain = word.split(separator: "@").first.map(String.init) ?? word
        return famous[plain.lowercased()] ?? plain
    }

    // MARK: For reference

    static func reference(_ apps: [TrustFinding]) -> Reference? {
        guard !apps.isEmpty else { return nil }
        let tools = apps.filter(isDeveloperTool), mostly = tools.count * 2 > apps.count
        var names: [String] = []
        // Runtimes everyone has heard of make the best examples.
        for a in (mostly ? tools : apps).sorted(by: { ToolIdentity.isInterpreter($0.name) && !ToolIdentity.isInterpreter($1.name) }) {
            let n = ToolIdentity.isInterpreter(a.name) ? a.name.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "0123456789.")) : a.name
            if !names.contains(n) { names.append(n) }
        }
        let examples = names.prefix(2).joined(separator: " and ")
        guard apps.count > 1 else { return Reference(title: "1 app with no known developer", text: "\(examples). Pulse never alerts on this.") }
        return Reference(title: "\(apps.count) apps with no known developer",
                         text: "\(mostly ? "Mostly developer tools such as" : "Such as") \(examples). Pulse never alerts on these.")
    }

    static func isDeveloperTool(_ f: TrustFinding) -> Bool {
        ToolIdentity.isInterpreter(f.name) || ProcessPosture.buildOutputRoot(f.path) != nil
            || ["/opt/homebrew/", "/usr/local/", "/node_modules/", "/.cargo/", "/.nvm/", "/.npm/", "/.pyenv/", "/venv/", "/.venv/", "/go/bin/", "/Library/Developer/"].contains(where: f.path.contains)
    }
}

private extension Incident { var copyTitle: String { IncidentTemplates.render(self).title } }
