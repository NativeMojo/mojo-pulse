import Darwin
import Foundation

/// One address, reached by one process. The bytes are for the past hour.
public struct Contact: Sendable, Equatable {
    public var address: String, port: Int, process: ProcID?, bytes = Bytes(), connections = 0, open = 0, first: Date, last: Date
    public init(address: String, port: Int = 443, process: ProcID? = nil, bytes: Bytes = Bytes(), connections: Int = 1, open: Int = 0, first: Date = Date(), last: Date = Date()) {
        self.address = address; self.port = port; self.process = process; self.bytes = bytes; self.connections = connections; self.open = open; self.first = first; self.last = last
    }
}

/// An AI, or a program it started, reaching one named place.
public struct Line: Sendable, Identifiable {
    public var contacts: [Contact] = []
    public var open: Int { contacts.reduce(0) { $0 + $1.open } }
    public var engine: String, via: String?, place: Place
    public var minutes: [Int: Bytes] = [:], addresses: [String] = [], info: RouteInfo
    /// The newest seconds, for what moves right now.
    public var seconds: [Int: Bytes] = [:]
    public var id: String { "\(engine)|\(via ?? "")|\(place.name)" }
    public var total: Bytes { minutes.values.reduce(Bytes(), +) }
    public func total(since m: Int) -> Bytes { minutes.reduce(Bytes()) { $1.key >= m ? $0 + $1.value : $0 } }
    public init(engine: String, via: String?, place: Place, minutes: [Int: Bytes] = [:], seconds: [Int: Bytes] = [:], addresses: [String] = [], info: RouteInfo, contacts: [Contact] = []) {
        self.seconds = seconds
        self.engine = engine; self.via = via; self.place = place; self.minutes = minutes; self.addresses = addresses; self.info = info; self.contacts = contacts
    }
}

public struct Incoming: Sendable, Hashable { public let engine: String, via: String?, port: Int, from: String, thisMac: Bool
    public var connections: Int
    /// What came in and what was answered, by minute and by second.
    public var minutes: [Int: Bytes] = [:], seconds: [Int: Bytes] = [:]
    public init(engine: String, via: String?, port: Int, from: String, thisMac: Bool, connections: Int = 1) { self.engine = engine; self.via = via; self.port = port; self.from = from; self.thisMac = thisMac; self.connections = connections } }

/// One running process that belongs to an AI.
public struct AIProcess: Sendable, Identifiable, Equatable {
    public var id: ProcID, name: String, path: String, chain: [String]
    /// Part of the AI itself, and not something it started.
    public var own: Bool
    /// A small part of macOS that runs for any app. It says nothing about the AI.
    public var helper: Bool
    public var memory: UInt64
    /// 1 is one core kept busy. nil until it has been read twice.
    public var cpu: Double?
    /// Where it is working. Only read while someone is looking.
    public var folder: String?
    public var started: Date { Date(timeIntervalSince1970: Double(id.start) / 1e6) }
    public init(id: ProcID, name: String, path: String = "", chain: [String] = [], own: Bool = false, helper: Bool = false, memory: UInt64 = 0, cpu: Double? = nil, folder: String? = nil) {
        self.id = id; self.name = name; self.path = path; self.chain = chain; self.own = own; self.helper = helper; self.memory = memory; self.cpu = cpu; self.folder = folder
    }
    static func isHelper(_ path: String) -> Bool { path.hasPrefix("/System/") || path.contains(".xpc/") || path.contains(".appex/") }
}

