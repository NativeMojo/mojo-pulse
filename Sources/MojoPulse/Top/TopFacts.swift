import AIModel
import Foundation

/// Everything one app runs, added up: the app, its helpers, and what it started.
struct AppUse: Sendable, Equatable, Identifiable {
    /// The same from one start and one update to the next, and the same as on
    /// the network pages.
    let id: String
    var name: String
    /// The program file of the app itself.
    var path: String
    /// Percent of one core, and bytes.
    var cpu: Double, memory: UInt64
    var count: Int
    /// The programs at the top of its families. The first one is the app itself.
    var roots: [Int]

    /// What the page about one program opens with.
    var asProcInfo: ProcInfo { ProcInfo(pid: roots.first ?? 0, name: name, path: path, cpuPercent: cpu, memoryBytes: memory) }

    /// Adds up the families. `behind` is the app a helper of macOS works for:
    /// Safari's web pages run next to Safari, not under it.
    static func gather(_ procs: [ProcInfo], roots: [Int: Int], behind: (Int) -> Int = { $0 }) -> [AppUse] {
        let byPID = Dictionary(procs.map { ($0.pid, $0) }) { a, _ in a }
        var families: [Int: (cpu: Double, memory: UInt64, count: Int)] = [:]
        for p in procs { let r = roots[p.pid] ?? p.pid; var f = families[r] ?? (0, 0, 0); f.cpu += p.cpuPercent; f.memory += p.memoryBytes; f.count += 1; families[r] = f }
        var out: [String: AppUse] = [:]
        for (pid, f) in families.sorted(by: { $0.key < $1.key }) {
            guard let root = byPID[pid] else { continue }
            var app = root, own = true
            if root.path.hasPrefix("/System/"), root.path.contains(".xpc/") {
                let b = behind(pid), top = roots[b] ?? b
                if top != pid, let a = byPID[top] { app = a; own = false }
            }
            let id = AppID.of(path: app.path, process: app.name)
            var use = out[id.key] ?? AppUse(id: id.key, name: TopWords.name(id.name), path: app.path, cpu: 0, memory: 0, count: 0, roots: [])
            use.cpu += f.cpu; use.memory += f.memory; use.count += f.count
            if own, use.roots.first.map({ byPID[$0]?.path != app.path }) ?? true { use.roots.insert(pid, at: 0); use.path = app.path } else { use.roots.append(pid) }
            out[id.key] = use
        }
        return Array(out.values)
    }
}

/// Which apps to show, and in what order. Both change as little as they can, so
/// nothing jumps under the pointer.
struct TopOrder: Equatable, Sendable {
    static let top = 5
    private var rows: [String] = [], byCPU: Set<String> = [], byMemory: Set<String> = []

    struct Pick: Equatable, Sendable { var app: AppUse, inCPU: Bool, inMemory: Bool }

    /// The five that use the most of each, in one list.
    mutating func take(_ apps: [AppUse]) -> [Pick] {
        func five(_ last: Set<String>, _ v: (AppUse) -> Double, extra: Double) -> Set<String> {
            // One that is shown stays until another is clearly bigger.
            func score(_ a: AppUse) -> Double { v(a) * (last.contains(a.id) ? 1.15 : 1) + (last.contains(a.id) ? extra : 0) }
            return Set(apps.filter { v($0) > 0 }.map { ($0.id, score($0)) }.sorted { ($0.1, $1.0) > ($1.1, $0.0) }.prefix(Self.top).map(\.0))
        }
        byCPU = five(byCPU, { $0.cpu }, extra: 1); byMemory = five(byMemory, { Double($0.memory) }, extra: 0)
        let shown = byCPU.union(byMemory), by = Dictionary(uniqueKeysWithValues: apps.filter { shown.contains($0.id) }.map { ($0.id, $0) })
        var list = rows.filter { by[$0] != nil }
        for id in shown.subtracting(list).sorted(by: { (by[$0]!.cpu, $1) > (by[$1]!.cpu, $0) }) {
            list.insert(id, at: list.firstIndex { by[$0]!.cpu < by[id]!.cpu } ?? list.count)
        }
        // Two neighbors trade places only when the difference is easy to see.
        for _ in list.indices { for i in list.indices.dropLast() where by[list[i + 1]]!.cpu > by[list[i]]!.cpu * 1.15 + 3 { list.swapAt(i, i + 1) } }
        rows = list
        return list.map { Pick(app: by[$0]!, inCPU: byCPU.contains($0), inMemory: byMemory.contains($0)) }
    }
}

