#if DEBUG
import AppKit
import SwiftUI

/// Draws pages to PNG files from this Mac's live data, off screen, so a page
/// can be compared with the design without opening the app. It works on a copy
/// of the database and never posts notifications or checks for updates.
///
/// A page name may carry a state after a colon, such as `processes:inspect`,
/// then a height and a width: `processes:inspect:900:860`;
/// `menu` draws the menu bar menu, in the states of `HomeSamples`;
/// `dark` anywhere in the list draws the dark versions too. `wait=8` sets how
/// long to collect data first, and `moving` keeps things in motion.
@MainActor enum PagePreview {
    static func run(folder: String, database: String, pages: [String]) -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let names = pages.filter { $0 != "dark" && $0 != "moving" && !$0.hasPrefix("wait=") && !$0.hasPrefix("from=") }
        // `from=network` draws the pages as if they were opened from that one.
        let from = pages.first { $0.hasPrefix("from=") }.flatMap { PulsePage(rawValue: String($0.dropFirst(5))) }
        let wait = pages.first { $0.hasPrefix("wait=") }.flatMap { Double($0.dropFirst(5)) } ?? 6
        Task { @MainActor in
            await draw(folder: folder, database: database, pages: names.isEmpty ? PulsePage.allCases.map(\.rawValue) : names, dark: pages.contains("dark"), wait: wait, from: from)
            exit(0)
        }
        app.run()
        exit(0)
    }

    /// Everything the window needs, reading this Mac but never raising alerts.
    static func services(folder: String, database: String) async -> PulseServices {
        let db = try? Database.open(at: URL(fileURLWithPath: database))
        if let db { await GeoIPClient.shared.configure(database: db) }
        let settings = Settings(); settings.theme = .system
        let thermal = ThermalCollector(), reach = ReachabilityMonitor(database: db), system = SystemCollector(), wifi = WiFiCollector()
        let security = SecurityCollector(settings: settings), processes = ProcessCollector(settings: settings), events = SystemEventsCollector()
        let arp = ARPCollector(settings: settings, wifi: wifi, baseline: LANBaselineStore(database: db)), watch = ConnectionWatcher(settings: settings)
        let speed = SpeedTestEngine(database: db, wifi: wifi)
        let sentinel = NetworkSentinel(settings: settings, wifi: wifi, system: system, reachability: reach, database: db)
        let info = NetworkInfo(), trust = NetworkTrustStore(), safety = NetworkSafetyModel(wifi: wifi, security: security, networkInfo: info, trust: trust)
        let engine = DetectorEngine(detectors: [], multiDetectors: [], feedback: InMemoryFeedbackStore(), persistence: nil, memory: AlertMemory(database: db, defaults: nil))
        engine.resume((try? db?.fetchOpenIncidents()) ?? [])
        let metrics = MetricHistoryStore(database: db), notes = NotificationManager(settings: settings)
        let history = HistoryStore(database: db); history.loadsFullLog = true; history.refresh()
        sentinel.metricHistory = metrics
        let ai = AIMonitor(database: db, defaults: nil)
        let s = PulseServices(engine: engine, networkInfo: info, history: history, metricHistory: metrics, loginItem: LoginItem(), wifi: wifi, system: system, security: security, processes: processes, arp: arp, settings: settings, updater: Updater(starting: false), database: db, notifications: notes, networkTrust: trust, networkSafety: safety, location: LocationAuthorizer(), peripherals: PeripheralBatteryCollector(metricHistory: metrics), speedTest: speed, sentinel: sentinel, bluetooth: BluetoothScanManager(), disk: DiskUsageModel(), ai: ai, net: NetMonitor(reader: ai.reader, store: try? NetStore(at: URL(fileURLWithPath: folder + "/network.sqlite3")), settings: settings, wifi: wifi, arp: arp, info: info, defaults: nil), sharing: SharePreviews.sharing(engine.memory, db), topHistory: TopHistory(database: db), around: AroundWatch(settings: settings, file: nil, arp: arp, wifi: wifi, system: system), apps: AppWatch(file: nil), addOns: AddOnWatch(settings: settings, file: nil, list: nil), saves: false)
        // The page's own sampling, without the detectors: a preview must not raise alerts.
        thermal.start(); system.start(); security.start(); arp.start(); s.ai.start(); s.net.start()
        _ = (events, watch)
        Task { @MainActor in
            while true {
                system.sample(now: Date()); wifi.sample(now: Date())
                if system.hasRates { metrics.record(system.current, at: Date()) }
                processes.refreshIfNeeded(systemBusy: true, forced: true)
                try? await Task.sleep(for: .seconds(1))
            }
        }
        return s
    }

    private static func draw(folder: String, database: String, pages: [String], dark: Bool, wait: Double, from: PulsePage?) async {
        let s = await services(folder: folder, database: database), engine = s.engine, router = PulseRouter()
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let window = FilmWindow(contentRect: NSRect(x: -30000, y: -30000, width: 1120, height: 780), styleMask: [.titled, .fullSizeContentView, .resizable], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: PulseWindowView(services: s, router: router, engine: engine)); host.sizingOptions = []
        window.contentView = host; window.hideAway()
        for look in dark ? [NSAppearance.Name.aqua, .darkAqua] : [.aqua] {
            window.appearance = NSAppearance(named: look)
            for name in pages {
                let parts = name.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
                if parts[0] == "pinlive" { if look == .darkAqua { await PinPreview.live(s, folder: folder) }; continue }
                if parts[0] == "pin" {
                    let file = "\(folder)/pin-\(parts.count > 1 ? parts[1] : "")\(look == .darkAqua ? "-dark" : "").png"
                    await PinPreview.draw(parts.count > 1 ? parts[1] : "", s, router, look, to: file); print(file); continue
                }
                if parts[0] == "welcome" {
                    let state = parts.count > 1 ? parts[1] : "first", file = "\(folder)/welcome-\(state)\(look == .darkAqua ? "-dark" : "").png"
                    if await WelcomePreviews.draw(state, router, s, look, to: file) { print(file) } else { print("no welcome page called \(state)") }
                    continue
                }
                if parts[0] == "menu" {
                    let state = parts.count > 1 ? parts[1] : ""
                    guard let menu = HomeSamples.show(state, router, s) else { print("the menu has no state called \(state)"); continue }
                    let host = NSHostingView(rootView: menu.view), small = FilmWindow(contentRect: NSRect(x: -30000, y: -30000, width: HomeMenu.width, height: 400), styleMask: .borderless, backing: .buffered, defer: false)
                    small.isReleasedWhenClosed = false; small.contentView = host; small.appearance = NSAppearance(named: look); small.hideAway()
                    try? await Task.sleep(for: .seconds(state == "live" ? wait : 1)); small.setContentSize(host.fittingSize); try? await Task.sleep(for: .milliseconds(300)); host.layoutSubtreeIfNeeded(); host.display()
                    if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                        host.cacheDisplay(in: host.bounds, to: rep)
                        let file = "\(folder)/menu\(state.isEmpty ? "" : "-" + state)\(look == .darkAqua ? "-dark" : "").png"
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file)); print(file, Int(host.bounds.height))
                    }
                    small.close(); HomeSamples.reading = nil; continue
                }
                guard let page = PulsePage(rawValue: parts[0]) else { print("no page called \(parts[0])"); continue }
                // By way of another page, so every state starts fresh.
                router.go(page == .settings ? .alerts : .settings); try? await Task.sleep(for: .milliseconds(100))
                PreviewFakes.clear(); if let from { router.go(from); router.open(page) } else { router.go(page) }; await PreviewStates.apply(parts.count > 1 ? parts[1] : "", page, router, s)
                window.setContentSize(NSSize(width: parts.count > 3 ? Double(parts[3]) ?? 1120 : 1120, height: parts.count > 2 ? Double(parts[2]) ?? 780 : 780))
                try? await Task.sleep(for: .seconds(wait)); host.layoutSubtreeIfNeeded(); host.display()
                // A sheet is a window of its own: draw that when one is open.
                let view = window.attachedSheet?.contentView ?? host
                guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                view.cacheDisplay(in: view.bounds, to: rep)
                let file = "\(folder)/\((parts.prefix(2) + parts.dropFirst(3)).filter { !$0.isEmpty }.joined(separator: "-"))\(look == .darkAqua ? "-dark" : "").png"
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file)); print(file)
            }
        }
    }
}

