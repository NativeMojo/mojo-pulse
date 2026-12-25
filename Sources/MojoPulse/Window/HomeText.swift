import AIModel
import Foundation

/// Everything the menu bar menu says, worked out from one reading of the Mac.
/// No views and no reads here, so every state can be tested and drawn.
struct HomeReading {
    var groups: [AlertGroup] = []
    /// What was kept quiet this week.
    var quiet = 0
    var scene = AlertScene()
    /// The first security check has not finished.
    var checking = false
    var securityOn = true
    var checkedAt: Date?
    var network = NetworkReading(), checkingNetwork = false
    /// nil until everything the Security page counts has been read once.
    var security: SecurityPicture?
    var apps = 0, processes: Int?
    var eventsToday: Int?
    var vitals = HomeVitals()
    var ai: HomeStrip?
    /// nil when no AI here has a plan that can be read.
    var plans: [HomePlan]?
    /// Pulse's own update, the version it is about, and the one running now.
    var update: UpdateCard?, found: PulseVersion?, version = ""
}

// MARK: - The top of the menu

enum HomeState: Equatable { case clear, review, serious, checking, offline }

struct HomeHead: Equatable { let tone: PKTone, title: String, text: String }

/// The one serious problem that gets its own box.
struct HomeSerious: Equatable { let group: AlertGroup, before: String, name: String, after: String; var path: String?
    var button = "See what it is", showsApps = false }

struct HomeAlertRow: Identifiable, Equatable {
    /// The alert to open; nil for the line about the network itself.
    var group: AlertGroup?
    let icon: String, tone: PKTone, title: String, text: String
    /// Does the first step right here.
    var button: AlertButton?
    var id: String { group?.id ?? "network" }
}

extension HomeReading {
    /// The connection being down is told by the head and its own line, not by
    /// the alert that also reports it.
    private static func isConnection(_ g: AlertGroup) -> Bool { g.key == "network.offline" || g.key == "network.degraded" }
    private var stopped: Bool { network.offline || !network.hasLink || groups.contains(where: Self.isConnection) }
    private var seriousGroup: AlertGroup? { groups.first { $0.isSerious && !Self.isConnection($0) } }

    var state: HomeState {
        if seriousGroup != nil { return .serious }
        if stopped { return .offline }
        if AlertGroup.pressing(groups) > 0 { return .review }
        return checking ? .checking : .clear
    }

    /// "Checked 1 minute ago.", or why there is no such time.
    private func checked(_ now: Date) -> String {
        if !securityOn { return "Security checks are off." }
        guard let checkedAt else { return checking ? "The first check is still running." : "Some checks could not finish." }
        return "Checked \(AlertWords.ago(checkedAt, now: now))."
    }

    var listTitle: String { waiting == 1 ? "1 thing to review" : "\(waiting) things to review" }
    /// Kept for later: it does not make the Mac any less fine.
    private var later: Int { waiting - AlertGroup.pressing(groups) }

    func head(now: Date = Date(), calendar: Calendar = .current) -> HomeHead {
        switch state {
        case .clear:
            // An alert can be dismissed while the setting behind it stays off,
            // and Security goes on saying so. Don't claim more than it does.
            let open = openSecurity
            if case let n = open.count(where: { $0.tone == .serious }), n > 0 {
                return HomeHead(tone: .watch, title: n == 1 ? "1 thing to review" : "\(n) things to review", text: "See Security. \(checked(now))")
            }
            return HomeHead(tone: .ok, title: "Your Mac is fine", text: "\(later > 0 ? "\(later) thing\(later == 1 ? "" : "s") for when you have time" : open.isEmpty ? "Nothing needs you" : "No new alerts"). \(checked(now))")
        case .checking: return HomeHead(tone: .neutral, title: "Checking your Mac", text: "The first check is still running")
        case .review:
            // Said of a list only, and not when data may be leaving this Mac.
            let n = AlertGroup.pressing(groups), calm = n > 1 && !groups.contains { ["ai.newPlace", "security.connFlagged", "security.insecureWifi"].contains($0.key) }
            return HomeHead(tone: .watch, title: n == 1 ? "1 thing to do" : "\(n) things to do", text: (calm ? "None serious. " : "") + checked(now))
        case .offline:
            let since = groups.first(where: Self.isConnection)?.lead.startedAt ?? network.offlineSince
            return HomeHead(tone: .watch, title: network.hasLink ? "No internet" : "Not connected",
                            text: (since.map { "Since \(AlertWords.moment($0, now: now, calendar: calendar, inSentence: true)). " } ?? "") + "Pulse is still watching this Mac.")
        case .serious:
            let g = seriousGroup!, text = AlertText.make(g, scene: scene, now: now, calendar: calendar)
            guard g.key == "security.impersonation" else { return HomeHead(tone: .serious, title: text.title, text: text.when) }
            return HomeHead(tone: .serious, title: "A fake app is running", text: "Found \(AlertWords.ago(g.lead.startedAt, now: now, calendar: calendar))")
        }
    }

