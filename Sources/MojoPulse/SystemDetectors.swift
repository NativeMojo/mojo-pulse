import Foundation

// All five system-resource detectors plus the InsecureNetworkDetector live
// here because they share a common pattern: read a value out of Signals,
// compare to a threshold (sometimes with a "sustained for N samples" window),
// emit an Incident or nil. None of them are large enough to deserve their
// own file; co-locating makes it easier to keep their thresholds in sync.
//
// Sustained-condition detectors keep a tiny rolling window of recent
// observations. CPU and runaway measure theirs in seconds, from timestamps,
// because ticks come every 5 s, every 2 s while a window is open, and whenever
// something forces one. Each also closes at a lower level than it opens at, so
// a value hovering around the threshold is one alert, not a stream of them.

// MARK: - CPU

/// Sustained-load detector. One incident whose severity moves:
///
///   opens  — system CPU > 85% averaged over the last 30 s
///   red    — system CPU > 95% averaged over the last 60 s
///   yellow again below 88%, closed below 70%
///
/// We average rather than "every sample over X" so a single dip doesn't
/// reset the streak and force the user to wait another 30 s for the warning.
/// One signature for both levels, so mute-forever works the way users expect
/// ("never warn me about CPU again").
@MainActor
final class CPUDetector: Detector {
    let id = "cpu.sustained"

    /// Load that drops and climbs again inside this is one event.
    static let reopenWindow: TimeInterval = 15 * 60

    private let isIgnored: IgnoreCheck
    private var window = TimeWindow(length: 60)
    private var level: IncidentSeverity?

    init(isIgnored: @escaping IgnoreCheck = { _, _ in false }) {
        self.isIgnored = isIgnored
    }

    func evaluate(signals: Signals) -> Incident? {
        if !window.add(signals.system.cpuPercent, at: signals.timestamp) { level = nil }

        let last30 = window.average(over: 30), last60 = window.average(over: 60)
        if let last60, last60 > (level == .issue ? 88 : 95) {
            level = .issue
        } else if let last30, last30 > (level == nil ? 85 : 70) {
            level = .watch
        } else {
            level = nil
        }

        guard let level else { return nil }
        let red = level == .issue
        // Mutes from when the two levels were separate alerts.
        guard !isIgnored(red ? "cpu:sustained:issue" : "cpu:sustained:watch", signals.timestamp) else { return nil }
        return Incident(
            category: .cpu,
            severity: level,
            detectorID: id,
            templateKey: red ? "cpu.sustained.issue" : "cpu.sustained.watch",
            context: context(pct: (red ? last60 : last30) ?? signals.system.cpuPercent, signals: signals),
            signature: "cpu:sustained",
            startedAt: signals.timestamp,
            reopenWindow: Self.reopenWindow
        )
    }

    /// Attaches the heaviest process as `topProcess` when one is clearly
    /// dominant (≥20% of a core), so the card can name the culprit.
    private func context(pct: Double, signals: Signals) -> [String: String] {
        var ctx = ["pct": String(format: "%.0f", pct)]
        if let p = signals.processes.topByCPU.first, p.cpuPercent >= 20 {
            ctx["topProcess"] = "\(p.appName) (\(p.cpuDisplay))"; ctx["appPath"] = p.path
        }
        return ctx
    }
}

/// Averages of a value over the last N seconds, however unevenly it's sampled.
/// Each reading counts for the time since the one before it, which is what a
/// CPU percentage measures.
struct TimeWindow {
    /// A longer silence than this means the Mac slept or sampling stopped, and
    /// nothing before it says anything about now.
    static let maxGap: TimeInterval = 30

    let length: TimeInterval
    private var spans: [(start: Date, end: Date, value: Double)] = []
    private var last: Date?

    init(length: TimeInterval) { self.length = length }

