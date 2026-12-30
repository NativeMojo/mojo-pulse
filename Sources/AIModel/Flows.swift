import Darwin
import Foundation

public struct Bytes: Sendable, Hashable {
    public var rx: UInt64 = 0, tx: UInt64 = 0
    public init(rx: UInt64 = 0, tx: UInt64 = 0) { self.rx = rx; self.tx = tx }
    public static func + (a: Bytes, b: Bytes) -> Bytes { Bytes(rx: a.rx + b.rx, tx: a.tx + b.tx) }
    public mutating func add(_ b: Bytes) { rx += b.rx; tx += b.tx }
    public var total: UInt64 { rx + tx }
}

/// One process, even after its number is used again.
public struct ProcID: Hashable, Sendable { public let pid: pid_t, start: UInt64
    public init(pid: pid_t, start: UInt64) { self.pid = pid; self.start = start } }

/// One way data moves: an AI, the program it went through, and the far end.
public struct Route: Hashable, Sendable {
    public let engine: String
    /// The program that made the connection, when it is not the AI itself.
    public let via: String?
    public let remote: String
    public let loopback: Bool
    /// Set when something connected TO this program: the port it came in on.
    public let incomingPort: Int?
    /// For incoming connections, the program that connected.
    public let peer: String?
    /// The port at the far end, and the exact process. Both are dropped from
    /// old routes when there are very many.
    public let port: Int, process: ProcID?
    public init(engine: String, via: String?, remote: String, loopback: Bool = false, incomingPort: Int? = nil, peer: String? = nil, port: Int = 0, process: ProcID? = nil) {
        self.engine = engine; self.via = via; self.remote = remote; self.loopback = loopback; self.incomingPort = incomingPort; self.peer = peer; self.port = port; self.process = process
    }
    var folded: Route { Route(engine: engine, via: via, remote: remote, loopback: loopback, incomingPort: incomingPort, peer: peer) }
}

public struct RouteInfo: Sendable {
    public var pid: pid_t, process: String, path: String, chain: [String], commandLine: Bool
    public var first: Date, last: Date, connections = 0
    public init(pid: pid_t = 0, process: String, path: String = "", chain: [String] = [], commandLine: Bool = true, first: Date = Date(), last: Date = Date(), connections: Int = 0) {
        self.pid = pid; self.process = process; self.path = path; self.chain = chain; self.commandLine = commandLine; self.first = first; self.last = last; self.connections = connections
    }
}

public struct OpenPort: Sendable, Hashable { public let engine: String, program: String, port: Int, thisMacOnly: Bool
    public init(engine: String, program: String, port: Int, thisMacOnly: Bool) { self.engine = engine; self.program = program; self.port = port; self.thisMacOnly = thisMacOnly } }

/// Every connection on this Mac, as it opens and closes, with final byte
/// counts. This is the feed `nettop` is built on. It needs no admin rights,
/// and because it reports a connection when it ends, one that lasts a
/// fraction of a second is counted like any other.
///
/// It keeps one hour, by minute and route, so it can run all day.
public final class FlowWatcher: @unchecked Sendable {
    private typealias Ptr = UnsafeMutableRawPointer
    private typealias Added = @convention(block) (Ptr?, Ptr?) -> Void
    private typealias Dict = @convention(block) (CFDictionary?) -> Void
    private typealias Done = @convention(block) () -> Void
    nonisolated(unsafe) private static let lib = dlopen("/System/Library/PrivateFrameworks/NetworkStatistics.framework/NetworkStatistics", RTLD_NOW)
    private static func sym<T>(_ n: String, _ t: T.Type) -> T? { dlsym(lib, n).map { unsafeBitCast($0, to: T.self) } }

    private struct Flow {
        let pid: pid_t, start: UInt64, process: String, path: String, owner: Owner?, opened = Date()
        var local = "", localPort = 0, remote = "", remotePort = 0
        var listening = false, loopback = false
        var rx: UInt64 = 0, tx: UInt64 = 0, baseRx: UInt64 = 0, baseTx: UInt64 = 0
        var route: Route?
        /// When its counters were last read.
        var readAt = Date()
        let app: AppID; var link = "", key: TrafficKey? = nil, since: Date? = nil, udp = false, old = false, vpn = false, lister: pid_t = 0
    }