    func serious(now: Date = Date()) -> HomeSerious? {
        guard let g = seriousGroup else { return nil }
        let raw = g.context["path"], path = raw.flatMap { $0.hasPrefix("/") && !$0.contains("*") ? $0 : nil }
        guard g.key == "security.impersonation" else {
            if g.key == "battery.chargerCritical" {
                return HomeSerious(group: g, before: "", name: "", after: "This Mac uses more power than its \(g.context["charger"].map { "\($0) W " } ?? "")charger can give. Save your work, then pause or quit your busiest apps.", button: "See what to do", showsApps: true)
            }
            return HomeSerious(group: g, before: "", name: "", after: AlertText.make(g, scene: scene, now: now).what, path: path)
        }
        let brand = g.context["brand"] ?? "another app"
        return HomeSerious(group: g, before: "An app called ", name: brand,
                           after: " is running\(AlertWords.place(path).map { " from \($0.short)" } ?? ""), but \(AlertWords.maker(of: brand)) did not sign it.", path: path)
    }

    // MARK: Alerts

    /// The rows under the head, and how many alerts there are when some are
    /// left out. A box or a line about the network takes one row's room.
    func rows(now: Date = Date(), calendar: Calendar = .current) -> (rows: [HomeAlertRow], all: Int?) {
        var out: [HomeAlertRow] = [], left = groups
        switch state {
        case .serious: left.removeAll { $0.id == seriousGroup?.id }
        case .offline: left.removeAll(where: Self.isConnection); out = [connectionRow]
        default: break
        }
        // What can wait shows only when nothing else does.
        if state != .clear { left.removeAll { $0.place == .time } }
        var room = state == .serious ? 2 : 3 - (out.isEmpty ? 0 : 2), offline = !out.isEmpty
        // Pulse's own update has the first place, and the button to press.
        if state == .clear, update != nil { room -= 1; offline = true }
        out += left.prefix(room).enumerated().map { n, g in
            var r = Self.row(g, scene: scene, now: now, calendar: calendar)
            // One thing to press first; the rest look calmer.
            r.button = AlertButton.menu(for: g, scene: scene).map { AlertButton($0.act, $0.label, n == 0 && !offline && state != .serious ? .main : .plain) }
            return r
        }
        return (out, left.count > room ? waiting : nil)
    }

    private var connectionRow: HomeAlertRow {
        func r(_ title: String, _ text: String) -> HomeAlertRow { HomeAlertRow(group: nil, icon: "wifi", tone: .watch, title: title, text: text) }
        guard network.hasLink else { return r("This Mac is not on a network", "Join a Wi-Fi network or plug in a cable") }
        switch network.router {
        case .answers: return r("The problem is past your router", "Likely your provider, not this Mac")
        case .silent: return r("Your router does not answer", "Restarting it may help")
        case .unknown: return r("This Mac is connected", "Checking whether your router answers")
        }
    }

