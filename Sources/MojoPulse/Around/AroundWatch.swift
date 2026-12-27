import AIModel
import AppKit
import Combine
import CoreBluetooth
import Foundation

/// Something the rules found. The detector turns it into an alert.
enum AroundFinding: Equatable, Sendable {
    /// Someone the user does not know opened something on this Mac.
    struct Stranger: Equatable, Sendable { var key: String, network: String, id: String, name: String, ip: String, mac: String, joined: Date?, reach: AroundMemory.Reach, canFlag = false }
    /// `id` is the new one, `known` the one that had the name first.
    struct Copy: Equatable, Sendable { var key: String, network: String, name: String, id: String, maker: String, other: String, at: Date, known = "" }
    struct Camera: Equatable, Sendable { var key: String, network: String, count: Int, maker: String, at: Date }
    struct Tracker: Equatable, Sendable { var id: String, places: [String], from: Date, until: Date }
    struct Input: Equatable, Sendable { var address: String, name: String, types: Bool, at: Date }
    /// Something a device did that the user flagged. `key` is "air" for one over Bluetooth.
    struct Flagged: Equatable, Sendable { var key: String, network = "", id: String, name: String, noun: String, picture: String, ip = "", event: AroundMemory.Flag.Event, until: Date? = nil }
    case stranger(Stranger), copy(Copy), camera(Camera), tracker(Tracker), input(Input), popups(at: Date, count: Int), flagged(Flagged)
}

/// Watches who is on the same network and what is in the air, by listening only.
/// It sends nothing to anyone and works out what is worth a word.
@MainActor final class AroundWatch: ObservableObject {
    @Published private(set) var memory: AroundMemory
    /// What was heard in the last listen, for the page and the menu.
    @Published private(set) var pairedNow: [PairedBluetoothDevice] = []
    @Published private(set) var listenedAt: Date?
    /// Trackers and strangers on networks that are not the user's: kept while Pulse runs, never written down.
    private(set) var passers: [String: (key: String, device: AroundMemory.Device)] = [:]
    var onChange: (() -> Void)?

    static let every: TimeInterval = 5 * 60, onBattery: TimeInterval = 10 * 60, seconds = 10.0
    private let settings: Settings, file: AroundFile?, scanner: BluetoothScanManager?
    private weak var arp: ARPCollector?, wifi: WiFiCollector?, system: SystemCollector?
    private var countedMinute = 0, savedAt = Date(), task: Task<Void, Never>?, bag = Set<AnyCancellable>()
    /// Same name twice on one network, and since when both are here.
    private var twins: [String: Date] = [:]
    private var flood: (at: Date, count: Int)?
    /// How often in a row the first list of paired devices was empty.
    private var empties = 0
    private var spot = AroundSpot()
    private var neighbors: [String: String] = [:], neighborsAt = Date.distantPast

    /// What came of asking macOS whom it checked.
    enum MacWord: Equatable, Sendable { case waiting, answered, closed }
    @Published private(set) var macWord = MacWord.waiting
    /// Reads macOS's own notes. Nil in tests and drawings.
    var readChecks: (@Sendable (Date) -> MacChecks.Answer)?
    private var reading = false, readAt = Date.distantPast, failed = 0
    /// Since when this Mac is on this network without a break, and when it last looked.
    private var arrived = (key: "", since: Date.distantPast, last: Date.distantPast)
    /// Who just opened something here, until macOS said whether it knows them.
    private var asking: [String: Date] = [:]
    /// Flagged devices that are being scanned because the user wants that once a day.
    private var daily: Set<String> = []
    /// What devices over Bluetooth said when the user had them scanned. Gone with Pulse, unless the user answered for them.
    @Published private(set) var airScans: [String: AroundMemory.AirScan] = [:]
    /// How near each one was in the past hour, for its page. Only in memory, and gone when it leaves.
    private(set) var signals: [String: [AirSignal]] = [:]

