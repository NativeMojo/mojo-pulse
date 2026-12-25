#if DEBUG
import AIModel
import AppKit
import SwiftUI

/// The menu in the states of the design's boards, for comparing by eye. The
/// alerts come from `AlertPreviews`; everything else here is made up.
@MainActor enum HomeSamples {
    /// Stands in for the Mac while set.
    static var reading: HomeReading?

    /// Draws the menu alone, as tall as it wants to be. Returns nil for a
    /// state that is not known.
    static func show(_ state: String, _ router: PulseRouter, _ s: PulseServices) -> (view: AnyView, model: HomeModel)? {
        let model = HomeModel(), closed = !["", "serious", "offline", "all", "many"].contains(state)
        // Graph rows as the board has them, without touching this Mac's own choice.
        let store = UserDefaults(suiteName: "com.mojo.pulse.preview")!
        store.set(!closed, forKey: "vitals.expand.network"); store.set(!closed, forKey: "vitals.expand.cpu"); store.set(state == "memory", forKey: "vitals.expand.memory"); store.set(state.hasPrefix("plans") || state == "live", forKey: "vitals.expand.plans")
        reading = nil
        switch state {
        case "live": model.opened(s)
        case "many", "manyall": AlertPreviews.alerts("many", router, s); reading = sample(s); model.listsAll = state == "manyall"
        case "serious": AlertPreviews.alerts("serious", router, s); reading = sample(s)
        case "clear", "ai", "checking", "memory", "plans", "plansnear", "plansout", "plansold", "planswait": AlertPreviews.alerts("empty", router, s); reading = sample(s)
        case "aiodd":
            AlertPreviews.alerts("empty", router, s)
            s.engine.resume([Incident(category: .security, severity: .watch, detectorID: "ai", templateKey: "ai.newPlace", context: ["name": Film.on ? "Claude" : "Codex", "program": Film.on ? "python" : "Codex", "place": "203.0.113.66", "sent": "240 MB"], signature: "ai:place:chatgpt:x", startedAt: Date())])
            reading = sample(s)
        case "charger", "chargerbad":
            let b = PreviewFakes.charger(state == "charger" ? "losing" : "almostempty")!, f = b.fall!
            AlertPreviews.alerts("empty", router, s)
            s.engine.resume([Incident(category: .battery, severity: f.isAlmostEmpty ? .issue : .watch, detectorID: "charger", templateKey: f.isAlmostEmpty ? "battery.chargerCritical" : "battery.charger", context: ChargerDetector.context(b, f, .empty, Date()), signature: "battery:charger", startedAt: f.since)])
            reading = sample(s); reading!.vitals.battery = b; reading!.vitals.alerts = [.battery: f.isAlmostEmpty]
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
            if closed, state != "checking" { r.vitals.neural = .init(watts: 2.1, since: Date(timeIntervalSinceNow: -250)) }
            switch state {
            case "clear", "ai", "memory", "plans", "plansnear", "plansout", "plansold", "planswait": r.eventsToday = 1
            case "aiodd", "charger", "chargerbad": r.eventsToday = 2
            case "checking":
                r.checking = true; r.checkedAt = nil; r.security = nil; r.eventsToday = 0; r.vitals.ready = false; r.vitals.celsius = nil; r.vitals.neural = nil
                r.network.verdict = nil; r.network.internetMs = nil; r.network.state = .learning; r.checkingNetwork = true
            case "offline", "nolink":
                r.network.offline = true; r.network.offlineSince = Calendar.current.date(bySettingHour: 14, minute: 14, second: 0, of: Date()); r.network.router = .answers(2); r.network.hasLink = state == "offline"
                r.vitals.netIn = r.vitals.netIn.enumerated().map { MetricSample(timestamp: $1.timestamp, value: $0 < 38 ? $1.value : 0) }; r.vitals.netOut = r.vitals.netOut.enumerated().map { MetricSample(timestamp: $1.timestamp, value: $0 < 38 ? $1.value : 0) }
            default: break
            }
            if state.hasPrefix("ai") || state.hasPrefix("plans") || state.hasPrefix("charger") || (state.hasPrefix("update") && !state.hasPrefix("updatebusy")) {
                func p(_ id: String, _ used: Int?, _ text: String, _ until: String? = nil) -> HomePlan { HomePlan(id: id, name: Engine.named(id)!.name, used: used, text: text, until: until) }
                r.plans = [p("claude", 34, "resets 5:40 PM", "5:40 PM"), p("chatgpt", 61, "resets Friday", "Fri"), p("gemini", 12, "resets Monday", "Mon"), p("grok", 9, "resets Jan 20", "Jan 20")]
                switch state {
                case "plansnear": r.plans![0] = p("claude", 92, "resets 5:40 PM", "5:40 PM")
                case "plansout": r.plans![0] = p("claude", 100, "resets 5:40 PM", "5:40 PM")
                case "plansold": r.plans = [p("claude", nil, "read 2 days ago"), p("chatgpt", 51, "resets Dec 30", "Dec 30"), p("gemini", nil, "signed out"), p("grok", 0, "resets Jan 20", "Jan 20")]
                case "planswait": r.plans = r.plans!.map { p($0.id, nil, HomePlan.checking) }
                default: break
                }
                var snap = AIPreview.sample(), odd: [AIOddity] = []
                if state == "aiodd" {
                    let now = FlowWatcher.minute(Date())
                    snap.lines.append(Line(engine: Film.on ? "claude" : "chatgpt", via: nil, place: Place(name: "203.0.113.66", sure: .unknown), minutes: [now: Bytes(rx: 9_000_000, tx: 240_000_000)], info: RouteInfo(process: "codex")))
                    odd = AIFacts.oddities(snap.lines, seen: [], watchingSince: .distantPast)
                }
                r.ai = .make(snap, oddities: odd, learning: false, blind: false)
            }
            r.security = r.checking ? nil : r.security
            reading = r
        }
        return (AnyView(HomeMenu(s: s, model: model, actions: HomeActions()).defaultAppStorage(store)), model)
    }

