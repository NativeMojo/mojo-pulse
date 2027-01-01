#if DEBUG
import AIModel
import AppKit
import SwiftUI

/// The menu in the states of the design's boards, for comparing by eye. The
/// alerts come from `AlertPreviews`; everything else here is made up.
@MainActor enum HomeSamples {
    /// Stands in for the Mac while set.
    static var reading: HomeReading?
    /// The address that looks as if it was just copied.
    static var copied: String?

    /// Draws the menu alone, as tall as it wants to be. Returns nil for a
    /// state that is not known.
    static func show(_ state: String, _ router: PulseRouter, _ s: PulseServices) -> (view: AnyView, model: HomeModel)? {
        let model = HomeModel(); copied = nil
        reading = nil
        switch state {
        case "live": model.opened(s)
        case "many", "manyall": AlertPreviews.alerts("many", router, s); reading = sample(s); model.listsAll = state == "manyall"
        case "serious": AlertPreviews.alerts("serious", router, s); reading = sample(s)
        case "flags", "flagsall": AlertPreviews.alerts("flags", router, s); reading = sample(s); model.listsAll = state == "flagsall"
        case "apps", "appsall": AlertPreviews.alerts("apps", router, s); reading = sample(s); model.listsAll = state == "appsall"
        case "addonbad", "addonred", "addonyellow", "addons", "addonsall", "addonkeys": AlertPreviews.alerts(state == "addonsall" ? "addons" : state, router, s); reading = sample(s); model.listsAll = state == "addonsall"
        case "around", "aroundall": AlertPreviews.alerts("around", router, s); reading = sample(s); model.listsAll = state == "aroundall"
        case "clear", "checking", "plansnear", "plansout", "plansnone", "noai", "vpn", "vpnweb", "extras", "desktop", "tight", "wired", "long", "lost", "slow", "busy", "vpnsome", "vpnoff", "aitwo", "aidone", "ailater", "aifour", "aimodel", "aiblind", "aistill": AlertPreviews.alerts("empty", router, s); reading = sample(s)
        case "aiodd":
            AlertPreviews.alerts("empty", router, s)
            s.engine.resume([Incident(category: .security, severity: .watch, detectorID: "ai", templateKey: "ai.newPlace", context: ["name": Film.on ? "Claude" : "Codex", "program": Film.on ? "python" : "Codex", "place": "203.0.113.66", "sent": "240 MB"], signature: "ai:place:chatgpt:x", startedAt: Date())])
            reading = sample(s)
        case "charger", "chargerbad":
            let b = PreviewFakes.charger(state == "charger" ? "losing" : "almostempty")!, f = b.fall!
            AlertPreviews.alerts("empty", router, s)
            s.engine.resume([Incident(category: .battery, severity: f.isAlmostEmpty ? .issue : .watch, detectorID: "charger", templateKey: f.isAlmostEmpty ? "battery.chargerCritical" : "battery.charger", context: ChargerDetector.context(b, f, .empty, Date()), signature: "battery:charger", startedAt: f.since)])
            reading = sample(s); reading!.vitals.battery = b; reading!.vitals.alerts = [.battery: f.isAlmostEmpty]
        case "startup", "startupall", "startupmixed": AlertPreviews.alerts(state == "startupmixed" ? "startup.kinds" : "startup.team", router, s); reading = sample(s); model.listsAll = state != "startup"
        case "cafe": AlertPreviews.alerts("cafe", router, s); reading = sample(s)
        case "todo":
            AlertPreviews.alerts("empty", router, s)
            s.engine.resume([Incident(category: .security, severity: .watch, detectorID: "firewall", templateKey: "security.firewallOff", context: [:], signature: "security:firewall:off", startedAt: Date()),
                             Incident(category: .disk, severity: .watch, detectorID: "disk", templateKey: "disk.low", context: ["free": "18 GB", "total": "2 TB"], signature: "disk:low", startedAt: Date())])
            reading = sample(s); reading!.vitals.diskFree = 18_000_000_000; reading!.vitals.alerts = [.disk: false, .security: false]
        // The one card for people who already have Pulse; `morebusy` when something else needs a look.
        case "more", "morebusy": AlertPreviews.alerts(state == "more" ? "empty" : "", router, s); reading = sample(s); reading!.more = 3; if state == "more" { reading!.eventsToday = 1; reading!.quiet = 0 }
        // What the line about add-ons says when nothing is wrong.
        case "addonfirst", "addonlate", "addonnone": AlertPreviews.alerts("empty", router, s); reading = sample(s); reading!.eventsToday = 1; reading!.quiet = 0
        // The one card about add-ons.
        case "addonsnew": AlertPreviews.alerts("empty", router, s); reading = sample(s); reading!.addOns = .init(text: "4,386 code packages, extensions and AI tools. None is known to be bad."); reading!.eventsToday = 1; reading!.quiet = 0
        case let u where u.hasPrefix("update"):
            // `update`, `update.get` … on a calm Mac; `updatebusy` … when something needs a look.
            let busy = u.hasPrefix("updatebusy"), many = u.hasPrefix("updatemany")
            AlertPreviews.alerts(busy ? "" : many ? "old" : "empty", router, s); reading = sample(s); reading!.eventsToday = busy ? 4 : 1
            if reading!.groups.isEmpty { reading!.quiet = 0 }   // as the menu does
            if many { reading!.groups = reading!.groups.filter { $0.place == .time }; model.listsAll = u.hasSuffix("all") }
            UpdatePreviews.show(u.split(separator: ".").dropFirst().first.map(String.init) ?? "", s.updater)
            reading!.update = s.updater.card; reading!.found = s.updater.log.found; reading!.version = Updater.version
        case "", "all", "offline", "nolink": AlertPreviews.alerts(["all", "offline", "nolink"].contains(state) ? "old" : "", router, s); reading = sample(s); model.listsAll = state == "all"
        default: return nil
        }
        router.alert = nil
        if var r = reading {
            switch state {
            case "clear", "todo", "noai": r.eventsToday = 1
            case "aiodd", "charger", "chargerbad": r.eventsToday = 2
            case "checking":
                r.checking = true; r.checkedAt = nil; r.security = nil; r.eventsToday = 0; r.vitals.ready = false; r.vitals.celsius = nil
                r.network.verdict = nil; r.network.internetMs = nil; r.network.state = .learning; r.checkingNetwork = true; r.network.publicAddress = nil; r.network.checkingPublic = true
            case "offline", "nolink":
                r.network.offline = true; r.network.offlineSince = Calendar.current.date(bySettingHour: 14, minute: 14, second: 0, of: Date()); r.network.router = .answers(2); r.network.hasLink = state == "offline"
                r.network.publicAddress = nil; if state == "nolink" { r.network.localAddress = nil }
            case "vpnoff": r.network.vpn = .none
            case "vpn": r.eventsToday = 1; r.network.vpn = .web; r.network.publicAddress = "198.51.100.7"; copied = r.network.publicAddress; r.vitals.earbuds = buds
            case "vpnweb": r.network.vpn = .web; r.network.publicAddress = "198.51.100.100"; r.vitals.cpuNote = "mostly Google Chrome"
            case "extras": r.vitals.earbuds = buds; r.vitals.neural = .init(watts: 2.1, since: Date(timeIntervalSinceNow: -250))
            case "desktop": r.vitals.battery = nil; r.vitals.otherBattery = NeediestBattery(percent: 9, symbol: "magicmouse", isCharging: false, deviceName: "Magic Mouse")
            case "tight": r.vitals.memoryUsed = 61 << 30; r.vitals.pressure = .critical; r.vitals.diskFree = 18_000_000_000; r.vitals.celsius = 97
            case "wired": r.network.onWiFi = false; r.network.name = "Ethernet"; r.network.vpn = .none; r.network.verdict = nil; r.network.localAddress = "10.0.0.52"
            case "long": r.network.name = "The Hendersons Upstairs Guest 5G Extended"; r.network.vpn = .none; r.network.publicAddress = "2001:db8:85a3:0:0:8a2e:370:7334"; r.vitals.cpuNote = "mostly Final Cut Pro Trial"
            case "lost": r.network.publicAddress = nil
            case "slow": r.network.state = .degraded; r.network.internetMs = 240; r.vitals.down = 128 * 1_048_576; r.vitals.up = 11.4 * 1_048_576
            case "busy": r.vitals.cpu = 88; r.vitals.alerts[.cpu] = false
            case "cafe": r.network.name = "Cafe Guest"; r.network.verdict = .caution; r.network.security = "Open, no password"; r.network.localAddress = "10.0.4.118"; r.network.publicAddress = "198.51.100.23"
            default: break
            }
            if !["checking", "offline", "nolink", "plansnone"].contains(state) {
                func p(_ id: String, _ used: Int?, _ text: String, _ until: String? = nil) -> HomePlan { HomePlan(id: id, name: Engine.named(id)!.name, used: used, text: text, until: until) }
                r.plans = [p("claude", 34, "resets 5:40 PM", "5:40 PM"), p("chatgpt", 61, "resets 4:00 PM", "4:00 PM"), p("gemini", 12, "resets Monday", "Mon"), p("grok", 0, "resets Jan 20", "Jan 20")]
                if state == "plansnear" || state == "plansout" { r.plans![0] = p("claude", state == "plansnear" ? 92 : 100, "resets 6:30 PM", "6:30 PM") }
            }
            if !["checking", "offline", "nolink"].contains(state) {
                r.ai = ai(state)
            }
            r.security = r.checking ? nil : r.security
            r.addOnLine = addOnLine(state)
            reading = r
        }
        return (AnyView(HomeMenu(s: s, model: model, actions: HomeActions())), model)
    }

