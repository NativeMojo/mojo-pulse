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
    var apps = 0
    var eventsToday: Int?
    var vitals = HomeVitals()
    var ai: HomeStrip?
    /// nil when no AI here has a plan that can be read.
    var plans: [HomePlan]?
    /// Pulse's own update, the version it is about, and the one running now.
    var update: UpdateCard?, found: PulseVersion?, version = ""
    /// Useful things that are still off, asked about once. For people who had
    /// Pulse before it asked on the first start.
    var more: Int?
    /// Pulse checks add-ons now: said once, with a way into the tour.
    var addOns: AddOnTourText.Card?
    /// nil when there is nothing to say: no add-ons here, or the check is off.
    var addOnLine: HomeAddOnLine?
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
    private var offlineSince: Date? { groups.first(where: Self.isConnection)?.lead.startedAt ?? network.offlineSince }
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
            return HomeHead(tone: .watch, title: network.hasLink ? "No internet" : "Not connected",
                            text: (offlineSince.map { "Since \(AlertWords.moment($0, now: now, calendar: calendar, inSentence: true)). " } ?? "") + "Pulse is still watching this Mac.")
        case .serious:
            let g = seriousGroup!, text = AlertText.make(g, scene: scene, now: now, calendar: calendar)
            // Its card says what it is.
            if g.key == "addons.bad" { let n = groups.count(where: \.isSerious); return HomeHead(tone: .serious, title: n == 1 ? "1 thing to do now" : "\(n) things to do now", text: text.when) }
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

    /// Only on a calm Mac, and never beside news about Pulse itself.
    var showsMore: Bool { more != nil && update == nil && state == .clear }
    /// One such card at a time.
    var showsAddOns: Bool { addOns != nil && more == nil && update == nil && state == .clear }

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
        if state == .clear, update != nil || showsMore || showsAddOns { room -= 1; offline = true }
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
            text = StartupItems(g.incidents).sub(room: 42)
        case "event.crash", "battery.charger", "battery.chargerCritical": text = t.when
        case "event.panic":
            if let n = g.context["times"], let days = g.context["days"] { title = "Restarted by itself \(n) times"; text = "In \(days) day\(days == "1" ? "" : "s"). " + (scene.update == nil ? t.when : "A macOS update may fix it") }
        case "memory.warn", "memory.critical", "swap.heavy", "swap.severe":
            text = [t.sub, AlertWords.size(g.context)].compactMap { $0 }.joined(separator: ", ")
        case "security.insecureWifi" where g.context["vpn"] == VPNUse.some.rawValue:
            text = "\(g.context["ssid"].map { $0.count > 20 ? "This Wi-Fi" : AlertWords.upperFirst($0) } ?? "This Wi-Fi") is open, and your VPN carries only some traffic"
        case "ai.newPlace":
            title = "\(g.context["name"] ?? "An AI") is sending a lot of data"
            text = "Over \(g.context["sent"] ?? "50 MB") to a new address in 10 minutes"
        default: if t.title.hasPrefix(t.sub) { text = t.when }
        }
        return HomeAlertRow(group: g, icon: g.icon, tone: g.tone, title: title, text: text)
    }
    private static func day(_ d: Date, _ now: Date, _ calendar: Calendar) -> String { calendar.isDate(d, inSameDayAs: now) ? "today" : AlertWords.day(d, now: now, calendar: calendar) }

    // MARK: The way into the window

    /// One of the three small cards at the bottom.
    struct Place: Equatable { let page: PulsePage, icon: String, name: String, text: String; var tone: PKTone? }

    var places: [Place] {
        [securityPlace,
         Place(page: .processes, icon: "list.bullet", name: "Processes", text: "\(apps.formatted()) \(apps == 1 ? "app" : "apps")"),
         Place(page: .history, icon: "clock", name: "History", text: eventsToday.map { $0 == 0 ? "Nothing yet" : "\($0.formatted()) today" } ?? "Not available")]
    }

    // MARK: The network and its two addresses

    var net: HomeNet {
        guard network.hasLink else {
            return HomeNet(icon: "wifi", tone: .neutral, name: "Not connected", text: "No Wi-Fi and no cable", inside: HomeAddress(label: "Private IP", word: HomeAddress.none), outside: HomeAddress(label: "Public IP", word: HomeAddress.none))
        }
        let wifi = network.onWiFi, name = !wifi ? "Connected by cable" : network.name == "Wi-Fi" || network.name.isEmpty ? "This Wi-Fi" : network.name
        let vpn = network.vpn.words, open = wifi && network.security.hasPrefix("Open") ? "open Wi-Fi, " : ""
        let (text, tone): (String, PKTone) = if stopped { ("Connected, no internet", .watch) } else {
            switch network.verdict {
            case .safe: ("Safe, \(vpn)", .ok)
            case .caution: ("Take care, \(open)\(vpn)", .watch)
            case .risky: ("Not safe, \(open)\(vpn)", .serious)
            case nil: checkingNetwork ? ("Checking this network", .neutral) : wifi ? ("Not checked yet, \(vpn)", .neutral) : (vpn, .ok)
            }
        }
        // The address the internet sees belongs to the VPN while web pages go through it.
        let out = stopped ? nil : network.publicAddress
        return HomeNet(icon: wifi ? "wifi" : "cable.connector", tone: tone, name: name, text: text,
                       inside: HomeAddress(label: "Private IP", value: network.localAddress, word: HomeAddress.none),
                       outside: HomeAddress(label: out != nil && network.vpn == .web ? "Public IP, from VPN" : "Public IP", value: out,
                                            word: stopped ? HomeAddress.none : network.checkingPublic ? "Looking it up" : "Could not check"))
    }

    /// What the Security page counts as still to review.
    private var openSecurity: [SecurityReport.Item] {
        guard securityOn, !checking, let r = security else { return [] }
        return r.fixes
    }

    private var securityPlace: Place {
        func p(_ text: String, _ tone: PKTone? = nil) -> Place { Place(page: .security, icon: "shield", name: "Security", text: text, tone: tone) }
        guard securityOn else { return p("Checks are off") }
        guard !checking, let r = security else { return p("Checking") }
        let open = openSecurity, serious = open.count { $0.tone == .serious }
        if serious > 0 { return p("\(serious) serious", .serious) }
        if !open.isEmpty { return p("\(open.count) to fix") }
        if r.parts.contains(where: { $0.state == .checking }) { return p("Checking") }
        return p(r.unread == 0 ? "All fine" : "\(r.unread) not checked")
    }
}

