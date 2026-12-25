import AIModel
import AppKit
import SwiftUI

/// The menu that opens from the menu bar: is this Mac fine, what needs a look,
/// how is it doing, and the way into the window. The words come from
/// `HomeReading`; the sizes come from the signed-off design (2026-12-23), and the
/// colors and surfaces are the window's: the Halo look.
@MainActor struct HomeActions {
    var open: (PulsePage) -> Void = { _ in }
    var openAlert: (Incident) -> Void = { _ in }
    var openQuiet: () -> Void = {}
    var openTest: () -> Void = {}
    var performance: (MetricKind) -> Void = { _ in }
    var topProcesses: () -> Void = {}
    var share: () -> Void = {}
    var close: () -> Void = {}
    var quit: () -> Void = {}
    var update: (UpdateAct) -> Void = { _ in }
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
    @Published private(set) var showsAI = false
    @Published private(set) var showsPlans = false
    @Published private(set) var updates = SecurityUpdates.checking
    let ports = OpenPortsModel()

    func opened(_ s: PulseServices) {
        let e = s.system.current.engines
        settle(neural: e.neuralActive, media: e.mediaActive, ai: s.ai.snapshot?.engines.contains(where: \.running) ?? false, plans: s.ai.hasPlans)
        s.ai.menuOpened()
        s.networkInfo.refresh(); s.history.refresh(); s.updater.refresh()
        if s.settings.securityMonitoringEnabled, ports.readAt.map({ Date().timeIntervalSince($0) > 60 }) ?? true { ports.refresh() }
        Task { let found = await SecurityUpdates.read(); if updates != found { updates = found } }
        isOpen = true
    }
    func closed() { isOpen = false; listsAll = false }
    /// Internal so page previews can choose.
    func settle(neural: Bool, media: Bool, ai: Bool, plans: Bool = false) { showsNeural = neural; showsMedia = media; showsAI = ai; showsPlans = plans }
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
    /// Every line starts closed and stays the way it was left.
    @AppStorage("vitals.expand.network") private var networkOpen = false
    @AppStorage("vitals.expand.cpu") private var cpuOpen = false
    @AppStorage("vitals.expand.plans") private var plansOpen = false
    @AppStorage("vitals.expand.memory") private var memoryOpen = false
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.colorScheme) private var look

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
        var r = HomeReading()
        r.groups = AlertGroup.make(engine.activeIncidents)
        if !r.groups.isEmpty { r.scene = .now(s); r.quiet = memory.failed ? 0 : memory.kept(now: Date()).reduce(0) { $0 + $1.events.count } }
        r.securityOn = settings.securityMonitoringEnabled
        r.checking = r.securityOn && !security.current.scanned
        r.checkedAt = security.lastScanAt
        r.network = .live(wifi: wifi, info: info, sentinel: sentinel, system: system, safety: safety)
        // Before the first reading, no network means "not looked yet".
        if !system.hasRates { r.network.hasLink = true }
        r.network.router = router; r.checkingNetwork = safety.isChecking || !system.hasRates
        if r.securityOn, !r.checking, ports.scannedOnce { 
            r.security = .make(security.current, sharing: SharingState(ports), incidents: engine.activeIncidents, allowed: allowed,
                               wifi: .make(safety.report, now: wifi.current, trusted: wifi.current.ssid.map(s.networkTrust.isTrusted) ?? false), updates: model.updates)
        }
        r.apps = NSWorkspace.shared.runningApplications.count { $0.activationPolicy == .regular }
        r.processes = processes.current.count
        r.eventsToday = history.today
        r.vitals = vitals
        r.update = updater.card; r.found = updater.log.found; r.version = Updater.version
        if model.showsAI {
            let blind = if case .failed = ai.feed { true } else { false }
            r.ai = .make(ai.snapshot, oddities: ai.oddities, learning: ai.isLearning, blind: blind, always: true)
        }
        if model.showsPlans { r.plans = HomePlan.make(ai.snapshot?.engines.map(\.id) ?? [], ai.access, asking: ai.askingPlans) }
        return r
    }

    private var vitals: HomeVitals {
        let c = system.current, e = c.engines
        var v = HomeVitals()
        v.ready = system.hasRates
        v.down = Double(c.netBytesInPerSec); v.up = Double(c.netBytesOutPerSec); v.hourDown = metrics.hourNetIn; v.hourUp = metrics.hourNetOut
        v.cpu = c.cpuPercent; v.gpu = e.gpuUtilPercent; v.cpuNote = CPURowAnswer.text(cpuPercent: c.cpuPercent, gpuPercent: e.gpuUtilPercent, processes: processes.current)
        if model.showsNeural { v.neural = .init(watts: e.aneWatts ?? 0, since: e.neuralActiveSince) }
        if model.showsMedia { v.media = .init(watts: e.mediaWatts ?? 0, since: e.mediaActiveSince) }
        v.memoryUsed = c.memoryUsedBytes; v.memoryTotal = c.memoryTotalBytes; v.swap = c.swapUsedBytes; v.pressure = c.memoryPressure
        v.battery = c.battery; v.earbuds = peripherals.primaryEarbuds; v.otherBattery = peripherals.neediest
        v.diskFree = c.diskFreeBytes; v.diskTotal = c.diskTotalBytes
        v.celsius = c.thermal.cpuTempC; v.thermalState = ThermalCollector.read(); v.heat = e.topEngine?.name
        for i in engine.activeIncidents {
            // One alert can be about the memory, the processor and the heat at once.
            for part in [i.category] + (i.context["parts"] ?? "").split(separator: ",").compactMap({ IncidentCategory(rawValue: String($0)) }) { v.alerts[part] = v.alerts[part] == true || i.severity == .issue }
        }
        v.netIn = metrics.netIn.samples; v.netOut = metrics.netOut.samples; v.cpuLine = metrics.cpu.samples; v.gpuLine = metrics.gpu.samples
        v.memoryLine = metrics.memoryUsed.samples; v.swapLine = metrics.swapUsed.samples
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
                VStack(spacing: 14) { if all { list(r) } else { overview(r) } }
                    .padding(EdgeInsets(top: 2, leading: 12, bottom: 14, trailing: 12))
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
        if let one = r.serious() { serious(one) }
        if r.state == .checking { HomePlaceholder() } else { alerts(r) }
        if let ai = r.ai {
            Button { actions.open(.ai) } label: { HomeAIStrip(strip: ai, paused: still || !model.isOpen) }.buttonStyle(HomeCardButton())
                .accessibilityLabel("AI activity. \(ai.title). \(ai.text)")
        }
        vitals(r)
        PinMenuRow(pins: s.pins, close: actions.close).padding(.top, -5)
        places(r)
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
        let (rows, all) = r.rows(), update = r.homeUpdate()
        if !rows.isEmpty || update != nil {
            PKCard {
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
                                    Text(a.text).font(.system(size: 12)).foregroundStyle(PK.ink2).lineLimit(1)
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
        case .allow, .dismiss, .remind, .tomorrow, .normal, .quitApp, .reports, .open: AlertDo.run(act, g, engine)
        default: actions.openAlert(g.lead)
        }
    }

    // MARK: Every alert

    @ViewBuilder private func list(_ r: HomeReading) -> some View {
        if case .card(let t) = r.homeUpdate(), r.waiting > r.groups.count { PKCard { UpdateBox(text: t, open: { actions.update(.see) }, act: actions.update) } }
        ForEach(r.groups.map { HomeListItem.make($0, scene: r.scene) }) { i in
            PKCard {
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
                            Button("\(i.more) more") { actions.openAlert(i.group.lead) }.buttonStyle(HomeLink()).padding(EdgeInsets(top: 0, leading: 51, bottom: 9, trailing: 12))
                        }
                    }
                    .overlay(alignment: .top) { Rectangle().fill(PK.line).frame(height: 1) }
                }
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    ForEach(i.choices, id: \.label) { c in Button(c.label) { perform(c.act, i.group) }.buttonStyle(.pk).accessibilityLabel("\(c.label), \(i.title)") }
                }
                .padding(.horizontal, 12).padding(.vertical, 9).overlay(alignment: .top) { Rectangle().fill(PK.line).frame(height: 1) }
            }
        }
    }

    private func perform(_ act: HomeListItem.Act, _ g: AlertGroup) {
        switch act {
        case .allow: g.incidents.forEach { engine.recordFeedback(.mutedForever, for: $0) }
        case .dismiss: g.incidents.forEach { engine.recordFeedback(.dismissed, for: $0) }
        case .page(let p): actions.open(p)
        case .alert: actions.openAlert(g.lead)
        case .open(let url): NSWorkspace.shared.open(url)
        }
    }

    // MARK: Vitals

    private func vitals(_ r: HomeReading) -> some View {
        let v = r.vitals
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 14) {
                Text("Vitals").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(PK.ink2).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button("Top Processes") { actions.topProcesses() }.buttonStyle(HomeLink())
                Button("Live charts") { actions.performance(.cpu) }.buttonStyle(HomeLink())
            }
            .padding(.horizontal, 2)
            PKCard {
                graph(r.networkVital, $networkOpen, ghost: v.netIn, ready: v.ready, jump: { actions.open(.network) }) {
                    HomeNetworkChart(down: v.netIn, up: v.netOut).frame(height: 44)
                    HomeKeys(keys: [(PK.down, HomeReading.moved(v.hourDown)), (PK.up, "\(HomeReading.moved(v.hourUp)) this hour")], link: "Network health") { actions.open(.network) }
                }
                .help(r.network.answer().text)
                graph(r.cpuVital, $cpuOpen, ghost: v.cpuLine, ready: v.ready, jump: { actions.performance(.cpu) }) {
                    HomeLineChart(main: v.cpuLine, color: PK.down, second: v.gpu == nil ? [] : v.gpuLine, secondColor: PK.teal, label: v.gpu == nil ? "CPU use, past minute" : "CPU and GPU use, past minute").frame(height: 40)
                    HomeKeys(keys: [(PK.down, "CPU")] + (v.gpu == nil ? [] : [(PK.teal, "GPU")]), link: "Live charts") { actions.performance(.cpu) }
                }
                if v.neural != nil { plain(r.engineVital(neural: true)) { actions.open(.thermal) }.help("The part of this Mac that runs AI on the Mac itself, such as dictation or photo search, is busy.") }
                if v.media != nil { plain(r.engineVital(neural: false)) { actions.open(.thermal) }.help("The part of this Mac that handles video is busy, such as with a call, an export or a recording.") }
                if let plans = r.plans {
                    graph(r.plansVital, $plansOpen, ghost: nil, ready: true, hint: "each plan", jump: { actions.open(.ai) }) {
                        HomePlanLines(plans: plans)
                        HStack(spacing: 0) {
                            Text("Share of each plan used").font(.system(size: 11.5)).foregroundStyle(PK.ink2)
                            Spacer(minLength: 8)
                            Button("AI activity") { actions.open(.ai) }.buttonStyle(HomeLink(size: 11.5))
                        }
                    }
                }
                graph(r.memoryVital, $memoryOpen, ghost: nil, ready: v.ready, jump: actions.topProcesses) {
                    HomeLineChart(main: v.memoryLine, color: PK.down, second: v.swapLine.contains { $0.value > 0 } ? v.swapLine : [], secondColor: PK.amber, full: Double(v.memoryTotal), label: "Memory used, past minute").frame(height: 40)
                    HomeKeys(keys: [(PK.down, "\(PerformanceText.memory(v.memoryUsed)) used"), (PK.amber, PerformanceText.swap(v.swap))], link: "Live charts") { actions.performance(.memory) }
                }
                plain(r.batteryVital, below: earbuds(v)) { actions.open(.battery) }.help(BatteryText.parts(peripherals.devices).map { "\($0.title) \($0.percent)%" }.joined(separator: "\n"))
                plain(r.diskVital) { actions.open(.disk) }
                plain(r.thermalVital, last: true) { actions.open(.thermal) }
            }
        }
    }

    private func line(_ v: HomeVital, open: Bool? = nil) -> some View {
        let engine = v.kind == .neural || v.kind == .media
        return HStack(spacing: 8) {
            PKIcon(v.icon, size: v.icon == "pulse" ? 15 : v.kind == .battery ? 10 : 12.5).foregroundStyle(engine ? PK.up : PK.ink2).frame(width: 15)
            Text(v.name).font(.system(size: 12.5, weight: .semibold)).lineLimit(1).fixedSize().frame(width: engine ? nil : 74, alignment: .leading)
            note(v).font(.system(size: 12)).foregroundStyle(PK.ink2).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Self.text(v.value).lineLimit(1).fixedSize()
            HomeDot(dot: v.dot)
            HomeChevron(size: 8.5).rotationEffect(.degrees(open == true ? 90 : 0)).frame(width: 11)
        }
        .padding(.horizontal, 12).frame(height: 36).contentShape(Rectangle())
    }

    /// Half a number is worse than none: beside two large speeds, "slow, 240 ms"
    /// becomes "slow" instead of being cut.
    @ViewBuilder private func note(_ v: HomeVital) -> some View {
        if v.kind == .network || v.kind == .plans {
            ViewThatFits(in: .horizontal) { Text(v.note).fixedSize(); Text(v.note.components(separatedBy: ", ")[0]).fixedSize(); Text(verbatim: v.note.isEmpty ? "" : "…") }
        } else { Text(v.note) }
    }

    private static func text(_ parts: [HomeVital.Part]) -> Text {
        var out = Text(verbatim: "")
        for (i, p) in parts.enumerated() {
            switch p {
            case .big(let s): out = out + Text(verbatim: s).font(.system(size: 14, weight: .semibold).monospacedDigit()).foregroundColor(PK.ink)
            case .unit(let s): out = out + Text(verbatim: " " + s).font(.system(size: 11, weight: .medium)).foregroundColor(PK.ink3)
            case .down, .up: out = out + Text(verbatim: (i > 0 ? "  " : "") + (p == .down ? "↓ " : "↑ ")).font(.system(size: 14, weight: .semibold)).foregroundColor(p == .down ? PK.down : PK.up)
            case .split: out = out + Text(verbatim: " · ").font(.system(size: 14)).foregroundColor(PK.ink3)
            case .second(let s): out = out + Text(verbatim: s).font(.system(size: 14, weight: .semibold).monospacedDigit()).foregroundColor(PK.teal)
            case .none: out = out + Text(verbatim: "–").font(.system(size: 14, weight: .semibold)).foregroundColor(PK.ink3)
            }
        }
        return out
    }

    /// A line that opens to a graph and stays open. Option-click goes straight
    /// to the page instead. The faint line behind a closed one is its trend.
    private func graph<G: View>(_ v: HomeVital, _ open: Binding<Bool>, ghost: [MetricSample]?, ready: Bool, hint: String = "the graph", jump: @escaping () -> Void, @ViewBuilder inside: () -> G) -> some View {
        let shown = open.wrappedValue && ready
        return VStack(spacing: 0) {
            Button {
                if NSEvent.modifierFlags.contains(.option) { jump() } else if still { open.wrappedValue.toggle() } else {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) { open.wrappedValue.toggle() }
                }
            } label: { line(v, open: shown) }
                .buttonStyle(PKRowButtonStyle()).accessibilityLabel(v.spoken).accessibilityHint(shown ? "Hides \(hint)" : "Shows \(hint)")
            if shown { VStack(spacing: 6) { inside() }.padding(EdgeInsets(top: 2, leading: 12, bottom: 10, trailing: 12)) }
        }
        .background(alignment: .top) {
            if !shown, ready, let ghost {
                HomeLineChart(main: ghost, color: PK.down, filled: false, width: 2).frame(height: 24).padding(EdgeInsets(top: 6, leading: 106, bottom: 0, trailing: 92))
                    .opacity(look == .dark ? 0.25 : 0.2).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(PK.line).frame(height: 1) }
    }

    private func plain(_ v: HomeVital, last: Bool = false, below: AnyView? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) { VStack(alignment: .leading, spacing: 0) { line(v); below } }
            .buttonStyle(PKRowButtonStyle()).accessibilityLabel(v.spoken)
            .overlay(alignment: .bottom) { if !last { Rectangle().fill(PK.line).frame(height: 1) } }
    }

    private func earbuds(_ v: HomeVitals) -> AnyView? {
        guard let d = v.earbuds, v.ready else { return nil }
        let parts = HomeReading.earbudParts(d)
        return AnyView(HStack(spacing: 12) {
            Text(d.name).lineLimit(1)
            // The name gives way first, never the levels.
            ForEach(parts.indices, id: \.self) { i in Text(parts[i].text).foregroundStyle(parts[i].tone == .neutral ? PK.ink2 : parts[i].tone.ink).fixedSize() }
        }
        .font(.system(size: 11.5)).monospacedDigit().foregroundStyle(PK.ink2).padding(EdgeInsets(top: 0, leading: 35, bottom: 9, trailing: 12)))
    }

    // MARK: Places and foot

    private func places(_ r: HomeReading) -> some View {
        let all = r.places
        return VStack(spacing: 8) {
            ForEach([0, 2], id: \.self) { i in
                HStack(spacing: 8) {
                    ForEach(all[i..<i + 2], id: \.name) { p in
                        Button { actions.open(p.page) } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 7) {
                                    PKIcon(p.icon, size: 13).foregroundStyle(p.tone.map { $0 == .serious ? PK.red : $0.ink } ?? PK.blue).frame(width: 16)
                                    Text(p.name).font(.system(size: 13, weight: .semibold))
                                }
                                Text(p.text).font(.system(size: 12)).foregroundStyle(PK.ink2).lineLimit(2).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.horizontal, 12).padding(.vertical, 10).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        }
                        .buttonStyle(HomeCardButton(radius: 14)).accessibilityLabel("\(p.name). \(p.text)")
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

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

private struct HomeDot: View {
    let dot: HomeVital.Dot
    var body: some View {
        let color: Color? = switch dot { case .fine: PK.green; case .waiting: PK.ink3; case .watch: PK.amber; case .serious: PK.red; case .engine: PK.up; case .off: nil }
        if let color { PKDot(color, size: dot == .fine ? 6 : 8).opacity(dot == .fine ? 0.75 : 1) }
    }
}

private struct HomeKeys: View {
    let keys: [(color: Color, text: String)], link: String, action: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            ForEach(keys.indices, id: \.self) { i in
                HStack(spacing: 5) { RoundedRectangle(cornerRadius: 2).fill(keys[i].color).frame(width: 8, height: 8); Text(keys[i].text).lineLimit(1).fixedSize() }
            }
            Spacer(minLength: 0)
            Button(link, action: action).buttonStyle(HomeLink(size: 11.5))
        }
        .font(.system(size: 11.5)).monospacedDigit().foregroundStyle(PK.ink2)
    }
}

