#if DEBUG
import AIModel
import Foundation

/// An invented home for drawings and tests. Nothing in it is real.
enum AroundSamples {
    static let mac = "02:00:00:00:00:"
    private static func id(_ n: Int) -> String { String(format: "\(mac)%02x", n) }
    static func today(_ h: Int, _ m: Int, daysAgo: Int = 0) -> Date { let c = Calendar.current; return c.date(bySettingHour: h, minute: m, second: 0, of: c.date(byAdding: .day, value: -daysAgo, to: Date())!)! }
    /// The same afternoon as in the drawings, whatever the time is now.
    static let now = today(15, 7)

    private static func span(_ a: Double, _ b: Double) -> AroundMemory.Span {
        // Days from the start of the week that is shown.
        let start = Calendar.current.date(byAdding: .day, value: -6, to: Calendar.current.startOfDay(for: now))!
        return .init(from: AroundMemory.slot(start.addingTimeInterval(a * 86400)), to: min(AroundMemory.slot(now), AroundMemory.slot(start.addingTimeInterval(b * 86400 - 600))))
    }
    private static func reach(_ d: Double, _ s: String = "File Sharing", sent: UInt64 = 900_000) -> AroundMemory.Reach { let a = AroundMemory.date(span(d, d + 0.01).from); return .init(at: a, until: a.addingTimeInterval(400), service: s, sent: sent) }

    static func home(stranger: Bool = false, new: Bool = false, app: Bool = false) -> AroundMemory.Net {
        let since = Calendar.current.date(byAdding: .day, value: -27, to: now)!
        var n = AroundMemory.Net(name: "Home Wi-Fi", mine: true, since: since); n.looked = [span(0, 7)]
        func add(_ k: Int, _ name: String?, _ maker: String?, _ kind: DeviceKind, model: String? = nil, router: Bool = false, ip: Int, ago: Int? = nil, _ here: [(Double, Double)], _ hits: [Double] = [], _ more: (inout AroundMemory.Device) -> Void = { _ in }) {
            var d = AroundMemory.Device(name: name, maker: maker, model: model, kind: kind, ip: "192.168.1.\(ip)", first: ago.map { today(18, 20, daysAgo: $0) } ?? since.addingTimeInterval(Double(k) * 60), last: now, router: router, hidden: maker == nil, here: here.map { span($0.0, $0.1) }, reached: hits.map { reach($0) })
            more(&d); n.devices[id(k)] = d
        }
        func checked(_ at: Date) -> (inout AroundMemory.Device) -> Void { { $0.proof = .owner; $0.provedAt = at } }
        add(1, "Router", "Eero", .router, router: true, ip: 1, [(0, 7)])
        add(2, "Sam\u{2019}s iPhone", nil, .phone, model: "iPhone17,1", ip: 24, [(0, 0.35), (0.74, 1.4), (1.62, 2.33), (2.75, 3.33), (3.76, 4.34), (4.72, 5.33), (5.78, 6.05), (6.33, 7)], [], checked(today(13, 48)))
        add(3, "iPad", nil, .tablet, ip: 27, [(0.3, 0.45), (0.8, 0.97), (1.4, 1.9), (2.8, 2.98), (3.82, 3.97), (4.8, 4.95), (5.8, 5.98), (6.4, 7)], [], checked(today(9, 30)))
        add(4, "Living Room", "Apple", .tv, model: "AppleTV14,1", ip: 30, [(0, 7)], [], checked(today(20, 5, daysAgo: 1)))
        add(5, "Kitchen Echo", "Amazon", .speaker, ip: 36, ago: 18, [(0, 2.1), (2.2, 7)]) { $0.known = true; $0.whose = .mine; $0.saidAt = today(18, 30, daysAgo: 18); $0.named = true; $0.services = ["Spotify"] }
        add(6, "Printer", "HP", .printer, ip: 52, [(0, 7)], [2.6])
        add(7, "PlayStation", "Sony", .console, ip: 44, ago: 25, [(0.6, 0.98), (1.55, 2.0), (3.8, 3.99), (5.82, 7)])
        add(8, "Storage", "Synology", .nas, ip: 19, [(0.3, 1.02), (1.3, 2.02), (2.3, 3.02), (3.3, 4.02), (4.3, 5.02), (5.3, 6.02), (6.3, 7)], [0.5, 1.5, 2.5, 3.5, 4.5, 5.5, 6.45])
        add(9, "Doorbell", "Ring", .camera, ip: 41, [(0, 4.02), (4.3, 7)])
        if stranger {
            let first = today(14, 2)
            n.devices[phone] = .init(name: nil, maker: nil, model: nil, kind: .phone, ip: "192.168.1.73", first: first, last: now, hidden: true, here: [.init(from: AroundMemory.slot(first), to: AroundMemory.slot(now))], reached: [.init(at: today(14, 14), until: today(14, 16).addingTimeInterval(59), service: "File Sharing", got: 9_000, sent: 4_200_000)])
        }
        if new {
            let first = today(14, 2)
            n.devices[maya] = .init(name: "Maya\u{2019}s MacBook Air", maker: "Apple", model: nil, kind: .mac, ip: "192.168.1.58", first: first, last: now, here: [.init(from: AroundMemory.slot(first), to: AroundMemory.slot(now))])
        }
        if app {
            let first = now.addingTimeInterval(-3 * 86400), at = now.addingTimeInterval(-1500)
            n.devices[phone] = .init(name: nil, maker: nil, model: nil, kind: .phone, ip: "192.168.1.73", first: first, last: now, hidden: true, here: [.init(from: AroundMemory.slot(first), to: AroundMemory.slot(now))], reached: [.init(at: at, until: now.addingTimeInterval(-20), service: "Plex Media Server", port: 32400, got: 9_000, sent: 4_200_000)])
        }
        return n
    }
    /// An unknown phone, a guest's computer, and a second device that says it is Sam's iPhone.
    static let phone = id(73), maya = id(58), copy = id(91), gadget = id(62)

