import AIModel
import AppKit
import Combine
import SwiftUI

/// The menu that opens from the menu bar: is this Mac fine, what needs a look,
/// how is it doing, and the way into the window. The words come from
/// `HomeReading`; the sizes come from the signed-off design (2026-12-23), and the
/// colors and surfaces are the window's: the Halo look.
@MainActor struct HomeActions {
    var open: (PulsePage) -> Void = { _ in }
    var openAlert: (Incident) -> Void = { _ in }
    var openQuiet: () -> Void = {}
    var openAround: (AroundWhere.Goal) -> Void = { _ in }
    var openApp: (String) -> Void = { _ in }, openAddOn: (String?) -> Void = { _ in }
    var openTest: () -> Void = {}
    var performance: (MetricKind) -> Void = { _ in }
    var topProcesses: () -> Void = {}
    var share: () -> Void = {}
    var close: () -> Void = {}
    var quit: () -> Void = {}
    var update: (UpdateAct) -> Void = { _ in }
    /// "Have a look" at what is still off, or not.
    var more: (Bool) -> Void = { _ in }
    /// "Show me" how the add-ons check works, or not.
    var addOns: (Bool) -> Void = { _ in }
}

/// What the menu remembers while it is open. The menu bar owns it, because the
/// view is made once and used again every time.
@MainActor final class HomeModel: ObservableObject {
    @Published private(set) var isOpen = false
    /// The list of every alert is shown instead of the overview.
    @Published var listsAll = false
    /// Rows that come and go are settled when the menu opens, so nothing moves
    /// under the pointer while someone is looking.
    @Published private(set) var showsNeural = false
    @Published private(set) var showsMedia = false
    /// Whether the AI map is one quiet line. Settled once, so the menu keeps its
    /// height while it is open. nil until it opened once.
    private(set) var foldsAI: Bool?
    private(set) var openedAt: Date?
    private weak var ai: AIMonitor?
    @Published private(set) var updates = SecurityUpdates.checking
    /// How many useful things are still off, while Pulse may ask about them.
    @Published var more: Int?
    @Published var addOns: AddOnTourText.Card?
    /// The line about add-ons. Whether it is there is settled when the menu opens. What it says can change.
    @Published private(set) var addOnLine: HomeAddOnLine?
    private var addOnChanges: AnyCancellable?
    let ports = OpenPortsModel()

    func opened(_ s: PulseServices) {
        let e = s.system.current.engines
        settle(neural: e.neuralActive, media: e.mediaActive)
        openedAt = Date(); foldsAI = HomeStrip.live(s.ai, since: openedAt, folded: nil)?.folded
        ai = s.ai; s.ai.menuOpened()
        s.networkInfo.refresh(); s.history.refresh(); s.updater.refresh(); s.security.recheck()
        if s.settings.securityMonitoringEnabled, ports.readAt.map({ Date().timeIntervalSince($0) > 60 }) ?? true { ports.refresh() }
        Task { let found = await SecurityUpdates.read(); if updates != found { updates = found } }
        follow(s.addOns)
        isOpen = true
    }
    func closed() { isOpen = false; listsAll = false; addOnChanges = nil; ai?.menuClosed() }
    /// Internal so tests can choose the watcher.
    func follow(_ w: AddOnWatch) {
        func line(_ w: AddOnWatch) -> HomeAddOnLine? { .make(w.memory, looks: w.looksForBad, now: Date()) }
        addOnLine = line(w)
        addOnChanges = w.$memory.dropFirst().afterChange().sink { [weak self, weak w] _ in Task { @MainActor in
            // No line now: it comes the next time the menu opens. And one that is there stays until then.
            guard let self, let w, self.addOnLine != nil, let new = line(w), new != self.addOnLine else { return }
            self.addOnLine = new
        } }
    }
    /// Internal so page previews can choose.
    func settle(neural: Bool, media: Bool) { showsNeural = neural; showsMedia = media }
}