private struct HomePlanLines: View {
    let plans: [HomePlan]
    var body: some View {
        VStack(spacing: 0) {
            ForEach(plans) { p in
                HStack(spacing: 10) {
                    Text(p.name).fontWeight(.medium).lineLimit(1).frame(width: 56, alignment: .leading)
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(PK.track)
                            if let u = p.used, u > 0 { Capsule().fill(u >= 100 ? PK.red : u >= 80 ? PK.amber : PK.down).frame(width: max(5, g.size.width * CGFloat(u) / 100)) }
                        }
                    }
                    .frame(height: 5)
                    Text(p.used.map { "\($0)%" } ?? "–").fontWeight(.semibold).monospacedDigit().foregroundStyle(p.used == nil ? PK.ink3 : PK.ink).lineLimit(1).fixedSize().frame(width: 32, alignment: .trailing)
                    Text(p.text).font(.system(size: 11.5)).foregroundStyle(PK.ink2).lineLimit(1).frame(width: 104, alignment: .leading)
                }
                .font(.system(size: 12)).frame(height: 23).contentShape(Rectangle()).help(p.all)
                .accessibilityElement(children: .ignore).accessibilityLabel("\(p.name), \(p.used.map { "\($0) percent used, " } ?? "")\(p.text)")
            }
        }
    }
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
    var size: CGFloat = 12
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: size, weight: .medium)).foregroundStyle(PK.blue).lineLimit(1).fixedSize().opacity(c.isPressed ? 0.6 : 1).contentShape(Rectangle().inset(by: -5))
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

