import AppKit
import SwiftUI
import Combine

/// The menu bar face of the app. Renders a single colored dot in the status
/// bar, plus — when an incident is active — a short label to the right of
/// the dot ("Hot", "Net", etc.) so it "catches the eye for things that need
/// attention" (user's words).
///
/// The dot has four states that directly mirror IncidentSeverity:
///
///   quiet (gray)   — no active incidents. This is the default.
///   info (blue)    — something meaningful is happening but isn't a problem
///                    (reserved for v1.1 "local LLM running" etc.)
///   watch (yellow) — worth knowing but not urgent
///   issue (red)    — needs attention
///
/// Rendered via NSAttributedString rather than a template image so the dot
/// color is actual color, not tinted-by-macOS monochrome — critical for the
/// whole "calm when quiet, obvious when loud" UX.
@MainActor
final class MenuBarController: NSObject {
    private let statusItem: NSStatusItem
    private let popover: NSPopover
    private let engine: DetectorEngine
    private let networkInfo: NetworkInfo
    private let history: HistoryStore
    private let metricHistory: MetricHistoryStore
    private let loginItem: LoginItem
    private let wifi: WiFiCollector
    private let system: SystemCollector
    private let security: SecurityCollector
    private let processes: ProcessCollector
    private let arp: ARPCollector
    private let aggregator: SignalAggregator
    private let settings: Settings
    private let updater: Updater
    private let database: Database?
    private let notifications: NotificationManager

    /// Per-network trust for Wi-Fi Safety — owned by AppDelegate (the
    /// RiskyNetworkDetector consults the same store), rendered here.
    private let networkTrust: NetworkTrustStore
    private var recordedThisSession: Set<String> = []

    /// Combine subscriptions held for the controller's lifetime (e.g. redrawing
    /// the menu-bar mark when the user changes its style in Settings).
    private var cancellables = Set<AnyCancellable>()

    /// What the menu shows while it is open, owned here because the SwiftUI
    /// view is created once and reused.
    private let home = HomeModel()

    /// Retained reference to the About window, reused across opens and nilled
    /// on close (same pattern as the other windows).
    private var aboutWindow: NSWindow?

    /// The one Pulse window: a sidebar and a page. Everything except Top
    /// Processes, About and a few screens not redesigned yet opens in it.
    private var pulseWindow: NSWindow?
    private var pulseButtons: WindowButtons?
    private let router = PulseRouter()
    private lazy var services = makeServices()
    /// Whether the current page asked for the fast sampling tick.
    private var pulseWindowConsumingFastTick = false

    /// Retained reference to the malware-protection info window.
    private var malwareWindow: NSWindow?

    /// Retained reference to the "Ignored items" manager window.
    private var mutedItemsWindow: NSWindow?

    /// Retained reference to the Top Processes window, which bumps the
    /// aggregator into fast-sampling mode (so the list refreshes live) while open.
    private var processesWindow: NSWindow?
    private var processesWindowConsumingFastTick = false

    // Owned here (not by the view) so windowWillClose can stop the radio even
    // though the window is kept alive across closes. Creating it is cheap and
    // does NOT touch the Bluetooth permission — that waits for the first Scan.
    private let bluetoothScanner = BluetoothScanManager()
    private var safetyWindow: NSWindow?
    /// Owned here (not by the view) so the scanned disk tree survives window
    /// close/reopen within a session — reopening reuses it instead of rescanning.
    private let diskModel = DiskUsageModel()
    /// Shared network-safety verdict — drives the top-of-popover strip and the
    /// detail window; refreshed (throttled) when the popover opens. Owned by
    /// AppDelegate since its report also feeds the detector pipeline (the
    /// RiskyNetworkDetector reads it out of each Signals tick).
    private let networkSafety: NetworkSafetyModel
    /// Unlocks the Wi-Fi network name (Location permission) on explicit opt-in.
    private let locationAuth = LocationAuthorizer()

    /// Batteries of connected Bluetooth gear (AirPods, Magic accessories) —
    /// rows in the Batteries window + the Battery tile's neediest-battery
    /// readout, with per-device history recorded into the metric rollups.
    /// Touches nothing until Bluetooth access exists.
    private let peripherals: PeripheralBatteryCollector

    /// Speed Test engine — created in AppDelegate (it persists results and
    /// journals into Recent activity), rendered by the window we own here.
    private let speedTest: SpeedTestEngine

    /// Network Sentinel — feeds the Network tile's quality dot + RTT.
    private let sentinel: NetworkSentinel
    private let ai: AIMonitor, net: NetMonitor, sharing: OtherMacs

    /// Whether we've registered the popover as a fast-tick consumer. We
    /// add on show, remove on close, and use this flag as the source of
    /// truth so we never double-add or double-remove (would unbalance the
    /// reference count on the aggregator).
    private var popoverConsumingFastTick = false

    /// Observer token for the popover window's resize notification. The
    /// popover content grows when the user expands a vital cell to show a
    /// sparkline; on macOS 26 the popover keeps origin.y fixed and lets the
    /// window grow upward, which would push the top above the menu bar
    /// without re-anchoring. We re-snap on every resize to keep the arrow
    /// flush. Cleared on popover close so we don't leak.
    private var popoverResizeObserver: NSObjectProtocol?

