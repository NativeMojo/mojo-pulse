import Foundation

/// Why something was kept quiet.
enum AlertQuiet: String, Sendable {
    /// This app or network does it often, and it always ended by itself.
    case usual
    /// It has not lasted long enough to matter.
    case short
    /// The same thing was already shown before.
    case seen
    /// A tool the user runs started it, or a tool's own folder holds it.
    case tool
    /// A background part, not an app the user has open.
    case helper
    /// Pulse looked further and found nothing wrong.
    case checked
    /// The user said so within the last day.
    case dismissed
    /// Only good to know.
    case noted
    /// New here, but many other Macs see it too. Only for a busy processor.
    case others
}

/// What one alert is about, the same across restarts, updates and new numbers.
/// Everything Pulse learns is learned per subject.
enum AlertSubject {
    @MainActor private static var roots: [String: String?] = [:]

    @MainActor
    static func key(template: String, signature: String, context c: [String: String]) -> String {
        switch template {
        case "cpu.runaway": return "cpu|" + (c["name"] ?? signature)
        case "event.crash": return "crash|" + (c["app"] ?? signature)
        case "event.panic": return "restart"
        case "security.devServerExposed", "security.unexpectedListener":
            return "port|" + program(c["process"] ?? "", c)
        case "security.suspectProcess": return "unusual|" + program(c["name"] ?? "", c)
        case "security.persistenceNew": return "startup|" + (c["name"] ?? signature)
        case "network.connNewCountry": return "country|" + (c["name"] ?? signature)
        case "security.insecureWifi": return "wifi|" + (c["ssid"] ?? signature)
        case "battery.low", "battery.critical", "battery.charger", "battery.chargerCritical": return "battery"
        case "disk.low", "disk.critical": return "disk"
        case "network.offline", "network.degraded": return "internet"
        default:
            if template.hasPrefix("network.degrade.") { return "internet" }
            if ["cpu.sustained", "memory.", "swap.", "thermal."].contains(where: template.hasPrefix) { return "load" }
            return signature
        }
    }

    /// A busy Mac kept quiet because other Macs know it, by the app that kept it busy.
    static func others(_ app: String) -> String { "others|" + app }

    /// Coming back within this is the same event.
    static func gap(_ key: String) -> TimeInterval {
        if key == "load" || key == "internet" { return 15 * 60 }
        if key == "restart" || key == "battery" { return 3600 }
        if key.hasPrefix("wifi|") { return 12 * 3600 }
        return 30 * 60
    }

    /// The app, or the project a script belongs to. A project's servers and
    /// helpers are one subject, whatever file or port they use today.
    @MainActor
    private static func program(_ name: String, _ c: [String: String]) -> String {
        let path = c["path"] ?? name, command = c["cmd"]
        let script = c["script"] ?? command.flatMap { TrustEvaluator.scriptPath(command: $0) { nil } }
        let key = ToolIdentity.suspectKey(name: name, path: path, command: command, scriptPath: script, bundleID: nil, projectRoot: root)
        // Code typed on the command line is different every time.
        return key.hasPrefix("inline:") ? "inline:" + name.lowercased() : key
    }

    /// The project folder a file is in.
    @MainActor
    static func root(_ path: String) -> String? {
        let folder = (path as NSString).deletingLastPathComponent
        if let known = roots[folder] { return known }
        let found = ToolIdentity.gitProjectRoot(of: path)
        roots[folder] = .some(found)
        return found
    }
}

/// What this Mac did before: every alert it had, what became of it, and what the
/// user answered. Read once at launch, then kept up to date as things happen.
@MainActor
final class AlertMemory: ObservableObject {
    /// One alert, or one that was kept quiet.
    struct Event: Equatable {
        let id: UUID
        let signature: String
        let template: String
        let key: String
        var severity: IncidentSeverity
        var start: Date
        var end: Date?
        /// How long it really went on, without the pauses.
        var busy: TimeInterval?
        var quiet: AlertQuiet?
        var context: [String: String]
    }

    /// Events of one subject that belong together.
    struct Run: Equatable {
        var start: Date
        var end: Date?
        var busy: TimeInterval
        var severity: IncidentSeverity
        var last: Event
        var ids: [UUID]
    }

    struct Answer: Equatable { let feedback: IncidentFeedback; let at: Date }

    /// The history could not be read, so nothing here can be trusted as "never".
    @Published private(set) var failed = false
    /// Goes up when something changed that a page may show.
    @Published private(set) var version = 0

    private var events: [String: [Event]] = [:]
    private var place: [UUID: String] = [:]
    private var answers: [String: [Answer]] = [:]
    private var runs: [String: [Run]] = [:]
    private var load: (() throws -> ([IncidentRecord], [String: [Answer]]))?
    private let defaults: UserDefaults?

    nonisolated static let limit = 12_000