    /// Returns false when a gap (or a clock change) made it start over.
    @discardableResult
    mutating func add(_ value: Double, at now: Date) -> Bool {
        defer { last = now }
        guard let last else { return true }
        let gap = now.timeIntervalSince(last)
        guard gap >= 0, gap <= Self.maxGap else {
            spans.removeAll()
            return false
        }
        if gap > 0 { spans.append((last, now, value)) }
        let oldest = now.addingTimeInterval(-length)
        spans.removeAll { $0.end <= oldest }
        return true
    }

    /// nil until the window is (nearly) covered, so a few seconds of load right
    /// after launch can't pass for a sustained average.
    func average(over seconds: TimeInterval) -> Double? {
        guard let last else { return nil }
        let from = last.addingTimeInterval(-seconds)
        var weight = 0.0, sum = 0.0
        for s in spans where s.end > from {
            let w = s.end.timeIntervalSince(max(s.start, from))
            weight += w
            sum += w * s.value
        }
        return weight >= seconds * 0.9 ? sum / weight : nil
    }
}

// MARK: - Memory

/// Translates the kernel's memory-pressure signal into an incident. We
/// trust the OS classification rather than rolling our own threshold over
/// page counts — Apple's pressure level is the same number Activity Monitor
/// shows and it factors in things (compression efficiency, swap rate) that
/// a naive used-vs-total ratio would miss.
@MainActor
final class MemoryDetector: Detector {
    let id = "memory.pressure"

    func evaluate(signals: Signals) -> Incident? {
        switch signals.system.memoryPressure {
        case .normal:
            return nil
        case .warn:
            return Incident(
                category: .memory,
                severity: .watch,
                detectorID: id,
                templateKey: "memory.warn",
                context: contextFor(signals),
                signature: "memory:warn",
                startedAt: signals.timestamp
            )
        case .critical:
            return Incident(
                category: .memory,
                severity: .issue,
                detectorID: id,
                templateKey: "memory.critical",
                context: contextFor(signals),
                signature: "memory:critical",
                startedAt: signals.timestamp
            )
        }
    }

    private func contextFor(_ signals: Signals) -> [String: String] {
        let s = signals.system
        let usedGB = Double(s.memoryUsedBytes) / 1_073_741_824
        let totalGB = Double(s.memoryTotalBytes) / 1_073_741_824
        var ctx = [
            "used": String(format: "%.1f", usedGB),
            "total": String(format: "%.0f", totalGB)
        ]
        // The app with everything it started: that is what quitting it frees.
        if let g = signals.processes.topGroupsByMemory.first {
            ctx["topProcess"] = "\(g.root.appName) (\(g.memoryDisplay))"; ctx["appPath"] = g.root.path
        } else if let p = signals.processes.topByMemory.first {
            ctx["topProcess"] = "\(p.appName) (\(p.memoryDisplay))"; ctx["appPath"] = p.path
        }
        return ctx
    }
}

// MARK: - Swap

/// Fires only when swap usage is non-trivial AND macOS is reporting memory
/// pressure as warn/critical. Swap on its own is not a problem signal —
/// the kernel proactively pages out idle memory to keep the working set
/// hot, and on a high-RAM Mac you can carry several GB of resident swap
/// indefinitely with everything humming. The bad situation is "pressure
/// is rising AND the system is being forced to lean on disk for working
/// memory", which the combined gate captures.
///
/// When this fires, the MemoryDetector is firing too — that's intentional.
/// The two cards together tell a complete story: "pressure is the symptom,
/// swap is the consequence". The MemoryDetector explains *what* is wrong;
/// this detector adds the *how much it's costing you* detail.
@MainActor
final class SwapDetector: Detector {
    let id = "swap.heavy"

    private var window: [UInt64] = []
    private let maxWindow = 6  // ~30 s

    private let watchThresholdBytes: UInt64 = 2 * 1_073_741_824   // 2 GB
    private let issueThresholdBytes: UInt64 = 8 * 1_073_741_824   // 8 GB

