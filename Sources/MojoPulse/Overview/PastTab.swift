import SwiftUI

enum PastSpan: String, CaseIterable { case day = "24 hours", week = "7 days", month = "30 days"
    var seconds: TimeInterval { switch self { case .day: 86_400; case .week: 7 * 86_400; case .month: 30 * 86_400 } }
    var points: Int { switch self { case .day: 145; case .week: 169; case .month: 181 } }
    var join: TimeInterval { switch self { case .day: 1200; case .week: 3 * 3600; case .month: 9 * 3600 } }
    /// Five even marks under the chart.
    func ticks(_ now: Date) -> [String] {
        (0..<5).map { i in
            if i == 4 { return "Now" }; let t = now.addingTimeInterval(-seconds * Double(4 - i) / 4)
            guard self == .day else { return NetText.date(t, now: now) }
            let h = t.formatted(.dateTime.hour()); return i == 0 ? "Yesterday, \(h)" : h
        }
    }
}

/// Everything History shows for one span of time.
struct PastReading: Sendable {
    var plots: [NetMetric: NetPlot] = [:], bands: [(from: Double, to: Double, out: Bool)] = [], events: [NetTrouble] = [], downtime: TimeInterval = 0, started: Date?, tests: [SpeedTestResult] = [], usual: Double?
    /// Only a few minutes of readings and nothing happened yet.
    var isNew: Bool { events.isEmpty && tests.isEmpty && !plots.values.contains { !$0.isEmpty } }
}

/// History: drops, slow times and past tests, for any network this Mac was on.
struct PastTab: View {
    let k: OverviewKit
    @ObservedObject var engine: SpeedTestEngine
    @State private var span = PastSpan.day
    @State private var metric = NetMetric.response
    /// nil until the user picks: this network once Pulse knows which readings are its own.
    @State private var here: Bool?
    @State private var covered = false
    @State private var reading: PastReading?
    @State private var all = false

    private var network: String { k.reading.onWiFi ? k.s.wifi.current.ssid ?? "wifi" : "ethernet" }
    private var shown: PastReading? {
        #if DEBUG
        if let p = NetSamples.past { return p }
        #endif
        return reading
    }
    private struct Ask: Equatable { let span: PastSpan, here: Bool?, network: String, tests: Int }

