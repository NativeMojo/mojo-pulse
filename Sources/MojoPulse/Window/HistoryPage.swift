import SwiftUI

/// What happened, by day. Repeats of the same thing share a row.
struct HistoryPage: View {
    let s: PulseServices
    @EnvironmentObject var router: PulseRouter
    @ObservedObject private var history: HistoryStore
    @State private var filter = HistoryFilter.all
    @State private var search = ""
    @State private var log = HistoryLog()
    @State private var opened: Set<Date> = []

    init(s: PulseServices) { self.s = s; history = s.history }

    var body: some View {
        if let event = router.pastEvent { past(event) } else {
            page.kept("search", $search).kept("filter", $filter).onAppear(perform: rebuild)
                .onChange(of: history.all) { rebuild() }.onChange(of: filter) { rebuild() }.onChange(of: search) { rebuild() }
                .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: DispatchQueue.main)) { _ in rebuild() }
        }
    }

    private func rebuild() { log = HistoryLog.make(history.all, filter: filter, search: search) }

    private var subtitle: String {
        if history.all.isEmpty { return history.failed ? "Not available" : "No events yet" }
        return log.summary(searching: !search.isEmpty)
    }

    private var page: some View {
        PKPage("History", subtitle, flush: log.days.isEmpty, tools: {
            PKSearch(tool: "Search", text: $search)
            PKSegmented(HistoryFilter.allCases.map { ($0, $0.rawValue) }, selection: $filter)
        }) {
            if log.days.isEmpty { empty.frame(maxHeight: .infinity) } else {
                bars
                LazyVStack(alignment: .leading, spacing: 18) { ForEach(log.days) { day($0) } }
            }
        }
    }

    @ViewBuilder private var empty: some View {
        if history.all.isEmpty, history.failed {
            PKEmpty("exclamationmark.triangle", "Pulse could not read its history", "The record on this Mac did not open. Try again, or restart Pulse.") { Button("Try again") { history.refresh() }.buttonStyle(.pk) }
        } else if history.all.isEmpty {
            PKEmpty("clock", "Nothing has happened yet", "Pulse keeps a record of alerts, drops and changes here once it sees one.")
        } else {
            PKEmpty("clock", search.isEmpty ? "Nothing in this filter" : "Nothing matches", search.isEmpty ? "Choose All to see everything Pulse has recorded." : "Try another word, or choose All.")
        }
    }

    private var bars: some View {
        let top = max(1, log.week.map(\.count).max() ?? 1)
        return PKCard {
            HStack(alignment: .bottom, spacing: 10) {
                ForEach(log.week) { d in
                    VStack(spacing: 4) {
                        Text("\(d.count)").font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(PK.ink)
                        RoundedRectangle(cornerRadius: 4).fill(d.isToday ? PK.down : PK.track).frame(maxWidth: 64).frame(height: max(2, 54 * CGFloat(d.count) / CGFloat(top)))
                        Text(d.label).font(.system(size: 12)).foregroundStyle(PK.ink2)
                    }
                    .frame(maxWidth: .infinity).accessibilityElement(children: .ignore).accessibilityLabel("\(d.name), \(d.count) event\(d.count == 1 ? "" : "s")")
                }
            }
            .frame(height: 96, alignment: .bottom).padding(14)
        }
    }

    private func day(_ d: HistoryLog.Day) -> some View {
        let all = d.rows, shown = all.count <= 4 || opened.contains(d.date) || !search.isEmpty ? all : Array(all.prefix(3))
        return PKSection(d.title) {
            PKCard {
                ForEach(shown) { r in
                    Button { open(r.latest) } label: {
                        PKRow(r.title, sub: r.sub, last: r.id == shown.last?.id && shown.count == all.count) { PKTile(r.icon, r.tone) } trail: { Text(r.trail) }
                    }
                    .buttonStyle(PKRowButtonStyle()).accessibilityElement(children: .combine)
                }
                if shown.count < all.count {
                    Button { opened.insert(d.date) } label: {
                        PKRow("\(all.count - shown.count) more", last: true) { Text("Show"); PKIcon("chevron.right", size: 9).foregroundStyle(PK.ink3) }
                    }
                    .buttonStyle(PKRowButtonStyle())
                }
            }
        }
    }

    /// Something still going on belongs to Alerts; the rest opens here.
    private func open(_ r: IncidentRecord) {
        if s.engine.activeIncidents.contains(where: { $0.signature == r.signature }) { router.open(.alerts) { $0.alert = r.signature } } else { router.open(.history) { $0.pastEvent = r } }
    }

    /// Not drawn in the new design yet, so the old event view is used as it was.
    private func past(_ r: IncidentRecord) -> some View {
        PKPage("History", "One event") {
            PKCard { IncidentDetailView(record: r, engine: s.engine, onClose: { router.back() }) }.frame(width: 400).id(r.id)
        }
    }
}

