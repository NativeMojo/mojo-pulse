import SwiftUI

/// Turns time-stamped readings into the evenly spaced values `PKChart` draws.
enum ChartSlots {
    struct Point: Sendable, Equatable { let at: Date, value: Double
        init(_ at: Date, _ value: Double) { self.at = at; self.value = value } }

    /// Averages the readings into `count` equal steps from `start` to `end`.
    /// A step without a reading stays empty, so the chart shows a gap where
    /// Pulse was not watching. Holes of up to `bridge` steps between two
    /// readings are only sampling jitter and are joined.
    static func values(_ points: [Point], from start: Date, to end: Date, count: Int, bridge: Int = 0) -> [Double?] {
        let step = end.timeIntervalSince(start) / Double(max(count, 1))
        guard count > 0, step > 0 else { return [] }
        var sum = [Double](repeating: 0, count: count), n = [Int](repeating: 0, count: count)
        for p in points {
            let t = p.at.timeIntervalSince(start)
            guard t >= 0, p.at <= end else { continue }
            let i = min(count - 1, Int(t / step))
            sum[i] += p.value; n[i] += 1
        }
        var out: [Double?] = zip(sum, n).map { $1 > 0 ? $0 / Double($1) : nil }
        var last: Int?
        for i in 0..<count {
            guard let v = out[i] else { continue }
            if let l = last, let from = out[l], i - l > 1, i - l - 1 <= bridge {
                for k in (l + 1)..<i { out[k] = from + (v - from) * Double(k - l) / Double(i - l) }
            }
            last = i
        }
        return out
    }

    /// The same, ending at the reading of right now, so the line and the number
    /// beside it say the same.
    static func values(_ points: [Point], now: Point, span: TimeInterval, count: Int, bridge: Int) -> [Double?] {
        var out = values(points + [now], from: now.at.addingTimeInterval(-span), to: now.at, count: count, bridge: bridge)
        if !out.isEmpty { out[out.count - 1] = now.value }
        return out
    }

    /// Whether there is enough to draw a line.
    static func drawable(_ values: [Double?]) -> Bool { zip(values, values.dropFirst()).contains { $0 != nil && $1 != nil } }

    /// Reads several metrics off the main thread. nil means the read failed.
    static func load(_ keys: [String], since: Date, from database: Database?) async -> [String: [MetricRollupRow]]? {
        guard let database else { return nil }
        return await Task.detached(priority: .userInitiated) {
            var out: [String: [MetricRollupRow]] = [:]
            for k in keys {
                guard let rows = try? database.fetchMetricRollups(metric: k, since: since) else { return nil }
                out[k] = rows
            }
            return out
        }.value
    }
}

extension View {
    /// Centers an empty or loading state in the visible page, as drawn.
    func fillsPKPage() -> some View { containerRelativeFrame(.vertical) { h, _ in max(460, h - 34) } }
}