extension HomeStrip {
    /// What the AI tools on this Mac do now.
    @MainActor static func live(_ ai: AIMonitor, since: Date?, folded: Bool?) -> HomeStrip? {
        let blind = if case .failed = ai.feed { true } else { false }
        return .make(ai.snapshot.map(ai.withKept), busy: ai.busy, oddities: ai.oddities, learning: ai.isLearning, blind: blind, seen: ai.seen, since: since, folded: folded)
    }
}

extension HomeReading {
    /// Whether this Mac is fine: what the head of the menu says, and the line about security.
    @MainActor static func look(_ s: PulseServices, ports: OpenPortsModel, updates: SecurityUpdates, allowed: Set<String>) -> HomeReading {
        let wifi = s.wifi, system = s.system, security = s.security, safety = s.networkSafety, incidents = s.engine.activeIncidents, memory = s.engine.memory
        var r = HomeReading()
        r.groups = AlertGroup.make(incidents)
        if !r.groups.isEmpty { r.scene = .now(s); r.quiet = memory.failed ? 0 : memory.kept(now: Date()).reduce(0) { $0 + $1.events.count } }
        r.securityOn = s.settings.securityMonitoringEnabled
        r.checking = r.securityOn && !security.current.scanned
        r.checkedAt = security.lastScanAt
        r.network = .live(wifi: wifi, info: s.networkInfo, sentinel: s.sentinel, system: system, safety: safety)
        // Before the first reading, no network means "not looked yet".
        if !system.hasRates { r.network.hasLink = true }
        r.checkingNetwork = safety.isChecking || !system.hasRates
        if r.securityOn, !r.checking, ports.scannedOnce {
            r.security = .make(security.current, sharing: SharingState(ports), incidents: incidents, allowed: allowed,
                               wifi: .make(safety.report, now: wifi.current, trusted: wifi.current.ssid.map(s.networkTrust.isTrusted) ?? false), updates: updates)
        }
        return r
    }
}

struct HomeMenu: View {
    static let width: CGFloat = 360

    let s: PulseServices, actions: HomeActions
    @ObservedObject var model: HomeModel
    @ObservedObject private var engine: DetectorEngine
    @ObservedObject private var wifi: WiFiCollector
    @ObservedObject private var system: SystemCollector
    @ObservedObject private var security: SecurityCollector
    @ObservedObject private var safety: NetworkSafetyModel
    @ObservedObject private var processes: ProcessCollector
    @ObservedObject private var sentinel: NetworkSentinel
    @ObservedObject private var peripherals: PeripheralBatteryCollector
    @ObservedObject private var history: HistoryStore
    @ObservedObject private var metrics: MetricHistoryStore
    @ObservedObject private var info: NetworkInfo
    @ObservedObject private var settings: Settings
    @ObservedObject private var ai: AIMonitor
    @ObservedObject private var ports: OpenPortsModel
    @ObservedObject private var memory: AlertMemory
    @ObservedObject private var updater: Updater
    @State private var router = NetworkReading.Router.unknown
    @State private var allowed: Set<String> = []
    @State private var middle: CGFloat = 400
    @Environment(\.accessibilityReduceMotion) private var still

    init(s: PulseServices, model: HomeModel, actions: HomeActions) {
        self.s = s; self.model = model; self.actions = actions
        engine = s.engine; wifi = s.wifi; system = s.system; security = s.security; safety = s.networkSafety; processes = s.processes; sentinel = s.sentinel
        peripherals = s.peripherals; history = s.history; metrics = s.metricHistory; info = s.networkInfo; settings = s.settings; ai = s.ai; ports = model.ports; memory = s.engine.memory; updater = s.updater
    }

    // MARK: Reading the Mac