    init(settings: Settings, file: AroundFile?, scanner: BluetoothScanManager? = nil, arp: ARPCollector? = nil, wifi: WiFiCollector? = nil, system: SystemCollector? = nil) {
        self.settings = settings; self.file = file; self.scanner = scanner; self.arp = arp; self.wifi = wifi; self.system = system
        memory = file?.read() ?? AroundMemory()
        memory.tidy(Date()); memory.forgetServiceNames()
        // The first build noted only a port, and mistook parts of macOS for apps.
        for k in memory.nets.keys { for id in memory.nets[k]!.devices.keys { memory.nets[k]!.devices[id]!.reached.removeAll { $0.port == nil && $0.service.hasPrefix("port ") } } }
        arp?.isMine = { [weak self] k in self?.memory.nets[k]?.mine }
        arp?.onRead = { [weak self] s in self?.take(s, now: Date()) }
        arp?.onScan = { [weak self] id, r in self?.scanned(id, r) }
    }

    func start() {
        settings.$bluetoothWatchEnabled.dropFirst().sink { [weak self] on in Task { @MainActor in on ? self?.loop() : self?.endListening() } }.store(in: &bag)
        if settings.bluetoothWatchEnabled { loop() }
    }
    func stop() { task?.cancel(); task = nil; save(now: Date(), force: true) }

    private static let disk = DispatchQueue(label: "around.disk", qos: .utility)
    private func save(now: Date, force: Bool = false) {
        guard let file, force || now.timeIntervalSince(savedAt) > 300 else { return }
        savedAt = now; memory.tidy(now); let m = memory
        // In line, so an older copy never lands on a newer one.
        if force { Self.disk.sync { file.write(m) } } else { Self.disk.async { file.write(m) } }
    }
    private func change(_ work: (inout AroundMemory) -> Void) { var m = memory; work(&m); if m != memory { memory = m } }

    // MARK: The network

    /// The network this Mac is on now.
    var key: String { arp?.current.networkKey ?? "" }
    var net: AroundMemory.Net? { memory.nets[key] }

    func take(_ s: LANSnapshot, now: Date, up: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard !s.networkKey.isEmpty, settings.lanWatchEnabled else { return }
        let key = s.networkKey, name = s.ssid ?? "this network", since = arp?.since(key)
        if arrived.key != key || now.timeIntervalSince(arrived.last) > 120 { arrived.key = key; arrived.since = now }; arrived.last = now
        change { m in
            if m.nets[key] == nil { m.nets[key] = .init(name: name, since: since ?? now) } else { m.nets[key]!.name = name; if let since, since < m.nets[key]!.since { m.nets[key]!.since = since } }
            m.look(key, s.devices.map { ($0.id, Self.kept($0)) }, now: now)
            // An older build noted this Mac as somebody else.
            for id in s.own { m.nets[key]!.devices[id] = nil }
            for id in m.nets[key]!.devices.keys where !m.nets[key]!.devices[id]!.known && oldMarks.contains("\(key)|\(id)") { m.nets[key]!.devices[id]!.known = true }
            stay(key, name, s.devices.first(where: \.isGateway), now: now, up: up, in: &m)
        }
        for id in s.own { passers["\(key)|\(id)"] = nil }
        findTwins(s, now: now); save(now: now); askMacOS(now: now); scanFlagged(s, now: now)
    }
    /// Notes where this Mac is, and gives the name Pulse has for the spot.
    @discardableResult private func stay(_ key: String, _ name: String, _ router: LANDevice?, now: Date, up: TimeInterval, in m: inout AroundMemory) -> String {
        let at = spot.find(key, travels: AroundSpot.travels(router), now: now, up: up, in: &m); m.stay(at, name, own: at == key, now: now); return at
    }
    /// "I know this" from older versions.
    private lazy var oldMarks = Set(UserDefaults.standard.stringArray(forKey: "devices.known") ?? [])

    static func kept(_ d: LANDevice) -> AroundMemory.Device {
        let maker = MakerName.short(d.vendor)
        return .init(name: d.customName?.nonEmpty ?? d.name?.nonEmpty, maker: maker, model: d.model, kind: DeviceKind.guess(name: d.customName?.nonEmpty ?? d.name, model: d.model, services: d.services, maker: d.vendor, hidden: d.kind == .randomized, gateway: d.isGateway),
                     ip: d.ip, first: d.firstSeen, last: d.lastSeen, router: d.isGateway, hidden: d.kind == .randomized, services: d.services.isEmpty ? nil : d.services, named: d.customName?.nonEmpty == nil ? nil : true, says: d.name?.nonEmpty)
    }

