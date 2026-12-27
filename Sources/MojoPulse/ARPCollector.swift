import Foundation
import Combine

/// Passive local-network watcher. Reads the kernel ARP neighbor cache
/// (`arp -an`) plus the default route — it sends no packets, needs no root, and
/// does NOT trip macOS Local Network privacy (that gates *sending* to the LAN,
/// not reading a cache the OS already populated).
///
/// Shape mirrors SecurityCollector: it runs its own slow scan loop off the main
/// tick, exposes an immutable `.current` snapshot, and calls `onChange` (wired
/// to SignalAggregator.forceTick) so a freshly-seen device surfaces promptly
/// rather than waiting for the next periodic tick. Off by default via
/// `Settings.lanWatchEnabled`; when off it holds an empty snapshot and idles.
@MainActor
final class ARPCollector: ObservableObject {
    @Published private(set) var current: LANSnapshot = .empty

    /// Transient active-probe results, keyed by device id (MAC). Deliberately a
    /// SEPARATE published surface from `current` so live, churning probe state
    /// never diffs the LAN snapshot and wakes the detector engine.
    @Published private(set) var probeResults: [String: ProbeResult] = [:]

    /// Whether the network has been looked at since the watch was switched on.
    /// Tells "still scanning" from "scanned, and nothing is there".
    @Published private(set) var scannedOnce = false

    /// Called whenever the snapshot changes. Hooked to forceTick so new-device
    /// and gateway-MAC incidents fire without waiting for the 5 s cadence.
    var onChange: (() -> Void)?

    private let settings: Settings
    private let wifi: WiFiCollector
    private let baseline: LANBaselineStore
    /// For networks that are not the user's: gone when Pulse quits.
    private let passing = LANBaselineStore(database: nil)
    /// Whether the user called this network theirs. Nil when they did not say.
    var isMine: (String) -> Bool? = { _ in nil }
    /// A finished scan that got an answer, with the device it was for.
    var onScan: ((String, AroundMemory.Scan) -> Void)?
    /// Every reading, changed or not, so time spent here can be counted.
    var onRead: ((LANSnapshot) -> Void)?
    private let interval: TimeInterval
    private let newWindow: TimeInterval = 3600   // a device reads as "new" for 1h
    private let gatewayFreshness: TimeInterval = 600  // a prior gateway unseen this long is "gone", not a change
    private let identityTTL: TimeInterval = 600  // drop a Bonjour identity unseen this long

    private var task: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()

    // rescan coalescing — many sources trigger rescan(); run one at a time.
    private var rescanInFlight = false
    private var rescanRequested = false
    private var lastNetworkKey: String?
    private var lastDBPrune: Date = .distantPast

    /// Active Bonjour identity layer (opt-in via Settings.lanIdentifyEnabled).
    let identifier = BonjourIdentifier()

    /// On-demand active prober (opt-in via Settings.lanActiveProbeEnabled).
    private let prober = ActiveProber()

    init(settings: Settings, wifi: WiFiCollector, baseline: LANBaselineStore,
         interval: TimeInterval = 15) {
        self.settings = settings
        self.wifi = wifi
        self.baseline = baseline
        self.interval = interval
        // A learned Bonjour identity (or a denial) re-merges into the snapshot.
        identifier.onChange = { [weak self] in self?.rescan() }
        // Probe progress republishes its own surface — NOT a snapshot rescan, so
        // it never wakes the detectors.
        prober.onChange = { [weak self] in
            guard let self else { return }
            let before = self.probeResults; self.probeResults = self.prober.results
            for (id, r) in self.probeResults where r.state == .done && r.answered && before[id]?.state == .running {
                self.onScan?(id, .init(at: r.finishedAt ?? Date(), took: (r.finishedAt ?? Date()).timeIntervalSince(r.startedAt), tried: r.portsTried, open: r.openPorts.map { .init(port: $0.port, title: $0.banner) }))
            }
        }
    }

    func start() {
        // React to the toggle: enabling kicks an immediate scan; disabling
        // stops the loop and clears the snapshot so detectors go quiet.
        settings.$lanWatchEnabled
            .dropFirst()
            .afterChange()
            .sink { [weak self] on in
                guard let self else { return }
                if on { self.scheduleLoop(); self.syncIdentifier(); self.rescan() }
                else { self.stopLoop(); self.identifier.stop(); self.clear() }
            }
            .store(in: &cancellables)

        // The identify toggle starts/stops the Bonjour layer (which triggers the
        // Local Network prompt on first use) and re-scans to merge/clear names.
        settings.$lanIdentifyEnabled
            .dropFirst()
            .afterChange()
            .sink { [weak self] _ in
                guard let self else { return }
                self.syncIdentifier()
                self.rescan()
            }
            .store(in: &cancellables)

        if settings.lanWatchEnabled { scheduleLoop(); syncIdentifier(); rescan() }
    }

