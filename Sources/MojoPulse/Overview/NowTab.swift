import SwiftUI

/// Now: whether the connection works, and where it is slow if it does not.
struct NowTab: View {
    let k: OverviewKit
    @ObservedObject var engine: SpeedTestEngine
    @ObservedObject var watch: PathWatch
    let drops: NetDrops, check: () -> Void
    @State private var metric = NetMetric.response
    @State private var range = NetRange.live
    @State private var plot = NetPlot()

    private var ongoing: Outage? { drops.items.first { $0.isOngoing && $0.offline } }
    private var shownPlot: NetPlot {
        #if DEBUG
        if let p = NetSamples.networkPlot { return p }
        #endif
        return plot
    }
    private var story: NowStory {
        #if DEBUG
        if let n = NetSamples.now { return NowStory.make(k.reading, live: n.live, air: n.air, cable: n.cable, names: k.names, usualRouter: n.usualRouter, hints: k.hints) }
        #endif
        return NowStory.make(k.reading, live: watch.live, air: watch.air, cable: watch.cable, names: k.names, usualRouter: k.s.sentinel.quality.gwBaselineMs, hints: k.hints)
    }

    var body: some View {
        let r = k.reading, story = story, stopped = r.offline || !r.hasLink
        PKPage(r.name, r.subtitle, flush: true, tabs: k.tabs) {
            if !stopped { PKTool("Test my network", "gauge.with.needle", .main, action: k.test) }
            if r.hasLink { PKTool("Quick check", "arrow.clockwise", stopped ? .main : .plain, action: check) } else { PKTool("Open Wi-Fi settings", "gearshape", .main) { k.act(.wifiSettings) } }
        } content: {
            OverviewBody { PathStage(picture: story.picture) } content: {
                if !story.tries.isEmpty { TryList(story.tries, note: story.note) { k.act($0) } }
                if r.hasLink { if stopped { PKSection("Response time") { NetPlotView(plot: shownPlot, metric: .response, usual: nil) } } else if !shownPlot.isEmpty || r.state != .learning { response(r) } }
                if !stopped { PKColumns { network(r); dropsSection } } else if !r.hasLink { dropsSection }
            }
        }
        .kept("over.metric", $metric).kept("over.range", $range)
        .task(id: "\(metric.rawValue)\(range.rawValue)\(stopped)") { while !Task.isCancelled { await loadPlot(stopped); try? await Task.sleep(for: .seconds(glides(stopped) ? 2 : 5)) } }
        #if DEBUG
        .task { if let tab = NetSamples.networkTab { (metric, range) = tab } }
        #endif
    }

    private func response(_ r: NetworkReading) -> some View {
        PKSection(metric.title, note: metric.note(usual: r.usualMs), beside: true) {
            HStack(spacing: 10) {
                PKSegmented(NetMetric.allCases.map { ($0, $0.rawValue) }, selection: $metric, bright: true)
                PKSegmented(NetRange.allCases.map { ($0, $0.rawValue) }, selection: $range, bright: true)
            }
            .padding(.bottom, 1)
            NetPlotView(plot: shownPlot, metric: metric, usual: metric == .response ? r.usualMs : nil, stopped: r.state == .paused || r.state == .off)
        }
    }

    private func network(_ r: NetworkReading) -> some View {
        PKSection("This network") {
            PKCard {
                // A network Pulse only just met has a few things it cannot say yet.
                let rows = r.state == .learning ? r.details.filter { $0.1 != "Unknown" } : r.details
                ForEach(rows.indices, id: \.self) { i in
                    if i == 0 {
                        Button(action: k.s.openNetworkSafety) { PKRow(rows[i].0, rows[i].1) }.buttonStyle(PKRowButtonStyle()).accessibilityHint("Opens Network Safety")
                    } else {
                        PKRow(rows[i].0, last: i == rows.count - 1) { Text(rows[i].1).lineLimit(rows[i].0 == "VPN" ? 3 : 1).truncationMode(.middle).multilineTextAlignment(.trailing).textSelection(.enabled).help(rows[i].1) }
                    }
                }
            }
        }
    }

    private var dropsSection: some View {
        let now = Date(), shown = Array(drops.items.prefix(6))
        return PKSection("Recent drops", note: drops.items.isEmpty ? "" : "\(NetText.span(drops.total)) in 7 days") {
            PKCard {
                if shown.isEmpty { PKRow(k.reading.state == .learning ? "None seen yet" : drops.known ? "None in 7 days" : "Not read yet", last: true) { EmptyView() } }
                ForEach(shown) { o in
                    PKRow(o.offline ? "No internet" : "Slow connection", o.isOngoing ? "\(NetText.span(o.duration(now: now))) so far" : NetText.span(o.duration(now: now)),
                          sub: NetText.when(o.start, now: now, alwaysTime: true), last: o == shown.last) { PKDot(o.offline ? PK.red : PK.amber) }
                }
            }
        }
    }

    // MARK: Loading

    /// These two have a reading every few seconds, so their line can move.
    private func glides(_ stopped: Bool) -> Bool { !stopped && range == .live && (metric == .response || metric == .traffic) }

    private func loadPlot(_ stopped: Bool) async {
        let s = k.s, now = Date(), shown = stopped ? NetMetric.response : metric, usual = s.sentinel.quality.baselineMs
        let began = ongoing?.start ?? now, outageWindow = NetSlots.window(outage: now.timeIntervalSince(began))
        let span = stopped ? outageWindow.seconds : range.seconds, from = now.addingTimeInterval(-span)
        var a: [MetricSample] = [], b: [MetricSample] = []
        // What the page itself saw fills in between Pulse's own checks, or stands in for them when those are off.
        func seen(_ key: KeyPath<PathLive.Round, Double?>) -> [MetricSample] { watch.live.rounds.compactMap { r in r[keyPath: key].map { MetricSample(timestamp: r.at, value: $0) } } }
        if !stopped, range == .live, shown == .response { (a, b) = { ($0.internet + seen(\.internet), $0.router + seen(\.router)) }(s.sentinel.liveLatency()) }
        else if !stopped, range == .live, shown == .traffic { a = s.metricHistory.netIn.samples; b = s.metricHistory.netOut.samples }
        else if let db = s.database {
            let keys = shown.keys
            let rows = await Task.detached { keys.map { k in ((try? db.fetchMetricRollups(metric: k, since: from)) ?? []).map { MetricSample(timestamp: $0.ts, value: $0.avg) } } }.value
            a = rows[0]; b = rows.count > 1 ? rows[1] : []
        }
        if stopped { b += seen(\.router); a.removeAll { $0.timestamp > began } }
        guard !Task.isCancelled else { return }
        plot = NetPlot.make(shown, a, b, from: from, to: now, points: stopped ? 81 : range.points, join: stopped ? max(95, span / 40) : range.join,
                            start: stopped ? outageWindow.label : range.start, usual: stopped ? nil : usual, outage: stopped ? began : nil)
        if glides(stopped) { plot.live = [a, b].map { $0.sorted { $0.timestamp < $1.timestamp } } }
    }
}