    static func row(_ g: AlertGroup, scene: AlertScene = AlertScene(), now: Date = Date(), calendar: Calendar = .current) -> HomeAlertRow {
        let t = AlertText.make(g, scene: scene, now: now, calendar: calendar)
        var title = t.title, text = t.sub
        switch g.key {
        case "security.unexpectedListener", "security.devServerExposed":
            let n = AlertWords.portCount(g.context["port"])
            text = (n == 0 ? "First seen " : n == 1 ? "1 port, first seen " : "\(n) ports, first seen ") + day(g.lead.startedAt, now, calendar)
        case "security.persistenceNew":
            let names = g.incidents.map { AlertWords.startupName($0.context["name"]) }
            text = AlertWords.list(names)
            // Long names must not cut off how many more there are.
            if text.count > 42, names.count > 2 { text = "\(names[0]) and \(names.count - 1) more" }
        case "event.crash", "battery.charger", "battery.chargerCritical": text = t.when
        case "event.panic":
            if let n = g.context["times"], let days = g.context["days"] { title = "Restarted by itself \(n) times"; text = "In \(days) day\(days == "1" ? "" : "s"). " + (scene.update == nil ? t.when : "A macOS update may fix it") }
        case "memory.warn", "memory.critical", "swap.heavy", "swap.severe":
            text = [t.sub, AlertWords.size(g.context)].compactMap { $0 }.joined(separator: ", ")
        case "ai.newPlace":
            title = "\(g.context["name"] ?? "An AI") is sending a lot of data"
            text = "Over \(g.context["sent"] ?? "50 MB") to a new address in 10 minutes"
        default: if t.title.hasPrefix(t.sub) { text = t.when }
        }
        return HomeAlertRow(group: g, icon: g.icon, tone: g.tone, title: title, text: text)
    }
    private static func day(_ d: Date, _ now: Date, _ calendar: Calendar) -> String { calendar.isDate(d, inSameDayAs: now) ? "today" : AlertWords.day(d, now: now, calendar: calendar) }

    // MARK: The four places

    struct Place: Equatable { let page: PulsePage, icon: String, name: String, text: String; var tone: PKTone? }

    var places: [Place] {
        [networkPlace, securityPlace,
         Place(page: .processes, icon: "list.bullet", name: "Processes", text: processes.map { "\(apps.formatted()) \(apps == 1 ? "app" : "apps"), \($0.formatted()) in all" } ?? "Counting"),
         Place(page: .history, icon: "clock", name: "History", text: eventsToday.map { $0 == 0 ? "Nothing yet" : $0 == 1 ? "1 event today" : "\($0.formatted()) events today" } ?? "Not available")]
    }

    private var networkPlace: Place {
        func p(_ text: String, _ tone: PKTone? = nil) -> Place { Place(page: .network, icon: "wifi", name: "Network", text: text, tone: tone) }
        guard network.hasLink else { return p("Not connected", .watch) }
        if stopped { return p("Connected, no internet", .watch) }
        let vpn = "VPN \(network.vpn ? "on" : "off")"
        // A long network name must not push the answer out of the card.
        let name = network.name == "Wi-Fi" || network.name.isEmpty ? "This Wi-Fi" : network.name.count > 20 ? network.name.prefix(18).trimmingCharacters(in: .whitespaces) + "…" : network.name
        switch network.verdict {
        case .safe: return p("\(name) is safe, \(vpn)")
        case .caution: return p("Take care on \(name), \(vpn)", .watch)
        case .risky: return p("\(name) is not safe, \(vpn)", .serious)
        case nil: return p(checkingNetwork ? "Checking this network" : network.onWiFi ? "\(name), \(vpn)" : "Connected by cable, \(vpn)")
        }
    }

    /// What the Security page counts as still to review.
    private var openSecurity: [SecurityReport.Item] {
        guard securityOn, !checking, let r = security else { return [] }
        return r.fixes
    }