    func stop() { stopLoop(); identifier.stop(); prober.reset() }

    // MARK: - Active probe (user-initiated, single device)

    /// Run an on-demand active probe of one device. Double-gated: does nothing
    /// unless both the LAN watch and the active-probe master switch are on. The
    /// consent flow is enforced by the UI; this is the engine entry point.
    /// False when it did not start.
    @discardableResult func probeDevice(_ device: LANDevice, tier: ProbeResult.Tier) -> Bool {
        // Gated in the engine (not just the UI): master switch, per-network consent,
        // and only on a network the user called their own. Strangers are never scanned.
        guard settings.lanWatchEnabled, settings.lanActiveProbeEnabled, isMine(current.networkKey) == true,
              settings.hasAcceptedProbeConsent(forNetwork: current.networkKey) else { return false }
        let onLink = ActiveProber.resolverIsOnLink(gatewayIP: current.gatewayIP)
        prober.probe(device: device, tier: tier, resolverOnLink: onLink)
        return true
    }

    /// Cancel any in-flight probe (e.g. the detail sheet was closed).
    func cancelProbe() { prober.cancel() }

    var isProbing: Bool { probeResults.values.contains { $0.state == .running } }

    func probeResult(for device: LANDevice) -> ProbeResult? { probeResults[device.id] }

    // MARK: - Custom names (user-assigned)

    /// Set or clear a device's user-given name. Persisted by the baseline store,
    /// then folded into `current` in place so the inventory relabels instantly —
    /// WITHOUT firing `onChange`, so renaming never wakes the detector engine.
    func setCustomName(_ name: String?, for device: LANDevice) { setCustomName(name, mac: device.mac, kind: device.kind, id: device.id) }
    /// Also for a device that is not here right now.
    func setCustomName(_ name: String?, mac: String, kind: MACKind, id: String) {
        baseline.setCustomName(name, mac: mac, kind: kind, networkKey: current.networkKey)
        let resolved = baseline.customName(mac: mac, kind: kind, networkKey: current.networkKey)
        var snap = current
        snap.devices = snap.devices.map { d in
            guard d.id == id else { return d }
            var copy = d; copy.customName = resolved; return copy
        }
        current = snap   // republishes to the view; no onChange → no detector tick
    }

    /// Bonjour identification runs only when both watch and identify are on.
    private func syncIdentifier() {
        if settings.lanWatchEnabled && settings.lanIdentifyEnabled { identifier.start() }
        else { identifier.stop() }
    }

    private func stopLoop() { task?.cancel(); task = nil }