    /// The states that are about one device: which one, and what is different at home.
    static func one(_ state: String) -> (id: String, change: (inout AroundMemory.Net) -> Void, stage: DeviceStory.Stage)? {
        func scan(_ open: [(Int, String?)], _ tried: Int = 24) -> AroundMemory.Scan { .init(at: today(14, 21), took: 6.2, tried: tried, open: open.map { .init(port: $0.0, title: $0.1) }) }
        func unknown(_ more: @escaping (inout AroundMemory.Device) -> Void = { _ in }) -> (inout AroundMemory.Net) -> Void { { n in var d = home(stranger: true).devices[phone]!; d.reached = []; more(&d); n.devices[phone] = d } }
        func on(_ k: Int, _ more: @escaping (inout AroundMemory.Device) -> Void) -> (inout AroundMemory.Net) -> Void { { more(&$0.devices[id(k)]!) } }
        // A chip nobody knows, here since the first day.
        func chip(_ more: @escaping (inout AroundMemory.Device) -> Void = { _ in }) -> (inout AroundMemory.Net) -> Void { { n in
            var d = AroundMemory.Device(name: nil, maker: "Espressif", model: nil, kind: .gadget, ip: "192.168.1.62", first: n.since.addingTimeInterval(600), last: now, here: [span(0, 7)]); d.scan = scan([], 69); d.scan!.at = today(14, 24); more(&d); n.devices[gadget] = d
        } }
        func flag(_ e: AroundMemory.Flag.Event...) -> AroundMemory.Flag { var f = AroundMemory.Flag(at: today(14, 21)); e.forEach { f.add($0) }; return f }
        switch state {
        case "gadget", "find", "gone", "back", "saved", "brief", "slow", "mystery", "asks", "waits", "away2": return (gadget, chip(), .none)
        case "sure": return (gadget, chip { $0.name = "Coffee corner plug"; $0.named = true; $0.known = true; $0.whose = .mine; $0.saidAt = now; $0.kind = .plug; $0.chosen = .plug }, .none)
        case "tuya": return (gadget, chip { $0.kind = .plug; $0.scan!.open = [.init(port: 6668)] }, .none)
        case "sleeper": return (gadget, chip { $0.here = [span(0, 0.4), span(1.2, 2), span(3, 3.6), span(5, 5.5), span(6.4, 7)]; $0.scan = nil }, .none)
        case "flagged": return (gadget, chip { $0.flag = flag() }, .none)
        case "flagused": return (gadget, chip { $0.flag = flag(.init(at: today(14, 40), what: .used, text: "File Sharing")); $0.reached = [.init(at: today(14, 40), until: today(14, 44), service: "File Sharing", sent: 900_000)] }, .none)
        case "flagleft": return (gadget, chip { $0.flag = flag(); $0.flag!.left = today(14, 50); $0.last = today(14, 50) }, .none)
        case "flagnew": return (gadget, chip { $0.flag = flag(.init(at: today(14, 40), what: .name, text: "Hallway"), .init(at: today(14, 50), what: .door, text: "80")); $0.flag!.doors = true }, .none)
        case "flagphone": return (id(7), on(7) { $0.flag = flag() }, .none)
        case "unflagged": return (gadget, chip(), .unflagged)
        case "yours": return (id(2), { _ in }, .none)
        case "onenew": return (maya, { $0.devices[maya] = home(new: true).devices[maya] }, .none)
        case "unknown": return (phone, unknown(), .none)
        case "doors": return (phone, unknown { $0.scan = scan([(22, nil), (80, "Home Hub")]) }, .none)
        case "echo": return (id(5), on(5) { $0.name = nil; $0.named = nil; $0.known = false; $0.whose = nil; $0.saidAt = nil }, .none)
        case "copy": return (copy, { n in n.devices[copy] = .init(name: "Sam\u{2019}s iPhone", maker: nil, model: nil, kind: .phone, ip: "192.168.1.91", first: today(14, 20), last: now, hidden: true, here: [.init(from: AroundMemory.slot(today(14, 20)), to: AroundMemory.slot(now))]) }, .none)
        case "family": return (id(3), on(3) { $0.proof = .family }, .none)
        case "said": return (id(6), on(6) { $0.known = true; $0.saidAt = today(10, 12, daysAgo: 24) }, .none)
        case "guest": return (phone, unknown { $0.known = true; $0.whose = .guest; $0.saidAt = today(14, 30) }, .none)
        case "weeks": return (id(6), on(6) { $0.reached = [] }, .none)
        case "console": return (id(7), on(7) { $0.first = today(18, 0, daysAgo: 1); $0.here = [.init(from: AroundMemory.slot($0.first), to: AroundMemory.slot(now))] }, .none)
        case "shut": return (phone, unknown { $0.scan = scan([]) }, .none)
        case "prints": return (id(6), on(6) { $0.scan = scan([(80, nil), (631, nil), (9100, nil)]) }, .none)
        case "deep": return (id(8), on(8) { $0.scan = scan([(22, nil), (80, "DiskStation"), (139, nil), (445, nil), (5000, nil), (5432, nil)], 69) }, .none)
        case "known": return (id(1), { _ in }, .none)
        case "first": return (phone, unknown(), .first)
        case "scanning": return (phone, unknown(), .running(tried: 11, of: 24, open: [80]))
        case "silent": return (phone, unknown(), .silent)
        case "refused": return (phone, unknown(), .refused)
        default: return nil
        }
    }

