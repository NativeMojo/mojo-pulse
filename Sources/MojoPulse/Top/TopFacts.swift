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

/// Which apps to show, and in what order: one list by CPU, one by memory, and
/// one of both for the widget. They change as little as they can, so nothing
/// jumps from one reading to the next.
struct TopOrder: Equatable, Sendable {
    /// So many have a slice of a ring and a color.
    static let top = 5
    /// More than the highest window has room for.
    static let many = 40
    private var rows: [String] = [], cpu: [String] = [], memory: [String] = []

    struct Pick: Equatable, Sendable { var app: AppUse, inCPU: Bool, inMemory: Bool }
    struct Lists: Equatable, Sendable { var both: [Pick], cpu: [AppUse], memory: [AppUse] }

    mutating func take(_ apps: [AppUse]) -> Lists {
        let c = Self.settle(apps, after: cpu, by: 1.1, extra: 0.5) { $0.cpu }, m = Self.settle(apps, after: memory, by: 1.02, extra: 0) { Double($0.memory) }
        cpu = c.map(\.id); memory = m.map(\.id)
        let byCPU = Set(cpu.prefix(Self.top)), byMemory = Set(memory.prefix(Self.top)), shown = byCPU.union(byMemory), by = Dictionary(uniqueKeysWithValues: apps.filter { shown.contains($0.id) }.map { ($0.id, $0) })
        var list = rows.filter { by[$0] != nil }
        for id in shown.subtracting(list).sorted(by: { (by[$0]!.cpu, $1) > (by[$1]!.cpu, $0) }) {
            list.insert(id, at: list.firstIndex { by[$0]!.cpu < by[id]!.cpu } ?? list.count)
        }
        // Two neighbors trade places only when the difference is easy to see.
        for _ in list.indices { for i in list.indices.dropLast() where by[list[i + 1]]!.cpu > by[list[i]]!.cpu * 1.15 + 3 { list.swapAt(i, i + 1) } }
        rows = list
        return Lists(both: list.map { Pick(app: by[$0]!, inCPU: byCPU.contains($0), inMemory: byMemory.contains($0)) }, cpu: c, memory: m)
    }

