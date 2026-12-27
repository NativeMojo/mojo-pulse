import Foundation

/// One time-stamped sample of a scalar metric. Always Double-valued so the
/// SwiftUI Chart layer doesn't have to special-case integer vs. percentage
/// series.
struct MetricSample: Sendable, Equatable, Identifiable {
    let timestamp: Date
    let value: Double
    var id: TimeInterval { timestamp.timeIntervalSince1970 }
}

/// Fixed-capacity append-only series with O(1) amortized append and a hard
/// cap on memory. Sized for the longest range any view shows (5 min at the
/// fast 2 s tick rate is 150 samples; we keep 180 to absorb tick jitter and
/// any extra forced ticks from event-driven collectors).
///
/// Trimming on append (rather than using a deque) keeps the implementation
/// trivial — at n=180 the cost of `removeFirst()` is in the noise compared
/// to the rest of a tick.
struct MetricSeries: Sendable {
    private(set) var samples: [MetricSample] = []
    let capacity: Int

    init(capacity: Int = 180) {
        self.capacity = capacity
        self.samples.reserveCapacity(capacity)
    }

    mutating func append(_ sample: MetricSample) {
        samples.append(sample)
        if samples.count > capacity {
            samples.removeFirst(samples.count - capacity)
        }
    }

    /// Samples newer than `cutoff`. The chart layer asks for "last 60 s" or
    /// "last 5 min" without caring about the underlying capacity.
    func samples(since cutoff: Date) -> [MetricSample] {
        guard let first = samples.firstIndex(where: { $0.timestamp >= cutoff }) else {
            return []
        }
        return Array(samples[first...])
    }

    var latest: MetricSample? { samples.last }
}

/// One persisted per-minute rollup row (min/avg/max of a metric over a minute).
/// Also used as the bucketed display point after re-bucketing to hour/day.
struct MetricRollupRow: Sendable, Equatable, Identifiable {
    let ts: Date
    let min: Double
    let avg: Double
    let max: Double
    var id: TimeInterval { ts.timeIntervalSince1970 }
}

/// Time granularity for the history charts. `live` reads the in-memory ring
/// buffer (real-time, full resolution); the rest read persisted 1-minute
/// rollups, re-bucketed on the way out.
enum HistoryRange: String, CaseIterable, Identifiable, Sendable {
    case live, minute, hour, day

    var id: String { rawValue }

    var title: String {
        switch self {
        case .live: return "Live"
        case .minute: return "Minute"
        case .hour: return "Hour"
        case .day: return "Day"
        }
    }

    var isLive: Bool { self == .live }

    /// How far back this range looks.
    var window: TimeInterval {
        switch self {
        case .live: return 300            // 5 min (in-memory)
        case .minute: return 2 * 3600     // last 2 hours at 1-min points
        case .hour: return 7 * 24 * 3600  // last 7 days, hourly buckets
        case .day: return 7 * 24 * 3600   // last 7 days, daily buckets
        }
    }

    /// Bucket size when re-aggregating the 1-minute rollups (0 = raw 1-min).
    var bucket: TimeInterval {
        switch self {
        case .live, .minute: return 0
        case .hour: return 3600
        case .day: return 86400
        }
    }
}

/// Time-series buffers for the metrics that have charts. Live samples feed the
/// in-memory ring buffers (for real-time sparklines) AND a per-minute rollup
/// accumulator that flushes to SQLite, giving persistent multi-day history.
/// Categorical (thermal) or near-static (disk free, battery level) metrics are
/// intentionally excluded — charts on those would just be a flat line.
///
/// Updated on every SignalAggregator tick. @MainActor so SwiftUI observes it
/// directly without bridging.
@MainActor
final class MetricHistoryStore: ObservableObject {
    @Published private(set) var cpu = MetricSeries()
    @Published private(set) var netIn = MetricSeries()
    @Published private(set) var netOut = MetricSeries()
    @Published private(set) var memoryUsed = MetricSeries()
    /// GPU utilization (%). Empty on Macs whose driver doesn't publish it.
    @Published private(set) var gpu = MetricSeries()
    /// Swap in use (bytes). Recorded even at zero — "when did swapping start"
    /// is the memory-pressure story the charts exist to tell.
    @Published private(set) var swapUsed = MetricSeries()

    /// Rolling last-hour traffic totals (bytes moved), refreshed each minute as
    /// the per-minute rollups flush. The network row's expansion shows these:
    /// the live ↓/↑ rate already sits in the row header, so repeating it under
    /// the graph answered nothing — "how much has actually moved this hour" does.
    @Published private(set) var hourNetIn: Double = 0
    @Published private(set) var hourNetOut: Double = 0