    func evaluate(signals: Signals) -> Incident? {
        let used = signals.system.swapUsedBytes
        window.append(used)
        if window.count > maxWindow { window.removeFirst(window.count - maxWindow) }

        // Gate: if the kernel is happy, swap usage is benign. Skip evaluation
        // entirely — including window updates above, which we keep so the
        // moment pressure does rise we already have a sustained sample.
        guard signals.system.memoryPressure != .normal else { return nil }

        // Only judge once the window is full so we don't fire on the first
        // tick after launch (when buffer is short and a single high sample
        // would be enough).
        guard window.count >= maxWindow else { return nil }
        let minInWindow = window.min() ?? 0

        if minInWindow >= issueThresholdBytes {
            return makeIncident(.issue, "swap.severe", used: used, signals: signals)
        }
        if minInWindow >= watchThresholdBytes {
            return makeIncident(.watch, "swap.heavy", used: used, signals: signals)
        }
        return nil
    }

    private func makeIncident(_ sev: IncidentSeverity, _ key: String, used: UInt64, signals: Signals) -> Incident {
        Incident(
            category: .swap,
            severity: sev,
            detectorID: id,
            templateKey: key,
            context: ["used": Self.formatBytes(used)],
            signature: "swap:\(sev.rawValue)",
            startedAt: signals.timestamp
        )
    }

    private static func formatBytes(_ b: UInt64) -> String {
        let gb = Double(b) / 1_073_741_824
        return String(format: "%.1f GB", gb)
    }
}

// MARK: - Battery

/// Plugged in, and still running down: the Mac uses more than the charger
/// gives. `FallWatch` decides when; this puts it into an incident. Its own
/// detector, so a worn battery's standing notice never hides it.
@MainActor
final class ChargerDetector: Detector {
    let id = "charger"
    /// The readings move all the time; the alert's numbers once a minute.
    private var shown: (context: [String: String], at: Date, fall: ChargeFall)?

    func evaluate(signals: Signals) -> Incident? {
        guard let b = signals.system.battery, b.isPluggedIn, let fall = b.fall else { shown = nil; return nil }
        let now = signals.timestamp
        if shown == nil || shown!.fall.low != fall.low || shown!.fall.isAlmostEmpty != fall.isAlmostEmpty || shown!.fall.since != fall.since || now.timeIntervalSince(shown!.at) >= 60 {
            shown = (Self.context(b, fall, signals.processes, now), now, fall)
        }
        return Incident(category: .battery, severity: fall.isAlmostEmpty ? .issue : .watch, detectorID: id,
                        templateKey: fall.isAlmostEmpty ? "battery.chargerCritical" : "battery.charger",
                        context: shown!.context, signature: "battery:charger", startedAt: fall.since, reopenWindow: 15 * 60)
    }

    static func context(_ b: BatterySnapshot, _ fall: ChargeFall, _ processes: ProcessSnapshot, _ now: Date) -> [String: String] {
        // Dismissing it holds until the next fall, or until 10%.
        var c = ["pct": String(b.percent), "from": String(fall.from), "low": String(fall.low), "evidence_ts": String(Int((fall.almostEmptyAt ?? fall.since).timeIntervalSince1970))]
        c["left"] = fall.minutesLeft.map(String.init); c["charger"] = b.adapterWatts.map(String.init)
        if let i = fall.incoming, let u = fall.used, u.rounded() > i.rounded() {
            c["in"] = String(Int(i.rounded())); c["used"] = String(Int(u.rounded()))
            c["advice"] = ChargerAdvice.watts(using: u, have: b.adapterWatts).map(String.init)
        }
        let apps = busiest(processes, now)
        if !apps.isEmpty { c["apps"] = apps.joined(separator: "\n") }
        return c
    }