    private var securityPlace: Place {
        func p(_ text: String, _ tone: PKTone? = nil) -> Place { Place(page: .security, icon: "shield", name: "Security", text: text, tone: tone) }
        guard securityOn else { return p("Checks are off") }
        guard !checking, let r = security else { return p("Checking protections") }
        let open = openSecurity, serious = open.filter { $0.tone == .serious }.count, rest = open.count - serious
        if serious > 0 { return p("\(serious) serious" + (rest > 0 ? ", \(rest) to fix" : ""), .serious) }
        if rest > 0 { return p("\(rest) to fix") }
        if r.parts.contains(where: { $0.state == .checking }) { return p("Checking protections") }
        let ok = r.parts.count - r.unread
        return p(r.unread == 0 ? "All \(ok) checks passing" : "\(ok) passing, \(r.unread) not checked")
    }
}

// MARK: - The list of all alerts

/// One alert in the list inside the menu, with the two things most people do.
struct HomeListItem: Identifiable, Equatable {
    enum Act: Equatable { case allow, dismiss, page(PulsePage), alert, open(URL) }
    struct Choice: Equatable { let label: String, act: Act }
    struct Line: Equatable { let name: String, text: String }
    let group: AlertGroup, title: String, text: String, lines: [Line], more: Int, choices: [Choice]
    var id: String { group.id }

    static func make(_ g: AlertGroup, scene: AlertScene = AlertScene(), now: Date = Date(), calendar: Calendar = .current) -> HomeListItem {
        let t = AlertText.make(g, scene: scene, now: now, calendar: calendar), n = g.incidents.count
        func item(_ text: String, lines: [Line] = [], more: Int = 0, _ choices: Choice...) -> HomeListItem { HomeListItem(group: g, title: t.title, text: text, lines: lines, more: more, choices: choices) }
        let details = Choice(label: "See details", act: .alert)
        switch g.key {
        case "security.unexpectedListener", "security.devServerExposed":
            return item("Other devices can connect to it", Choice(label: "Allow this app", act: .allow), Choice(label: "See ports", act: .page(.ports)))
        case "security.persistenceNew":
            let lines = g.incidents.prefix(3).map { Line(name: AlertWords.startupName($0.context["name"]), text: "\(AlertWords.startupSource($0.context["path"])), \(AlertWords.day($0.startedAt, now: now, calendar: calendar))") }
            return item(n == 1 ? "It now runs when you log in" : "They now run when you log in", lines: Array(lines), more: n - lines.count,
                        Choice(label: n == 1 ? "Allow it" : "Allow all \(n)", act: .allow), Choice(label: n == 1 ? "Review it" : "Review each", act: .alert))
        case "system.updatesPending":
            guard let url = IncidentTemplates.softwareUpdateURL else { break }
            return item(t.sub, Choice(label: "Not now", act: .dismiss), Choice(label: "Open Software Update", act: .open(url)))
        case "event.crash":
            return item(t.when, Choice(label: "Dismiss", act: .dismiss), Choice(label: g.context["report"] == nil ? "See details" : "See report", act: .alert))
        case "ai.newPlace", "ai.newTool":
            return item(HomeReading.row(g, scene: scene, now: now, calendar: calendar).text, Choice(label: "Allow", act: .allow), Choice(label: "See AI activity", act: .page(.ai)))
        default: break
        }
        // Something serious is not waved away from a list: it is opened.
        let text = HomeReading.row(g, scene: scene, now: now, calendar: calendar).text
        return g.isSerious ? item(text, details) : item(text, Choice(label: "Dismiss", act: .dismiss), details)
    }
}

// MARK: - Vitals

struct HomeVitals {
    /// Two readings have been taken, so rates mean something.
    var ready = false
    var down = 0.0, up = 0.0, hourDown = 0.0, hourUp = 0.0
    var cpu = 0.0, gpu: Double?, cpuNote = ""
    var neural: Engine?, media: Engine?
    var memoryUsed: UInt64 = 0, memoryTotal: UInt64 = 0, swap: UInt64 = 0, pressure = MemoryPressure.normal
    var battery: BatterySnapshot?, earbuds: PeripheralBatteryDevice?, otherBattery: NeediestBattery?
    var diskFree: UInt64 = 0, diskTotal: UInt64 = 0
    var celsius: Double?, thermalState = ThermalState.nominal, heat: String?
    /// Parts of the Mac an alert is open about, and whether it is serious.
    var alerts: [IncidentCategory: Bool] = [:]
    var netIn: [MetricSample] = [], netOut: [MetricSample] = [], cpuLine: [MetricSample] = [], gpuLine: [MetricSample] = [], memoryLine: [MetricSample] = [], swapLine: [MetricSample] = []

