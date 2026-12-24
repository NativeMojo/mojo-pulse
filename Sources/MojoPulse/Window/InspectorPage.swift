import AIModel
import AppKit
import SwiftUI

/// One running program in detail, live. Reads only while it is on screen.
struct InspectorPage: View {
    enum Tab: Hashable { case overview, processes, network, tabs, more }

    let s: PulseServices, start: ProcInfo
    @EnvironmentObject var router: PulseRouter
    @StateObject private var model: ProcessInspectorModel
    @State private var tab: Tab = .overview
    /// The programs looked at before this one, so Back goes one step.
    @State private var trail: [(pid: Int, name: String)] = []
    @State private var width: CGFloat = 900
    @State private var asksToQuit = false
    @State private var couldNotQuit = false

    /// `network`: opened from Network activity, so its network use shows first.
    init(s: PulseServices, start: ProcInfo, network: Bool = false) {
        self.s = s; self.start = start
        _tab = State(initialValue: network ? .network : .overview)
        _model = StateObject(wrappedValue: ProcessInspectorModel(target: start))
        #if DEBUG
        if PreviewFakes.inspectorTab != .overview { _tab = State(initialValue: PreviewFakes.inspectorTab) }
        #endif
    }

    private var whole: Bool { model.targetIsRoot }
    /// The target and everything it started.
    private var family: [FamilyProc] { InspectorText.branch(of: model.target.pid, in: model.family?.procs ?? []) }

    var body: some View {
        PKPage(model.target.name, subtitle, back: back, tabs: tabs) {
            PKTool("\(whole ? "Quit" : "End") \(DiskText.short(model.target.name, 32))", "power", .quit) { asksToQuit = true }.disabled(model.exited)
            if tab == .network, s.net.book.used[netApp]?.isEmpty == false { PKTool("Show on map", "chevron.right") { NetOpener(net: s.net, router: router).map(app: netApp) } }
        } content: {
            switch tab {
            case .overview: overview
            case .processes: processes
            case .network: network
            case .tabs: openTabs
            case .more: InspectorMore(model: model, router: router)
            }
        }
        .kept("view", $tab)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task { model.allowsLookups = s.settings.geoLookupEnabled; await model.run() }
        .onChange(of: tab) { _, t in
            model.selectedTab = t == .tabs ? .network : .overview   // tabs are read only while they show
            if t == .tabs { Task { await model.forceTabsRefresh() } }
        }
        .onChange(of: model.browserKind) { _, k in if k == nil, tab == .tabs { tab = .overview } }
        .onReceive(NotificationCenter.default.publisher(for: .pulseInspectProcess)) { note in
            // Asked for the program this page was opened on while showing one of its parts.
            guard let p = note.object as? ProcInfo, p.pid == start.pid, p.pid != model.target.pid else { return }
            trail = []; tab = .overview; model.reset(to: p)
        }
        .confirmationDialog(quitTitle, isPresented: $asksToQuit) {
            Button(whole ? "Quit" : "End process", role: .destructive) { endTarget() }
            Button("Cancel", role: .cancel) {}
        } message: { Text(whole ? "Unsaved changes in it may be lost." : "The app it belongs to may recover, or may stop working properly.") }
        .alert("Could not quit \(model.target.name)", isPresented: $couldNotQuit) { Button("OK", role: .cancel) {} } message: { Text("It belongs to macOS or to another user, so Pulse is not allowed to quit it.") }
    }

    // MARK: Header

    private var subtitle: String { model.exited ? (width >= 830 ? "No longer running. These are its last numbers." : "No longer running") : InspectorText.signer(model.trust, short: width < 830) }

    /// The program looked at before this one, then the page this was opened from.
    private var back: PKBack? {
        guard let to = trail.last else { return nil }
        return PKBack(to.name) { trail.removeLast(); show(to.pid, remember: false) }
    }

    private var tabs: some View {
        PKBar(model.target.name, [.init(id: Tab.overview, title: "Overview", icon: "pulse"), .init(id: .processes, title: "Processes", icon: "list.bullet"), .init(id: .network, title: "Network", icon: "globe")]
              + (model.browserKind == nil ? [] : [.init(id: .tabs, title: "Open tabs", icon: "checkmark.square")]) + [.init(id: .more, title: "More", icon: "gearshape")], selection: $tab)
    }