// MARK: - The line about add-ons

/// How many add-ons this Mac has, and whether one of them needs a look. It never says "safe".
struct HomeAddOnLine: Equatable {
    var name: String, text: String, tone: PKTone? = nil
    /// Pulse compared them with the list.
    var isLookedUp = false
    /// The one thing to look at. nil opens all of them.
    var open: String?

    static func make(_ m: AddOnMemory, looks: Bool, now: Date) -> HomeAddOnLine? {
        guard looks else { return nil }
        guard m.since != nil else { return HomeAddOnLine(name: "Add-ons", text: "Looking at them now") }
        let r = AddOnReading(m, looks: looks, now: now), n = r.waiting.count, one = n == 1 ? r.waiting.first : nil
        guard r.total > 0 || n > 0 else { return nil }
        func line(_ text: String, _ tone: PKTone? = nil, _ open: String? = nil) -> HomeAddOnLine { HomeAddOnLine(name: AddOnText.full(r.total, "add-on"), text: text, tone: tone, isLookedUp: m.list != nil, open: open) }
        if r.bad > 0 { return line("\(r.bad) known to be bad", .serious, r.bad == 1 ? r.waiting.first : nil) }
        if let k = r.keysLeft { return line("\(AddOnText.full(k, "key")) to change", .watch, one) }
        if n > 0 { return line("\(n) to look at", .watch, one) }
        return line(m.list == nil ? "Not looked up yet" : "None known to be bad")
    }
}

// MARK: - The list of all alerts

/// One alert in the list inside the menu, with the two things most people do.
struct HomeListItem: Identifiable, Equatable {
    enum Act: Equatable { case allow, dismiss, page(PulsePage), around(AroundWhere.Goal), app(String), addOn(String), alert, open(URL) }
    struct Choice: Equatable { let label: String, act: Act }
    struct Line: Equatable { let name: String, text: String }
    let group: AlertGroup, title: String, text: String, lines: [Line], more: Int, moreNames: String, choices: [Choice]
    var id: String { group.id }