    struct Engine: Equatable { var watts: Double, since: Date? }
}

/// One line of the Vitals card.
struct HomeVital: Equatable {
    enum Kind: String { case network, cpu, neural, media, plans, memory, battery, disk, thermal }
    enum Part: Equatable { case big(String), unit(String), down, up, second(String), split, none }
    /// `fine` is drawn small and faint, so only trouble stands out.
    enum Dot: Equatable { case fine, waiting, watch, serious, engine, off }
    let kind: Kind, icon: String, name: String; var note = ""
    var value: [Part] = [.none], dot = Dot.fine

    var spoken: String {
        let v = value.map { switch $0 { case .big(let s), .second(let s): s; case .unit(let u): u; case .down: "down"; case .up: "up"; case .split: ", graphics"; case .none: "" } }.filter { !$0.isEmpty }.joined(separator: " ").replacingOccurrences(of: " ,", with: ",")
        let state: String? = switch dot { case .watch: "needs a look"; case .serious: "problem"; default: nil }
        return [name, note.nonEmpty, v.nonEmpty, state].compactMap { $0 }.joined(separator: ", ")
    }
}

extension HomeReading {
    private func dot(_ calm: HomeVital.Dot, _ kinds: IncidentCategory...) -> HomeVital.Dot {
        let found = kinds.compactMap { vitals.alerts[$0] }
        return found.isEmpty ? calm : found.contains(true) || calm == .serious ? .serious : .watch
    }

    var networkVital: HomeVital {
        var r = HomeVital(kind: .network, icon: "globe", name: "Network")
        guard network.hasLink, !stopped else {
            r.note = network.hasLink ? "no internet" : "not connected"; r.dot = .serious; return r
        }
        let ms = network.internetMs.map { "\(NetText.ms($0)) ms" }
        switch network.state {
        case .degraded: r.note = ms.map { "slow, \($0)" } ?? "slow"; r.dot = .watch
        case .rough: r.note = ms ?? "slow here"; r.dot = .watch
        case .normal: r.note = ms ?? "measuring"; r.dot = ms == nil ? .waiting : .fine
        case .learning: r.note = ms ?? "measuring"; r.dot = .waiting
        case .paused: r.note = "checks paused"; r.dot = .waiting
        case .off: r.note = ""; r.dot = .off
        case .offline: r.note = "no internet"; r.dot = .serious
        }
        guard vitals.ready else { r.note = "measuring"; r.dot = .waiting; return r }
        r.dot = dot(r.dot, .network)
        // One unit for both, the larger one's, so the note keeps its room.
        let unit = NetText.rate(max(vitals.down, vitals.up)).unit, size = unit == "KB/s" ? 1024.0 : unit == "MB/s" ? 1_048_576 : 1_073_741_824
        func amount(_ v: Double) -> String { unit == "KB/s" || v / size < 0.05 ? "\(Int((max(0, v) / size).rounded()))" : String(format: "%.1f", v / size) }
        r.value = [.down, .big(amount(vitals.down)), .up, .big(amount(vitals.up)), .unit(unit)]
        return r
    }

    var cpuVital: HomeVital {
        var r = HomeVital(kind: .cpu, icon: "cpu", name: vitals.gpu == nil ? "CPU" : "CPU · GPU", note: vitals.cpuNote)
        guard vitals.ready else { r.note = "measuring"; r.dot = .waiting; return r }
        r.dot = dot(.fine, .cpu)
        r.value = [.big("\(Int(vitals.cpu.rounded()))%")] + (vitals.gpu.map { [.split, .second("\(Int($0.rounded()))%")] } ?? [])
        return r
    }