    /// Up to three programs using a good part of a core, that a person can quit.
    static func busiest(_ p: ProcessSnapshot, _ now: Date) -> [String] {
        guard let at = p.sampledAt, now.timeIntervalSince(at) < 300 else { return [] }
        let system: Set<String> = ["kernel_task", "WindowServer", "launchd"]
        return p.topGroupsByCPU.filter { $0.cpuPercent >= 20 && !system.contains($0.name) }.map(\.name).reduce(into: []) { if !$0.contains($1), $0.count < 3 { $0.append($1) } }
    }
}

/// Battery alerts come in two flavors:
///
///   1. Charge level — discharging and getting low.
///   2. Health — the OS reports the cell is degraded.
///
/// We emit at most one battery incident at a time. Health takes precedence
/// because "your battery needs servicing" is more important than "20% left,
/// please plug in" (the latter user already knows; the former they often
/// don't).
@MainActor
final class BatteryDetector: Detector {
    let id = "battery"
    private let isIgnored: IgnoreCheck
    private var lowAt: Date?, emptyAt: Date?

    init(isIgnored: @escaping IgnoreCheck = { _, _ in false }) { self.isIgnored = isIgnored }

    func evaluate(signals: Signals) -> Incident? {
        guard let battery = signals.system.battery else { return nil }

        // Charge alerts only while unplugged — a "low battery" warning during
        // active charging would be noise. Low and almost empty are one story; a
        // dismissal holds until the next one of them.
        let now = signals.timestamp
        if battery.isPluggedIn || battery.percent > 20 { lowAt = nil; emptyAt = nil }
        if !battery.isPluggedIn, battery.percent <= 20 {
            let empty = battery.percent <= 10
            if lowAt == nil { lowAt = now }
            if empty, emptyAt == nil { emptyAt = now }
            if !isIgnored(empty ? "battery:critical" : "battery:low", now) {
                var context = contextFor(battery)
                context["evidence_ts"] = String(Int((emptyAt ?? lowAt ?? now).timeIntervalSince1970))
                return Incident(category: .battery, severity: empty ? .issue : .watch, detectorID: id, templateKey: empty ? "battery.critical" : "battery.low",
                                context: context, signature: "battery:charge", startedAt: lowAt ?? now, reopenWindow: 3600)
            }
        }

        if battery.needsService, let condition = battery.healthCondition {
            return Incident(
                category: .battery,
                severity: .watch,
                detectorID: id,
                templateKey: "battery.serviceNeeded",
                context: ["condition": condition],
                signature: "battery:service:\(condition)",
                startedAt: signals.timestamp,
                reopenWindow: 12 * 3600
            )
        }

        // Capacity health — lowest priority, fires regardless of plug state. A
        // max capacity below ~80% of design is roughly where macOS itself shows
        // "Service Recommended". Persistent + per-signature so it's one calm,
        // mutable card, not a recurring alarm.
        if let health = battery.healthPercent, health > 0, health < 80 {
            var ctx = ["health": String(health)]
            if let cycles = battery.cycleCount { ctx["cycles"] = String(cycles) }
            return Incident(
                category: .battery,
                severity: .watch,
                detectorID: id,
                templateKey: "battery.health",
                context: ctx,
                signature: "battery:health:low",
                startedAt: signals.timestamp,
                reopenWindow: 12 * 3600
            )
        }
        return nil
    }

    private func contextFor(_ b: BatterySnapshot) -> [String: String] {
        var ctx = ["pct": String(b.percent)]
        if let mins = b.timeToEmptyMinutes {
            ctx["timeRemaining"] = formatMinutes(mins)
        }
        return ctx
    }

    private func formatMinutes(_ m: Int) -> String {
        if m < 60 { return "\(m) min" }
        let h = m / 60
        let rem = m % 60
        return rem == 0 ? "\(h)h" : "\(h)h \(rem)m"
    }
}

// MARK: - Disk