    static func snapshot(_ n: AroundMemory.Net, key: String = "Home Wi-Fi") -> LANSnapshot {
        var s = LANSnapshot.empty; s.ssid = n.name; s.networkKey = key; s.discovery = .active
        s.devices = n.devices.map { id, d in LANDevice(ip: d.ip, mac: id, kind: d.hidden ? .randomized : .global, vendor: d.maker, name: d.name, model: d.model, services: [], isGateway: d.router, firstSeen: d.first, lastSeen: d.last, isNew: false, customName: nil) }.sorted { $0.ip < $1.ip }
        return s
    }
    static func strangers(_ n: AroundMemory.Net, key: String = "Home Wi-Fi") -> [AroundFinding.Stranger] {
        n.devices.filter { n.isNew($0.value, now) && !$0.value.reached.isEmpty }.map { id, d in .init(key: key, network: n.name, id: id, name: AroundText.name(d), ip: d.ip, mac: id, joined: d.first, reach: d.reached.last!) }
    }

    static func devices(_ state: String) -> DevicesReading {
        var x = DevicesReading.Source(); x.firewall = true; x.sharing = []
        x.outside = Bytes(rx: 40_000_000, tx: 2_000_000); x.flows = ["192.168.1.8": Bytes(rx: 90_000_000, tx: 0), "192.168.1.2": Bytes(rx: 900_000, tx: 0)]
        func home(_ n: AroundMemory.Net) { x.net = n; x.snapshot = snapshot(n); x.strangers = strangers(n) }
        switch state {
        case "off": x.on = false
        case "looking": x.scanned = false
        case "unreadable": x.scanned = false; x.waited = true
        case "nonet": x.linked = false
        case "ask": home(self.home()); x.net!.mine = nil; x.strangers = []
        case "learning":
            var n = self.home(); n.since = now.addingTimeInterval(-3 * 3600); n.devices = n.devices.filter { Int($0.key.suffix(2), radix: 16)! < 8 }
            for k in n.devices.keys { n.devices[k]!.first = n.since; n.devices[k]!.here = [.init(from: AroundMemory.slot(n.since), to: AroundMemory.slot(now))]; n.devices[k]!.reached = [] }
            n.looked = [.init(from: AroundMemory.slot(n.since), to: AroundMemory.slot(now))]; home(n)
        case "alone": var n = self.home(); n.devices = n.devices.filter(\.value.router); home(n)
        case "stranger": home(self.home(stranger: true))
        case "new": home(self.home(new: true))
        case "many":
            var n = self.home()
            for k in 20..<44 { n.devices[id(k)] = .init(name: k % 3 == 0 ? nil : "A device with an extremely long name that someone typed in \(k)", maker: k % 2 == 0 ? "Espressif" : nil, model: nil, kind: DeviceKind.allCases[k % DeviceKind.allCases.count], ip: "192.168.1.\(k)", first: n.since.addingTimeInterval(Double(k)), last: now, here: [span(0, 7)]) }
            home(n)
        case "away", "open", "hit":
            let n = AroundMemory.Net(name: "Harbor Hotel Guest", mine: false, since: now.addingTimeInterval(-3600)); x.net = n
            x.snapshot = snapshot(n, key: "Harbor Hotel Guest"); x.snapshot.devices = (0..<143).map { k in LANDevice(ip: "10.0.\(k / 200).\(k % 200 + 1)", mac: String(format: "02:00:00:00:%02x:%02x", k / 200, k % 200), kind: .randomized, vendor: k == 30 ? "Hangzhou Hikvision Digital Technology Co.,Ltd." : nil, name: nil, model: nil, services: [], isGateway: k == 0, firstSeen: now, lastSeen: now, isNew: false, customName: nil) }
            if state == "open" { x.sharing = ["File Sharing", "Screen Sharing"] }
            if state == "hit" {
                let d = AroundMemory.Device(name: nil, maker: nil, model: nil, kind: .phone, ip: "10.0.0.41", first: now.addingTimeInterval(-900), last: now, hidden: true, reached: [.init(at: now.addingTimeInterval(-240), until: now.addingTimeInterval(-30), service: "Screen Sharing", sent: 800_000)])
                x.sharing = ["Screen Sharing"]; x.passers = ["p1": d]; x.strangers = [.init(key: "Harbor Hotel Guest", network: n.name, id: "p1", name: "Unknown device", ip: d.ip, mac: "p1", joined: nil, reach: d.reached[0])]
            }
        case "app": home(self.home(app: true))
        case "flags": var n = self.home(); one("flagged")!.change(&n); home(n)
        case "flagsused": var n = self.home(); one("flagused")!.change(&n); home(n)
        default:
            var n = self.home(); if let o = one(state) { o.change(&n) }; home(n); x.strangers = []
            if state == "flagleft" { x.snapshot.devices.removeAll { $0.id == gadget } }
            if state == "copy" { x.copies = [copy: (id(2), today(14, 21))] }
        }
        return .make(x, now: now)
    }

