#if DEBUG
import AppKit

/// Made-up readings for the states this Mac can't show on demand. Only the
/// preview sets them, and none of this is in a release build.
@MainActor enum PreviewFakes {
    enum ProcessRead { case live, never, fails, sample }
    struct Battery { let mac: BatterySnapshot?, devices: [PeripheralBatteryDevice], access: PeripheralBatteryCollector.Access }

    static var processRead = ProcessRead.live
    static var inspectorTab = InspectorPage.Tab.overview
    static var range = HistoryRange.live
    /// Someone points at the charts here, as a share of their width.
    static var pointed: Double?
    static func moment(_ span: TimeInterval, end: Date) -> ChartMoment? { pointed.map { ChartMoment(at: end.addingTimeInterval(-span * (1 - $0)), end: end) } }
    static var hosts: [HostGroup]?
    static var tabs: (access: BrowserTabs.Access, tabs: [BrowserTab])?
    static var battery: Battery?
    static var batteryDay: [MetricRollupRow]?
    static var thermal: ThermalReadout?
    static var engines: EngineSnapshot?

    static func clear() { processRead = .live; inspectorTab = .overview; range = .live; pointed = nil; battery = nil; batteryDay = nil; thermal = nil; hosts = nil; tabs = nil; MyMaestro.previewInstalled = nil; MyMaestro.previewIntel = false; AIPreview.clear() }

    /// A Mac at work, for the site's pictures.
    static let sampleProcesses: (rows: [ProcViewerRow], apps: Set<Int>) = {
        func dev(_ who: String) -> TrustInfo { TrustInfo(label: .developerID("\(who) (ABCDE12345)"), teamID: "ABCDE12345", hardenedRuntime: true, notarized: true) }
        let apple = TrustInfo(label: .apple, teamID: nil, hardenedRuntime: true, notarized: false), none = TrustInfo(label: .unsigned, teamID: nil, hardenedRuntime: false, notarized: false)
        let apps: [(String, Double, Int, TrustInfo)] = [("Google Chrome", 38, 2_350, dev("Google LLC")), ("Claude", 24, 1_180, dev("Anthropic PBC")), ("Zoom", 21, 640, dev("Zoom Video Communications, Inc.")), ("Slack", 6.4, 890, TrustInfo(label: .macAppStore, teamID: nil, hardenedRuntime: true, notarized: false)), ("Xcode", 4.8, 3_100, apple), ("Music", 3.1, 410, apple), ("Mail", 1.2, 380, apple), ("Notes", 0.4, 210, apple), ("PDF Tools", 0.3, 160, none), ("Calendar", 0.2, 190, apple), ("Finder", 0.2, 240, apple), ("Preview", 0, 120, apple)]
        let small: [(String, Double, Int, TrustInfo)] = [("python3", 12, 320, TrustInfo(label: .adhoc, teamID: nil, hardenedRuntime: false, notarized: false)), ("node", 7.5, 540, dev("Node.js Foundation")), ("Dropbox", 1.1, 310, dev("Dropbox, Inc."))]
        var rows = apps.enumerated().map { i, a in ProcViewerRow(pid: 500 + i, ppid: 1, name: a.0, path: "/Applications/\(a.0).app/Contents/MacOS/\(a.0)", cpu: a.1, memBytes: UInt64(a.2) * 1_048_576, threads: 12, user: "me", trust: a.3) }
        rows += small.enumerated().map { i, a in ProcViewerRow(pid: 700 + i, ppid: 1, name: a.0, path: "/opt/tools/\(a.0)", cpu: a.1, memBytes: UInt64(a.2) * 1_048_576, threads: 8, user: "me", trust: a.3) }
        return (rows, Set(500..<(500 + apps.count)))
    }()

