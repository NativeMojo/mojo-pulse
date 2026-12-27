import AIModel
import AppKit
import Combine
import SystemConfiguration

/// What every app is doing on the network now, and over the past hour.
struct NetLive: Equatable, Sendable {
    var taken = Date(), started = Date()
    /// Bytes a second, over the past few seconds.
    var rates: [TrafficKey: Bytes] = [:]
    /// The past hour by minute, oldest first. The last one is this minute.
    var minutes: [[TrafficKey: Bytes]] = Array(repeating: [:], count: 60)
    var open: [OpenConnection] = []
    var ways: [String: NetWay] = [:]

    init() {}
    init(_ t: FlowWatcher.Traffic, ways: [String: NetWay]) {
        taken = t.taken; started = t.startedAt; rates = t.rates().filter { $0.value.total > 0 }; open = t.open; self.ways = ways
        let now = FlowWatcher.minute(t.taken); for (m, all) in t.minutes where now - m < 60 && m <= now { minutes[59 - now + m] = all }
    }

    func way(_ k: TrafficKey) -> NetWay { NetLinks.way(k.link, to: k.remote, ways) }
    func uses(_ all: [TrafficKey: Bytes], per seconds: UInt64 = 1) -> [NetUse] {
        struct Key: Hashable { let app: String, remote: String, way: NetWay }
        var out: [Key: NetUse] = [:]
        for (k, b) in all { let w = way(k), key = Key(app: k.app, remote: k.remote, way: w); out[key, default: NetUse(app: k.app, remote: k.remote, way: w, port: k.port, incoming: k.incoming)].bytes.add(b) }
        return out.values.map { var u = $0; u.bytes = Bytes(rx: u.bytes.rx / seconds, tx: u.bytes.tx / seconds); return u }
    }
    /// Bytes a second now, or in one minute of the past hour.
    func now(_ minute: Int? = nil) -> [NetUse] { minute.map { uses(minutes[$0], per: 60) } ?? uses(rates) }
    /// Everything since a number of minutes ago.
    func past(_ n: Int) -> [NetUse] { var all: [TrafficKey: Bytes] = [:]; for m in minutes.suffix(n) { for (k, b) in m { all[k, default: Bytes()].add(b) } }; return uses(all) }
}

/// Which network each way out of this Mac belongs to.
enum NetLinks {
    static func way(_ link: String, to remote: String, _ ways: [String: NetWay]) -> NetWay {
        let w = ways[link] ?? (isTunnel(link) ? NetWay(kind: .local, name: "") : NetWay(kind: .direct, name: link.hasPrefix("en") ? "Ethernet" : "Internet"))
        // A private address reached through a VPN is at the other end of the VPN.
        if w.kind == .vpn, !remote.hasPrefix("fe80"), !remote.hasPrefix("169.254.") { return w }
        return remote.isEmpty || IPClass.isPublic(remote) ? (w.kind == .direct ? w : NetWay(kind: .direct, name: w.kind == .vpn ? w.name : "Internet")) : NetWay(kind: .local, name: "Local network")
    }
    static func isTunnel(_ l: String) -> Bool { ["utun", "ipsec", "ppp", "tap", "tun", "wg"].contains(where: l.hasPrefix) }

