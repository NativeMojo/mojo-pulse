import AIModel
import Foundation

/// macOS has a `Record` of its own.
typealias AIRecord = AIModel.Record

/// Something Pulse has seen an AI use, and when it first did.
struct AISeen: Equatable, Sendable {
    enum Kind: String, Sendable { case place, tool, ai }
    var kind: Kind, ai: String, name: String, detail: String, first: Date, last: Date, allowed: Bool
}

/// An AI sending a lot somewhere none of them has been before.
struct AIOddity: Equatable, Sendable, Identifiable {
    var ai: String, speaker: String, via: String?, place: String, sent: UInt64, minutes: Int, pid: Int32, path: String, chain: [String], started: Date
    /// Where it went, when `place` is only the name of a company or cloud.
    var address: String?
    var id: String { "\(ai)|\(via ?? "")|\(place)" }
}

/// The rules and wording behind the AI pages. Pure functions, so each one can
/// be tested without a live Mac.
enum AIFacts {
    /// Things to look at: unusual connections, places listed as harmful, and an
    /// open port that nobody allowed. The page's line and its artwork both use it.
    static func toReview(_ s: Snapshot, oddities: [AIOddity], allowed: Set<Int>) -> Int {
        let harmful = Set(s.lines.filter(\.place.flagged).map(\.place.name)).subtracting(oddities.map(\.place))
        return oddities.count + harmful.count + (portNeedsLook(s, allowed: allowed) ? 1 : 0)
    }
    static func portNeedsLook(_ s: Snapshot, allowed: Set<Int>) -> Bool { s.watchedSince != nil && s.ports.contains { !$0.thisMacOnly && !allowed.contains($0.port) } }

    // MARK: Names

    /// The name people use for what is talking: Codex is ChatGPT's command line.
    static func speaker(_ ai: String, commandLine: Bool = true) -> String { ai == "chatgpt" && commandLine ? "Codex" : Engine.named(ai)?.name ?? ai }

    static func surface(_ e: AIState) -> String {
        if Engine.named(e.id)?.runsOthers == true { return "Runs other AI tools" }
        if Engine.named(e.id)?.localModels == true { return "Local models" }
        let line = e.id == "chatgpt" ? "Codex" : "command line"
        switch (e.app, e.commandLine) { case (true, true): return "App and \(line)"; case (true, false): return "App"; default: return e.id == "chatgpt" ? "Codex" : "Command line" }
    }

    /// "claude-opus-5-6-20261101" → "Opus 5.6"; "gpt-5.5-codex" → "GPT-5.5 Codex".
    static func model(_ raw: String) -> String {
        var parts = raw.split(separator: "-").map(String.init)
        if let d = parts.last, d.count == 8, Int(d) != nil { parts.removeLast() }
        if parts.first == "claude" {
            let words = parts.dropFirst().filter { Int($0) == nil && Double($0) == nil }.map(\.capitalized), nums = parts.dropFirst().filter { Double($0) != nil }
            return (words + [nums.joined(separator: ".")]).filter { !$0.isEmpty }.joined(separator: " ")
        }
        if parts.first == "gpt", parts.count > 1 { return (["GPT-\(parts[1])"] + parts.dropFirst(2).map(\.capitalized)).joined(separator: " ") }
        return raw.isEmpty ? "Unknown" : raw
    }

    /// The project a folder belongs to: worktrees and subfolders count as the
    /// project they are in. `isProject` says whether a folder holds one.
    static func project(_ folder: String, home: String = NSHomeDirectory(), isProject: (String) -> Bool) -> String {
        var p = folder
        for mark in ["/.claude/worktrees/", "/.codex/worktrees/"] { if let r = p.range(of: mark) { p = String(p[..<r.lowerBound]) } }
        if p == home || p.isEmpty { return "Home folder" }
        var up = p
        while up.count > 1, up != home { if isProject(up) { return (up as NSString).lastPathComponent }; up = (up as NSString).deletingLastPathComponent }
        return (p as NSString).lastPathComponent
    }