/// A whole card that can be clicked.
private struct HomeCardButton: ButtonStyle {
    var radius: CGFloat = 16
    @State private var over = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.overlay(PK.ink.opacity(c.isPressed ? 0.08 : over ? 0.04 : 0).allowsHitTesting(false)).haloSurface(radius)
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous)).onHover { over = $0 }
    }
}

// MARK: - Graphs

private enum HomePlot {
    /// The past minute, left to right, ending at the newest reading.
    static func path(_ samples: [MetricSample], end: Date, in width: CGFloat, y: (Double) -> CGFloat) -> Path {
        var p = Path()
        p.addLines(samples.filter { end.timeIntervalSince($0.timestamp) <= 60 }.map { CGPoint(x: width * (1 - end.timeIntervalSince($0.timestamp) / 60), y: y($0.value)) })
        return p
    }
    static func top(_ samples: [MetricSample], end: Date) -> Double { samples.filter { end.timeIntervalSince($0.timestamp) <= 60 }.map(\.value).max() ?? 0 }
    static let stroke = StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round)
}

/// Download above the line, upload below it, on one scale.
private struct HomeNetworkChart: View {
    let down: [MetricSample], up: [MetricSample]
    var body: some View {
        Canvas { c, size in
            guard let end = [down.last, up.last].compactMap({ $0?.timestamp }).max() else { return }
            let zero: CGFloat = 28, over = zero - 2, under = size.height - zero - 1
            // At least 8 KB/s from line to edge, so silence looks like silence.
            let scale = max(HomePlot.top(down, end: end) / over, HomePlot.top(up, end: end) / under, 8192 / over)
            var base = Path(); base.move(to: CGPoint(x: 0, y: zero)); base.addLine(to: CGPoint(x: size.width, y: zero))
            c.stroke(base, with: .color(PK.line), lineWidth: 1)
            c.stroke(HomePlot.path(down, end: end, in: size.width) { zero - $0 / scale }, with: .color(PK.down), style: HomePlot.stroke)
            c.stroke(HomePlot.path(up, end: end, in: size.width) { zero + $0 / scale }, with: .color(PK.up), style: HomePlot.stroke)
        }
        .accessibilityElement().accessibilityLabel("Download above the line, upload below, past minute")
    }
}

