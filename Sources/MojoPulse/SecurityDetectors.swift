import Foundation

// The security detectors all read from `signals.security` (a SecuritySnapshot
// produced by SecurityCollector) and emit `.security`-category incidents.
// They follow the same contract as the system detectors: pure function of
// signals, stable signature for dedup/mute, at most one incident per evaluate.
//
// Everything here is gated on `signals.security.scanned` so nothing fires
// before the first scan completes or while monitoring is switched off (the
// collector hands back an empty, unscanned snapshot in that case).

// MARK: - Posture

/// Generic single-fact posture detector. Each instance watches one field of
/// the snapshot and fires when it reads `.problem`. We use one instance per
/// check (rather than one mega-detector) so that, e.g., "SIP disabled" and
/// "auto-login enabled" can be two independent cards the user mutes separately
/// — exactly how the system detectors already behave.
@MainActor
final class PostureDetector: Detector {
    let id: String

    private let read: (SecuritySnapshot) -> PostureState
    private let severity: IncidentSeverity
    private let templateKey: String
    private let signature: String

    init(
        id: String,
        severity: IncidentSeverity,
        templateKey: String,
        signature: String,
        read: @escaping (SecuritySnapshot) -> PostureState
    ) {
        self.id = id
        self.severity = severity
        self.templateKey = templateKey
        self.signature = signature
        self.read = read
    }

    func evaluate(signals: Signals) -> Incident? {
        guard signals.security.scanned else { return nil }
        guard read(signals.security) == .problem else { return nil }
        return Incident(
            category: .security,
            severity: severity,
            detectorID: id,
            templateKey: templateKey,
            signature: signature,
            startedAt: signals.timestamp
        )
    }

    /// The posture checks we surface by default. SIP/Gatekeeper disabled are
    /// rare + serious (red); FileVault off, firewall off, and auto-login/guest
    /// enabled are "worth knowing" (yellow). The firewall ships *off* on stock
    /// macOS so it's common — but it's surfaced (per user request) at watch
    /// level with per-item mute for those who keep it off on purpose.
    static func defaults() -> [Detector] {
        [
            PostureDetector(
                id: "security.filevault",
                severity: .watch,
                templateKey: "security.filevaultOff",
                signature: "security:filevault:off",
                read: { $0.fileVault }
            ),
            PostureDetector(
                id: "security.sip",
                severity: .issue,
                templateKey: "security.sipOff",
                signature: "security:sip:off",
                read: { $0.sip }
            ),
            PostureDetector(
                id: "security.gatekeeper",
                severity: .issue,
                templateKey: "security.gatekeeperOff",
                signature: "security:gatekeeper:off",
                read: { $0.gatekeeper }
            ),
            PostureDetector(
                id: "security.firewall",
                severity: .watch,
                templateKey: "security.firewallOff",
                signature: "security:firewall:off",
                read: { $0.firewall }
            ),
            PostureDetector(
                id: "security.autologin",
                severity: .watch,
                templateKey: "security.autoLoginOn",
                signature: "security:autologin:on",
                read: { $0.autoLogin }
            ),
            PostureDetector(
                id: "security.guest",
                severity: .watch,
                templateKey: "security.guestOn",
                signature: "security:guest:on",
                read: { $0.guestAccount }
            )
        ]
    }
}

// MARK: - Persistence change-watch

/// Fires when a new LaunchAgent / LaunchDaemon appears that wasn't part of the
/// baseline captured at install time. This is the KnockKnock-style core: the
/// value is in flagging the *change*, not listing every startup item. Watch
/// severity, because new auto-start entries are usually a legitimate installer
/// — but "something new will now run at login" is worth a glance.
///
/// One incident *per* new item, each with a per-item signature, so "Always
/// ignore this" permanently silences that specific startup item (and only it)
/// — which doubles as a per-item baseline acknowledgement. Dismissing one keeps
/// it quiet for as long as it launches the same thing; an item that changes what
/// it runs is worth a second look.
@MainActor
final class PersistenceChangeDetector: MultiDetector {
    let id = "security.persistenceNew"

    func evaluateAll(signals: Signals) -> [Incident] {
        guard signals.security.scanned else { return [] }
        return signals.security.newPersistenceItems.map { item in
            Incident(
                category: .security,
                severity: .watch,
                detectorID: id,
                templateKey: "security.persistenceNew",
                context: [
                    "name": item.label,
                    "path": item.path,
                    "location": item.location,
                    Incident.ContextKey.content: djb2(item.fingerprint)
                ].merging(item.about) { a, _ in a },
                signature: "security:persistence:\(djb2(item.key))",
                startedAt: signals.timestamp
            )
        }
    }
}

