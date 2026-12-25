import AppKit
import Combine
import Foundation

/// What uses the most right now, for the page and the pinned widget. One for
/// both, so they show the same order and the same colors.
@MainActor final class TopModel: ObservableObject {
    /// nil until the first reading is in.
    @Published private(set) var facts: TopFacts?
    /// Nothing was ever read, and macOS did not answer.
    @Published private(set) var failed = false

    private let processes: ProcessCollector, system: SystemCollector, engine: DetectorEngine, net: NetMonitor, defaults: UserDefaults?
    private var order = TopOrder(), colors: TopColors, watching: Set<AnyCancellable> = [], apps: [AppUse] = []
    private static let key = "top.colors"

    init(processes: ProcessCollector, system: SystemCollector, engine: DetectorEngine, net: NetMonitor, defaults: UserDefaults?) {
        self.processes = processes; self.system = system; self.engine = engine; self.net = net; self.defaults = defaults
        colors = TopColors(defaults?.dictionary(forKey: Self.key) as? [String: Int] ?? [:])
        processes.$current.sink { [weak self] s in self?.take(s) }.store(in: &watching)
        processes.$failed.sink { [weak self] f in guard let self else { return }; let v = f && facts == nil; if v != failed { failed = v } }.store(in: &watching)
    }

    private func take(_ s: ProcessSnapshot) {
        guard s.sampled else { return }
        apps = s.apps; if failed { failed = false }
        let before = colors, now = Date()
        var mac = TopFacts.Mac(used: system.current.memoryUsedBytes, total: system.current.memoryTotalBytes, pressure: system.current.memoryPressure, swap: system.current.swapUsedBytes,
                               cores: ProcessInfo.processInfo.activeProcessorCount, apps: NSWorkspace.shared.runningApplications.reduce(0) { $0 + ($1.activationPolicy == .regular ? 1 : 0) })
        var alerts = engine.activeIncidents
        #if DEBUG
        if let f = fake { mac = f.mac; alerts = f.alerts }
        #endif
        let f = TopFacts.make(s, mac: mac, alerts: alerts, order: &order, colors: &colors, net: slot, now: now)
        if f != facts { facts = f }
        if colors != before { defaults?.set(colors.slots, forKey: Self.key) }
    }
    private func slot(_ app: String) -> Int? { net.book.apps[app]?.slot }

    /// An app by its key, also when it is not one of the busiest.
    func app(_ id: String) -> AppUse? { apps.first { $0.id == id } }
    /// Colors for apps shown together somewhere else.
    func colors(for ids: [String]) -> [String: Int] { var c = colors; let out = c.pick(ids, net: slot); if c != colors { colors = c; defaults?.set(c.slots, forKey: Self.key) }; return out }

    func again() { processes.refreshIfNeeded(systemBusy: true, forced: true) }

    #if DEBUG
    var fake: (mac: TopFacts.Mac, alerts: [Incident])?
    func preview(colors c: [String: Int]) { colors = TopColors(c); order = TopOrder(); facts = nil }
    #endif
}

/// Quitting something from Top now.
@MainActor enum TopQuit {
    /// macOS itself, and programs with many copies, are not quit from here.
    static func can(_ a: AppUse) -> Bool {
        guard let pid = a.roots.first else { return false }
        if let r = NSRunningApplication(processIdentifier: pid_t(pid)), r.activationPolicy == .regular { return true }
        return a.roots.count == 1 && !a.asProcInfo.isAppleSystem
    }
    /// false when macOS does not allow it.
    static func end(_ p: ProcInfo) -> Bool {
        // The number may belong to another program by now.
        let now = ProcessPath.resolve(pid: p.pid, fallback: "")
        if !p.path.isEmpty, !now.isEmpty, now != p.path { return true }
        if NSRunningApplication(processIdentifier: pid_t(p.pid))?.terminate() == true { return true }
        return kill(pid_t(p.pid), SIGTERM) == 0 || errno == ESRCH
    }
}