    /// Two devices with one name, side by side for half an hour: from different
    /// makers, or a new one beside a phone somebody vouched for. A computer on Wi-Fi
    /// and on a cable, or a phone that changed its address, is not that.
    private func findTwins(_ s: LANSnapshot, now: Date) {
        var next: [String: Date] = [:]
        if let n = memory.nets[s.networkKey], n.isOurs(now) {
            for d in s.devices where !d.isGateway && !(n.devices[d.id]?.isSettled ?? false) && d.firstSeen.timeIntervalSince(n.since) > AroundMemory.learning { for o in s.devices where o.id != d.id && !o.isGateway {
                guard let a = d.name?.nonEmpty, let b = o.name?.nonEmpty, Self.plainName(a) == Self.plainName(b), d.firstSeen > o.firstSeen else { continue }
                let m = MakerName.short(d.vendor), w = MakerName.short(o.vendor), makers = d.kind == .global && o.kind == .global && m != nil && w != nil && m != w
                let k = n.devices[o.id], me = n.devices[d.id], sort = (me?.kind ?? .unknown, k?.kind ?? .unknown)
                // A speaker and a TV in one room often share its name, and what has been here for weeks pretends nothing.
                guard sort.0 == sort.1 || sort.0 == .unknown || sort.1 == .unknown, me.map({ n.isNew($0, now) }) ?? true else { continue }
                let vouched = k.map { $0.isSettled && [.phone, .tablet, .watch].contains($0.kind) } ?? false && !Self.isPlain(a)
                if makers || vouched { next["\(d.id)|\(o.id)"] = twins["\(d.id)|\(o.id)"] ?? now }
            } }
        }
        twins = next
    }
    /// "Living Room (2)" is "Living Room" to whoever picks it from a list.
    static func plainName(_ s: String) -> String {
        var n = s.lowercased().trimmingCharacters(in: .whitespaces)
        if n.hasSuffix(")"), let i = n.lastIndex(of: "("), n[n.index(after: i)...].dropLast().allSatisfy(\.isNumber) { n = String(n[..<i]).trimmingCharacters(in: .whitespaces) }
        return n
    }

    /// A name half the world uses says nothing about who it is.
    static func isPlain(_ s: String) -> Bool { ["iphone", "ipad", "apple watch", "watch", "android", "phone", "tablet", "galaxy", "pixel"].contains(plainName(s)) }
    /// Devices that use a name the user knows, each with the one that had it first.
    func copies(now: Date) -> [String: (known: String, at: Date)] {
        Dictionary(twins.filter { now.timeIntervalSince($0.value) >= 1800 }.map { p, at in let i = p.components(separatedBy: "|"); return (i[0], (i[1], at)) }.sorted { $0.1.1 < $1.1.1 }) { a, _ in a }
    }

    /// The user said whose network this is.
    func decide(mine: Bool) {
        let k = key; guard !k.isEmpty, let arp else { return }
        change { m in
            if m.nets[k] == nil { m.nets[k] = .init(name: arp.current.ssid ?? "this network", since: arp.since(k) ?? Date()) }
            m.nets[k]!.mine = mine
            if !mine { m.nets[k]!.devices = [:]; m.nets[k]!.looked = [] }
        }
        arp.decided(k, mine: mine); take(arp.current, now: Date()); save(now: Date(), force: true)
    }

    func know(_ id: String) { setKnown(key, id, true) }
    func setKnown(_ k: String, _ id: String, _ yes: Bool) { say(k, id, known: yes, nil) }
    /// "It is mine", "It is a guest's", or an answer taken back.
    func say(_ k: String, _ id: String, _ whose: AroundMemory.Whose?) { say(k, id, known: whose != nil, whose) }
    private func say(_ k: String, _ id: String, known: Bool, _ whose: AroundMemory.Whose?) {
        // Whoever knows a device no longer worries about it. A guest's may stay flagged.
        func set(_ d: inout AroundMemory.Device) { d.known = known; d.whose = whose; d.saidAt = known ? Date() : nil; if known, whose != .guest { d.flag = nil } }
        change { m in if m.nets[k]?.devices[id] != nil { set(&m.nets[k]!.devices[id]!) } }
        if passers["\(k)|\(id)"] != nil { set(&passers["\(k)|\(id)"]!.device) }
        settled()
    }

    /// The user gave it a name, or took it back.
    func rename(_ k: String, _ id: String, _ name: String?) { change { m in m.nets[k]?.devices[id]?.name = name; m.nets[k]?.devices[id]?.named = name == nil ? nil : true }; settled() }