// MARK: - Exposed sharing services

/// Fires when a remote-access service (SSH, Screen Sharing, File Sharing, …)
/// is listening on a non-loopback interface. Severity escalates to red when
/// you're simultaneously on an insecure/open Wi-Fi network, because "SSH is
/// open on this coffee-shop network" is the genuinely dangerous case. A VPN
/// changes nothing here: it carries what this Mac sends, and does not keep
/// others on the same Wi-Fi from connecting to it.
///
/// One incident per service (keyed on the port, stable across network moves)
/// so muting "Screen Sharing exposed" doesn't also mute "SSH exposed", and so
/// a Wi-Fi change that flips the severity refreshes the same card rather than
/// firing a fresh banner each time.
@MainActor
final class ExposedServiceDetector: MultiDetector {
    let id = "security.exposedService"

    func evaluateAll(signals: Signals) -> [Incident] {
        guard signals.security.scanned else { return [] }
        let services = signals.security.exposedServices
        guard !services.isEmpty else { return [] }

        let onRiskyNetwork = signals.wifi.hasWiFiLink
            && signals.wifi.security.isInsecure

        return services.map { svc in
            Incident(
                category: .security,
                severity: onRiskyNetwork ? .issue : .watch,
                detectorID: id,
                templateKey: onRiskyNetwork ? "security.exposedServiceRisky" : "security.exposedService",
                context: ["services": svc.name].merging(onRiskyNetwork && signals.wifi.vpnProtects ? ["vpn": VPNUse.web.rawValue] : [:]) { $1 },
                signature: "security:exposed:\(svc.port)",
                startedAt: signals.timestamp
            )
        }
    }
}

// MARK: - Suspect processes (Trust Engine)

/// Fires for each process the Trust Engine escalated to `suspect` — never for
/// merely-unsigned code (that's the quiet "unrecognized" tier in the Security
/// screen). Escalation takes a strong signal (impersonating a known brand,
/// hidden characters in the name) or a combination (no developer identity AND
/// a suspicious location, or brand-new AND actively on the network), so this
/// is deliberately rare. This replaces the old UnsignedAppDetector, whose
/// one-card-per-unsigned-app behavior was exactly the alert fatigue the Trust
/// Engine exists to kill.
///
/// One incident per tool or project (`TrustFinding.groupKey`), so ten test
/// binaries from one build are one card and "Always ignore" still applies to the
/// next build. Strong findings — impersonation, hidden characters — are the
/// exception: each keeps its own narrow signature, so ignoring a tool can never
/// silence them.
@MainActor
final class SuspectProcessDetector: MultiDetector {
    let id = "security.suspectProcess"

    /// A tool that stops and starts again inside this is one event.
    static let reopenWindow: TimeInterval = 30 * 60

    private let isIgnored: IgnoreCheck

    init(isIgnored: @escaping IgnoreCheck = { _, _ in false }) {
        self.isIgnored = isIgnored
    }

    func evaluateAll(signals: Signals) -> [Incident] {
        guard signals.security.scanned else { return [] }
        let findings = signals.security.suspectProcesses
        let now = signals.timestamp

        let strong = findings.filter(\.isStrong).map {
            incident(for: $0, count: $0.processCount, signature: SuspectSignature.legacy($0), now: now)
        }

        // Ignores of one command, new or from before grouping, drop only that
        // command out of its group.
        let weak = findings.filter {
            !$0.isStrong
                && !isIgnored(SuspectSignature.legacy($0), now)
                && !isIgnored(SuspectSignature.exact($0), now)
        }
        let grouped = Dictionary(grouping: weak, by: \.groupKey).values.map { members in
            // The longest-running process stands for the group, so the card
            // doesn't change subject as others come and go.
            let lead = members.min { ($0.pid ?? .max, $0.ignoreKey) < ($1.pid ?? .max, $1.ignoreKey) }!
            var i = incident(for: lead, count: members.reduce(0) { $0 + $1.processCount },
                             signature: SuspectSignature.tool(lead), now: now)
            i.reopenWindow = Self.reopenWindow
            return i
        }
        return strong + grouped.sorted { $0.signature < $1.signature }
    }