    /// The line about add-ons, for the same made-up Mac.
    private static func addOnLine(_ state: String) -> HomeAddOnLine? {
        var m = AddOnSamples.memory(many: true); func put(_ c: BadCase) { m.cases[c.id] = c }; func put(_ k: String) { m.addOns.merge(AddOnSamples.memory(k).0.addOns.filter { !$0.value.changes.isEmpty }) { $1 } }
        switch state {
        case "addonbad": put(AddOnSamples.bad())
        case "addonred": put(AddOnSamples.bad()); put(AddOnSamples.painter(sure: true))
        case "addonyellow": put("address"); put("skill")
        case "addons", "addonsall": put(AddOnSamples.bad()); put(AddOnSamples.painter(sure: true)); put("address"); put("skill"); put("start")
        case "addonkeys": put(AddOnSamples.bad(gone: true, changed: ["github"]))
        case "addonfirst": m = AddOnMemory()
        case "addonlate": m.list = nil
        case "addonnone": m = AddOnSamples.memory("none").0
        default: break
        }
        return .make(m, looks: true, now: AddOnSamples.now)
    }

    /// The AI tools at this moment, with fresh seconds.
    private static func ai(_ state: String) -> HomeStrip? {
        let (snap, busy, odd) = HomeAISamples.make(state)
        return .make(snap, busy: busy, oddities: odd, learning: false, blind: state == "aiblind", seen: [AISeen(kind: .ai, ai: "claude", name: "", detail: "", first: .distantPast, last: Calendar.current.date(bySettingHour: 11, minute: 20, second: 0, of: Date())!, allowed: false)])
    }
    /// A film goes on for longer than the sample's newest seconds.
    static func again(_ state: String, _ s: PulseServices) { reading?.ai = ai(state); s.ai.objectWillChange.send() }