    /// macOS keeps several tunnels of its own open. A VPN's has a real address.
    static func read(wifi: String?, ssid: String?) -> [String: NetWay] {
        var out: [String: NetWay] = [:], list: UnsafeMutablePointer<ifaddrs>?; guard getifaddrs(&list) == 0 else { return out }; defer { freeifaddrs(list) }
        var p = list, tunnels: Set<String> = []
        while let c = p {
            defer { p = c.pointee.ifa_next }
            let n = String(cString: c.pointee.ifa_name), f = Int32(c.pointee.ifa_flags); guard f & IFF_UP != 0, f & IFF_RUNNING != 0, let a = c.pointee.ifa_addr else { continue }
            if isTunnel(n) {
                if a.pointee.sa_family == UInt8(AF_INET) { let v = a.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }; if v >> 16 != 0xa9fe { tunnels.insert(n) } }
            } else if n.hasPrefix("en") { out[n] = NetWay(kind: .direct, name: n == wifi ? ssid.flatMap { $0.isEmpty ? nil : $0 } ?? "Wi-Fi" : "Ethernet") }
        }
        if !tunnels.isEmpty { let name = connectedVPN() ?? "VPN"; for t in tunnels { out[t] = NetWay(kind: .vpn, name: name) } }
        return out
    }

    /// The name the user knows their VPN by. More than one connected: just "VPN".
    static func connectedVPN() -> String? {
        let p = Process(), pipe = Pipe(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/scutil"); p.arguments = ["--nc", "list"]; p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let d = pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit(); return vpnName(String(decoding: d, as: UTF8.self))
    }
    static func vpnName(_ list: String) -> String? {
        let on = list.split(separator: "\n").filter { $0.contains("(Connected)") }; guard on.count == 1 else { return nil }
        let q = on[0].split(separator: "\"", omittingEmptySubsequences: false); return q.count > 2 && !q[1].isEmpty ? String(q[1]) : nil
    }
}

/// Watches every app's network use all day and keeps it on this Mac. Shares one
/// feed with the AI page.
@MainActor final class NetMonitor: ObservableObject {
    enum Feed: Equatable { case starting, ok, failed(lastGood: Date?) }
    enum Lookups: Equatable { case off, on, failed(LookupError) }
    @Published private(set) var live: NetLive?
    @Published private(set) var book = NetBook()
    @Published private(set) var feed = Feed.starting
    @Published private(set) var running: [String: pid_t] = [:]
    @Published private(set) var lookups = Lookups.off
    @Published private(set) var lastWorked: Date?
    /// Public addresses in use that nothing is known about yet.
    @Published private(set) var waiting = 0
    /// Goes up when the saved history changed, so a page can read it again.
    @Published private(set) var version = 0
    /// History can't be written to the disk.
    @Published private(set) var broken = false
    @Published var keepDays: Int { didSet { defaults?.set(keepDays, forKey: Self.keepKey); if keepDays != oldValue { save(force: true) } } }
    static let keepChoices = [7, 30, 90], keepKey = "network.keepDays"

    /// Every reading: what was moved in each minute of the past hour.
    var onTraffic: ((FlowWatcher.Traffic) -> Void)?
    private(set) var keeper: NetKeeper?
    private let reader: AIReader?, settings: Settings, wifi: WiFiCollector?, arp: ARPCollector?, info: NetworkInfo?, defaults: UserDefaults?
    private var task: Task<Void, Never>?, watchers = 0, goodAt: Date?, savedAt = Date.distantPast, waysAt = Date.distantPast, ways: [String: NetWay] = [:], waysFor = ""
    /// Pinned to the screen, and somebody can see it.
    private var pinned = false
    private var saving = false, lookingUp = false, loaded = false
    private(set) var fake = false

    init(reader: AIReader?, store: NetStore?, settings: Settings, wifi: WiFiCollector? = nil, arp: ARPCollector? = nil, info: NetworkInfo? = nil, defaults: UserDefaults? = .standard) {
        self.reader = reader; keeper = store.map(NetKeeper.init); self.settings = settings; self.wifi = wifi; self.arp = arp; self.info = info; self.defaults = defaults
        let k = defaults?.integer(forKey: Self.keepKey) ?? 0; keepDays = Self.keepChoices.contains(k) ? k : 30
        broken = store == nil && reader != nil
    }