    private func incident(for f: TrustFinding, count: Int, signature: String, now: Date) -> Incident {
        var context = [
            "name": f.name,
            "path": f.path,
            "signer": f.signer,
            "reasons": f.reasonsText
        ]
        if let brand = f.impersonatedBrand { context["brand"] = brand }
        if let pid = f.pid { context["pid"] = String(pid) }
        if let cmd = f.command { context["cmd"] = cmd }
        if count > 1 { context["procs"] = String(count) }
        if !f.launchChain.isEmpty { context["runBy"] = f.launchChain.joined(separator: " ‹ ") }
        if let script = f.scriptPath { context["script"] = script }
        if !f.isStrong { context[Incident.ContextKey.exactSignature] = SuspectSignature.exact(f) }
        return Incident(
            category: .security,
            severity: f.isStrong ? .issue : .watch,
            detectorID: id,
            templateKey: f.impersonatedBrand != nil ? "security.impersonation" : "security.suspectProcess",
            context: context,
            signature: signature,
            startedAt: now
        )
    }
}

/// Whether the user has silenced a signature. Lets a detector that groups
/// several things into one card leave out the ones already ignored one by one.
typealias IgnoreCheck = @MainActor (_ signature: String, _ now: Date) -> Bool

/// The three signatures a suspect process can be known by.
enum SuspectSignature {
    static let exactPrefix = "security:suspect:cmd:"

    /// One exact invocation, as saved before grouping. Still what strong
    /// findings use.
    static func legacy(_ f: TrustFinding) -> String { "security:suspect:\(djb2(f.ignoreKey))" }
    /// One exact invocation of a grouped finding ("This Exact Command").
    static func exact(_ f: TrustFinding) -> String { exactPrefix + djb2(f.ignoreKey) }
    /// The tool or project.
    static func tool(_ f: TrustFinding) -> String { "security:suspect:tool:\(djb2(f.groupKey))" }
}

// MARK: - Connection alerts (Trust Engine)

/// Turns the connection watcher's findings into incidents. Two shapes, per
/// the no-noise rules (never a bare "new IP"):
///
///   FLAGGED destination — the remote has genuinely bad reputation. Category
///   .security (notifies). Red when the reputation is outright bad or the
///   app is also on the Trust Engine's suspect list; yellow for a medium
///   reading on an unvouched app.
///
///   NEW COUNTRY — "this app started talking somewhere it never has". A
///   deliberately quiet journal card: category .network at watch severity,
///   which never banners (NotificationManager only posts for red or
///   security-category incidents). It lives while the connection does, then
///   closes into Recent activity and the country joins the app's baseline.
///
/// Per-item signatures throughout, so "Always ignore this" silences one
/// app+destination pairing and nothing else.
@MainActor
final class SuspectConnectionDetector: MultiDetector {
    let id = "security.suspectConnection"

    func evaluateAll(signals: Signals) -> [Incident] {
        guard signals.connections.scanned else { return [] }
        let suspectKeys = Set(signals.security.suspectProcesses.map(\.key))

        return signals.connections.findings.map { f in
            switch f.kind {
            case .flaggedDestination:
                let red = f.riskAlert || suspectKeys.contains(f.identityKey)
                return Incident(
                    category: .security,
                    severity: red ? .issue : .watch,
                    detectorID: id,
                    templateKey: "security.connFlagged",
                    context: [
                        "name": f.appName,
                        "ip": f.remoteIP,
                        "place": f.place,
                        "tags": f.tags
                    ],
                    signature: "conn:flagged:\(djb2("\(f.identityKey)|\(f.remoteIP)"))",
                    startedAt: signals.timestamp
                )
            case .newCountry:
                // Signature is per-APP (not per-country): "Always ignore
                // this" means "stop telling me where this app connects",
                // which is what people actually want from the ignore.
                return Incident(
                    category: .network,
                    severity: .watch,
                    detectorID: id,
                    templateKey: "network.connNewCountry",
                    context: [
                        "name": f.appName,
                        "place": f.place,
                        "country": f.country
                    ],
                    signature: "conn:newcountry:\(djb2(f.identityKey))",
                    startedAt: signals.timestamp
                )
            }
        }
    }
}

// MARK: - Unexpected network listeners

/// Fires for each app or script listening on a non-loopback port that isn't a
/// known sharing service and isn't an allowlisted Apple daemon — "something is
/// accepting connections from the network that we don't recognize". Often a
/// local dev server, hence one card per app or script, whatever ports it uses:
/// a test server that picks a random port each run is one thing to decide about,
/// not a new alert every time.
@MainActor
final class UnexpectedListenerDetector: MultiDetector {
    let id = "security.unexpectedListener"

    /// A server restarted inside this is one event.
    static let reopenWindow: TimeInterval = 30 * 60