    func engineVital(neural: Bool, now: Date = Date()) -> HomeVital {
        let e = (neural ? vitals.neural : vitals.media)
        let minutes = e?.since.map { max(1, Int(now.timeIntervalSince($0) / 60)) }
        return HomeVital(kind: neural ? .neural : .media, icon: neural ? "pulse" : "film", name: neural ? "Neural Engine" : "Media Engine",
                         note: minutes.map { $0 < 60 ? "busy \($0) min" : "busy \($0 / 60) hr" } ?? "quiet now", value: [.big(String(format: "%.1f", e?.watts ?? 0)), .unit("W")], dot: .engine)
    }

    var plansVital: HomeVital {
        var r = HomeVital(kind: .plans, icon: "gauge.with.needle", name: "AI plans")
        let known = (plans ?? []).filter { $0.used != nil }
        guard let top = known.max(by: { $0.used! < $1.used! }), let used = top.used else {
            let checking = plans?.contains { $0.text == HomePlan.checking } ?? false
            r.note = checking ? "checking" : "not known"; r.dot = checking ? .waiting : .off; return r
        }
        r.dot = used >= 100 ? .serious : used >= 80 ? .watch : .fine; r.value = [.big("\(used)"), .unit("%")]
        if used >= 80 { r.note = top.name + (top.until.map { ", until \($0)" } ?? "") } else if known.count == 1 { r.note = top.name } else { r.note = used == 0 ? "none used yet" : "\(top.name) is highest" }
        return r
    }

    var memoryVital: HomeVital {
        var r = HomeVital(kind: .memory, icon: "memorychip", name: "Memory")
        guard vitals.memoryTotal > 0 else { r.note = "measuring"; r.dot = .waiting; return r }
        func gb(_ b: UInt64) -> String { "\(Int((Double(b) / 1_073_741_824).rounded()))" }
        let calm: HomeVital.Dot
        switch vitals.pressure { case .normal: r.note = "no pressure"; calm = .fine; case .warn: r.note = "some pressure"; calm = .watch; case .critical: r.note = "full"; calm = .watch }
        r.dot = dot(calm, .memory, .swap); r.value = [.big(gb(vitals.memoryUsed)), .unit("of \(gb(vitals.memoryTotal)) GB")]
        return r
    }

    var batteryVital: HomeVital {
        guard let b = vitals.battery else {
            var r = HomeVital(kind: .battery, icon: "battery.75percent", name: "Battery", note: "no battery", dot: .off)
            if let o = vitals.otherBattery { r.note = o.deviceName; r.value = [.big("\(o.percent)"), .unit("%")]; r.dot = dot(o.percent <= 20 && !o.isCharging ? .watch : .fine, .battery) }
            return r
        }
        let icon = b.isCharging && b.fall == nil ? "battery.100percent.bolt" : b.percent > 87 ? "battery.100percent" : b.percent > 62 ? "battery.75percent" : b.percent > 37 ? "battery.50percent" : b.percent > 12 ? "battery.25percent" : "battery.0percent"
        let left = b.timeToEmptyMinutes.flatMap { $0 > 0 ? "about \(BatteryText.clock($0)) left" : nil }
        return HomeVital(kind: .battery, icon: icon, name: "Battery", note: b.fall != nil ? "losing charge" : b.isCharging ? "charging" : b.isPluggedIn ? "on power" : left ?? "on battery",
                         value: [.big("\(b.percent)"), .unit("%")], dot: dot(b.fall.map { $0.isAlmostEmpty ? .serious : .watch } ?? (b.percent <= 15 && !b.isCharging ? .watch : .fine), .battery))
    }

    /// "Left 71%", "Right 64%", "Case 93%"
    static func earbudParts(_ d: PeripheralBatteryDevice) -> [(text: String, tone: PKTone)] {
        d.components.map { c in ("\(c.label ?? "Battery") \(c.percent)%", c.isCharging ? .ok : c.percent <= 10 ? .serious : c.percent <= 20 ? .watch : .neutral) }
    }

