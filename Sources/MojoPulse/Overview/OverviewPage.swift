import AppKit
import SwiftUI

enum OverviewTab: Hashable, Sendable { case now, test, wifi, history }

/// Where someone is in Network overview.
struct OverviewWhere: Hashable, Sendable {
    var tab = OverviewTab.now
    /// An older test, opened from the list.
    var test: UUID?
    /// Walking around to find a better spot.
    var spot = false
}

/// Network overview: how the connection is doing, what slows it down, who shares
/// the air, and what happened before. From the design signed off on 2026-12-24.
struct OverviewPage: View {
    let s: PulseServices
    var body: some View { OverviewTabs(s: s, engine: s.speedTest, sentinel: s.sentinel, wifi: s.wifi, system: s.system, info: s.networkInfo, safety: s.networkSafety) }
}

enum OverviewWords {
    /// "this morning", for a signal that was strong earlier today and is not now.
    static func when(strong all: [(Date, Double)], now: Date) -> String? {
        guard let last = all.last(where: { Signal.level(Int($0.1.rounded())) == .strong })?.0, now.timeIntervalSince(last) > 600 else { return nil }
        if now.timeIntervalSince(last) < 5400 { return "\(max(1, Int(now.timeIntervalSince(last) / 60))) minutes ago" }
        let h = Calendar.current.component(.hour, from: last), n = Calendar.current.component(.hour, from: now)
        return h < 12 ? "this morning" : n >= 18 && h < 18 ? "this afternoon" : "earlier today"
    }
}

private struct OverviewTabs: View {
    let s: PulseServices
    @ObservedObject var engine: SpeedTestEngine
    @ObservedObject var sentinel: NetworkSentinel
    @ObservedObject var wifi: WiFiCollector
    @ObservedObject var system: SystemCollector
    @ObservedObject var info: NetworkInfo
    @ObservedObject var safety: NetworkSafetyModel
    @EnvironmentObject private var router: PulseRouter
    @StateObject private var watch = PathWatch()
    @State private var drops = NetDrops()
    @State private var hostName = NetworkVisibilityModel.localBonjourName()
    @State private var wasStrong: String?

    private var ongoing: Outage? { drops.items.first { $0.isOngoing && $0.offline } }

    private var reading: NetworkReading {
        #if DEBUG
        if let r = NetSamples.network { return r }
        #endif
        var r = NetworkReading.live(wifi: wifi, info: info, sentinel: sentinel, system: system, safety: safety)
        r.offline = r.offline || ongoing != nil; r.offlineSince = ongoing?.start
        r.router = watch.answer; r.hostName = hostName
        return r
    }

    var body: some View {
        let r = reading, k = kit(r)
        Group {
            switch router.overview.tab {
            case .now: NowTab(k: k, engine: engine, watch: watch, drops: shownDrops, check: check)
            case .test: TestTab(k: k, engine: engine)
            case .wifi: if router.overview.spot { SpotTab(k: k) } else { WiFiTab(k: k, watch: watch, location: s.location) }
            case .history: PastTab(k: k, engine: engine)
            }
        }
        .task {
            info.refreshLocal()
            guard !PageDrawing.on else { return }
            safety.refreshIfStale(); await info.refreshPublic()
        }
        .task { while !Task.isCancelled { await loadDrops(); try? await Task.sleep(for: .seconds(5)) } }
        .task(id: "\(r.name) \(r.onWiFi) \(r.hasLink)") { if r.hasLink { let e = engine; await watch.run(wifi: r.onWiFi) { e.phase.isRunning } } }
        .task(id: r.name) { wasStrong = await strong() }
    }

    private var shownDrops: NetDrops {
        #if DEBUG
        if let d = NetSamples.networkDrops { return d }
        #endif
        return drops
    }

    /// Everything the four views share.
    private func kit(_ r: NetworkReading) -> OverviewKit {
        var names = PathNames(mac: ThisMac.kind, network: r.name, wifi: r.onWiFi, linkSub: r.onWiFi ? watch.air.map { PathNames.link($0.link) } ?? "" : watch.link ?? "", router: watch.router, provider: info.egress.flatMap { $0.looksLikeVPNExit ? nil : $0.isp ?? $0.asnOrg })
        var hints = NetHints(wasStrong: wasStrong, tested: !engine.history.isEmpty)
        if let top = s.net.book.days.compactMap({ k, d in d.last.map { (k, $0.tx) } }).max(by: { $0.1 < $1.1 }) { hints.sender = s.net.book.name(top.0); hints.sent = top.1 }
        #if DEBUG
        if let n = NetSamples.names { names = n }; if let h = NetSamples.hints { hints = h }
        #endif
        return OverviewKit(s: s, reading: r, names: names, hints: hints, router: router, gateway: watch.router, tabs: PKBar("Network overview", [.init(id: .now, title: "Now", icon: "pulse", sub: "How it is doing"), .init(id: .test, title: "Test", icon: "gauge.with.needle", sub: "Find the cause"), .init(id: .wifi, title: "Wi-Fi", icon: "wifi", sub: "Signal strength"), .init(id: .history, title: "History", icon: "clock", sub: "Drops and tests")],
                           selection: Binding { router.overview.tab } set: { router.overview = OverviewWhere(tab: $0) }))
    }

