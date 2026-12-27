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
    @State private var pointed: ChartMoment?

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
                let now = Date(), end = range.isLive ? nil : now
                VStack(spacing: 10) {
                    share(.cpu, "CPU", "cpu", Key.cpu, now: system.hasRates ? system.current.cpuPercent : nil, PK.down, end)
                    share(.gpu, "GPU", "gpu", Key.gpu, now: system.current.engines.gpuUtilPercent, PK.teal, end)
                    memory(end)
                    network(end)
                    ChartAxis(marks: ChartMark.past(range.window, now: now), pointed: pointed.map { (1 - $0.end.timeIntervalSince($0.at) / range.window, ChartWords.moment($0.at, span: range.window, now: now)) }, inset: 8).padding(.leading, Self.words).padding(.top, 2)
                }
            }
            .onAppear { jump(scroll) }
            .onChange(of: router.metric) { jump(scroll) }
        }
        .task(id: range) { await readSaved() }
        .onChange(of: range) { pointed = nil }
        #if DEBUG
        .task { try? await Task.sleep(for: .seconds(0.7)); pointed = PreviewFakes.moment(range.window, end: Date()) ?? pointed }
        #endif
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

    // MARK: Rows

    /// How wide the words left of each chart are.
    private static let words: CGFloat = 206

    /// Processor or graphics, from 0 to 100%.
    private func share(_ kind: MetricKind, _ title: String, _ icon: String, _ key: String, now: Double?, _ color: Color, _ end: Date?) -> some View {
        let line = line(key, now: now, color, end), high = line.highest(since: start(end)), v = value(line, now)
        let none = kind == .gpu && now == nil && history.gpu.samples.isEmpty
        return row(kind, title, icon, spec([line], top: 100, [(1, "100%"), (0.5, "50%")], end), none: none ? ("No GPU reading", "This Mac does not report how busy its GPU is.") : nil) {
            big(v.map { ("\(Int($0.rounded()))", "%") }, none: none)
            note(when ?? high.map { "Highest \(Int(max($0, now ?? 0).rounded()))%" } ?? "")
        }
    }

    private func memory(_ end: Date?) -> some View {
        let c = system.current, total = Double(c.memoryTotalBytes), line = line(Key.mem, now: total > 0 ? Double(c.memoryUsedBytes) : nil, PK.up, end)
        let v = value(line, total > 0 ? Double(c.memoryUsedBytes) : nil)
        return row(.memory, "Memory", "memorychip", spec([line], top: max(total, 1), total > 0 ? [(1, PerformanceText.memory(c.memoryTotalBytes)), (0.5, PerformanceText.memory(c.memoryTotalBytes / 2))] : [(1, "")], end)) {
            big(v.map { PerformanceText.split(PerformanceText.memory(UInt64(max(0, $0)))) })
            note(when ?? (total > 0 ? "of \(PerformanceText.memory(c.memoryTotalBytes)), \(PerformanceText.swap(c.swapUsedBytes))" : ""))
        }
    }

    /// Down above the line, up below it, on one scale.
    private func network(_ end: Date?) -> some View {
        let c = system.current, d = system.hasRates ? Double(c.netBytesInPerSec) : nil, u = system.hasRates ? Double(c.netBytesOutPerSec) : nil
        var down = line(Key.netIn, now: d, PK.down, end), up = line(Key.netOut, now: u, PK.up, end); up.below = true; down.below = false
        let from = start(end), top = PerformanceText.niceRate(max(down.highest(since: from) ?? 0, (up.highest(since: from) ?? 0) * ChartSpec.mirror))
        return row(.net, "Network", "globe", spec([down, up], top: top, [(1, PerformanceText.rate(top))], end)) {
            HStack(spacing: 6) { arrow("arrow.down", 14, PK.down); big(value(down, d).map { PerformanceText.split(PerformanceText.rate($0)) }) }
            HStack(spacing: 7) { arrow("arrow.up", 10.5, PK.up); Text(value(up, u).map { PerformanceText.rate($0) } ?? "–").monospacedDigit() }.font(.system(size: 13)).foregroundStyle(PK.ink2).frame(height: 18).padding(.leading, 1)
        }
    }

    private func row(_ kind: MetricKind, _ title: String, _ icon: String, _ spec: ChartSpec, none: (String, String)? = nil, @ViewBuilder words: () -> some View) -> some View {
        let empty = none ?? nothing(spec)
        return PKCard {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 7) { PKIcon(icon, size: 12.5).foregroundStyle(PK.blue).frame(width: 15); Text(title).font(.system(size: 13, weight: .semibold)).accessibilityAddTraits(.isHeader) }.frame(height: 17).padding(.bottom, 5)
                    words()
                }
                .lineLimit(1).padding(.leading, 16).padding(.top, 20).frame(width: Self.words, alignment: .leading).frame(maxHeight: .infinity, alignment: .top)
                if let empty {
                    ChartWait(title: empty.0, text: empty.1, waits: none == nil && range.isLive)
                } else {
                    SmoothChart(spec, pointed: $pointed).animation(.smooth(duration: 0.6), value: spec.top)
                }
            }
            .frame(height: 146)
        }
        .accessibilityElement(children: .combine).id(kind)
    }

    /// What to say while there is no line to draw. nil when there is one, or
    /// when saved readings are on their way.
    private func nothing(_ spec: ChartSpec) -> (String, String)? {
        if spec.lines.contains(where: \.isDrawable) || (!range.isLive && savedRange != range && !failed) { return nil }
        if range.isLive { return ("Collecting the first readings", "The line grows from the right, a few seconds from now.") }
        return failed ? ("Pulse could not read its saved history", "The live view still works.") : ("Nothing saved for this range yet", "Pulse saves a reading every minute while it runs.")
    }

    private func big(_ v: (String, String)?, none: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            if let v {
                Text(v.0).font(.system(size: 26, weight: .semibold)).tracking(-0.7).monospacedDigit()
                Text(v.1).font(.system(size: 13, weight: .semibold)).foregroundStyle(PK.ink2)
            } else { Text(none || pointed != nil ? "–" : "Reading").font(.system(size: 17, weight: .semibold)).foregroundStyle(PK.ink2) }
        }
        .fixedSize().frame(height: 31)
    }
    private func note(_ t: String) -> some View { Text(t).font(.system(size: 12.5)).monospacedDigit().foregroundStyle(PK.ink2).minimumScaleFactor(0.85).frame(height: 17).padding(.top, 1) }
    private func arrow(_ name: String, _ size: CGFloat, _ color: Color) -> some View { Image(systemName: name).font(.system(size: size, weight: .bold)).foregroundStyle(color).accessibilityLabel(name == "arrow.down" ? "Down" : "Up") }

    // MARK: Data

    private func spec(_ lines: [ChartLine], top: Double, _ scale: [(at: Double, text: String)], _ end: Date?) -> ChartSpec {
        ChartSpec(lines: lines, span: range.window, end: end, lag: PerformanceText.live.lag, top: top, scale: scale, inset: 8, fades: true)
    }
    private func start(_ end: Date?) -> Date { (end ?? Date().addingTimeInterval(-PerformanceText.live.lag)).addingTimeInterval(-range.window) }

    private func line(_ key: String, now current: Double?, _ color: Color, _ end: Date?) -> ChartLine {
        guard let end else { return ChartLine(live: history.liveSamples(key), color, step: PerformanceText.live.step, join: PerformanceText.live.join) }
        let plan = PerformanceText.steps(range), from = end.addingTimeInterval(-range.window)
        let points = savedRange == range ? (saved[key] ?? []).map { ChartSlots.Point($0.ts, $0.avg) } : []
        let steps = if let current, !points.isEmpty { ChartSlots.values(points, now: .init(end, current), span: range.window, count: plan.count, bridge: plan.bridge) } else { ChartSlots.values(points, from: from, to: end, count: plan.count, bridge: plan.bridge) }
        return ChartLine(steps, color, from: from, to: end)
    }

    /// The pointed moment's value, or the one of right now.
    private func value(_ line: ChartLine, _ now: Double?) -> Double? { pointed.map { line.value(at: $0.at) } ?? now }
    private var when: String? { pointed.map { ChartWords.at($0.at, span: range.window) } }
}