    /// What a scan the user asked for found. It also may tell what the device is.
    func scanned(_ id: String, _ r: AroundMemory.Scan) {
        let k = key
        change { m in
            guard m.nets[k]?.mine == true, var d = m.nets[k]!.devices[id] else { return }
            d.flag?.scanned(d.scan, r, tells: daily.contains(id))
            d.scan = r; if let now = Doors.kind(r.open.map(\.port)), d.chosen == nil, [.unknown, .gadget].contains(d.kind) || d.hidden && d.name == nil && d.model == nil { d.kind = now }
            m.nets[k]!.devices[id] = d
        }
        daily.remove(id); settled()
    }

    // MARK: Flags

    /// False when Pulse keeps no list of the network it is on.
    @discardableResult func raise(_ id: String) -> Bool { var ok = false; change { ok = $0.raise(id, now: Date()) }; settled(); return ok }
    /// Changes a flag, or takes it away with nil.
    func flag(_ id: String, _ work: (inout AroundMemory.Flag?) -> Void) { change { $0.flag(id, work) }; settled() }
    func flagDone(_ key: String, _ id: String, _ event: String, _ yes: Bool) {
        if key == "air" { change { $0.air?[id]?.flag?.done(event, yes) } } else { change { $0.flag(id) { $0?.done(event, yes) } } }
        settled()
    }

    /// Once a day, for those the user wants that for, when no other scan runs.
    private func scanFlagged(_ s: LANSnapshot, now: Date) {
        guard let arp, let n = memory.nets[s.networkKey], n.mine == true, !arp.isProbing else { return }
        for d in s.devices {
            guard let g = n.devices[d.id]?.flag, g.doors, now.timeIntervalSince(g.scannedAt ?? .distantPast) > 86400 else { continue }
            guard arp.probeDevice(d, tier: n.devices[d.id]?.scan?.isDeep == true ? .deep : .standard) else { return }
            daily.insert(d.id); change { $0.flag(d.id) { $0?.scannedAt = now } }; return
        }
    }

    /// The user found out what it is, by unplugging it.
    func found(_ id: String, name: String?, kind: DeviceKind) {
        let k = key
        change { m in
            guard var d = m.nets[k]?.devices[id] else { return }
            d.chosen = kind == .unknown ? nil : kind; if kind != .unknown { d.kind = kind }; if let name { d.name = name; d.named = true }
            d.known = true; d.whose = .mine; d.saidAt = Date(); d.flag = nil; m.nets[k]!.devices[id] = d
        }
        settled()
    }

    // MARK: Whom macOS checked

    /// Reads on from where it stopped. Often while somebody is new or `looking`,
    /// seldom when everybody is vouched for.
    func askMacOS(now: Date, looking: Bool = false) {
        guard let readChecks, !reading, settings.lanWatchEnabled, !arrived.key.isEmpty else { return }
        let k = arrived.key, n = memory.nets[k], open = n?.mine == true ? n!.devices.values.filter { !$0.isSettled && now.timeIntervalSince($0.last) < 600 } : []
        let usual: TimeInterval = macWord == .closed ? 86400 : looking || !asking.isEmpty ? 20 : open.contains { now.timeIntervalSince($0.first) < 1200 } ? 60 : open.isEmpty ? 3600 : 600
        let wait = max(usual, Self.pause(failed))
        guard now.timeIntervalSince(readAt) >= wait, n?.mine == true || !asking.isEmpty else { return }
        reading = true; readAt = now
        let since = max(memory.macRead?.addingTimeInterval(-120) ?? .distantPast, now.addingTimeInterval(failed == 0 ? -2 * 86400 : -3600)), until = arrived.last
        Task { [weak self] in
            let a = await Task.detached(priority: .utility) { readChecks(since) }.value
            self?.took(a, key: k, until: until, now: Date())
        }
    }
    /// Where the log takes too long to read, it is asked less and less, and for less.
    static func pause(_ failed: Int) -> TimeInterval { failed == 0 ? 0 : failed == 1 ? 600 : failed == 2 ? 3600 : 86400 }
    func took(_ a: MacChecks.Answer, key k: String, until: Date, now: Date) {
        reading = false; asking = [:]
        switch a {
        case .closed: if macWord != .closed { macWord = .closed }
        case .failed: failed += 1; if macWord == .waiting { macWord = .answered }
        case .checks(let all):
            failed = 0
            if macWord != .answered { macWord = .answered }
            // What came after the last look can belong to another network.
            let all = all.filter { $0.at <= until }, from = arrived.key == k ? arrived.since : now
            if all.contains(where: { $0.ip.contains(":") }) { readNeighbors() }
            change { m in m.prove(k, all, from: from) { neighbors[$0] }; m.macRead = until }
            for c in all where c.at >= from { for id in passers.keys where passers[id]!.key == k && (passers[id]!.device.ip == c.ip || neighbors[c.ip].map { id == "\(k)|\($0)" } == true) { passers[id]!.device.proof = c.proof; passers[id]!.device.provedAt = c.at } }
        }
        onChange?()
    }
    func cameraSeen() { setCameraSeen(key, true) }
    func setCameraSeen(_ k: String, _ yes: Bool) { change { m in m.nets[k]?.cameraSeen = yes }; settled() }
    func setPairedKnown(_ address: String, _ yes: Bool) { change { m in m.paired?[address]?.known = yes }; settled() }
    private func settled() { objectWillChange.send(); save(now: Date(), force: true); onChange?() }