    /// The name of the project a checkout belongs to. A git worktree keeps a
    /// small `.git` file that says where the real one is.
    static func project(gitFile: String) -> String? {
        guard let line = gitFile.split(separator: "\n").first(where: { $0.hasPrefix("gitdir:") }), let r = line.range(of: "/.git/") else { return nil }
        return (String(line[..<r.lowerBound]) as NSString).lastPathComponent
    }

    /// The part of a command worth reading: without moving to a folder first,
    /// or setting short names.
    static func gist(_ command: String) -> String {
        var s = command.trimmingCharacters(in: .whitespacesAndNewlines)
        while let r = s.range(of: #"^(cd\s+("[^"]*"|\S+?)|[A-Za-z_][A-Za-z0-9_]*=("[^"]*"|'[^']*'|[^\s;]*))\s*(;|&&|\n)\s*"#, options: .regularExpression), r.upperBound < s.endIndex { s = String(s[r.upperBound...]) }
        return s.split(whereSeparator: \.isNewline).first.map(String.init) ?? s
    }

    // MARK: Amounts and times

    static func size(_ b: UInt64) -> String {
        switch Double(b) {
        case 0: "0 KB"
        case ..<9.995e5: "\(max(1, Int((Double(b) / 1e3).rounded()))) KB"
        case ..<9.95e6: String(format: "%.1f MB", Double(b) / 1e6).replacingOccurrences(of: ".0 ", with: " ")
        case ..<9.995e8: "\(Int((Double(b) / 1e6).rounded())) MB"
        default: String(format: "%.1f GB", Double(b) / 1e9)
        }
    }
    static func outIn(_ b: Bytes) -> String { "\(size(b.tx)) out, \(size(b.rx)) in" }

    static func span(_ s: TimeInterval) -> String {
        let m = max(1, Int(s / 60)); if m < 60 { return "\(m) min" }
        let h = m / 60; return h >= 24 ? "\(h / 24) \(h / 24 == 1 ? "day" : "days")" : m % 60 == 0 ? "\(h) hr" : "\(h) hr \(m % 60) min"
    }
    /// Like `span`, for things that can be over in a moment.
    static func brief(_ s: TimeInterval) -> String { s < 60 ? "\(max(1, Int(s.rounded()))) sec" : span(s) }

    /// Traffic at a glance: less than a megabyte is only that.
    static func amount(_ b: UInt64) -> String { b == 0 ? "None" : b < 950_000 ? "<1 MB" : size(b) }
    static func amounts(_ b: Bytes) -> String { "\(amount(max(1, b.tx))) out, \(amount(max(1, b.rx))) in" }

    /// The same in a small window: "↑ 38 ↓ 9 MB".
    static func arrows(_ b: Bytes) -> String {
        let o = amount(max(1, b.tx)), i = amount(max(1, b.rx)), unit = i.split(separator: " ").last.map(String.init) ?? ""
        return "↑ \(o.hasSuffix(" " + unit) ? String(o.dropLast(unit.count + 1)) : o) ↓ \(i)"
    }

    /// A share of the whole Mac, from cores kept busy: "10%", "<1%".
    static func share(_ cpu: Double?, cores: Int) -> String {
        guard let cpu else { return "Reading" }
        let p = cpu / Double(max(1, cores)) * 100; return p < 0.05 ? "0%" : p < 1 ? "<1%" : "\(Int(p.rounded()))%"
    }
    /// A share of one core, as on Processes.
    static func ofOneCore(_ cpu: Double?) -> String { cpu.map { Fmt.cpu($0 * 100) } ?? "Reading" }

    /// "Google Chrome Helper (Renderer)" → "Chrome"
    static func peer(_ name: String) -> String {
        var n = name; if let r = n.range(of: " Helper") { n = String(n[..<r.lowerBound]) }
        return n.hasPrefix("Google Chrome") ? "Chrome" : n
    }

    static func day(_ d: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(d, inSameDayAs: now) { return "Today" }
        return d.formatted(calendar.isDate(d, equalTo: now, toGranularity: .year) ? .dateTime.day().month(.abbreviated) : .dateTime.day().month(.abbreviated).year())
    }

    /// The label for how much of the hour has been watched so far.
    static func hourLabel(since: Date?, now: Date = Date()) -> String {
        guard let since else { return "Past hour" }
        let m = Int(now.timeIntervalSince(since) / 60); return m >= 58 ? "Past hour" : m < 1 ? "Just now" : "Past \(m) min"
    }

    /// The same, inside a sentence: "in the past hour".
    static func during(since: Date?, now: Date = Date()) -> String {
        guard let since else { return "in the past hour" }
        let m = Int(now.timeIntervalSince(since) / 60); return m >= 58 ? "in the past hour" : m < 1 ? "since Pulse started watching" : "in the past \(m) \(m == 1 ? "minute" : "minutes")"
    }

    // MARK: Plan limits

    struct Plan: Equatable { var text: String, used: Double? }
    /// A limit read long ago is said to be old and draws no bar: it is not what is used now.
    static func plan(_ ai: String, _ limits: [Limit]?, now: Date = Date()) -> Plan {
        let e = Engine.named(ai)
        if e?.localModels == true { return Plan(text: "No limit", used: nil) }
        if e?.runsOthers == true { return Plan(text: "Uses the other plans", used: nil) }
        guard let l = limits?.filter({ $0.resets.map { $0 > now } ?? true }).max(by: { $0.usedPercent < $1.usedPercent }) ?? limits?.first else { return Plan(text: "Unknown", used: nil) }
        if let r = l.resets, r <= now { return Plan(text: "Unknown since it reset", used: nil) }
        let what = l.name.lowercased(), of = "\(Int(l.usedPercent.rounded()))% of \(what.contains("week") ? "the week" : what.contains("5") ? "5 hours" : "the plan")"
        let age = now.timeIntervalSince(l.asOf)
        return age > 3600 ? Plan(text: "Last known: \(of), \(span(age)) ago", used: nil) : Plan(text: of, used: l.usedPercent / 100)
    }

    // MARK: What each AI is doing

    static let activeFor: TimeInterval = 600
    static func active(_ r: AIRecord?, now: Date = Date()) -> [Session] { r?.sessions.filter { now.timeIntervalSince($0.last) < activeFor && !$0.folder.isEmpty } ?? [] }

    /// Busy or quiet first, then what is known about it. `online`: it is moving
    /// something right now, not only connected.
    static func doing(_ e: AIState, busy: Bool, record: AIRecord?, online: Bool, model: String?, lastUsed: Date?, project: (String) -> String, now: Date = Date()) -> String {
        guard e.running else {
            guard let lastUsed else { return "Not running" }
            let c = Calendar.current
            return "Not running, " + (c.isDate(lastUsed, inSameDayAs: now) ? "closed at \(lastUsed.formatted(date: .omitted, time: .shortened))" : c.isDate(lastUsed, inSameDayAs: now.addingTimeInterval(-86400)) ? "last used yesterday" : "last used \(day(lastUsed, now: now))")
        }
        let engine = Engine.named(e.id), s = active(record, now: now), folders = Set(s.map { project($0.folder) }).sorted(), n = "\(s.count) \(s.count == 1 ? "session" : "sessions")"
        guard busy else {
            // A loaded model sits still until it is asked something.
            if engine?.localModels == true { return model.map { "Quiet, \($0) model is loaded" } ?? "Quiet, no model is loaded" }
            if engine?.runsOthers == true { return "Quiet, runs other AI tools" }
            return s.isEmpty ? e.app ? "Quiet, the app is open" : "Quiet, it is open" : "Quiet: \(n) open"
        }
        if engine?.localModels == true { return model.map { "Busy: answering with \($0)" } ?? "Busy: working on this Mac" }
        if engine?.runsOthers == true { return "Busy: running other AI tools" }
        if folders.count == 1 { return e.id == "chatgpt" ? "Busy: Codex, in \(folders[0])" : "Busy: \(n) in \(folders[0])" }
        if folders.count > 1 { return "Busy: \(n) in \(folders.count) folders" }
        return online ? "Busy: using the internet" : "Busy: working on this Mac"
    }

    /// The line under the page's name, when nothing needs a look.
    static func headline(_ engines: [AIState], busy: (String) -> Bool) -> String {
        if !engines.contains(where: \.running) { return engines.count == 1 ? "\(engines[0].name) is not running." : "No AI tool is running." }
        return "\(working(engines, busy: busy)). Nothing unusual."
    }
    /// How many are busy, while at least one is running. The AI page and Home say the same.
    static func working(_ engines: [AIState], busy: (String) -> Bool) -> String {
        let n = engines.count { $0.running && busy($0.id) }
        if engines.count == 1 { return "\(engines[0].name) is \(n == 1 ? "busy" : "quiet")" }
        return n == 0 ? "All AI tools are quiet" : "\(n) of \(engines.count) AI tools \(n == 1 ? "is" : "are") busy"
    }

    // MARK: Commands without asking

    struct Approval: Equatable { var label: String, note: String, careful: Bool? }
    static func approval(_ verdict: String) -> Approval {
        switch verdict {
        case "runsFreely": Approval(label: "Runs without asking", note: "Can change files anywhere on this Mac", careful: false)
        case "runsInFolder": Approval(label: "Runs without asking", note: "Only inside its folder", careful: false)
        case "checksItself": Approval(label: "Checks itself", note: "A second check can stop a command", careful: nil)
        case "editsFreely": Approval(label: "Asks first", note: "Edits files without asking", careful: true)
        case "asks": Approval(label: "Asks first", note: "Every command", careful: true)
        default: Approval(label: "Unknown", note: "It keeps no record of this", careful: nil)
        }
    }
    /// How an AI runs commands today, with the sessions that differ named.
    static func approval(sessions: [Session], project: (String) -> String) -> Approval {
        let known = sessions.filter { !$0.approval.isEmpty }
        guard let first = known.first else { return approval("unknown") }
        let groups = Dictionary(grouping: known) { approval(AccessReader.verdict($0.approval)).label }
        let main = groups.max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }?.value.first ?? first
        var a = approval(AccessReader.verdict(main.approval)); let rest = known.filter { approval(AccessReader.verdict($0.approval)).label != a.label }
        if !rest.isEmpty { a.note = rest.count == 1 ? "Except one session, in \(project(rest[0].folder))" : "Except \(rest.count) sessions today" }
        return a
    }