    private static func sample(_ s: PulseServices) -> HomeReading {
        var r = HomeReading()
        let full = s.engine.activeIncidents.contains { $0.category == .memory }
        r.scene = AlertLook.scene ?? AlertScene(); r.quiet = s.engine.memory.kept(now: Date()).reduce(0) { $0 + $1.events.count }
        r.groups = AlertGroup.make(s.engine.activeIncidents); r.checkedAt = Date(timeIntervalSinceNow: -70)
        r.network.name = "Home Wi-Fi"; r.network.state = .normal; r.network.internetMs = 18; r.network.usualMs = 21; r.network.verdict = .safe; r.network.vpn = !Film.on
        var safe = SecuritySnapshot.empty
        safe.scanned = true; safe.fileVault = .ok; safe.sip = .ok; safe.gatekeeper = .ok; safe.firewall = .ok; safe.autoLogin = .ok; safe.guestAccount = .ok; safe.xprotect.automaticScans = true
        r.security = .make(safe, sharing: SharingState(on: [:]), incidents: s.engine.activeIncidents, allowed: [], wifi: .fine(name: "Home Wi-Fi", how: "WPA3", router: true), updates: .waiting(0))
        r.apps = 27; r.processes = 1027; r.eventsToday = 4
        r.vitals.ready = true; r.vitals.down = 28 * 1024; r.vitals.up = 16 * 1024; r.vitals.hourDown = 1.1 * 1_073_741_824; r.vitals.hourUp = 268 * 1_048_576
        r.vitals.cpu = 61; r.vitals.gpu = 5; r.vitals.cpuNote = "mostly Xcode"; r.vitals.memoryUsed = (full ? 63 : 46) << 30; if full { r.vitals.pressure = .critical; r.vitals.alerts[.memory] = false }; r.vitals.memoryTotal = 64 << 30
        r.vitals.battery = BatterySnapshot(percent: 79, isCharging: true, isPluggedIn: true, healthLabel: "Good", healthCondition: nil, timeToFullMinutes: 52, timeToEmptyMinutes: nil, healthPercent: 87, cycleCount: 208, designCapacitymAh: nil, fullChargeCapacitymAh: nil, temperatureC: nil, voltageV: nil, adapterWatts: nil, adapterName: nil)
        r.vitals.earbuds = PeripheralBatteryDevice(id: "a", name: "AirPods Pro", symbol: "airpodspro", modelName: "AirPods Pro", components: [.init(label: "Left", percent: 71, isCharging: false), .init(label: "Right", percent: 64, isCharging: false), .init(label: "Case", percent: 93, isCharging: false)], updatedAt: nil, isEarbuds: true)
        r.vitals.diskFree = 616_000_000_000; r.vitals.diskTotal = 1_995_000_000_000; r.vitals.celsius = 64; r.vitals.heat = "CPU"
        r.vitals.netIn = series(6 * 1024, 3 * 1024, [22: 26 * 1024, 44: 20 * 1024]); r.vitals.netOut = series(4 * 1024, 1.6 * 1024, [24: 8 * 1024])
        r.vitals.cpuLine = series(38, 7, [30: 34, 52: 22]); r.vitals.gpuLine = series(6, 2, [40: 10]); r.vitals.memoryLine = series(46 * 1_073_741_824, 0.6 * 1_073_741_824, [:])
        return r
    }
    private static func series(_ base: Double, _ wave: Double, _ peaks: [Int: Double]) -> [MetricSample] {
        let end = Date()
        return (0..<60).map { i in
            let near = peaks.map { $1 * exp(-pow(Double(i - $0) / 3, 2)) }.reduce(0, +), t = Double(i)
            return MetricSample(timestamp: end.addingTimeInterval(t - 59), value: max(0, base + wave * (sin(t * 1.7) + sin(t * 0.63 + 1)) / 2 + near))
        }
    }
}
#endif
