import Foundation

/// User-tunable preferences. There is no settings *window* — these are the
/// handful of toggles that live inline at the bottom of the popover, backed
/// by UserDefaults so they survive restart. Kept deliberately tiny; if this
/// grows past a dozen keys it should graduate to its own pane.
///
/// Defaults are registered (not hard-assigned) so a fresh install reads the
/// intended "on" state without us having to special-case first launch.
@MainActor
final class Settings: ObservableObject {
    private let defaults: UserDefaults

    private enum Key {
        static let securityMonitoring = "security.monitoringEnabled"
        static let notifications = "notifications.enabled"
        static let runawayAlerts = "process.runawayAlertsEnabled"
        static let developerMode = "process.developerMode"
        static let calmDot = "ui.calmDot"
        static let theme = "ui.theme"
        static let geoLookup = "network.geoLookupEnabled"
        static let connectionAlerts = "network.connectionAlertsEnabled"
        static let sentinel = "network.sentinelEnabled"
        static let sentinelBatteryPause = "network.sentinelPauseOnBattery"
        static let lanWatch = "network.lanWatchEnabled"
        static let lanIdentify = "network.lanIdentifyEnabled"
        static let lanNewDeviceAlerts = "network.lanNewDeviceAlertsEnabled"
        static let lanActiveProbe = "network.lanActiveProbeEnabled"
        static let airScan = "around.airScanAllowed"
        static let gadgetKnocks = "around.gadgetKnocksAllowed"
        static let lanProbeConsentVersion = "network.lanProbeConsentVersion"
        static let lanProbeAckNetwork = "network.lanProbeAckNetwork"
        static let lanProbeAckNetworks = "network.lanProbeAckNetworks"
        static let bluetoothInventory = "network.bluetoothInventoryEnabled"
        static let bluetoothWatch = "network.bluetoothWatchEnabled"
        static let appCheckWatchDownloads = "appcheck.watchDownloads"
        static let appCheckWatchDesktop = "appcheck.watchDesktop"
        static let badAddOns = "addons.lookForBad"
        static let aiTools = "addons.watchAITools"
    }

    /// Version of the active-probe consent text. Bump if the warning's meaning
    /// materially changes, to force everyone through the dialog again.
    static let probeConsentVersion = 1

    /// Master switch for the whole security/posture subsystem. When off, the
    /// SecurityCollector stops scanning and clears its snapshot, so every
    /// security detector naturally goes quiet.
    @Published var securityMonitoringEnabled: Bool {
        didSet { defaults.set(securityMonitoringEnabled, forKey: Key.securityMonitoring) }
    }

    /// Whether to surface incidents as system notifications (which mirror to a
    /// paired Apple Watch / lock screen). Detection still happens when off;
    /// this only gates delivery.
    @Published var notificationsEnabled: Bool {
        didSet { defaults.set(notificationsEnabled, forKey: Key.notifications) }
    }

    /// Whether to alert on a single process that pegs the CPU for a sustained
    /// stretch. Also controls the light periodic process sampling that detects
    /// it; off = zero idle process-sampling cost.
    @Published var runawayAlertsEnabled: Bool {
        didSet { defaults.set(runawayAlertsEnabled, forKey: Key.runawayAlerts) }
    }

    /// Stay quiet about compilers, package folders and local builds.
    @Published var developerMode: Bool {
        didSet { defaults.set(developerMode, forKey: Key.developerMode); ProcessPosture.developerMode = developerMode }
    }

    /// The color of the dot while nothing needs the user. An alert always has its own.
    @Published var calmDot: CalmDot {
        didSet { defaults.set(calmDot.rawValue, forKey: Key.calmDot) }
    }

    /// Light, dark, or the same as the Mac.
    @Published var theme: PulseTheme {
        didSet { defaults.set(theme.rawValue, forKey: Key.theme) }
    }

    /// Whether the Network Activity tool may look up remote IPs (country, host,
    /// threat flags) via mojoverify. This is the ONE feature that sends data off
    /// the Mac, so it's OFF by default and only ever sends *public* remote IPs.
    /// When off, the connection list still works fully — just without geo.
    @Published var geoLookupEnabled: Bool {
        didSet { defaults.set(geoLookupEnabled, forKey: Key.geoLookup) }
    }

    /// Whether the connection watcher may check where apps are connecting
    /// (flagged destinations + new-country notes). OFF by default: like the
    /// map's geo lookups it sends destination IPs (public ones only, never
    /// payloads) to mojoverify, cached locally. When off, the watcher idles
    /// and both connection detectors go quiet.
    @Published var connectionAlertsEnabled: Bool {
        didSet { defaults.set(connectionAlertsEnabled, forKey: Key.connectionAlerts) }
    }

