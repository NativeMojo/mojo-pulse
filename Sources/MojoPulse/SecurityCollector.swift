import Foundation
import Combine
import AppKit

// MARK: - Snapshot types

/// Tri-state result of a posture check. `unknown` means we couldn't read the
/// value (command missing, unexpected output) — detectors treat it as "say
/// nothing" so a failed probe never produces a false alarm.
enum PostureState: String, Sendable {
    case unknown
    case ok
    case problem
}

/// A remote-access service found listening on a non-loopback interface.
struct ExposedService: Sendable, Equatable, Hashable {
    let name: String
    let port: Int
}

/// A non-loopback TCP listener that isn't one of the known sharing services
/// and isn't on the system allowlist — i.e. "something is accepting network
/// connections that we don't recognize". Inherently noisier on a dev Mac, so
/// it's built for per-item muting.
struct ListenerItem: Sendable, Equatable, Hashable {
    let process: String
    let port: Int
    /// The listener's on-disk executable + running PID + full command line, so
    /// the event can say *where* it runs from and *what* it is — not just its
    /// name. Optional: resolution is best-effort and unprivileged.
    var path: String? = nil
    var pid: Int? = nil
    var command: String? = nil
    /// True when bound to every interface (lsof shows "*:port") rather than a
    /// single LAN address — the classic 0.0.0.0 dev-server bind. Loopback-only
    /// listeners never reach this list at all.
    var bindsAllInterfaces: Bool = true
    /// The script an interpreter is running, resolved to a full path — what
    /// tells one `python3` server from another.
    var scriptPath: String? = nil
}

/// Lightweight, Sendable reference to a running app, captured on the main
/// actor (NSWorkspace is main-bound) and handed to the off-main scanner so it
/// can check signatures without touching AppKit off-thread.
struct RunningAppRef: Sendable {
    let name: String
    let bundleID: String
    let path: String
}

/// One auto-start / persistence artifact on disk (a LaunchAgent or
/// LaunchDaemon). `key` is the stable identity used for baseline diffing.
struct PersistenceItem: Sendable, Equatable, Hashable {
    let key: String
    let label: String
    let path: String
    let location: String
    /// What it launches: program and arguments, with version numbers and
    /// generated names taken out so an app update doesn't read as a change.
    var fingerprint: String = ""
    /// What starts and who made it, for the alert. Only looked up for new items.
    var about: [String: String] = [:]
}

/// One record from Apple's background malware scanner (XProtect Remediator):
/// a scanner plugin ran and either found nothing or flagged/remediated a
/// threat. We surface the *found* case humanely — macOS hides this entirely.
struct XProtectDetection: Sendable, Equatable, Hashable {
    let plugin: String   // scanner name, e.g. "KeySteal"
    let status: String   // status_message from the event
    let date: Date

    var key: String { "\(plugin)|\(status)|\(Int(date.timeIntervalSince1970))" }
}

/// Summary of what Apple's XProtect Remediator has been up to: when it last
/// ran and anything it flagged. `available` is false when we couldn't read
/// the unified log (e.g. a non-admin account).
struct XProtectStatus: Sendable, Equatable {
    var available: Bool
    var lastScan: Date?
    var detections: [XProtectDetection]
    /// XProtect signature ("definitions") version + when they were last
    /// updated — read via the `xprotect` CLI (or the bundle as a fallback).
    /// Shown to reassure the user their built-in protection is current.
    var definitionsVersion: String?
    var definitionsDate: Date?
    /// Whether macOS's automatic XProtect scans are enabled (from
    /// `xprotect status`). nil if unknown.
    var automaticScans: Bool?
    /// Whether the log said what a scan found. macOS 26 no longer records it, so
    /// there an empty `detections` means "can't tell", not "nothing found".
    var reportsResults = false

    /// macOS scanned and reported finding nothing.
    var foundNothing: Bool { reportsResults && detections.isEmpty }

    static let unknown = XProtectStatus(
        available: false, lastScan: nil, detections: [],
        definitionsVersion: nil, definitionsDate: nil, automaticScans: nil
    )
}

/// Everything the security subsystem knows at a point in time. Copied into
/// `Signals` each tick; `scanned` gates all detectors so they stay silent
/// until the first real scan has completed (or while monitoring is disabled).
struct SecuritySnapshot: Sendable, Equatable {
    var fileVault: PostureState
    var sip: PostureState
    var gatekeeper: PostureState
    var firewall: PostureState      // problem == application firewall is off
    var autoLogin: PostureState     // problem == auto-login is enabled
    var guestAccount: PostureState  // problem == guest account is enabled
    var exposedServices: [ExposedService]
    var unexpectedListeners: [ListenerItem]
    /// Trust Engine output. Suspects escalate (SuspectProcessDetector turns
    /// each into an incident); unrecognized is the passive "listed, never
    /// alerts" tier shown only in the Security screen.
    var suspectProcesses: [TrustFinding]
    var unrecognizedProcesses: [TrustFinding]
    var newPersistenceItems: [PersistenceItem]
    var xprotect: XProtectStatus
    var scanned: Bool
    /// What the latest scan could not read. The values above may then be older,
    /// so a screen must not call these fine.
    var unread: Set<SecurityRead> = []

    static let empty = SecuritySnapshot(
        fileVault: .unknown,
        sip: .unknown,
        gatekeeper: .unknown,
        firewall: .unknown,
        autoLogin: .unknown,
        guestAccount: .unknown,
        exposedServices: [],
        unexpectedListeners: [],
        suspectProcesses: [],
        unrecognizedProcesses: [],
        newPersistenceItems: [],
        xprotect: .unknown,
        scanned: false
    )
}

/// The separate readings one scan makes, for saying which of them failed.
enum SecurityRead: String, Sendable, CaseIterable {
    case fileVault, sip, gatekeeper, firewall, autoLogin, guestAccount, listeners, apps, startup
}

/// The switches in System Settings, read in a blink. A whole scan takes seconds,
/// and someone who has just turned the firewall on is looking at the warning.
struct SwitchRead: Sendable {
    var fileVault: PostureState, sip: PostureState, gatekeeper: PostureState, firewall: PostureState, autoLogin: PostureState, guestAccount: PostureState
    var listeners: (exposed: [ExposedService], unexpected: [ListenerItem])?
    /// When the reading began: a scan that began earlier knows less.
    var at: Date
}

/// What the process sweep found.
struct TrustScanResult: Sendable {
    var suspect: [TrustFinding] = []
    var unrecognized: [TrustFinding] = []
    /// Every identity evaluated (all tiers) — the collector stamps these into
    /// the first-seen baseline.
    var keysSeen: [String] = []
}