    // MARK: Something new

    static let learning: TimeInterval = 86400
    static let lotSent: UInt64 = 50_000_000
    /// Sending a lot (50 MB in 10 minutes) to a place no AI here used until this
    /// hour. Named services are left out: a new one is news, not a worry.
    /// For the first day everything is new, so nothing is reported.
    static func oddities(_ lines: [Line], seen: [AISeen], watchingSince: Date?, now: Date = Date()) -> [AIOddity] {
        guard let watchingSince, now.timeIntervalSince(watchingSince) > learning else { return [] }
        let start = FlowWatcher.minute(now) - 9
        return lines.compactMap { l in
            guard l.place.sure != .service || l.place.flagged, l.place.name != "Your network" else { return nil }
            let sent = l.total(since: start).tx; guard sent >= lotSent else { return nil }
            let known = seen.filter { $0.kind == .place && $0.name == l.place.name }
            guard !known.contains(where: \.allowed), !known.contains(where: { now.timeIntervalSince($0.first) > 3600 }) else { return nil }
            let from = l.minutes.keys.filter { $0 >= start }.min() ?? start
            return AIOddity(ai: l.engine, speaker: speaker(l.engine, commandLine: l.info.commandLine), via: l.via, place: l.place.name, sent: sent, minutes: max(1, FlowWatcher.minute(now) - from + 1), pid: l.info.pid, path: l.info.path, chain: l.info.chain, started: l.info.first, address: l.addresses.last)
        }
    }
    static func title(_ o: AIOddity) -> String { o.via == nil ? "\(o.speaker) is sending a lot to a new address" : "\(o.speaker) started a program that is sending a lot to a new address" }
    static func text(_ o: AIOddity) -> String { "\(o.via ?? o.speaker) sent \(size(o.sent)) to \(o.place) in \(o.minutes) \(o.minutes == 1 ? "minute" : "minutes"). No AI on this Mac has used that address before." }
    /// "ChatGPT, then Codex, then zsh"
    static func startedBy(_ o: AIOddity) -> String {
        var names = o.chain.dropLast(o.via == nil ? 0 : 1).map { $0 == "codex" ? "Codex" : Engine.named($0)?.name ?? $0 }
        let ai = Engine.named(o.ai)?.name ?? o.ai; if names.first != ai { names.insert(ai, at: 0) }
        return names.reduce(into: [String]()) { if $0.last != $1 { $0.append($1) } }.joined(separator: ", then ")
    }
    /// The newest command, run just before the program started, that names it.
    static func command(for o: AIOddity, in r: AIRecord?) -> Action? {
        r?.recent.first { $0.kind == "command" && $0.time <= o.started.addingTimeInterval(5) && o.started.timeIntervalSince($0.time) < 900 && $0.detail.localizedCaseInsensitiveContains(o.via ?? o.speaker) }
    }