    /// Passive network-degradation watch: tiny pings to the router + rotating
    /// internet anchors (~1–2 MB/day) that learn this network's usual and warn
    /// when latency/loss/queueing drift above it. ON by default — it's quieter
    /// than the reachability probes that always run, and nothing leaves the
    /// Mac beyond the pings themselves.
    /// Offer a trust report when a new app/installer lands in ~/Downloads.
    /// Ships ON — the one-time macOS Downloads-folder consent prompt is the
    /// gate, and this is the off-switch.
    @Published var appCheckWatchDownloads: Bool {
        didSet { defaults.set(appCheckWatchDownloads, forKey: Key.appCheckWatchDownloads) }
    }

    /// Also watch the Desktop (off by default; flipping it on triggers its
    /// own in-context macOS consent prompt).
    @Published var appCheckWatchDesktop: Bool {
        didSet { defaults.set(appCheckWatchDesktop, forKey: Key.appCheckWatchDesktop) }
    }

    /// Compare code packages, extensions and AI tools with a public list of known
    /// bad ones. It downloads the list, and sends nothing about this Mac.
    @Published var badAddOnsEnabled: Bool { didSet { defaults.set(badAddOnsEnabled, forKey: Key.badAddOns) } }
    /// Remember what each AI tool runs and where it goes, to tell when that changes.
    @Published var aiToolsWatched: Bool { didSet { defaults.set(aiToolsWatched, forKey: Key.aiTools) } }

    @Published var sentinelEnabled: Bool {
        didSet { defaults.set(sentinelEnabled, forKey: Key.sentinel) }
    }

    /// Pause the sentinel on battery power. ON by default.
    @Published var sentinelPauseOnBattery: Bool {
        didSet { defaults.set(sentinelPauseOnBattery, forKey: Key.sentinelBatteryPause) }
    }

    /// Master switch for the passive LAN watcher (ARP-based device inventory +
    /// new-device and gateway-MAC-change detection). OFF by default: it opens no
    /// listeners and needs no permissions, but it's a distinct feature the user
    /// opts into. When off, ARPCollector idles and its detectors go quiet.
    @Published var lanWatchEnabled: Bool {
        didSet { defaults.set(lanWatchEnabled, forKey: Key.lanWatch) }
    }

    /// Whether the LAN watcher may actively browse Bonjour/mDNS to put real
    /// names and device types on the inventory. OFF by default: unlike the
    /// passive ARP watch it sends packets, so it triggers macOS's Local Network
    /// permission prompt. When off (or denied), the inventory still works with
    /// vendor-from-MAC labels only.
    @Published var lanIdentifyEnabled: Bool {
        didSet { defaults.set(lanIdentifyEnabled, forKey: Key.lanIdentify) }
    }

    /// Whether to surface a card when a previously-unseen device joins the
    /// network. OFF by default — on busy, guest-heavy, or public networks this
    /// is noisy, so it's a power-user opt-in. The device inventory and the
    /// (rare, high-signal) gateway-MAC-change alarm don't depend on this.
    @Published var lanNewDeviceAlertsEnabled: Bool {
        didSet { defaults.set(lanNewDeviceAlertsEnabled, forKey: Key.lanNewDeviceAlerts) }
    }

    /// Master kill-switch for *active* device probing (the on-demand port scan +
    /// banner grab of a single user-chosen device). OFF by default and the most
    /// guarded toggle in the app: unlike everything else Pulse does, a probe
    /// reaches out and connects to another host. When off, the probe controls in
    /// the device detail view are hidden — Pulse cannot emit a single probe
    /// packet. Turning it on does NOT probe anything; each probe is still an
    /// explicit, per-device click behind its own consent.
    @Published var lanActiveProbeEnabled: Bool {
        didSet { defaults.set(lanActiveProbeEnabled, forKey: Key.lanActiveProbe) }
    }
    /// The user said yes to connecting to one Bluetooth device to scan it.
    @Published var airScanAllowed: Bool { didSet { defaults.set(airScanAllowed, forKey: Key.airScan) } }
    /// The user said yes to asking one gadget every two seconds whether it is there.
    @Published var gadgetKnocksAllowed: Bool { didSet { defaults.set(gadgetKnocksAllowed, forKey: Key.gadgetKnocks) } }

    /// Whether the Network Visibility panel lists the Bluetooth devices paired
    /// with this Mac. OFF by default: enumerating paired devices can prompt for
    /// Bluetooth access, so it's an explicit opt-in like the rest of the
    /// network-watch family. When off, the panel's Bluetooth section is hidden.
    /// Listen for trackers that go along and for new keyboards. Off until the user
    /// presses Start watching: macOS asks for Bluetooth then.
    @Published var bluetoothWatchEnabled: Bool {
        didSet { defaults.set(bluetoothWatchEnabled, forKey: Key.bluetoothWatch) }
    }
    @Published var bluetoothInventoryEnabled: Bool {
        didSet { defaults.set(bluetoothInventoryEnabled, forKey: Key.bluetoothInventory) }
    }