    private static let buds = PeripheralBatteryDevice(id: "a", name: "AirPods Pro", symbol: "airpodspro", modelName: "AirPods Pro", components: [.init(label: "Left", percent: 71, isCharging: false), .init(label: "Right", percent: 64, isCharging: false), .init(label: "Case", percent: 93, isCharging: false)], updatedAt: nil, isEarbuds: true)

    private static func sample(_ s: PulseServices) -> HomeReading {
        var r = HomeReading()
        let full = s.engine.activeIncidents.contains { $0.category == .memory }
        r.scene = AlertLook.scene ?? AlertScene(); r.quiet = s.engine.memory.kept(now: Date()).reduce(0) { $0 + $1.events.count }
        r.groups = AlertGroup.make(s.engine.activeIncidents); r.checkedAt = Date(timeIntervalSinceNow: -70)
        r.network.name = Film.on ? "Home Wi-Fi" : "Maple House"; r.network.state = .normal; r.network.internetMs = 18; r.network.usualMs = 21; r.network.verdict = .safe; r.network.vpn = Film.on ? .none : .some
        r.network.localAddress = "192.168.1.24"; r.network.publicAddress = "203.0.113.42"
        var safe = SecuritySnapshot.empty
        safe.scanned = true; safe.fileVault = .ok; safe.sip = .ok; safe.gatekeeper = .ok; safe.firewall = .ok; safe.autoLogin = .ok; safe.guestAccount = .ok; safe.xprotect.automaticScans = true
        r.security = .make(safe, sharing: SharingState(on: [:]), incidents: s.engine.activeIncidents, allowed: [], wifi: .fine(name: "Home Wi-Fi", how: "WPA3", router: true), updates: .waiting(0))
        r.apps = 27; r.eventsToday = 4
        r.vitals.ready = true; r.vitals.down = 2.4 * 1_048_576; r.vitals.up = 320 * 1024
        r.vitals.cpu = 61; r.vitals.gpu = 5; r.vitals.cpuNote = "mostly Xcode"; r.vitals.memoryUsed = (full ? 63 : 46) << 30; if full { r.vitals.pressure = .critical; r.vitals.alerts[.memory] = false }; r.vitals.memoryTotal = 64 << 30
        r.vitals.battery = BatterySnapshot(percent: 79, isCharging: true, isPluggedIn: true, healthLabel: "Good", healthCondition: nil, timeToFullMinutes: 52, timeToEmptyMinutes: nil, healthPercent: 87, cycleCount: 208, designCapacitymAh: nil, fullChargeCapacitymAh: nil, temperatureC: nil, voltageV: nil, adapterWatts: nil, adapterName: nil)
        r.vitals.diskFree = 616_000_000_000; r.vitals.diskTotal = 1_995_000_000_000; r.vitals.celsius = 64; r.vitals.heat = "CPU"
        let mb = 1_048_576.0
        r.vitals.netIn = series(0.6 * mb, 0.3 * mb, [22: 2.9 * mb, 44: 1.2 * mb]); r.vitals.netOut = series(0.2 * mb, 0.1 * mb, [24: 0.5 * mb])
        r.vitals.cpuLine = series(48, 7, [22: 26, 40: 18]); r.vitals.gpuLine = series(6, 2, [40: 8])
        return r
    }
    private static func series(_ base: Double, _ wave: Double, _ peaks: [Int: Double]) -> [MetricSample] {
        let end = Date()
        return stride(from: 0, to: 64, by: 2).map { i in
            let near = peaks.map { $1 * exp(-pow(Double(i - $0) / 3, 2)) }.reduce(0, +), t = Double(i)
            return MetricSample(timestamp: end.addingTimeInterval(t - 62), value: max(0, base + wave * (sin(t * 1.7) + sin(t * 0.63 + 1)) / 2 + near))
        }
    }
}

