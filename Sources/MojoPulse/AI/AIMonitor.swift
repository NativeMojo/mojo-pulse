import AIModel
import AppKit
import Combine

/// Watches what the AI tools on this Mac do, all day: who is running, where
/// they connect, and what is new. Nothing here leaves the Mac.
///
/// Reading connections and processes happens on its own queue. Each AI's own
/// record (commands, files) is only read once the person turns that on, and
/// only while the AI page is open.
@MainActor final class AIMonitor: ObservableObject {
    enum Feed: Equatable { case starting, ok, failed(lastGood: Date?) }
    @Published private(set) var snapshot: Snapshot? {
        // Kept through a failed reading, so the map does not rearrange itself.
        didSet { if let s = snapshot, s.watchedSince != nil { lastOnline = Dictionary(grouping: s.lines, by: \.engine).mapValues { Set($0.compactMap(\.via)) } } }
    }
    /// The programs of each AI that used the network at the last good reading.
    private(set) var lastOnline: [String: Set<String>] = [:]
    @Published private(set) var feed: Feed = .starting
    @Published private(set) var records: [String: AIRecord]?
    @Published private(set) var access: Access?
    /// The AIs are being asked how much of their plans is used.
    @Published private(set) var askingPlans = false
    @Published private(set) var seen: [AISeen] = []
    @Published private(set) var oddities: [AIOddity] = []
    @Published private(set) var trafficSlots: [String: Set<Int>] = [:]
    @Published private(set) var localModel: (name: String, memory: UInt64, since: Date?)?
    /// AI websites open in a browser: nil until turned on and read.
    @Published private(set) var browserSites: [String]?
    @Published private(set) var browserDenied = false
    @Published var readsRecords: Bool { didSet { defaults?.set(readsRecords, forKey: Self.recordsKey); if readsRecords { refreshRecords() } else { records = nil } } }
    @Published private(set) var readsBrowserTabs: Bool { didSet { defaults?.set(readsBrowserTabs, forKey: Self.tabsKey) } }

    private static let recordsKey = "ai.readRecords", tabsKey = "ai.readBrowserTabs"
    private let defaults: UserDefaults?, database: Database?
    /// Also feeds the network pages.
    let reader = AIReader()
    private let memory = RecordMemory()
    private var task: Task<Void, Never>?, watchers = 0, goodAt: Date?, triedAt = Date.distantPast
    private var recordsBusy = false, recordsAt = Date.distantPast, accessBusy = false, limitsAt = Date.distantPast, toolsAt = Date.distantPast, day = 0
    private(set) var watchingSince: Date?

    init(database: Database?, defaults: UserDefaults? = .standard) {
        self.database = database; self.defaults = defaults
        readsRecords = defaults?.bool(forKey: Self.recordsKey) ?? false; readsBrowserTabs = defaults?.bool(forKey: Self.tabsKey) ?? false
        seen = (try? database?.aiSeen()) ?? []
        watchingSince = seen.map(\.first).min()
        day = Self.dayNumber(Date()); trafficSlots = (try? database?.aiSlots(day: day)) ?? [:]
        forgetOldSlots()
    }