    /// DB metric keys (stable identifiers for the rollup table).
    enum Key {
        static let cpu = "cpu", mem = "mem", netIn = "netIn", netOut = "netOut"
        /// Battery charge level (%). Persisted for the Battery Health charge
        /// history; only accumulated on Macs that actually have a battery.
        static let batt = "batt"
        /// Whole-Mac GPU utilization (%); only accumulated when readable.
        static let gpu = "gpu"
        /// Swap in use (bytes).
        static let swap = "swap"
        /// CPU temperature (°C), for the Thermal page's last hour.
        static let temp = "temp"
    }

    private let database: Database?
    private let retention: TimeInterval = 7 * 24 * 3600

    private struct Acc {
        var sum = 0.0, n = 0
        var lo = Double.greatestFiniteMagnitude
        var hi = -Double.greatestFiniteMagnitude
        mutating func add(_ v: Double) { sum += v; n += 1; lo = Swift.min(lo, v); hi = Swift.max(hi, v) }
    }
    private var accCPU = Acc(), accMem = Acc(), accIn = Acc(), accOut = Acc()
    private var accBatt = Acc(), accGPU = Acc(), accSwap = Acc(), accTemp = Acc()
    private var currentMinute: Int?
    private var lastPruneAt: Date?

    init(database: Database? = nil) {
        self.database = database
        // Seed from persisted rollups so the figure is live on first open —
        // this survives launches, so it correctly counts traffic from before
        // the app started (within the last hour) rather than resetting to zero.
        refreshHourTotals()
    }

    #if DEBUG
    /// Six made-up minutes with the jitter real readings have.
    func previewFill(now: Date = Date()) {
        var g = SystemRandomNumberGenerator(); func jitter(_ a: Double) -> Double { Double.random(in: -a...a, using: &g) }
        (cpu, gpu, memoryUsed, netIn, netOut) = (MetricSeries(), MetricSeries(), MetricSeries(), MetricSeries(), MetricSeries())
        for i in 0..<176 {
            let t = now.addingTimeInterval(Double(i - 175) * 2), x = Double(i); func bump(_ at: Double, _ w: Double) -> Double { exp(-pow((x - at) / w, 2)) }
            func put(_ s: inout MetricSeries, _ v: Double) { s.append(MetricSample(timestamp: t, value: max(0, v))) }
            put(&cpu, 38 + 6 * sin(x / 14) + 38 * bump(76, 7) + 20 * bump(140, 6) + jitter(7)); put(&gpu, 6 + 3 * sin(x / 11) + 15 * bump(120, 6) + jitter(2))
            put(&memoryUsed, (45 + 1.2 * sin(x / 30) + jitter(0.15)) * 1_073_741_824); put(&netIn, (0.45 + 0.2 * sin(x / 12) + 2.6 * bump(60, 6) + 1.4 * bump(132, 8) + jitter(0.25)) * 1_048_576)
            put(&netOut, (0.18 + 0.05 * sin(x / 9) + 0.9 * bump(68, 5) + jitter(0.07)) * 1_048_576)
        }
    }
    #endif

    func record(_ snapshot: SystemSnapshot, at timestamp: Date) {
        cpu.append(MetricSample(timestamp: timestamp, value: snapshot.cpuPercent))
        netIn.append(MetricSample(timestamp: timestamp, value: Double(snapshot.netBytesInPerSec)))
        netOut.append(MetricSample(timestamp: timestamp, value: Double(snapshot.netBytesOutPerSec)))
        memoryUsed.append(MetricSample(timestamp: timestamp, value: Double(snapshot.memoryUsedBytes)))
        swapUsed.append(MetricSample(timestamp: timestamp, value: Double(snapshot.swapUsedBytes)))
        if let g = snapshot.engines.gpuUtilPercent {
            gpu.append(MetricSample(timestamp: timestamp, value: g))
        }

        accumulateRollup(snapshot, at: timestamp)
    }

    /// Direct per-minute rollup write for slow-moving metrics sampled outside
    /// the SystemCollector tick (peripheral battery levels, sampled ~60 s by
    /// PeripheralBatteryCollector). One row per (key, minute); re-samples in
    /// the same minute just replace it, so min == avg == max by construction.
    func recordSlowMetric(_ key: String, value: Double, at timestamp: Date = Date()) {
        guard let database else { return }
        let minute = Int(timestamp.timeIntervalSince1970 / 60) * 60
        try? database.insertMetricRollup(
            metric: key,
            ts: Date(timeIntervalSince1970: TimeInterval(minute)),
            min: value, avg: value, max: value
        )
    }

    // MARK: - Rollup accumulation