    /// What is new today: tools and places first seen after the learning day.
    static func newToday(_ seen: [AISeen], watchingSince: Date?, now: Date = Date()) -> [AISeen] {
        guard let watchingSince else { return [] }
        let start = Calendar.current.startOfDay(for: now), known = Dictionary(grouping: seen.filter { $0.kind == .place }, by: \.name).mapValues { $0.map(\.first).min()! }
        return seen.filter { $0.first >= start && $0.first.timeIntervalSince(watchingSince) > learning && ($0.kind != .place || known[$0.name] == $0.first) }.sorted { $0.first > $1.first }
    }
    /// Tools that can act outside their own chat.
    static func controlsScreen(_ tool: String) -> Bool { let t = tool.lowercased(); return t.contains("computer-use") || t.contains("computer_use") || t.contains("desktop-control") }

    // MARK: Lanes

    /// Five-minute slots → runs of time, in hours. A gap of one slot is closed.
    static func runs(_ slots: Set<Int>) -> [ClosedRange<Double>] {
        var out: [(Int, Int)] = []
        for s in slots.sorted() { if let l = out.last, s - l.1 <= 2 { out[out.count - 1].1 = s } else { out.append((s, s)) } }
        return out.map { Double($0.0) / 12...Double($0.1 + 1) / 12 }
    }
    /// The hours a day's chart covers: from the first work to now, at least four hours.
    static func hours(_ all: [Set<Int>], now: Double) -> ClosedRange<Int> {
        let end = min(24, max(4, Int(now.rounded(.up)))), first = all.compactMap { $0.min() }.min().map { $0 / 12 } ?? end - 4
        return max(0, min(first, end - 4))...end
    }
    static func hourName(_ h: Int) -> String { h == 12 ? "Noon" : h % 24 == 0 ? "12 AM" : h < 12 ? "\(h) AM" : "\(h - 12) PM" }

    // MARK: Browser tabs

    static let sites: [(String, String)] = [("chatgpt.com", "ChatGPT"), ("claude.ai", "Claude"), ("gemini.google.com", "Gemini"), ("aistudio.google.com", "Google AI Studio"), ("grok.com", "Grok"), ("perplexity.ai", "Perplexity"), ("copilot.microsoft.com", "Copilot"), ("chat.deepseek.com", "DeepSeek"), ("chat.mistral.ai", "Mistral")]
    static func aiSites(_ urls: [String]) -> [String] {
        let hosts = urls.compactMap { URL(string: $0)?.host?.lowercased() }
        return sites.filter { s in hosts.contains { $0 == s.0 || $0.hasSuffix("." + s.0) } }.map(\.1)
    }
}
