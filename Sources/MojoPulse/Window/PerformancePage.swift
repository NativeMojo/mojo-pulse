import SwiftUI

/// CPU, GPU, memory and network on one timeline.
struct PerformancePage: View {
    let s: PulseServices
    @EnvironmentObject var router: PulseRouter
    @ObservedObject private var history: MetricHistoryStore
    @ObservedObject private var system: SystemCollector
    @State private var range: HistoryRange = .live
    @State private var saved: [String: [MetricRollupRow]] = [:]
    @State private var savedRange: HistoryRange?
    @State private var failed = false

    init(s: PulseServices) {
        self.s = s; _history = ObservedObject(wrappedValue: s.metricHistory); _system = ObservedObject(wrappedValue: s.system)
        #if DEBUG
        _range = State(initialValue: PreviewFakes.range)
        #endif
    }

    private typealias Key = MetricHistoryStore.Key

    var body: some View {
        ScrollViewReader { scroll in
            PKPage("Performance", "Everything on one timeline") {
                PKSegmented([(.live, "5 min"), (.minute, "2 hours"), (.hour, "7 days")], selection: $range)
            } content: {
                chart(.cpu, "CPU", Key.cpu, now: system.hasRates ? system.current.cpuPercent : nil, color: PK.down)
                chart(.gpu, "GPU", Key.gpu, now: system.current.engines.gpuUtilPercent, color: PK.teal)
                memory
                network
            }
            .onAppear { jump(scroll) }
            .onChange(of: router.metric) { jump(scroll) }
        }
        .task(id: range) { await readSaved() }
    }

    private func jump(_ scroll: ScrollViewProxy) {
        guard let m = router.metric else { return }
        router.metric = nil
        DispatchQueue.main.async { scroll.scrollTo(m, anchor: .top) }
    }

    /// The longer ranges come from the database, once a minute like the data itself.
    private func readSaved() async {
        guard !range.isLive else { return }
        while !Task.isCancelled {
            let rows = await ChartSlots.load([Key.cpu, Key.gpu, Key.mem, Key.netIn, Key.netOut], since: Date().addingTimeInterval(-range.window), from: s.database)
            guard !Task.isCancelled else { return }
            failed = rows == nil
            if let rows { saved = rows; savedRange = range }
            try? await Task.sleep(for: .seconds(60))
        }
    }

    // MARK: Sections

    private func chart(_ kind: MetricKind, _ title: String, _ key: String, now: Double?, color: Color) -> some View {
        section(kind, title, now.map { v in PerformanceText.bold("\(Int(v.rounded()))%", " now, \(Int(max(v, peak(key)).rounded()))% peak") }) {
            if kind == .gpu, now == nil, history.gpu.samples.isEmpty { note("This Mac does not report how busy its GPU is.") } else {
                line([.init(values(key, now: now), color)], top: 100, label: "100%")
            }
        }
    }

    private var memory: some View {
        let c = system.current, total = Double(c.memoryTotalBytes)
        return section(.memory, "Memory", total > 0 ? PerformanceText.bold(PerformanceText.memory(c.memoryUsedBytes), " now, \(PerformanceText.swap(c.swapUsedBytes))") : nil) {
            line([.init(values(Key.mem, now: total > 0 ? Double(c.memoryUsedBytes) : nil), PK.up)], top: max(total, 1), label: total > 0 ? PerformanceText.memory(c.memoryTotalBytes) : "")
        }
    }

    private var network: some View {
        let c = system.current, down = Double(c.netBytesInPerSec), up = Double(c.netBytesOutPerSec)
        let d = values(Key.netIn, now: system.hasRates ? down : nil), u = values(Key.netOut, now: system.hasRates ? up : nil)
        let top = PerformanceText.niceRate((d + u).compactMap { $0 }.max() ?? 0)
        return section(.net, "Network", system.hasRates ? PerformanceText.bold(PerformanceText.rate(down), " down, ") + PerformanceText.bold(PerformanceText.rate(up), " up") : nil) {
            line([.init(d, PK.down, fill: false), .init(u, PK.up, fill: false, flip: true)], top: top, label: "\(PerformanceText.rate(top)) down, above the line", zero: 0.5)
        }
    }