    func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                await self?.sample()
                // Often while someone is looking, seldom when no one is.
                let wait = self?.watchers ?? 0 > 0 ? 2.0 : 20.0
                try? await Task.sleep(for: .seconds(wait))
            }
        }
    }
    func stop() { task?.cancel(); task = nil; reader.stop() }

    /// The AI page is on screen.
    func pageOpened() { watchers += 1; if watchers == 1 { restart() }; refreshRecords(); refreshAccess() }
    func pageClosed() { watchers = max(0, watchers - 1); if watchers == 0 { reader.watch("ai", false) } }
    private func restart() { reader.watch("ai", true); task?.cancel(); task = nil; start() }
    func tryAgain() { triedAt = .distantPast; if watchers > 0 { restart() } else { task?.cancel(); task = nil; start() } }

    private func sample() async {
        if case .failed = feed, Date().timeIntervalSince(triedAt) > 60 { reader.stop() }
        if !reader.running { triedAt = Date() }
        let (snap, ok, model) = await reader.read(watched: watchers > 0)
        guard !Task.isCancelled else { return }
        if ok { goodAt = Date(); feed = .ok } else { feed = .failed(lastGood: goodAt) }
        localModel = model; snapshot = snap
        remember(snap)
        oddities = AIFacts.oddities(snap.lines, seen: seen, watchingSince: watchingSince)
        // The list of tools is a few small settings files, so it is checked even when no one is looking.
        if Date().timeIntervalSince(toolsAt) > 300 {
            toolsAt = Date()
            for t in await Task.detached(priority: .utility, operation: { AccessReader.tools() }).value { note(.tool, t.usedBy, t.name, t.host ?? "", Date()) }
        }
        // Once at the start, so the menu has an answer when it first opens.
        if limitsAt == .distantPast, hasPlans { refreshAccess(olderThan: 0, always: true) }
        if watchers > 0 {
            if readsRecords, Date().timeIntervalSince(recordsAt) > 5 { refreshRecords() }
            if Date().timeIntervalSince(limitsAt) > 600 { refreshAccess() }
        }
    }

    /// What becomes an alert: a lot sent somewhere new, and tools added in the past day.
    var signal: AISignal {
        let now = Date(), since = watchingSince ?? now
        return AISignal(oddities: oddities, newTools: seen.filter { $0.kind == .tool && !$0.allowed && now.timeIntervalSince($0.first) < 86400 && $0.first.timeIntervalSince(since) > AIFacts.learning }.map { .init(ai: $0.ai, name: $0.name) })
    }

    // MARK: Memory

    private static func dayNumber(_ d: Date) -> Int { let c = Calendar.current.dateComponents([.year, .month, .day], from: d); return c.year! * 10000 + c.month! * 100 + c.day! }

    private func forgetOldSlots() { try? database?.aiPruneSlots(before: Self.dayNumber(Date(timeIntervalSinceNow: -7 * 86400))) }

    private func remember(_ s: Snapshot) {
        let now = Date(); if watchingSince == nil, s.engines.contains(where: \.running) { watchingSince = now }
        for e in s.engines where e.running { note(.ai, e.id, "", "", now) }
        for l in s.lines where l.place.name != "Your network" { note(.place, l.engine, l.place.name, l.via ?? "", l.info.last) }
        let today = Self.dayNumber(now); if today != day { day = today; trafficSlots = [:]; forgetOldSlots() }
        // Working, as far as traffic can tell: more than an idle app's chatter.
        let c = Calendar.current.dateComponents([.hour, .minute], from: now), slot = (c.hour! * 60 + c.minute!) / 5, from = FlowWatcher.minute(now) - c.minute! % 5
        for e in s.engines where e.running && trafficSlots[e.id]?.contains(slot) != true {
            guard s.lines(of: e.id).reduce(0, { $0 + $1.total(since: from).total }) > 200_000 else { continue }
            trafficSlots[e.id, default: []].insert(slot); try? database?.aiAddSlot(day: day, ai: e.id, slot: slot)
        }
    }

    private func note(_ kind: AISeen.Kind, _ ai: String, _ name: String, _ detail: String, _ at: Date) {
        if let i = seen.firstIndex(where: { $0.kind == kind && $0.ai == ai && $0.name == name }) {
            // A minute's precision is plenty, and spares the disk.
            guard at.timeIntervalSince(seen[i].last) > 60 else { return }
            seen[i].last = at; try? database?.aiSave(seen[i])
        } else {
            let s = AISeen(kind: kind, ai: ai, name: name, detail: detail, first: Date(), last: at, allowed: false); seen.append(s); try? database?.aiSave(s)
        }
    }

    /// Follows "Allow" and its undo, wherever it was pressed: an alert, this
    /// page or the list of allowed items. An address is allowed for every AI.
    func allowed(_ signature: String, _ yes: Bool) {
        let p = signature.split(separator: ":", maxSplits: 3).map(String.init); guard p.count == 4, p[0] == "ai" else { return }
        for i in seen.indices where seen[i].name == p[3] && (p[1] == "place" ? seen[i].kind == .place : seen[i].kind == .tool && seen[i].ai == p[2]) {
            seen[i].allowed = yes; try? database?.aiSave(seen[i])
        }
        if yes, p[1] == "place" { oddities.removeAll { $0.place == p[3] } }
    }
    var newToday: [AISeen] { AIFacts.newToday(seen, watchingSince: watchingSince) }
    var isLearning: Bool { watchingSince.map { Date().timeIntervalSince($0) < AIFacts.learning } ?? true }

    // MARK: Records and settings of each AI

    func refreshRecords() {
        guard readsRecords, !recordsBusy, watchers > 0 else { return }
        recordsBusy = true
        Task {
            let r = await Task.detached(priority: .utility) { [memory] in memory.readAll() }.value
            recordsBusy = false; recordsAt = Date(); if readsRecords { records = r }
        }
    }

    /// An AI with a plan that Pulse can read is on this Mac.
    var hasPlans: Bool { snapshot?.engines.contains { AccessReader.withPlans.contains($0.id) } ?? false }
    /// The menu opened: ask again unless the answer is a few minutes old.
    func menuOpened() { if hasPlans, Date().timeIntervalSince(limitsAt) > 300 { refreshAccess(olderThan: 300, always: true) } }

    func refreshAccess(olderThan age: TimeInterval = 600, always: Bool = false) {
        guard !accessBusy, watchers > 0 || always else { return }
        let limits = Date().timeIntervalSince(limitsAt) > age, r = records ?? [:], old = access
        accessBusy = true; askingPlans = limits
        Task {
            var a = await Task.detached(priority: .utility) { AccessReader.read(records: r, askTools: limits) }.value
            if limits { limitsAt = Date() }
            // Asking takes seconds and can fail, so each AI's newest answer is kept, with its age.
            for k in AccessReader.withPlans {
                let before = old?.limits[k]?.map(\.asOf).max() ?? .distantPast, after = a.limits[k]?.map(\.asOf).max() ?? .distantPast
                if before > after { a.limits[k] = old?.limits[k]; a.plans[k] = old?.plans[k] }
            }
            accessBusy = false; askingPlans = false; access = a
            for t in a.tools { note(.tool, t.usedBy, t.name, t.host ?? "", Date()) }
            if readsBrowserTabs, watchers > 0 { await readTabs() }
        }
    }

    // MARK: AI websites

    func turnOnBrowserTabs() {
        readsBrowserTabs = true
        let running = NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier).filter { BrowserTabs.kind(forBundleID: $0) != nil }
        Task {
            await Task.detached { for id in running { _ = BrowserTabs.requestAccess(bundleID: id) } }.value
            await readTabs()
        }
    }
    private func readTabs() async {
        var urls: [String] = [], read = false, denied = false
        for app in NSWorkspace.shared.runningApplications {
            guard let id = app.bundleIdentifier, let kind = BrowserTabs.kind(forBundleID: id) else { continue }
            guard await Task.detached(operation: { BrowserTabs.access(bundleID: id) }).value == .granted else { denied = true; continue }
            read = true; urls += (BrowserTabs.fetch(kind: kind) ?? []).map(\.url)
        }
        browserSites = AIFacts.aiSites(urls); browserDenied = denied && !read
    }

    #if DEBUG
    /// As if Pulse had been watching since then, so new things count as new.
    func preview(since: Date) { watchingSince = since }
    /// Sample data for page previews.
    func preview(snapshot: Snapshot?, feed: Feed, records: [String: AIRecord]?, access: Access? = nil, seen: [AISeen] = [], oddities: [AIOddity] = [], since: Date? = nil, slots: [String: Set<Int>] = [:], model: (String, UInt64, Date?)? = nil) {
        stop(); self.snapshot = snapshot; self.feed = feed; self.records = records; self.access = access; self.seen = seen; self.oddities = oddities; watchingSince = since; trafficSlots = slots
        localModel = model.map { (name: $0.0, memory: $0.1, since: $0.2) }; watchers = -1000
    }
    #endif
}