/// States a page can be drawn in, beyond its normal one. Each page adds its own.
@MainActor enum PreviewStates {
    static func apply(_ state: String, _ page: PulsePage, _ router: PulseRouter, _ s: PulseServices) async {
        if let r = state.range(of: ".point") { await apply(String(state[..<r.lowerBound]), page, router, s); PreviewFakes.pointed = Double(state[r.upperBound...]).map { $0 / 100 } ?? 0.767; return }
        if page == .activity, !state.isEmpty { await NetSampleData.open(state, router, s); return }
        if await NetSamples.apply(state, page, router) { return }
        switch (page, state) {
        case (.processes, let state) where state.hasPrefix("top."): TopSamples.apply(String(state.dropFirst(4)), router, s)
        case (.processes, "all"): router.top.tab = .all
        case (.processes, "earlier"): router.top.tab = .earlier
        case (.processes, "loading"): router.top.tab = .all; PreviewFakes.processRead = .never
        case (.processes, "failed"): router.top.tab = .all; PreviewFakes.processRead = .fails
        case (.processes, "sample"): router.top.tab = .all; PreviewFakes.processRead = .sample
        case (.processes, "sample.nodeveloper"): router.top.tab = .all; PreviewFakes.processRead = .sample; router.processTab = .unverified
        case (.processes, "none"): router.top.tab = .all; router.processFilter = "zzzz"
        case (.processes, "background"): router.processTab = .background
        case (.processes, "system"): router.processTab = .system
        case (.processes, "nodeveloper"): router.processTab = .unverified
        case (.processes, "inspect"): router.inspect = PreviewFakes.app(s)
        case (.processes, "inspect.processes"): PreviewFakes.inspectorTab = .processes; router.inspect = PreviewFakes.app(s)
        case (.processes, "inspect.network"): NetSampleData.fill(s.net, ""); PreviewFakes.inspectorTab = .network; router.inspect = PreviewFakes.app(s)
        case (.processes, "inspect.known"): PreviewFakes.hosts = PreviewFakes.companies(flagged: false); router.inspect = PreviewFakes.app(s)
        case (.processes, "inspect.flagged"): PreviewFakes.hosts = PreviewFakes.companies(flagged: true); router.inspect = PreviewFakes.app(s)
        case (.processes, "inspect.tabs"):
            PreviewFakes.tabs = (.granted, [BrowserTab(url: "https://example.com/a", title: "A page", active: true), BrowserTab(url: "https://example.org/b", title: "Another page with a title that goes on for much longer than anyone would want to read in a list of open tabs on a small window", active: false), BrowserTab(url: "about:blank", title: "", active: false)])
            PreviewFakes.inspectorTab = .tabs; router.inspect = PreviewFakes.app(s)
        case (.processes, "inspect.tabsask"): PreviewFakes.tabs = (.ask, []); PreviewFakes.inspectorTab = .tabs; router.inspect = PreviewFakes.app(s)
        case (.processes, "inspect.tabsdenied"): PreviewFakes.tabs = (.denied, []); PreviewFakes.inspectorTab = .tabs; router.inspect = PreviewFakes.app(s)
        case (.processes, "inspect.more"): PreviewFakes.inspectorTab = .more; router.inspect = PreviewFakes.app(s)
        case (.performance, "full"): s.metricHistory.previewFill()
        case (.performance, "none"): PreviewFakes.fillWeek(nil); PreviewFakes.range = .minute
        case (.performance, "2h"): PreviewFakes.range = .minute
        case (.performance, "sample"): PreviewFakes.fillWeek(s.database); PreviewFakes.range = .hour
        case (.performance, "7d"): PreviewFakes.range = .hour
        case (.performance, "net"): router.metric = .net
        case (.battery, "none"): PreviewFakes.battery = .init(mac: nil, devices: [], access: .granted)
        case (.battery, "noaccess"): PreviewFakes.battery = .init(mac: s.system.current.battery, devices: [], access: .undetermined)
        case (.battery, "denied"): PreviewFakes.battery = .init(mac: s.system.current.battery, devices: [], access: .denied)
        case (.battery, "devices"): PreviewFakes.battery = PreviewFakes.fullBattery
        case (.battery, "gap"):
            PreviewFakes.battery = .init(mac: PreviewFakes.charger("losing"), devices: [], access: .granted)
            PreviewFakes.batteryDay = PreviewFakes.chargerDay("losing").enumerated().filter { !(420..<610).contains($0.offset) }.map(\.element)
        case (.battery, let state) where PreviewFakes.charger(state) != nil:
            PreviewFakes.battery = .init(mac: PreviewFakes.charger(state), devices: [PeripheralBatteryDevice(id: "a", name: "AirPods Pro", symbol: "airpodspro", modelName: "AirPods Pro", components: [.init(label: "Left", percent: 71, isCharging: false), .init(label: "Right", percent: 64, isCharging: false), .init(label: "Case", percent: 93, isCharging: false)], updatedAt: nil, isEarbuds: true)], access: .granted)
            PreviewFakes.batteryDay = PreviewFakes.chargerDay(state)
        case (.thermal, "none"): PreviewFakes.thermal = .empty
        case (.thermal, "hour"):
            PreviewFakes.engines = EngineSnapshot(gpuUtilPercent: 12, rendererPercent: 12, tilerPercent: 4, cpuWatts: 9.1, gpuWatts: 1.2, aneWatts: 0.1, mediaWatts: 0, dramWatts: 1.3, displayWatts: 0.6, otherWatts: 0.4, neuralActive: false, mediaActive: false, neuralActiveSince: nil, mediaActiveSince: nil)
            for m in 1...60 {
                let c = 58 + 4 * sin(Double(m) / 9) + Double(m % 3) + 40 * exp(-pow(Double(m - 17) / 2.6, 2)) + 27 * exp(-pow(Double(m - 40) / 3, 2))
                try? s.database?.insertMetricRollup(metric: MetricHistoryStore.Key.temp, ts: Date().addingTimeInterval(Double(-m) * 60), min: c - 2, avg: c, max: c + 2)
            }
        case (.disk, "scanning"): s.disk.preview(.scanning, items: 412_806, bytes: 780_000_000_000)
        case (.disk, "failed"): s.disk.preview(.failed("gone"))
        case (.disk, "done"): s.disk.preview(.done, root: PreviewFakes.home)
        case (.disk, "small"): s.disk.preview(.done, root: PreviewFakes.folder("/Users/me", "me", [("Movies", 0.02), ("A very long folder name that someone typed out in full to describe what is inside it", 0.01)]))
        case (.disk, "empty"): s.disk.preview(.done, root: PreviewFakes.folder("/Users/me", "me", []))
        case (.history, "past"): router.pastEvent = s.history.all.first { !$0.isActive }
        case (.history, let state) where !state.isEmpty: AlertPreviews.history(state, s)
        case (.alerts, let state) where !state.isEmpty: AlertPreviews.alerts(state, router, s)
        case (.settings, let state) where state.hasPrefix("share.") || state.hasPrefix("list."): SharePreviews.settings(state, router, s)
        case (.settings, let state) where state.hasPrefix("update"): UpdatePreviews.show(state.split(separator: ".").dropFirst().first.map(String.init) ?? "", s.updater)
        case (.settings, "blocked"): SettingsPage.previewPermission = .denied
        case (.settings, "light"): s.settings.theme = .light
        case (.settings, "dark"): s.settings.theme = .dark
        case (.settings, "ask"): SettingsPage.previewPermission = .notDetermined
        case (.settings, "get"): MyMaestro.previewInstalled = false
        case (.settings, "web"): MyMaestro.previewInstalled = false; MyMaestro.previewIntel = true
        case (.settings, "open"): MyMaestro.previewInstalled = true
        case (.ai, let state) where !state.isEmpty: await AIPreview.apply(state, router, s.ai)
        case (.appCheck, let state) where AddOnSamples.apply(state, router, s) || AppSamples.apply(state, router, s): break
        case (.security, _), (.ports, _), (.appCheck, _): await SecurityPreviews.apply(state, page, router)
        default: break
        }
    }
}
#endif
