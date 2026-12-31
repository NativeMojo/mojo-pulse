import AIModel
import AppKit
import SwiftUI

enum PulsePage: String, CaseIterable, Identifiable {
    case alerts, ai, history, processes, performance, battery, disk, thermal, network, activity, devices, bluetooth, lookup, security, ports, appCheck, settings
    var id: String { rawValue }
    var title: String {
        switch self {
        case .alerts: "Alerts"; case .ai: "AI activity"; case .history: "History"; case .processes: "Processes"; case .performance: "Performance"
        case .battery: "Battery"; case .disk: "Disk"; case .thermal: "Thermal"; case .network, .security: "Overview"; case .activity: "Activity"
        case .devices: "On your network"; case .bluetooth: "Near you"; case .lookup: "Lookup"; case .ports: "Open ports"
        case .appCheck: "App Check"; case .settings: "Settings"
        }
    }
    /// Its name outside the side menu, where no heading says which overview it is.
    var name: String { switch self { case .network: "Network"; case .security: "Security"; case .activity: "Network activity"; default: title } }
    var icon: String {
        switch self {
        case .alerts: "bell"; case .ai: "flow"; case .history: "clock"; case .processes: "list.bullet"; case .performance: "chart.xyaxis.line"
        case .battery: "battery.75percent"; case .disk: "internaldrive"; case .thermal: "thermometer.medium"; case .network: "wifi"; case .activity: "map"
        case .devices: "laptopcomputer.and.iphone"; case .bluetooth: "bluetooth"; case .lookup: "magnifyingglass"
        case .security: "shield"; case .ports: "powerplug"; case .appCheck: "checkmark.square"; case .settings: "gearshape"
        }
    }
    static let groups: [(String, [PulsePage])] = [
        ("", [.alerts, .ai, .history]), ("This Mac", [.processes, .performance, .battery, .disk, .thermal]),
        ("Network", [.network, .activity, .lookup]), ("Devices", [.devices, .bluetooth]), ("Security", [.security, .ports, .appCheck]),
    ]
}

/// Somewhere the window has been, with what was open there.
struct PulsePlace {
    var page: PulsePage
    var inspect: ProcInfo?, pastEvent: IncidentRecord?, aiEngine: String?, aiTab = AITab.live, aiFocus = AIFocus(), net = NetWhere(), overview = OverviewWhere(), top = TopWhere(), around = AroundWhere(), apps = AppWhere()
    /// Settings: what this Mac shares.
    var sharing = false
    var kept: [String: AnyHashable] = [:], scroll: CGFloat = 0
    var title: String { sharing ? "What this Mac shares" : inspect?.name ?? net.place ?? net.appName ?? aiEngine.map { Engine.named($0)?.name ?? $0 } ?? page.name }
}

/// Where the window is, and what it was asked to show there.
@MainActor final class PulseRouter: ObservableObject {
    @Published var page: PulsePage = .alerts { didSet { if page != oldValue { onLeave?(oldValue); onEnter?(page) } } }
    /// Alerts: signature of the alert to select.
    @Published var alert: String?
    /// History: a past event opened from a notification or a row.
    @Published var pastEvent: IncidentRecord?
    /// Processes: the program being looked at closely, a filter to start with, or a tab.
    @Published var inspect: ProcInfo?
    @Published var processFilter: String?
    @Published var processTab: ProcTab?
    /// Processes: the biggest users of memory first.
    @Published var byMemory = false
    /// Processes: which view, and what is open in it.
    @Published var top = TopWhere()
    /// Performance: the metric to scroll to.
    @Published var metric: MetricKind?
    /// AI activity: one AI opened in detail.
    @Published var aiEngine: String?
    @Published var aiTab = AITab.live
    /// What to show on that AI's own page.
    @Published var aiFocus = AIFocus()
    /// Network activity: which view, and what is open in it.
    @Published var net = NetWhere()
    /// Network overview: which view.
    @Published var overview = OverviewWhere()
    /// On your network and Near you: which view, and which device is open.
    @Published var around = AroundWhere()
    /// App Check: which view, and which app is open.
    @Published var apps = AppWhere()
    /// App Check: the file to check. Lookup: start with this Mac's own address,
    /// or with this one.
    @Published var checkURL: URL? { didSet { if checkURL != nil { apps = AppWhere(tab: .file) } } }
    @Published var lookUpMine = false
    @Published var lookUp: String?
    /// Settings: what this Mac shares, instead of the settings themselves.
    @Published var sharing = false
    /// Asked over whatever page is open.
    @Published var question: ShareQuestion?
    var onLeave: ((PulsePage) -> Void)?, onEnter: ((PulsePage) -> Void)?