    // MARK: Who reached this Mac

    /// Counts what others opened on this Mac. A minute is counted once, when it is over.
    func take(minutes: [Int: [TrafficKey: Bytes]], apps: [String: (name: String, path: String)] = [:], now: Date) {
        guard settings.lanWatchEnabled, let s = arp?.current, !s.networkKey.isEmpty else { return }
        let current = Int(now.timeIntervalSince1970) / 60
        if countedMinute == 0 { countedMinute = current - 1 }
        var any = false
        for m in minutes.keys.sorted() where m > countedMinute && m <= current {
            for (k, b) in minutes[m]! where k.incoming { if reach(k, b, apps[k.app], minute: m, done: m < current, s) { any = true } }
        }
        countedMinute = max(countedMinute, current - 1)
        if any { askMacOS(now: now); onChange?() }
    }

    private func reach(_ k: TrafficKey, _ b: Bytes, _ app: (name: String, path: String)?, minute: Int, done: Bool, _ s: LANSnapshot) -> Bool {
        guard k.link.isEmpty || k.link.hasPrefix("en"), Self.isNear(k.remote), let service = ReachedService.name(port: k.port, key: k.app, path: app?.path ?? "", app: app?.name), let d = device(k.remote, s) else { return false }
        let at = Date(timeIntervalSince1970: Double(minute) * 60), until = at.addingTimeInterval(59), got = done ? b.rx : 0, sent = done ? b.tx : 0
        let id = "\(s.networkKey)|\(d.id)"
        // macOS may know who this is. It gets a moment to say so before anybody is called a stranger.
        let before = memory.nets[s.networkKey]?.devices[d.id] ?? passers[id]?.device
        if readChecks != nil, macWord != .closed, before?.isSettled != true, at.timeIntervalSinceNow > -180, before?.reached.last.map({ at.timeIntervalSince($0.until) < 86400 }) != true { asking[d.id] = Date() }
        if memory.nets[s.networkKey]?.devices[d.id] != nil { change { $0.reach(s.networkKey, d.id, service, port: k.port, at: at, until: until, got: got, sent: sent) } } else {
            var p = passers[id]?.device ?? Self.kept(d)
            AroundMemory.add(&p.reached, service, port: k.port, at: at, until: until, got: got, sent: sent); passers[id] = (s.networkKey, p); objectWillChange.send()
        }
        return true
    }

    private func device(_ ip: String, _ s: LANSnapshot) -> LANDevice? {
        if let d = s.devices.first(where: { $0.ip == ip }) { return d }
        guard ip.contains(":") else { return nil }
        // Another way to write the same device. The Mac already knows who it is.
        if neighbors[ip] == nil { readNeighbors() }
        return neighbors[ip].flatMap { mac in s.devices.first { $0.mac == mac } }
    }
    private func readNeighbors() { if Date().timeIntervalSince(neighborsAt) > 30 { neighborsAt = Date(); neighbors = Self.neighbors(Shell.run("/usr/sbin/ndp", ["-an"]) ?? "") } }
    /// `ndp -an`: address, hardware address, and the rest.
    nonisolated static func neighbors(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for line in text.split(separator: "\n").dropFirst() {
            let f = line.split(separator: " ", omittingEmptySubsequences: true); guard f.count > 2 else { continue }
            let mac = f[1].split(separator: ":").compactMap { Int($0, radix: 16) }; guard mac.count == 6 else { continue }
            out[String(f[0].split(separator: "%")[0])] = mac.map { String(format: "%02x", $0) }.joined(separator: ":")
        }
        return out
    }
    nonisolated static func isNear(_ ip: String) -> Bool { !ip.isEmpty && !ip.hasPrefix("127.") && ip != "::1" && !IPClass.isPublic(ip) || ip.contains(":") && ip != "::1" }