    private func clear() {
        prober.reset()
        if scannedOnce { scannedOnce = false }
        if current != .empty { current = .empty; onChange?() }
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

    /// Take one scan now. The shell-outs run off-main; the parse + baseline
    /// diff fold back onto the main actor.
    func rescan() {
        guard settings.lanWatchEnabled else { clear(); return }
        // Coalesce: the 15s loop, settings sinks, and Bonjour identity updates all
        // call rescan(). Run at most one at a time and collapse the rest into a
        // single trailing scan, so concurrent scans can't interleave baseline
        // writes or clobber the snapshot out of order.
        if rescanInFlight { rescanRequested = true; return }
        rescanInFlight = true
        let ssid = wifi.current.ssid
        Task { @MainActor [weak self] in
            guard let self else { return }
            let arpOut = await Task.detached { Shell.complete("/usr/sbin/arp", ["-an"]) }.value
            let gatewayIP = await Task.detached { ARPCollector.defaultGateway() }.value
            // A failed read isn't an empty network: keep what we had.
            if self.settings.lanWatchEnabled, let arpOut {
                self.ingest(arpOut: arpOut, gatewayIP: gatewayIP, ssid: ssid)
            }
            self.rescanInFlight = false
            if self.rescanRequested { self.rescanRequested = false; self.rescan() }
        }
    }

    func ingest(arpOut: String, gatewayIP: String?, ssid: String?) {
        let now = Date()
        // Per-network identity. SSID is nil on Ethernet or when Location is
        // denied, so fall back to the gateway IP rather than collapsing every
        // SSID-less network onto one shared "" baseline — which would diff the
        // office against the home baseline and fire a false gateway-MAC alarm.
        let key = ssid ?? gatewayIP.map { "net:\($0)" } ?? ""
        // A network change invalidates Bonjour identities learned on the old LAN.
        // Before the first one there was no old LAN, and what was heard is from here.
        if key != lastNetworkKey {
            if lastNetworkKey?.isEmpty == false { identifier.reset() }
            lastNetworkKey = key
            prober.reset()   // probe results from the old LAN can't carry over
        }
        // Expire stale Bonjour identities so a departed device's name can't stick
        // to whatever later reuses its IP.
        identifier.prune(olderThan: now.addingTimeInterval(-identityTTL))
        // Bound on-disk growth: drop devices unseen for 90 days, at most hourly.
        if now.timeIntervalSince(lastDBPrune) > 3600 {
            lastDBPrune = now
            baseline.prune(before: now.addingTimeInterval(-90 * 24 * 3600))
        }
        // When this network was first baselined (nil = never). A device is "new"
        // only if first seen AFTER this, so the very first scan of a network
        // primes silently instead of flagging everything that's already there.
        let store = memory(for: key)
        let establishedAt = store.establishedAt(ssid: key)

        // macOS lists this Mac in the same table, under its own address.
        let (rows, own) = ARPCollector.others(arpOut, mine: ARPCollector.ownAddresses())
        var devices: [LANDevice] = [], read: [(ip: String, mac: String, kind: MACKind, isGW: Bool, first: Date)] = []
        for (ip, mac) in rows {
            let kind = ARPCollector.classify(mac)
            // Drop 224.x / mDNS group rows and unresolved (silent) ARP slots.
            if kind == .multicast || kind == .incomplete { continue }
            let isGW = (gatewayIP != nil && ip == gatewayIP)
            let (firstSeen, _) = store.observe(
                ssid: key, mac: mac, ip: ip, isGateway: isGW, at: now)
            read.append((ip, mac, kind, isGW, firstSeen))
        }
        // The router tells which older names this network had. Somebody known from
        // then is not new, and has been here since then.
        let family = establishedAt == nil && read.allSatisfy { !$0.isGW } ? [:] : store.family(ssid: key)
        for (ip, mac, kind, isGW, here) in read {
            let firstSeen = min(here, family[mac] ?? here)
            // New = appeared after the network was baselined and still inside the
            // window. Keying on the persisted firstSeen (not a one-shot insert
            // flag) keeps the card up for the whole window instead of vanishing
            // on the next scan, while the "> establishedAt" test avoids re-
            // flagging the whole priming batch.
            let isNew = !isGW
                && (establishedAt.map { firstSeen > $0 } ?? false)
                && now.timeIntervalSince(firstSeen) < newWindow
            let identity = identifier.identity(forIP: ip, mac: mac)
            devices.append(LANDevice(
                ip: ip, mac: mac, kind: kind,
                vendor: OUILookup.vendor(forMAC: mac, kind: kind),
                name: identity?.name,
                model: identity?.model,
                services: identity.map { $0.services.sorted() } ?? [],
                isGateway: isGW, firstSeen: firstSeen, lastSeen: now, isNew: isNew,
                customName: baseline.customName(mac: mac, kind: kind, networkKey: key)))
        }

        let gwMAC = devices.first(where: { $0.isGateway })?.mac
        // Only a recently-seen prior gateway counts as a change — otherwise a
        // one-time benign router swap latches the alarm forever once the old box
        // stops answering ARP.
        let priorGW = gwMAC.flatMap {
            store.priorGatewayMAC(ssid: key, current: $0,
                                     freshSince: now.addingTimeInterval(-gatewayFreshness))
        }

        let snapshot = LANSnapshot(
            ssid: ssid,
            networkKey: key,
            devices: devices.sorted {
                $0.ip.compare($1.ip, options: .numeric) == .orderedAscending
            },
            gatewayIP: gatewayIP,
            gatewayMAC: gwMAC,
            priorGatewayMAC: priorGW,
            discovery: settings.lanIdentifyEnabled
                ? (identifier.denied ? .denied : .active)
                : .off,
            own: own
        )
        let changed = snapshot != current
        current = snapshot
        if !scannedOnce { scannedOnce = true }
        onRead?(snapshot)
        if changed { onChange?() }
    }

    /// Only the user's own networks go on the disk, and those an older Pulse already knew.
    private func memory(for key: String) -> LANBaselineStore {
        switch isMine(key) {
        case true?: baseline
        case false?: passing
        case nil: baseline.establishedAt(ssid: key) != nil ? baseline : passing
        }
    }
    /// When this network was first seen, wherever that is written down.
    func since(_ key: String) -> Date? {
        let m = memory(for: key), own = m.establishedAt(ssid: key)
        return own.map { min($0, m.family(ssid: key).values.min() ?? $0) }
    }
    /// The user said whose network this is. What was only in memory is written down, or what was written down is gone.
    func decided(_ key: String, mine: Bool) {
        if mine { for d in current.devices where current.networkKey == key { _ = baseline.observe(ssid: key, mac: d.mac, ip: d.ip, isGateway: d.isGateway, at: d.firstSeen) } } else { baseline.forget(ssid: key) }
        rescan()
    }

    #if DEBUG
    func preview(_ s: LANSnapshot, probes: [String: ProbeResult] = [:]) { current = s; scannedOnce = true; probeResults = probes }
    #endif

    // MARK: - Parsing / classification (pure, unit-testable)

    /// Classify a normalized MAC by its first-octet bits.
    nonisolated static func classify(_ mac: String) -> MACKind {
        guard mac != "(incomplete)" else { return .incomplete }
        guard let first = mac.split(separator: ":").first,
              let b = Int(first, radix: 16) else { return .incomplete }
        if b & 0x01 != 0 { return .multicast }     // group/multicast bit
        if b & 0x02 != 0 { return .randomized }    // locally-administered bit
        return .global
    }

    /// Parse one `arp -an` line into (ip, normalized-mac). MAC octets from `arp`
    /// drop leading zeros ("a" not "0a"), so we re-pad to a stable 2-hex form.
    /// Example line: `? (192.168.0.1) at f0:a7:31:a:4a:84 on en0 ifscope [ethernet]`
    nonisolated static func parseARP(_ line: String) -> (ip: String, mac: String)? {
        guard let lp = line.firstIndex(of: "("),
              let rp = line.firstIndex(of: ")"), lp < rp else { return nil }
        let ip = String(line[line.index(after: lp)..<rp])
        guard ip.contains(".") else { return nil }   // IPv4 only here
        guard let atR = line.range(of: " at ") else { return (ip, "(incomplete)") }
        let rest = line[atR.upperBound...]
        let tok = rest.split(separator: " ", maxSplits: 1).first.map(String.init) ?? ""
        if tok.isEmpty || tok == "(incomplete)" { return (ip, "(incomplete)") }
        let octets = tok.split(separator: ":").map {
            String(format: "%02x", Int($0, radix: 16) ?? 0)
        }
        guard octets.count == 6 else { return (ip, "(incomplete)") }
        return (ip, octets.joined(separator: ":"))
    }

    /// Everybody in the table but this Mac, and the hardware addresses this Mac uses.
    nonisolated static func others(_ arp: String, mine: Set<String>) -> (rows: [(ip: String, mac: String)], own: [String]) {
        let all = arp.split(separator: "\n").compactMap { parseARP(String($0)) }
        return (all.filter { !mine.contains($0.ip) }, Set(all.filter { mine.contains($0.ip) && $0.mac != "(incomplete)" }.map(\.mac)).sorted())
    }
    nonisolated static func ownAddresses() -> Set<String> {
        var list: UnsafeMutablePointer<ifaddrs>?, out: Set<String> = []; guard getifaddrs(&list) == 0 else { return [] }; defer { freeifaddrs(list) }
        var p = list
        while let c = p {
            p = c.pointee.ifa_next; guard let a = c.pointee.ifa_addr, a.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(a, socklen_t(a.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 { out.insert(String(cString: host)) }
        }
        return out
    }

    /// The LAN gateway IP — found on the PHYSICAL interface (en*), not the
    /// global default route. This matters because an active VPN owns the global
    /// default (its gateway is a `utun` link, not your router); the routing table
    /// still carries the real `default → <router> → en0` entry alongside it, and
    /// that's the one we want. Returns nil if no physical default route exists.
    ///
    /// Parses `netstat -rn -f inet`, e.g.:
    ///     default   link#30        UCSg    utun4      <- VPN, skipped (not an IP)
    ///     default   192.168.0.1    UGScIg  en0        <- this one
    nonisolated static func defaultGateway() -> String? {
        guard let out = Shell.run("/usr/sbin/netstat", ["-rn", "-f", "inet"]) else { return nil }
        for line in out.split(separator: "\n") {
            let f = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            guard f.count >= 4, f[0] == "default",
                  f[1].contains("."),            // a real IP, not a link# entry
                  f[3].hasPrefix("en") else { continue }   // physical Ethernet/Wi-Fi only
            return f[1]
        }
        return nil
    }
}