    /// The places before this one, oldest first.
    @Published private(set) var trail: [PulsePlace] = []
    /// What this page wants to find again: its choices, and how far down it is.
    var kept: [String: AnyHashable] = [:], scroll: CGFloat = 0
    /// How far down the page Back just opened used to be.
    var returnTo: CGFloat?

    /// Starts fresh on a page: from the side menu or the menu bar.
    func go(_ p: PulsePage) { trail = []; show(PulsePlace(page: p, around: .last())) }

    /// Follows something the user clicked in a page. Back leads here again.
    func open(_ p: PulsePage, from: PulsePlace? = nil, _ setup: (PulseRouter) -> Void = { _ in }) {
        trail.append(from ?? here); if trail.count > 30 { trail.removeFirst() }
        show(PulsePlace(page: p, around: .last())); setup(self)
    }

    var here: PulsePlace { PulsePlace(page: page, inspect: inspect, pastEvent: pastEvent, aiEngine: aiEngine, aiTab: aiTab, aiFocus: aiFocus, net: net, overview: overview, top: top, around: around, apps: apps, sharing: sharing, kept: kept, scroll: scroll) }
    /// Where Back goes. Something opened straight from the menu bar sits inside a page, so that page comes next.
    var cameFrom: PulsePlace? { trail.last ?? (inspect != nil || pastEvent != nil || aiEngine != nil || net.isInside || around.isInside || apps.isInside || sharing ? PulsePlace(page: page) : nil) }
    func back() { guard let to = cameFrom else { return }; _ = trail.popLast(); show(to) }

    private func show(_ p: PulsePlace) {
        inspect = p.inspect; pastEvent = p.pastEvent; aiEngine = p.aiEngine; aiTab = p.aiTab; aiFocus = p.aiFocus; net = p.net; overview = p.overview; top = p.top; around = p.around; apps = p.apps
        sharing = p.sharing; question = nil; kept = p.kept; scroll = 0; returnTo = p.scroll > 0 ? p.scroll : nil
        page = p.page
    }
}

/// Everything the pages read from. One object, so a page asks for what it needs.
@MainActor final class PulseServices {
    let engine: DetectorEngine, networkInfo: NetworkInfo, history: HistoryStore, metricHistory: MetricHistoryStore, loginItem: LoginItem
    let wifi: WiFiCollector, system: SystemCollector, security: SecurityCollector, processes: ProcessCollector, arp: ARPCollector
    let settings: Settings, updater: Updater, database: Database?, notifications: NotificationManager, networkTrust: NetworkTrustStore
    let networkSafety: NetworkSafetyModel, location: LocationAuthorizer, peripherals: PeripheralBatteryCollector, speedTest: SpeedTestEngine
    let sentinel: NetworkSentinel, bluetooth: BluetoothScanManager, disk: DiskUsageModel, ai: AIMonitor, net: NetMonitor, sharing: OtherMacs, top: TopModel, topHistory: TopHistory, pins: PinCenter, around: AroundWatch, apps: AppWatch, addOns: AddOnWatch
    /// Screens that keep their own window: About, and the ones
    /// not drawn in the new design yet.
    var openAbout: () -> Void = {}, openIgnoredItems: () -> Void = {}, openNetworkSafety: () -> Void = {}, openMalwareInfo: () -> Void = {}

    init(engine: DetectorEngine, networkInfo: NetworkInfo, history: HistoryStore, metricHistory: MetricHistoryStore, loginItem: LoginItem, wifi: WiFiCollector, system: SystemCollector, security: SecurityCollector, processes: ProcessCollector, arp: ARPCollector, settings: Settings, updater: Updater, database: Database?, notifications: NotificationManager, networkTrust: NetworkTrustStore, networkSafety: NetworkSafetyModel, location: LocationAuthorizer, peripherals: PeripheralBatteryCollector, speedTest: SpeedTestEngine, sentinel: NetworkSentinel, bluetooth: BluetoothScanManager, disk: DiskUsageModel, ai: AIMonitor, net: NetMonitor, sharing: OtherMacs, topHistory: TopHistory, around: AroundWatch, apps: AppWatch, addOns: AddOnWatch, saves: Bool = true) {
        self.engine = engine; self.networkInfo = networkInfo; self.history = history; self.metricHistory = metricHistory; self.loginItem = loginItem
        self.wifi = wifi; self.system = system; self.security = security; self.processes = processes; self.arp = arp; self.settings = settings; self.updater = updater
        self.database = database; self.notifications = notifications; self.networkTrust = networkTrust; self.networkSafety = networkSafety; self.location = location
        self.peripherals = peripherals; self.speedTest = speedTest; self.sentinel = sentinel; self.bluetooth = bluetooth; self.disk = disk; self.ai = ai; self.net = net; self.sharing = sharing
        self.topHistory = topHistory; self.around = around; self.apps = apps; self.addOns = addOns
        top = TopModel(processes: processes, system: system, engine: engine, net: net, defaults: saves ? .standard : nil)
        pins = PinCenter(processes: processes, net: net, speed: speedTest, network: NetPinModel(net: net, wifi: wifi, info: networkInfo, sentinel: sentinel, engine: engine, top: top), top: top, defaults: saves ? .standard : nil)
    }
}