    private var quitTitle: String { whole ? "Quit \(model.target.name)?" : "End \(model.target.name)?" }

    /// Asks an app to quit the normal way; anything else gets the standard stop
    /// signal.
    private func endTarget() {
        guard !model.exited else { return }
        let pid = pid_t(model.target.pid), path = model.target.path
        // The number may belong to another program by now.
        let now = ProcessPath.resolve(pid: model.target.pid, fallback: "")
        if !path.isEmpty, !now.isEmpty, now != path { return }
        if whole, let app = NSRunningApplication(processIdentifier: pid), app.terminate() { return }
        if kill(pid, SIGTERM) != 0 { couldNotQuit = true }
    }

    private func show(_ pid: Int, remember: Bool = true) {
        guard pid != model.target.pid else { return }
        let from = (pid: model.target.pid, name: model.target.name)
        guard model.family?.proc(pid) != nil else { if !remember { router.back() }; return }
        if remember { trail.append(from) }
        tab = .overview; model.retarget(to: pid)
    }

    // MARK: Overview

    @ViewBuilder private var overview: some View {
        HStack(alignment: .top, spacing: 14) { cpuCard; memoryCard; networkCard }
        let busy = InspectorText.busiest(family, target: model.target.pid)
        PKSection("Busiest right now") {
            PKTable(Self.columns) {
                if busy.top.isEmpty { PKCells(Self.columns, last: true) { Text("Reading").foregroundStyle(PK.ink2) } }
                ForEach(busy.top) { member($0, last: busy.rest.isEmpty && $0.id == busy.top.last?.id) }
                if !busy.rest.isEmpty {
                    Button { tab = .processes } label: {
                        cells("\(busy.rest.count) more", InspectorText.restJob(busy.rest, browser: model.browserKind != nil), cpu: busy.rest.reduce(0) { $0 + $1.cpu }, mem: busy.rest.reduce(0) { $0 + $1.memBytes }, last: true)
                    }
                    .buttonStyle(PKRowButtonStyle())
                }
            }
        }
        let groups = hosts, companies = InspectorText.companies(groups)
        PKSection("Where it connects", note: model.connectionsRead && !notVisible ? InspectorText.connectionNote(companies) : "") {
            PKCard {
                if companies.isEmpty { note(noConnections) }
                let top = Array(companies.prefix(companies.count > 6 ? 5 : 6))
                ForEach(top) { c in
                    Button { tab = .network } label: {
                        PKRow(c.name, sub: c.place, last: top.count == companies.count && c.id == top.last?.id) { PKDot(c.color) } trail: { Text(InspectorText.connections(c.count)) }
                    }
                    .buttonStyle(PKRowButtonStyle())
                }
                if companies.count > top.count {
                    let more = companies.dropFirst(top.count)
                    Button { tab = .network } label: { PKRow("\(more.count) more", InspectorText.connections(more.reduce(0) { $0 + $1.count }), last: true) }.buttonStyle(PKRowButtonStyle())
                }
            }
        }
    }

    private var cpuCard: some View {
        let series = whole ? model.cpuFamily : model.cpuTarget
        return card("CPU", series.latest.map { Fmt.cpu($0.value) } ?? "Reading", whole ? "of one core, \(model.familyCount) \(model.familyCount == 1 ? "process" : "processes")" : "of one core, this process only", series, PK.down, least: 10)
    }
    private var memoryCard: some View {
        let series = whole ? model.memFamily : model.memTarget
        return card("Memory", series.latest.map { Fmt.bytes(UInt64(max(0, $0.value))) } ?? "Reading", InspectorText.memoryTrend(series.samples), series, PK.up, least: 1)
    }
    private var networkCard: some View {
        let own = model.procRates[model.target.pid]
        let rate = whole ? model.netInRate.map { (down: $0, up: model.netOutRate ?? 0) } : own.map { (down: $0.inRate, up: $0.outRate) }
        let series = whole ? InspectorText.sum(model.netIn, model.netOut) : model.netTarget
        let sub = rate == nil && !whole && model.netInRate != nil ? "none of its own" : InspectorText.networkSub(rate, by: whole ? model.procRates : [:], target: model.target.pid)
        return card("Network", rate.map { Fmt.rate($0.down + $0.up) } ?? (sub == "none of its own" ? "0 KB/s" : "Reading"), sub, series, PK.teal, least: 2048)
    }