/// One or two lines from zero up, the first one lightly filled.
private struct HomeLineChart: View {
    let main: [MetricSample], color: Color
    var second: [MetricSample] = [], secondColor = Color.clear, filled = true, width: CGFloat = 1.6
    /// The value at the top edge, for amounts with a known limit.
    var full: Double? = nil, label = ""
    var body: some View {
        Canvas { c, size in
            guard let end = [main.last, second.last].compactMap({ $0?.timestamp }).max() else { return }
            let top = full.flatMap { $0 > 0 ? $0 : nil } ?? max(HomePlot.top(main, end: end), HomePlot.top(second, end: end), 0.0001) * 1.1
            let y = { (v: Double) -> CGFloat in size.height - 1 - v / top * (size.height - 3) }, style = StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
            let line = HomePlot.path(main, end: end, in: size.width, y: y)
            if filled, !line.isEmpty {
                var area = line; area.addLine(to: CGPoint(x: line.boundingRect.maxX, y: size.height)); area.addLine(to: CGPoint(x: line.boundingRect.minX, y: size.height)); area.closeSubpath()
                c.fill(area, with: .color(color.opacity(0.14)))
            }
            c.stroke(line, with: .color(color), style: style)
            if !second.isEmpty { c.stroke(HomePlot.path(second, end: end, in: size.width, y: y), with: .color(secondColor), style: style) }
        }
        .accessibilityElement().accessibilityLabel(label)
    }
}