    private func accumulateRollup(_ snapshot: SystemSnapshot, at timestamp: Date) {
        guard database != nil else { return }
        let minute = Int(timestamp.timeIntervalSince1970 / 60) * 60
        if let cm = currentMinute, cm != minute {
            flush(minute: cm)
            accCPU = Acc(); accMem = Acc(); accIn = Acc(); accOut = Acc(); accBatt = Acc(); accGPU = Acc(); accSwap = Acc(); accTemp = Acc()
            currentMinute = minute
            refreshHourTotals(now: timestamp)
            pruneIfNeeded(now: timestamp)
        } else if currentMinute == nil {
            currentMinute = minute
        }
        accCPU.add(snapshot.cpuPercent)
        accMem.add(Double(snapshot.memoryUsedBytes))
        accIn.add(Double(snapshot.netBytesInPerSec))
        accOut.add(Double(snapshot.netBytesOutPerSec))
        // Battery is optional — skip on desktops so we never write a phantom
        // 0% series for Macs without a battery.
        if let b = snapshot.battery {
            accBatt.add(Double(b.percent))
        }
        // Same rule for GPU: only Macs whose driver publishes utilization.
        if let g = snapshot.engines.gpuUtilPercent {
            accGPU.add(g)
        }
        accSwap.add(Double(snapshot.swapUsedBytes))
        if let c = snapshot.thermal.cpuTempC { accTemp.add(c) }
    }

    private func flush(minute: Int) {
        guard let database else { return }
        let ts = Date(timeIntervalSince1970: TimeInterval(minute))
        func write(_ key: String, _ a: Acc) {
            guard a.n > 0 else { return }
            try? database.insertMetricRollup(metric: key, ts: ts, min: a.lo, avg: a.sum / Double(a.n), max: a.hi)
        }
        write(Key.cpu, accCPU)
        write(Key.mem, accMem)
        write(Key.netIn, accIn)
        write(Key.netOut, accOut)
        write(Key.batt, accBatt)
        write(Key.gpu, accGPU)
        write(Key.swap, accSwap)
        write(Key.temp, accTemp)
    }

    /// Recompute the rolling last-hour byte totals from the persisted rollups.
    /// Cheap — a SUM over ≤60 one-minute rows — and called only on the flush
    /// (once a minute), so it never runs inside a view body.
    private func refreshHourTotals(now: Date = Date()) {
        guard let database else { return }
        let since = now.addingTimeInterval(-3600)
        if let d = try? database.metricRollupTotal(metric: Key.netIn, since: since) { hourNetIn = d }
        if let u = try? database.metricRollupTotal(metric: Key.netOut, since: since) { hourNetOut = u }
    }

    private func pruneIfNeeded(now: Date) {
        if let last = lastPruneAt, now.timeIntervalSince(last) < 3600 { return }
        lastPruneAt = now
        try? database?.pruneMetricRollups(before: now.addingTimeInterval(-retention), longest: now.addingTimeInterval(-31 * 24 * 3600))
    }

    // MARK: - History read

    /// Persisted rollups for a metric over a range, re-bucketed to the range's
    /// granularity. Empty for `.live` (callers use the in-memory series there).
    func rollups(_ key: String, range: HistoryRange, now: Date = Date()) -> [MetricRollupRow] {
        guard !range.isLive else { return [] }
        return rollups(key, window: range.window, bucket: range.bucket, now: now)
    }

    /// The same for a chart with its own fixed span rather than a range picker.
    func rollups(_ key: String, window: TimeInterval, bucket b: TimeInterval, now: Date = Date()) -> [MetricRollupRow] {
        guard let database else { return [] }
        let rows = (try? database.fetchMetricRollups(metric: key, since: now.addingTimeInterval(-window))) ?? []
        guard b > 60 else { return rows }

        var grouped: [Int: Acc] = [:]
        var order: [Int] = []
        for r in rows {
            let bucketKey = Int(r.ts.timeIntervalSince1970 / b) * Int(b)
            if grouped[bucketKey] == nil { order.append(bucketKey) }
            var acc = grouped[bucketKey] ?? Acc()
            acc.sum += r.avg; acc.n += 1
            acc.lo = Swift.min(acc.lo, r.min)
            acc.hi = Swift.max(acc.hi, r.max)
            grouped[bucketKey] = acc
        }
        return order.map { k in
            let a = grouped[k]!
            return MetricRollupRow(
                ts: Date(timeIntervalSince1970: TimeInterval(k)),
                min: a.lo, avg: a.sum / Double(a.n), max: a.hi
            )
        }
    }

    /// In-memory samples for the `.live` range, mapped from a DB metric key.
    func liveSamples(_ key: String) -> [MetricSample] {
        switch key {
        case Key.cpu: return cpu.samples
        case Key.mem: return memoryUsed.samples
        case Key.netIn: return netIn.samples
        case Key.netOut: return netOut.samples
        case Key.gpu: return gpu.samples
        case Key.swap: return swapUsed.samples
        default: return []
        }
    }
}
