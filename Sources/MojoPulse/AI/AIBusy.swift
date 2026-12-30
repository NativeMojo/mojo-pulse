import AIModel
import Foundation

/// Which AI tools are working right now: they clearly use the processor, or
/// move more than an open app's chatter. Being open is not being busy.
struct AIBusy: Equatable {
    /// Part of one core, and bytes a second. An app that only sits there stays
    /// well below both. A local model asks little of the processor even while
    /// it answers, and nothing at all while it waits.
    static let cores = 0.35, modelCores = 0.05, bytes = 10_000.0
    /// Work comes in bursts, so a short pause is still work.
    static let hold = 8.0, span = 5

    /// How hard each one works, 0 to 1. Only those that are busy are in here.
    private(set) var level: [String: Double] = [:]
    /// The last reading of each one, so one short peak is not work.
    private var cpu: [String: Double] = [:], until: [String: Date] = [:]
    /// Which ones were busy in each minute of the past hour.
    private(set) var past: [Int: Set<String>] = [:]

    func contains(_ ai: String) -> Bool { level[ai] != nil }

    mutating func take(_ s: Snapshot) {
        let now = s.taken, minute = FlowWatcher.minute(now); var next: [String: Double] = [:]
        for e in s.engines where e.running {
            let c = e.cpu.map { new in cpu[e.id].map { ($0 + new) / 2 } ?? new } ?? 0, b = Self.rate(s.lines(of: e.id), upTo: s.upTo)
            cpu[e.id] = e.cpu
            if c >= (Engine.named(e.id)?.localModels == true ? Self.modelCores : Self.cores) || b > Self.bytes { until[e.id] = now.addingTimeInterval(Self.hold) }
            guard let u = until[e.id], u >= now else { continue }
            next[e.id] = 0.4 + 0.6 * min(1, max(c / 3, log2(1 + b / 10_000) / 6)); past[minute, default: []].insert(e.id)
        }
        level = next; let on = Set(s.engines.filter(\.running).map(\.id)); cpu = cpu.filter { on.contains($0.key) }; until = until.filter { on.contains($0.key) }
        if past.count > FlowWatcher.keptMinutes { past = past.filter { $0.key > minute - FlowWatcher.keptMinutes } }
    }

    /// Bytes a second, both ways, over the newest full seconds.
    static func rate(_ lines: [Line], upTo t: Int) -> Double {
        lines.reduce(0.0) { sum, l in l.seconds.reduce(sum) { $1.key < t && $1.key >= t - span ? $0 + Double($1.value.total) : $0 } } / Double(span)
    }

    /// Busy in that minute: known from the processor, or clear from what it moved.
    func was(_ ai: String, _ lines: [Line], in minute: Int) -> Bool {
        past[minute]?.contains(ai) == true || Double(lines.reduce(0) { $0 + ($1.minutes[minute]?.total ?? 0) }) > Self.bytes * 60
    }
    #if DEBUG
    init(level: [String: Double] = [:], past: [Int: Set<String>] = [:]) { self.level = level; self.past = past }
    #endif
}