    public static let keptMinutes = 60, keptSeconds = 20
    /// A busy Mac can start thousands of short programs an hour. Past this
    /// many, the oldest finished ones are counted together.
    static let keptRoutes = 4000
    private let table: ProcessTable
    private let q = DispatchQueue(label: "pulse.ai.flows", qos: .utility)
    private var mgr: Ptr?, timer: DispatchSourceTimer?, askAll: (() -> Void)?
    /// The live feed, or the list that fills in what the feed leaves out.
    private enum Source: Hashable { case feed(Ptr), list(String) }
    private var live: [Source: Flow] = [:]
    private var list: SystemList?, lists = 0, totals: [pid_t: Bytes] = [:], missed: [Source: Int] = [:]
    /// Connections and programs the feed does report.
    private var known: [String: Date] = [:], inFeed: Set<pid_t> = [], carriers: [String: Bool] = [:]
    private var listening: Set<String> = [], loopOwner: [Int: (name: String, engine: String?)] = [:]
    private var minutes: [Int: [Route: Bytes]] = [:], seconds: [Int: [Route: Bytes]] = [:], routes: [Route: RouteInfo] = [:]
    private var startedAt = Date(), heardAt = Date.distantPast, prunedAt = 0
    private var ledger = TrafficLedger(), links: [UInt32: String] = [:]

    public init(table: ProcessTable) { self.table = table }

    public func start(poll: Double) throws {
        guard let create = Self.sym("NStatManagerCreate", (@convention(c) (CFAllocator?, DispatchQueue, @escaping Added) -> Ptr?).self),
              let tcp = Self.sym("NStatManagerAddAllTCP", (@convention(c) (Ptr) -> Int32).self),
              let udp = Self.sym("NStatManagerAddAllUDP", (@convention(c) (Ptr) -> Int32).self),
              let onDesc = Self.sym("NStatSourceSetDescriptionBlock", (@convention(c) (Ptr, @escaping Dict) -> Void).self),
              let onGone = Self.sym("NStatSourceSetRemovedBlock", (@convention(c) (Ptr, @escaping Done) -> Void).self),
              // "Update" brings the amounts along. Asking for descriptions alone lists
              // an open connection but repeats the amount from when it was first seen.
              let ask = Self.sym("NStatSourceQueryUpdate", (@convention(c) (Ptr) -> Void).self),
              let all = Self.sym("NStatManagerQueryAllSourcesUpdate", (@convention(c) (Ptr, Done?) -> Void).self)
        else { throw Failure.missing }
        table.refresh()
        let m = create(nil, q) { [weak self] src, _ in
            guard let self, let src else { return }
            onDesc(src) { [weak self] d in self?.describe(src, d as? [String: Any] ?? [:]) }
            onGone(src) { [weak self] in self?.end(.feed(src)) }
            ask(src)
        }
        guard let m else { throw Failure.refused }
        q.sync { mgr = m; startedAt = Date(); heardAt = Date(); askAll = { all(m, nil) } }
        _ = tcp(m); _ = udp(m)
        setPoll(poll)
    }

    public enum Failure: Error { case missing, refused }

    /// How often byte counts are refreshed. Opens and closes always arrive at once.
    public func setPoll(_ seconds: Double) {
        q.async { [self] in
            timer?.cancel(); guard mgr != nil else { return }
            let t = DispatchSource.makeTimerSource(queue: q); t.schedule(deadline: .now(), repeating: seconds, leeway: .milliseconds(Int(seconds * 100)))
            t.setEventHandler { [weak self] in self?.askAll?() }; t.resume(); timer = t
            if list == nil { list = SystemList(on: q) { [weak self] in self?.add($0) } }; list?.run(every: max(2, min(5, seconds.rounded(.up))))
        }
    }

    public func stop() {
        var m: Ptr?
        q.sync { timer?.cancel(); timer = nil; askAll = nil; m = mgr; mgr = nil; live = [:]; listening = []; loopOwner = [:]; list?.stop(); list = nil; known = [:]; totals = [:]; missed = [:]; inFeed = []; lists = 0 }
        if let m, let destroy = Self.sym("NStatManagerDestroy", (@convention(c) (Ptr) -> Void).self) { destroy(m) }
    }