    /// The biggest first. One that was above another stays there until the other
    /// is clearly bigger: CPU goes up and down all the time, memory hardly does.
    static func settle(_ apps: [AppUse], after last: [String], by much: Double, extra: Double, _ v: (AppUse) -> Double) -> [AppUse] {
        let big = apps.map { (app: $0, v: v($0)) }.filter { $0.v > 0 }.sorted { ($0.v, $1.app.id) > ($1.v, $0.app.id) }.prefix(many + 20), place = Dictionary(uniqueKeysWithValues: last.enumerated().map { ($1, $0) })
        var list = big.filter { place[$0.app.id] != nil }.sorted { place[$0.app.id]! < place[$1.app.id]! }
        for n in big where place[n.app.id] == nil { list.insert(n, at: list.firstIndex { $0.v < n.v } ?? list.count) }
        for j in list.indices.dropFirst() { let n = list[j]; if let i = list[..<j].firstIndex(where: { n.v > $0.v * much + extra }) { list.remove(at: j); list.insert(n, at: i) } }
        return list.prefix(many).map(\.app)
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

    /// The top five of CPU and of memory in one list, for the widget, with the color of each.
    var rows: [Row] = [], mac = Mac(), processes = 0
    /// Everything that uses some, the most first.
    var byCPU: [AppUse] = [], byMemory: [AppUse] = []
    /// Of everything running, in percent of one core.
    var cpu = 0.0
    var stuck: Stuck?
    var at = Date.distantPast

    var share: Double { min(1, cpu / 100 / Double(max(1, mac.cores))) }
    var free: UInt64 { mac.total > mac.used ? mac.total - mac.used : 0 }

    /// The page's two halves: a ring with its list.
    enum Side: CaseIterable, Sendable { case cpu, memory }
    func list(_ s: Side) -> [AppUse] { s == .cpu ? byCPU : byMemory }
    static func amount(_ a: AppUse, _ s: Side) -> Double { s == .cpu ? a.cpu : Double(a.memory) }
    /// What the first `n` of a list leave over.
    func other(_ s: Side, after n: Int) -> Double { max(0, (s == .cpu ? cpu : Double(mac.used)) - list(s).prefix(n).reduce(0) { $0 + Self.amount($1, s) }) }
    /// The top five of a list, everything else, and for memory what is free.
    func ring(_ s: Side) -> [Slice] {
        Self.slices(list(s).prefix(TopOrder.top).map { (.app($0.id), Self.amount($0, s)) } + [(.other, other(s, after: TopOrder.top))] + (s == .memory ? [(.free, Double(free))] : []))
    }
    func row(_ id: String) -> Row? { rows.first { $0.id == id } }

    /// The new numbers in the order of `old`: while someone points at an app,
    /// nothing moves away from the pointer.
    func holding(_ old: TopFacts) -> TopFacts {
        // One that uses nothing now keeps its place too, or all below it would move up.
        func keep(_ new: [AppUse], _ last: [AppUse], _ rest: (AppUse) -> AppUse) -> [AppUse] {
            let by = Dictionary(uniqueKeysWithValues: new.map { ($0.id, $0) }), had = Set(last.map(\.id)); return last.map { by[$0.id] ?? rest($0) } + new.filter { !had.contains($0.id) }
        }
        let cpu = Dictionary(uniqueKeysWithValues: byCPU.map { ($0.id, $0) }), memory = Dictionary(uniqueKeysWithValues: byMemory.map { ($0.id, $0) })
        var f = self
        f.byCPU = keep(byCPU, old.byCPU) { a in var a = memory[a.id] ?? a; if memory[a.id] == nil { a.cpu = 0 }; return a }
        f.byMemory = keep(byMemory, old.byMemory) { cpu[$0.id] ?? $0 }
        f.rows += old.rows.filter { row($0.id) == nil }; return f
    }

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
        let lists = order.take(s.apps), picks = lists.both, stuck = stuck(alerts, apps: picks.map(\.app), now: now), slot = colors.pick(picks.map(\.app.id), net: net)
        return TopFacts(rows: picks.map { Row(app: $0.app, inCPU: $0.inCPU, inMemory: $0.inMemory, slot: slot[$0.app.id], stuck: stuck?.app == $0.app.id) }, mac: mac, processes: s.count ?? 0, byCPU: lists.cpu, byMemory: lists.memory, cpu: s.totalCPUPercent, stuck: stuck, at: s.sampledAt ?? now)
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
        let c = f.byCPU.first, m = f.byMemory.first, most = m.map { "\($0.name) uses the most memory." } ?? "", tight = m.map { "\($0.name) uses the most of it: \(size($0.memory))." } ?? ""
        let both = c.map { c in m.map { c.id == $0.id ? "\(c.name) uses the most CPU and the most memory." : "\(c.name) uses the most CPU, \($0.name) the most memory." } ?? "\(c.name) uses the most CPU." } ?? most
        if f.mac.pressure == .critical { return Verdict(title: "Your Mac is short of memory", text: tight, warns: true) }
        if f.share >= 0.85 { return Verdict(title: "Your Mac is working as hard as it can", text: c.flatMap { $0.cpu >= 95 && f.mac.cores > 1 ? "\($0.name) uses \(cores($0.cpu / 100)) of your \(f.mac.cores) cores." : nil } ?? both) }
        if f.mac.pressure == .warn { return Verdict(title: "Memory is getting tight", text: tight, warns: true) }
        if f.share >= 0.6 { return Verdict(title: "Your Mac is busy, but has some room", text: both) }
        return (f.byCPU.map(\.cpu).max() ?? 0) < 5 ? Verdict(title: "Nothing is working hard right now", text: most) : Verdict(title: "Your Mac has plenty to spare", text: both)
    }

    /// Under the CPU ring, which shows only what is in use.
    static func shown(_ f: TopFacts) -> String { let p = Int((f.share * 100).rounded()); return p == 0 ? "Almost nothing is in use" : "The ring shows the \(p)% in use" }
    /// Under the memory ring. In a small window there is one line for both.
    static func memory(_ f: TopFacts, short: Bool) -> [String] {
        let p = f.mac.pressure == .normal ? "No memory pressure" : f.mac.pressure == .warn ? "Some memory pressure" : "High memory pressure", none = f.mac.swap < 1_048_576
        return short ? [none ? p : "\(p), \(size(f.mac.swap)) of swap"] : [p, none ? "No swap in use" : "\(size(f.mac.swap)) of swap in use"]
    }
    static func amount(_ v: Double, _ s: TopFacts.Side) -> String { s == .cpu ? (v < 0.5 ? "0%" : Fmt.cpu(v)) : size(UInt64(max(0, v))) }

    static let foot = "CPU is a share of one core, so a busy app can pass 100%. Click an app to see its parts."
}