/// Raw output of a scan, with no baseline knowledge. Produced off the main
/// actor by `SecurityScanner`; the collector folds it against the persistence
/// baseline to compute `newPersistenceItems`.
///
/// Anything that couldn't be read is nil, `.unknown` or missing — never empty,
/// which would mean "looked, found nothing".
struct RawSecurityScan: Sendable {
    var fileVault: PostureState
    var sip: PostureState
    var gatekeeper: PostureState
    var firewall: PostureState
    var autoLogin: PostureState
    var guestAccount: PostureState
    var listeners: (exposed: [ExposedService], unexpected: [ListenerItem])?
    var trust: TrustScanResult?
    /// By location; one that couldn't be listed is missing.
    var persistence: [String: [PersistenceItem]]
    /// nil when this scan skipped the (expensive, throttled) XProtect log
    /// query — the collector then keeps its cached XProtect status.
    var xprotect: XProtectStatus?

    var readAllPersistence: Bool { persistence.count == SecurityScanner.persistenceLocations.count }
    var isComplete: Bool { listeners != nil && trust != nil && readAllPersistence }

    /// The readings that failed this time.
    var unread: Set<SecurityRead> {
        var u: Set<SecurityRead> = []
        for (read, state) in [(SecurityRead.fileVault, fileVault), (.sip, sip), (.gatekeeper, gatekeeper),
                              (.firewall, firewall), (.autoLogin, autoLogin), (.guestAccount, guestAccount)]
        where state == .unknown { u.insert(read) }
        if listeners == nil { u.insert(.listeners) }
        if trust == nil { u.insert(.apps) }
        if !readAllPersistence { u.insert(.startup) }
        return u
    }

    /// This scan, with a newer look at the switches in place of its own.
    func with(_ s: SwitchRead) -> RawSecurityScan {
        func newer(_ new: PostureState, _ old: PostureState) -> PostureState { new == .unknown ? old : new }
        var r = self
        r.fileVault = newer(s.fileVault, fileVault); r.sip = newer(s.sip, sip); r.gatekeeper = newer(s.gatekeeper, gatekeeper)
        r.firewall = newer(s.firewall, firewall); r.autoLogin = newer(s.autoLogin, autoLogin); r.guestAccount = newer(s.guestAccount, guestAccount)
        r.listeners = s.listeners ?? listeners
        return r
    }

    /// This scan, with whatever it couldn't read carried over from the one
    /// before. A tool that times out on a busy Mac isn't an all-clear.
    func filling(from last: RawSecurityScan?) -> RawSecurityScan {
        guard let last else { return self }
        func known(_ new: PostureState, _ old: PostureState) -> PostureState { new == .unknown ? old : new }
        var s = self
        s.fileVault = known(fileVault, last.fileVault)
        s.sip = known(sip, last.sip)
        s.gatekeeper = known(gatekeeper, last.gatekeeper)
        s.firewall = known(firewall, last.firewall)
        s.autoLogin = known(autoLogin, last.autoLogin)
        s.guestAccount = known(guestAccount, last.guestAccount)
        s.listeners = listeners ?? last.listeners
        s.trust = trust ?? last.trust
        s.persistence = last.persistence.merging(persistence) { _, new in new }
        return s
    }
}

/// Sendable snapshot of the trust baseline, read on the main actor before the
/// detached scan so the evaluator can score first-seen/trusted without
/// touching main-bound state.
struct TrustScanContext: Sendable {
    let firstSeen: [String: Date]
    let trusted: Set<String>
    let seeded: Bool
    /// The user's scoped ignore rules — matching suspect findings demote to
    /// the unrecognized review tier instead of alerting.
    let rules: [TrustRule]
}

// MARK: - SecurityCollector

/// Event-style collector for the security/posture signals. Unlike the
/// per-tick polled collectors, its work (subprocess shell-outs + filesystem
/// walks) is too heavy for the 2–5 s tick loop, so it runs its own slow
/// schedule (every `interval` seconds) on a background task and caches the
/// result. `Signals` just reads the cached `current`; a fresh scan that
/// changes anything calls `onChange` so the aggregator can `forceTick()` and
/// surface a new finding immediately.
///
/// All reads are unprivileged and on-device: `fdesetup/csrutil/spctl/defaults`
/// status reads, `lsof` listener enumeration, and reading the world/user
/// readable LaunchAgents & LaunchDaemons directories. No entitlements, no root.
@MainActor
final class SecurityCollector: ObservableObject {
    @Published private(set) var current: SecuritySnapshot = .empty

    /// When everything was last read successfully — drives the "last checked"
    /// line in Settings. Updated whether or not the snapshot changed.
    @Published private(set) var lastScanAt: Date?

    /// True while a scan is running.
    @Published private(set) var isScanning = false

    /// Called when a scan changes the snapshot. Wired to
    /// SignalAggregator.forceTick() so a newly-detected posture issue or
    /// persistence change doesn't wait for the next periodic tick.
    var onChange: (() -> Void)?

    private let settings: Settings
    private let baseline: SecurityBaselineStore
    /// First-seen dates + the user's explicit trust list for the Trust Engine.
    /// Exposed so the UI (process detail, Security screen) can read/mutate it.
    let trustBaseline: TrustBaselineStore
    private let interval: TimeInterval

    private var task: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []

    /// XProtect status is read from the unified log, which is comparatively
    /// expensive, so it runs far less often than the 60s posture scan. We
    /// cache the last result and only re-query every `xprotectInterval`.
    private var cachedXProtect: XProtectStatus = .unknown
    private var lastXProtectAt: Date?
    /// The last scan, gaps filled, for the next one to fall back on.
    private var lastRead: RawSecurityScan?
    private let xprotectInterval: TimeInterval = 6 * 3600  // 6 hours
    /// The latest quick look, for a scan that began before it.
    private var lastSwitches: SwitchRead?
    private var isRechecking = false, recheckAgain = false
    /// Runs while System Settings is in front.
    private var watching: Task<Void, Never>?

    init(
        settings: Settings,
        baseline: SecurityBaselineStore = SecurityBaselineStore(),
        trustBaseline: TrustBaselineStore = TrustBaselineStore(),
        interval: TimeInterval = 60
    ) {
        self.settings = settings
        self.baseline = baseline
        self.trustBaseline = trustBaseline
        self.interval = interval
    }

    func start() {
        // React immediately when the user flips the master switch rather than
        // waiting out the scan interval.
        settings.$securityMonitoringEnabled
            .dropFirst()
            .afterChange()
            .sink { [weak self] _ in self?.rescan() }
            .store(in: &cancellables)

        // A new/removed scoped ignore rule re-evaluates right away, so the
        // demotion (or the un-ignored finding) shows without a 60s wait.
        NotificationCenter.default.publisher(for: .trustRulesChanged)
            .sink { [weak self] _ in self?.rescan() }
            .store(in: &cancellables)

        // The user is changing something, or is back to see what it did.
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.recheck() }
            .store(in: &cancellables)
        let apps = NSWorkspace.shared.notificationCenter
        for (name, isFront) in [(NSWorkspace.didActivateApplicationNotification, true), (NSWorkspace.didDeactivateApplicationNotification, false)] {
            apps.publisher(for: name)
                .filter { ($0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == "com.apple.systempreferences" }
                .sink { [weak self] _ in self?.systemSettings(isFront: isFront) }
                .store(in: &cancellables)
        }

        rescan()
        scheduleLoop()
    }

