import AppKit
import Combine
import Foundation

/// The numbers behind Top network. Reads only while it is on the screen.
@MainActor final class NetPinModel: ObservableObject {
    @Published private(set) var facts: NetPinFacts?
    @Published private(set) var failed = false
    /// Bytes a second, down and up, for the past minute.
    @Published private(set) var past: [Moment] = []
    struct Moment: Equatable, Sendable { var at: Date, down: Double, up: Double }

    private let net: NetMonitor, wifi: WiFiCollector, info: NetworkInfo, sentinel: NetworkSentinel, engine: DetectorEngine, top: TopModel
    private var watching: Set<AnyCancellable> = [], since: Date?

    init(net: NetMonitor, wifi: WiFiCollector, info: NetworkInfo, sentinel: NetworkSentinel, engine: DetectorEngine, top: TopModel) {
        self.net = net; self.wifi = wifi; self.info = info; self.sentinel = sentinel; self.engine = engine; self.top = top
    }

    var on = false {
        didSet {
            guard on != oldValue else { return }
            watching = []; net.pin(on)
            guard on else { return }
            net.$live.receive(on: DispatchQueue.main).sink { [weak self] l in MainActor.assumeIsolated { self?.take(l) } }.store(in: &watching)
            net.$feed.receive(on: DispatchQueue.main).sink { [weak self] f in MainActor.assumeIsolated { guard let self else { return }; let v = if case .failed = f { true } else { false }; if v != self.failed { self.failed = v } } }.store(in: &watching)
        }
    }

    private func take(_ live: NetLive?) {
        guard let live else { return }
        var f = NetPinFacts.make(now: live.now(), recent: live.past(3), before: facts?.rows.map(\.id) ?? [], name: net.book.name, odd: net.odd, place: net.book.place, offline: offline())
        let colors = top.colors(for: f.rows.map(\.id)); for i in f.rows.indices { f.rows[i].slot = colors[f.rows[i].id] }
        if f != facts { facts = f }
        past = past.filter { live.taken.timeIntervalSince($0.at) < 62 && $0.at < live.taken } + [Moment(at: live.taken, down: Double(f.down), up: Double(f.up))]
    }

    /// Connected to a network that leads nowhere, or not connected at all.
    private func offline() -> NetPinFacts.Trouble? {
        let w = wifi.current, wired = !w.onWiFi && (w.cable || info.localIP != nil), link = w.onWiFi || wired
        guard sentinel.quality.state == .offline || !link else { since = nil; return nil }
        let known = engine.activeIncidents.filter { $0.templateKey == "network.offline" || $0.templateKey == "network.degraded" }.map(\.startedAt).min()
        if since == nil { since = Date() }
        return .offline(since: known ?? since, link: w.onWiFi ? "Your Wi-Fi is on." : wired ? "Your cable is connected." : "Your Mac is not connected to a network.")
    }

    #if DEBUG
    func preview(_ f: NetPinFacts?, past p: [Moment] = [], failed: Bool = false) { facts = f; past = p; self.failed = failed }
    #endif
}

/// What the views of one widget need to know about how it is shown.
@MainActor final class PinLook: ObservableObject {
    @Published var over = false
    @Published var strip = false
    init(strip: Bool = false, over: Bool = false) { self.strip = strip; self.over = over }
}

/// What can be done from a widget.
@MainActor struct PinActs {
    var unpin: () -> Void = {}, turn: () -> Void = {}, open: () -> Void = {}, options: () -> Void = {}
    var app: (String) -> Void = { _ in }, test: () -> Void = {}
}

/// "Pin to screen", on the pages and in the menu, and what is pinned now.
@MainActor final class PinCenter: ObservableObject {
    @Published private(set) var states: [PinKind: PinState]
    let network: NetPinModel, top: TopModel
    /// Opens the Pulse window on a page.
    var openPage: (PulsePage, @escaping (PulseRouter) -> Void) -> Void = { _, _ in }

    private let processes: ProcessCollector, net: NetMonitor, speed: SpeedTestEngine, defaults: UserDefaults?
    private var windows: [PinKind: PinWindow] = [:], started = false, away = Away(), watching: [NSObjectProtocol] = []
    /// Nobody is looking at this Mac.
    private struct Away { var locked = false, asleep = false, otherUser = false; var any: Bool { locked || asleep || otherUser } }

    init(processes: ProcessCollector, net: NetMonitor, speed: SpeedTestEngine, network: NetPinModel, top: TopModel, defaults: UserDefaults?) {
        self.processes = processes; self.net = net; self.speed = speed; self.network = network; self.top = top; self.defaults = defaults
        states = Dictionary(uniqueKeysWithValues: PinKind.allCases.map { k in (k, defaults?.data(forKey: Self.key(k)).flatMap { try? JSONDecoder().decode(PinState.self, from: $0) } ?? PinState()) })
    }
    private static func key(_ k: PinKind) -> String { "pin.\(k.rawValue)" }