    static func make(_ g: AlertGroup, scene: AlertScene = AlertScene(), now: Date = Date(), calendar: Calendar = .current) -> HomeListItem {
        let t = AlertText.make(g, scene: scene, now: now, calendar: calendar), n = g.incidents.count
        func item(_ text: String, lines: [Line] = [], more: Int = 0, moreNames: String = "", _ choices: Choice...) -> HomeListItem { HomeListItem(group: g, title: ["around.", "apps.", "addons."].contains(where: g.key.hasPrefix) ? t.row : t.title, text: text, lines: lines, more: more, moreNames: moreNames, choices: choices) }
        let details = Choice(label: "See details", act: .alert)
        switch g.key {
        case "security.unexpectedListener", "security.devServerExposed":
            return item("Other devices can connect to it", Choice(label: "Allow this app", act: .allow), Choice(label: "See ports", act: .page(.ports)))
        case "security.persistenceNew":
            let all = StartupItems.order(g.incidents), lines = all.prefix(3).map { i in let s = StartupItem(i.context); return Line(name: s.name, text: "\(s.brief), \(AlertWords.dayName(i.startedAt, short: true, now: now, calendar: calendar))") }
            let items = StartupItems(g.incidents)
            return item(items.product == nil ? n == 1 ? "It now runs when you log in" : "They now run when you log in" : items.sub(), lines: lines, more: n - lines.count, moreNames: AlertWords.list(all.dropFirst(3).map { StartupItem($0.context).name }),
                        Choice(label: n == 1 ? "Allow it" : "Allow all \(n)", act: .allow), Choice(label: n == 1 ? "Review it" : "Review each", act: .alert))
        case "system.updatesPending":
            guard let url = IncidentTemplates.softwareUpdateURL else { break }
            return item(t.sub, Choice(label: "Not now", act: .dismiss), Choice(label: "Open Software Update", act: .open(url)))
        case "event.crash":
            return item(t.when, Choice(label: "Dismiss", act: .dismiss), Choice(label: g.context["report"] == nil ? "See details" : "See report", act: .alert))
        // Drawn as warm cards with a picture. The first choice is the main one.
        case "around.stranger", "around.copy": return item(g.key == "around.copy" ? "Both call themselves \u{201C}\(t.sub)\u{201D}." : "\(t.sub).", Choice(label: "See details", act: .around(.device(g.context["id"] ?? ""))), Choice(label: "I know it", act: .allow))
        case "around.camera": return item("\(t.sub).", Choice(label: "Where to look", act: .alert), Choice(label: "Hide", act: .allow))
        case "around.tracker":
            let n = g.context["places"].flatMap(Int.init) ?? 2, today = calendar.isDate(g.lead.startedAt, inSameDayAs: now)
            return item("Not yours. It was at \(n) places with you\(today ? " today" : "").", Choice(label: "See where", act: .around(.air(.along))), Choice(label: "I know it", act: .allow))
        case "around.flag":
            let see = Choice(label: "See details", act: .around(g.context["key"] == "air" ? .near(g.context["id"] ?? "") : .device(g.context["id"] ?? "")))
            if g.context["what"] == "used" { return AroundText.isShared(g.context["text"] ?? "") ? IncidentTemplates.sharingURL.map { item("\(t.sub).", see, Choice(label: "Sharing settings", act: .open($0))) } ?? item("\(t.sub).", see) : item("\(t.sub).", see) }
            return item("\(t.sub).", see, Choice(label: "That is fine", act: .allow))
        case "around.input": return item("\(t.sub).", Choice(label: "I added it", act: .allow), Choice(label: "Details", act: .around(.air(.paired))))
        case "apps.maker", "apps.hidden", "apps.person":
            let yes = ["apps.maker": "I know", "apps.hidden": "That is fine"][g.key] ?? "I know it"
            return item("\(t.sub).", Choice(label: "See details", act: .app(g.context["id"] ?? "")), Choice(label: yes, act: .allow))
        case let k where k.hasPrefix("addons."):
            let see = Choice(label: k == "addons.bad" ? "See what to do" : k == "addons.keys" ? "Go on" : "See details", act: .addOn(g.context["id"] ?? ""))
            return k == "addons.bad" ? item(t.sub, see) : item(t.sub, see, Choice(label: AddOnText.yes(k), act: .allow))
        case "ai.newPlace", "ai.newTool":
            return item(HomeReading.row(g, scene: scene, now: now, calendar: calendar).text, Choice(label: "Allow", act: .allow), Choice(label: "See AI activity", act: .page(.ai)))
        default: break
        }
        // Something serious is not waved away from a list: it is opened.
        let text = HomeReading.row(g, scene: scene, now: now, calendar: calendar).text
        return g.isSerious ? item(text, details) : item(text, Choice(label: "Dismiss", act: .dismiss), details)
    }
}