    func stop() {
        task?.cancel()
        task = nil
        watching?.cancel()
        watching = nil
        cancellables.removeAll()
    }

    /// Force a full immediate re-scan, including the otherwise-throttled
    /// XProtect read. Wired to the "Re-scan now" button in Settings.
    func forceRescan() {
        lastXProtectAt = nil
        rescan()
    }

    private func systemSettings(isFront: Bool) {
        watching?.cancel(); watching = nil
        guard isFront else { return recheck() }
        watching = Task { @MainActor [weak self] in
            // Left open for an hour, the minute scan is enough again.
            for _ in 0..<200 {
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled else { return }
                self?.recheck()
            }
        }
    }

    /// Looks at the switches of System Settings again, and at nothing else.
    func recheck() {
        guard settings.securityMonitoringEnabled, lastRead != nil else { return }
        guard !isRechecking else { recheckAgain = true; return }
        isRechecking = true
        Task.detached(priority: .userInitiated) {
            let read = SecurityScanner.switches()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isRechecking = false
                self.apply(read)
                if self.recheckAgain { self.recheckAgain = false; self.recheck() }
            }
        }
    }

    func apply(_ read: SwitchRead) {
        guard settings.securityMonitoringEnabled, let last = lastRead else { return }
        lastSwitches = read
        let raw = last.with(read); lastRead = raw
        var s = current
        s.fileVault = raw.fileVault; s.sip = raw.sip; s.gatekeeper = raw.gatekeeper; s.firewall = raw.firewall; s.autoLogin = raw.autoLogin; s.guestAccount = raw.guestAccount
        for (kind, state) in [(SecurityRead.fileVault, read.fileVault), (.sip, read.sip), (.gatekeeper, read.gatekeeper), (.firewall, read.firewall), (.autoLogin, read.autoLogin), (.guestAccount, read.guestAccount)] where state != .unknown { s.unread.remove(kind) }
        if let l = read.listeners {
            s.exposedServices = l.exposed.sorted { $0.port < $1.port }; s.unexpectedListeners = l.unexpected.sorted { $0.port < $1.port }
            s.unread.remove(.listeners)
        }
        if s != current {
            current = s
            onChange?()
        }
    }

    private func scheduleLoop() {
        task?.cancel()
        task = Task { @MainActor [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(self.interval * 1_000_000_000))
                guard !Task.isCancelled else { return }
                self.rescan()
            }
        }
    }

    /// Kick off a scan. Heavy I/O runs detached; the result is folded back on
    /// the main actor. When monitoring is disabled we short-circuit to an
    /// empty snapshot so every security detector goes quiet.
    func rescan() {
        guard settings.securityMonitoringEnabled else {
            lastRead = nil
            if current != .empty {
                current = .empty
                onChange?()
            }
            return
        }

        let known = baseline.knownKeys()
        let seeded = baseline.isSeeded
        // NSWorkspace is main-actor-bound, so snapshot the running GUI apps
        // here and hand the scanner Sendable refs to check off-main.
        let runningApps = Self.runningGUIApps()
        // Same deal for the trust baseline: read it here, score off-main.
        let trustContext = TrustScanContext(
            firstSeen: trustBaseline.all(),
            trusted: trustBaseline.trustedKeys(),
            seeded: trustBaseline.isSeeded,
            rules: trustBaseline.rules()
        )

        // Decide here (not in the detached task) whether this scan also does
        // the throttled XProtect log query, and stamp the time up front so a
        // burst of 60s scans can't re-trigger it while one is in flight.
        let now = Date()
        let includeXProtect = lastXProtectAt.map { now.timeIntervalSince($0) >= xprotectInterval } ?? true
        if includeXProtect { lastXProtectAt = now }
        isScanning = true

        Task.detached(priority: .utility) {
            let raw = SecurityScanner.scan(
                runningApps: runningApps,
                includeXProtect: includeXProtect,
                trust: trustContext,
                known: seeded ? known : nil
            )
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isScanning = false
                self.apply(raw, baselineKeys: known, baselineSeeded: seeded, began: now)
            }
        }
    }

    private static func runningGUIApps() -> [RunningAppRef] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, let url = app.bundleURL else { return nil }
            return RunningAppRef(
                name: app.localizedName ?? url.deletingPathExtension().lastPathComponent,
                bundleID: app.bundleIdentifier ?? url.path,
                path: url.path
            )
        }
    }

    func apply(_ scan: RawSecurityScan, baselineKeys: Set<String>, baselineSeeded: Bool, began: Date = Date()) {
        // Switched off while the scan was running.
        guard settings.securityMonitoringEnabled else { return }
        // Something was switched since this scan began: what it saw then is over.
        let scan = lastSwitches.map { $0.at > began ? scan.with($0) : scan } ?? scan
        if scan.isComplete { lastScanAt = Date() }

        // Fold in a fresh XProtect result if this scan ran the query and could
        // read the log; otherwise carry the cached one forward (it changes at
        // most every 6 hours).
        if let xp = scan.xprotect, xp.available || !cachedXProtect.available { cachedXProtect = xp }

        // Stamp every identity the trust scan saw. First call ever adopts the
        // lot as the install-time baseline, so it must be a real reading;
        // afterwards, new arrivals get a real first-seen date.
        if let trust = scan.trust { trustBaseline.record(keys: trust.keysSeen) }

        let raw = scan.filling(from: lastRead)
        lastRead = raw
        let persistenceItems = raw.persistence.values.flatMap { $0 }

        let newItems: [PersistenceItem]
        if baselineSeeded {
            newItems = persistenceItems
                .filter { !baselineKeys.contains($0.key) }
                .sorted { $0.key < $1.key }
        } else {
            // First run ever: adopt whatever is already installed as the
            // baseline silently, so we only ever alert on things that appear
            // *after* the user installed Pulse. A folder that couldn't be read
            // would make everything in it look new later, so wait for them all.
            if raw.readAllPersistence { baseline.seed(keys: Set(persistenceItems.map(\.key))) }
            newItems = []
        }

        let snapshot = SecuritySnapshot(
            fileVault: raw.fileVault,
            sip: raw.sip,
            gatekeeper: raw.gatekeeper,
            firewall: raw.firewall,
            autoLogin: raw.autoLogin,
            guestAccount: raw.guestAccount,
            exposedServices: (raw.listeners?.exposed ?? []).sorted { $0.port < $1.port },
            unexpectedListeners: (raw.listeners?.unexpected ?? []).sorted { $0.port < $1.port },
            suspectProcesses: (raw.trust?.suspect ?? []).sorted {
                // Name, then ignoreKey — a stable order now that one binary can
                // yield several findings (one per command line).
                ($0.name.lowercased(), $0.ignoreKey) < ($1.name.lowercased(), $1.ignoreKey)
            },
            unrecognizedProcesses: (raw.trust?.unrecognized ?? []).sorted { $0.name.lowercased() < $1.name.lowercased() },
            newPersistenceItems: newItems,
            xprotect: cachedXProtect,
            scanned: true,
            unread: scan.unread
        )

        if snapshot != current {
            current = snapshot
            onChange?()
        }
    }
}