    /// A made-up week for the Performance page: quiet nights, busy days, one export.
    static func fillWeek(_ db: Database?) {
        guard let db else { return }
        let now = Date(), cal = Calendar.current; var wobble = 0.0
        for i in stride(from: 7 * 144, through: 0, by: -1) {
            let t = now.addingTimeInterval(Double(-i) * 600), h = Double(cal.component(.hour, from: t)) + Double(cal.component(.minute, from: t)) / 60, off = [1, 7].contains(cal.component(.weekday, from: t))
            let day = exp(-pow((h - 14) / 4.2, 2)) * (off ? 0.3 : 1); wobble = wobble * 0.8 + Double.random(in: -1...1)
            let export = i > 760 && i < 772 ? 1.0 : 0, cpu = max(2, 4 + 27 * day + 5 * wobble * (0.3 + day) + 48 * export), gpu = max(1, 3 + 15 * day + 4 * wobble * day + 60 * export)
            let mem = (17 + 14 * day + 1.2 * wobble + 6 * export) * 1_073_741_824, down = max(4, 30 + 900 * day + 420 * wobble * day) * 1024, up = max(2, 12 + 160 * day + 90 * wobble * day) * 1024
            for (k, v, hi) in [("cpu", cpu, min(100, cpu * 1.4)), ("gpu", gpu, min(100, gpu * 1.4)), ("mem", mem, mem), ("netIn", down, down * 1.5), ("netOut", up, up * 1.5)] { try? db.insertMetricRollup(metric: k, ts: t, min: v * 0.7, avg: v, max: hi) }
        }
    }