    /// Guard against re-entering `closeMenuBarGapIfNeeded` from inside the
    /// resize-notification handler — setting the window frame triggers
    /// another didResize, which would otherwise loop forever.
    private var isAdjustingPopoverFrame = false

    init(
        engine: DetectorEngine,
        networkInfo: NetworkInfo,
        history: HistoryStore,
        metricHistory: MetricHistoryStore,
        loginItem: LoginItem,
        wifi: WiFiCollector,
        system: SystemCollector,
        security: SecurityCollector,
        processes: ProcessCollector,
        arp: ARPCollector,
        aggregator: SignalAggregator,
        settings: Settings,
        updater: Updater,
        database: Database?,
        speedTest: SpeedTestEngine,
        sentinel: NetworkSentinel,
        networkSafety: NetworkSafetyModel,
        networkTrust: NetworkTrustStore,
        notifications: NotificationManager,
        ai: AIMonitor, net: NetMonitor, sharing: OtherMacs
    ) {
        self.ai = ai; self.net = net; self.sharing = sharing
        self.engine = engine
        self.networkInfo = networkInfo
        self.history = history
        self.metricHistory = metricHistory
        self.peripherals = PeripheralBatteryCollector(metricHistory: metricHistory)
        self.loginItem = loginItem
        self.wifi = wifi
        self.system = system
        self.security = security
        self.processes = processes
        self.arp = arp
        self.aggregator = aggregator
        self.settings = settings
        self.updater = updater
        self.database = database
        self.speedTest = speedTest
        self.sentinel = sentinel
        self.networkSafety = networkSafety
        self.networkTrust = networkTrust
        self.notifications = notifications
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.popover = NSPopover()
        super.init()

        popover.behavior = .transient
        popover.contentSize = NSSize(width: HomeMenu.width, height: 560)
        popover.hasFullSizeContent = true   // the arrow takes the menu's color
        popover.delegate = self
        popover.contentViewController = NSHostingController(
            rootView: HomeMenu(s: services, model: home, actions: HomeActions(
                open: { [weak self] in self?.open($0) },
                openAlert: { [weak self] incident in self?.open(.alerts) { $0.alert = incident.signature } },
                openQuiet: { [weak self] in self?.open(.alerts) { $0.alert = AlertsPage.quiet } },
                openTest: { [weak self] in self?.open(.network) { $0.overview.tab = .test } },
                performance: { [weak self] kind in self?.open(.performance) { $0.metric = kind } },
                topProcesses: { [weak self] in self?.showProcessesWindow() },
                share: { [weak self] in self?.showSharePicker() },
                quit: { Self.confirmQuit() },
                update: { [weak self] in self?.update($0) }
            ))
        )

        if let button = statusItem.button {
            button.action = #selector(togglePopover(_:))
            button.target = self

            // Drag any file onto the menu-bar icon → App Check on that file.
            // The overlay only participates in drag routing (hitTest nil), so
            // clicks reach the button exactly as before.
            let drop = AppCheckDropView(frame: button.bounds)
            drop.autoresizingMask = [.width, .height]
            // Through the notification, like every other way in: that's what an
            // already-open window listens to.
            drop.onDropURL = { NotificationCenter.default.post(name: .pulseAppCheck, object: $0) }
            button.addSubview(drop)
        }

        render()

        engine.onChange = { [weak self] in self?.render() }

        // Wi-Fi/VPN state changes don't generate incidents (VPN status flapping
        // shouldn't churn the event log) so the engine never tells us about
        // them — we listen to the collector directly to recolor the dot.
        wifi.onChange = { [weak self] in self?.render() }

        // Refresh the history cache whenever the engine marks the log dirty,
        // so the popover and the (possibly open) history window update
        // without the user having to reopen anything.
        engine.onHistoryChange = { [weak self] in self?.history.refresh() }

        // Redraw immediately when the user switches the menu-bar mark style.
        settings.$menuBarIconStyle
            .removeDuplicates()
            .afterChange()
            .sink { [weak self] _ in self?.render() }
            .store(in: &cancellables)

        // A VPN connect/disconnect swaps the public egress without necessarily
        // bouncing reachability — re-fetch the public IP (and its geo
        // enrichment) when the debounced VPN state flips, so the header's
        // "VPN verified" / carrier line tells the truth promptly.
        wifi.$stableVPNActive
            .removeDuplicates()
            .dropFirst()
            .sink { [weak networkInfo] _ in
                Task { @MainActor [weak networkInfo] in
                    await networkInfo?.refreshPublic(force: true)
                }
            }
            .store(in: &cancellables)

        // Wi-Fi Safety: record network visits, and re-check on a join (SSID
        // change). Alerting on a Risky verdict is no longer special-cased
        // here — RiskyNetworkDetector turns it into a real red incident, which
        // notifies through the standard path (and drives the menu-bar color).
        networkSafety.onReport = { [weak self] report in self?.onSafetyReport(report) }
        wifi.$current
            .map { $0.ssid }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in self?.networkSafety.run() }
            .store(in: &cancellables)

