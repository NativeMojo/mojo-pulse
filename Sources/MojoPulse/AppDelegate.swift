import AppKit

/// Wires the whole pipeline together on launch and tears it down on quit.
///
/// Pipeline (signal flow):
///
///     ThermalCollector  ─┐
///                        ├─► SignalAggregator ──► DetectorEngine ──► UI
///     ReachabilityMon.  ─┘          (tick)            (dedup +
///                                                      suppress)
///
/// Event-driven collectors (thermal, reachability) additionally call
/// SignalAggregator.forceTick() when they see a state change, so the UI
/// reacts immediately instead of waiting for the next 5-second tick.
///
/// Persistence is optional: if the Database fails to open we still run,
/// we just lose the labeled-feedback dataset and the incident history.
/// The in-memory FeedbackStore takes over.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var database: Database?
    private var reachabilityMonitor: ReachabilityMonitor?
    private var thermalCollector: ThermalCollector?
    private var systemCollector: SystemCollector?
    private var wifiCollector: WiFiCollector?
    private var securityCollector: SecurityCollector?
    private var processCollector: ProcessCollector?
    private var systemEventsCollector: SystemEventsCollector?
    private var arpCollector: ARPCollector?
    private var connectionWatcher: ConnectionWatcher?
    private var egressWatch: EgressWatch?
    private var downloadsWatch: DownloadsWatch?
    private var networkSentinel: NetworkSentinel?
    private var speedTestEngine: SpeedTestEngine?
    private var detectorEngine: DetectorEngine?
    private var alertMemory: AlertMemory?
    private var otherMacs: OtherMacs?
    private var signalAggregator: SignalAggregator?
    private var aiMonitor: AIMonitor?, netMonitor: NetMonitor?
    private var networkInfo: NetworkInfo?
    private var historyStore: HistoryStore?
    private var metricHistory: MetricHistoryStore?
    private var topHistory: TopHistory?
    private var aroundWatch: AroundWatch?
    private var appWatch: AppWatch?
    private var addOnWatch: AddOnWatch?
    private var loginItem: LoginItem?
    private var settings: Settings?
    private var notifications: NotificationManager?
    private var updater: Updater?
    private var menuBarController: MenuBarController?

    /// LSUIElement apps ship without a main menu, so text fields lose the Edit
    /// menu's standard shortcuts (⌘A select-all, ⌘C/⌘V/⌘X, ⌘Z undo, delete).
    /// Install a minimal app + Edit menu so editing works in our windows; it's
    /// shown whenever the app is active with a window open.
    private func installMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        appItem.submenu = appMenu
        appMenu.addItem(withTitle: "About Mojo Pulse",
                        action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Mojo Pulse",
                        action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "Hide Others",
                        action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Mojo Pulse",
                        action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let editItem = NSMenuItem()
        main.addItem(editItem)
        let editMenu = NSMenu(title: "Edit")
        editItem.submenu = editMenu
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(withTitle: "Delete", action: #selector(NSText.delete(_:)), keyEquivalent: "")

        NSApp.mainMenu = main
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenu()

        // Finder → right-click → Services → "Check with Mojo Pulse"
        // (declared in Info.plist NSServices; no extension bundle needed).
        NSApp.servicesProvider = self
        NSUpdateDynamicServices()
        // Before anything is stored: has Pulse been here before?
        let hadData = (try? Database.storageURL()).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        let welcome = WelcomeLog.read(.standard, hadData: hadData)
        // Storage is best-effort. Without it we lose persistence but the app
        // still functions, which is the right tradeoff for a menu bar tool
        // that shouldn't be blocked from starting by an I/O hiccup.
        let db: Database?
        do {
            db = try Database.open()
        } catch {
            NSLog("MojoPulse: database unavailable (\(error)) — running without persistence")
            db = nil
        }
        self.database = db

        // Preload the persistent geo-lookup cache so the Network Activity map is
        // instant on reopen and we don't re-hit the API for known IPs.
        if let db {
            Task { await GeoIPClient.shared.configure(database: db) }
        }

        // Incidents that were still open when we last quit. We *resume* these
        // into the engine (below, after it's created) rather than closing them
        // and letting detection re-log duplicates — an ongoing condition stays
        // the same incident across a restart. Anything no longer happening is
        // closed on the first tick after its grace window.
        let openIncidents: [Incident]
        if let db {
            openIncidents = (try? db.fetchOpenIncidents()) ?? []
        } else {
            openIncidents = []
        }

        // Feedback store picks the persistent backend when the DB is available,
        // in-memory otherwise. Same interface either way.
        let feedback: FeedbackStore
        if let db {
            feedback = DatabaseFeedbackStore(database: db)
        } else {
            feedback = InMemoryFeedbackStore()
        }

        // User preferences (security monitoring + notifications toggles).
        let settings = Settings()
        self.settings = settings

        // Collectors.
        let thermal = ThermalCollector()
        let reach = ReachabilityMonitor(database: db)
        let system = SystemCollector()
        let wifi = WiFiCollector()
        let security = SecurityCollector(settings: settings)
        let processes = ProcessCollector(settings: settings)
        let events = SystemEventsCollector()
        // Passive LAN watcher: ARP-based device inventory + new-device and
        // gateway-MAC-change detection. Off by default; baseline persists in the
        // same DB (in-memory fallback when the DB is unavailable).
        let lanBaseline = LANBaselineStore(database: db)
        let arp = ARPCollector(settings: settings, wifi: wifi, baseline: lanBaseline)
        // Connection alerts: watches where apps connect (flagged destinations,
        // new countries). Off by default — the toggle explains that enabling
        // it sends destination IPs to mojoverify for reputation checks.
        let connectionWatch = ConnectionWatcher(settings: settings)
        // Who is on the same network and what is in the air, by listening only.
        let bluetooth = BluetoothScanManager()
        let around = AroundWatch(settings: settings, file: .standard(), scanner: bluetooth, arp: arp, wifi: wifi, system: system)
        around.readChecks = { MacChecks.read(since: $0) }
        self.aroundWatch = around
        // Who made each app, and what its updates change. Reads files on this Mac, sends nothing.
        let apps = AppWatch(file: .standard())
        self.appWatch = apps
        // Code packages, extensions and AI tools, compared with a public list on this Mac.
        let addOns = AddOnWatch(settings: settings, file: .standard(), list: .standard())
        addOns.apps = { [weak apps] in apps?.memory.here.filter { !$0.now.maker.isApple }.map { .init(id: $0.id, name: $0.name, path: $0.path, bundle: $0.bundle, team: $0.now.maker.team, version: $0.now.version) } ?? [] }
        self.addOnWatch = addOns
        self.connectionWatcher = connectionWatch
        // Speed Test engine: on-demand path diagnostic (never runs by itself).
        // App-side rather than window-side so a finished test always persists
        // and journals, whatever the window lifecycle does.
        let speedTest = SpeedTestEngine(database: db, wifi: wifi)
        self.speedTestEngine = speedTest
        // Network Sentinel: the passive degradation watch (~1–2 MB/day of tiny
        // pings). Pauses itself while a Speed Test saturates the line.
        let sentinel = NetworkSentinel(settings: settings, wifi: wifi,
                                       system: system, reachability: reach,
                                       database: db)
        sentinel.isSpeedTestActive = { [weak speedTest] in
            speedTest?.phase.isRunning ?? false
        }
        self.networkSentinel = sentinel
        self.thermalCollector = thermal
        self.reachabilityMonitor = reach
        self.systemCollector = system
        self.wifiCollector = wifi
        self.securityCollector = security
        self.processCollector = processes
        self.systemEventsCollector = events
        self.arpCollector = arp

        // Informational side-channel: local + public IP for the popover, plus
        // the egress (geo) enrichment. Constructed before the detectors now:
        // the Wi-Fi Safety model reads its egress for the VPN check, and the
        // safety report feeds the detector pipeline below.
        let info = NetworkInfo()
        self.networkInfo = info

        // Wi-Fi Safety: per-network trust + the checklist model. The model
        // re-checks on join / popover open / a background cadence; its latest
        // report rides every Signals tick so RiskyNetworkDetector can turn
        // attack-signal failures (DNS hijack, ARP spoof, TLS interception)
        // into red incidents — menu bar, home card, notification, history.
        let networkTrust = NetworkTrustStore()
        let networkSafety = NetworkSafetyModel(wifi: wifi, security: security,
                                               networkInfo: info, trust: networkTrust)
        networkSafety.routerChanged = { [weak arp] in
            guard let lan = arp?.current, let now = lan.gatewayMAC, let was = lan.priorGatewayMAC else { return false }
            return now != was && !GatewayMACDetector.sameMaker(now, was)
        }

        // Detectors. Order here is irrelevant — DetectorEngine sorts by
        // severity for display — but we keep the same order as the UI would
        // walk them so logs read naturally. The security detectors are the
        // posture trio + auto-login/guest checks, the persistence
        // change-watcher, and the exposed-sharing-service detector.
        let isIgnored: IgnoreCheck = { signature, now in
            feedback.isSuppressed(signature: signature, evidenceAt: nil, now: now)
        }
        let detectors: [Detector] = [
            LoadDetector(isIgnored: isIgnored),
            NeuralActivityDetector(),
            InternetDetector(isIgnored: isIgnored),
            BatteryDetector(isIgnored: isIgnored),
            ChargerDetector(),
            DiskDetector(),
            InsecureNetworkDetector(),
            DiskHealthDetector(),
            PanicDetector(),
            UpdateDetector(),
            GatewayMACDetector(settings: settings)
        ]
            + PostureDetector.defaults()

        // Per-item security detectors: each can surface several independent
        // cards at once (one per new startup item / exposed service / suspect
        // process / unexpected listener), so the user can "Always ignore this"
        // a single item without muting the whole category.
        let multiDetectors: [MultiDetector] = [
            PersistenceChangeDetector(),
            ExposedServiceDetector(),
            SuspectProcessDetector(isIgnored: isIgnored),
            SuspectConnectionDetector(),
            UnexpectedListenerDetector(isIgnored: isIgnored),
            XProtectDetectionDetector(),
            RunawayProcessDetector(isEnabled: { settings.runawayAlertsEnabled }, quietAboutCompilers: { settings.developerMode }),
            CrashDetector(),
            NewDeviceDetector(settings: settings),
            RiskyNetworkDetector(trust: networkTrust),
            AIDetector(),
            AroundDetector(around),
            AppDetector(apps),
            AddOnDetector(addOns)
        ]

        // Engine and aggregator. Persistence flows straight into SQLite when
        // the DB is available; otherwise the engine runs without a historical
        // log and the history UI shows an empty state.
        let memory = AlertMemory(database: db)
        self.alertMemory = memory
        // Off until the user turns it on. Then other Macs may keep a busy processor
        // quiet a little longer, and nothing else.
        let sharing = OtherMacs(memory: memory, database: db), judge = AlertJudge(memory: memory)
        judge.others = { [weak sharing] in sharing?.quiets($0) }
        self.otherMacs = sharing
        sharing.start()
        let engine = DetectorEngine(
            detectors: detectors,
            multiDetectors: multiDetectors,
            feedback: feedback,
            persistence: db,
            judge: judge
        )
        // Resume still-open incidents from the prior session before the first
        // tick, so ongoing conditions continue as the same incident.
        engine.resume(openIncidents)
        let metricHistory = MetricHistoryStore(database: db)
        self.metricHistory = metricHistory
        // What each app used, hour by hour, for Processes, Earlier.
        let topHistory = TopHistory(database: db)
        self.topHistory = topHistory
        processes.keepsHistory = true
        processes.onSample = { [weak topHistory, weak system] in topHistory?.take($0, memory: system?.current.memoryUsedBytes ?? 0) }

        // Notifications: mirror new incidents (red ones + anything
        // security-related) to Notification Center / Watch. On a new Mac the
        // welcome window says why first, and then has macOS ask.
        let notifications = NotificationManager(settings: settings)
        if !welcome.isNew { notifications.requestAuthorization() }
        engine.onIncidentOpened = { [weak notifications] incident in
            notifications?.handleIncidentOpened(incident)
        }
        engine.onIncidentEscalated = { [weak notifications] incident in
            notifications?.handleIncidentEscalated(incident)
        }
        self.notifications = notifications

        let aggregator = SignalAggregator(
            engine: engine,
            thermal: thermal,
            reachability: reach,
            system: system,
            wifi: wifi,
            security: security,
            processes: processes,
            events: events,
            arp: arp,
            connectionWatch: connectionWatch,
            sentinel: sentinel,
            networkSafety: networkSafety,
            history: metricHistory
        )
        self.detectorEngine = engine
        self.signalAggregator = aggregator

        // History store — reads from the same DB the engine writes through.
        // Pre-populates its cache now so the popover has something to show
        // the first time it opens (across app restarts).
        let history = HistoryStore(database: db)
        history.refresh()
        self.historyStore = history

        // A finished speed test writes a journal entry; surface it in Recent
        // activity without waiting for the next engine tick.
        speedTest.onJournal = { [weak history] in history?.refresh() }

        // Journal egress changes ("New public IP — still Free SAS", "Exit
        // country changed") into Recent activity. The baseline persists
        // across restarts, so a change that happened while Pulse was closed
        // surfaces on the next launch. Quiet by design: journal lines only,
        // never a banner.
        let egressWatch = EgressWatch(database: db, vpnProtects: { [weak wifi] in
            wifi?.current.vpnProtects ?? false
        })
        egressWatch.onJournal = { [weak history] in history?.refresh() }
        info.onEgress = { [weak egressWatch] g in egressWatch?.observe(g) }
        self.egressWatch = egressWatch

        // The sentinel's organic-load ("busy") tag averages the last minute
        // of tick samples from the history store — never one instant read.
        sentinel.metricHistory = metricHistory

        // Pulse's own updates. It starts last, when it can say what it found.
        let updater = Updater()
        self.updater = updater
        updater.isTesting = { [weak speedTest] in speedTest?.phase.isRunning ?? false }
        updater.isOffline = { [weak reach] in reach?.state == .offline }
        updater.tell = { [weak notifications] in notifications?.postUpdate($0) }
        updater.untell = { [weak notifications] in notifications?.removeUpdate() }

        // AI tools: what they run and where they connect. Runs all day, so
        // the AI page can look back an hour the moment it opens.
        let ai = AIMonitor(database: db)
        self.aiMonitor = ai
        addOns.installs = { [reader = ai.reader] in reader.installs(after: $0) }
        aggregator.ai = ai
        aggregator.journal = db.map(NetJournal.init)
        // Every other app's use of the network, kept in a file of its own.
        let net = NetMonitor(reader: ai.reader, store: try? NetStore(at: NetStore.url()), settings: settings, wifi: wifi, arp: arp, info: info)
        self.netMonitor = net
        net.onTraffic = { [weak around] t in around?.take(minutes: t.minutes, apps: t.apps.mapValues { ($0.id.name, $0.path) }, now: Date()) }
        around.onChange = { [weak aggregator] in aggregator?.forceTick() }
        apps.onChange = { [weak aggregator] in aggregator?.forceTick() }
        addOns.onChange = { [weak aggregator] in aggregator?.forceTick() }
        engine.onAllowed = { [weak ai, weak around, weak apps, weak addOns] signature, yes in ai?.allowed(signature, yes); around?.allowed(signature, yes); apps?.allowed(signature, yes); addOns?.allowed(signature, yes) }
        // What the network test wants to know about everything else on this Mac.
        speedTest.appUse = { [weak net] in net?.others() ?? [] }
        speedTest.watchApps = { [weak net] on in on ? net?.pageOpened() : net?.pageClosed() }
        speedTest.providerName = { [weak info] in info?.egress.flatMap { $0.looksLikeVPNExit ? nil : $0.isp ?? $0.asnOrg } }
        speedTest.vpnName = { await Task.detached { NetLinks.connectedVPN() }.value }

        // UI.
        let login = LoginItem()
        self.loginItem = login
        self.menuBarController = MenuBarController(
            engine: engine,
            networkInfo: info,
            history: history,
            metricHistory: metricHistory,
            loginItem: login,
            wifi: wifi,
            system: system,
            security: security,
            processes: processes,
            arp: arp,
            aggregator: aggregator,
            settings: settings,
            updater: updater,
            database: db,
            speedTest: speedTest,
            sentinel: sentinel,
            networkSafety: networkSafety,
            networkTrust: networkTrust,
            notifications: notifications,
            ai: ai, net: net, sharing: sharing, topHistory: topHistory, bluetooth: bluetooth, around: around, apps: apps, addOns: addOns, welcome: welcome
        )

        // Single composite reachability handler. ReachabilityMonitor has
        // exactly one onStateChange slot, so we fan out here:
        //
        //   1. Aggregator.forceTick — so the DetectorEngine evaluates the
        //      new reachability state within milliseconds, not seconds.
        //   2. NetworkInfo refresh on online transitions — new IP addresses
        //      ready before the user even opens the popover.
        reach.onStateChange = { [weak aggregator, weak info, weak updater] state in
            aggregator?.forceTick()
            if state == .online {
                updater?.backOnline()
                Task { @MainActor [weak info] in
                    info?.refreshLocal()
                    await info?.refreshPublic(force: true)
                }
            } else if state == .offline {
                info?.wentOffline()
            }
        }

        // Initial population so the first time the user opens the popover
        // the IPs are already there rather than blank-then-filling.
        info.refresh()

        // Start order matters: collectors before aggregator, so the first tick
        // sees real state instead of defaults.
        thermal.start()
        reach.start()
        system.fallStore = .standard
        system.start()
        ai.start(); net.start()
        aggregator.start()
        // Security scans on its own slow schedule; start it after the
        // aggregator so its onChange (set in aggregator.start) is wired before
        // the first scan completes.
        security.start()
        events.start()
        // ARP watcher after the aggregator, so its onChange (wired in
        // aggregator.start) is set before the first scan completes — same
        // ordering rationale as security/events above.
        arp.start()
        around.start()
        apps.start()
        addOns.start()
        // Connection watcher last, same rationale. Idles unless enabled.
        connectionWatch.start()
        // Wi-Fi Safety background cadence: first evaluation ~30 s in (wifi
        // sampled by then), so a risky incident resumed from the last session
        // re-confirms inside its grace window — or clears honestly.
        networkSafety.startAutoRecheck()
        // Pulse closed itself for an update with its window open: open it again.
        if updater.start() { menuBarController?.openUpdate() }
        // These two make macOS ask once, about Downloads and the local network. A
        // new user answers the welcome window first.
        menuBarController?.startWelcome { [weak self, weak sentinel] in
            // App Check's Downloads watcher: offer a trust report when a new
            // quarantined app/installer/disk image lands, before it's opened.
            // Its first directory read is what makes macOS ask.
            self?.downloadsWatch = DownloadsWatch(settings: settings, notifications: notifications)
            // Sentinel probes on its own 60 s loop; first cycle waits ~10 s so
            // the collectors it reads (system, wifi, reachability) are warm.
            sentinel?.start()
        }
    }

    /// Services entry point — Finder right-click → Services → "Check with
    /// Mojo Pulse" on any file (Info.plist NSServices → this selector).
    @objc func checkWithMojoPulse(
        _ pboard: NSPasteboard,
        userData: String,
        error: AutoreleasingUnsafeMutablePointer<NSString>
    ) {
        guard let urls = pboard.readObjects(forClasses: [NSURL.self]) as? [URL],
              let url = urls.first else { return }
        NotificationCenter.default.post(name: .pulseAppCheck, object: url)
    }

    /// "Open With → Mojo Pulse" on installers, disk images, and executables
    /// renders an App Check report — nothing is launched, mounted, or
    /// installed. (Finder never offers Open With for .app bundles; those
    /// arrive via the other doors.)
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        NotificationCenter.default.post(name: .pulseAppCheck, object: url)
    }

    func applicationWillTerminate(_ notification: Notification) {
        updater?.closing()
        netMonitor?.stop()
        topHistory?.save()
        signalAggregator?.stop()
        thermalCollector?.stop()
        reachabilityMonitor?.stop()
        systemCollector?.stop()
        securityCollector?.stop()
        systemEventsCollector?.stop()
        arpCollector?.stop()
        aroundWatch?.stop()
        appWatch?.stop()
        addOnWatch?.stop()
        connectionWatcher?.stop()
        networkSentinel?.stop()
        downloadsWatch?.stop()
    }
}