    // MARK: The air

    private func loop() {
        task?.cancel()
        task = Task { [weak self] in
            while !Task.isCancelled {
                self?.listen()
                let slow = self?.system?.current.battery.map { !$0.isPluggedIn } ?? false
                try? await Task.sleep(for: .seconds(slow ? Self.onBattery : Self.every))
            }
        }
    }
    private func endListening() { task?.cancel(); task = nil; scanner?.stopScan(); flood = nil; onChange?() }

    /// Ten seconds, then quiet again. Not in Low Power Mode, unless somebody is looking.
    func listen(looking: Bool = false) {
        guard settings.bluetoothWatchEnabled, let scanner, looking || !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        scanner.listen(for: Self.seconds) { [weak self] heard in self?.take(heard, now: Date()) }
    }

    func take(_ heard: [NearbyBluetoothDevice], now: Date, up: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard CBManager.authorization == .allowedAlways || scanner == nil else { return }
        // With Bluetooth off nobody is heard, and that says nothing about who is here.
        guard scanner?.poweredOff != true else { onChange?(); return }
        let place = key.nonEmpty ?? wifi?.current.ssid ?? "", name = wifi?.current.ssid ?? "this network"
        let router = key.isEmpty ? nil : arp?.current.devices.first(where: \.isGateway)
        change { m in let at = stay(place, name, router, now: now, up: up, in: &m); for d in heard where d.isTracker && d.rssi > -85 { m.tag(d.id.uuidString, at: at, now: now) } }
        let air = heard.map { AirRules.Heard(id: $0.id.uuidString, strength: $0.rssi, popup: AirRules.makesPopup(maker: $0.manufacturerData, services: $0.serviceData)) }
        if memory.air?.isEmpty == false {
            var there: [String: (name: String?, maker: String?)] = [:]
            for d in heard { there[d.id.uuidString] = (d.name?.nonEmpty, d.maker) }
            change { $0.hear(there, now: now) }
        }
        if AirRules.isFlood(air) { flood = (now, air.filter(\.popup).count) }
        if scanner != nil { take(paired: BluetoothInventory.pairedDevices(), now: now) }
        note(heard.map { ($0.id.uuidString, $0.rssi) } + pairedNow.compactMap { p in p.strength.map { (p.address, Double($0)) } }, now: now)
        scanner?.forget(before: now.addingTimeInterval(-600))
        listenedAt = now; save(now: now); onChange?()
    }

    /// Remembers how near everybody was. Strangers are forgotten soon after they leave.
    func note(_ all: [(String, Double)], now: Date) {
        for (id, v) in all where signals[id]?.last.map({ now.timeIntervalSince($0.at) > 15 }) ?? true { signals[id, default: []].append(AirSignal(at: now, near: AirRules.nearness(v))) }
        let mine = Set(pairedNow.map(\.address)).union(memory.air?.keys.map { $0 } ?? [])
        signals = signals.compactMapValues { s in let k = s.filter { now.timeIntervalSince($0.at) <= 3600 }; return k.isEmpty ? nil : k }.filter { mine.contains($0.key) || now.timeIntervalSince($0.value.last!.at) < 600 }
    }