// MARK: - Baseline store

/// Remembers which persistence items existed at install time (and any the
/// user has since acknowledged) so the change-watcher only fires on genuinely
/// new auto-start entries. Backed by UserDefaults — the set is small (dozens
/// of strings) and there's no settings table to extend.
@MainActor
final class SecurityBaselineStore {
    private let defaults: UserDefaults
    private let keysKey = "security.persistenceBaseline"
    private let seededKey = "security.baselineSeeded"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var isSeeded: Bool { defaults.bool(forKey: seededKey) }

    func knownKeys() -> Set<String> {
        Set(defaults.stringArray(forKey: keysKey) ?? [])
    }

    func seed(keys: Set<String>) {
        defaults.set(Array(keys), forKey: keysKey)
        defaults.set(true, forKey: seededKey)
    }
}

// MARK: - Scanner (off-main)

/// Pure, nonisolated scanning logic. Everything here is blocking I/O, so it's
/// only ever called from a detached task — never on the main actor.
enum SecurityScanner {
    /// `known`: the startup items that were here already, nil before the first look.
    static func scan(runningApps: [RunningAppRef], includeXProtect: Bool, trust: TrustScanContext, known: Set<String>?) -> RawSecurityScan {
        RawSecurityScan(
            fileVault: fileVaultState(),
            sip: sipState(),
            gatekeeper: gatekeeperState(),
            firewall: firewallState(),
            autoLogin: autoLoginState(),
            guestAccount: guestAccountState(),
            listeners: listeners(),
            trust: trustScan(runningApps: runningApps, context: trust),
            persistence: known.map { k in let shut = StartupReader.shut(); return persistenceItems().mapValues { $0.map { k.contains($0.key) ? $0 : described($0, shut) } } } ?? persistenceItems(),
            xprotect: includeXProtect ? xprotectStatus() : nil
        )
    }

    static func switches() -> SwitchRead {
        let at = Date()
        return SwitchRead(fileVault: fileVaultState(), sip: sipState(), gatekeeper: gatekeeperState(), firewall: firewallState(), autoLogin: autoLoginState(), guestAccount: guestAccountState(), listeners: listeners(), at: at)
    }

    // MARK: Posture

    private static func fileVaultState() -> PostureState {
        guard let out = Shell.run("/usr/bin/fdesetup", ["isactive"]) else { return .unknown }
        let t = out.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if t == "true" { return .ok }
        if t == "false" { return .problem }
        return .unknown
    }

    private static func sipState() -> PostureState {
        guard let out = Shell.run("/usr/bin/csrutil", ["status"])?.lowercased() else { return .unknown }
        if out.contains("disabled") { return .problem }
        if out.contains("enabled") { return .ok }
        return .unknown
    }

    private static func gatekeeperState() -> PostureState {
        guard let out = Shell.run("/usr/sbin/spctl", ["--status"])?.lowercased() else { return .unknown }
        if out.contains("assessments disabled") { return .problem }
        if out.contains("assessments enabled") { return .ok }
        return .unknown
    }

    private static func firewallState() -> PostureState {
        // "...(State = 0)" off, "(State = 1)" on, "(State = 2)" block-all.
        guard let out = Shell.run("/usr/libexec/ApplicationFirewall/socketfilterfw", ["--getglobalstate"]) else {
            return .unknown
        }
        if out.contains("State = 0") { return .problem }
        if out.contains("State = 1") || out.contains("State = 2") { return .ok }
        return .unknown
    }

    private static func autoLoginState() -> PostureState {
        // `defaults read … autoLoginUser` prints the username when set and
        // exits non-zero (empty stdout) when the key is absent.
        guard let out = Shell.complete("/usr/bin/defaults",
            ["read", "/Library/Preferences/com.apple.loginwindow", "autoLoginUser"]) else { return .unknown }
        let t = out.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? .ok : .problem
    }

    private static func guestAccountState() -> PostureState {
        guard let out = Shell.complete("/usr/bin/defaults",
            ["read", "/Library/Preferences/com.apple.loginwindow", "GuestEnabled"]) else { return .unknown }
        let t = out.trimmingCharacters(in: .whitespacesAndNewlines)
        return t == "1" ? .problem : .ok
    }

    // MARK: Exposed sharing services

    /// Well-known sharing/remote-access ports we care about. Deliberately
    /// narrow: a general "anything listening on 0.0.0.0" check is far too
    /// noisy on a developer's Mac (every local dev server). These are the
    /// services a user toggles in System Settings → General → Sharing.
    ///
    /// Not private: NetworkVisibilityModel reuses this same table to label the
    /// services it reports as reachable from the network, so the two views never
    /// disagree about what counts as a "sharing service".
    static let sharingPorts: [Int: String] = [
        22: "Remote Login (SSH)",
        5900: "Screen Sharing",
        3283: "Remote Management",
        445: "File Sharing (SMB)",
        548: "File Sharing (AFP)"
    ]

    /// lsof truncates COMMAND to ~9 chars. These are the Apple daemons that
    /// legitimately listen on all interfaces (AirPlay/Continuity/Bonjour/etc.)
    /// — matched by prefix so we don't flag them as "unexpected".
    private static let listenerAllowlist: [String] = [
        "rapportd", "ControlCe", "sharingd", "mDNSRespo", "identitys",
        "remoted", "AirPlayXP", "nehelper", "configd", "launchd",
        "apsd", "netbiosd", "rapportd", "trustd", "akd"
    ]