/// Free-space detector for the boot volume. Two thresholds:
///
///   watch — under 10% free
///   issue — under 5% free OR under 5 GB absolute
///
/// The absolute fallback matters on huge disks: 5% of a 4 TB drive is
/// 200 GB which isn't really an emergency, but on a 256 GB MBA 5% is
/// 12 GB and macOS will start refusing to boot updates around then.
@MainActor
final class DiskDetector: Detector {
    let id = "disk.free"

    private let absoluteIssueBytes = UInt64(5 * StorageSize.gigabyte)

    func evaluate(signals: Signals) -> Incident? {
        let s = signals.system
        guard s.diskTotalBytes > 0 else { return nil }
        // Room left is what counts: 5% of a big disk is still plenty.
        if s.diskFreeBytes < absoluteIssueBytes {
            return makeIncident(.issue, "disk.critical", signals: signals)
        }
        if Double(s.diskFreeBytes) < min(20 * StorageSize.gigabyte, Double(s.diskTotalBytes) / 10) {
            return makeIncident(.watch, "disk.low", signals: signals)
        }
        return nil
    }

    private func makeIncident(_ sev: IncidentSeverity, _ key: String, signals: Signals) -> Incident {
        let s = signals.system
        let freeGB = Double(s.diskFreeBytes) / StorageSize.gigabyte
        return Incident(
            category: .disk,
            severity: sev,
            detectorID: id,
            templateKey: key,
            context: [
                "freeGB": String(format: "%.1f", freeGB),
                "freePct": String(format: "%.0f", s.diskFreePercent)
            ],
            signature: "disk:\(sev.rawValue)",
            startedAt: signals.timestamp
        )
    }
}

// MARK: - Runaway process

/// Fires when a *single* non-Apple process pegs a core for a sustained stretch
/// — the classic stuck/spinning-process case, which an aggregate-CPU check
/// misses on a many-core Mac (one pegged core is a small % of the whole).
/// Conservative on purpose (≥90% of a core for ≥60s, by the *same* process) and
/// named per app so the user can permanently ignore one they knowingly run hot
/// (a build, an export). Gated behind the runaway-alerts setting; Apple system
/// processes (WindowServer, kernel_task) are excluded — those aren't
/// user-actionable.
///
/// The clock runs per pid: a compile starts hundreds of short `clang`s, and
/// counting them by name made one long hog out of work that never was one.
@MainActor
final class RunawayProcessDetector: MultiDetector {
    let id = "cpu.runaway"

    static let openPercent = 90.0
    static let closePercent = ProcessSampler.hotPercent
    static let sustainSeconds: TimeInterval = 60
    /// The same app running away again inside this is one event.
    static let reopenWindow: TimeInterval = 30 * 60
    /// Samples normally come every 5–10 s; past this we can't say a process
    /// stayed hot in between.
    static let maxSampleGap: TimeInterval = 60

    private struct Track {
        let name: String
        var hotSince: Date?
        var isRunaway = false
    }

    private let isEnabled: @MainActor () -> Bool, quietAboutCompilers: @MainActor () -> Bool
    private var tracks: [Int: Track] = [:]
    private var lastSample: Date?

    init(isEnabled: @escaping @MainActor () -> Bool, quietAboutCompilers: @escaping @MainActor () -> Bool = { false }) {
        self.isEnabled = isEnabled; self.quietAboutCompilers = quietAboutCompilers
    }

    func evaluateAll(signals: Signals) -> [Incident] {
        guard isEnabled(), signals.processes.sampled, let sampledAt = signals.processes.sampledAt,
              signals.timestamp.timeIntervalSince(sampledAt) <= Self.maxSampleGap else {
            tracks.removeAll()
            lastSample = nil
            return []
        }
        let hot = signals.processes.hot
        // Ticks outnumber samples; only a new sample moves the clocks.
        if sampledAt != lastSample { advance(hot, at: sampledAt) }

        let quiet = quietAboutCompilers()
        let running = hot.filter { tracks[$0.pid]?.isRunaway == true && !(quiet && ProcessPosture.isCompiler(name: $0.name, path: $0.path)) }
        return Dictionary(grouping: running, by: \.name).values.map { same in
            incident(for: same.max { $0.cpuPercent < $1.cpuPercent }!, now: signals.timestamp)
        }
        .sorted { $0.signature < $1.signature }
    }