    init(load: (() throws -> ([IncidentRecord], [String: [Answer]]))? = nil, defaults: UserDefaults? = nil) {
        self.load = load
        self.defaults = defaults
        alwaysTell = Set(defaults?.stringArray(forKey: Self.tellKey) ?? [])
        reload()
    }

    convenience init(database: Database?, defaults: UserDefaults? = .standard) {
        self.init(load: { [weak database] in
            guard let database else { throw Database.DBError.prepareFailed }
            return (try database.fetchRecentIncidents(limit: Self.limit), try database.fetchAnswers())
        }, defaults: defaults)
    }

    func reload() {
        guard let load else { return }
        do {
            let (records, said) = try load()
            events = [:]; place = [:]; runs = [:]; since = nil; answers = said
            // One signature is always about one subject, and working that out reads
            // the disk, so do it once each.
            var keys: [String: String] = [:]
            for r in records.reversed() where !Self.journal.contains(r.templateKey) {
                let e = Self.event(r, key: keys[r.signature])
                keys[r.signature] = e.key
                insert(e)
            }
            failed = false
        } catch {
            NSLog("MojoPulse: alert history could not be read: \(error)")
            failed = true
        }
        version += 1
    }

    /// Lines in the history that were never alerts.
    nonisolated static let journal: Set<String> = ["network.speedtest", "network.egress.change", "engine.neural"]

    /// The parts of an alert that later ones are compared with. Commands and file
    /// paths stay in the database, except where an app is that kept the Mac busy,
    /// filled its memory or crashed.
    private static let kept: Set<String> = ["name", "app", "process", "project", "brand", "net", "ssid", "place", "topMemory", "topCPU", "topProcess", "parts", "condition",
                                            "evidence_ts", "did", "did_at", "usual", "times", "days", "by", "cause", "uptime", "macos", "pct", "others", "appPath", "topMemoryPath", "topCPUPath", Incident.ContextKey.content]

    private static func event(_ r: IncidentRecord, key: String? = nil) -> Event {
        Event(id: r.id, signature: r.signature, template: r.templateKey,
              key: key ?? AlertSubject.key(template: r.templateKey, signature: r.signature, context: r.context),
              severity: r.severity, start: r.startedAt, end: r.endedAt, busy: r.context["busy"].flatMap(TimeInterval.init),
              quiet: r.context["quiet"].flatMap(AlertQuiet.init), context: r.context.filter { kept.contains($0.key) || ($0.key == "path" && r.templateKey == "event.crash") })
    }

    private func insert(_ e: Event) {
        events[e.key, default: []].append(e)
        place[e.id] = e.key
        since = min(since ?? e.start, e.start)
        runs[e.key] = nil
    }

    // MARK: What happens now

    func note(_ i: Incident) {
        guard !Self.journal.contains(i.templateKey) else { return }
        let e = Self.event(IncidentRecord(i))
        if let key = place[e.id], let n = events[key]?.lastIndex(where: { $0.id == e.id }) {
            guard events[key]![n] != e else { return }
            events[key]![n] = e
            runs[key] = nil
        } else { insert(e) }
        version += 1
    }

    func ended(_ id: UUID, at now: Date, busy: TimeInterval?) {
        guard let key = place[id], let n = events[key]?.lastIndex(where: { $0.id == id }) else { return }
        events[key]![n].end = now
        if let busy { events[key]![n].busy = busy }
        runs[key] = nil
        version += 1
    }

    func answered(_ signature: String, _ feedback: IncidentFeedback, at now: Date) {
        answers[signature, default: []].append(Answer(feedback: feedback, at: now))
        version += 1
    }

    // MARK: What it knows

    func events(_ key: String) -> [Event] { events[key] ?? [] }

    /// The first thing Pulse ever logged on this Mac.
    private(set) var since: Date?

    func keys(startingWith s: String) -> [String] { events.keys.filter { $0.hasPrefix(s) } }

    /// Every time this subject came up, oldest first.
    func runs(_ key: String) -> [Run] {
        if let r = runs[key] { return r }
        let out = runs(key, where: { _ in true })
        runs[key] = out
        return out
    }

    /// The same, looking only at some of its events.
    func runs(_ key: String, where match: (Event) -> Bool) -> [Run] {
        let gap = AlertSubject.gap(key)
        var out: [Run] = []
        for e in (events[key] ?? []).filter(match).sorted(by: { $0.start < $1.start }) {
            let busy = e.busy ?? max(0, (e.end ?? e.start).timeIntervalSince(e.start))
            if let last = out.last, e.start.timeIntervalSince(last.end ?? .distantFuture) <= gap {
                out[out.count - 1].end = e.end.flatMap { end in last.end.map { max($0, end) } }
                out[out.count - 1].busy += busy
                out[out.count - 1].severity = max(last.severity, e.severity)
                out[out.count - 1].last = e
                out[out.count - 1].ids.append(e.id)
            } else {
                out.append(Run(start: e.start, end: e.end, busy: busy, severity: e.severity, last: e, ids: [e.id]))
            }
        }
        return out
    }