    private func end(_ src: Source) {
        guard let f = live.removeValue(forKey: src) else { return }
        if f.listening { listening.remove("\(f.pid):\(f.localPort)") }
        if f.loopback { loopOwner[f.localPort] = nil }
        if let r = f.route { routes[r]?.last = Date() }
    }

    /// What is known about one connection at one moment, from either source.
    private struct Facts { var rx: UInt64, tx: UInt64, local: (String, Int)?, remote: (String, Int)?, listening: Bool, loopback: Bool, link: UInt32 = 0, linkName = "" }
    private func flow(_ pid: pid_t, _ name: String, kernel: Bool = false) -> Flow {
        let hit = kernel ? nil : table.owner(of: pid)
        // Of a system service only its file can be asked for, not its details.
        let path = hit?.0.path ?? (kernel ? "" : ProcessTable.path(pid) ?? ""), called = hit?.0.name ?? ProcessTable.tidy(path.isEmpty ? name : path)
        var f = Flow(pid: pid, start: hit?.0.start ?? 0, process: called, path: path, owner: hit?.1, app: kernel ? .kernel : table.app(path: path, process: called))
        if let v = carriers[f.path] { f.vpn = v } else { if carriers.count > 500 { carriers = [:] }; f.vpn = SystemList.carriesVPN(f.path); carriers[f.path] = f.vpn }
        return f
    }

    private func describe(_ src: Ptr, _ d: [String: Any]) {
        heardAt = Date()
        let rx = (d["rxBytes"] as? NSNumber)?.uint64Value ?? 0, tx = (d["txBytes"] as? NSNumber)?.uint64Value ?? 0, at = Source.feed(src)
        // `epid` is who the traffic is for when a system helper carries it.
        // It is often 0, which means "nobody else": the process itself.
        let carrier: pid_t = (d["processID"] as? NSNumber)?.int32Value ?? 0
        if live[at] == nil {
            let behalf: pid_t = (d["epid"] as? NSNumber)?.int32Value ?? 0
            let pid = behalf > 0 ? behalf : carrier, kernel = pid == 0 && d["processName"] as? String == "kernel_task"
            guard pid > 0 || kernel else { return }
            var f = flow(pid, d["processName"] as? String ?? "?", kernel: kernel)
            f.udp = d["provider"] as? String == "UDP"; f.since = Self.started(d["startAbsoluteTime"])
            // Anything already open counts from now on, not from when it opened.
            f.old = f.since.map { $0 < startedAt } ?? (Date().timeIntervalSince(startedAt) < 0.8)
            live[at] = f; if carrier > 0 { inFeed.insert(carrier) }
        }
        let n = Facts(rx: rx, tx: tx, local: Self.address(d["localAddress"]), remote: Self.address(d["remoteAddress"]), listening: d["TCPState"] as? String == "Listen",
                      loopback: (d["ifLoopback"] as? NSNumber)?.boolValue ?? false, link: (d["interface"] as? NSNumber)?.uint32Value ?? 0)
        take(at, n)
        // The other source must leave this one alone, also for a while after it closed.
        if let f = live[at], f.localPort > 0 { known[SystemList.id(udp: f.udp, localPort: f.localPort, remote: f.remote, remotePort: f.remotePort, pid: carrier)] = Date() }
    }