    private func advance(_ hot: [ProcInfo], at now: Date) {
        if let lastSample, now.timeIntervalSince(lastSample) > Self.maxSampleGap || now < lastSample {
            tracks.removeAll()
        }
        lastSample = now

        var next: [Int: Track] = [:]
        for p in hot where p.cpuPercent >= Self.closePercent {
            // A reused pid is a different process.
            var t = tracks[p.pid].flatMap { $0.name == p.name ? $0 : nil } ?? Track(name: p.name)
            if p.cpuPercent >= Self.openPercent {
                let since = t.hotSince ?? now
                t.hotSince = since
                if now.timeIntervalSince(since) >= Self.sustainSeconds { t.isRunaway = true }
            } else {
                t.hotSince = nil
            }
            next[p.pid] = t
        }
        tracks = next
    }

    private func incident(for p: ProcInfo, now: Date) -> Incident {
        // Raw number, matching every other "pct" context slot — the
        // template layer owns the % suffix (cpuDisplay already has
        // one, which rendered "741%%" on the card).
        var ctx = ["name": p.name, "pct": String(format: "%.0f", p.cpuPercent), "appPath": p.path]
        // Who launched it — resolved by the sampler while the parent
        // chain was still alive. The difference between "Claude is
        // running a job for you" and "a stray python is spinning".
        switch p.launch {
        case .by(let launcher, let chain):
            ctx["launchedBy"] = launcher
            ctx["launchChain"] = chain
        case .standalone:
            ctx["launch"] = "standalone"
        case .unknown:
            break
        }
        return Incident(
            category: .cpu,
            severity: .watch,
            detectorID: id,
            templateKey: "cpu.runaway",
            context: ctx,
            signature: "cpu:runaway:\(p.name)",
            startedAt: now,
            reopenWindow: Self.reopenWindow
        )
    }
}

// MARK: - System events (crashes, disk health, panics)

/// One card per app that has crashed recently, showing how many times. Watch
/// severity — a crash isn't urgent, but a background app crashing repeatedly is
/// exactly what users miss, so repeats stay up for the collector's full 24h
/// window while a one-off clears after a few hours. Per-app signature so a
/// known-flaky app can be permanently ignored.
@MainActor
final class CrashDetector: MultiDetector {
    let id = "event.crash"

    static let singleCrashLifetime: TimeInterval = 4 * 3600

    func evaluateAll(signals: Signals) -> [Incident] {
        guard signals.events.scanned else { return [] }
        let current = signals.events.crashes.filter {
            $0.count > 1 || signals.timestamp.timeIntervalSince($0.lastCrash) < Self.singleCrashLifetime
        }
        return current.map { group in
            // evidence_ts is the newest report's own date: it timestamps the
            // event at the crash (not at our scan), and a *newer* report is
            // what pierces a dismissal — same reports never re-alert.
            var ctx = [
                "app": group.app,
                "count": String(group.count),
                "evidence_ts": String(Int(group.lastCrash.timeIntervalSince1970))
            ]
            if let d = group.details {
                ctx["report"] = d.reportPath
                if let v = d.reason { ctx["reason"] = v }
                if let v = d.rawReason { ctx["rawReason"] = v }
                if let v = d.procPath { ctx["path"] = v }
                if let v = d.version { ctx["version"] = v }
                if let v = d.crashedIn { ctx["crashedIn"] = v }
            }
            return Incident(
                category: .app,
                severity: .watch,
                detectorID: id,
                templateKey: "event.crash",
                context: ctx,
                signature: "event:crash:\(group.app)",
                // The event happened when the app crashed — the report's date —
                // not whenever Pulse next read the logs.
                startedAt: group.firstCrash
            )
        }
    }
}