/// Works out how busy each process is from its running total, which needs two
/// readings a moment apart.
public final class CPUMeter: @unchecked Sendable {
    private var last: [ProcID: UInt64] = [:], at: UInt64 = 0, shares: [ProcID: Double] = [:]
    public init() {}
    /// The total for each process, in nanoseconds, against `now` on the same clock.
    /// `wall` is the time of day in microseconds, to tell a new process from one missed before.
    public func read(_ totals: [ProcID: UInt64], now: UInt64, wall: UInt64) -> [ProcID: Double] {
        // Two readings too close together say little, so the last answer stands.
        if at > 0, now >= at, now - at <= 200_000_000 { return shares.filter { totals[$0.key] != nil } }
        defer { last = totals; at = now }
        // A long sleep says nothing.
        guard at > 0, now > at, now - at < 120_000_000_000 else { shares = [:]; return [:] }
        let span = Double(now - at), from = wall &- (now - at) / 1000
        var out: [ProcID: Double] = [:]
        for (id, t) in totals {
            if let old = last[id] { out[id] = t > old ? Double(t - old) / span : 0 }
            // Started since the last reading, so all of its time falls in between.
            else if id.start >= from { out[id] = Double(t) / span }
        }
        shares = out; return out
    }
    private static let base: (UInt64, UInt64) = { var b = mach_timebase_info(); mach_timebase_info(&b); return (UInt64(b.numer), UInt64(max(1, b.denom))) }()
    static func nanoseconds(_ ticks: UInt64) -> UInt64 { UInt64(Double(ticks) * Double(base.0) / Double(base.1)) }
    static var now: UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }
}

public struct AIState: Sendable, Identifiable {
    public var id: String, name: String, app: Bool, commandLine: Bool
    public var running = false, processes = 0, memory: UInt64 = 0
    /// Programs it started → how many are running.
    public var programs: [String: Int] = [:]
    public var list: [AIProcess] = []
    /// Everything it runs, together. 1 is one core kept busy.
    public var cpu: Double?
    public init(id: String, name: String, app: Bool, commandLine: Bool, running: Bool = false, processes: Int = 0, memory: UInt64 = 0, programs: [String: Int] = [:], list: [AIProcess] = [], cpu: Double? = nil) {
        self.id = id; self.name = name; self.app = app; self.commandLine = commandLine; self.running = running; self.processes = processes; self.memory = memory; self.programs = programs; self.list = list; self.cpu = cpu
    }
}

/// What the AI tools on this Mac are doing, at one moment, with the past hour.
public struct Snapshot: Sendable {
    public var taken = Date()
    /// Seconds before this one are complete.
    public var upTo = Int(Date().timeIntervalSince1970)
    public var engines: [AIState] = [], lines: [Line] = [], incoming: [Incoming] = [], ports: [OpenPort] = []
    /// How far back `lines` goes. nil when connections could not be read.
    public var watchedSince: Date?
    public init() {}

    public func lines(of engine: String) -> [Line] { lines.filter { $0.engine == engine } }