    private func check() {
        info.refresh(); hostName = NetworkVisibilityModel.localBonjourName(); safety.run()
        router.overview = OverviewWhere(tab: .test); engine.run(quick: true)
    }

    private func loadDrops() async {
        guard let db = s.database else { return }
        let now = Date()
        // Read a little further back, so an outage that began before the window still counts.
        let samples = await Task.detached { try? db.fetchReachability(since: now.addingTimeInterval(-30 * 86_400)) }.value
        guard let samples, !Task.isCancelled else { return }
        drops = NetDrops.make(ConnectivityAnalysis.outages(from: samples, now: now), now: now)
    }

    /// When the signal was last strong today, for someone sitting in a weak spot now.
    private func strong() async -> String? {
        guard let db = s.database, !PageDrawing.on else { return nil }
        let now = Date(), start = Calendar.current.startOfDay(for: now), name = wifi.current.ssid ?? "wifi"
        return await Task.detached {
            let log = NetLog(entries: (try? db.fetchNetLog()) ?? []), all = log.only(name, (try? db.fetchMetricRollups(metric: "wifi.rssi", since: start)) ?? []) { $0.ts }
            return OverviewWords.when(strong: all.map { ($0.ts, $0.avg) }, now: now)
        }.value
    }
}

/// What the views share, and what their buttons do.
@MainActor struct OverviewKit {
    let s: PulseServices, reading: NetworkReading, names: PathNames, hints: NetHints, router: PulseRouter, gateway: String?, tabs: PKBar<OverviewTab>

    func test() { router.overview = OverviewWhere(tab: .test); s.speedTest.run() }

    func act(_ a: NetTry.Act, story: TestStory? = nil, at: Date = Date()) {
        switch a {
        case .spot: router.overview = OverviewWhere(tab: .wifi, spot: true)
        case .test, .again: test()
        case .channels: router.overview = OverviewWhere(tab: .wifi)
        case .sending: router.open(.activity) { $0.net.tab = .live }
        case .copy: if let story { copy(story, at) }
        case .routerPage: if let g = gateway, let u = URL(string: "http://\(g)") { NSWorkspace.shared.open(u) }
        case .signIn: NSWorkspace.shared.open(URL(string: "http://captive.apple.com")!)
        case .wifiSettings: NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.wifi-settings-extension")!)
        }
    }
    func copy(_ story: TestStory, _ at: Date) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(ProviderReport.text(story, at: at, provider: names.provider), forType: .string) }

    static func label(_ a: NetTry.Act) -> (String, String) {
        switch a {
        case .spot: ("Find a better spot", "wifi"); case .test: ("Test my network", "gauge.with.needle"); case .again: ("Test again", "gauge.with.needle"); case .channels: ("Show channels", "chart.bar")
        case .sending: ("See who is sending", "flow"); case .copy: ("Copy for your provider", "square.on.square"); case .routerPage: ("Open router page", "globe"); case .signIn: ("Open sign-in page", "globe"); case .wifiSettings: ("Open Wi-Fi settings", "gearshape")
        }
    }
}

// MARK: - Shared parts

/// What to do about it, best first, each with the button that starts it.
struct TryList: View {
    let title: String, tries: [NetTry], note: String, act: (NetTry.Act) -> Void
    @State private var copied = false
    init(_ tries: [NetTry], title: String = "What to try", note: String = "Best first", act: @escaping (NetTry.Act) -> Void) { self.tries = tries; self.title = title; self.note = note; self.act = act }
    var body: some View {
        PKSection(title, note: note) {
            PKCard {
                ForEach(tries.indices, id: \.self) { i in
                    let t = tries[i]
                    HStack(spacing: 13) {
                        Text("\(i + 1)").font(.system(size: 13, weight: .bold)).foregroundStyle(i == 0 ? PK.onSel : PK.blue).frame(width: 28, height: 28).background(Circle().fill(i == 0 ? PK.sel : PK.soft).shadow(color: i == 0 ? PK.glow : .clear, radius: 8)).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(t.title).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(PK.ink)
                            if !t.text.isEmpty { Text(t.text).font(.system(size: 12.5)).foregroundStyle(PK.ink2) }
                        }
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
                        if let a = t.act {
                            let l = OverviewKit.label(a)
                            PKTool(a == .copy && copied ? "Copied" : l.0, a == .copy && copied ? "checkmark" : l.1, height: 30) { act(a); if a == .copy { copied = true; Task { try? await Task.sleep(for: .seconds(2)); copied = false } } }
                        }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 12)
                    .overlay(alignment: .bottom) { if i < tries.count - 1 { PK.line.frame(height: 1) } }
                }
            }
        }
    }
}