    private var reading: HomeReading {
        #if DEBUG
        if let sample = HomeSamples.reading { return sample }
        #endif
        var r = HomeReading.look(s, ports: ports, updates: model.updates, allowed: allowed)
        r.network.router = router
        r.apps = NSWorkspace.shared.runningApplications.count { $0.activationPolicy == .regular }
        r.eventsToday = history.today
        r.vitals = vitals
        r.update = updater.card; r.found = updater.log.found; r.version = Updater.version
        r.more = model.more; r.addOns = model.addOns; r.addOnLine = model.addOnLine
        r.ai = .live(ai, since: model.openedAt, folded: model.foldsAI)
        if ai.hasPlans { r.plans = HomePlan.make(ai.snapshot?.engines.map(\.id) ?? [], ai.access, asking: ai.askingPlans) }
        return r
    }

    private var vitals: HomeVitals {
        let c = system.current, e = c.engines
        var v = HomeVitals()
        v.ready = system.hasRates
        v.down = Double(c.netBytesInPerSec); v.up = Double(c.netBytesOutPerSec)
        v.cpu = c.cpuPercent; v.gpu = e.gpuUtilPercent; v.cpuNote = CPURowAnswer.text(cpuPercent: c.cpuPercent, gpuPercent: e.gpuUtilPercent, processes: processes.current)
        if model.showsNeural { v.neural = .init(watts: e.aneWatts ?? 0, since: e.neuralActiveSince) }
        if model.showsMedia { v.media = .init(watts: e.mediaWatts ?? 0, since: e.mediaActiveSince) }
        v.memoryUsed = c.memoryUsedBytes; v.memoryTotal = c.memoryTotalBytes; v.pressure = c.memoryPressure
        v.battery = c.battery; v.earbuds = peripherals.primaryEarbuds; v.otherBattery = peripherals.neediest
        v.diskFree = c.diskFreeBytes; v.diskTotal = c.diskTotalBytes
        v.celsius = c.thermal.cpuTempC; v.thermalState = ThermalCollector.read(); v.heat = e.topEngine?.name
        for i in engine.activeIncidents {
            // One alert can be about the memory, the processor and the heat at once.
            for part in [i.category] + (i.context["parts"] ?? "").split(separator: ",").compactMap({ IncidentCategory(rawValue: String($0)) }) { v.alerts[part] = v.alerts[part] == true || i.severity == .issue }
        }
        v.netIn = metrics.netIn.samples; v.netOut = metrics.netOut.samples; v.cpuLine = metrics.cpu.samples; v.gpuLine = metrics.gpu.samples
        return v
    }

    // MARK: Layout

    /// As tall as its content until it would leave the screen, then it scrolls.
    private var tallest: CGFloat { max(240, (NSScreen.main?.visibleFrame.height ?? 800) - 166) }