    func take(paired all: [PairedBluetoothDevice], now: Date) {
        if pairedNow != all { pairedNow = all }
        // The first list says what was there before Pulse. Empty counts only when it stays empty.
        if memory.paired == nil, all.isEmpty { empties += 1; if empties < 3 { return } }
        change { m in
            // What is there the first time was there before Pulse.
            let first = m.paired == nil; var next = m.paired ?? [:]
            for d in all {
                let r = AirRules.paired(name: d.name, major: d.major, minor: d.minor)
                if next[d.address] == nil { next[d.address] = .init(name: d.name, kind: r.kind, types: r.types, points: r.points, first: now, known: first) } else { next[d.address]!.name = d.name; next[d.address]!.kind = r.kind; next[d.address]!.types = r.types; next[d.address]!.points = r.points }
            }
            // Gone from the list, and new again when it comes back. An empty list is a failed read more often than an empty Mac.
            if !all.isEmpty { let there = Set(all.map(\.address)); next = next.filter { there.contains($0.key) } }
            m.paired = next
        }
    }

    /// One tracker goes along with the user's blessing, whatever number it has tomorrow.
    func knowTracker(_ id: String) { change { $0.know(id, until: Date().addingTimeInterval(30 * 86400)) }; settled() }
    func askAgain(_ id: String) { change { $0.askAgain(id) }; settled() }
    /// Found and taken away: what was heard so far no longer counts.
    func foundTracker(_ id: String) { change { m in m.tags[id] = nil }; settled() }

    // MARK: One device in the air

    /// The user said something about a device heard over Bluetooth. Only then it is written down.
    func air(_ id: String, _ seen: AroundMemory.Air, _ work: (inout AroundMemory.Air) -> Void) {
        change { m in
            var a = m.air?[id] ?? seen; work(&a); if a.scan == nil { a.scan = airScans[id] }
            var all = m.air ?? [:]; all[id] = a.whose == nil && a.flag == nil ? nil : a; m.air = all.isEmpty ? nil : all
        }
        settled()
    }
    func airScanned(_ id: String, _ r: AroundMemory.AirScan) { airScans[id] = r; if memory.air?[id] != nil { change { $0.air![id]!.scan = r } }; settled() }

    // MARK: What is worth a word

    func findings(now: Date = Date()) -> [AroundFinding] {
        var out: [AroundFinding] = []
        if settings.lanWatchEnabled, let s = arp?.current, !s.networkKey.isEmpty {
            let k = s.networkKey, n = memory.nets[k], name = s.ssid ?? "this network"
            out += strangers(now: now).map(AroundFinding.stranger)
            if n?.mine == true { for (id, d) in n?.devices ?? [:] { for e in d.flag?.open(now) ?? [] {
                out.append(.flagged(.init(key: k, network: name, id: id, name: AroundText.name(d), noun: AroundText.noun(d), picture: DeviceKind.picture(d.kind, flagged: true), ip: d.ip, event: e, until: e.what == .used ? d.reached.last { $0.service == e.text }?.until : nil)))
            } } }
            for (pair, at) in twins where now.timeIntervalSince(at) >= 1800 {
                let ids = pair.components(separatedBy: "|"); guard let d = s.devices.first(where: { $0.id == ids[0] }), let o = s.devices.first(where: { $0.id == ids[1] }) else { continue }
                out.append(.copy(.init(key: k, network: name, name: o.label, id: d.id, maker: MakerName.short(d.vendor) ?? "", other: MakerName.short(o.vendor) ?? "", at: at, known: o.id)))
            }
            if let n, !n.isOurs(now), n.cameraSeen != true {
                let c = s.devices.filter { CameraMakers.isCamera($0.vendor) }
                if let one = c.first { out.append(.camera(.init(key: k, network: name, count: c.count, maker: MakerName.short(one.vendor) ?? "", at: c.map(\.firstSeen).min() ?? now))) }
            }
        }
        if settings.bluetoothWatchEnabled {
            for t in memory.strangers(now) { out.append(.tracker(.init(id: t.id, places: t.places.map(placeName), from: t.first, until: t.last))) }
            for (a, p) in memory.paired ?? [:] where !p.known && (p.types || p.points) && now.timeIntervalSince(p.first) < 7 * 86400 { out.append(.input(.init(address: a, name: p.name, types: p.types, at: p.first))) }
            for (id, a) in memory.air ?? [:] { for e in a.flag?.open(now) ?? [] { out.append(.flagged(.init(key: "air", id: id, name: a.name, noun: AirText.noun(a.kind), picture: DeviceKind.picture(a.kind, flagged: true), event: e))) } }
            if let flood, now.timeIntervalSince(flood.at) < 900 { out.append(.popups(at: flood.at, count: flood.count)) }
        }
        return out
    }

    func placeName(_ place: String) -> String { memory.stays.last { $0.place == place }?.name ?? memory.nets[place]?.name ?? "another network" }