// MARK: - How the Mac is doing

struct HomeVitals {
    /// Two readings have been taken, so rates mean something.
    var ready = false
    var down = 0.0, up = 0.0
    var cpu = 0.0, gpu: Double?, cpuNote = ""
    var neural: Engine?, media: Engine?
    var memoryUsed: UInt64 = 0, memoryTotal: UInt64 = 0, pressure = MemoryPressure.normal
    var battery: BatterySnapshot?, earbuds: PeripheralBatteryDevice?, otherBattery: NeediestBattery?
    var diskFree: UInt64 = 0, diskTotal: UInt64 = 0
    var celsius: Double?, thermalState = ThermalState.nominal, heat: String?
    /// Parts of the Mac an alert is open about, and whether it is serious.
    var alerts: [IncidentCategory: Bool] = [:]
    var netIn: [MetricSample] = [], netOut: [MetricSample] = [], cpuLine: [MetricSample] = [], gpuLine: [MetricSample] = []

    struct Engine: Equatable { var watts: Double, since: Date? }
}

/// One of the two live tiles: a number, what goes with it, and a chart.
struct HomeTile: Equatable {
    let icon: String, name: String
    /// nil while there is no number; `word` says why.
    var value: String?, unit = "", word = "Measuring"
    /// Beside the number, below it, and at the end of that second line.
    var note = "", second = "", side = ""
    /// Colors the words beside the numbers when something is wrong.
    var tone: PKTone?

    var spoken: String { [name, value.map { "\($0) \(unit)" } ?? word, note.nonEmpty, second.nonEmpty, side.nonEmpty, tone == nil ? nil : "needs a look"].compactMap { $0 }.joined(separator: ", ") }
}

/// One small gauge. It has a color and a word only when something is wrong.
struct HomeGauge: Equatable, Identifiable {
    enum Kind: String { case memory, battery, disk, thermal }
    let kind: Kind, icon: String, name: String
    var value = "–", part = 0.0
    /// nil when all is well, neutral when it is not known.
    var tone: PKTone? = .neutral
    var note = "", charging = false
    /// The rest, for someone who points at it.
    var more = ""
    var id: Kind { kind }

    var spoken: String { [name, value == "–" ? "not known" : value, note.nonEmpty, more.nonEmpty].compactMap { $0 }.joined(separator: ", ") }
}

/// A line under the gauges, there only while it matters.
struct HomeExtra: Equatable, Identifiable {
    struct Part: Equatable { let text: String; var tone = PKTone.neutral }
    let icon: String, name: String, parts: [Part], page: PulsePage
    var id: String { name }
}

/// The network in use, and the two addresses of this Mac.
struct HomeNet: Equatable { let icon: String, tone: PKTone, name: String, text: String, inside: HomeAddress, outside: HomeAddress }

/// An address that one click copies, or the word that stands in for it.
struct HomeAddress: Equatable {
    static let none = "None right now"
    let label: String; var value: String?; var word = ""
}

/// The plan that is closest to running out.
struct HomePlanLine: Equatable { let name: String, used: Int, text: String, tone: PKTone? }

extension HomeReading {
    private func alert(_ calm: PKTone?, _ kinds: [IncidentCategory]) -> PKTone? {
        let found = kinds.compactMap { vitals.alerts[$0] }
        return found.isEmpty ? calm : found.contains(true) || calm == .serious ? .serious : .watch
    }

    func internetTile(now: Date = Date(), calendar: Calendar = .current) -> HomeTile {
        var t = HomeTile(icon: "globe", name: "Internet")
        guard network.hasLink, !stopped else {
            t.word = network.hasLink ? "No internet" : "Not connected"
            t.second = offlineSince.map { "Since \(AlertWords.moment($0, now: now, calendar: calendar, inSentence: true))" } ?? ""
            return t
        }
        guard vitals.ready else { return t }
        (t.value, t.unit) = NetText.rate(vitals.down)
        t.second = NetText.rateText(vitals.up)
        let ms = network.internetMs.map { "\(NetText.ms($0)) ms" }, slow = network.state == .degraded || network.state == .rough
        t.side = slow ? ["slow", ms].compactMap { $0 }.joined(separator: ", ") : network.state == .normal || network.state == .learning ? ms ?? "" : ""
        t.tone = alert(slow ? .watch : nil, [.network])
        return t
    }