    /// Enumerate all listening TCP sockets once and split them into the
    /// known sharing services (high-signal, handled by ExposedServiceDetector)
    /// and everything else bound externally that isn't allowlisted (noisier,
    /// handled by UnexpectedListenerDetector with per-item muting).
    private static func listeners() -> (exposed: [ExposedService], unexpected: [ListenerItem])? {
        guard let out = Shell.complete("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN"], timeout: 15) else {
            return nil
        }
        var exposed: [Int: ExposedService] = [:]
        var unexpected: [String: ListenerItem] = [:]
        var pathByPID: [Int: String] = [:]
        for line in out.split(separator: "\n").dropFirst() {
            // lsof formats the NAME column as "<addr> (LISTEN)", e.g.
            // "*:22 (LISTEN)" or "127.0.0.1:5000 (LISTEN)". Tokenizing on
            // whitespace, COMMAND is token 0, PID is token 1, and the address
            // is the token right before "(LISTEN)".
            let tokens = line.split(separator: " ").map(String.init)
            guard let listenIdx = tokens.lastIndex(of: "(LISTEN)"), listenIdx > 0,
                  let command = tokens.first, tokens.count > 1, let pid = Int(tokens[1]) else { continue }
            let name = tokens[listenIdx - 1]
            guard let port = listeningPort(from: name), isExternalBind(name) else { continue }

            if let svc = sharingPorts[port] {
                // Sharing services are matched by well-known PORT regardless of
                // who runs them — the signal is "SSH/Screen Sharing is
                // reachable", not the binary's trust — so no path filtering here.
                exposed[port] = ExposedService(name: svc, port: port)
                continue
            }

            // Unexpected listeners: resolve the real executable and skip
            // Apple's own code. lsof truncates COMMAND to ~9 chars, which is
            // why the old string allowlist missed "UniversalControl" (→
            // "Universal") and flagged a legit Continuity daemon. proc_pidpath
            // gives the true path; SIP-protected paths are Apple by
            // construction (same rule the Trust Engine's process sweep uses).
            let path = pathByPID[pid] ?? {
                let p = ProcessPath.resolve(pid: pid, fallback: "")
                pathByPID[pid] = p
                return p
            }()
            if path.hasPrefix("/"), isSIPProtected(path) { continue }
            if listenerAllowlist.contains(where: { command.hasPrefix($0) }) { continue }
            // Prefer the untruncated binary name for display + signature.
            let display = path.isEmpty ? command : (path as NSString).lastPathComponent
            let cmdline = commandLine(pid: pid)
            let script = ToolIdentity.isInterpreter(display)
                ? cmdline.flatMap { TrustEvaluator.scriptPath(command: $0) { cwd(pid: pid) } }
                : nil
            unexpected["\(display):\(port)"] = ListenerItem(
                process: display,
                port: port,
                path: path.isEmpty ? nil : path,
                pid: pid,
                command: cmdline,
                bindsAllInterfaces: name.hasPrefix("*"),
                scriptPath: script
            )
        }
        return (Array(exposed.values), Array(unexpected.values))
    }

    /// One process's full command line (executable + arguments), unprivileged
    /// and best-effort. Own-user processes are complete; others may be partial.
    private static func commandLine(pid: Int) -> String? {
        let out = (Shell.run("/bin/ps", ["-p", "\(pid)", "-o", "command="]) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return out.isEmpty ? nil : out
    }

    /// A process's current working directory (own-user, unprivileged) —
    /// resolves relative script arguments for "Scripts in <folder>" rule
    /// matching. lsof is comparatively slow, so this only runs for suspect
    /// findings whose script argument is actually relative (rare post-carve-out).
    private static func cwd(pid: Int) -> String? {
        guard let out = Shell.run("/usr/sbin/lsof", ["-a", "-p", "\(pid)", "-d", "cwd", "-Fn"]) else { return nil }
        for line in out.split(separator: "\n") where line.hasPrefix("n") && line.count > 1 {
            return String(line.dropFirst())
        }
        return nil
    }

    /// PID → full command line, for a set of PIDs that share one executable.
    /// One `ps` call (comma-separated PID list) regardless of how many, so
    /// resolving a whole worker pool stays cheap.
    private static func commandLinesByPID(_ pids: [Int]) -> [Int: String] {
        guard !pids.isEmpty else { return [:] }
        let list = pids.map(String.init).joined(separator: ",")
        guard let out = Shell.run("/bin/ps", ["-p", list, "-o", "pid=,command="]) else { return [:] }
        var byPID: [Int: String] = [:]
        for line in out.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard let sp = t.firstIndex(of: " "), let pid = Int(t[..<sp]) else { continue }
            let cmd = String(t[t.index(after: sp)...]).trimmingCharacters(in: .whitespaces)
            if !cmd.isEmpty { byPID[pid] = cmd }
        }
        return byPID
    }

    // MARK: Trust scan (the Trust Engine's process sweep)

    /// Evaluate every running third-party executable through the Trust
    /// Engine. "Third-party" = anything living outside SIP-protected paths;
    /// binaries under /System, /usr (minus /usr/local), /bin, /sbin and
    /// /Library/Apple can't be modified on a SIP-enabled Mac, so they're
    /// Apple's by construction and skipping them keeps the sweep tiny
    /// (typically a few dozen paths, each codesign-checked once and then
    /// served from ProcessTrust's file-identity cache).
    ///
    /// This replaces the old unsigned-GUI-apps check: plain unsigned/ad-hoc
    /// code now lands in the quiet "unrecognized" tier instead of alerting,
    /// and only combination-scored suspects escalate. GUI apps additionally
    /// get the impersonation check (famous name, wrong signer).
    private static func trustScan(
        runningApps: [RunningAppRef],
        context: TrustScanContext
    ) -> TrustScanResult? {
        let selfPID = Int(ProcessInfo.processInfo.processIdentifier)

        // Universe: every running process's executable path (one `ps` call).
        // `comm` is only the fallback — daemons like redis/nginx rewrite their
        // process title ("redis-server 127.0.0.1:6379"), so the kernel's
        // proc_pidpath is the authoritative source for the on-disk binary.
        guard let out = Shell.complete("/bin/ps", ["-axo", "pid=,ppid=,comm="], timeout: 15), !out.isEmpty else {
            return nil
        }
        var pidsByPath: [String: [Int]] = [:]
        var ppidByPID: [Int: Int] = [:]   // for folding worker trees under their root
        var pathByPID: [Int: String] = [:]   // full snapshot (SIP paths too) — launcher attribution
        for line in out.split(separator: "\n") {
            let t = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard t.count >= 3, let pid = Int(t[0]), let ppid = Int(t[1]) else { continue }
            let fallback = String(t[2]).trimmingCharacters(in: .whitespaces)
            ppidByPID[pid] = ppid
            let path = ProcessPath.resolve(pid: pid, fallback: fallback)
            pathByPID[pid] = path
            guard pid != selfPID, path.hasPrefix("/"), !isSIPProtected(path) else { continue }
            pidsByPath[path, default: []].append(pid)
        }
        guard !pidsByPath.isEmpty else { return TrustScanResult() }

        // Established connections per pid (own-user visibility — the same
        // honest limitation as everywhere else unprivileged).
        guard let connectedPIDs = establishedConnectionPIDs() else { return nil }

        // GUI identity: map an executable back to its app bundle so helpers
        // aggregate under the app and the display name (what the user sees,
        // and what an impersonator forges) drives the brand check.
        let bundles = runningApps.map { (prefix: $0.path + "/", ref: $0) }

        // Who ran it: walk the ancestor chain (the full snapshot, so
        // SIP-protected shells resolve too), skip shells and login wrappers,
        // and keep the first few meaningful ancestors — nearest first, ending
        // at the launching GUI app when there is one. "claude ‹ iTerm2" tells
        // the developer it's their agent's work; "launchd" alone means a
        // reparented orphan, which is exactly when provenance matters most.
        let shellNames: Set<String> = ["sh", "bash", "zsh", "csh", "tcsh", "dash", "ksh", "fish", "nu", "login", "script"]
        func launchChain(from pid: Int) -> [String] {
            var chain: [String] = []
            var cur = pid, hops = 0
            while hops < 64, let pp = ppidByPID[cur] {
                hops += 1
                cur = pp
                if pp <= 1 {
                    if chain.isEmpty { chain.append("launchd") }   // orphan/daemon — say so
                    break                                          // normal end of every chain otherwise
                }
                guard let p = pathByPID[pp] else { continue }
                if let app = bundles.first(where: { p.hasPrefix($0.prefix) }) {
                    chain.append(app.ref.name)   // the GUI anchor ends the story
                    break
                }
                let name = (p as NSString).lastPathComponent
                if shellNames.contains(name) { continue }
                if chain.last != name { chain.append(name) }
                if chain.count >= 3 { break }
            }
            return chain
        }

        var suspect: [TrustFinding] = []
        var unrecognized: [TrustFinding] = []
        var keysSeen: [String] = []
        let now = Date()

        for (path, pids) in pidsByPath {
            let gui = bundles.first { path.hasPrefix($0.prefix) }?.ref
            let candidate = TrustCandidate(
                path: path,
                name: gui?.name ?? (path as NSString).lastPathComponent,
                bundleID: gui?.bundleID,
                isGUIApp: gui != nil,
                connections: pids.reduce(0) { $0 + (connectedPIDs[$1] ?? 0) }
            )
            let key = TrustEvaluator.identityKey(bundleID: candidate.bundleID, path: path)
            // Lowest pid is the stable representative when several copies run.
            let repPID = pids.min()
            var (tier, finding) = TrustEvaluator.evaluate(
                candidate,
                firstSeen: context.firstSeen[key],
                baselineSeeded: context.seeded,
                trusted: context.trusted.contains(key),
                pid: repPID,
                now: now
            )
            keysSeen.append(key)
            switch tier {
            case .suspect:
                // Only suspect findings become incidents, so only they pay for
                // the extra `ps` to capture command lines.
                if candidate.isGUIApp {
                    // A GUI app is one identity; keep a single finding (command
                    // is just for display) and ignore/dedup by its bundle key.
                    if let repPID {
                        finding.command = commandLine(pid: repPID)
                        // Launchd starting a GUI app is every normal launch —
                        // only a *process* parent is a story worth telling.
                        let chain = launchChain(from: repPID)
                        if chain != ["launchd"] { finding.launchChain = chain }
                    }
                    // A launcher rule ("anything run by claude") quiets a GUI
                    // suspect too — into the review list, not into nothing.
                    if context.rules.demotes(finding) {
                        unrecognized.append(finding)
                    } else {
                        suspect.append(finding)
                    }
                } else {
                    // A CLI/interpreter binary can run many things at once, so
                    // findings are per *invocation* — but per process TREE, not
                    // per raw command line. Dev servers like `uvicorn --reload`
                    // respawn helper workers whose command lines embed churning
                    // fds; one card per worker meant three alerts for one
                    // server, with ignores that never stuck. Fold every process
                    // whose ancestor (same binary) is also running into that
                    // root, and key the finding — and "Always ignore" — on the
                    // root's stable, human-recognizable command line.
                    let cmds = commandLinesByPID(pids)
                    let group = Set(pids)
                    func rootOf(_ pid: Int) -> Int {
                        var cur = pid, hops = 0   // hop cap guards torn-snapshot pid-reuse cycles
                        while hops < 64, let pp = ppidByPID[cur], group.contains(pp) { cur = pp; hops += 1 }
                        return cur
                    }
                    var treeSizeByRoot: [Int: Int] = [:]
                    for p in pids { treeSizeByRoot[rootOf(p), default: 0] += 1 }

                    // Identical root commands (two copies of the same server)
                    // merge into one finding; the lowest pid represents it.
                    var byCommand: [String: (pid: Int, count: Int)] = [:]
                    for (root, size) in treeSizeByRoot {
                        guard let cmd = cmds[root] else { continue }   // root exited between ps calls
                        if let cur = byCommand[cmd] {
                            byCommand[cmd] = (min(cur.pid, root), cur.count + size)
                        } else {
                            byCommand[cmd] = (root, size)
                        }
                    }
                    // cwd is fetched at most once per pid, and only when a
                    // command's script argument is relative.
                    var cwdByPID: [Int: String?] = [:]
                    func cwdOf(_ pid: Int) -> String? {
                        if let cached = cwdByPID[pid] { return cached }
                        let c = cwd(pid: pid)
                        cwdByPID[pid] = c
                        return c
                    }
                    if byCommand.isEmpty {
                        if let repPID { finding.launchChain = launchChain(from: repPID) }
                        if context.rules.demotes(finding) {
                            unrecognized.append(finding)
                        } else {
                            suspect.append(finding)   // no command visible; fall back to the binary
                        }
                    } else {
                        // Enrich each invocation, then let the user's scoped
                        // ignore rules quiet the matching ones. Rules demote,
                        // never erase: when every invocation matches, the
                        // identity still surfaces in the review list.
                        var kept: [TrustFinding] = []
                        var demoted = false
                        for (cmd, info) in byCommand {
                            var f = finding
                            f.command = cmd
                            f.ignoreKey = cmd
                            f.pid = info.pid
                            f.processCount = info.count
                            f.launchChain = launchChain(from: info.pid)
                            f.scriptPath = TrustEvaluator.scriptPath(command: cmd) { cwdOf(info.pid) }
                            f.groupKey = ToolIdentity.suspectKey(
                                name: f.name, path: f.path, command: cmd, scriptPath: f.scriptPath,
                                bundleID: f.bundleID, projectRoot: ToolIdentity.gitProjectRoot)
                            if context.rules.demotes(f) { demoted = true; continue }
                            kept.append(f)
                        }
                        suspect.append(contentsOf: kept)
                        if kept.isEmpty && demoted { unrecognized.append(finding) }
                    }
                }
            case .unrecognized: unrecognized.append(finding)
            case .recognized: break
            }
        }
        return TrustScanResult(suspect: suspect, unrecognized: unrecognized, keysSeen: keysSeen)
    }

    /// Paths SIP prevents anyone from modifying — Apple's by construction.
    /// /usr/local is the deliberate carve-out (user-writable, Homebrew).
    /// Internal (not private): ConnectionWatcher applies the same Apple-code
    /// exclusion to connection sampling.
    static func isSIPProtected(_ path: String) -> Bool {
        if path.hasPrefix("/usr/local/") { return false }
        return path.hasPrefix("/System/") || path.hasPrefix("/usr/")
            || path.hasPrefix("/bin/") || path.hasPrefix("/sbin/")
            || path.hasPrefix("/Library/Apple/")
    }

    /// PIDs with at least one established TCP connection right now, from the
    /// same lsof tooling the listener scan uses (COMMAND PID USER … NAME).
    private static func establishedConnectionPIDs() -> [Int: Int]? {
        guard let out = Shell.complete("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:ESTABLISHED"], timeout: 15) else {
            return nil
        }
        var counts: [Int: Int] = [:]
        for line in out.split(separator: "\n").dropFirst() {
            let tokens = line.split(separator: " ", omittingEmptySubsequences: true)
            guard tokens.count > 1, let pid = Int(tokens[1]) else { continue }
            if let name = tokens.first(where: { $0.contains("->") }), staysOnThisMac(String(name)) { continue }
            counts[pid, default: 0] += 1
        }
        return counts
    }

    /// Whether an lsof "local->remote" pair never leaves this Mac: loopback, or
    /// the Mac talking to its own address. A test binary on a local database
    /// isn't "using the network".
    static func staysOnThisMac(_ name: String) -> Bool {
        guard let arrow = name.range(of: "->") else { return false }
        func host(_ s: Substring) -> Substring { s.lastIndex(of: ":").map { s[..<$0] } ?? s }
        let local = host(name[..<arrow.lowerBound]), remote = host(name[arrow.upperBound...])
        return remote.hasPrefix("127.") || remote == "[::1]" || remote == "localhost" || remote == local
    }

    private static func listeningPort(from name: String) -> Int? {
        guard let colon = name.lastIndex(of: ":") else { return nil }
        return Int(name[name.index(after: colon)...])
    }

    /// True when the bind address is reachable from off-machine — i.e. not
    /// loopback-only. `*` and `0.0.0.0` / `[::]` are wildcard binds.
    private static func isExternalBind(_ name: String) -> Bool {
        let lower = name.lowercased()
        if lower.hasPrefix("127.0.0.1:") || lower.hasPrefix("[::1]:") || lower.hasPrefix("localhost:") {
            return false
        }
        return true
    }

    // MARK: Persistence items

    static let persistenceLocations: [(name: String, dir: URL)] = [
        ("User LaunchAgents", FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)),
        ("LaunchAgents", URL(fileURLWithPath: "/Library/LaunchAgents", isDirectory: true)),
        ("LaunchDaemons", URL(fileURLWithPath: "/Library/LaunchDaemons", isDirectory: true))
    ]

    static func persistenceItems(
        in locations: [(name: String, dir: URL)] = persistenceLocations
    ) -> [String: [PersistenceItem]] {
        var found: [String: [PersistenceItem]] = [:]
        for (locName, dir) in locations {
            var items: [PersistenceItem] = []
            let entries: [URL]
            do {
                entries = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            } catch CocoaError.fileReadNoSuchFile {
                entries = []   // never created: nothing starts from there
            } catch {
                continue
            }
            for url in entries where url.pathExtension == "plist" {
                let fileName = url.lastPathComponent
                let key = "\(locName)|\(fileName)"
                let plist = readPlist(url)
                items.append(PersistenceItem(
                    key: key,
                    label: plist.label ?? fileName,
                    path: plist.program ?? url.path,
                    location: locName,
                    fingerprint: ToolIdentity.launchFingerprint(program: plist.program, arguments: plist.arguments)
                ))
            }
            found[locName] = items
        }
        return found
    }

    private static func described(_ item: PersistenceItem, _ shut: ShutFolders) -> PersistenceItem {
        guard let dir = persistenceLocations.first(where: { $0.name == item.location })?.dir, let file = item.key.split(separator: "|", maxSplits: 1).last else { return item }
        var out = item; out.about = StartupReader.about(dir.appendingPathComponent(String(file)).path, shut: shut); return out
    }

    /// Pull the human label and the launched program path out of a launchd
    /// plist. Tolerant of missing keys — both are optional.
    private static func readPlist(_ url: URL) -> (label: String?, program: String?, arguments: [String]) {
        guard let data = try? Data(contentsOf: url),
              let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dict = obj as? [String: Any] else {
            return (nil, nil, [])
        }
        let args = dict["ProgramArguments"] as? [String] ?? []
        return (dict["Label"] as? String, dict["Program"] as? String ?? args.first, args)
    }

    // MARK: XProtect scan history

    /// Surface what Apple's built-in malware scanning (XProtect) has done —
    /// last run time and anything it flagged — by reading the unified log.
    ///
    /// macOS 26 (Tahoe) changed where this lives. The legacy path: XProtect
    /// Remediator emitted one `XPEvent.structured` event per plugin under
    /// `com.apple.XProtectFramework.PluginAPI`, with JSON like
    /// {"status_message":"NoThreatDetected","caused_by":[],...} — a non-empty
    /// `caused_by` meant it acted on a threat. On macOS 26 that path is gone
    /// (zero such events); XProtect.app now logs plain-text "Starting/Finished
    /// system scan" messages under `com.apple.XProtectFramework` / `Runner`,
    /// with no structured detection payload. We match both predicates so the
    /// last-scan time shows on macOS 15–26 and detections still parse on the
    /// versions that still emit them. Reading the log needs an admin account
    /// (no password prompt); a non-admin returns nothing.
    private static func xprotectStatus() -> XProtectStatus {
        // Version/status come from the `xprotect` CLI (no root) — works
        // regardless of whether the log query below succeeds.
        let info = xprotectDefinitions()

        // New (macOS 26): XProtect.app "system scan" runner messages.
        // Legacy (macOS 15): XProtect Remediator structured plugin events.
        let predicate =
            "(subsystem == \"com.apple.XProtectFramework\" AND category == \"Runner\" "
            + "AND eventMessage CONTAINS \"scan\") "
            + "OR (subsystem == \"com.apple.XProtectFramework.PluginAPI\" "
            + "AND category == \"XPEvent.structured\")"
        // Process passes args directly (no shell), so the predicate's quotes
        // need no escaping here.
        guard let out = Shell.complete("/usr/bin/log",
            ["show", "--predicate", predicate, "--last", "30d", "--style", "ndjson"],
            timeout: 30, successOnly: true) else {
            return XProtectStatus(
                available: false, lastScan: nil, detections: [],
                definitionsVersion: info.version, definitionsDate: info.date,
                automaticScans: info.autoScans
            )
        }

        let log = parseXProtectLog(out)
        return XProtectStatus(
            available: true, lastScan: log.lastScan, detections: log.detections,
            definitionsVersion: info.version, definitionsDate: info.date,
            automaticScans: info.autoScans, reportsResults: log.reportsResults
        )
    }

    /// Reads `log show --style ndjson` output. A plain-text line counts as a
    /// scan only once it says the scan finished, and says nothing about what was
    /// found; only the structured events carry results.
    static func parseXProtectLog(
        _ out: String
    ) -> (lastScan: Date?, detections: [XProtectDetection], reportsResults: Bool) {
        var lastScan: Date?
        var detections: [XProtectDetection] = []
        var reportsResults = false

        for line in out.split(separator: "\n") {
            guard let data = line.data(using: .utf8),
                  let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            guard let tsString = event["timestamp"] as? String,
                  let date = parseLogDate(tsString) else { continue }

            let isResult = event["category"] as? String == "XPEvent.structured"
            let text = (event["eventMessage"] as? String ?? "").lowercased()
            guard isResult || (text.contains("finished") && text.contains("scan")) else { continue }
            if date > (lastScan ?? .distantPast) { lastScan = date }
            guard isResult else { continue }
            reportsResults = true

            let imagePath = (event["processImagePath"] as? String)
                ?? (event["senderImagePath"] as? String) ?? ""
            let plugin = pluginName(from: imagePath)

            guard let message = event["eventMessage"] as? String,
                  let msgData = message.data(using: .utf8),
                  let inner = try? JSONSerialization.jsonObject(with: msgData) as? [String: Any] else { continue }

            // A scan that found nothing leaves `caused_by` empty — the
            // status_message varies harmlessly by plugin ("NoThreatDetected"
            // for most, "Success" for MRTv3/Conductor). Only a NON-empty
            // caused_by means the scanner actually acted on a threat, so that
            // (not the status string) is what we key the alert on.
            let causedBy = (inner["caused_by"] as? [Any]) ?? []
            guard !causedBy.isEmpty else { continue }
            let status = (inner["status_message"] as? String) ?? ""
            detections.append(XProtectDetection(
                plugin: plugin,
                status: status.isEmpty ? "Threat remediated" : status,
                date: date
            ))
        }
        return (lastScan, detections, reportsResults)
    }

    /// Read XProtect version, install date, and auto-scan status. Prefers the
    /// `xprotect` CLI (macOS 15+, no root for version/status); falls back to
    /// the world-readable bundle for the version on older systems.
    private static func xprotectDefinitions() -> (version: String?, date: Date?, autoScans: Bool?) {
        var version: String?
        var date: Date?
        var autoScans: Bool?

        // `xprotect version` → "Version: 5347 Installed: 2026-06-05 17:05:00 +0000"
        if let out = Shell.run("/usr/bin/xprotect", ["version"]) {
            if let r = out.range(of: "Version:") {
                version = out[r.upperBound...]
                    .trimmingCharacters(in: .whitespaces)
                    .split(separator: " ").first.map(String.init)
            }
            if let r = out.range(of: "Installed:") {
                let raw = out[r.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
                let f = DateFormatter()
                f.locale = Locale(identifier: "en_US_POSIX")
                f.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
                date = f.date(from: raw)
            }
        }

        // Fallback: read the version from the bundle meta plist.
        if version == nil {
            let base = "/Library/Apple/System/Library/CoreServices/XProtect.bundle"
            let metaURL = URL(fileURLWithPath: base + "/Contents/Resources/XProtect.meta.plist")
            if let data = try? Data(contentsOf: metaURL),
               let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
                if let v = plist["Version"] as? Int { version = String(v) }
                else if let v = plist["Version"] as? String { version = v }
            }
            if date == nil {
                let attrs = try? FileManager.default.attributesOfItem(atPath: base)
                date = attrs?[.modificationDate] as? Date
            }
        }

        // `xprotect status --json` → {"xprotect_background_scans":true,...}
        if let st = Shell.run("/usr/bin/xprotect", ["status", "--json"]),
           let d = st.data(using: .utf8),
           let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            autoScans = (j["xprotect_background_scans"] as? Bool) ?? (j["xprotect_launch_scans"] as? Bool)
        }

        return (version, date, autoScans)
    }

    private static func pluginName(from imagePath: String) -> String {
        let last = (imagePath as NSString).lastPathComponent
        if last.hasPrefix("XProtectRemediator") {
            return String(last.dropFirst("XProtectRemediator".count))
        }
        return last.isEmpty ? "XProtect" : last
    }

    private static func parseLogDate(_ s: String) -> Date? {
        // Timestamps look like "2026-06-26 09:26:05.026280-0700". Drop the
        // fractional seconds and parse the rest with a fixed POSIX formatter.
        let cleaned = s.replacingOccurrences(
            of: #"\.\d+"#, with: "", options: .regularExpression)
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy-MM-dd HH:mm:ssZ"
        return fmt.date(from: cleaned)
    }
}