struct PulseWindowView: View {
    let services: PulseServices
    @ObservedObject var router: PulseRouter
    @ObservedObject var engine: DetectorEngine
    @State private var seen = true

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 208).padding([.leading, .vertical], 10)
            page.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityHidden(router.question != nil)
        .background(HaloField())
        .overlay { if let q = router.question { ShareAsk(question: q, sharing: services.sharing) } }
        .ignoresSafeArea().environmentObject(router).environment(\.isSeen, seen).background(WindowSeen { if seen != $0 { seen = $0 } })
    }

    @ViewBuilder private var page: some View {
        switch router.page {
        case .alerts: AlertsPage(s: services)
        case .ai: AIActivityPage(s: services)
        case .history: HistoryPage(s: services)
        case .processes: ProcessesPage(s: services)
        case .performance: PerformancePage(s: services)
        case .battery: BatteryPage(s: services)
        case .disk: DiskPage(s: services)
        case .thermal: ThermalPage(s: services)
        case .network: OverviewPage(s: services)
        case .activity: NetPage(s: services)
        case .devices: DevicesPage(s: services)
        case .bluetooth: BluetoothPage(s: services)
        case .lookup: LookupPage(s: services)
        case .security: SecurityPage(s: services)
        case .ports: PortsPage(s: services)
        case .appCheck: AppCheckPage(s: services)
        case .settings: if router.sharing { SharePage(s: services) } else { SettingsPage(s: services) }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 1) {
            Color.clear.frame(height: 24)   // the window's close, minimize and zoom buttons
            // Whose window this is, on every page. It stays put when the list scrolls.
            HStack(spacing: 9) { PulseLogo(); Text("Mojo Pulse").font(.system(size: 15.5, weight: .bold)).tracking(-0.15).foregroundStyle(PK.ink) }
                .padding(EdgeInsets(top: 5, leading: 9, bottom: 13, trailing: 8)).accessibilityElement(children: .combine)
            // A short window scrolls the list, so Settings and the window's buttons stay in view.
            ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(PulsePage.groups, id: \.0) { name, pages in
                        if !name.isEmpty { Text(name.uppercased()).font(.system(size: 10.5, weight: .medium, design: .monospaced)).kerning(0.7).foregroundStyle(PK.ink3).accessibilityLabel(name).padding(.horizontal, 10).padding(.top, 9).padding(.bottom, 3).accessibilityAddTraits(.isHeader) }
                        ForEach(pages) { item($0).id($0) }
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize).scrollIndicatorsFlash(onAppear: true).frame(maxHeight: .infinity, alignment: .top)
            // The page you are on is always in view. The first few bring Alerts with them.
            .onChange(of: router.page, initial: true) { _, p in reader.scrollTo(PulsePage.groups[0].1.contains(p) ? .alerts : p) }
            }
            item(.settings).padding(.top, 8)
        }
        .padding(.horizontal, 10).padding(.top, 12).padding(.bottom, 10).frame(maxHeight: .infinity).haloSurface(20, fill: PK.side)
        .accessibilityElement(children: .contain).accessibilityLabel("Pulse sections")
    }

    private func item(_ p: PulsePage) -> some View {
        let on = router.page == p, alerts = p == .alerts ? AlertGroup.pressing(AlertGroup.make(engine.activeIncidents)) : 0
        return Button { router.go(p) } label: {
            HStack(spacing: 8) {
                PKIcon(p.icon, size: 13.5).foregroundStyle(on ? PK.blue : PK.ink3)
                Text(p.title).font(.system(size: 13, weight: on ? .semibold : .regular)).foregroundStyle(on ? PK.blue : PK.ink).frame(maxWidth: .infinity, alignment: .leading)
                if alerts > 0 { Text("\(alerts)").font(.system(size: 11.5, weight: .semibold)).monospacedDigit().foregroundStyle(PK.amberInk).padding(.horizontal, 7).padding(.vertical, 1).background(PK.amberBg, in: Capsule()) }
            }
            .padding(.horizontal, 10).frame(height: 30).background { if on { RoundedRectangle(cornerRadius: 11, style: .continuous).fill(PK.soft).strokeBorder(PK.glow) } }.contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : []).accessibilityLabel(alerts > 0 ? "\(p.title), \(alerts) need you" : p.title)
    }
}