/// Every single thing a test looked at. Clicking one shows its numbers.
struct CheckList: View {
    let checks: [TestCheck]
    @State private var open: Set<String> = []
    var body: some View {
        PKSection("What was checked", note: "Click one to see its numbers") {
            PKCard { ForEach(checks) { c in row(c, last: c.id == checks.last?.id) } }
        }
        #if DEBUG
        .onAppear { if let o = NetSamples.openCheck { open = [o] } }
        #endif
    }
    private func row(_ c: TestCheck, last: Bool) -> some View {
        let tone: PKTone = switch c.mark { case .ok: .ok; case .watch: .watch; case .bad: .serious; case .wait: .neutral }, on = open.contains(c.id)
        return VStack(spacing: 0) {
            Button { withAnimation(.easeOut(duration: 0.16)) { if on { open.remove(c.id) } else { open.insert(c.id) } } } label: {
                HStack(spacing: 12) {
                    PKIcon(c.icon, size: 14).foregroundStyle(tone.fill).frame(width: 30, height: 30).background(tone.fill.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 0) { Text(c.title).fontWeight(.semibold).foregroundStyle(PK.ink); Text(c.text).font(.system(size: 12)).foregroundStyle(PK.ink2).fixedSize(horizontal: false, vertical: true) }.frame(maxWidth: .infinity, alignment: .leading)
                    Text(c.value).fontWeight(.semibold).monospacedDigit().foregroundStyle(PK.ink).lineLimit(1).fixedSize()
                    PKPill(c.word, tone).fixedSize()
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(PK.ink3).rotationEffect(.degrees(on ? 90 : 0)).accessibilityHidden(true)
                }
                .padding(.horizontal, 14).padding(.vertical, 9).contentShape(Rectangle())
            }
            .buttonStyle(PKRowButtonStyle()).accessibilityElement(children: .combine).accessibilityValue(on ? "Open" : "Closed")
            if on {
                VStack(spacing: 0) { ForEach(c.numbers.indices, id: \.self) { i in HStack { Text(c.numbers[i].name).foregroundStyle(PK.ink2); Spacer(); Text(c.numbers[i].value).monospacedDigit().foregroundStyle(PK.ink).textSelection(.enabled) }.font(.system(size: 12.5)).frame(height: 24) } }
                    .padding(.leading, 56).padding(.trailing, 14).padding(.bottom, 9)
            }
        }
        .overlay(alignment: .bottom) { if !last { PK.line.frame(height: 1) } }
    }
}

/// Tests from before. Clicking one opens what it found.
struct PastTests: View {
    let tests: [SpeedTestResult], book: TestBook, note: String, open: (SpeedTestResult) -> Void; var most = 8
    @State private var all = false
    private let cols = [PKColumn("When", 23.5), PKColumn("Down", 15, .trailing), PKColumn("Up", 14, .trailing), PKColumn("Delay, busy", 17, .trailing), PKColumn("What Pulse found", 30.5)]
    var body: some View {
        let shown = all ? tests : Array(tests.prefix(most))
        PKSection("Past tests", note: note) {
            PKTable(cols) {
                ForEach(shown) { r in
                    let st = TestStory(book.facts(r)), hidden = tests.count - shown.count
                    Button { open(r) } label: {
                        PKCells(cols, last: r.id == shown.last?.id && hidden == 0) {
                            Text(NetText.when(r.at, alwaysTime: true)); Text(r.downMbps.map { PathText.speed($0) } ?? "–"); Text(r.upMbps.map { PathText.speed($0) } ?? "–"); Text(st.facts.busyDelay.map(PathText.ms) ?? "–")
                            PKPill(st.label, st.found.problem == .none ? .ok : .watch).fixedSize()
                        }
                        .lineLimit(1).monospacedDigit().foregroundStyle(PK.ink)
                    }
                    .buttonStyle(PKRowButtonStyle()).accessibilityElement(children: .combine).accessibilityHint("Shows this test")
                }
                if tests.count > shown.count { Button { all = true } label: { PKRow("Show all \(tests.count)", last: true) { EmptyView() } }.buttonStyle(PKRowButtonStyle()) }
            }
        }
    }
}

/// The dark view first, edge to edge, and the rest below it.
struct OverviewBody<Stage: View, Content: View>: View {
    @ViewBuilder var stage: Stage
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                stage
                VStack(alignment: .leading, spacing: 18) { content }.frame(maxWidth: .infinity, alignment: .topLeading).padding(.horizontal, 22).padding(.top, 16).padding(.bottom, 24)
            }
        }
        .keepsScroll()
    }
}