    /// The page "What is it?", at one of its steps.
    static func hunt(_ state: String) -> Hunt? {
        func run(_ ok: Int, _ no: Int) -> Hunt { var h = Hunt(); let end = today(14, 26).addingTimeInterval(14); for k in 0..<(ok + no) { h.beat(k < ok, now: end.addingTimeInterval(-2 * Double(ok + no - 1 - k))) }; return h }
        switch state {
        case "asks": return Hunt(.asks)
        case "find": return run(30, 0)
        case "gone": return run(23, 7)
        case "back": var h = run(16, 13); h.beat(true, now: h.beats.last!.at.addingTimeInterval(2)); return h
        case "saved": var h = run(23, 7); h.save(); return h
        case "brief": var h = run(20, 6); h.beat(true, now: h.beats.last!.at.addingTimeInterval(2)); return h
        case "slow": var h = Hunt(.slow); h.listens = true; return h
        case "waits": var h = run(23, 7); h.goOn(); return h
        case "mystery": var h = run(30, 0); h.step = .mystery; return h
        case "sure": var h = run(23, 7); h.save(); h.beat(true, now: h.beats.last!.at.addingTimeInterval(2)); return h
        default: return nil
        }
    }

    // MARK: The air

    static func heard(_ n: Int, name: String? = nil, _ strength: Double, company: UInt16? = nil, tracker: Bool = false, since: Date = now) -> NearbyBluetoothDevice {
        let h = UInt64(n) &* 0x9E37_79B9_7F4A_7C15, id = UUID(uuidString: String(format: "%08X-%04X-4000-8000-%012X", UInt32(h >> 32), UInt16(truncatingIfNeeded: h >> 16), n))!
        var d = NearbyBluetoothDevice(id: id, name: name); d.rssi = strength; d.lastSeen = now; d.firstSeen = since; d.companyID = company
        if tracker { d.manufacturerData = Data([0x4C, 0, 0x12, 25, 0x10] + [UInt8](repeating: 7, count: 24)) }
        return d
    }
    static func pairedList(added: Bool) -> [PairedBluetoothDevice] {
        var out = [PairedBluetoothDevice(name: "AirPods Pro", address: "02-01", connected: false, major: 4, minor: 6), PairedBluetoothDevice(name: "Sam\u{2019}s iPhone", address: "02-02", connected: false, major: 2, minor: 3), PairedBluetoothDevice(name: "Magic Keyboard", address: "02-03", connected: true, major: 5, minor: 0x10), PairedBluetoothDevice(name: "Desk Speaker", address: "02-04", connected: false, major: 4, minor: 5)]
        out[0].lastUsed = now.addingTimeInterval(-300); out[1].lastUsed = today(8, 40); out[2].strength = -58; out[3].lastUsed = today(19, 0, daysAgo: 4)
        if added { out.append(PairedBluetoothDevice(name: "BT Keyboard K380", address: "02-05", connected: true, major: 5, minor: 0x10)); out[4].strength = -70 }
        return out
    }
    static func airMemory(tracker: Bool, added: Bool) -> (AroundMemory, String) {
        var m = AroundMemory(); let id = heard(900, -58, tracker: true).id.uuidString
        m.stays = [.init(place: "home", name: "Home Wi-Fi", from: today(7, 10), to: today(9, 5)), .init(place: "cafe", name: "Corner Cafe", from: today(9, 20), to: today(10, 40)), .init(place: "office", name: "Office", from: today(11, 5), to: today(13, 30)), .init(place: "library", name: "Library Guest", from: today(13, 50), to: now)]
        if tracker { m.tags[id] = .init(id: id, at: [.init(place: "cafe", from: today(9, 20), to: today(10, 40)), .init(place: "office", from: today(11, 5), to: today(13, 30)), .init(place: "library", from: today(13, 50), to: now)]) }
        m.paired = Dictionary(uniqueKeysWithValues: pairedList(added: added).map { d in let r = AirRules.paired(name: d.name, major: d.major, minor: d.minor); return (d.address, .init(name: d.name, kind: r.kind, types: r.types, points: r.points, first: d.address == "02-05" ? today(13, 12) : today(9, 0, daysAgo: 60), known: d.address != "02-05")) })
        return (m, id)
    }