/// The blocking half of the monitor, on a queue of its own.
final class AIReader: @unchecked Sendable {
    static let quietPoll = 10.0
    private let q = DispatchQueue(label: "pulse.ai.read", qos: .utility)
    private let table: ProcessTable, namer = PlaceNamer(), meter = CPUMeter()
    init() { table = ProcessTable(); watcher = FlowWatcher(table: table) }
    private let watcher: FlowWatcher
    private let lock = NSLock()
    private var started = false, watching: [String: Double] = [:], namedAt = Date.distantPast
    private var poll: Double { lock.withLock { watching.values.min() ?? Self.quietPoll } }
    var running: Bool { lock.withLock { started } }

    /// Someone started or stopped looking. Read as often as the one who wants
    /// it most.
    func watch(_ who: String, _ on: Bool, every seconds: Double = 1) { lock.withLock { watching[who] = on ? seconds : nil }; q.async { [self] in if running { watcher.setPoll(poll) } } }
    func stop() { q.async { [self] in if running { watcher.stop(); lock.withLock { started = false } } } }

    func read(watched: Bool) async -> (Snapshot, ok: Bool, model: (name: String, memory: UInt64, since: Date?)?) {
        await withCheckedContinuation { c in q.async { [self] in
            if !running, (try? watcher.start(poll: poll)) != nil { lock.withLock { started = true }; Thread.sleep(forTimeInterval: 0.6) }
            var reading: FlowWatcher.Reading?
            // A Mac always has some connection open, so silence means the feed is gone.
            if running { let r = watcher.reading(); if Date().timeIntervalSince(r.heardAt) < 60 { reading = r } }
            // Services move between addresses. Only worth following when an AI is in use.
            if Date().timeIntervalSince(namedAt) > 900, !table.families().isEmpty || lock.withLock({ watching["network"] != nil || watching["pin"] != nil }) { namer.lookUpServices(); namedAt = Date() }
            let s = Snapshot.build(table: table, reading: reading, namer: namer, meter: meter, folders: watched)
            var model: (name: String, memory: UInt64, since: Date?)?
            if watched, let o = s.engines.first(where: { $0.id == "ollama" && $0.running }), let m = Self.loadedModel() {
                // Ollama starts a process of its own for each model it loads.
                model = (m.name, m.memory, o.list.filter { $0.own && ProcessTable.arguments($0.id.pid).contains("runner") }.map(\.started).max())
            }
            c.resume(returning: (s, reading != nil, model))
        } }
    }