    private func card(_ title: String, _ value: String, _ sub: String, _ series: MetricSeries, _ color: Color, least: Double) -> some View {
        PKCard {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(PK.ink2).frame(height: 19)
                Text(value).font(.system(size: 22, weight: .bold)).monospacedDigit().frame(height: 28)
                Text(sub).font(.system(size: 12)).foregroundStyle(PK.ink2).minimumScaleFactor(0.85).frame(height: 18).padding(.bottom, 8)
                InspectorLine(series: series, color: color, least: least).frame(height: 44)
            }
            .lineLimit(1).padding(.horizontal, 14).padding(.vertical, 12)
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("\(title), \(value), \(sub)")
    }

    // MARK: Processes

    static let columns = [PKColumn("Process", 40), PKColumn("What it does", 30), PKColumn("CPU", 15, .trailing), PKColumn("Memory", 15, .trailing)]

    private var processes: some View {
        let all = family.sorted { ($0.cpu, $0.memBytes, $1.pid) > ($1.cpu, $1.memBytes, $0.pid) }
        return PKCard {
            PKCells(Self.columns) { ForEach(Self.columns.indices, id: \.self) { Text(Self.columns[$0].title).font(.system(size: 12, weight: .semibold)).foregroundStyle(PK.ink2) } }
            if all.isEmpty { note("Reading") }
            LazyVStack(spacing: 0) { ForEach(all) { member($0, last: $0.id == all.last?.id) } }
        }
    }

    private func member(_ p: FamilyProc, last: Bool) -> some View {
        Button { show(p.pid) } label: { cells(InspectorText.name(p), InspectorText.job(p, in: model.family, browser: model.browserKind != nil), cpu: p.cpu, mem: p.memBytes, last: last) }
            .buttonStyle(PKRowButtonStyle()).help("\(p.name), process ID \(p.pid)")
    }
    private func cells(_ name: String, _ job: String, cpu: Double, mem: UInt64, last: Bool) -> some View {
        PKCells(Self.columns, last: last) {
            Text(name).fontWeight(.medium).truncationMode(.middle).frame(height: 19); Text(job)
            Text(Fmt.cpu(cpu)).foregroundStyle(PK.ink2); Text(Fmt.bytes(mem)).foregroundStyle(PK.ink2)
        }
        .lineLimit(1)
    }

    // MARK: Connections

    /// Hosts this program talks to; for one part of an app, only its own.
    private var hosts: [HostGroup] {
        #if DEBUG
        if let fake = PreviewFakes.hosts { return fake }
        #endif
        return whole ? model.hostGroups : InspectorText.only(Set(family.map(\.pid)), in: model.hostGroups)
    }
    /// macOS hides the connections of other users' programs from apps.
    private var notVisible: Bool { model.connectionCount == 0 && model.detail.map { $0.user != NSUserName() && $0.user != "—" } == true }
    private var noConnections: String {
        !model.connectionsRead ? "Reading connections" : notVisible ? "macOS does not let Pulse see the connections of this program." : "No open connections right now."
    }

    /// The app this program belongs to, as Network activity knows it.
    private var netApp: String {
        #if DEBUG
        if s.net.fake { return NetSampleData.chrome }
        #endif
        return AppID.of(path: model.detail?.path ?? model.target.path, process: model.target.name).key
    }
    /// The processes on this page, when there are more of the same app elsewhere.
    private var netPart: Set<pid_t>? {
        if whole || s.net.fake { return nil }; let mine = Set(family.map { pid_t($0.pid) } + [pid_t(model.target.pid)]), k = netApp
        if k.hasSuffix(".app") { return s.net.running[k].map { mine.contains($0) } == true ? nil : mine }
        return s.net.live?.open.contains { $0.key.app == k && !mine.contains($0.pid) } == true ? mine : nil
    }
    private var network: some View {
        NetAppUse(s: s, net: s.net, app: netApp, part: netPart, waits: whole && model.listeningCount > 0 ? "It also waits for connections on \(model.listeningCount) \(model.listeningCount == 1 ? "port" : "ports"). Open ports shows who can reach them." : "")
    }