    func start() {
        guard task == nil, !fake else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                await self?.tick()
                let wait = self?.watchers ?? 0 > 0 ? 1.5 : self?.pinned == true ? 3 : 30.0
                try? await Task.sleep(for: .seconds(wait))
            }
        }
    }
    /// The last minute, before the app is gone.
    func stop() {
        task?.cancel(); task = nil
        guard let reader, let keeper else { return }
        let (all, apps) = reader.takeUnsaved(), w = ways; keeper.saveNow(all, apps: apps) { NetLinks.way($0.link, to: $0.remote, w) }
    }

    func pageOpened() { guard !fake else { return }; watchers += 1; if watchers == 1 { reader?.watch("network", true); task?.cancel(); task = nil; savedAt = .distantPast; start() } }
    func pageClosed() { guard !fake else { return }; watchers = max(0, watchers - 1); if watchers == 0 { reader?.watch("network", false); if !pinned { live = nil } } }
    /// The widget reads slower than a page does, and asks nobody about addresses.
    func pin(_ on: Bool) {
        guard !fake, pinned != on else { return }; pinned = on; reader?.watch("pin", on, every: 3)
        if on, watchers == 0 { task?.cancel(); task = nil; start() } else if !on, watchers == 0 { live = nil }
    }
    /// What every other app moves to and from the internet right now, in Mbps.
    /// With a VPN on, its own traffic is everybody's again, so it is left out.
    func others() -> [(name: String, mbps: Double)] {
        let all = (live?.now() ?? []).filter { $0.way.kind != .local && !$0.app.hasSuffix("/MojoPulse.app") && $0.app != Bundle.main.bundlePath }, vpn = all.contains { $0.way.kind == .vpn }
        return all.filter { !vpn || $0.way.kind == .vpn }.map { (book.name($0.app), Double($0.bytes.total) * 8 / 1e6) }
    }
    func tryAgain() { guard !fake else { return }; task?.cancel(); task = nil; start() }

    private func tick() async {
        guard let reader else { return }
        let w = wifi?.current, key = "\(w?.interfaceName ?? "")|\(w?.ssid ?? "")|\(w?.vpnActive ?? false)|\(w?.vpnInterface ?? "")"
        if key != waysFor || Date().timeIntervalSince(waysAt) > 300 {
            waysFor = key; waysAt = Date(); let i = w?.interfaceName, s = w?.ssid; ways = await Task.detached(priority: .utility) { NetLinks.read(wifi: i, ssid: s) }.value
        }
        let r = await reader.traffic(); guard !Task.isCancelled else { return }
        if let (t, on) = r {
            goodAt = Date(); if feed != .ok { feed = .ok }; note(running: on); onTraffic?(t)
            if watchers > 0 || pinned { let l = NetLive(t, ways: ways); if live != l { live = l }; meet(t) }
        } else if goodAt != nil || feed != .starting || Date().timeIntervalSince(waysAt) > 20 { feed = .failed(lastGood: goodAt) }
        save()
        if watchers > 0 { lookUp() }
    }

    /// Apps and addresses seen for the first time have a name at once, not
    /// only after the next save.
    private func meet(_ t: FlowWatcher.Traffic) {
        var b = book
        for (k, a) in t.apps where b.apps[k] == nil { b.apps[k] = NetApp(key: k, name: a.id.name, path: a.path, startedBy: a.startedBy) }
        let new = Set(t.minutes.values.flatMap(\.keys).map(\.remote) + t.open.map(\.key.remote)).filter { !$0.isEmpty && b.places[$0] == nil }
        if !new.isEmpty { for ip in new { b.places[ip] = local(ip) ?? NetPlace(name: ip) }; learn(Array(new)) }
        if b != book { book = b }
    }
    private func local(_ ip: String) -> NetPlace? {
        guard !IPClass.isPublic(ip) else { return nil }
        let d = arp?.current.devices.first { $0.ip == ip }; return NetPlace(name: d?.label ?? ip, sure: d == nil ? .unknown : .service, local: true)
    }

    private func note(running on: [String: pid_t]) {
        guard on != running else { return }
        // Only what Pulse saw itself: running a moment ago and gone now.
        for k in running.keys where on[k] == nil && book.apps[k] != nil { book.apps[k]?.ended = Date(); keeper?.set(ended: Date(), app: k) }
        for k in on.keys where book.apps[k]?.ended != nil { book.apps[k]?.ended = nil; keeper?.set(ended: nil, app: k) }
        running = on
    }

    // MARK: Saving

    func save(force: Bool = false) {
        guard let reader, let keeper, !saving, force || Date().timeIntervalSince(savedAt) > (watchers > 0 ? 20 : 60) else { return }
        saving = true; savedAt = Date(); let w = ways, days = keepDays, watched = watchers > 0 || pinned || !loaded; loaded = true
        Task {
            let r = await keeper.save(from: reader, way: { NetLinks.way($0.link, to: $0.remote, w) }, keep: days, read: watched || force)
            saving = false; broken = !r.ok
            guard let b = r.book else { return }
            take(b); version += 1
        }
    }
    /// What the file says, with what is known since.
    private func take(_ new: NetBook) {
        var b = new
        for (k, a) in book.apps where b.apps[k] == nil { b.apps[k] = a }
        for (ip, p) in book.places { if b.places[ip].map({ ($0.name == ip || $0.name.isEmpty) && p.name != ip }) ?? true { b.places[ip] = p } }
        for (ip, p) in b.places where p.local { if let l = local(ip), l.name != ip { b.places[ip] = l } }
        if b != book { book = b }
        learn(b.places.filter { !$0.value.local && $0.value.sure == .unknown && !$0.key.isEmpty }.map(\.key))
    }
    func clear() { guard let keeper else { return }; Task { let b = await keeper.clear(); book = b ?? NetBook(); version += 1; savedAt = .distantPast } }
    /// "Not a problem", for every address of a place.
    func fine(_ ips: [String], _ yes: Bool = true) {
        for ip in ips { book.places[ip]?.fine = yes }
        for i in book.events.indices where ips.contains(book.events[i].remote) { book.events[i].done = yes }
        keeper?.set(fine: yes, ips: ips); version += 1
    }

    // MARK: Names and places

    /// Everything that can be said without asking anyone.
    private func learn(_ ips: [String]) {
        guard let reader, !ips.isEmpty else { return }
        Task {
            let names = await Task.detached(priority: .utility) { reader.places(ips) }.value; var found: [String: NetPlace] = [:]
            for ip in ips { guard let n = names[ip] else { continue }; let g = await GeoIPClient.shared.cached(ip), p = NetFacts.place(ip, n, g, old: book.places[ip]); if p != book.places[ip] { found[ip] = p } }
            put(found)
        }
    }
    private func put(_ found: [String: NetPlace]) {
        guard !found.isEmpty else { return }
        var b = book; for (ip, p) in found where b.places[ip]?.local != true { b.places[ip] = p }
        book = b; keeper?.set(found)
    }

    /// Asks MojoVerify about addresses in use, busiest first. Only when the user
    /// turned that on, and only while they are looking.
    private func lookUp() {
        guard settings.geoLookupEnabled, !PageDrawing.on else { if lookups != .off { lookups = .off }; waiting = 0; return }
        let missing = Self.unknown(live?.past(60) ?? [], book.places)
        if waiting != missing.count { waiting = missing.count }
        guard !lookingUp else { return }; lookingUp = true
        let known = book.places, now = Set(missing), inUse = Set((live?.past(60) ?? []).map(\.remote)).filter { known[$0]?.checked == true && IPClass.isPublic($0) }.sorted(), older = known.filter { !$0.value.checked && !now.contains($0.key) && IPClass.isPublic($0.key) }.keys.sorted()
        Task {
            // Saved answers cost nothing, so only new questions are held back. What is
            // in use now comes first, the rest when there is time left, and then
            // whether a place in use has moved since.
            let geo = GeoIPClient.shared, saved = await geo.cached(missing + older)
            let new = await geo.ready(missing.filter { saved[$0] == nil }).prefix(12), rest = new.count < 6 ? await geo.ready(older.filter { saved[$0] == nil }).prefix(6) : [], ask = new + rest
            let again = ask.count < 6 ? await geo.ready(geo.outdated(inUse)).prefix(3) : []
            let answers = await withTaskGroup(of: (String, GeoInfo?).self) { g in
                for ip in ask { g.addTask { (ip, await geo.lookup(ip, for: .page)) } }
                for ip in again { g.addTask { (ip, await geo.renew(ip)) } }
                var out: [String: GeoInfo] = [:]; for await (ip, i) in g { if let i { out[ip] = i } }; return out
            }
            let asked = saved.merging(answers) { _, new in new }
            if let reader, !asked.isEmpty {
                let ips = Array(asked.keys), names = await Task.detached(priority: .utility) { reader.places(ips) }.value
                put(Dictionary(uniqueKeysWithValues: asked.map { ip, g in (ip, NetFacts.place(ip, names[ip] ?? Place(name: ip, sure: .unknown), g, old: book.places[ip])) }))
            }
            let problem = await GeoIPClient.shared.currentProblem; lookingUp = false
            lastWorked = LookupClock.lastWorked; lookups = Self.state(problem, lastWorked: lastWorked, now: Date())
        }
    }
    /// Public addresses nobody has asked about yet, busiest first.
    static func unknown(_ uses: [NetUse], _ known: [String: NetPlace]) -> [String] {
        var all: [String: UInt64] = [:]
        for u in uses where known[u.remote]?.checked != true && IPClass.isPublic(u.remote) { all[u.remote, default: 0] += u.bytes.total }
        return all.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map(\.key)
    }
    /// Being asked to slow down is not a failure while answers keep coming: the
    /// rest follow within minutes.
    static func state(_ problem: LookupError?, lastWorked: Date?, now: Date) -> Lookups {
        guard let problem else { return .on }
        if problem == .rateLimited, let lastWorked, now.timeIntervalSince(lastWorked) < 600 { return .on }
        return .failed(problem)
    }
    func retryLookups(_ ip: String? = nil) async {
        guard settings.geoLookupEnabled, !fake else { return }
        let ips = ip.map { [$0] } ?? Array(Self.unknown(live?.past(60) ?? [], book.places).prefix(4))
        var found: [String: NetPlace] = [:]
        for one in ips { if case .success(let g) = await GeoIPClient.shared.result(for: one, userInitiated: true), let n = reader?.places([one])[one] { found[one] = NetFacts.place(one, n, g, old: book.places[one]) } }
        put(found); let problem = await GeoIPClient.shared.currentProblem; lastWorked = LookupClock.lastWorked; lookups = Self.state(problem, lastWorked: lastWorked, now: Date())
    }

    /// Where this Mac is, when the user lets Pulse look places up.
    var home: (lon: Double, lat: Double)? {
        if let h = fakeHome { return h }
        guard settings.geoLookupEnabled, let g = info?.egress, let lo = g.longitude, let la = g.latitude else { return nil }; return (lo, la)
    }
    private var fakeHome: (lon: Double, lat: Double)?

    /// The time all pages count from.
    var now: Date { fakeNow ?? Date() }
    private var fakeNow: Date?
    /// Something about this app needs a look: a lot sent to a server nobody knows.
    func odd(app k: String) -> NetEvent? { book.events.first { $0.app == k && $0.needsLook && now.timeIntervalSince($0.at) < 86400 } }
    /// What the disk says about an app.
    func file(_ path: String) async -> NetAppFile {
        #if DEBUG
        if fake { return NetSampleData.file(path) }
        #endif
        return await Task.detached(priority: .userInitiated) { NetAppFile.read(path) }.value
    }
    /// The day a place was first used by anything here. Read with the book.
    func firstSeen(_ place: String) -> Date? { book.firstSeen[place] }

    #if DEBUG
    /// Sample data for page previews and tests.
    func preview(now: Date? = nil, live: NetLive?, book: NetBook, feed: Feed = .ok, running: [String: pid_t] = [:], lookups: Lookups = .on, waiting: Int = 0, lastWorked: Date? = nil, home: (lon: Double, lat: Double)? = nil, store: NetStore? = nil) {
        if let store { keeper = NetKeeper(store) }
        fake = true; fakeNow = now; self.live = live; self.book = book; self.feed = feed; self.running = running; self.lookups = lookups; self.waiting = waiting; self.lastWorked = lastWorked; fakeHome = home; broken = false; version += 1
    }
    #endif
}