    /// Every app's traffic, and which apps are running. nil while the feed is silent.
    func traffic() async -> (FlowWatcher.Traffic, [String: pid_t])? {
        await withCheckedContinuation { c in q.async { [self] in
            guard running else { c.resume(returning: nil); return }
            let t = watcher.traffic(); c.resume(returning: Date().timeIntervalSince(t.heardAt) < 60 ? (t, table.runningApps()) : nil)
        } }
    }
    func takeUnsaved() -> ([Int: [TrafficKey: Bytes]], [String: AppSeen]) { watcher.takeUnsaved() }
    func putBack(_ all: [Int: [TrafficKey: Bytes]]) { watcher.putBack(all) }
    func places(_ ips: [String]) -> [String: Place] { Dictionary(uniqueKeysWithValues: ips.map { ($0, namer.place($0)) }) }

    /// Asks Ollama, on this Mac, which model it has loaded.
    private static func loadedModel() -> (name: String, memory: UInt64)? {
        var answer: Data?; let done = DispatchSemaphore(value: 0)
        var r = URLRequest(url: URL(string: "http://127.0.0.1:11434/api/ps")!); r.timeoutInterval = 1
        URLSession.shared.dataTask(with: r) { d, _, _ in answer = d; done.signal() }.resume()
        _ = done.wait(timeout: .now() + 1.5)
        return answer.flatMap(parseModel)
    }
    static func parseModel(_ d: Data) -> (name: String, memory: UInt64)? {
        guard let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let m = (j["models"] as? [[String: Any]])?.first, let n = m["name"] as? String else { return nil }
        return (n.split(separator: ":").first.map(String.init) ?? n, (m["size"] as? NSNumber)?.uint64Value ?? 0)
    }
}