/// Fires when the boot disk reports a failing SMART status — a rare, serious,
/// back-up-now signal.
@MainActor
final class DiskHealthDetector: Detector {
    let id = "event.smart"

    func evaluate(signals: Signals) -> Incident? {
        guard signals.events.scanned, signals.events.smartFailing else { return nil }
        return Incident(
            category: .disk,
            severity: .issue,
            detectorID: id,
            templateKey: "event.diskFailing",
            context: ["disk": signals.events.smartDisk ?? "The internal disk"],
            signature: "event:smart:failing",
            startedAt: signals.timestamp
        )
    }
}

/// Fires when a kernel panic / unexpected restart was recorded in the last 7
/// days — users almost always miss *why* their Mac rebooted.
@MainActor
final class PanicDetector: Detector {
    let id = "event.panic"

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .short; return f
    }()

    func evaluate(signals: Signals) -> Incident? {
        guard signals.events.scanned, let date = signals.events.lastPanic else { return nil }
        var context = [
            "when": Self.dateFormatter.string(from: date),
            "evidence_ts": String(Int(date.timeIntervalSince1970)),
            Incident.ContextKey.loud: "1"
        ]
        context["cause"] = signals.events.panicReport?.cause?.rawValue
        context["uptime"] = signals.events.panicReport?.uptime.map { String(Int($0)) }
        return Incident(
            category: .system,
            severity: .watch,
            detectorID: id,
            templateKey: "event.panic",
            context: context,
            signature: "event:panic:\(Int(date.timeIntervalSince1970))",
            // Timestamped at the panic itself, not at our scan.
            startedAt: date
        )
    }
}

// MARK: - Software updates

/// Calm watch when macOS has recommended software updates waiting. Read from the
/// local SoftwareUpdate preferences (no network call) — updates are mostly
/// security fixes, so a gentle nudge belongs in the posture story. Per-signature
/// so the user can mute it; it clears on its own once everything's installed. A
/// dismissal covers the updates listed at the time: installing some of them
/// doesn't bring it back, a new one does.
@MainActor
final class UpdateDetector: Detector {
    let id = "system.updates"

    func evaluate(signals: Signals) -> Incident? {
        guard signals.events.scanned, !signals.events.pendingUpdates.isEmpty else { return nil }
        return Incident(
            category: .security,
            severity: .watch,
            detectorID: id,
            templateKey: "system.updatesPending",
            context: [
                "count": String(signals.events.pendingUpdates.count),
                // Only macOS itself; Safari and the tools update on their own.
                "macos": signals.events.pendingUpdates.contains { $0.localizedCaseInsensitiveContains("macos") || $0.hasPrefix("MSU_UPDATE") } ? "yes" : "no",
                Incident.ContextKey.content: signals.events.pendingUpdates.map(djb2).joined(separator: ",")
            ],
            signature: "system:updates:pending",
            startedAt: signals.timestamp
        )
    }
}

// MARK: - Insecure network

/// Fires *watch* when the user is on a Wi-Fi network with no/broken
/// encryption (open, WEP, WPA1) **and** no VPN carries web traffic. The
/// signature includes the SSID (or "unknown" if Location Services denied
/// the lookup) so the user can mute coffee-shop networks individually:
/// muting `security:insecureWifi:Starbucks_Free` doesn't silence the
/// warning when they later sit down at a different open network.
///
/// We don't fire this for WPA2/WPA3 even without a VPN — those encrypt
/// the link sufficiently for the OS to be defending against eavesdroppers
/// already, and warning every time someone opens their laptop at home
/// without VPN would be exactly the noise the user told us to avoid.
@MainActor
final class InsecureNetworkDetector: Detector {
    let id = "security.insecureWifi"