/// The moments of the design "Home's AI map", with its made-up amounts.
@MainActor enum HomeAISamples {
    static func make(_ state: String) -> (Snapshot, AIBusy, [AIOddity]) {
        let now = FlowWatcher.minute(Date()); var s = Snapshot(), odd: [AIOddity] = [], level: [String: Double] = [:], past: [Int: Set<String>] = [:]
        s.watchedSince = Date(timeIntervalSinceNow: -3600); s.upTo = Int(Date().timeIntervalSince1970)
        func line(_ ai: String, _ place: String, mb: Double, at: ClosedRange<Int>, out: Double = 0, in inn: Double = 0) {
            let n = Double(at.count)
            s.lines.append(Line(engine: ai, via: nil, place: Place(name: place, sure: place.hasPrefix("203.") ? .unknown : .service), minutes: Dictionary(uniqueKeysWithValues: at.map { (now - $0, Bytes(rx: UInt64(mb * 8e4 / n), tx: UInt64(mb * 1e6 / n))) }), seconds: out + inn > 0 ? AISample.seconds(inn, out) : [:], info: RouteInfo(process: ai)))
        }
        func work(_ ai: String, _ l: Double, ago: Int = 0) { if l > 0 { level[ai] = l }; past[now - ago, default: []].insert(ai) }
        var running: Set = ["claude", "chatgpt", "ollama"], claude = (out: 46.0, in: 150.0, mb: 100.0), gpt = (out: 0.0, in: 0.0, mb: 25.0)
        switch state {
        case "aitwo": claude = (38, 190, 101); gpt = (90, 24, 27); work("claude", 0.8); work("chatgpt", 0.6)
        case "aidone": claude = (0, 0, 102); gpt = (0, 0, 27); work("claude", 0, ago: 1); work("chatgpt", 0, ago: 1)
        case "ailater": claude = (0, 0, 102); gpt = (0, 0, 27)
        case "aifour": claude = (60, 190, 120); gpt = (70, 20, 70); running = ["claude", "chatgpt", "gemini", "grok"]; line("gemini", "Google", mb: 20, at: 0...9, out: 14, in: 40); line("grok", "xAI", mb: 2, at: 0...9, out: 4, in: 12); work("claude", 0.8); work("chatgpt", 0.5); work("gemini", 0.35); work("grok", 0.4)
        case "aimodel": claude.mb = 0; gpt.mb = 0; work("ollama", 0.9)
        case "aiblind": work("claude", 0.6); work("chatgpt", 0, ago: 2)
        case "aistill": claude = (0, 0, 100); work("claude", 0.7); work("chatgpt", 0, ago: 2)
        case "aiodd":
            let who = Film.on ? "claude" : "chatgpt"; claude = (0, 0, 40)
            // On film it is still going on, as the alert above it says.
            if Film.on { line(who, "203.0.113.66", mb: 240, at: 0...9, out: 420, in: 3); gpt = (90, 24, 27); work(who, 0.8); work("chatgpt", 0.6) } else { line(who, "203.0.113.66", mb: 240, at: 6...9) }
            odd = AIFacts.oddities(s.lines, seen: [], watchingSince: .distantPast)
        case "noai": running = []
        default: work("claude", 0.75); work("chatgpt", 0, ago: 2)
        }
        let quiet = state == "ailater" || state == "aiodd" && !Film.on ? 7 : 0
        if claude.mb > 0 { line("claude", "Anthropic", mb: claude.mb, at: quiet...55, out: claude.out, in: claude.in) }
        if gpt.mb > 0 { line("chatgpt", "OpenAI", mb: gpt.mb, at: quiet...40, out: gpt.out, in: gpt.in) }
        s.engines = ["claude", "chatgpt", "gemini", "grok", "ollama"].map { AIState(id: $0, name: Engine.named($0)?.name ?? $0, app: true, commandLine: true, running: running.contains($0), processes: running.contains($0) ? 20 : 0) }
        return (s, AIBusy(level: level, past: past), odd)
    }
}
#endif