    /// A running browser if there is one, as on the board, else the busiest app.
    static func app(_ s: PulseServices) -> ProcInfo? {
        let browser = ["com.google.Chrome", "com.brave.Browser", "com.apple.Safari"].compactMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first }.first
        guard let b = browser, let path = b.executableURL?.path else { return s.processes.current.topByCPU.first }
        return ProcInfo(pid: Int(b.processIdentifier), name: b.localizedName ?? "Browser", path: path, cpuPercent: 0, memoryBytes: 0)
    }

    static func companies(flagged: Bool) -> [HostGroup] {
        func group(_ host: String, _ org: String, _ country: String, _ n: Int, _ risk: GeoInfo.Risk = .normal, _ tags: [String] = []) -> HostGroup {
            HostGroup(key: host, displayHost: host, org: org, countryCode: country, tags: tags, risk: risk,
                      endpoints: (0..<n).map { .init(pid: 1, proto: "tcp", local: "10.0.0.2:\(5000 + $0)", remote: "1.1.1.\($0):443", state: "ESTABLISHED", rttMs: 12, inRate: 900, outRate: 100) }, inRate: 900, outRate: 100, listening: false)
        }
        return [group("google.com", "Google LLC", "US", 14), group("fastly.net", "Fastly", "US", 6), group("amazonaws.com", "Amazon", "IE", 3)] + (flagged ? [group("bad.example", "Unlisted Hosting", "NL", 2, .alert, ["known attacker"])] : [])
    }

    static let fullBattery = Battery(
        mac: BatterySnapshot(percent: 79, isCharging: true, isPluggedIn: true, healthLabel: "Good", healthCondition: nil, timeToFullMinutes: 52, timeToEmptyMinutes: nil, healthPercent: 87, cycleCount: 208, designCapacitymAh: nil, fullChargeCapacitymAh: nil, temperatureC: nil, voltageV: nil, adapterWatts: nil, adapterName: nil),
        devices: [
            PeripheralBatteryDevice(id: "a", name: "AirPods Pro", symbol: "airpodspro", modelName: "AirPods Pro", components: [.init(label: "Left", percent: 92, isCharging: false), .init(label: "Right", percent: 18, isCharging: false), .init(label: "Case", percent: 64, isCharging: true)], updatedAt: Date().addingTimeInterval(-720), isEarbuds: true),
            PeripheralBatteryDevice(id: "m", name: "The mouse on the left side of the desk in the upstairs office", symbol: "magicmouse", modelName: "Magic Mouse", components: [.init(label: nil, percent: 8, isCharging: false)], updatedAt: nil, isEarbuds: false),
        ], access: .granted)

    /// A charger that is too small: 63% at 4:20 PM, less than half of it left now.
    static func charger(_ state: String) -> BatterySnapshot? {
        func mac(_ pct: Int, _ watts: Int?, _ flow: PowerFlow?, plugged: Bool = true, full: Int? = nil, empty: Int? = nil, fall: ChargeFall? = nil) -> BatterySnapshot {
            BatterySnapshot(percent: pct, isCharging: full != nil || fall != nil, isPluggedIn: plugged, healthLabel: "Good", healthCondition: nil, timeToFullMinutes: full, timeToEmptyMinutes: empty, healthPercent: 87, cycleCount: 208, designCapacitymAh: 8579, fullChargeCapacitymAh: 7450, temperatureC: nil, voltageV: nil, adapterWatts: watts, adapterName: nil, flow: flow, fall: fall)
        }
        let since = Date().addingTimeInterval(-87 * 60)
        let fall = ChargeFall(since: since, from: 63, low: 30, minutesLeft: 75, incoming: 60, used: 80)
        switch state {
        case "losing": return mac(30, 65, PowerFlow(incoming: 60, used: 80), fall: fall)
        case "almostempty": return mac(8, 65, PowerFlow(incoming: 60, used: 80), fall: ChargeFall(since: since, from: 63, low: 8, minutesLeft: 20, incoming: 60, used: 80, almostEmptyAt: Date()))
        case "blind": return mac(30, 65, nil, fall: ChargeFall(since: since, from: 63, low: 30, minutesLeft: 75))
        case "charging": return mac(79, 96, PowerFlow(incoming: 88, used: 34), full: 52)
        case "measuring": return mac(79, 96, PowerFlow(incoming: 0, used: 14), full: nil)
        case "full": return mac(100, 96, PowerFlow(incoming: 34, used: 34))
        case "unplugged": return mac(63, nil, PowerFlow(incoming: nil, used: 14), plugged: false, empty: 250)
        default: return nil
        }
    }
    static func chargerDay(_ state: String) -> [MetricRollupRow] {
        var v: [Double] = [77, 77, 76, 73, 68, 71, 57, 49, 72] + Array(repeating: 100, count: 23) + [99, 94, 91, 91, 86, 79, 74, 74, 71, 67, 63, 63]
        v += state == "losing" || state == "blind" ? [62, 52, 41, 30] : state == "almostempty" ? [55, 40, 24, 8] : state == "charging" || state == "measuring" ? [65, 70, 75, 79] : state == "full" ? [75, 86, 95, 100] : []
        let end = Date(), step = 86400 / Double(v.count - 1)
        return (0..<1440).map { m in
            let at = Double(m) * 60 / step, i = min(v.count - 2, Int(at)), x = v[i] + (v[i + 1] - v[i]) * (at - Double(i))
            return MetricRollupRow(ts: end.addingTimeInterval(Double(m) * 60 - 86400), min: x, avg: x, max: x)
        }
    }

    static func folder(_ path: String, _ name: String, _ inside: [(String, Double)]) -> DiskNode {
        let kids = inside.map { DiskNode(url: URL(fileURLWithPath: path).appendingPathComponent($0.0), name: $0.0, isDirectory: !$0.0.contains("."), size: Int64($0.1 * 1e9), children: []) }
        return DiskNode(url: URL(fileURLWithPath: path), name: name, isDirectory: true, size: kids.reduce(0) { $0 + $1.size }, children: kids.sorted { $0.size > $1.size })
    }

    static var home: DiskNode {
        let kids = [folder("/Users/me/Projects", "Projects", [("app", 300), ("video", 212)]), folder("/Users/me/Library", "Library", [("Caches", 140), ("Containers", 148)]),
                    folder("/Users/me/.docker", ".docker", [("data", 120)]), folder("/Users/me/.cache", ".cache", [("models", 66)]), folder("/Applications", "Applications", [("Xcode", 62), ("Other", 60)]),
                    folder("/Users/me/Movies", "Movies", [("a.mov", 96)]), folder("/Users/me/Documents", "Documents", [("Work", 80)]), folder("/Users/me/Downloads", "Downloads", [("b.dmg", 56)])]
        return DiskNode(url: FileManager.default.homeDirectoryForCurrentUser, name: "me", isDirectory: true, size: kids.reduce(0) { $0 + $1.size }, children: kids.sorted { $0.size > $1.size })
    }
}
#endif