    /// Reached this Mac in the past day, and nobody the user knows.
    func strangers(now: Date) -> [AroundFinding.Stranger] {
        guard let s = arp?.current, !s.networkKey.isEmpty else { return [] }
        let k = s.networkKey, n = memory.nets[k], name = s.ssid ?? "this network", ours = n?.isOurs(now) ?? false
        var out: [AroundFinding.Stranger] = []
        func add(_ id: String, _ d: AroundMemory.Device) {
            // One the user flagged has its own words.
            guard d.flag == nil, let r = d.unanswered, now.timeIntervalSince(r.until) < 86400, asking[id].map({ Date().timeIntervalSince($0) > 40 }) ?? true else { return }
            out.append(.init(key: k, network: name, id: id, name: AroundText.name(d), ip: d.ip, mac: id, joined: ours ? d.first : nil, reach: r, canFlag: n?.mine == true && n?.devices[id] != nil))
        }
        if ours, let n { for (id, d) in n.devices where n.isWatched(d, now) { add(id, d) } }
        // Nobody on a shared network is known. On one Pulse has not met, neither.
        for (full, p) in passers where p.key == k {
            let id = String(full.dropFirst(k.count + 1))
            // On the user's own network only somebody who really is new, and nobody twice.
            if ours, let n, n.isLearning(now) || !n.isNew(p.device, now) || n.devices[id] != nil { continue }
            add(id, p.device)
        }
        return out.sorted { ($0.reach.at, $0.id) > ($1.reach.at, $1.id) }
    }

    #if DEBUG
    /// Made-up memory for drawings and tests.
    func preview(signals all: [String: [AirSignal]]) { signals = all }
    func preview(airScans all: [String: AroundMemory.AirScan]) { airScans = all }
    func preview(_ m: AroundMemory, passers p: [String: (key: String, device: AroundMemory.Device)] = [:], paired: [PairedBluetoothDevice] = [], at: Date? = Date()) { memory = m; passers = p; pairedNow = paired; listenedAt = at; macWord = .answered }
    #endif
}

/// What another device opened on this Mac: a name from System Settings, or the
/// app itself. Nil for what Apple's own devices do all day: AirDrop, Handoff, AirPlay.
enum ReachedService {
    /// What macOS has a switch for, under General, Sharing.
    static let shared: Set<String> = ["File Sharing", "Remote Login", "Screen Sharing", "Remote Management", "Printer Sharing", "Content Caching"]

    /// `key` is the app as the network page knows it, `path` its program and `app` its name, when known.
    static func name(port: Int, key: String, path: String = "", app: String? = nil) -> String? {
        switch port {
        case 445, 548, 139, 2049: return "File Sharing"
        case 22: return "Remote Login"
        case 5900: return "Screen Sharing"
        case 3283, 5988: return "Remote Management"
        case 631: return "Printer Sharing"
        default: break
        }
        let p = path.isEmpty ? key : path, a = (p as NSString).lastPathComponent.lowercased()
        if a.hasPrefix("smbd") { return "File Sharing" }; if a.hasPrefix("sshd") { return "Remote Login" }; if a.hasPrefix("screensharing") || a.hasPrefix("ardagent") { return "Screen Sharing" }; if a == "httpd" { return "a website" }
        if a == "assetcache" { return "Content Caching" }
        // The rest of macOS talks to other devices all day, and nobody chose that. What a
        // person or another program can start, such as /usr/bin/nc, is not part of this.
        if key.hasPrefix("macos:") || ["/System/", "/usr/libexec/", "/usr/sbin/", "/Library/Apple/"].contains(where: p.hasPrefix) || !p.contains("/") && own.contains(where: a.hasPrefix) { return nil }
        guard port > 0 else { return nil }
        return (app ?? AppID.name(of: key)).nonEmpty ?? "port \(port)"
    }
    /// The same programs, where only the name is known.
    private static let own = ["rapportd", "sharingd", "controlcenter", "control center", "airplay", "identityservicesd", "mdnsresponder", "remoted", "remotepairingd", "configd", "launchd", "kernel_task", "usbmuxd", "apsd", "assetcachelocatorservice", "universalcontrol", "avconferenced", "mediaremoted", "homed", "netbiosd", "syslogd", "timed", "ntpd", "ctkd"]
}
