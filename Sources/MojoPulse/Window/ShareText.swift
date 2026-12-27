import Foundation

/// The words of "Learn from other Macs", signed off on 2026-12-24.
enum ShareText {
    static let name = "Learn from other Macs", sub = "Shares a few counts with MojoVerify once a week."

    // The question before anything is shared.
    static let question = "Let Pulse learn from other Macs?", stopping = "You can stop at any time, which deletes what this Mac sent."
    static let about = "Pulse already learns what is normal on this Mac. It can also learn from others that take part, so a new app causes fewer false alarms. In return, this Mac shares a few counts. There is no account."
    static let know = ["MojoVerify\u{2019}s servers log your internet address and the time, like any website. They do not log what was sent.",
                       "For up to a day, staff who run the database could see which counts came from the same Mac. Backups can keep that longer.",
                       "While few Macs take part, someone with that access might also guess which counts belong together."]

    /// The second line in Settings, and whether it has a "Try now".
    static func row(_ s: OtherMacs.State, now: Date = Date()) -> (text: String, retry: Bool) {
        switch s {
        case .off, .on: (sub, false)
        case .settingUp: ("Setting up with MojoVerify.", false)
        case .unreachable: ("Could not reach MojoVerify. Nothing has been sent. Pulse will try again.", true)
        case .full: ("MojoVerify is taking no more new Macs this week. Pulse will try again next week.", false)
        case .nothing: ("There was nothing to count this week, so nothing was sent.", false)
        case .late: ("This week\u{2019}s report did not go through. Pulse will try again tomorrow.", false)
        case .refused: ("MojoVerify stopped taking reports from this Mac. Nothing more is sent.", false)
        case .deleting: ("Nothing more is sent. Deleting what this Mac sent.", false)
        case .notDeleted: ("Nothing more is sent. MojoVerify could not be reached, so Pulse will keep trying to delete what this Mac sent.", true)
        case .deleted(let at): ("Everything this Mac sent was deleted on \(AlertWords.day(at, now: now)).", false)
        }
    }

    static func counts(_ n: Int) -> String { "\(n) count\(n == 1 ? "" : "s")" }
    /// "6 counts, sent today"
    static func sent(_ s: OtherMacs.Sent, now: Date = Date(), calendar: Calendar = .current) -> String { "\(counts(s.facts.count)), sent \(day(s.at, now, calendar))" }