// MARK: - The log, grouped

enum HistoryFilter: String, CaseIterable {
    case all = "All", security = "Security", performance = "Performance", network = "Network"
    func includes(_ c: IncidentCategory) -> Bool {
        switch self {
        case .all: true
        case .security: c == .security
        case .network: c == .network
        // Apps that quit and restarts are about how the Mac runs.
        case .performance: c != .security && c != .network
        }
    }
}

struct HistoryLog: Equatable {
    struct Row: Identifiable, Equatable { let latest: IncidentRecord; let icon: String, tone: PKTone, title: String, sub: String, trail: String; var id: UUID { latest.id } }
    struct Day: Identifiable, Equatable { let date: Date, title: String, rows: [Row]; var id: Date { date } }
    struct Bar: Identifiable, Equatable { let date: Date, label: String, name: String, count: Int, isToday: Bool; var id: Date { date } }
    var days: [Day] = [], week: [Bar] = []

    func summary(searching: Bool) -> String {
        if searching { let n = days.reduce(0) { $0 + $1.rows.count }; return n == 0 ? "No matches" : n == 1 ? "1 match" : "\(n) matches" }
        let n = week.reduce(0) { $0 + $1.count }
        return n == 0 ? "Nothing in the last 7 days" : n == 1 ? "1 event in 7 days" : "\(n) events in 7 days"
    }

    /// `records` come newest first, and stay that way.
    static func make(_ records: [IncidentRecord], filter: HistoryFilter = .all, search: String = "", now: Date = Date(), calendar: Calendar = .current) -> HistoryLog {
        let words = search.lowercased().split(separator: " ").map(String.init)
        var dates: [Date] = [], keys: [Date: [String]] = [:], byKey: [Date: [String: [IncidentRecord]]] = [:]
        for r in records where filter.includes(r.category) && (words.isEmpty || matches(r, words)) {
            let d = calendar.startOfDay(for: r.startedAt), k = HistoryText.group(r)
            if keys[d] == nil { dates.append(d) }
            if byKey[d]?[k] == nil { keys[d, default: []].append(k) }
            byKey[d, default: [:]][k, default: []].append(r)
        }
        var log = HistoryLog()
        log.days = dates.sorted(by: >).map { d in
            Day(date: d, title: title(d, now: now, calendar: calendar), rows: keys[d]!.map { HistoryText.row(byKey[d]![$0]!, now: now, calendar: calendar) })
        }
        let today = calendar.startOfDay(for: now), counts = Dictionary(uniqueKeysWithValues: log.days.map { ($0.date, $0.rows.count) })
        log.week = (0..<7).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }.map { d in
            Bar(date: d, label: d == today ? "Today" : AlertWords.weekday(d, short: true, calendar: calendar), name: d == today ? "Today" : AlertWords.weekday(d, calendar: calendar), count: counts[d] ?? 0, isToday: d == today)
        }
        return log
    }

    private static func title(_ d: Date, now: Date, calendar: Calendar) -> String {
        let n = calendar.dateComponents([.day], from: d, to: calendar.startOfDay(for: now)).day ?? 0
        return switch n {
        case ...0: "Today"; case 1: "Yesterday"; case 2..<7: AlertWords.weekday(d, calendar: calendar)
        default: "\(AlertWords.weekday(d, short: true, calendar: calendar)), \(AlertWords.day(d, now: now, calendar: calendar))"
        }
    }

    private static func matches(_ r: IncidentRecord, _ words: [String]) -> Bool {
        let t = HistoryText.words([r]), hay = ([t.title, t.sub] + ["name", "process", "app", "path", "ssid", "net", "launchedBy", "port", "place"].compactMap { r.context[$0] }).joined(separator: " ").lowercased()
        return words.allSatisfy(hay.contains)
    }
}