    var body: some View {
        let p = shown
        PKPage(k.reading.name, subtitle(p), flush: true, tabs: k.tabs) {
            PKSegmented(PastSpan.allCases.map { ($0, $0.rawValue) }, selection: $span, tool: true)
            NetPickMenu("Networks", [(true, "This network"), (false, "All networks")], selection: Binding { here ?? covered } set: { here = $0 })
        } content: {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let p { if p.isNew { PKEmpty("clock", "Nothing to show yet", "Pulse notes drops and slow times as they happen, and keeps every test you run.") { PKTool("Test my network", "gauge.with.needle", .main, action: k.test) } } else { full(p) } }
                    else { PKEmpty("clock", "Reading history", "", working: true) }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading).padding(.horizontal, 22).padding(.top, 10).padding(.bottom, 24)
            }
            .keepsScroll()
        }
        .kept("past.span", $span).kept("past.metric", $metric).kept("past.here", $here)
        .task(id: Ask(span: span, here: here, network: network, tests: engine.history.count)) { while !Task.isCancelled { await load(); try? await Task.sleep(for: .seconds(60)) } }
    }

    private func subtitle(_ p: PastReading?) -> String {
        guard let p else { return "Reading history" }
        if p.isNew { return p.started.map { "Started \(NetText.inSentence($0).replacingOccurrences(of: " at ", with: ", "))" } ?? "Just started" }
        return p.downtime >= 1 ? "\(p.downtime < 60 ? NetText.span(p.downtime) : p.downtime < 5400 ? NetText.count(Int(p.downtime / 60), "minute", "minutes") : NetText.span(p.downtime)) without internet in 7 days" : "No drops in 7 days"
    }

    @ViewBuilder private func full(_ p: PastReading) -> some View {
        let plot = p.plots[metric] ?? NetPlot(), usual = metric == .response ? p.usual : nil
        PKSection(metric.title, note: usual.map { "Dashed line is your usual, \(NetText.ms($0)) ms" } ?? "") {
            PKSegmented(NetMetric.allCases.map { ($0, $0.rawValue) }, selection: $metric, bright: true).padding(.bottom, 1)
            PKChart(series: metric == .response ? [.init(plot.first, PK.down, fill: false), .init(plot.second, PK.teal, fill: false)] : metric == .traffic ? [.init(plot.first, PK.down, fill: false), .init(plot.second, PK.up, fill: false)] : [.init(plot.first, PK.down, fill: false)],
                    top: plot.top, topLabel: plot.topLabel, ticks: span.ticks(Date()), height: 170, dashed: plot.isEmpty ? nil : usual)
                .overlay(alignment: .bottom) {
                    GeometryReader { g in ForEach(p.bands.indices, id: \.self) { i in let b = p.bands[i]; RoundedRectangle(cornerRadius: 3).fill((b.out ? PK.red : PK.amber).opacity(0.17)).frame(width: max(3, g.size.width * (b.to - b.from))).offset(x: g.size.width * b.from) } }
                        .frame(height: 170).padding(.horizontal, 14).padding(.bottom, 29).allowsHitTesting(false).accessibilityHidden(true)
                }
                .overlay { if plot.isEmpty { Text("No checks in this time.").font(.system(size: 12.5)).foregroundStyle(PK.ink2) } }
            PKLegend((metric == .response ? [(PK.down, "Internet"), (PK.teal, "Router")] : metric == .traffic ? [(PK.down, "Down"), (PK.up, "Up")] : [(PK.down, metric == .dns ? "Name server" : "Internet")]) + [(PK.red, "No internet"), (PK.amber, "Slow")]).padding(.top, 1)
        }
        let events = all ? p.events : Array(p.events.prefix(6)), now = Date()
        PKSection("What happened", note: "Past \(span.rawValue)") {
            PKCard {
                if events.isEmpty { PKRow("No drops and no slow times", last: true) { PKDot(PK.green) } trail: { EmptyView() } }
                ForEach(events) { e in PKRow(e.title(now: now), Calendar.current.isDateInToday(e.start) ? NetText.clock(e.start) : NetText.when(e.start, now: now, alwaysTime: true), sub: e.text, last: e == events.last && p.events.count == events.count) { PKDot(e.isOutage ? PK.red : PK.amber) } }
                if p.events.count > events.count { Button { all = true } label: { PKRow("Show all \(p.events.count)", last: true) { EmptyView() } }.buttonStyle(PKRowButtonStyle()) }
            }
        }
        if !p.tests.isEmpty { PastTests(tests: p.tests, book: TestBook(p.tests), note: NetText.count(p.tests.count, "test", "tests")) { r in k.router.open(.network) { $0.overview = OverviewWhere(tab: .test, test: r.id) } } }
    }

    // MARK: Reading

    private func load() async {
        guard let db = k.s.database, !PageDrawing.on || NetSamples_isOff else { return }
        let name = network, pick = here, span = span, tests = TestBook(engine.history)
        let made = await Task.detached(priority: .userInitiated) { Self.read(db, name, pick, span, mine: tests.on(name), everyone: tests.all) }.value
        guard !Task.isCancelled else { return }
        reading = made.reading; covered = made.covered
        await nameApps(made.reading)
    }

    nonisolated static func read(_ db: Database, _ name: String, _ pick: Bool?, _ span: PastSpan, mine: [SpeedTestResult], everyone: [SpeedTestResult], now: Date = Date()) -> (reading: PastReading, covered: Bool) {
        let from = now.addingTimeInterval(-span.seconds), week = now.addingTimeInterval(-7 * 86_400), first = min(from, week)
        let learned = (try? db.sentinelBaseline(network: name, metric: "rtt.inet")).flatMap { $0 }, router = (try? db.sentinelBaseline(network: name, metric: "rtt.gw")).flatMap { $0 }
        let log = NetLog(entries: (try? db.fetchNetLog()) ?? []), covers = log.covers(from), only = pick ?? covers ? name : nil, tests = only == nil ? everyone : mine
        func rows(_ m: String) -> [MetricRollupRow] { log.only(only, (try? db.fetchMetricRollups(metric: m, since: from)) ?? []) { $0.ts } }
        let r = NetPast.Rows(internet: rows("net.rtt.inet"), router: rows("net.rtt.gw"), signal: rows("wifi.rssi"), down: rows("netIn"), up: rows("netOut"), answered: rows("net.gw"))
        let typical = r.internet.map(\.avg).sorted(), usual = learned.flatMap { $0.samples >= 30 ? $0.value : nil } ?? (typical.count > 30 ? typical[typical.count / 2] : nil)
        let changes = (try? db.fetchReachability(since: first.addingTimeInterval(-5 * 86_400), limit: 100_000)) ?? []
        var p = PastReading(started: (try? db.fetchReachability(since: Date(timeIntervalSince1970: 0), limit: 1))?.first?.at, tests: tests, usual: usual)
        func plot(_ k: NetMetric, _ a: [MetricRollupRow], _ b: [MetricRollupRow]) {
            func m(_ a: [MetricRollupRow]) -> [MetricSample] { a.map { MetricSample(timestamp: $0.ts, value: $0.avg) } }
            p.plots[k] = NetPlot.make(k, m(a), m(b), from: from, to: now, points: span.points, join: span.join, start: "", usual: usual)
        }
        plot(.response, r.internet, r.router); plot(.loss, rows("net.loss.inet"), []); plot(.dns, rows("net.dns"), []); plot(.traffic, r.down, r.up)
        let outs = ConnectivityAnalysis.outages(from: changes, now: now).filter { ($0.end ?? now) >= first && (only == nil || log.network(at: $0.start.addingTimeInterval(-1)) == only || log.network(at: $0.start) == only) }
        p.downtime = outs.filter { $0.offline && ($0.end ?? now) >= week }.reduce(0) { $0 + $1.duration(now: now) }
        // The most this network has moved, from its own tests.
        let line = (down: tests.compactMap(\.downMbps).max().map { $0 * 125_000 }, up: tests.compactMap(\.upMbps).max().map { $0 * 125_000 })
        let slow = usual.map { NetPast.slowTimes(r, usual: $0, usualRouter: router?.value, line: line) { log.network(at: $0) == "ethernet" } } ?? []
        p.events = NetPast.all(slow, NetPast.outages(outs.filter { ($0.end ?? now) >= from }, r, now: now), now: now)
        p.bands = p.events.map { e in (max(0, e.start.timeIntervalSince(from) / span.seconds), min(1, (e.end ?? now).timeIntervalSince(from) / span.seconds), e.isOutage) }
        return (p, covers)
    }

    /// Which app filled the line, from the kept traffic of every app.
    private func nameApps(_ p: PastReading) async {
        guard let keeper = k.s.net.keeper else { return }; var p = p; let now = Date()
        for (i, e) in p.events.enumerated().prefix(12) {
            guard case .line(let up) = e.kind, let end = e.end else { continue }
            let uses = await keeper.ask { try $0.uses(from: e.start, to: end, now: now) } ?? []; var sums: [String: UInt64] = [:]
            for u in uses { sums[u.app, default: 0] += up ? u.bytes.tx : u.bytes.rx }
            // Older traffic is kept by the hour, so its amount would not fit a shorter time.
            if let top = sums.max(by: { $0.value < $1.value }), top.value > 1_000_000 { p.events[i].app = k.s.net.book.name(top.key); p.events[i].bytes = now.timeIntervalSince(e.start) < 20 * 3600 ? top.value : nil }
        }
        if !Task.isCancelled { reading = p }
    }
    private var NetSamples_isOff: Bool {
        #if DEBUG
        NetSamples.past == nil
        #else
        true
        #endif
    }
}