/// In place of a chart: what is missing, and a quiet line while Pulse waits.
private struct ChartWait: View {
    let title: String, text: String, waits: Bool
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var dim = false
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.system(size: 13, weight: .semibold)); Text(text).font(.system(size: 12.5)).foregroundStyle(PK.ink2)
        }
        .fixedSize(horizontal: false, vertical: true).padding(.leading, 8).padding(.trailing, 16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) {
            if waits {
                LinearGradient(colors: [.clear, PK.ink3.opacity(0.45)], startPoint: .leading, endPoint: .trailing).frame(height: 2).padding(.bottom, 20).opacity(dim ? 0.35 : 1)
                    .onAppear { if !still, !PageDrawing.on { withAnimation(.easeInOut(duration: 1.1).repeatForever()) { dim = true } } }
            }
        }
    }
}

/// Words and scales for the Performance page.
enum PerformanceText {
    /// "46.5 GB" as a number and its unit.
    static func split(_ t: String) -> (String, String) { let p = t.split(separator: " ", maxSplits: 1).map(String.init); return p.count == 2 ? (p[0], p[1]) : (t, "") }

    /// Live readings come every 2 to 5 seconds: how long one step of the line
    /// is, how far behind the clock it runs, and the longest silence it joins.
    static let live = (step: 4.0, lag: 10.0, join: 20.0)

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

    /// How finely each saved range is drawn. There is a reading for every minute.
    static func steps(_ r: HistoryRange) -> (count: Int, bridge: Int) {
        switch r { case .live: (60, 2); case .minute: (120, 2); case .hour, .day: (168, 1) }
    }

    private static func trimmed(_ v: Double) -> String { let s = String(format: "%.1f", v); return s.hasSuffix(".0") ? String(s.dropLast(2)) : s }
}