    /// A list from macOS's own tool. Only what the feed leaves out is used.
    func add(_ l: SystemList.List) {
        lists += 1; let first = lists <= 2, now = Date(); var moved: [pid_t: Bytes] = [:], here: Set<Source> = []
        known = known.filter { now.timeIntervalSince($0.value) < 180 }
        func program(_ pid: pid_t, _ name: String) -> Flow { var f = flow(name.hasPrefix("com.apple.WebK") ? table.behind(pid) : pid, name); f.lister = pid; return f }
        for r in l.rows.sorted(by: { $0.listening && !$1.listening }) {
            let at = Source.list(r.line)
            guard known[r.id] == nil else { live[at] = nil; continue }
            here.insert(at); missed[at] = nil
            if live[at] == nil {
                var f = program(r.pid, r.process); f.udp = r.udp; f.old = first; live[at] = f
            }
            guard let was = live[at] else { continue }
            take(at, Facts(rx: r.rx, tx: r.tx, local: (r.local, r.localPort), remote: r.remote.isEmpty ? nil : (r.remote, r.remotePort), listening: r.listening, loopback: false, linkName: r.link))
            if let f = live[at] { moved[r.pid, default: Bytes()].add(Bytes(rx: f.rx - was.rx, tx: f.tx - was.tx)) }
        }
        // What a connection moved after the last list and before it closed is
        // only in its program's total.
        let gone = live.filter { if case .list = $0.key { return !here.contains($0.key) }; return false }
        for (pid, t) in l.totals where !first && !inFeed.contains(pid) {
            guard let old = totals[pid], t.rx >= old.rx, t.tx >= old.tx else { continue }; let m = moved[pid] ?? Bytes()
            let left = Bytes(rx: t.rx - old.rx > m.rx ? t.rx - old.rx - m.rx : 0, tx: t.tx - old.tx > m.tx ? t.tx - old.tx - m.tx : 0)
            guard left.total > 0 else { continue }
            if let (at, f) = gone.filter({ $0.value.lister == pid && missed[$0.key] == nil }).max(by: { $0.value.rx + $0.value.tx < $1.value.rx + $1.value.tx }) {
                take(at, Facts(rx: f.rx + left.rx, tx: f.tx + left.tx, local: nil, remote: nil, listening: f.listening, loopback: false))
            } else {
                // Opened and closed between two lists: how much is known, where is not.
                let f = program(pid, l.rows.first { $0.pid == pid }?.process ?? "?"); if f.vpn { continue }; know(f)
                ledger.add(TrafficKey(app: f.app.key, remote: "", port: 0, link: live.values.first { $0.lister == pid && !$0.link.isEmpty }?.link ?? ""), left, at: now)
            }
        }
        totals = l.totals
        // One list can miss a connection that is still there.
        for (at, _) in gone { missed[at, default: 0] += 1; if missed[at]! >= 2 { missed[at] = nil; end(at) } }
    }

    private func take(_ src: Source, _ n: Facts) {
        let rx = n.rx, tx = n.tx, now = Date()
        guard var f = live[src] else { return }
        let gap = now.timeIntervalSince(f.readAt); f.readAt = now
        if let a = n.local { (f.local, f.localPort) = a }
        if let a = n.remote { (f.remote, f.remotePort) = a }
        if f.old, f.rx + f.tx == 0, rx + tx > 0 { f.baseRx = rx; f.baseTx = tx; f.old = false }
        f.listening = n.listening
        f.loopback = n.loopback || Self.isLoopback(f.remote)
        if f.listening { listening.insert("\(f.pid):\(f.localPort)") }
        if f.loopback, !f.listening { loopOwner[f.localPort] = (f.process, f.owner?.engine) }
        let up = tx > f.tx ? tx - max(f.tx, f.baseTx) : 0, down = rx > f.rx ? rx - max(f.rx, f.baseRx) : 0
        f.rx = max(rx, f.rx); f.tx = max(tx, f.tx)
        if f.link.isEmpty { f.link = n.link > 0 ? name(of: n.link) : n.linkName }
        // Calls and games send to many addresses from one open door, and macOS
        // does not say which. The amounts still count.
        let many = f.udp && (f.remotePort == 0 || f.remote.isEmpty) && ![0, 53, 67, 68, 137, 138, 1900, 5353].contains(f.localPort)
        if f.vpn { live[src] = f; return }
        if many, !f.loopback, up + down > 0 {
            if f.key == nil { f.key = TrafficKey(app: f.app.key, remote: "", port: 0, link: f.link); know(f) }
            if let k = f.key { ledger.add(k, Bytes(rx: down, tx: up), at: Date()) }
        } else if !f.listening, !f.loopback, f.remotePort > 0, !f.remote.isEmpty, !Self.isEveryone(f.remote) {
            if f.key == nil || f.key?.link != f.link {
                let incoming = listening.contains("\(f.pid):\(f.localPort)")
                f.key = TrafficKey(app: f.app.key, remote: Self.plain(f.remote), port: incoming ? f.localPort : f.remotePort, link: f.link, incoming: incoming)
                know(f)
            }
            if up + down > 0, let k = f.key { ledger.add(k, Bytes(rx: down, tx: up), at: Date()) }
        }
        if let o = f.owner, !f.listening, f.remotePort > 0, !f.remote.isEmpty {
            if f.route == nil {
                let incoming = listening.contains("\(f.pid):\(f.localPort)"), other = f.loopback ? loopOwner[f.remotePort] : nil
                // An app's web view fetches through a helper from macOS. That is the app itself.
                let via = o.tie == .itself || f.process.hasPrefix("com.apple.WebKit") ? nil : f.process
                // The other end of a local connection can be described a moment later.
                if !(incoming && f.loopback && other == nil && Date().timeIntervalSince(f.opened) < 3) {
                    let r = Route(engine: o.engine, via: via, remote: f.remote, loopback: f.loopback, incomingPort: incoming ? f.localPort : nil, peer: incoming ? other?.name : nil, port: incoming || f.loopback ? 0 : f.remotePort, process: ProcID(pid: f.pid, start: f.start))
                    // Parts of one AI talking to each other are not news.
                    if !(f.loopback && other?.engine == o.engine) {
                        f.route = r
                        routes[r, default: RouteInfo(pid: f.pid, process: f.process, path: f.path, chain: o.chain, commandLine: o.surface == .commandLine)].connections += 1
                    }
                }
            }
            if let r = f.route {
                routes[r]?.last = Date(); routes[r]?.pid = f.pid
                if up + down > 0 {
                    let b = Bytes(rx: down, tx: up); minutes[Self.minute(now), default: [:]][r, default: Bytes()].add(b)
                    for (s, part) in Self.spread(b, over: gap, to: now) { seconds[s, default: [:]][r, default: Bytes()].add(part) }
                    if seconds.count > Self.keptSeconds { let from = Int(now.timeIntervalSince1970) - Self.keptSeconds; seconds = seconds.filter { $0.key > from } }
                }
            }
        }
        live[src] = f
        prune()
    }