// MARK: - The AI strip

/// The map of the AI page in small: AI tools on this Mac, the edge of the Mac,
/// and where each one sends most.
private struct HomeAIStrip: View {
    let strip: HomeStrip, paused: Bool
    private typealias S = AIStage
    /// Drawn at 346 by 68, as in the design, then fitted to the card.
    private static let size = CGSize(width: 346, height: 68), edge: CGFloat = 206, scale = (HomeMenu.width - 24) / 346
    private static func spots(_ n: Int) -> [(CGFloat, CGFloat)] { n == 1 ? [(34, 32)] : n == 2 ? [(22, 20), (46, 45)] : [(14, 12), (34, 32), (54, 54)] }

    var body: some View {
        VStack(spacing: 0) {
            if !strip.rows.isEmpty { picture }
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(strip.title).font(.system(size: 12.5, weight: .semibold))
                    Text(strip.text).font(.system(size: 12)).foregroundStyle(PK.ink2)
                }
                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                HomeDot(dot: strip.odd ? .watch : strip.blind ? .waiting : .fine)
                HomeChevron(size: 8.5).frame(width: 11)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
        }
    }

    private var picture: some View {
        let spots = Self.spots(strip.rows.count)
        return ZStack(alignment: .topLeading) {
            TimelineView(.animation(minimumInterval: 1 / PageDrawing.rate, paused: paused)) { t in
                Canvas { c, _ in draw(&c, spots, paused ? 0 : t.date.timeIntervalSinceReferenceDate) }
            }
            ForEach(Array(strip.rows.enumerated()), id: \.element.id) { i, r in
                Text(r.name).foregroundStyle(S.ink).frame(width: 80, height: 16, alignment: .leading).offset(x: 12, y: spots[i].0 - 8)
                if let place = r.place { Text(place).foregroundStyle(r.odd ? S.amber : S.ink).frame(width: 66, height: 16, alignment: .leading).offset(x: 276, y: spots[i].1 - 8) }
            }
            .font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .scaleEffect(Self.scale, anchor: .topLeading).frame(width: Self.size.width * Self.scale, height: Self.size.height * Self.scale, alignment: .topLeading)
        .clipped()
    }

    private func draw(_ c: inout GraphicsContext, _ spots: [(CGFloat, CGFloat)], _ time: Double) {
        let h = Self.size.height
        c.fill(Path(CGRect(x: 0, y: 0, width: Self.edge, height: h)), with: .color(S.mac))
        c.fill(Path(CGRect(x: Self.edge, y: 0, width: Self.size.width - Self.edge, height: h)), with: .color(S.out))
        for (i, r) in strip.rows.enumerated() {
            for (dy, bytes, color, way) in [(CGFloat(-2.5), r.sent, r.odd ? S.amber : S.up, -1.0), (2.5, r.received, S.down, 1.0)] where bytes > 0 {
                var p = Path(); let a = CGPoint(x: 96, y: spots[i].0 + dy), b = CGPoint(x: 268, y: spots[i].1 + dy)
                p.move(to: a); p.addCurve(to: b, control1: CGPoint(x: 182, y: a.y), control2: CGPoint(x: 182, y: b.y))
                let w = min(9, 1.4 + sqrt(CGFloat(bytes) / 1e6) * 0.72) * 0.7
                c.stroke(p, with: .color(color.opacity(0.3)), lineWidth: w)
                c.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: max(2, w * 0.7), lineCap: .round, dash: [0.1, 34], dashPhase: CGFloat(way * (time * 26).truncatingRemainder(dividingBy: 34.1))))
            }
        }
        var edge = Path(); edge.move(to: CGPoint(x: Self.edge, y: 0)); edge.addLine(to: CGPoint(x: Self.edge, y: h))
        c.stroke(edge, with: .color(S.edge.opacity(0.13)), lineWidth: 7); c.stroke(edge, with: .color(S.edge), lineWidth: 1.4)
    }
}