// MARK: - Shell helper

/// Minimal blocking subprocess runner for the read-only status tools. Returns
/// stdout as a string, or nil if the process couldn't launch. A watchdog
/// terminates anything that runs longer than `timeout` so a wedged tool can't
/// stall the scan task forever.
///
/// Not main-actor isolated by design — only called from the detached scan.
enum Shell {
    static func run(_ path: String, _ args: [String], timeout: TimeInterval = 5) -> String? {
        execute(path, args, timeout: timeout)?.output
    }

    /// Like `run`, but nil when the tool had to be stopped, whose output would be
    /// cut short: for callers that would read missing lines as "nothing there".
    /// Many tools exit non-zero just to say they found nothing; `successOnly` is
    /// for the ones where that means failure.
    static func complete(
        _ path: String, _ args: [String], timeout: TimeInterval = 5, successOnly: Bool = false
    ) -> String? {
        guard let r = execute(path, args, timeout: timeout), r.exit != nil, !successOnly || r.exit == 0 else { return nil }
        return r.output
    }

    /// `exit` is nil when the tool was killed rather than finishing.
    private static func execute(
        _ path: String, _ args: [String], timeout: TimeInterval
    ) -> (output: String?, exit: Int32?)? {
        guard FileManager.default.isExecutableFile(atPath: path) else { return nil }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = args
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice

        do {
            try proc.run()
        } catch {
            return nil
        }

        let watchdog = DispatchWorkItem {
            if proc.isRunning { proc.terminate() }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: watchdog)

        // Read before waiting so a large output can't deadlock against the
        // pipe buffer; EOF arrives when the process exits or is terminated.
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        watchdog.cancel()
        return (String(data: data, encoding: .utf8),
                proc.terminationReason == .exit ? proc.terminationStatus : nil)
    }
}

extension Publisher where Failure == Never {
    /// Delivers once the change has taken effect. `@Published` announces a value
    /// just before storing it, so a subscriber that reads the property back (as
    /// ours do, through helpers) would act on the old setting.
    func afterChange() -> some Publisher<Output, Never> {
        receive(on: DispatchQueue.main)
    }
}