/// One color per app, the same one every time and on every page.
struct TopColors: Equatable, Sendable {
    /// The network pages' five first.
    static let many = 10
    /// The most recently used last.
    private(set) var kept: [String] = [], slots: [String: Int] = [:]

    init(_ saved: [String: Int] = [:]) { slots = saved.filter { (0..<Self.many).contains($0.value) }; kept = slots.keys.sorted() }

    /// Two apps shown together never share a color. `net` is the color the
    /// network pages gave an app.
    mutating func pick(_ apps: [String], net: (String) -> Int?) -> [String: Int] {
        var out: [String: Int] = [:], taken: Set<Int> = []
        func give(_ a: String, _ s: Int?) { if out[a] == nil, let s, taken.insert(s).inserted { out[a] = s } }
        for a in apps { give(a, net(a)) }
        for a in apps { give(a, slots[a]) }
        for a in apps where out[a] == nil {
            // The network pages' colors go last: one of their apps may turn up.
            let free = (Array(5..<Self.many) + Array(0..<5)).filter { !taken.contains($0) }
            give(a, free.first { s in !slots.values.contains(s) } ?? free.min { last($0) < last($1) })
        }
        for a in apps { if let s = out[a] { slots[a] = s; kept.removeAll { $0 == a }; kept.append(a) } }
        while kept.count > 40 { slots[kept.removeFirst()] = nil }
        return out
    }
    private func last(_ slot: Int) -> Int { kept.lastIndex { slots[$0] == slot } ?? -1 }
}

/// What uses the most right now, ready to draw.
struct TopFacts: Equatable, Sendable {
    struct Row: Equatable, Sendable, Identifiable {
        var app: AppUse, inCPU = true, inMemory = true, slot: Int?, stuck = false
        var id: String { app.id }
    }
    /// One app that keeps a core busy and nothing asked it to.
    struct Stuck: Equatable, Sendable { var app: String, name: String, since: Date, signature: String }
    struct Mac: Equatable, Sendable { var used: UInt64 = 0, total: UInt64 = 0, pressure = MemoryPressure.normal, swap: UInt64 = 0, cores = 1, apps = 0 }

    var rows: [Row] = [], mac = Mac(), processes = 0
    /// Of everything running, in percent of one core.
    var cpu = 0.0
    var stuck: Stuck?
    var at = Date.distantPast

    var share: Double { min(1, cpu / 100 / Double(max(1, mac.cores))) }
    var free: UInt64 { mac.total > mac.used ? mac.total - mac.used : 0 }
    /// What the apps in the list leave over.
    var otherCPU: Double { max(0, cpu - rows.reduce(0) { $0 + $1.app.cpu }) }
    var otherMemory: UInt64 { let s = rows.reduce(UInt64(0)) { $0 + $1.app.memory }; return mac.used > s ? mac.used - s : 0 }

    /// The five with the most CPU, for the widget. A stuck one is always there.
    var busiest: [Row] { Array((rows.filter(\.stuck) + rows.filter { $0.inCPU && !$0.stuck } + rows.filter { !$0.inCPU && !$0.stuck }).prefix(TopOrder.top)) }

    struct Slice: Equatable, Sendable { enum Kind: Equatable, Sendable { case app(String), other, free }; var kind: Kind, from: Double, to: Double
        var mid: Double { (from + to) / 2 } }
    /// The parts of a ring, as parts of one turn from the top.
    static func slices(_ parts: [(Slice.Kind, Double)]) -> [Slice] {
        let sum = parts.reduce(0) { $0 + max(0, $1.1) }; guard sum > 0 else { return [] }
        var at = 0.0
        return parts.map { k, v in let d = max(0, v) / sum; defer { at += d }; return Slice(kind: k, from: at, to: at + d) }
    }
    var cpuRing: [Slice] {
        let mine = rows.filter(\.inCPU)
        return Self.slices(mine.map { (.app($0.id), $0.app.cpu) } + [(.other, cpu - mine.reduce(0) { $0 + $1.app.cpu })])
    }
    var memoryRing: [Slice] {
        let mine = rows.filter(\.inMemory), sum = mine.reduce(0) { $0 + Double($1.app.memory) }
        return Self.slices(mine.map { (.app($0.id), Double($0.app.memory)) } + [(.other, Double(mac.used) - sum), (.free, Double(free))])
    }