    var body: some View {
        let r = reading, all = model.listsAll && !r.groups.isEmpty
        VStack(spacing: 0) {
            if all { listHead(r) } else { head(r) }
            ScrollView {
                VStack(spacing: all ? 14 : 10) { if all { list(r) } else { overview(r) } }
                    .padding(EdgeInsets(top: 2, leading: 12, bottom: all ? 14 : 12, trailing: 12))
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if abs($0 - middle) > 0.5 { middle = $0 } }
            }
            .frame(height: min(max(middle, 1), tallest)).scrollBounceBehavior(.basedOnSize)
            // Nothing to scroll: let the cards' soft shadows run on under the header.
            .scrollClipDisabled(middle <= tallest)
            foot
        }
        .frame(width: Self.width).foregroundStyle(PK.ink).background(HomeField().ignoresSafeArea())
        .onChange(of: engine.activeIncidents, initial: true) {
            allowed = engine.allowedForGood()
            if engine.activeIncidents.isEmpty { model.listsAll = false }
        }
        .task(id: model.isOpen) {
            // An address that could not be read is asked for again.
            while model.isOpen, !PageDrawing.on {
                try? await Task.sleep(for: .seconds(31))
                guard !Task.isCancelled else { return }
                if info.publicIP == nil, reading.state != .offline { info.refresh() }
            }
        }
        .task(id: model.isOpen && r.state == .offline && r.network.hasLink) {
            router = .unknown
            while model.isOpen, r.state == .offline, r.network.hasLink, !PageDrawing.on, !Task.isCancelled {
                let answer = await NetworkReading.Router.ask()
                guard !Task.isCancelled else { return }
                router = answer
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    @ViewBuilder private func overview(_ r: HomeReading) -> some View {
        if let one = r.serious() { if one.group.key == "addons.bad" { aroundCard(HomeListItem.make(one.group, scene: r.scene)) } else { serious(one) } }
        if r.state == .checking { HomePlaceholder() } else { alerts(r) }
        tiles(r)
        HomeGaugeCard(gauges: r.gauges, extras: r.extras(), open: open, openPage: actions.open)
        HomeNetCard(net: r.net) { actions.open(.network) }
        if let ai = r.ai { HomeAICard(strip: ai, plan: r.planLine, seen: isSeen) { actions.open(.ai) } }
        if let l = r.addOnLine { HomeAddOnRow(line: l) { actions.openAddOn(l.open) } }
        HomePlaces(places: r.places, open: actions.open)
        PinMenuRow(pins: s.pins, close: actions.close)
    }

    /// Nothing moves in a closed menu, or for someone who asked for less motion.
    /// The AI map moves on film too, where nobody opened the menu.
    private var isSeen: Bool {
        #if DEBUG
        if Film.on { return true }
        #endif
        return model.isOpen
    }
    private var rests: Bool { still || !model.isOpen }

    private func tiles(_ r: HomeReading) -> some View {
        let net = r.internetTile(), chip = r.processorTile, v = r.vitals
        return HStack(spacing: 10) {
            Button { actions.open(.network) } label: { HomeTileCard(tile: net, first: v.netIn, second: v.netOut, isSpeed: true, paused: rests) }.accessibilityLabel(net.spoken).help(r.network.answer().text)
            Button { actions.performance(.cpu) } label: { HomeTileCard(tile: chip, first: v.cpuLine, second: v.gpu == nil ? [] : v.gpuLine, isSpeed: false, paused: rests) }.accessibilityLabel(chip.spoken)
        }
        .buttonStyle(HomeCardButton())
    }

    private func open(_ g: HomeGauge.Kind) {
        switch g { case .memory: actions.performance(.memory); case .battery: actions.open(.battery); case .disk: actions.open(.disk); case .thermal: actions.open(.thermal) }
    }

    // MARK: Head

    private func head(_ r: HomeReading) -> some View {
        let h = r.head()
        return HStack(spacing: 12) {
            HomeDisc(tone: h.tone)
            VStack(alignment: .leading, spacing: 1) {
                Text("Mojo Pulse").font(.system(size: 12, weight: .bold)).tracking(0.1).foregroundStyle(PK.blue)
                HStack(spacing: 0) {
                    Text(h.title).font(.system(size: 17, weight: .bold)).tracking(-0.2).lineLimit(2).accessibilityAddTraits(.isHeader).layoutPriority(1)
                    // The wave takes the room beside the title and runs to the edge. A long title gets it all.
                    GeometryReader { g in
                        if g.size.width > 80 {
                            HaloWave().frame(width: g.size.width + 2, height: 26).position(x: g.size.width / 2 + 15, y: g.size.height / 2)
                                .mask(LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: UnitPoint(x: 0.45, y: 0)).padding(.leading, 14).padding(.trailing, -16))
                        }
                    }
                }
                Text(h.text).font(.system(size: 12.5)).foregroundStyle(PK.ink2).lineLimit(2)
            }
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(EdgeInsets(top: 14, leading: 16, bottom: 12, trailing: 16))
    }

    private func listHead(_ r: HomeReading) -> some View {
        HStack(spacing: 8) {
            Button { show(all: false) } label: {
                Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold)).frame(width: 28, height: 28)
                    .background(PK.btn, in: RoundedRectangle(cornerRadius: 8, style: .continuous)).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel("Back").help("Back")
            Text(r.listTitle).font(.system(size: 16, weight: .bold)).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
        }
        .padding(EdgeInsets(top: 12, leading: 12, bottom: 10, trailing: 12))
    }

    private func show(all: Bool) { if still { model.listsAll = all } else { withAnimation(.easeInOut(duration: 0.2)) { model.listsAll = all } } }

    // MARK: Alerts

    private func serious(_ one: HomeSerious) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            (Text(one.before) + Text(one.name).bold() + Text(one.after)).font(.system(size: 13)).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button(one.button) { actions.openAlert(one.group.lead) }.buttonStyle(HomeRedButton())
                if one.showsApps { Button("Show busiest apps") { actions.topProcesses() }.buttonStyle(.pk) }
                if let path = one.path { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }.buttonStyle(.pk) }
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading).haloSurface(16, fill: PK.redBg, hue: PK.red)
    }

    @ViewBuilder private func alerts(_ r: HomeReading) -> some View {
        let (found, all) = r.rows(), update = r.homeUpdate(), near = found.compactMap(\.group).filter(Self.hasPicture), rows = found.filter { a in !near.contains { $0.id == a.group?.id } }
        ForEach(near) { g in aroundCard(HomeListItem.make(g, scene: r.scene)) }
        if !rows.isEmpty || update != nil || r.showsMore || r.showsAddOns || all != nil || r.quiet > 0 && !near.isEmpty {
            PKCard {
                if r.showsMore, let n = r.more {
                    OnceBox(icon: "pulse", title: WelcomeText.more, text: WelcomeText.more(n), yes: "Have a look", goes: true, act: actions.more).overlay(alignment: .bottom) { if !rows.isEmpty || r.quiet > 0 { Rectangle().fill(PK.line).frame(height: 1) } }
                }
                if r.showsAddOns, let c = r.addOns {
                    OnceBox(icon: "cube", title: AddOnTourText.Card.title, text: c.text, yes: "Show me", act: actions.addOns).overlay(alignment: .bottom) { if !rows.isEmpty || r.quiet > 0 { Rectangle().fill(PK.line).frame(height: 1) } }
                }
                if case .card(let t) = update {
                    UpdateBox(text: t, open: { actions.update(.see) }, act: actions.update)
                        .overlay(alignment: .bottom) { if !rows.isEmpty || r.quiet > 0 { Rectangle().fill(PK.line).frame(height: 1) } }
                }
                ForEach(rows) { a in
                    VStack(alignment: .leading, spacing: 0) {
                        Button { if let g = a.group { actions.openAlert(g.lead) } else { actions.open(.network) } } label: {
                            HStack(spacing: 11) {
                                PKTile(a.icon, a.tone, size: 28)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(a.title).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                                    Text(a.text).font(.system(size: 12)).foregroundStyle(PK.ink2).lineLimit(a.group?.key == "security.insecureWifi" ? 2 : 1)
                                }
                                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                                HomeChevron(size: 9.5)
                            }
                            .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, a.button == nil ? 10 : 8)
                        }
                        .buttonStyle(PKRowButtonStyle()).help(a.text)
                        if let b = a.button, let g = a.group {
                            Button(b.label) { perform(b.act, g) }.buttonStyle(PKButtonStyle(kind: b.look == .main ? .main : .plain)).accessibilityLabel("\(b.label), \(a.title)")
                                .padding(EdgeInsets(top: 0, leading: 51, bottom: 11, trailing: 12))
                        }
                    }
                    .contextMenu { if let g = a.group { AlertMenu(engine: engine, incidents: g.incidents) } }
                    .overlay(alignment: .bottom) { if a.id != rows.last?.id || all != nil || r.quiet > 0 { Rectangle().fill(PK.line).frame(height: 1) } }
                }
                if let all {
                    Button { show(all: true) } label: { Text("See all \(all)").font(.system(size: 12.5, weight: .medium)).foregroundStyle(PK.blue).frame(maxWidth: .infinity).frame(height: 32) }
                        .buttonStyle(PKRowButtonStyle()).overlay(alignment: .bottom) { if r.quiet > 0 { Rectangle().fill(PK.line).frame(height: 1) } }
                }
                if r.quiet > 0 {
                    Button { actions.openQuiet() } label: {
                        HStack(spacing: 7) { PKIcon("checkmark", size: 10.5).foregroundStyle(PK.teal); Text("\(r.quiet) more kept quiet this week").font(.system(size: 12.5)).foregroundStyle(PK.ink2) }.frame(maxWidth: .infinity).frame(height: 32)
                    }
                    .buttonStyle(PKRowButtonStyle())
                }
                if case .line(let icon, let text, let button) = update { updateLine(icon, text, button, first: rows.isEmpty) }
            }
        }
    }

    /// Said one time: what is still off, for people who already have Pulse, or that it checks add-ons now.
    private struct OnceBox: View {
        let icon: String, title: String, text: String, yes: String
        var goes = false
        let act: (Bool) -> Void
        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                Button { act(true) } label: {
                    HStack(spacing: 11) {
                        PKTile(icon, .ok, size: 28)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(PK.ink)
                            Text(text).font(.system(size: 12)).foregroundStyle(PK.ink2)
                        }
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                        if goes { HomeChevron(size: 9.5) }
                    }
                    .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 8)
                }
                .buttonStyle(PKRowButtonStyle())
                HStack(spacing: 8) {
                    Button(yes) { act(true) }.buttonStyle(.pkMain)
                    Button("Not now") { act(false) }.buttonStyle(.pk)
                }
                .padding(EdgeInsets(top: 0, leading: 51, bottom: 11, trailing: 12))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Something else needs a look first, so Pulse's own news stays small.
    private func updateLine(_ icon: String, _ text: String, _ button: UpdateCardText.Button?, first: Bool) -> some View {
        HStack(spacing: 7) {
            Button { actions.update(.see) } label: {
                HStack(spacing: 7) { PKIcon(icon, size: 13).foregroundStyle(PK.blue); Text(text).font(.system(size: 12.5)).foregroundStyle(PK.ink2).lineLimit(1) }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let button { Button(button.label) { actions.update(button.act) }.buttonStyle(.pkLink).accessibilityLabel("\(button.label), \(text)") }
        }
        .padding(EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 10)).frame(height: 38)
        .overlay(alignment: .top) { if !first { Rectangle().fill(PK.line).frame(height: 1) } }
    }

    /// The first step of an alert, without leaving the menu when that is possible.
    private func perform(_ act: AlertAct, _ g: AlertGroup) {
        switch act {
        case .memory, .processes: actions.topProcesses()
        case .battery: actions.open(.battery)
        case .disk: actions.open(.disk)
        case .ai: actions.open(.ai)
        case .speedTest: actions.openTest()
        case .around(let goal): actions.openAround(goal)
        case .app(let id): actions.openApp(id)
        case .addOn(let id): actions.openAddOn(id)
        case .allow, .dismiss, .remind, .tomorrow, .normal, .quitApp, .reports, .open: AlertDo.run(act, g, engine)
        default: actions.openAlert(g.lead)
        }
    }

    // MARK: Every alert

    @ViewBuilder private func list(_ r: HomeReading) -> some View {
        if case .card(let t) = r.homeUpdate(), r.waiting > r.groups.count { PKCard { UpdateBox(text: t, open: { actions.update(.see) }, act: actions.update) } }
        ForEach(r.groups.map { HomeListItem.make($0, scene: r.scene) }) { i in
            if Self.hasPicture(i.group) { aroundCard(i) } else { PKCard {
                HStack(spacing: 11) {
                    PKTile(i.group.icon, i.group.tone, size: 28)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(i.title).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                        Text(i.text).font(.system(size: 12)).foregroundStyle(PK.ink2).lineLimit(2)
                    }
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .contentShape(Rectangle()).contextMenu { AlertMenu(engine: engine, incidents: i.group.incidents) }
                if !i.lines.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(i.lines.indices, id: \.self) { n in
                            VStack(alignment: .leading, spacing: 0) {
                                Text(i.lines[n].name).font(.system(size: 12.5, weight: .medium))
                                Text(i.lines[n].text).font(.system(size: 11.5)).foregroundStyle(PK.ink2)
                            }
                            .lineLimit(1).padding(EdgeInsets(top: 7, leading: 51, bottom: 7, trailing: 12)).frame(maxWidth: .infinity, alignment: .leading)
                            .overlay(alignment: .bottom) { if n < i.lines.count - 1 { Rectangle().fill(PK.line).frame(height: 1) } }
                            .accessibilityElement(children: .combine)
                        }
                        if i.more > 0 {
                            Button { actions.openAlert(i.group.lead) } label: {
                                VStack(alignment: .leading, spacing: 0) {
                                    Text("\(i.more) more").font(.system(size: 12.5, weight: .medium)).foregroundStyle(PK.ink)
                                    Text(i.moreNames).font(.system(size: 11.5)).foregroundStyle(PK.ink2)
                                }
                                .lineLimit(1).padding(EdgeInsets(top: 7, leading: 51, bottom: 7, trailing: 12)).frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(PKRowButtonStyle()).overlay(alignment: .top) { Rectangle().fill(PK.line).frame(height: 1) }
                        }
                    }
                    .overlay(alignment: .top) { Rectangle().fill(PK.line).frame(height: 1) }
                }
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    ForEach(i.choices, id: \.label) { c in Button(c.label) { perform(c.act, i.group) }.buttonStyle(.pk).accessibilityLabel("\(c.label), \(i.title)") }
                }
                .padding(.horizontal, 12).padding(.vertical, 9).overlay(alignment: .top) { Rectangle().fill(PK.line).frame(height: 1) }
            } }
        }
    }

    private static func hasPicture(_ g: AlertGroup) -> Bool { AroundText.picture(g) != nil || AppText.card(g) != nil || AddOnText.card(g) != nil }
    /// Something near this Mac, with its picture, or an app or an add-on with its icon. Red for one that is known to be bad.
    private func aroundCard(_ i: HomeListItem) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous), bad = i.group.key == "addons.bad", tint = bad ? PK.pair(0xffdfe2, 0x43222b) : PK.pair(0xffe6d3, 0x3c2a22)
        return HStack(alignment: .top, spacing: 12) {
            if let a = AddOnText.card(i.group) { if let g = a.glyph { AddOnFace(g, size: 56) } else { AppFace(path: a.path, name: a.name, size: 56) } } else if let app = AppText.card(i.group) { AppFace(path: app.path, name: app.name, size: 56) } else { DeviceWell(picture: AroundText.picture(i.group) ?? "unknown_w", size: 56, warm: true) }
            VStack(alignment: .leading, spacing: 0) {
                Text(i.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(PK.ink).lineLimit(2)
                Text(i.text).font(.system(size: 12)).foregroundStyle(PK.ink2).lineLimit(3)
                HStack(spacing: 8) {
                    ForEach(Array(i.choices.enumerated()), id: \.offset) { n, c in Button(c.label) { perform(c.act, i.group) }.buttonStyle(PKButtonStyle(kind: n == 0 ? .main : .plain)).accessibilityLabel("\(c.label), \(i.title)") }
                }
                .padding(.top, 10)
            }
            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12).background { ZStack { shape.fill(PK.card); shape.fill(LinearGradient(colors: [tint, tint.opacity(0)], startPoint: .topLeading, endPoint: UnitPoint(x: 0.75, y: 1))) } }
        .overlay(shape.strokeBorder((bad ? PKTone.serious : .watch).fill.opacity(0.4))).contentShape(shape)
        .contextMenu { AlertMenu(engine: engine, incidents: i.group.incidents) }.accessibilityElement(children: .contain)
    }

    private func perform(_ act: HomeListItem.Act, _ g: AlertGroup) {
        switch act {
        case .allow: g.incidents.forEach { engine.recordFeedback(.mutedForever, for: $0) }
        case .dismiss: g.incidents.forEach { engine.recordFeedback(.dismissed, for: $0) }
        case .page(let p): actions.open(p)
        case .around(let goal): actions.openAround(goal)
        case .app(let id): actions.openApp(id)
        case .addOn(let id): actions.openAddOn(id)
        case .alert: actions.openAlert(g.lead)
        case .open(let url): NSWorkspace.shared.open(url)
        }
    }

    // MARK: Foot

    private var foot: some View {
        HStack(spacing: 4) {
            Button { actions.open(.settings) } label: { HStack(spacing: 6) { PKIcon("gearshape", size: 13).foregroundStyle(PK.ink2).frame(width: 15); Text("Settings") } }
            Button { actions.share() } label: { HStack(spacing: 6) { PKIcon("square.and.arrow.up", size: 13).foregroundStyle(PK.ink2).frame(width: 15); Text("Share") } }
            Spacer(minLength: 0)
            Button("Quit") { actions.quit() }.keyboardShortcut("q", modifiers: .command)
        }
        .buttonStyle(HomeFootButton()).padding(.horizontal, 10).padding(.vertical, 8)
        .overlay(alignment: .top) { Rectangle().fill(PK.line).frame(height: 1) }
    }
}