    func evaluate(signals: Signals) -> Incident? {
        let wifi = signals.wifi
        guard wifi.hasWiFiLink else { return nil }
        guard wifi.security.isInsecure else { return nil }
        guard !wifi.vpnProtects else { return nil }

        let ssidForSig = wifi.ssid ?? "unknown"
        let displaySSID = wifi.ssid ?? "this network"
        return Incident(
            category: .security,
            severity: .watch,
            detectorID: id,
            templateKey: "security.insecureWifi",
            context: [
                "ssid": displaySSID,
                "security": wifi.security.label
            ].merging(wifi.vpnActive ? ["vpn": wifi.vpn.rawValue] : [:]) { $1 },
            signature: "security:insecureWifi:\(ssidForSig):\(wifi.security.rawValue)",
            startedAt: signals.timestamp,
            // Coming and going from one café in a day is one thing to know.
            reopenWindow: 12 * 3600
        )
    }
}

// MARK: - Risky network (active interception)

/// Fires *issue* (red) when the Wi-Fi Safety checklist finds an active attack
/// signal on the current network — DNS hijacking, ARP spoofing, or TLS
/// interception. This is the incident behind the popover header's "Leave this
/// network": without it the verdict lived only in the header, so the menu bar
/// stayed green and nothing landed in Recent activity.
///
/// One incident per failing check kind, so "Always ignore" scopes to the
/// false positive at hand (a VRRP router pair or a proxy-ARPing bridge that
/// legitimately shares the gateway's MAC) without silencing the *other*
/// attack signals on that network — and the signature keys on SSID, so
/// ignoring the office quirk doesn't silence the same finding at an airport.
///
/// A VPN deliberately does NOT downgrade this: the tunnel protects payload,
/// not presence — an ARP-spoofed gateway still owns the link, and the signal
/// still means someone is attacking. Networks the user explicitly trusted are
/// exempt, the same rule the join notification used.
@MainActor
final class RiskyNetworkDetector: MultiDetector {
    let id = "security.riskyNetwork"

    private let trust: NetworkTrustStore

    init(trust: NetworkTrustStore) {
        self.trust = trust
    }

    func evaluateAll(signals: Signals) -> [Incident] {
        guard let report = signals.safety else { return [] }
        // The report must describe the network we're on *now* — after a
        // switch, the old network's report lingers until the async re-check
        // lands, and its verdict must not follow us to the new network.
        guard report.ssid == signals.wifi.ssid else { return [] }
        // Fully offline (no Wi-Fi link either) means the report is about a
        // network we've since lost — nothing to warn about.
        if signals.reachability == .offline && !signals.wifi.hasWiFiLink { return [] }
        if let ssid = report.ssid, trust.isTrusted(ssid) { return [] }

        let ssidForSig = report.ssid ?? (report.onWiFi ? "unknown" : "wired")
        let displaySSID = report.ssid ?? (report.onWiFi ? "this Wi-Fi network" : "this network")
        // Something that looked like an attack and is not: logged, never an alert.
        let harmless = report.checks.filter(\.lookedOdd).map { check in
            Incident(category: .network, severity: .watch, detectorID: id, templateKey: "network.guestsApart",
                     context: ["ssid": displaySSID, "evidence": check.detail], signature: "network:guestsApart:\(ssidForSig)",
                     startedAt: signals.timestamp, reopenWindow: 24 * 3600)
        }
        guard report.verdict == .risky else { return harmless }
        return harmless + report.checks
            .filter { $0.isAttackSignal && $0.status == .fail }
            .map { check in
                Incident(
                    category: .security,
                    severity: .issue,
                    detectorID: id,
                    templateKey: "security.riskyNetwork.\(check.kind.rawValue)",
                    context: [
                        "ssid": displaySSID,
                        "evidence": check.detail,
                        "vpn": signals.wifi.vpnProtects ? "on" : "off"
                    ],
                    signature: "security:riskyNetwork:\(ssidForSig):\(check.kind.rawValue)",
                    startedAt: signals.timestamp
                )
            }
    }
}