    /// Executable basenames that are developer runtimes — where an
    /// all-interfaces bind is almost always an accidental `0.0.0.0` and the
    /// right advice is "bind 127.0.0.1", not "is this malware?".
    private static let devRuntimes = ["python", "node", "ruby", "php", "deno", "bun",
                                      "java", "dotnet", "perl", "beam.smp"]

    private let isIgnored: IgnoreCheck

    init(isIgnored: @escaping IgnoreCheck = { _, _ in false }) {
        self.isIgnored = isIgnored
    }

    func evaluateAll(signals: Signals) -> [Incident] {
        guard signals.security.scanned else { return [] }

        // Same escalation condition as ExposedServiceDetector: any listener is
        // a much bigger deal on insecure Wi-Fi, where anyone nearby can reach
        // it, with a VPN or without.
        let onRiskyNetwork = signals.wifi.hasWiFiLink
            && signals.wifi.security.isInsecure

        // Ignores saved before grouping name one process and port; they keep
        // covering exactly that.
        let listeners = signals.security.unexpectedListeners.filter {
            !isIgnored("security:listener:\($0.process):\($0.port)", signals.timestamp)
        }
        let groups = Dictionary(grouping: listeners) {
            ToolIdentity.listenerKey(process: $0.process, path: $0.path,
                                     command: $0.command, scriptPath: $0.scriptPath)
        }
        return groups.map { key, members in
            let sorted = members.sorted { $0.port < $1.port }
            let lead = sorted[0]
            var context = ["process": lead.process, "port": Self.portList(sorted.map(\.port))]
            if let path = lead.path { context["path"] = path }
            if let pid = lead.pid { context["pid"] = String(pid) }
            if let cmd = lead.command { context["cmd"] = cmd }
            if let script = lead.scriptPath {
                context["script"] = script
                if let root = AlertSubject.root(script) { context["project"] = (root as NSString).lastPathComponent }
            }
            // On Wi-Fi anyone can join it is a different question, with its own
            // answer: allowing it at home does not allow it here.
            if onRiskyNetwork { context["away"] = signals.wifi.ssid ?? "1"; if signals.wifi.vpnProtects { context["vpn"] = VPNUse.web.rawValue } }
            context["iface"] = members.contains(where: \.bindsAllInterfaces) ? "all interfaces" : "a LAN address"
            // The concrete fix, when the command visibly carries the 0.0.0.0.
            if members.contains(where: { $0.command?.contains("0.0.0.0") == true }) { context["fix"] = "1" }

            let name = lead.process.lowercased()
            let home = "security:listeners:\(djb2(key))", allowed = onRiskyNetwork && isIgnored(home, signals.timestamp)
            let isDevRuntime = Self.devRuntimes.contains { name.hasPrefix($0) }

            return Incident(
                category: .security,
                severity: onRiskyNetwork && !allowed ? .issue : .watch,
                detectorID: id,
                templateKey: isDevRuntime ? "security.devServerExposed" : "security.unexpectedListener",
                context: context,
                signature: onRiskyNetwork ? "security:listeners:away:\(djb2(key))" : home,
                startedAt: signals.timestamp,
                reopenWindow: Self.reopenWindow
            )
        }
        .sorted { $0.signature < $1.signature }
    }

    /// "5173", "5173, 8080", "5173, 8080, 9000 +4".
    static func portList(_ ports: [Int]) -> String {
        let unique = Array(Set(ports)).sorted()
        let shown = unique.prefix(3).map(String.init).joined(separator: ", ")
        return unique.count > 3 ? "\(shown) +\(unique.count - 3)" : shown
    }
}

// MARK: - XProtect Remediator history

/// Surfaces what Apple's own background malware scanner found — data macOS
/// collects but never shows the user. One card per detection/remediation
/// event (watch severity: macOS has usually already handled it, but you
/// deserve to know it happened), each independently ignorable.
@MainActor
final class XProtectDetectionDetector: MultiDetector {
    let id = "security.xprotect"

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    func evaluateAll(signals: Signals) -> [Incident] {
        guard signals.security.scanned else { return [] }
        return signals.security.xprotect.detections.map { d in
            Incident(
                category: .security,
                severity: .watch,
                detectorID: id,
                templateKey: "security.xprotectDetection",
                context: [
                    "plugin": d.plugin,
                    "status": d.status,
                    "when": Self.dateFormatter.string(from: d.date)
                ],
                signature: "security:xprotect:\(djb2(d.key))",
                startedAt: signals.timestamp
            )
        }
    }
}