// MARK: - Small parts

struct HomeChevron: View {
    var size: CGFloat
    var body: some View { Image(systemName: "chevron.right").font(.system(size: size, weight: .semibold)).foregroundStyle(PK.ink3).accessibilityHidden(true) }
}

/// Two rows the size of real alerts, while the first check runs.
private struct HomePlaceholder: View {
    var body: some View {
        PKCard {
            ForEach([0, 1], id: \.self) { n in
                HStack(spacing: 11) {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(PK.track).frame(width: 28, height: 28)
                    VStack(alignment: .leading, spacing: 7) { ForEach(n == 0 ? [170, 110] : [140, 150], id: \.self) { Capsule().fill(PK.track).frame(width: $0, height: 10) } }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12).padding(.vertical, 11)
                .overlay(alignment: .bottom) { if n == 0 { Rectangle().fill(PK.line).frame(height: 1) } }
            }
        }
        .accessibilityElement().accessibilityLabel("Checking your Mac")
    }
}

private struct HomeLink: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 12, weight: .medium)).foregroundStyle(PK.blue).lineLimit(1).fixedSize().opacity(c.isPressed ? 0.6 : 1).contentShape(Rectangle().inset(by: -5))
    }
}

private struct HomeFootButton: ButtonStyle {
    @State private var over = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 12.5, weight: .medium)).foregroundStyle(PK.ink).lineLimit(1).padding(.horizontal, 12).frame(height: 28)
            .background(PK.ink.opacity(c.isPressed ? 0.12 : over ? 0.06 : 0), in: Capsule(style: .circular)).contentShape(Rectangle()).onHover { over = $0 }
    }
}

private struct HomeRedButton: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white).lineLimit(1).fixedSize().padding(.horizontal, 12).frame(height: 28)
            .background(PK.hex(0xc23a50), in: Capsule(style: .circular)).opacity(c.isPressed ? 0.7 : 1).contentShape(Rectangle())
    }
}