    /// An alert Pulse shows already, that looks like a program gone wrong and
    /// not like work: about one core, for a while, started by nobody.
    static func stuck(_ alerts: [Incident], apps: [AppUse], now: Date) -> Stuck? {
        alerts.filter { $0.isActive && $0.templateKey == "cpu.runaway" && $0.context[Incident.ContextKey.quiet] == nil && $0.context["launchedBy"] == nil && now.timeIntervalSince($0.startedAt) >= 5 * 60 }
            .sorted { $0.startedAt < $1.startedAt }
            .lazy.compactMap { i -> Stuck? in
                guard let path = i.context["appPath"], let pct = i.context["pct"].flatMap(Double.init), pct <= 130 else { return nil }
                let id = AppID.of(path: path, process: i.context["name"] ?? "")
                guard let app = apps.first(where: { $0.id == id.key }) else { return nil }
                return Stuck(app: app.id, name: app.name, since: i.startedAt, signature: i.signature)
            }.first
    }

    static func make(_ s: ProcessSnapshot, mac: Mac, alerts: [Incident], order: inout TopOrder, colors: inout TopColors, net: (String) -> Int?, now: Date) -> TopFacts {
        let picks = order.take(s.apps), stuck = stuck(alerts, apps: picks.map(\.app), now: now), slot = colors.pick(picks.map(\.app.id), net: net)
        return TopFacts(rows: picks.map { Row(app: $0.app, inCPU: $0.inCPU, inMemory: $0.inMemory, slot: slot[$0.app.id], stuck: stuck?.app == $0.app.id) }, mac: mac, processes: s.count ?? 0, cpu: s.totalCPUPercent, stuck: stuck, at: s.sampledAt ?? now)
    }
}

/// Words for Top now, Earlier and the pinned widgets.
enum TopWords {
    /// Some apps have a file name nobody uses.
    static func name(_ n: String) -> String { ["zoom.us": "Zoom", "com.apple.WebKit.WebContent": "Web pages in apps"][n] ?? n }

    /// "1.4", "6": how many cores, short.
    static func cores(_ v: Double) -> String { v >= 9.95 || abs(v - v.rounded()) < 0.05 ? "\(Int(v.rounded()))" : String(format: "%.1f", v) }

    static func size(_ b: UInt64) -> String { let g = Double(b) / 1_073_741_824; return g >= 0.95 ? String(format: "%.1f GB", g) : String(format: "%.0f MB", Double(b) / 1_048_576) }
    static func whole(_ b: UInt64) -> String { let g = Double(b) / 1_073_741_824; return g >= 9.95 || abs(g - g.rounded()) < 0.05 ? "\(Int(g.rounded())) GB" : String(format: "%.1f GB", g) }

    static func subtitle(_ f: TopFacts?, failed: Bool) -> String { f.map { ProcessText.count(apps: $0.mac.apps, processes: $0.processes) } ?? (failed ? "Not read" : "Reading running apps") }

    struct Verdict: Equatable { var title: String, text: String, warns = false }

    static func verdict(_ f: TopFacts) -> Verdict {
        if let s = f.stuck { return Verdict(title: "\(s.name) seems stuck", text: "It has kept one core busy for \(AlertWords.span(f.at.timeIntervalSince(s.since))).", warns: true) }
        let cores = f.mac.cores
        let room = f.mac.pressure == .critical ? "Your Mac is short of memory." : f.share >= 0.85 ? "Your Mac is working as hard as it can."
            : f.mac.pressure == .warn ? "Memory is getting tight." : f.share >= 0.6 ? "Your Mac is busy, but has some room." : "Your Mac has plenty to spare."
        guard let top = f.rows.max(by: { $0.app.cpu < $1.app.cpu }), top.app.cpu >= 5 else { return Verdict(title: "Nothing is working hard right now", text: room) }
        let v = top.app.cpu / 100
        return Verdict(title: "\(top.app.name) uses the most right now", text: "\(v < 0.95 ? "\(max(1, Int((v * 10).rounded())) * 10)% of one" : "\(TopWords.cores(v)) of your \(cores)") \(v < 0.95 || cores == 1 ? "core" : "cores"). \(room)")
    }

    static func facts(_ f: TopFacts) -> [String] {
        [f.mac.pressure == .normal ? "No memory pressure" : f.mac.pressure == .warn ? "Some memory pressure" : "High memory pressure",
         f.mac.swap < 1_048_576 ? "No swap in use" : "\(size(f.mac.swap)) of swap in use", "\(f.processes.formatted()) \(f.processes == 1 ? "process" : "processes")"]
    }

    static let foot = "CPU is a share of one core, so a busy app can pass 100%. Click an app to see its parts."
}