    /// Whether this came up before, apart from the event itself.
    func knows(_ key: String, besides id: UUID, where match: (Event) -> Bool = { _ in true }) -> Bool {
        (events[key] ?? []).contains { $0.id != id && match($0) }
    }

    /// How long this usually goes on before it ends by itself. nil until it did so
    /// five times. One very long time does not stretch it: nine in ten ended sooner.
    func usual(_ key: String, besides id: UUID, where match: (Event) -> Bool = { _ in true }) -> (length: TimeInterval, times: Int)? {
        let done = runs(key).filter { $0.end != nil && !$0.ids.contains(id) && match($0.last) }.suffix(60).map(\.busy).sorted()
        guard done.count >= 5 else { return nil }
        return (done[min(done.count - 1, Int(Double(done.count) * 0.9))], done.count)
    }

    func answers(_ signature: String) -> [Answer] { answers[signature] ?? [] }

    /// Everything the user dismissed or allowed since then, by kind of alert.
    /// Malware and fake apps are left out, and so is what cannot be placed.
    func answered(since from: Date) -> [(about: ShareAbout, feedback: IncidentFeedback)] {
        var kinds: [String: String] = [:], never = Set<String>()
        for e in events.values.joined() {
            kinds[e.signature] = e.template
            if e.template == "security.impersonation" || e.template == "security.xprotectDetection" { never.insert(e.signature) }
        }
        var out: [(ShareAbout, IncidentFeedback)] = [], done = Set<String>()
        let normal = answers.filter { $0.key.hasPrefix(LoadDetector.normal("")) }.values.joined().filter { $0.feedback == .mutedForever }.map(\.at)
        for (key, all) in answers {
            // An alert with several items is answered once, but stored per item.
            let signature = key.firstIndex(of: "#").map { String(key[..<$0]) } ?? key
            guard !never.contains(signature), let about = signature.hasPrefix(LoadDetector.normal("")) ? .overload : kinds[signature].flatMap(ShareAbout.init(template:)) else { continue }
            for a in all where a.at >= from && (a.feedback == .dismissed || a.feedback == .mutedForever) {
                // "This is normal for Docker" also puts the open alert away. That is one answer.
                if signature == LoadDetector.signature, a.feedback == .dismissed, normal.contains(where: { abs($0.timeIntervalSince(a.at)) <= 2 }) { continue }
                if done.insert("\(signature)|\(a.feedback.rawValue)|\(Int(a.at.timeIntervalSince1970))").inserted { out.append((about, a.feedback)) }
            }
        }
        return out
    }

    func dismissed(_ signature: String, within seconds: TimeInterval, of now: Date) -> Bool {
        answers(signature).contains { $0.feedback == .dismissed && $0.at <= now && now.timeIntervalSince($0.at) < seconds }
    }

    // MARK: "Alert me"

    private static let tellKey = "alertsAlwaysTell"
    /// Subjects the user asked to hear about, whatever Pulse thinks.
    @Published private(set) var alwaysTell: Set<String>

    func tell(_ key: String, _ on: Bool) {
        if on { alwaysTell.insert(key) } else { alwaysTell.remove(key) }
        defaults?.set(alwaysTell.sorted(), forKey: Self.tellKey)
        version += 1
    }

    // MARK: What was kept quiet

    struct Kept: Identifiable, Equatable {
        let key: String
        let events: [Event]
        var id: String { key }
        var last: Event { events.last! }
    }

    /// Everything kept quiet in the last seven days, most frequent first.
    func kept(now: Date) -> [Kept] {
        let from = now.addingTimeInterval(-7 * 24 * 3600)
        return events.flatMap { key, all in
            // A Mac kept busy by something other Macs know is listed by what it was.
            Dictionary(grouping: all.filter { $0.quiet != nil && $0.start >= from && ($0.quiet != .short || $0.end != nil) }) { e in
                key == "load" && e.quiet == .others ? AlertSubject.others(e.context["topCPU"] ?? "") : key
            }
            .map { Kept(key: $0, events: $1.sorted { $0.start < $1.start }) }
        }
        // First what is quiet only because other Macs know it: that is new here.
        .sorted { a, b in
            func rank(_ k: Kept) -> Int { k.last.quiet == .others ? 1 : 0 }
            return (rank(a), a.events.count, a.last.start, a.key) > (rank(b), b.events.count, b.last.start, b.key)
        }
    }

    #if DEBUG
    /// Made-up history for the previews.
    func preview(_ records: [IncidentRecord], answers: [String: [Answer]] = [:], failed: Bool = false) {
        struct Unreadable: Error {}
        load = { if failed { throw Unreadable() }; return (records.sorted { $0.startedAt > $1.startedAt }, answers) }
        reload()
    }
    #endif
}