    private func section(_ kind: MetricKind, _ title: String, _ now: Text?, @ViewBuilder content: () -> some View) -> some View {
        PKSection(title) { content() }
            .overlay(alignment: .topTrailing) { (now ?? Text("Reading")).font(.system(size: 12)).monospacedDigit().foregroundStyle(PK.ink2).padding(.horizontal, 2).padding(.top, 1) }
            .id(kind)
    }

    @ViewBuilder private func line(_ series: [PKChart.Series], top: Double, label: String, zero: CGFloat = 0) -> some View {
        if series.contains(where: { ChartSlots.drawable($0.values) }) || (!range.isLive && savedRange != range && !failed) {
            PKChart(series: series, top: top, topLabel: label, ticks: PerformanceText.ticks(range), height: 62, zero: zero)
        } else {
            note(failed && !range.isLive ? "Pulse could not read its saved history." : range.isLive ? "Collecting the first readings." : "Nothing saved for this range yet. Pulse saves a reading every minute while it runs.")
        }
    }

    private func note(_ text: String) -> some View {
        PKCard { Text(text).font(.system(size: 12.5)).foregroundStyle(PK.ink2).padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 60, alignment: .leading) }
    }

    // MARK: Data

    private func values(_ key: String, now current: Double?) -> [Double?] {
        let now = Date(), plan = PerformanceText.steps(range)
        var points: [ChartSlots.Point]
        if range.isLive { points = history.liveSamples(key).map { .init($0.timestamp, $0.value) } } else {
            guard savedRange == range else { return [] }
            points = (saved[key] ?? []).map { .init($0.ts, $0.avg) }
        }
        if let current { points.append(.init(now, current)) }
        return ChartSlots.values(points, from: now.addingTimeInterval(-range.window), to: now, count: plan.count, bridge: plan.bridge)
    }

    private func peak(_ key: String) -> Double {
        if range.isLive { let from = Date().addingTimeInterval(-range.window); return history.liveSamples(key).filter { $0.timestamp >= from }.map(\.value).max() ?? 0 }
        return savedRange == range ? (saved[key] ?? []).map(\.max).max() ?? 0 : 0
    }
}

/// Words and scales for the Performance page.
enum PerformanceText {
    static func bold(_ strong: String, _ rest: String) -> Text { Text(strong).fontWeight(.semibold) + Text(rest) }

    /// Memory in the units Activity Monitor uses: "46.5 GB", "64 GB", "412 MB".
    static func memory(_ bytes: UInt64) -> String {
        let gb = Double(bytes) / 1_073_741_824
        guard gb >= 1 else { return String(format: "%.0f MB", Double(bytes) / 1_048_576) }
        return trimmed(gb) + " GB"
    }

    static func swap(_ bytes: UInt64) -> String { bytes < 50 * 1_048_576 ? "nothing swapped" : "\(memory(bytes)) swapped" }

    static func rate(_ bytesPerSec: Double) -> String {
        let v = max(0, bytesPerSec)
        if v >= 1_073_741_824 { return trimmed(v / 1_073_741_824) + " GB/s" }
        if v >= 1_048_576 { return trimmed(v / 1_048_576) + " MB/s" }
        return String(format: "%.0f KB/s", v / 1024)
    }

    /// The next round number above a rate, for the top of the chart.
    static func niceRate(_ bytesPerSec: Double) -> Double {
        var unit = 1024.0
        while bytesPerSec >= unit * 1024 { unit *= 1024 }
        let v = max(bytesPerSec / unit, unit == 1024 ? 10 : 1), power = pow(10, floor(log10(v)))
        return ([1, 1.5, 2, 3, 4, 5, 6, 8, 10].first { $0 * power >= v } ?? 10) * power * unit
    }

    static func ticks(_ r: HistoryRange) -> [String] {
        switch r { case .live: ["5 min ago", "now"]; case .minute: ["2 hours ago", "now"]; case .hour, .day: ["7 days ago", "now"] }
    }

    /// How finely each range is drawn. Live readings come every 2 to 5 seconds,
    /// saved ones every minute.
    static func steps(_ r: HistoryRange) -> (count: Int, bridge: Int) {
        switch r { case .live: (60, 2); case .minute: (120, 2); case .hour, .day: (168, 1) }
    }

    private static func trimmed(_ v: Double) -> String { let s = String(format: "%.1f", v); return s.hasSuffix(".0") ? String(s.dropLast(2)) : s }
}