    var processorTile: HomeTile {
        var t = HomeTile(icon: "cpu", name: "Processor")
        guard vitals.ready else { return t }
        t.value = "\(Int(vitals.cpu.rounded()))"; t.unit = "%"; t.note = vitals.cpuNote
        t.second = vitals.gpu.map { "GPU \(Int($0.rounded()))%" } ?? ""
        t.tone = alert(nil, [.cpu])
        return t
    }

    var gauges: [HomeGauge] { [memoryGauge, batteryGauge, diskGauge, thermalGauge].compactMap { $0 } }

    /// A gauge that is wrong always says so in a word.
    private func gauge(_ g: HomeGauge, _ calm: PKTone?, _ word: String, _ kinds: IncidentCategory...) -> HomeGauge {
        var g = g; g.tone = alert(calm, kinds); g.note = g.tone == nil ? "" : calm == nil ? "needs a look" : word
        return g
    }

    private var memoryGauge: HomeGauge {
        var g = HomeGauge(kind: .memory, icon: "memorychip", name: "Memory")
        guard vitals.memoryTotal > 0 else { return g }
        func gb(_ b: UInt64) -> String { "\(Int((Double(b) / 1_073_741_824).rounded()))" }
        g.value = gb(vitals.memoryUsed) + " GB"; g.part = Double(vitals.memoryUsed) / Double(vitals.memoryTotal)
        g.more = "\(gb(vitals.memoryUsed)) of \(gb(vitals.memoryTotal)) GB used"
        let word = vitals.pressure == .critical ? "full" : "nearly full"
        return gauge(g, vitals.pressure == .normal ? nil : .watch, word, .memory, .swap)
    }

    /// nil on a Mac without a battery.
    private var batteryGauge: HomeGauge? {
        guard let b = vitals.battery else { return nil }
        var g = HomeGauge(kind: .battery, icon: b.percent > 87 ? "battery.100percent" : b.percent > 62 ? "battery.75percent" : b.percent > 37 ? "battery.50percent" : b.percent > 12 ? "battery.25percent" : "battery.0percent", name: "Battery")
        g.value = "\(b.percent)%"; g.part = Double(b.percent) / 100; g.charging = b.isCharging && b.fall == nil
        g.more = b.fall != nil ? "" : b.isCharging ? "charging" : b.isPluggedIn ? "on power" : b.timeToEmptyMinutes.flatMap { $0 > 0 ? "about \(BatteryText.clock($0)) left" : nil } ?? "on battery"
        if let f = b.fall { return gauge(g, f.isAlmostEmpty ? .serious : .watch, "losing charge", .battery) }
        return gauge(g, b.percent <= 15 && !b.isCharging ? .watch : nil, "low", .battery)
    }

    private var diskGauge: HomeGauge {
        var g = HomeGauge(kind: .disk, icon: "internaldrive", name: "Disk free")
        guard vitals.diskTotal > 0 else { return g }
        let free = StorageSize.parts(vitals.diskFree), all = StorageSize.parts(vitals.diskTotal), left = Double(vitals.diskFree) / Double(vitals.diskTotal)
        g.value = "\(free.0) \(free.1)"; g.part = 1 - left; g.more = "of \(all.0.hasSuffix(".0") ? String(all.0.dropLast(2)) : all.0) \(all.1)"
        return gauge(g, left <= 0.1 ? .watch : nil, "nearly full", .disk)
    }

    private var thermalGauge: HomeGauge {
        var g = HomeGauge(kind: .thermal, icon: "thermometer.medium", name: "Thermal")
        guard let c = vitals.celsius else {
            // Some Macs do not tell their temperature, only whether they slow down.
            guard vitals.ready else { return g }
            let slowed = vitals.thermalState == .serious || vitals.thermalState == .critical
            g.value = slowed ? "Hot" : "Normal"; g.part = slowed ? 1 : 0
            return gauge(g, slowed ? .watch : nil, "slowed down", .thermal)
        }
        // The same steps as the Thermal page. Below 60 °C no one part stands out.
        let word = c >= 95 ? "very hot" : c >= 80 ? "hot" : c >= 50 ? "warm" : "cool"
        let from = ["CPU": "from the CPU", "GPU": "from the GPU", "Neural Engine": "from AI work", "Media Engine": "from video"][c >= 60 ? vitals.heat ?? "" : ""]
        g.value = "\(Int(c.rounded()))°"; g.part = min(1, max(0, c / 110)); g.more = [c >= 80 ? nil : word, from].compactMap { $0 }.joined(separator: ", ")
        return gauge(g, c >= 95 ? .serious : c >= 80 ? .watch : nil, word, .thermal)
    }