    /// The seconds an amount belongs to. While nobody looks, counters are read
    /// seldom, and then all that came since is not one burst: it is shared out
    /// over the time in between.
    static func spread(_ b: Bytes, over gap: TimeInterval, to now: Date) -> [(Int, Bytes)] {
        let s = Int(now.timeIntervalSince1970), n = UInt64(max(1, gap.rounded(.up))); guard gap > 5 else { return [(s, b)] }
        let part = Bytes(rx: b.rx / n, tx: b.tx / n); return part.total == 0 ? [] : (0..<Int(min(n, UInt64(keptSeconds)))).map { (s - $0, part) }
    }

    private func prune() {
        let now = Self.minute(Date()); guard now != prunedAt else { return }; prunedAt = now
        minutes = minutes.filter { $0.key > now - Self.keptMinutes }
        let used = Set(live.values.compactMap(\.route)), old = Date().addingTimeInterval(-Double(Self.keptMinutes) * 60)
        routes = routes.filter { used.contains($0.key) || $0.value.last > old }
        if routes.count > Self.keptRoutes { Self.fold(&routes, &minutes, keep: used, to: Self.keptRoutes / 2) }
    }

    /// Joins the oldest finished routes that differ only in port and process.
    /// Every byte stays counted.
    static func fold(_ routes: inout [Route: RouteInfo], _ minutes: inout [Int: [Route: Bytes]], keep: Set<Route>, to limit: Int) {
        let old = routes.filter { !keep.contains($0.key) && $0.key != $0.key.folded }.sorted { $0.value.last < $1.value.last }.prefix(max(0, routes.count - limit))
        guard !old.isEmpty else { return }; let gone = Set(old.map(\.key))
        for (r, i) in old {
            routes[r] = nil; var x = routes[r.folded] ?? i
            if routes[r.folded] != nil { x.connections += i.connections; x.first = min(x.first, i.first); if i.last > x.last { x.last = i.last; x.pid = i.pid; x.path = i.path; x.chain = i.chain } }
            routes[r.folded] = x
        }
        for (m, all) in minutes where all.keys.contains(where: gone.contains) {
            var next: [Route: Bytes] = [:]; for (r, b) in all { next[gone.contains(r) ? r.folded : r, default: Bytes()].add(b) }; minutes[m] = next
        }
    }