/// The words for something that already happened.
enum HistoryText {
    private static let builders: Set<String> = ["rustc", "cargo", "swift-frontend", "swiftc", "swift-build", "swift-driver", "clang", "clang++", "clangd", "cc1", "cc1plus", "gcc", "g++", "ld", "ld-prime", "lld", "go", "compile", "link", "tsc", "esbuild", "javac", "kotlinc", "gradle", "xcodebuild", "make", "ninja", "cmake", "ibtoold", "actool"]
    static func isBuild(_ name: String?) -> Bool { name.map { builders.contains($0.lowercased()) } ?? false }

    /// Records with the same key on the same day share a row.
    static func group(_ r: IncidentRecord) -> String {
        let c = r.context, k = r.templateKey
        switch k {
        case "cpu.runaway": return isBuild(c["name"]) ? "builds" : "cpu.runaway|\(c["name"] ?? "")"
        case "security.unexpectedListener", "security.devServerExposed": return "listener|\(c["process"] ?? "")"
        case "security.suspectProcess", "security.unsignedApp": return "suspect|\(c["name"] ?? "")"
        case "security.impersonation": return "fake|\(c["brand"] ?? "")"
        case "security.connFlagged", "network.connNewCountry": return "\(k)|\(c["name"] ?? "")"
        case "event.crash": return "crash|\(c["app"] ?? "")"
        case "around.stranger", "around.copy", "around.flag": return "\(k)|\(c["id"] ?? "")"
        case "around.input": return "\(k)|\(c["name"] ?? "")"
        case let k where k.hasPrefix("apps.") || k.hasPrefix("addons."): return "\(k)|\(c["id"] ?? "")"
        case "network.lan.newDevice": return "device|\(c["mac"] ?? c["who"] ?? "")"
        case "network.egress.change": return "egress|\(c["title"] ?? "")"
        case "security.exposedService", "security.exposedServiceRisky": return "sharing|\(c["services"] ?? "")"
        default:
            for family in ["cpu.sustained", "memory", "swap", "thermal"] where k.hasPrefix(family + ".") { return family }
            if k.hasPrefix("battery.charger") { return "battery.charger" }
            return k == "battery.low" || k == "battery.critical" ? "battery.charge" : k
        }
    }

    /// How long it lasted says something for these; for the rest the time does.
    private static func isTimed(_ k: String) -> Bool {
        k == "network.offline" || k == "network.degraded" || k == "engine.neural" || ["network.degrade.", "cpu.", "memory.", "swap.", "thermal.", "battery.charger"].contains { k.hasPrefix($0) }
    }

    static func row(_ all: [IncidentRecord], now: Date = Date(), calendar: Calendar = .current) -> HistoryLog.Row {
        let r = all[0], t = words(all), time = AlertWords.clock(r.startedAt, calendar: calendar), trail: String
        if isTimed(r.templateKey) {
            let longest = all.map { $0.duration(now: now) }.max() ?? 0
            trail = all.count > 1 ? "\(all.count) times" + (longest >= 1 ? ", longest \(AlertWords.length(longest))" : "") : r.isActive ? "Since \(time)" : longest >= 1 ? "\(time), \(AlertWords.length(longest))" : time
        } else { trail = all.count == 1 || r.templateKey == "security.persistenceNew" ? time : "\(all.count) times, last \(time)" }
        return HistoryLog.Row(latest: r, icon: icon(r), tone: tone(all), title: t.title, sub: t.sub, trail: trail)
    }

    private static func icon(_ r: IncidentRecord) -> String {
        AlertGroup(id: "", incidents: [Incident(category: r.category, severity: r.severity, detectorID: r.detectorID, templateKey: r.templateKey, signature: r.signature, startedAt: r.startedAt)]).icon
    }