    var diskVital: HomeVital {
        guard vitals.diskTotal > 0 else { return HomeVital(kind: .disk, icon: "internaldrive", name: "Disk", note: "measuring", dot: .waiting) }
        let free = StorageSize.parts(vitals.diskFree), all = StorageSize.parts(vitals.diskTotal), tight = Double(vitals.diskFree) / Double(vitals.diskTotal) <= 0.1
        let size = (all.0.hasSuffix(".0") ? String(all.0.dropLast(2)) : all.0) + " " + all.1
        return HomeVital(kind: .disk, icon: "internaldrive", name: "Disk", note: "of \(size)" + (tight ? ", nearly full" : ""), value: [.big(free.0), .unit("\(free.1) free")], dot: dot(tight ? .watch : .fine, .disk))
    }

    var thermalVital: HomeVital {
        var r = HomeVital(kind: .thermal, icon: "thermometer.medium", name: "Thermal")
        guard let c = vitals.celsius else {
            let slowed = vitals.thermalState == .serious || vitals.thermalState == .critical
            r.note = !vitals.ready ? "measuring" : slowed ? "slowed down to cool off" : "not slowing down"
            r.dot = vitals.ready ? dot(slowed ? .watch : .fine, .thermal) : .waiting
            return r
        }
        // The same steps as the Thermal page. Below 60 °C no one part stands out.
        let word = c >= 95 ? "very hot" : c >= 80 ? "hot" : c >= 50 ? "warm" : "cool"
        let from = ["CPU": "from the CPU", "GPU": "from the GPU", "Neural Engine": "from AI work", "Media Engine": "from video"][c >= 60 ? vitals.heat ?? "" : ""]
        r.note = [word, from].compactMap { $0 }.joined(separator: ", ")
        r.value = [.big("\(Int(c.rounded()))"), .unit("°C")]; r.dot = dot(c >= 95 ? .serious : c >= 80 ? .watch : .fine, .thermal)
        return r
    }

    /// "1.1 GB" for the past hour, in the same units as the rates above it.
    static func moved(_ bytes: Double) -> String {
        let mb = max(0, bytes) / 1_048_576
        if mb >= 1000 { return String(format: "%.1f GB", mb / 1024) }
        return mb >= 1 ? "\(Int(mb.rounded())) MB" : "\(Int((mb * 1024).rounded())) KB"
    }
}

// MARK: - The AI strip

/// The small picture of what AI is doing: up to three tools, each with the
/// place it sends most to.
/// How much of one AI's plan is used, and when it starts over.
struct HomePlan: Identifiable, Equatable {
    static let checking = "checking"
    let id: String, name: String
    /// Percent; nil when it is not known now.
    var used: Int? = nil
    var text: String
    /// When it starts over, in as few letters as possible.
    var until: String? = nil
    /// Every limit of this AI, one on a line.
    var all = ""

    /// The limit closest to running out speaks for its AI. A number read long
    /// ago is not shown, because more may have been used since; while the AI is
    /// being asked again, the last one stays up.
    static func make(_ ids: [String], _ access: Access?, asking: Bool, now: Date = Date(), calendar: Calendar = .current) -> [HomePlan] {
        AccessReader.withPlans.filter(ids.contains).map { id in
            var p = HomePlan(id: id, name: Engine.named(id)?.name ?? id, text: checking)
            // Claude cannot be asked: its number is whatever its own app last saved.
            let waiting = access == nil || asking && id != "claude"
            guard let ls = access?.limits[id], let newest = ls.map(\.asOf).max() else {
                if !waiting { p.text = access?.signIns[id] == nil ? "signed out" : "could not read" }
                return p
            }
            let open = ls.filter { $0.resets.map { $0 > now } ?? true }, current = open.filter { waiting || now.timeIntervalSince($0.asOf) <= 3600 }
            guard let l = current.max(by: { ($0.usedPercent, $0.resets ?? .distantPast) < ($1.usedPercent, $1.resets ?? .distantPast) }) else {
                if !waiting { p.text = open.isEmpty && now.timeIntervalSince(newest) <= 3600 ? "has reset" : "read \(ago(now.timeIntervalSince(newest)))" }
                return p
            }
            p.used = percent(l.usedPercent); p.until = l.resets.map { when($0, short: true, now, calendar) }
            p.text = l.resets.map { "resets \(when($0, short: false, now, calendar))" } ?? "read \(ago(now.timeIntervalSince(l.asOf)))"
            p.all = current.map { "\($0.name.prefix(1).uppercased() + $0.name.dropFirst()): \(percent($0.usedPercent))% used" }.joined(separator: "\n")
            return p
        }
    }