    func isOn(_ k: PinKind) -> Bool { states[k]?.on ?? false }
    func set(_ k: PinKind, _ change: (inout PinState) -> Void) {
        var s = states[k] ?? PinState(); change(&s); guard s != states[k] else { return }
        states[k] = s; save(k); show(k)
    }
    private func save(_ k: PinKind) { if let d = states[k].flatMap({ try? JSONEncoder().encode($0) }) { defaults?.set(d, forKey: Self.key(k)) } }
    func turn(_ k: PinKind) { set(k) { $0.on.toggle() } }

    /// Puts back what was pinned when Pulse last ran.
    func start() {
        guard !started else { return }; started = true
        func on(_ c: NotificationCenter, _ n: Notification.Name, _ act: @escaping @MainActor (PinCenter) -> Void) {
            watching.append(c.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { if let self { act(self); self.read() } } })
        }
        let w = NSWorkspace.shared.notificationCenter, d = DistributedNotificationCenter.default()
        on(d, .init("com.apple.screenIsLocked")) { $0.away.locked = true }; on(d, .init("com.apple.screenIsUnlocked")) { $0.away.locked = false }
        on(w, NSWorkspace.screensDidSleepNotification) { $0.away.asleep = true }; on(w, NSWorkspace.screensDidWakeNotification) { $0.away.asleep = false }
        on(w, NSWorkspace.sessionDidResignActiveNotification) { $0.away.otherUser = true }; on(w, NSWorkspace.sessionDidBecomeActiveNotification) { $0.away.otherUser = false }
        on(.default, NSApplication.didChangeScreenParametersNotification) { c in c.windows.values.forEach { $0.place() } }
        for k in PinKind.allCases { show(k) }
    }

    private func show(_ k: PinKind) {
        guard started, var s = states[k] else { return }
        if s.on {
            // The first place is kept like any other, so nothing moves by itself.
            if s.spot == nil { s.spot = Self.firstSpot(beside: firstOther(k)); states[k] = s; save(k) }
            let w = windows[k] ?? PinWindow(k, center: self); windows[k] = w; w.take(s)
        } else { windows.removeValue(forKey: k)?.close() }
        read()
    }
    /// Only reads what somebody can see.
    func read() {
        let p = !away.any && windows[.processes]?.isSeen == true, n = !away.any && windows[.network]?.isSeen == true
        if processes.pinned != p { processes.pinned = p; if p { processes.refreshIfNeeded(systemBusy: false, forced: true) } }
        network.on = n
    }

    #if DEBUG
    func window(_ k: PinKind) -> PinWindow? { windows[k] }
    #endif

    /// The place and height of the other one, when that is on the screen.
    private func firstOther(_ k: PinKind) -> (spot: PinSpot, height: Double)? {
        guard let o = PinKind.allCases.first(where: { $0 != k }), let w = windows[o], let p = states[o]?.spot else { return nil }
        return (p, Double(w.size.height))
    }
    /// The top right corner, or below the other one when that is there.
    static func firstSpot(beside o: (spot: PinSpot, height: Double)?) -> PinSpot {
        var p = PinSpot(); guard let o, o.spot.right == p.right, o.spot.bottom == p.bottom, o.spot.screen == p.screen, o.spot.x < p.x + 282, o.spot.y < p.y + 270 else { return p }
        p.y = o.spot.y + o.height + 22; return p
    }

    func acts(_ k: PinKind) -> PinActs {
        PinActs(unpin: { [weak self] in self?.set(k) { $0.on = false } }, turn: { [weak self] in self?.set(k) { $0.strip.toggle() } }, open: { [weak self] in self?.open(k) },
                options: { [weak self] in self?.windows[k]?.showOptions() },
                app: { [weak self] id in self?.open(k, app: id) },
                test: { [weak self] in self?.openPage(.network) { $0.overview = OverviewWhere(tab: .test) }; self?.speed.run() })
    }
    private func open(_ k: PinKind, app: String? = nil) {
        switch k {
        case .processes: openPage(.processes) { $0.inspect = nil; $0.top = TopWhere(app: app) }
        case .network:
            let pid = app.flatMap { a in a.hasSuffix(".app") ? net.running[a] : nil }, one = pid.flatMap { NetOpener.process($0, net.book.apps[app ?? ""]) }, name = app.map(net.book.name) ?? ""
            openPage(.activity) { r in
                r.net = NetWhere()
                if let one { r.inspect = one } else if let app { r.net.app = app; r.net.appName = name }
            }
        }
    }
}