    public struct Reading: Sendable {
        public var minutes: [Int: [Route: Bytes]] = [:], routes: [Route: RouteInfo] = [:], ports: Set<OpenPort> = [], startedAt = Date(), heardAt = Date()
        /// Connections that are open at this moment.
        public var open: [Route: Int] = [:]
        /// The newest seconds, and when they were read: the last one is still filling up.
        public var seconds: [Int: [Route: Bytes]] = [:], at = Date()
        public init() {}
    }
    public func reading() -> Reading {
        q.sync {
            var r = Reading(); r.minutes = minutes; r.routes = routes; r.seconds = seconds; r.startedAt = startedAt; r.heardAt = heardAt; r.at = Date()
            for f in live.values { if let x = f.route { r.open[x, default: 0] += 1 } }
            for f in live.values where f.listening { if let e = f.owner?.engine { r.ports.insert(OpenPort(engine: e, program: f.process, port: f.localPort, thisMacOnly: Self.isLoopback(f.local))) } }
            return r
        }
    }

    /// What every app on this Mac is doing, not only the AI tools.
    public func traffic() -> Traffic {
        q.sync {
            var t = Traffic(); t.seconds = ledger.seconds; t.minutes = ledger.minutes; t.apps = ledger.apps; t.startedAt = startedAt; t.heardAt = heardAt; t.taken = Date()
            for f in live.values { if let k = f.key { t.open.append(OpenConnection(key: k, process: f.process, pid: f.pid, opened: f.since ?? f.opened, bytes: Bytes(rx: f.rx, tx: f.tx), udp: f.udp)) } }
            return t
        }
    }
    /// Everything counted since the last time this was asked, in ten-minute steps.
    public func takeUnsaved() -> ([Int: [TrafficKey: Bytes]], [String: AppSeen]) { q.sync { (ledger.takeUnsaved(), ledger.apps) } }
    public func putBack(_ all: [Int: [TrafficKey: Bytes]]) { q.sync { ledger.putBack(all) } }

    private func know(_ f: Flow) {
        guard ledger.apps[f.app.key]?.pid != f.pid else { return }
        ledger.know(AppSeen(id: f.app, path: f.path, pid: f.pid, startedBy: f.path.contains(".app/") ? nil : table.starter(of: f.pid)))
    }
    private func name(of i: UInt32) -> String {
        if let n = links[i] { return n }
        var b = [CChar](repeating: 0, count: Int(IF_NAMESIZE)); let n = if_indextoname(i, &b).map { String(cString: $0) } ?? ""
        links[i] = n; if links.count > 200 { links = [:] }; return n
    }
    private static let base: (Double, Double) = { var b = mach_timebase_info(); mach_timebase_info(&b); return (Double(b.numer), Double(max(1, b.denom))) }()
    private static func started(_ any: Any?) -> Date? {
        guard let t = (any as? NSNumber)?.uint64Value, t > 0 else { return nil }; let now = mach_absolute_time()
        return t <= now ? Date(timeIntervalSinceNow: -Double(now - t) * base.0 / base.1 / 1e9) : nil
    }

    /// The feed has this connection. For tests.
    func know(_ id: String) { known[id] = Date() }
    /// What a connection from one port moved so far. For tests.
    func moved(from port: Int) -> UInt64 { q.sync { live.values.filter { $0.localPort == port }.map { $0.rx + $0.tx }.max() ?? 0 } }

    public static func minute(_ d: Date) -> Int { Int(d.timeIntervalSince1970 / 60) }
    /// Messages to every device nearby, which is how devices find each other.
    static func isEveryone(_ a: String) -> Bool { a.hasPrefix("ff0") || a.hasPrefix("ff1") || a == "255.255.255.255" || a.split(separator: ".").first.flatMap { UInt8($0) }.map { 224...239 ~= $0 } ?? false }
    static func isLoopback(_ a: String) -> Bool { a.hasPrefix("127.") || a == "::1" || a.hasPrefix("::ffff:127.") }

    /// `sockaddr` bytes → (address, port).
    static func address(_ any: Any?) -> (String, Int)? {
        guard let data = any as? Data, data.count >= 16 else { return nil }
        return data.withUnsafeBytes { raw -> (String, Int)? in
            let family = Int32(raw[1]); var out = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
            let port = Int(raw[2]) << 8 | Int(raw[3])
            if family == AF_INET { inet_ntop(AF_INET, raw.baseAddress! + 4, &out, socklen_t(out.count)); return (String(cString: out), port) }
            if family == AF_INET6, data.count >= 28 { inet_ntop(AF_INET6, raw.baseAddress! + 8, &out, socklen_t(out.count)); return (String(cString: out), port) }
            return nil
        }
    }
}