    /// Whether the user has accepted the active-probe warning **for this network**
    /// at the current consent version. Scoped per-network (by the LAN snapshot's
    /// `networkKey`) so moving to an unfamiliar Wi-Fi re-surfaces the "are you
    /// authorized here?" check rather than carrying a home-network acceptance into
    /// a coffee-shop or corporate LAN.
    func hasAcceptedProbeConsent(forNetwork networkKey: String) -> Bool {
        defaults.integer(forKey: Key.lanProbeConsentVersion) >= Settings.probeConsentVersion
            && probeNetworks.contains(Settings.consentKey(for: networkKey))
    }

    /// A yes on one network does not end the one given on another. Older versions kept one name.
    private var probeNetworks: [String] { [defaults.string(forKey: Key.lanProbeAckNetwork) ?? ""].filter { !$0.isEmpty } + (defaults.stringArray(forKey: Key.lanProbeAckNetworks) ?? []) }

    /// Persist that the user accepted the probe warning for `networkKey`.
    func recordProbeConsent(forNetwork networkKey: String) {
        let key = Settings.consentKey(for: networkKey), old = defaults.integer(forKey: Key.lanProbeConsentVersion) >= Settings.probeConsentVersion ? probeNetworks : []
        defaults.set(Settings.probeConsentVersion, forKey: Key.lanProbeConsentVersion)
        defaults.set(Array((old.filter { $0 != key } + [key]).suffix(50)), forKey: Key.lanProbeAckNetworks)
    }

    /// Normalize the per-network consent key. SSID-less, gateway-less networks have
    /// an empty `networkKey`; map them to a stable sentinel so consent can persist
    /// instead of re-prompting on every probe.
    private static func consentKey(for networkKey: String) -> String {
        networkKey.isEmpty ? "local:no-network" : networkKey
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Key.securityMonitoring: true,
            Key.notifications: true,
            Key.runawayAlerts: true,
            Key.developerMode: true,
            Key.calmDot: CalmDot.green.rawValue,
            Key.theme: PulseTheme.system.rawValue,
            Key.geoLookup: false,
            Key.connectionAlerts: false,
            Key.sentinel: true,
            Key.sentinelBatteryPause: true,
            Key.lanWatch: false,
            Key.lanIdentify: false,
            Key.lanNewDeviceAlerts: false,
            Key.lanActiveProbe: false,
            Key.lanProbeConsentVersion: 0,
            Key.lanProbeAckNetwork: "",
            Key.bluetoothInventory: false,
            Key.bluetoothWatch: false,
            Key.appCheckWatchDownloads: true,
            Key.appCheckWatchDesktop: false,
            Key.badAddOns: true,
            Key.aiTools: true
        ])
        // Assigning stored properties inside init does not fire didSet, so the
        // first read here won't redundantly write back the registered default.
        self.securityMonitoringEnabled = defaults.bool(forKey: Key.securityMonitoring)
        self.notificationsEnabled = defaults.bool(forKey: Key.notifications)
        self.runawayAlertsEnabled = defaults.bool(forKey: Key.runawayAlerts)
        self.developerMode = defaults.bool(forKey: Key.developerMode)
        ProcessPosture.developerMode = defaults.bool(forKey: Key.developerMode)
        self.calmDot = defaults.string(forKey: Key.calmDot).flatMap(CalmDot.init) ?? .green
        self.theme = defaults.string(forKey: Key.theme).flatMap(PulseTheme.init) ?? .system
        self.geoLookupEnabled = defaults.bool(forKey: Key.geoLookup)
        self.connectionAlertsEnabled = defaults.bool(forKey: Key.connectionAlerts)
        self.appCheckWatchDownloads = defaults.bool(forKey: Key.appCheckWatchDownloads)
        self.appCheckWatchDesktop = defaults.bool(forKey: Key.appCheckWatchDesktop)
        self.badAddOnsEnabled = defaults.bool(forKey: Key.badAddOns)
        self.aiToolsWatched = defaults.bool(forKey: Key.aiTools)
        self.sentinelEnabled = defaults.bool(forKey: Key.sentinel)
        self.sentinelPauseOnBattery = defaults.bool(forKey: Key.sentinelBatteryPause)
        self.lanWatchEnabled = defaults.bool(forKey: Key.lanWatch)
        self.lanIdentifyEnabled = defaults.bool(forKey: Key.lanIdentify)
        self.lanNewDeviceAlertsEnabled = defaults.bool(forKey: Key.lanNewDeviceAlerts)
        self.lanActiveProbeEnabled = defaults.bool(forKey: Key.lanActiveProbe)
        self.airScanAllowed = defaults.bool(forKey: Key.airScan)
        self.gadgetKnocksAllowed = defaults.bool(forKey: Key.gadgetKnocks)
        self.bluetoothInventoryEnabled = defaults.bool(forKey: Key.bluetoothInventory)
        self.bluetoothWatchEnabled = defaults.bool(forKey: Key.bluetoothWatch)
    }
}
