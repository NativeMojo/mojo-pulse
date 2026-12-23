import Foundation

/// Surfaces incidents for two reachability states:
///
///   offline  → issue-level ("No internet")
///   degraded → watch-level ("Network unstable")
///   online   → nothing, return nil
///
/// All the state machine work — debouncing flaps, requiring two good probes
/// to recover, picking which probe target to hit — lives in
/// ReachabilityMonitor. This detector just reads the already-settled state.
/// One thing it does decide is when "offline" is worth an alert: waking the Mac
/// or changing networks drops the path for a few seconds, so the alert waits
/// `offlineDelay`. Everything else that shows connectivity stays immediate.
/// That separation means we can swap ReachabilityMonitor for a fancier
/// implementation later (e.g. HTTP HEAD probes, captive-portal detection)
/// without touching the detector.
final class NetworkDetector: Detector {
    let id = "network"

    static let offlineDelay: TimeInterval = 20
    /// Ticks come every few seconds; a longer silence means the Mac slept, and
    /// time asleep doesn't count as time offline.
    private static let sleepGap: TimeInterval = 30

    private var offlineSince: Date?
    private var lastTick: Date?

    func evaluate(signals: Signals) -> Incident? {
        let now = signals.timestamp
        let slept = lastTick.map { now.timeIntervalSince($0) > Self.sleepGap } ?? false
        lastTick = now
        if signals.reachability != .offline { offlineSince = nil } else if slept { offlineSince = now }

        switch signals.reachability {
        case .online:
            return nil

        case .offline:
            let since = offlineSince ?? now
            offlineSince = since
            guard now.timeIntervalSince(since) >= Self.offlineDelay else { return nil }
            return Incident(
                category: .network,
                severity: .issue,
                detectorID: id,
                templateKey: "network.offline",
                context: [:],
                signature: "network:offline",
                startedAt: since
            )

        case .degraded:
            return Incident(
                category: .network,
                severity: .watch,
                detectorID: id,
                templateKey: "network.degraded",
                context: [:],
                signature: "network:degraded",
                startedAt: signals.timestamp
            )
        }
    }
}
