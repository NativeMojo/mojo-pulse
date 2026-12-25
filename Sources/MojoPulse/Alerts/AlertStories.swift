import Foundation

// One cause, one alert. A Mac that runs out of memory also swaps, gets busy and
// gets hot. An internet line that fails is slow, loses data and then drops. The
// detectors still look at each part; these two tell them as one story.

/// The Mac is overloaded: memory, swap, processor and heat together.
@MainActor
final class LoadDetector: Detector {
    let id = "load"
    static let signature = "load"
    /// Quiet for longer than this, and the next one is a new story.
    static let gap: TimeInterval = 15 * 60
    /// The signature that says "this is normal for this app".
    static func normal(_ app: String) -> String { "load:app:\(app)" }

    private let parts: [Detector]
    private let isIgnored: IgnoreCheck
    private var story = Story(gap: gap)
    private var shown: (incident: Incident, at: Date)?

    init(isIgnored: @escaping IgnoreCheck = { _, _ in false }) {
        self.isIgnored = isIgnored
        parts = [MemoryDetector(), SwapDetector(), CPUDetector(isIgnored: isIgnored), ThermalDetector()]
    }

    func evaluate(signals: Signals) -> Incident? {
        let now = signals.timestamp
        // Every part is asked every time, so each keeps its own clock running.
        let found = parts.compactMap { $0.evaluate(signals: signals) }.filter { !isIgnored($0.signature, now) }
        guard let lead = found.first else { return nil }
        // Only heat can harm the Mac. The rest is slow, not dangerous, but a full
        // memory still deserves a banner.
        let red = found.contains { $0.category == .thermal && $0.severity == .issue }
        let loud = found.contains { $0.category != .cpu && $0.severity == .issue }
        story.hold(red: loud, at: now)

        var context = lead.context
        for p in found {
            switch p.category {
            case .memory: context["topMemory"] = p.context["topProcess"].map(AlertWords.appName); context["topMemoryPath"] = p.context["appPath"]
            case .swap: context["swap"] = p.context["used"]
            case .cpu: context["pct"] = p.context["pct"]; context["topCPU"] = p.context["topProcess"].map(AlertWords.appName); context["topCPUPath"] = p.context["appPath"]
            case .thermal: context["heat"] = p.severity == .issue ? "critical" : "serious"; context["engine"] = p.context["engine"]
            default: break
            }
        }
        if let app = context["topMemory"] ?? context["topCPU"], isIgnored(Self.normal(app), now) { return nil }
        context["appPath"] = nil
        context["parts"] = found.map(\.category.rawValue).joined(separator: ",")
        context["evidence_ts"] = story.evidence
        context[Incident.ContextKey.loud] = loud ? "1" : nil

        // The numbers move all the time; once a minute is enough to keep.
        if let s = shown, now.timeIntervalSince(s.at) < 60, s.incident.templateKey == lead.templateKey, s.incident.severity == (red ? .issue : .watch),
           s.incident.isLoud == (red || loud), s.incident.context["parts"] == context["parts"], s.incident.context["evidence_ts"] == context["evidence_ts"] { return s.incident }
        let i = Incident(category: lead.category, severity: red ? .issue : .watch, detectorID: id, templateKey: lead.templateKey,
                         context: context, signature: Self.signature, startedAt: story.since ?? now, reopenWindow: Self.gap)
        shown = (i, now)
        return i
    }
}

/// The internet is gone, or bad.
@MainActor
final class InternetDetector: Detector {
    let id = "internet"
    static let signature = "internet"
    static let gap: TimeInterval = 15 * 60
    /// The part that explains the most comes first.
    private static let order = ["network.offline", "network.degrade.gateway", "network.degrade.rough", "network.degrade.loss",
                                "network.degrade.latency", "network.degrade.bloat", "network.degraded"]

    private let link = NetworkDetector(), quality = DegradationDetector()
    private let isIgnored: IgnoreCheck
    private var story = Story(gap: gap)

    init(isIgnored: @escaping IgnoreCheck = { _, _ in false }) { self.isIgnored = isIgnored }

    func evaluate(signals: Signals) -> Incident? {
        let now = signals.timestamp
        let found = ([link.evaluate(signals: signals)].compactMap { $0 } + quality.evaluateAll(signals: signals)).filter { !isIgnored($0.signature, now) }
        func rank(_ i: Incident) -> Int { Self.order.firstIndex(of: i.templateKey) ?? Self.order.count }
        guard let lead = found.min(by: { rank($0) < rank($1) }) else { return nil }
        story.hold(red: lead.severity == .issue, at: now, from: found.map(\.startedAt).min())
        var context = lead.context
        context["parts"] = found.map(\.templateKey).sorted { (Self.order.firstIndex(of: $0) ?? 9) < (Self.order.firstIndex(of: $1) ?? 9) }.joined(separator: ",")
        context["evidence_ts"] = story.evidence
        context[Incident.ContextKey.loud] = lead.severity == .issue ? "1" : nil
        return Incident(category: .network, severity: .watch, detectorID: id, templateKey: lead.templateKey, context: context,
                        signature: Self.signature, startedAt: story.since ?? now, reopenWindow: Self.gap)
    }
}

/// When one story began, and when it last got serious. A dismissal holds until
/// something newer than that happens.
struct Story {
    let gap: TimeInterval
    private(set) var since: Date?
    private(set) var redSince: Date?
    private var last: Date?

    init(gap: TimeInterval) { self.gap = gap }

    mutating func hold(red: Bool, at now: Date, from start: Date? = nil) {
        if let last, now.timeIntervalSince(last) > gap { since = nil; redSince = nil }
        last = now
        if since == nil { since = min(start ?? now, now) }
        if red, redSince == nil { redSince = now }
    }

    var evidence: String? { (redSince ?? since).map { String(Int($0.timeIntervalSince1970)) } }
}