    /// The page of one Bluetooth device.
    static func nearOne(_ state: String) -> (reading: AirReading, stage: NearStory.Stage, hunt: AirHunt?)? {
        let speaker = heard(50, name: "Party Speaker", -58, since: today(13, 41)), sid = speaker.id.uuidString
        func signals(_ v: [Double], from: Date) -> [AirSignal] { v.enumerated().map { AirSignal(at: from.addingTimeInterval(now.timeIntervalSince(from) * Double($0) / Double(v.count - 1)), near: $1) } }
        let some = signals([0.42, 0.44, 0.52, 0.58, 0.56, 0.64, 0.61, 0.66, 0.62, 0.65, 0.63, 0.66], from: today(13, 41)), scan = AroundMemory.AirScan(at: today(14, 21), took: 3, maker: "Soundline", model: "SL-20 Speaker", version: "2.1.4")
        var stage = NearStory.Stage.none, hunt: AirHunt?, id = sid
        let r = air(state) { x in
            func add(_ d: NearbyBluetoothDevice, _ s: [AirSignal]? = nil) { x.heard.append(d); x.signals[d.id.uuidString] = s ?? some; id = d.id.uuidString }
            func said(_ k: DeviceKind, _ work: (inout AroundMemory.Air) -> Void) { var a = AroundMemory.Air(name: "Party Speaker", kind: k, last: now); work(&a); x.memory.air = [sid: a] }
            switch state {
            case "yours", "airfind", "airfar", "airlost":
                x.paired[0] = PairedBluetoothDevice(name: "AirPods Pro", address: "02-01", connected: true, major: 4, minor: 6, strength: -42); id = x.paired[0].address; x.signals[id] = signals([0.22, 0.24, 0.23, 0.40, 0.61, 0.66, 0.63, 0.80, 0.88, 0.86, 0.90, 0.87, 0.91, 0.89], from: today(13, 21))
                x.batteries = [PeripheralBatteryDevice(id: "a", name: "AirPods Pro", symbol: "airpods.pro", modelName: nil, components: [.init(label: "Left", percent: 82, isCharging: false), .init(label: "Right", percent: 80, isCharging: false), .init(label: "Case", percent: 64, isCharging: false)], updatedAt: now.addingTimeInterval(-70), isEarbuds: true)]
                if state != "yours" {
                    var h = AirHunt(); let v: [Double] = state == "airfar" ? [0.9, 0.8, 0.7, 0.5, 0.4] : [0.16, 0.22, 0.14, 0.27, 0.40, 0.36, 0.30, 0.48, 0.52, 0.51, 0.56, 0.74, 0.76, 0.75]
                    func db(_ n: Double) -> Double { let p: [(Double, Double)] = [(0, -100), (0.25, -80), (0.5, -65), (0.75, -50), (1, -35)]; let i = p.firstIndex { n <= $0.0 && $0.0 > 0 }!; return p[i - 1].1 + (p[i].1 - p[i - 1].1) * (n - p[i - 1].0) / 0.25 }
                    for k in 0..<120 { let t = Double(k) / 119 * Double(v.count - 1), i = min(v.count - 2, Int(t)); h.add(db(v[i] + (v[i + 1] - v[i]) * (t - Double(i))), now: now.addingTimeInterval(Double(k) / 4 - 30)) }
                    if state == "airlost" { for k in 0..<60 { h.add(nil, now: now.addingTimeInterval(Double(k) / 4)) } }
                    hunt = h
                }
            case "paired1": id = x.paired[3].address
            case "lostbuds": x.heard.removeAll { $0.name == "AirPods Pro" }; x.paired[0].lastUsed = today(13, 12); id = x.paired[0].address
            case "speaker": add(speaker)
            case "speakernew": var d = speaker; d.firstSeen = now.addingTimeInterval(-240); add(d, [])
            case "scanned": add(speaker); x.scans[sid] = scan
            case "scanodd": add(speaker); x.scans[sid] = .init(at: today(14, 21), took: 5, maker: "Acme", model: "Mini Keyboard")
            case "scanasks": add(speaker); stage = .asks
            case "scanruns": add(speaker); stage = .running(0.42)
            case "scanfails": add(speaker); stage = .failed
            case "said": add(speaker); said(.speaker) { $0.whose = .mine; $0.saidAt = today(12, 0, daysAgo: 7) }
            case "airflag": add(speaker); said(.speaker) { $0.flag = .init(at: today(14, 21)) }
            case "flagaway": said(.speaker) { $0.flag = .init(at: today(14, 21)); $0.last = today(14, 31) }; id = sid
            case "gone": var d = speaker; d.lastSeen = today(14, 0); add(d)
            case "nameless": add(heard(51, -71, company: 0x004C, since: now.addingTimeInterval(-370)), signals([0.10, 0.16, 0.20, 0.31, 0.36, 0.42, 0.40, 0.45, 0.38, 0.41], from: now.addingTimeInterval(-370)))
            case "phone1": add(heard(52, name: "Robin\u{2019}s iPhone", -71, company: 0x004C, since: now.addingTimeInterval(-370)))
            case "tracker1": id = "tracker"; x.memory = airMemory(tracker: true, added: false).0; let t = heard(900, -44, tracker: true); x.heard.append(t); x.signals[t.id.uuidString] = signals([0.80, 0.86, 0.84, 0.90, 0.87, 0.82, 0.89, 0.91, 0.88, 0.90, 0.86, 0.90], from: today(13, 21))
            case "passing": add(heard(53, -71, tracker: true, since: now.addingTimeInterval(-370)))
            case "glasses1": id = x.heard.first { $0.companyID == 0x01AB }!.id.uuidString
            case "types": add(heard(54, name: "Slim Keyboard", -60, since: today(13, 41)))
            case "watch1": id = x.heard.first { $0.name == "Watch" }!.id.uuidString; x.own["watch"]!.device = "x"
            case "tv1": id = x.heard.first { $0.name == "Living Room" }!.id.uuidString; x.own["living room"]!.device = "x"
            case "newkeys": x.paired = pairedList(added: true); x.memory = airMemory(tracker: false, added: true).0; id = "02-05"
            default: id = ""
            }
            if !id.isEmpty { x.open = id }
        }
        return id.isEmpty ? nil : (r, stage, hunt)
    }