    /// Under the page's title.
    static func subtitle(_ saved: OtherMacs.Saved, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard saved.on else { return saved.deletedOn == nil ? "Nothing has been sent. This is what the first report would hold." : "Nothing is sent now. This is what a report would hold." }
        guard let s = saved.sent else { return "Nothing has been sent yet. This is what the first report will hold." }
        let first = sent(s, now: now, calendar: calendar) + "."
        if saved.refused { return first + " MojoVerify takes no more reports from this Mac." }
        guard let next = saved.next else { return first }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: next)).day ?? 0
        return first + (days >= 5 ? " The next report goes out next week." : days <= 0 ? " The next report goes out today." : days == 1 ? " The next report goes out tomorrow." : " The next report goes out in \(days) days.")
    }

    private static func day(_ at: Date, _ now: Date, _ cal: Calendar) -> String {
        if cal.isDate(at, inSameDayAs: now) { return "today" }
        return cal.date(byAdding: .day, value: -1, to: now).map { cal.isDate(at, inSameDayAs: $0) } == true ? "yesterday" : AlertWords.day(at, now: now, calendar: cal)
    }

    // MARK: The table

    struct Line: Equatable, Identifiable { let icon: String, what: String, happened: String, often: String, exact: String; var id: String { exact } }
    static func line(_ f: ShareFact, _ apps: PublicApps) -> Line {
        let part = f.software.map { $0.hasPrefix("apple:") && apps.name($0).hasSuffix(MacPart.suffix) } ?? false
        let happened = switch f.kind {
        case .busy: "Kept the processor busy"; case .memory: "Used the most memory"; case .crash: "Crashed"
        case .dismissed: "You dismissed them"; case .allowed: "You allowed them"
        }
        return Line(icon: f.about != nil ? "bell" : part ? "cpu" : "macwindow", what: f.software.map(apps.name) ?? "Alerts about \(f.about?.words ?? "something else")", happened: happened, often: f.often.words, exact: f.line)
    }

    // MARK: What came back

    struct Back: Equatable, Identifiable { let id: String, title: String, text: String, macs: Int }
    /// What many Macs report about apps, with what it means here. What this Mac
    /// knows too comes first.
    @MainActor static func back(_ news: ShareNews?, _ apps: PublicApps, _ memory: AlertMemory, now: Date = Date(), software: (ShareSeen) -> String?) -> [Back] {
        guard let news else { return [] }
        let seen = Dictionary(grouping: ShareCount.seen(memory, now: now)) { "\($0.kind.rawValue) \(software($0) ?? "")" }
        let quiet = Dictionary(grouping: memory.kept(now: now).flatMap(\.events).filter { $0.quiet == .others }) { e in
            ShareCount.app(template: e.template, context: e.context).flatMap { software(ShareSeen(kind: $0.kind, name: $0.name, path: $0.path, times: 1)) } ?? ""
        }
        var normal = Set<String>()
        for key in memory.keys(startingWith: "cpu|") where memory.usual(key, besides: UUID()) != nil {
            if let e = memory.events(key).last, let id = software(ShareSeen(kind: .busy, name: e.context["name"] ?? "", path: e.context["appPath"], times: 1)) { normal.insert(id) }
        }
        let rows = news.common.compactMap { f -> (rank: Int, row: Back)? in
            guard let id = f.software, let kind = ShareFact.Kind(rawValue: f.kind) else { return nil }
            let name = apps.name(id).replacingOccurrences(of: MacPart.suffix, with: ""), n = quiet[id]?.count ?? 0, here = seen["\(f.kind) \(id)"] != nil
            guard here || n > 0 || normal.contains(id) || apps.isKnown(id) else { return nil }
            let title = switch kind { case .busy: "\(name) keeps the processor busy"; case .memory: "\(name) uses the most memory"; default: "\(name) crashes" }
            let text = kind == .busy && n > 0 ? "Kept quiet here \(n == 1 ? "once" : n == 2 ? "twice" : "\(n) times") this week" : kind == .busy && normal.contains(id) ? "Already normal on this Mac" : here ? "It happened here this week too" : "It has not happened here this week"
            return (n > 0 ? 0 : kind == .busy && normal.contains(id) ? 1 : here ? 2 : 3, Back(id: "\(f.kind) \(id)", title: title, text: text, macs: f.seen_on))
        }
        return rows.sorted { ($0.rank, -$0.row.macs, $0.row.title) < ($1.rank, -$1.row.macs, $1.row.title) }.map(\.row)
    }

    // MARK: In an alert

    /// "20 or more of the 60 Macs that share", and the rest of the sentence.
    static func others(_ kind: ShareFact.Kind, app: String, isPart: Bool, seen: Int, macs: Int?) -> (who: String, rest: String) {
        let who = macs.map { $0 > seen } == true ? "\(seen) or more of the \(macs!) Macs that share" : "\(seen) or more Macs that share"
        let did = switch kind { case .memory: "also ran out of memory with \(app)"; case .crash: "also saw \(app) crash"; default: "also saw \(app) keep the processor busy" }
        return (who, "\(did). It is common with this \(isPart ? "part of macOS" : "app"), and not a sign that your Mac is broken.")
    }

    // MARK: How Pulse decides

    static func decides(_ on: Bool) -> String {
        on ? "It compares each event with what this Mac did before, with what you allowed, and with what is normal on other Macs. If something lasts much longer than usual, Pulse tells you anyway. Other Macs never decide about malware, a fake app, or a protection that turns itself off."
            : "It compares each event with what this Mac did before, and with what you allowed. It never keeps quiet about malware, a fake app, or a protection that turns itself off."
    }
}