    /// Earphones while they are connected, another device that is running low on
    /// a Mac without a battery, and the parts of the chip that only now work.
    func extras(now: Date = Date()) -> [HomeExtra] {
        guard vitals.ready else { return [] }
        var out: [HomeExtra] = []
        if let d = vitals.earbuds {
            out.append(HomeExtra(icon: "airpods", name: d.name, parts: d.components.map { c in .init(text: "\(c.label ?? "Battery") \(c.percent)%", tone: c.isCharging ? .ok : c.percent <= 10 ? .serious : c.percent <= 20 ? .watch : .neutral) }, page: .battery))
        }
        if vitals.battery == nil, let o = vitals.otherBattery, o.percent <= 20, !o.isCharging, o.deviceName != vitals.earbuds?.name {
            out.append(HomeExtra(icon: "battery.25percent", name: o.deviceName, parts: [.init(text: "\(o.percent)%", tone: o.percent <= 10 ? .serious : .watch)], page: .battery))
        }
        for (e, icon, name) in [(vitals.neural, "pulse", "Neural Engine"), (vitals.media, "film", "Media Engine")] {
            guard let e else { continue }
            let minutes = e.since.map { max(1, Int(now.timeIntervalSince($0) / 60)) }
            out.append(HomeExtra(icon: icon, name: name, parts: [.init(text: minutes.map { $0 < 60 ? "busy \($0) min" : "busy \($0 / 60) hr" } ?? "quiet now"), .init(text: String(format: "%.1f W", e.watts))], page: .thermal))
        }
        return out
    }

    /// nil when no plan is known, or no AI is running.
    var planLine: HomePlanLine? {
        guard let ai, ai.open > 0, let top = (plans ?? []).filter({ $0.used != nil }).max(by: { $0.used! < $1.used! }), let used = top.used else { return nil }
        // "4 PM" says as much as "4:00 PM".
        let until = top.until?.replacing(/:00(?=\s[AP]M)/, with: "")
        return HomePlanLine(name: "\(top.name) plan", used: used, text: "\(used)% used" + (until.map { ", resets \($0)" } ?? ""), tone: used >= 100 ? .serious : used >= 80 ? .watch : nil)
    }
}

// MARK: - The AI strip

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

/// The small picture of what AI is doing: up to three tools that work or did a
/// moment ago, each with the place it moves most to. It follows the AI page: a
/// dot is data, and a tool that was quiet for five minutes is not in it.
struct HomeStrip: Equatable {
    struct Row: Equatable, Identifiable {
        var ai: String, name: String
        /// How hard it works, 0 to 1. Nothing when it is quiet.
        var level = 0.0
        /// Where it moves most to, and what moved there in the newest seconds.
        var place: String?, seconds: [Int: Bytes] = [:], odd = false
        var id: String { ai }
    }
    var rows: [Row] = []
    /// How many AI tools are running, and what is said about them.
    var open: Int, working = "", sent: UInt64 = 0, odd = false, learning = false
    /// Connections could not be read, so nothing can be said about them.
    var blind = false
    /// Who was here last, while none is running.
    var last: String?
    /// Seconds before this one are complete.
    var upTo = 0
    /// One quiet line instead of the picture.
    var folded = true

    var title: String { open == 0 ? "No AI tools running" : working }
    var text: String {
        if open == 0, !odd { return last ?? "" }
        if odd { return "See where the data is going" }
        if blind { return "Can’t see connections right now" }
        if sent == 0 { return "Nothing sent this hour" }
        return "\(AIFacts.size(sent)) sent this hour" + (learning ? "" : ", nothing unusual")
    }