    /// Gray for routine, amber for worth a look, red only for a real threat.
    static func tone(_ all: [IncidentRecord]) -> PKTone {
        let worst = all.map(\.severity).max() ?? .info, r = all[0]
        if worst == .issue, r.category == .security || r.templateKey == "event.diskFailing" { return .serious }
        let routine: Set<String> = ["cpu.runaway", "cpu.sustained.watch", "event.crash", "system.updatesPending", "network.connNewCountry", "engine.neural", "network.speedtest"]
        if all.allSatisfy({ $0.context["quiet"] != nil }) { return .neutral }
        return worst == .info || routine.contains(r.templateKey) ? .neutral : .watch
    }

    static func words(_ all: [IncidentRecord]) -> (title: String, sub: String) {
        let r = all[0], c = r.context
        func v(_ k: String) -> String? { AlertWords.value(c, k) }
        /// Every different value in the row, newest first.
        func each(_ k: String) -> [String] { all.reduce(into: []) { out, r in if let x = AlertWords.value(r.context, k), !out.contains(x) { out.append(x) } } }
        let net = v("net").map { "On \($0)" } ?? "On this network", ssid = v("ssid").map { "On \($0)" } ?? "On this network"
        func change() -> String { v("from").flatMap { a in v("to").map { "\($0) ms, usually \(a) ms" } } ?? net }

        switch r.templateKey {
        case "cpu.runaway":
            let by = each("launchedBy"), started = by.isEmpty ? nil : "started by \(AlertWords.list(by))"
            if isBuild(v("name")) { return ("Builds used a lot of CPU", [AlertWords.list(each("name")), started].compactMap { $0 }.joined(separator: ", ")) }
            return ("\(v("name") ?? "A program") used a lot of CPU", started.map(AlertWords.upperFirst) ?? (v("launch") == "standalone" ? "Not part of an open app" : v("pct").map { "Reached \($0)%" } ?? "For over a minute"))
        case "cpu.sustained.watch", "cpu.sustained.issue": return ("The CPU was busy", [v("pct").map { "\($0)%" }, v("topProcess").map { "mostly \($0)" }].compactMap { $0 }.joined(separator: ", ").nonEmpty ?? "All programs together")
        case "memory.warn", "memory.critical": return ("Memory ran low", v("used").flatMap { u in v("total").map { "\(u) of \($0) GB in use" } } ?? "macOS reported pressure")
        case "swap.heavy", "swap.severe": return ("Memory spilled to disk", v("used").map { "\($0) on disk" } ?? "Not enough free memory")
        case "thermal.serious", "thermal.critical": return (all.contains { $0.templateKey.hasSuffix("critical") } ? "This Mac overheated" : "This Mac ran hot", AlertWords.heat(c, past: true) ?? "It slowed down to cool off")
        case "engine.neural": return ("Neural Engine was busy", "In the background")
        case "network.offline": return ("Internet dropped", "No Wi-Fi or Ethernet connection")
        case "network.degraded": return ("Internet stopped getting through", "This Mac stayed connected")
        case "network.degrade.latency": return ("Internet was slow to respond", change())
        case "network.degrade.gateway": return ("Your router was slow to respond", change())
        case "network.degrade.dns": return ("Site lookups were slow", change())
        case "network.degrade.loss": return ("Some data got lost", v("pct").map { "\($0)% lost, \(AlertWords.lowerFirst(net))" } ?? net)
        case "network.degrade.bloat": return ("Internet lagged when busy", net)
        case "network.degrade.rough": return ("The network was slow", net)
        case "network.speedtest": return ("Network test", [v("down").map { "\($0) Mbps down" }, v("up").map { "\($0) up" }].compactMap { $0 }.joined(separator: ", ").nonEmpty ?? "Finished")
        case "network.egress.change": return (AlertWords.plain(v("title") ?? "Network changed"), AlertWords.plain(v("detail") ?? v("what") ?? "Your public address changed"))
        case "network.connNewCountry": return ("\(v("name") ?? "An app") connected to a new country", AlertWords.list(each("place")).nonEmpty ?? "Place unknown")
        case let k where k.hasPrefix("around."): return AroundText.past(k, c) ?? ("Something was around", ssid)
        case let k where k.hasPrefix("addons."): return AddOnText.past(k, c) ?? ("An add-on changed", v("name") ?? "")
        case let k where k.hasPrefix("apps."): return AppText.past(k, c) ?? ("An app changed", v("name") ?? "")
        case "network.lan.newDevice":
            let who = v("who") ?? "Unknown device"
            return who == "Unknown device" ? ("Unknown device joined", ssid) : ("\(who) joined", ssid)
        case "network.lan.gatewayMAC": return ("Your router's address changed", ssid)
        case "network.guestsApart": return ("\(AlertWords.upperFirst(v("ssid") ?? "this Wi-Fi")) hides guests from each other", "Pulse checked: the real router is answering")
        case "security.unexpectedListener", "security.devServerExposed":
            let ports = each("port"); return ("\(v("process") ?? "A program") opened to your network", ports.isEmpty ? "Port unknown" : "Port \(AlertWords.list(ports))")
        case "security.suspectProcess", "security.unsignedApp":
            let first = AlertWords.reasons(v("reasons")).first { $0.hasPrefix("is running from") }
            return ("\(v("name") ?? "A program") looked unusual", first.map { AlertWords.upperFirst(String($0.dropFirst(3))) } ?? "No known developer")
        case "security.impersonation": return ("Fake \(v("brand") ?? "app") found", AlertWords.place(v("path")).map { "Running from \($0.short)" } ?? "Not signed by its maker")
        case "security.connFlagged": return ("\(v("name") ?? "An app") reached a flagged server", v("place") ?? v("ip") ?? "Place unknown")
        case "security.persistenceNew":
            let names = each("name").map { AlertWords.startupName($0) }
            return (names.count > 1 ? "\(names.count) startup items added" : "Startup item added", AlertWords.list(names).nonEmpty ?? "Name unknown")
        case "system.updatesPending": return ("\(v("count") ?? "New") software update\(v("count") == "1" ? "" : "s") found", "Ready to install")
        case "battery.low", "battery.critical":
            let lowest = all.compactMap { $0.context["pct"].flatMap(Int.init) }.min()
            return ("Battery ran low", lowest.map { "Reached \($0)%" } ?? "Level unknown")
        case "battery.charger", "battery.chargerCritical":
            let falls = all.compactMap { r in r.context["from"].flatMap(Int.init).flatMap { a in r.context["low"].flatMap(Int.init).map { (from: a, to: $0) } } }
            return ("Charger could not keep up", falls.max { $0.from - $0.to < $1.from - $1.to }.map { "Battery fell from \($0.from)% to \($0.to)% while plugged in" } ?? "The battery ran down while plugged in")
        case "battery.serviceNeeded", "battery.health": return ("Battery is wearing out", v("health").map { "\($0)% of its original capacity" } ?? v("condition") ?? "Check its health")
        case "disk.low", "disk.critical": return ("Disk was getting full", v("freeGB").map { "\($0) GB free" } ?? "Little space left")
        case "event.crash": return ("\(v("app") ?? "An app") quit unexpectedly", v("reason").map(AlertWords.crashReason) ?? "No cause in the report")
        case "event.panic": return ("This Mac restarted by itself", v("cause").flatMap(PanicReport.Cause.init).map { AlertWords.upperFirst($0.words) } ?? "macOS stopped working")
        case "event.diskFailing": return ("Disk reported a failure", v("disk") ?? "The internal disk")
        case "security.exposedService", "security.exposedServiceRisky": return ("\(v("services") ?? "A sharing service") was open to your network", r.templateKey.hasSuffix("Risky") ? "On Wi-Fi that was not secure" : "Other devices could connect")
        case "security.insecureWifi": return ("Joined Wi-Fi that is not secure", v("ssid") ?? "Name unknown")
        case "security.riskyNetwork.arp": return ("A device posed as your router", ssid)
        case "security.riskyNetwork.dns": return ("Site lookups were redirected", ssid)
        case "security.riskyNetwork.tls": return ("Secure sites may have been read", ssid)
        case "security.xprotectDetection": return ("macOS found malware", v("status") ?? v("plugin") ?? "Found by Apple's scanner")
        default:
            let t = AlertText.make(AlertGroup(id: "", incidents: [Incident(category: r.category, severity: r.severity, detectorID: r.detectorID, templateKey: r.templateKey, context: c, signature: r.signature, startedAt: r.startedAt)]))
            return (t.row, t.sub)
        }
    }
}
