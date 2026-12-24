import AIModel
import Foundation

/// How much of this Mac all AI tools use together, and what is left.
struct AITotals: Equatable {
    struct Meter: Equatable {
        /// "18%" or "23.6", then "of 48 GB".
        var value: String, of = "", note: String
        /// Shares of the bar. Both are zero when there is nothing to draw.
        var ai = 0.0, others = 0.0, high = false
    }
    var cpu: Meter, memory: Meter

    static let high = 0.75
    private static let failed = Meter(value: "Unknown", note: "Pulse could not read it. It will try again in 1 minute")

    /// `cpuUsed` is the whole Mac's, 0 to 100, and nil until it has been read twice.
    static func make(_ engines: [AIState], cores: Int, cpuUsed: Double?, memoryUsed: UInt64, memoryTotal: UInt64) -> AITotals {
        let on = engines.filter(\.running)
        return AITotals(cpu: cpu(on, cores: Double(max(1, cores)), used: cpuUsed), memory: memory(on, used: memoryUsed, total: memoryTotal))
    }

    private static func cpu(_ on: [AIState], cores: Double, used: Double?) -> Meter {
        guard let used, on.isEmpty || on.contains(where: { $0.cpu != nil }) else { return Meter(value: "Reading", note: "Pulse needs two readings, a few seconds apart") }
        let ai = min(1, on.reduce(0) { $0 + ($1.cpu ?? 0) } / cores)
        // The two are read a moment apart, so AI alone can come out above the total.
        let all = max(ai, min(1, used / 100)), a = Int((ai * 100).rounded()), o = Int(((all - ai) * 100).rounded()), free = max(0, 100 - a - o)
        var m = Meter(value: on.isEmpty ? "None" : ai > 0 && a == 0 ? "<1%" : "\(a)%", note: "Everything else \(o)%, free \(free)%", ai: ai, others: all - ai)
        guard ai >= high else { return m }
        m.high = true
        if let top = on.max(by: { ($0.cpu ?? 0) < ($1.cpu ?? 0) }), let t = top.cpu { m.note = t / cores > ai / 2 ? "\(top.name) is using most of it, \(Int((t / cores * 100).rounded()))%" : "\(on.count) AI tools share it. Only \(free)% is free" }
        return m
    }

    private static func memory(_ on: [AIState], used: UInt64, total: UInt64) -> Meter {
        guard total > 0, used > 0 else { return failed }
        let sum = min(total, on.reduce(0) { $0 + $1.memory }); guard on.isEmpty || sum > 0 else { return failed }
        let all = min(total, max(used, sum)), ai = Double(sum) / Double(total), free = Fmt.bytes(total - all)
        var m = Meter(value: on.isEmpty ? "None" : Fmt.bytes(sum).replacingOccurrences(of: " GB", with: ""), of: on.isEmpty ? "" : "of \(Fmt.bytes(total).replacingOccurrences(of: ".0 ", with: " "))", note: "Everything else \(Fmt.bytes(all - sum)), free \(free)", ai: ai, others: Double(all - sum) / Double(total))
        guard ai >= high else { return m }
        m.high = true
        if let top = on.max(by: { $0.memory < $1.memory }) { m.note = top.memory > sum / 2 ? "\(top.name) is using most of it, \(Fmt.bytes(top.memory)). Only \(free) is free" : "\(on.count) AI tools share it. Only \(free) is free" }
        return m
    }
}