    /// Not called used up until it is.
    static func percent(_ v: Double) -> Int { v >= 100 ? 100 : min(99, max(0, Int(v.rounded()))) }
    static func ago(_ s: TimeInterval) -> String {
        let m = Int(s / 60); if m < 1 { return "just now" }; if m < 60 { return "\(m) min ago" }
        let h = m / 60; return h < 24 ? "\(h) hr ago" : h < 48 ? "1 day ago" : "\(h / 24) days ago"
    }
    /// A time today, a day this week, or a date.
    static func when(_ d: Date, short: Bool, _ now: Date, _ calendar: Calendar) -> String {
        var f = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: d)).day ?? 0
        f = days == 0 ? f.hour().minute() : days < 7 ? f.weekday(short ? .abbreviated : .wide) : f.day().month(.abbreviated)
        return d.formatted(f)
    }
}

struct HomeStrip: Equatable {
    struct Row: Equatable, Identifiable { let ai: String, name: String, place: String?, sent: UInt64, received: UInt64, odd: Bool; var id: String { ai } }
    /// `open` counts the AI tools running, `working` the ones that sent or
    /// received something this hour.
    var rows: [Row], open: Int, working = 0, sent: UInt64, odd = false, learning = false
    /// Connections could not be read, so nothing can be said about them.
    var blind = false

    var title: String {
        if open == 0 { return "No AI tools open" }
        let n = working > 0 ? working : open
        return "\(n) AI \(n == 1 ? "tool" : "tools") \(working > 0 ? "at work" : "open")"
    }
    var text: String {
        if odd { return "See where the data is going" }
        if blind { return "Can’t see connections right now" }
        if sent == 0 { return "Nothing sent this hour" }
        return "\(AIFacts.size(sent)) sent this hour" + (learning ? "" : ", nothing unusual")
    }

    /// nil when no AI is running: there is nothing to show. `always` keeps the
    /// strip while the menu is open, even when the last AI quits.
    static func make(_ s: Snapshot?, oddities: [AIOddity], learning: Bool, blind: Bool, always: Bool = false, now: Date = Date()) -> HomeStrip? {
        guard let s else { return nil }
        let running = s.engines.filter(\.running)
        guard !running.isEmpty || always else { return nil }
        let from = FlowWatcher.minute(now) - 59
        let lines = blind ? [] : s.lines.filter { $0.place.name != "Your network" && $0.total(since: from).total > 0 }
        let all = running.map { e -> Row in
            let mine = lines.filter { $0.engine == e.id }
            let strange = mine.first { l in oddities.contains { $0.ai == l.engine && $0.place == l.place.name && $0.via == l.via } }
            guard let l = strange ?? mine.max(by: { $0.total(since: from).tx < $1.total(since: from).tx }) else { return Row(ai: e.id, name: e.name, place: nil, sent: 0, received: 0, odd: false) }
            // Everything this AI moved to that place, through any program.
            let there = mine.filter { $0.place.name == l.place.name }.reduce(Bytes()) { $0 + $1.total(since: from) }
            return Row(ai: e.id, name: e.name, place: l.place.sure == .unknown ? "Unknown" : l.place.name, sent: there.tx, received: there.rx, odd: strange != nil)
        }
        // The three that matter most, kept in the order they are listed everywhere else.
        let top = Set(all.sorted { ($0.odd ? 1 : 0, $0.sent) > ($1.odd ? 1 : 0, $1.sent) }.prefix(3).map(\.ai))
        return HomeStrip(rows: all.filter { top.contains($0.ai) }, open: running.count, working: all.count { $0.place != nil }, sent: lines.reduce(0) { $0 + $1.total(since: from).tx },
                         odd: !oddities.isEmpty, learning: learning, blind: blind)
    }
}