    /// nil when no AI was ever seen here: there is nothing to show.
    /// `since`: when the menu opened, so nothing leaves while someone looks.
    /// `folded`: what was settled then. nil decides it now.
    static func make(_ s: Snapshot?, busy: AIBusy, oddities: [AIOddity], learning: Bool, blind: Bool, seen: [AISeen] = [], since: Date? = nil, folded: Bool? = nil, now: Date = Date(), calendar: Calendar = .current) -> HomeStrip? {
        guard let s else { return nil }
        let running = s.engines.filter(\.running), minute = FlowWatcher.minute(now), hour = minute - 59, from = FlowWatcher.minute(min(since ?? now, now)) - AIMapLayout.quietAfter
        let lines = blind ? [] : s.lines.filter { $0.place.name != "Your network" }
        func strange(_ l: Line) -> Bool { oddities.contains { $0.ai == l.engine && $0.place == l.place.name && $0.via == l.via } }
        let all: [(row: Row, sent: UInt64)] = s.engines.compactMap { e in
            let mine = lines.filter { $0.engine == e.id }, level = busy.level[e.id] ?? 0, odd = mine.first(where: strange)
            // An open app never stops talking completely, so what counts is work.
            guard level > 0 || odd != nil || (from...minute).contains(where: { busy.was(e.id, mine, in: $0) }) else { return nil }
            var row = Row(ai: e.id, name: e.name, level: level)
            // Everything it moved to one place, through any program.
            let there = Dictionary(grouping: mine, by: \.place.name).mapValues { $0.reduce(UInt64(0)) { $0 + $1.total(since: from).total } }
            if let name = odd?.place.name ?? there.filter({ $0.value > 0 }).max(by: { ($0.value, $1.key) < ($1.value, $0.key) })?.key {
                let to = mine.filter { $0.place.name == name }
                row.place = to[0].place.sure == .unknown ? "Unknown" : name; row.odd = odd != nil
                for l in to { for (t, b) in l.seconds { row.seconds[t, default: Bytes()].add(b) } }
            }
            return (row, mine.reduce(0) { $0 + $1.total(since: hour).tx })
        }
        // The three that matter most, always in the order of the AI page.
        let top = Set(all.sorted { ($0.row.odd ? 1 : 0, $0.row.level > 0 ? 1 : 0, $0.sent) > ($1.row.odd ? 1 : 0, $1.row.level > 0 ? 1 : 0, $1.sent) }.prefix(3).map(\.row.ai))
        let rank = Dictionary(uniqueKeysWithValues: Engine.all.enumerated().map { ($1.id, $0) })
        var h = HomeStrip(rows: all.map(\.row).filter { top.contains($0.ai) }.sorted { (rank[$0.ai] ?? 99, $0.name) < (rank[$1.ai] ?? 99, $1.name) }, open: running.count, odd: !oddities.isEmpty, learning: learning, blind: blind, upTo: s.upTo)
        h.folded = folded ?? (h.rows.isEmpty || running.isEmpty && !h.rows.contains(where: \.odd))
        if running.isEmpty {
            let last = seen.filter { $0.kind == .ai }.max { $0.last < $1.last }; if last == nil, h.rows.isEmpty { return nil }
            h.last = last.map { "\(Engine.named($0.ai)?.name ?? $0.ai) was last here\(calendar.isDate($0.last, inSameDayAs: now) ? ", at " : " ")\(AlertWords.moment($0.last, now: now, calendar: calendar, inSentence: true))" }
        } else {
            h.working = AIFacts.working(s.engines, busy: busy.contains); h.sent = lines.reduce(0) { $0 + $1.total(since: hour).tx }
        }
        return h
    }

    // MARK: The picture

    static let size = CGSize(width: 336, height: 68)
    /// The edge of the Mac, and where lines start and end.
    static let edge: CGFloat = 194, start: CGFloat = 104, end: CGFloat = 247
    static func heights(_ n: Int) -> [CGFloat] { n == 1 ? [34] : n == 2 ? [21, 47] : [14, 34, 54] }

    /// For `AIMotion`: one card and at most one line for each tool.
    var map: AIMapLayout {
        var m = AIMapLayout(); m.size = Self.size; m.upTo = upTo
        for (r, y) in zip(rows, Self.heights(rows.count)) {
            m.nodes.append(.init(id: .ai(r.ai), kind: .ai, name: r.name, frame: CGRect(x: 12, y: y - 8, width: 88, height: 16), level: r.level))
            if let p = r.place { m.flows.append(.init(id: r.ai, ai: r.ai, program: nil, place: .place(p), warn: r.odd, seconds: r.seconds)) }
        }
        return m
    }
    /// Something works or moves, so the picture does too.
    var moves: Bool { rows.contains { $0.level > 0 || AIMapLayout.moves($0.seconds, upTo: upTo) } }
}