    // MARK: Browser tabs

    private var openTabs: some View {
        #if DEBUG
        if let fake = PreviewFakes.tabs { return openTabs(fake.access, fake.tabs, read: true, failed: false) }
        #endif
        return openTabs(model.tabsAccess, model.tabs, read: model.tabsFetchedOnce, failed: model.tabsFailed)
    }

    @ViewBuilder private func openTabs(_ access: BrowserTabs.Access, _ all: [BrowserTab], read: Bool, failed: Bool) -> some View {
        switch access {
        case .granted:
            if !read {
                if failed { PKEmpty("exclamationmark.triangle", "Pulse could not read the tabs", "\(model.rootName) did not answer. Pulse tries again every few seconds.").fillsPKPage() } else { PKCard { note("Reading tabs") } }
            } else {
                PKSection("Open tabs", note: failed ? "Could not refresh" : "\(all.count.formatted()) open") {
                    PKCard {
                        if all.isEmpty { note("No open tabs.") }
                        LazyVStack(spacing: 0) {
                            ForEach(Array(all.enumerated()), id: \.offset) { i, t in
                                PKRow(t.title.isEmpty ? t.url : t.title, sub: t.host, last: i == all.count - 1) { if t.active { PKPill("In front", .ok) } }.help(t.url)
                            }
                        }
                    }
                    Text("Browsers do not say how much CPU each tab uses.").font(.system(size: 12)).foregroundStyle(PK.ink2)
                }
            }
        case .ask, .unavailable:
            PKEmpty("rectangle.stack", "See which pages are open", "macOS asks once whether Pulse may read the tabs of \(model.rootName). You can change it later in System Settings, under Privacy & Security, Automation.") {
                Button("Show tabs") { model.requestTabsAccess() }.buttonStyle(.pkMain)
            }.fillsPKPage()
        case .denied:
            PKEmpty("hand.raised", "Pulse may not read these tabs", "To allow it, open System Settings, then Privacy & Security, Automation, and turn on \(model.rootName) under Mojo Pulse.") {
                Button("Open System Settings") { if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") { NSWorkspace.shared.open(u) } }.buttonStyle(.pk)
            }.fillsPKPage()
        }
    }

    private func note(_ text: String) -> some View { InspectorNote(text) }
}

struct InspectorNote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.system(size: 12.5)).foregroundStyle(PK.ink2).padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading) }
}

/// The last 60 seconds as a small line, like `PKChart` without its frame.
private struct InspectorLine: View {
    let series: MetricSeries, color: Color, least: Double
    var body: some View {
        let now = Date(), values = ChartSlots.values(series.samples.map { .init($0.timestamp, $0.value) }, from: now.addingTimeInterval(-60), to: now, count: 30, bridge: 4)
        let top = max((values.compactMap { $0 }.max() ?? 0) * 1.4, least)
        Canvas { g, size in
            var run: [CGPoint] = []
            func draw() {
                defer { run = [] }
                guard run.count > 1, let first = run.first, let last = run.last else { return }
                var p = Path(); p.addLines(run); g.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
                p.addLine(to: CGPoint(x: last.x, y: size.height)); p.addLine(to: CGPoint(x: first.x, y: size.height)); p.closeSubpath(); g.fill(p, with: .color(color.opacity(0.14)))
            }
            for (i, v) in values.enumerated() {
                guard let v else { draw(); continue }
                run.append(CGPoint(x: size.width * CGFloat(i) / CGFloat(values.count - 1), y: size.height - CGFloat(min(1, max(0, v / top))) * (size.height - 2)))
            }
            draw()
        }
    }
}