    static func air(_ state: String, _ more: (inout AirReading.Source) -> Void = { _ in }) -> AirReading {
        var x = AirReading.Source(); x.visible = false; x.airDrop = "Contacts Only"; x.own = ["living room": .init(.tv, .network, what: "Apple TV")]
        let tracker = state == "tracker"; x.memory = airMemory(tracker: tracker, added: tracker).0; x.paired = pairedList(added: tracker)
        x.heard = [heard(1, name: "AirPods Pro", -45), heard(2, name: "Sam\u{2019}s iPhone", -52, since: today(7, 52)), heard(3, name: "Watch", -44, since: today(7, 52)), heard(4, name: "Living Room", -72, since: today(7, 0, daysAgo: 2))] + (10..<33).map { heard($0, -62 - Double($0 * 7 % 31), company: $0 == 14 || $0 == 21 ? 0x01AB : $0 % 3 == 0 ? 0x004C : nil, since: now.addingTimeInterval($0 == 14 ? -730 : -Double($0 * 40))) }
        x.own["watch"] = .init(.watch, .account); if tracker { x.heard.append(heard(900, -58, tracker: true)) }
        switch state {
        case "off": x.on = false; x.access = .notDetermined
        case "denied": x.denied = true
        case "power": x.poweredOff = true
        case "looking": x.listened = false; x.heard = []; x.paired = []
        case "empty": x.heard = []; x.paired = []; x.memory.stays = []
        case "strange": x.paired = []; x.own = [:]; x.airDrop = "Everyone"; x.visible = true; x.heard += (40..<240).map { heard($0, name: $0 % 23 == 0 ? "[TV] A neighbor with a very long name \($0)" : nil, -60 - Double($0 % 35)) }
        case "livespeaker": x.heard.append(heard(50, name: "Party Speaker", -58, since: today(13, 41)))
        case "liveflag", "listflag": let d = heard(50, name: "Party Speaker", -58, since: today(13, 41)); x.heard.append(d); x.memory.air = [d.id.uuidString: .init(name: "Party Speaker", kind: .speaker, last: now, flag: .init(at: today(14, 21)))]
        default: break
        }
        more(&x)
        return .make(x, now: now)
    }
}
#endif