    public static func build(table: ProcessTable, reading: FlowWatcher.Reading?, namer: PlaceNamer, meter: CPUMeter? = nil, folders: Bool = false) -> Snapshot {
        var s = Snapshot(), busy: [ProcID: UInt64] = [:]; table.refresh()
        for i in Engine.installed() { s.engines.append(AIState(id: i.engine.id, name: i.engine.name, app: i.app, commandLine: i.commandLine)) }
        for (id, ps) in table.families() {
            if !s.engines.contains(where: { $0.id == id }) { s.engines.append(AIState(id: id, name: Engine.named(id)?.name ?? id, app: ps.contains { $0.1.surface == .app }, commandLine: ps.contains { $0.1.surface == .commandLine })) }
            let k = s.engines.firstIndex { $0.id == id }!
            s.engines[k].running = true; s.engines[k].processes = ps.count
            for (p, o) in ps {
                var x = AIProcess(id: ProcID(pid: p.pid, start: p.start), name: p.name, path: p.path, chain: o.chain, own: o.tie == .itself, helper: o.tie != .itself && AIProcess.isHelper(p.path))
                if x.own || x.helper {} else { s.engines[k].programs[p.name, default: 0] += 1 }
                var ru = rusage_info_v4()
                let r = withUnsafeMutablePointer(to: &ru) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(p.pid, RUSAGE_INFO_V4, $0) } }
                if r == 0 { x.memory = ru.ri_phys_footprint; s.engines[k].memory += x.memory; busy[x.id] = CPUMeter.nanoseconds(ru.ri_user_time + ru.ri_system_time) }
                if folders { x.folder = ProcessTable.folder(p.pid) }
                s.engines[k].list.append(x)
            }
        }
        if let used = meter?.read(busy, now: CPUMeter.now, wall: UInt64(Date().timeIntervalSince1970 * 1e6)), !used.isEmpty {
            for k in s.engines.indices {
                for i in s.engines[k].list.indices { s.engines[k].list[i].cpu = used[s.engines[k].list[i].id] }
                if s.engines[k].running { s.engines[k].cpu = s.engines[k].list.reduce(0) { $0 + ($1.cpu ?? 0) } }
            }
        }
        if let reading {
            s.upTo = Int(reading.at.timeIntervalSince1970)
            s.watchedSince = max(reading.startedAt, Date().addingTimeInterval(-Double(FlowWatcher.keptMinutes) * 60))
            namer.lookUpReverse(Set(reading.routes.keys.filter { !$0.loopback && !PlaceNamer.isPrivate($0.remote) }.map(\.remote)))
            (s.lines, s.incoming) = group(reading, name: namer.place)
            s.ports = reading.ports.sorted { ($0.engine, $0.port) < ($1.engine, $1.port) }
        }
        let used = Dictionary(grouping: s.lines, by: \.engine).mapValues { $0.reduce(0) { $0 + $1.total.total } }
        s.engines.sort { ($0.running ? 1 : 0, used[$0.id] ?? 0, $0.processes, $1.name) > ($1.running ? 1 : 0, used[$1.id] ?? 0, $1.processes, $0.name) }
        return s
    }

    /// Addresses become places, and the hour's bytes follow them.
    static func group(_ r: FlowWatcher.Reading, name: (String) -> Place) -> ([Line], [Incoming]) {
        var lines: [String: Line] = [:], ids: [Route: String] = [:], inc: [Incoming: Int] = [:], came: [Route: Incoming] = [:], comes: [Incoming: (m: [Int: Bytes], s: [Int: Bytes])] = [:], sums: [Route: Bytes] = [:]
        for all in r.minutes.values { for (route, b) in all { sums[route, default: Bytes()].add(b) } }
        for (route, info) in r.routes {
            if let port = route.incomingPort { let i = Incoming(engine: route.engine, via: route.via, port: port, from: route.peer ?? (route.loopback ? "A program" : route.remote), thisMac: route.loopback, connections: 0); inc[i, default: 0] += info.connections; came[route] = i; continue }
            if route.loopback { continue }
            var l = Line(engine: route.engine, via: route.via, place: name(route.remote), info: info)
            ids[route] = l.id
            if let old = lines[l.id] {
                l = old; l.info.connections += info.connections; l.info.first = min(l.info.first, info.first)
                if info.last > old.info.last { l.info.last = info.last; l.info.pid = info.pid; l.info.path = info.path; l.info.chain = info.chain; l.info.commandLine = info.commandLine }
            }
            if !l.addresses.contains(route.remote) { l.addresses.append(route.remote) }
            l.contacts.append(Contact(address: route.remote, port: route.port, process: route.process, bytes: sums[route] ?? Bytes(), connections: info.connections, open: r.open[route] ?? 0, first: info.first, last: r.open[route] == nil ? info.last : Date()))
            lines[l.id] = l
        }
        for (m, all) in r.minutes { for (route, b) in all { if let id = ids[route] { lines[id]?.minutes[m, default: Bytes()].add(b) } else if let i = came[route] { comes[i, default: ([:], [:])].m[m, default: Bytes()].add(b) } } }
        for (t, all) in r.seconds { for (route, b) in all { if let id = ids[route] { lines[id]?.seconds[t, default: Bytes()].add(b) } else if let i = came[route] { comes[i, default: ([:], [:])].s[t, default: Bytes()].add(b) } } }
        return (lines.values.filter { $0.total.total > 0 }.sorted { ($0.total.total, $1.id) > ($1.total.total, $0.id) }, inc.map { k, n in var i = k; i.connections = n; i.minutes = comes[k]?.m ?? [:]; i.seconds = comes[k]?.s ?? [:]; return i }.sorted { ($0.thisMac ? 1 : 0, $0.port, $0.from) < ($1.thisMac ? 1 : 0, $1.port, $1.from) })
    }
}