/// Does the slow part of keeping history on a queue of its own.
final class NetKeeper: @unchecked Sendable {
    let store: NetStore
    private let q = DispatchQueue(label: "pulse.net.store", qos: .utility)
    private var tidiedAt = Date.distantPast, judgedAt = Date.distantPast
    init(_ s: NetStore) { store = s }

    func save(from reader: AIReader, way: @escaping @Sendable (TrafficKey) -> NetWay, keep: Int, read: Bool) async -> (ok: Bool, book: NetBook?) {
        await withCheckedContinuation { c in q.async { [self] in
            let (all, apps) = reader.takeUnsaved(), now = Date()
            do { try store.save(all, apps: apps, way: way, now: now) } catch { reader.putBack(all); c.resume(returning: (false, nil)); return }
            if now.timeIntervalSince(tidiedAt) > 6 * 3600 { tidiedAt = now; try? store.prune(keep: keep, now: now) }
            let judge = now.timeIntervalSince(judgedAt) > 600 || read && now.timeIntervalSince(judgedAt) > 60
            guard read || judge, var b = try? store.book(now: now) else { c.resume(returning: (true, nil)); return }
            if judge { judgedAt = now; look(&b, apps, now) }
            c.resume(returning: (true, read ? b : nil))
        } }
    }
    /// Works out who made each app, what it is called, and what is unusual.
    private func look(_ b: inout NetBook, _ seen: [String: AppSeen], _ now: Date) {
        for a in b.apps.values.filter({ $0.maker == .unchecked && $0.path.hasPrefix("/") }).sorted(by: { $0.last > $1.last }).prefix(12) {
            let m = a.key.hasPrefix("macos:") ? NetApp.Maker.macOS : NetApp.Maker(ProcessTrust.evaluate(path: NetFacts.file(a.path)), path: a.path)
            b.apps[a.key]?.maker = m; b.apps[a.key]?.startedBy = seen[a.key]?.startedBy ?? a.startedBy; try? store.set(maker: m, startedBy: seen[a.key]?.startedBy, app: a.key)
        }
        for (k, s) in NetFacts.slots(b) where b.apps[k]?.slot != s { b.apps[k]?.slot = s; try? store.set(slot: s, app: k) }
        guard let pairs = try? store.pairs(), let day = try? store.uses(from: now.addingTimeInterval(-86400), to: now, now: now) else { return }
        let new = NetRules.find(b, pairs: pairs, day: day, now: now) { (try? self.store.series(.make(.day, now: now), app: $0)) ?? [] }
        guard !new.isEmpty else { return }
        for e in new { try? store.note(e) }
        if let again = try? store.book(now: now) { b.events = again.events }
    }

    func saveNow(_ all: [Int: [TrafficKey: Bytes]], apps: [String: AppSeen], way: (TrafficKey) -> NetWay) { q.sync { try? store.save(all, apps: apps, way: way) } }
    func clear() async -> NetBook? { await withCheckedContinuation { c in q.async { [self] in try? store.clear(); c.resume(returning: try? store.book()) } } }
    func set(ended: Date?, app: String) { q.async { [self] in try? store.set(ended: ended, app: app) } }
    func set(_ all: [String: NetPlace]) { q.async { [self] in for (ip, p) in all { try? store.set(p, ip: ip) } } }
    func set(fine: Bool, ips: [String]) { q.async { [self] in try? store.set(fine: fine, ips: ips) } }
    /// For a page: anything the store can answer, off the main thread.
    func ask<T: Sendable>(_ work: @escaping @Sendable (NetStore) throws -> T) async -> T? { await withCheckedContinuation { c in q.async { [self] in c.resume(returning: try? work(store)) } } }
}