        // Clicking a delivered notification should take the user to the event
        // it was about — the same detail window an incident card opens.
        notifications.onOpen = { [weak self] identifier in self?.openFromNotification(identifier) }
        notifications.onUpdate = { [weak updater] in updater?.install(fromBanner: true) }
        updater.showFailure = { [weak self] in self?.openUpdate() }
        updater.isWindowOpen = { [weak self] in self?.pulseWindow != nil }
        // Any window counts, also one waiting in the Dock.
        updater.isInFront = { [weak self] in self?.popover.isShown == true || NSApp.windows.contains { $0.styleMask.contains(.titled) && ($0.isVisible || $0.isMiniaturized) } }

        // Internal card actions (mojopulse:// action URLs): incident cards
        // deep in the view tree post a notification instead of threading a
        // callback through every card site; we own the windows, so we route.
        // Sentinel degradation cards offer "Run a Speed Test" — route it to
        // the same window the Network screen opens.
        NotificationCenter.default.publisher(for: .pulseShowSpeedTest)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.open(.network) { $0.overview.tab = .test } }
            .store(in: &cancellables)

        // Risky-network incident cards open the Network Safety checklist —
        // the evidence behind the verdict lives there.
        NotificationCenter.default.publisher(for: .pulseShowNetworkSafety)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.showNetworkSafetyWindow() }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: .pulseShowAI)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.open(.ai) }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: .pulseShowProcessViewer)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] note in
                // The object is either a filter string (path/name) or a ProcTab
                // (e.g. Security's "Review suspects" opens the Unverified tab).
                if let tab = note.object as? ProcTab {
                    self?.open(.processes) { $0.processTab = tab }
                } else {
                    self?.open(.processes) { $0.processFilter = note.object as? String }
                }
            }
            .store(in: &cancellables)

        // Any process row anywhere (Top Processes, All Processes, event cards)
        // opens the shared Process Inspector window on that process.
        NotificationCenter.default.publisher(for: .pulseInspectProcess)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] note in
                guard let proc = note.object as? ProcInfo else { return }
                self?.open(.processes) { $0.inspect = proc }
            }
            .store(in: &cancellables)

        // Every App Check door (Security row, menu-bar drop, Services, Open
        // With, the Downloads-watcher notification, process rows) funnels
        // through one notification. object: URL to check, or nil for the
        // empty drop-zone state. An already-open window re-targets itself
        // (the view observes the same notification); we just surface it.
        NotificationCenter.default.publisher(for: .pulseAppCheck)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] note in
                self?.open(.appCheck) { $0.checkURL = note.object as? URL }
            }
            .store(in: &cancellables)
    }

    /// Records the visit, then yanks the detector tick forward so a verdict
    /// change becomes (or clears) its incident immediately — the menu bar
    /// shouldn't stay green for up to a tick interval after "Leave this
    /// network" is known. The incident path owns all alerting now; the old
    /// join-time postAlert here would double-notify.
    private func onSafetyReport(_ report: NetworkSafetyReport) {
        if let ssid = report.ssid, !recordedThisSession.contains(ssid) {
            recordedThisSession.insert(ssid)
            networkTrust.recordVisit(ssid)
        }
        aggregator.forceTick()
    }

    /// Rebuild the status item title from the engine's current state.
    /// Called whenever the active incident list changes OR Wi-Fi/VPN state
    /// transitions (debounced inside WiFiCollector).
    ///
    /// Color rule (severity always wins; green is the reward state):
    ///
    ///   any issue (red)        → red, regardless of VPN
    ///   any watch (yellow)     → yellow, regardless of VPN
    ///   nothing + VPN on       → green
    ///   nothing + VPN off      → quiet gray
    ///
    /// The "VPN on" check uses the debounced `stableVPNActive` so brief
    /// reconnect handshakes don't flicker the dot.
    private func render() {
        guard let button = statusItem.button else { return }

        // What can wait does not color the menu bar.
        let topIncident = AlertGroup.make(engine.activeIncidents).first { $0.place < .time }?.lead
        let severity = topIncident?.severity
        let label = topIncident?.category.shortLabel

        let dotColor: NSColor
        if let severity {
            dotColor = Self.nsColor(for: severity)
        } else if wifi.stableVPNActive {
            dotColor = Self.greenColor
        } else {
            dotColor = Self.quietColor
        }

        // The all-clear, no-VPN state. We render this one as a *template* image
        // so macOS tints it the default menu-bar color (white on a dark bar,
        // black on a light one) — matching the other system menu items instead
        // of a custom gray. Every other state carries a real severity/VPN color,
        // so those stay non-template to preserve it.
        let isQuiet = (severity == nil && !wifi.stableVPNActive)

        // The color always carries severity. The *shape* is user-configurable;
        // the dot uses a colored glyph (multicolor SF Symbols would be coerced
        // to monochrome), the others use a custom non-template image so their
        // color survives too.
        switch settings.menuBarIconStyle {
        case .dot:
            if isQuiet {
                button.image = Self.statusImage(style: .dot, color: dotColor, severity: severity, template: true)
                button.imagePosition = .imageOnly
                button.attributedTitle = NSAttributedString(string: "")
            } else {
                button.image = nil
                button.imagePosition = .noImage
                button.attributedTitle = Self.dotTitle(color: dotColor, label: label)
            }
        case .heartbeat, .ping:
            button.image = Self.statusImage(style: settings.menuBarIconStyle, color: dotColor, severity: severity, template: isQuiet)
            button.imagePosition = label == nil ? .imageOnly : .imageLeading
            button.attributedTitle = label.map { Self.labelTitle($0) } ?? NSAttributedString(string: "")
        }

        button.toolTip = makeTooltip(topIncident: topIncident)
    }

    /// Colored U+25CF circle glyph + optional category label, as an attributed
    /// title (the classic "dot" style).
    private static func dotTitle(color: NSColor, label: String?) -> NSAttributedString {
        let attributed = NSMutableAttributedString()
        attributed.append(NSAttributedString(
            string: "●",
            attributes: [
                .foregroundColor: color,
                .font: NSFont.systemFont(ofSize: 11, weight: .bold)
            ]
        ))
        if let label {
            attributed.append(Self.labelTitle(label))
        }
        return attributed
    }

    /// The category label ("Sec", "CPU", …) shown to the right of an image mark.
    private static func labelTitle(_ label: String) -> NSAttributedString {
        NSAttributedString(
            string: " \(label)",
            attributes: [
                .foregroundColor: NSColor.labelColor,
                .font: NSFont.systemFont(ofSize: 11, weight: .medium)
            ]
        )
    }

    /// Draw the heartbeat / ping mark as a non-template (full-color) image so
    /// the severity color is preserved in the menu bar. Visual weight scales
    /// with urgency (`prominence`): calm and light when nothing's wrong, bold
    /// and a touch larger when there's an issue — so it catches the eye exactly
    /// when it needs to, without shouting the rest of the time.
    private static func statusImage(style: MenuBarIconStyle, color: NSColor, severity: IncidentSeverity?, template: Bool = false) -> NSImage {
        let prominence: CGFloat
        switch severity {
        case .issue: prominence = 1.0
        case .watch: prominence = 0.55
        default: prominence = 0.0
        }

        switch style {
        case .heartbeat:
            let w: CGFloat = 22, h: CGFloat = 16
            let image = NSImage(size: NSSize(width: w, height: h))
            image.lockFocus()
            color.setStroke()
            let midY = h / 2
            let amp: CGFloat = 5 + 1.5 * prominence          // spike grows with urgency
            let path = NSBezierPath()
            path.lineWidth = 2.4 + 0.9 * prominence          // base 2.4 → 3.3 bold
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.move(to: NSPoint(x: 1.5, y: midY))
            path.line(to: NSPoint(x: 6, y: midY))
            path.line(to: NSPoint(x: 9, y: midY + amp))
            path.line(to: NSPoint(x: 12, y: midY - amp))
            path.line(to: NSPoint(x: 14.5, y: midY + amp * 0.5))
            path.line(to: NSPoint(x: 17, y: midY))
            path.line(to: NSPoint(x: w - 1.5, y: midY))
            path.stroke()
            image.unlockFocus()
            image.isTemplate = template
            return image
        case .ping:
            let s: CGFloat = 15
            let image = NSImage(size: NSSize(width: s, height: s))
            image.lockFocus()
            color.setStroke()
            color.setFill()
            let c = NSPoint(x: s / 2, y: s / 2)
            let ring = NSBezierPath(ovalIn: NSRect(x: c.x - 6.5, y: c.y - 6.5, width: 13, height: 13))
            ring.lineWidth = 1.6 + 0.8 * prominence
            ring.stroke()
            let r: CGFloat = 2.6 + 1.1 * prominence
            NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)).fill()
            image.unlockFocus()
            image.isTemplate = template
            return image
        case .dot:
            let s: CGFloat = 12
            let image = NSImage(size: NSSize(width: s, height: s))
            image.lockFocus()
            color.setFill()
            let r: CGFloat = 4 + 0.8 * prominence
            NSBezierPath(ovalIn: NSRect(x: s / 2 - r, y: s / 2 - r, width: r * 2, height: r * 2)).fill()
            image.unlockFocus()
            image.isTemplate = template
            return image
        }
    }

    /// Multi-line tooltip combining incident state + connection security.
    /// This is the "lookup" view of the menu bar dot — the dot color tells
    /// you "is anything wrong"; the tooltip tells you "what specifically".
    private func makeTooltip(topIncident: Incident?) -> String {
        var lines: [String] = []
        if let topIncident {
            lines.append("\(topIncident.category.shortLabel): \(IncidentTemplates.render(topIncident).title)")
        } else if wifi.stableVPNActive {
            lines.append("All quiet · VPN active")
        } else {
            lines.append("All quiet")
        }

        let snap = wifi.current
        if snap.vpnActive, let iface = snap.vpnInterface {
            lines.append("VPN: \(iface)")
        } else if snap.vpnActive {
            lines.append("VPN: active")
        }
        if snap.hasWiFiLink {
            var wline = "Wi-Fi: \(snap.displaySSID()) (\(snap.security.label)"
            if let rssi = snap.rssi {
                wline += ", \(rssi) dBm"
            }
            wline += ")"
            lines.append(wline)
        }
        return "Mojo Pulse — " + lines.joined(separator: "\n")
    }

    private static let quietColor = NSColor(red: 0.55, green: 0.60, blue: 0.65, alpha: 1.0)
    private static let greenColor = NSColor(red: 0.30, green: 0.72, blue: 0.40, alpha: 1.0)

    private static func nsColor(for severity: IncidentSeverity?) -> NSColor {
        guard let severity else { return quietColor }
        switch severity {
        case .info:
            return NSColor(red: 0.30, green: 0.58, blue: 0.95, alpha: 1.0)
        case .watch:
            return NSColor(red: 0.95, green: 0.65, blue: 0.10, alpha: 1.0)
        case .issue:
            return NSColor(red: 0.90, green: 0.30, blue: 0.25, alpha: 1.0)
        }
    }

    @objc private func togglePopover(_ sender: Any?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            home.opened(services)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
            closeMenuBarGapIfNeeded(button: button)
            installPopoverResizeObserver(button: button)
            beginPopoverFastTick()
            networkSafety.refreshIfStale()
            peripherals.refreshIfAllowed()
        }
    }

    /// Observe the popover window's resize notifications so the gap fix
    /// re-applies whenever SwiftUI grows or shrinks the content (e.g.
    /// expanding a vital cell to show its sparkline). Without this the
    /// initial show is correct but any later size change re-introduces
    /// the gap or pushes the top above the menu bar.
    private func installPopoverResizeObserver(button: NSStatusBarButton) {
        guard popoverResizeObserver == nil,
              let popoverWindow = popover.contentViewController?.view.window else { return }
        popoverResizeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResizeNotification,
            object: popoverWindow,
            queue: .main
        ) { [weak self, weak button] _ in
            guard let self, let button else { return }
            MainActor.assumeIsolated {
                self.closeMenuBarGapIfNeeded(button: button)
            }
        }
    }

    private func removePopoverResizeObserver() {
        if let token = popoverResizeObserver {
            NotificationCenter.default.removeObserver(token)
            popoverResizeObserver = nil
        }
    }

    private func beginPopoverFastTick() {
        guard !popoverConsumingFastTick else { return }
        popoverConsumingFastTick = true
        aggregator.addFastConsumer()
    }

    private func endPopoverFastTick() {
        guard popoverConsumingFastTick else { return }
        popoverConsumingFastTick = false
        aggregator.removeFastConsumer()
    }

    /// macOS 26 (Tahoe) anchors the popover with extra space below the menu
    /// bar instead of flush against it, AND when content size changes
    /// (expanding/collapsing a vital cell) it grows the window upward
    /// without re-anchoring — which can push the top *above* the menu bar.
    /// We snap the popover's top to the menu bar's bottom edge in either
    /// direction. On older macOS where the natural anchor is already flush,
    /// the measured gap is ~0 and this is a no-op.
    ///
    /// Called once on show *and* on every popover-window resize via the
    /// notification observer installed alongside the popover.
    private func closeMenuBarGapIfNeeded(button: NSStatusBarButton) {
        guard !isAdjustingPopoverFrame else { return }
        guard let popoverWindow = popover.contentViewController?.view.window,
              let buttonWindow = button.window else { return }
        let menuBarBottom = buttonWindow.frame.minY
        let popoverTop = popoverWindow.frame.maxY
        let delta = menuBarBottom - popoverTop
        // Tolerance: avoid micro-shifts from float rounding on systems where
        // the popover is already correctly anchored.
        guard abs(delta) > 1 else { return }
        var frame = popoverWindow.frame
        frame.origin.y += delta
        isAdjustingPopoverFrame = true
        popoverWindow.setFrame(frame, display: true, animate: false)
        isAdjustingPopoverFrame = false
    }

    // MARK: - Window presentation

    /// Every standalone dialog funnels through here. Two quirks of being a
    /// menu-bar (accessory) app are handled in one place:
    ///
    ///  1. Spaces/fullscreen: dialogs are plain managed windows that live on
    ///     normal desktops. Making one key from elsewhere — including from
    ///     another app's fullscreen Space — pulls the user to the dialog's
    ///     desktop. That switch is deliberate: floating dialogs over
    ///     fullscreen apps (`.fullScreenAuxiliary`) proved unreliable — the
    ///     window server honors it for the first window but strands any
    ///     follow-up dialog (e.g. Process Inspector opened from a row of an
    ///     already-floating Top Processes) on some other desktop with no
    ///     visible cue, whether via `.moveToActiveSpace` or a
    ///     canJoinAllSpaces-then-pin dance. Reliably seeing the dialog wins.
    ///  2. ⌘-Tab order: the Dock sorts the switcher by inactive→active
    ///     transitions. Flipping accessory→regular after the app is already
    ///     active (the popover click activated it) records no transition,
    ///     leaving Pulse at the END of the ⌘-Tab list — so flip before
    ///     activating, and bounce activation once when we were already
    ///     active so the Dock sees a real transition.
    private func present(_ window: NSWindow) {
        window.collectionBehavior = []
        let becameRegular = NSApp.activationPolicy() != .regular
        if becameRegular { NSApp.setActivationPolicy(.regular) }
        window.makeKeyAndOrderFront(nil)
        if becameRegular && NSApp.isActive { NSApp.deactivate() }
        NSApp.activate(ignoringOtherApps: true)
        // A window ordered front while another app's fullscreen Space is
        // active gets parked on a desktop Space with no Space switch and no
        // cue — from the user's point of view, nothing happened. macOS only
        // switches Spaces to reveal a key window on a real inactive→active
        // app transition, and on this path the app was already active. The
        // bounce below tries to force that transition once the window
        // server has committed the placement.
        //
        // KNOWN INSUFFICIENT (macOS 26): in user testing dialogs opened from
        // a fullscreen Space still surface nowhere visible — either the
        // bounce doesn't trigger the switch or isOnActiveSpace misreports
        // parked windows, so the guard bails. Kept as harmless best-effort.
        // Investigation trail + next diagnostic step: memory note
        // "spaces-fullscreen-dialog-bug". Everything else present() does
        // (⌘-Tab ordering, policy flip, normal-desktop flows) is verified.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            guard window.isVisible, !window.isOnActiveSpace else { return }
            NSApp.deactivate()
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    // MARK: - Detail window

    // MARK: - The Pulse window

    private func makeServices() -> PulseServices {
        let s = PulseServices(engine: engine, networkInfo: networkInfo, history: history, metricHistory: metricHistory, loginItem: loginItem,
                              wifi: wifi, system: system, security: security, processes: processes, arp: arp, settings: settings, updater: updater,
                              database: database, notifications: notifications, networkTrust: networkTrust, networkSafety: networkSafety, location: locationAuth,
                              peripherals: peripherals, speedTest: speedTest, sentinel: sentinel, bluetooth: bluetoothScanner, disk: diskModel, ai: ai, net: net, sharing: sharing)
        s.openTopProcesses = { [weak self] in self?.showProcessesWindow() }
        s.openAbout = { [weak self] in self?.showAboutWindow() }
        s.openIgnoredItems = { [weak self] in self?.showMutedItemsWindow() }
        s.openNetworkSafety = { [weak self] in self?.showNetworkSafetyWindow() }
        s.openMalwareInfo = { [weak self] in self?.showMalwareWindow() }
        return s
    }

    /// Open the Pulse window on a page. `setup` hands that page what it was
    /// opened for, such as the process to inspect.
    private func open(_ page: PulsePage, _ setup: (PulseRouter) -> Void = { _ in }) {
        // Asked for from the Pulse window itself, such as a process in an event
        // or a report: that is one step further, so Back leads there again.
        let inside = !popover.isShown && (pulseWindow.map { $0.isKeyWindow || $0.attachedSheet?.isKeyWindow == true } ?? false)
        popover.performClose(nil)
        if inside { router.open(page, setup) } else { router.go(page); setup(router) }
        if let existing = pulseWindow { present(existing); return }

        router.onLeave = { [weak self] in self?.leave($0) }
        router.onEnter = { [weak self] in self?.enter($0) }
        let hosting = NSHostingController(rootView: PulseWindowView(services: services, router: router, engine: engine))
        // The window decides its own size; the page scrolls inside it.
        hosting.sizingOptions = []
        let window = NSWindow(contentViewController: hosting)
        window.title = "Mojo Pulse"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.contentMinSize = NSSize(width: 860, height: 600)
        window.setContentSize(NSSize(width: 1120, height: 780))
        window.center()
        window.setFrameAutosaveName("PulseWindow")
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.tabbingMode = .disallowed
        pulseWindow = window
        pulseButtons = WindowButtons(window)
        enter(page)
        present(window)
    }

    func openUpdate() { open(.alerts) { $0.alert = AlertsPage.update } }

    private func update(_ act: UpdateAct) {
        switch act {
        case .see: openUpdate()
        case .disk: open(.disk)
        default: UpdateDo.run(act, updater)
        }
    }

    /// Pages that show live numbers sample faster while they are on screen.
    private func enter(_ page: PulsePage) {
        if [.processes, .performance, .activity, .thermal, .network, .battery].contains(page), !pulseWindowConsumingFastTick {
            pulseWindowConsumingFastTick = true
            aggregator.addFastConsumer()
        }
        switch page {
        case .history: history.loadsFullLog = true
        case .network: sentinel.setFastMode(true)
        case .battery: peripherals.refreshIfAllowed()
        default: break
        }
    }

    private func leave(_ page: PulsePage) {
        if pulseWindowConsumingFastTick {
            pulseWindowConsumingFastTick = false
            aggregator.removeFastConsumer()
        }
        switch page {
        case .history: history.loadsFullLog = false
        case .network: sentinel.setFastMode(false)
        case .bluetooth: bluetoothScanner.stopScan()   // never leave the radio on unwatched
        default: break
        }
    }

    /// An event the user clicked: a live one opens in Alerts, a past one in History.
    private func openEvent(_ record: IncidentRecord) {
        if let live = engine.activeIncidents.first(where: { $0.signature == record.signature }) {
            open(.alerts) { $0.alert = live.signature }
        } else {
            open(.history) { $0.pastEvent = record }
        }
    }

    // MARK: - Share

    /// Footer share icon. The share picker can't anchor inside the transient
    /// popover — the moment it takes key focus the popover would close out
    /// from under it — so close the popover first and anchor the picker to
    /// the menu-bar status button, which always exists. Deferred a runloop
    /// turn so the popover's dismissal animation doesn't race the picker.
    private func showSharePicker() {
        popover.performClose(nil)
        guard let button = statusItem.button else { return }
        let picker = NSSharingServicePicker(items: [AboutView.shareMessage, AboutView.shareURL])
        DispatchQueue.main.async {
            picker.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
    }

    // MARK: - Quit

    /// The Quit button sits right under the menu's cards, so it catches stray
    /// clicks — confirm before actually terminating.
    /// A centered alert (not an in-popover dialog) because the transient
    /// popover closes the moment anything else takes key focus anyway.
    /// "Don't ask again" restores one-click quit for people who want it.
    private static func confirmQuit() {
        let suppressKey = "ui.quitConfirmSuppressed"
        if UserDefaults.standard.bool(forKey: suppressKey) {
            NSApp.terminate(nil)
            return
        }
        let alert = NSAlert()
        alert.messageText = "Quit Mojo Pulse?"
        alert.informativeText = "Monitoring, alerts, and the menu bar icon stop until you open it again."
        let quitButton = alert.addButton(withTitle: "Quit")
        quitButton.hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Don't ask again"
        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        if alert.suppressionButton?.state == .on {
            UserDefaults.standard.set(true, forKey: suppressKey)
        }
        if response == .alertFirstButtonReturn {
            NSApp.terminate(nil)
        }
    }

    // MARK: - About window

    /// Open (or raise) the compact About window. Same LSUIElement activation
    /// dance as the other windows so it reliably comes to the front.
    private func showAboutWindow() {
        popover.performClose(nil)

        if let existing = aboutWindow {
            present(existing)
            return
        }

        let hosting = NSHostingController(rootView: DialogChrome { AboutView() })
        let window = NSWindow(contentViewController: hosting)
        window.title = "About Mojo Pulse"
        window.styleMask = [.titled, .closable]
        window.setContentSize(hosting.view.fittingSize)
        window.center()
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.tabbingMode = .disallowed
        aboutWindow = window

        present(window)
    }

    // MARK: - Malware protection window

    /// Open (or raise) the malware-protection info window — the confidence
    /// panel that explains the malware-scan line reflects macOS's built-in
    /// XProtect protection.
    private func showMalwareWindow() {
        popover.performClose(nil)

        if let existing = malwareWindow {
            present(existing)
            return
        }

        let hosting = NSHostingController(rootView: DialogChrome { MalwareProtectionView(security: security) })
        let window = NSWindow(contentViewController: hosting)
        window.title = "Malware Protection"
        window.styleMask = [.titled, .closable]
        window.setContentSize(hosting.view.fittingSize)
        window.center()
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.tabbingMode = .disallowed
        malwareWindow = window

        present(window)
    }

    // MARK: - Security posture window

    // MARK: - Settings window

    // MARK: - Open ports window

    // MARK: - LAN devices window

    // MARK: - Ignored items window

    /// Open (or raise) the "Ignored items" manager — where the user audits and
    /// lifts the mute/ignore rules they've set on incident cards.
    private func showMutedItemsWindow() {
        if let existing = mutedItemsWindow {
            present(existing)
            return
        }

        let hosting = NSHostingController(rootView: DialogChrome { MutedItemsView(engine: engine) })
        let window = NSWindow(contentViewController: hosting)
        window.title = "Ignored Items"
        window.styleMask = [.titled, .closable]
        window.setContentSize(hosting.view.fittingSize)
        window.center()
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.tabbingMode = .disallowed
        mutedItemsWindow = window

        present(window)
    }

    // MARK: - Top processes window

    /// Open (or raise) the Top Processes window. While visible it registers as
    /// a fast-tick consumer so the per-process sample (and the list) refresh
    /// every couple of seconds.
    private func showProcessesWindow() {
        popover.performClose(nil)

        if let existing = processesWindow {
            present(existing)
            return
        }

        let hosting = NSHostingController(rootView: DialogChrome { ProcessesView(
            processes: processes, system: system,
            onShowAllProcesses: { [weak self] in self?.open(.processes) }) })
        let window = NSWindow(contentViewController: hosting)
        window.title = "Top Processes"
        window.styleMask = [.titled, .closable]
        window.setContentSize(hosting.view.fittingSize)
        window.center()
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.tabbingMode = .disallowed
        processesWindow = window

        beginProcessesFastTick()
        present(window)
    }

    /// Wi-Fi / Network Safety — composes encryption / VPN / DNS / ARP / TLS /
    /// exposure / captive-portal checks into one verdict. From the Network screen.
    private func showNetworkSafetyWindow() {
        popover.performClose(nil)
        if let existing = safetyWindow {
            present(existing)
            return
        }
        let hosting = NSHostingController(rootView: DialogChrome { NetworkSafetyView(model: networkSafety, location: locationAuth, trust: networkTrust) })
        let window = NSWindow(contentViewController: hosting)
        window.title = "Network Safety"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.setContentSize(NSSize(width: 500, height: 500))
        window.center()
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.tabbingMode = .disallowed
        safetyWindow = window
        present(window)
    }

    // MARK: - Event detail window

    /// Route a clicked notification back to the window that explains it. An
    /// incident's signature opens its detail — live if still active,
    /// otherwise the historical row from the DB (the condition may well have
    /// resolved by the time the user clicks). The risky-Wi-Fi alert opens
    /// Network Safety instead, since it isn't backed by an incident. Anything
    /// unrecognized (e.g. a "Test notification") is silently ignored.
    private func openFromNotification(_ identifier: String) {
        if identifier == AlertsPage.update { return openUpdate() }
        if let active = engine.activeIncidents.first(where: { $0.signature == identifier }) {
            openEvent(IncidentRecord(active))
            return
        }
        if identifier.hasPrefix("network.safety.") {
            showNetworkSafetyWindow()
            return
        }
        guard let database, let record = try? database.fetchIncident(signature: identifier) else { return }
        openEvent(record)
    }

    private func beginProcessesFastTick() {
        guard !processesWindowConsumingFastTick else { return }
        processesWindowConsumingFastTick = true
        aggregator.addFastConsumer()
    }

    private func endProcessesFastTick() {
        guard processesWindowConsumingFastTick else { return }
        processesWindowConsumingFastTick = false
        aggregator.removeFastConsumer()
    }
}

// MARK: - Popover delegate

extension MenuBarController: NSPopoverDelegate {
    /// Drop the popover's fast-tick consumer and resize observer as soon as
    /// it dismisses, whether by user click-outside (transient) or
    /// programmatically. We don't restart the aggregator loop — the next
    /// slow sleep just resumes at the slower interval.
    func popoverDidClose(_ notification: Notification) {
        endPopoverFastTick()
        removePopoverResizeObserver()
        home.closed()   // the next time starts at the top again
    }
}

// MARK: - Window delegate

extension MenuBarController: NSWindowDelegate {
    /// Drop the retained reference when a window closes so we recreate
    /// a fresh instance on the next open rather than trying to reuse a
    /// torn-down window. Also unwinds the detail window's fast-tick
    /// consumer when that's the one closing.
    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow else { return }
        if closing === pulseWindow {
            leave(router.page)
            // Never leave a test saturating the line with no UI watching it.
            speedTest.cancelAndReset()
            diskModel.windowClosed()   // nor a scan reading the disk
            // Tears the page down, which stops anything it was sampling.
            closing.contentViewController = nil
            pulseWindow = nil
        } else if closing === aboutWindow {
            aboutWindow = nil
        } else if closing === malwareWindow {
            malwareWindow = nil
        } else if closing === mutedItemsWindow {
            mutedItemsWindow = nil
        } else if closing === processesWindow {
            endProcessesFastTick()
            processesWindow = nil
        } else if closing === safetyWindow {
            safetyWindow = nil
        }
        // After the window is actually gone, drop the Dock icon if it was the last.
        DispatchQueue.main.async { [weak self] in self?.syncActivationPolicy() }
    }

    /// A standalone window gaining focus means we have visible UI — ensure the
    /// app is showing a Dock icon so it can always be raised again.
    func windowDidBecomeKey(_ notification: Notification) {
        syncActivationPolicy()
    }

    /// Accessory (menu-bar-only) apps have no Dock icon or ⌘-Tab entry, so a
    /// window buried behind others becomes unreachable. Fix: while any standalone
    /// window is open, run as a regular (`.regular`) app — gaining a Dock icon and
    /// ⌘-Tab entry so the user can always raise it — and revert to `.accessory`
    /// (pure menu-bar) once the last window closes. All managed windows set
    /// `delegate = self`, which is how we detect them.
    ///
    /// `present(_:)` flips to `.regular` itself, up front — it has to happen
    /// before activation for ⌘-Tab ordering — so on the show path this is a
    /// no-op safety net; its real job is dropping the Dock icon on close.
    private func syncActivationPolicy() {
        let hasWindow = NSApp.windows.contains {
            ($0.delegate as? NSObject) === self && $0.isVisible
        }
        let target: NSApplication.ActivationPolicy = hasWindow ? .regular : .accessory
        guard NSApp.activationPolicy() != target else { return }
        NSApp.setActivationPolicy(target)
        // Only activate if we somehow aren't already — an unconditional kick
        // here used to land mid-Space-transition and strand dialogs.
        if target == .regular && !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
    }
}

// MARK: - Dialog chrome

/// Wraps a window's content with a standard bottom bar carrying a "Done"
/// button, so every panel can be dismissed with an obvious click (or ⌘-Return)
/// instead of hunting for the red traffic-light. Closes whichever window is key
/// — i.e. the one hosting this content — so it needs no window reference.
struct DialogChrome<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            content
            Divider()
            HStack {
                Spacer()
                Button("Done") { NSApp.keyWindow?.performClose(nil) }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }
}
