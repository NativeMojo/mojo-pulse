import Foundation

/// What becomes of something a detector found.
enum AlertVerdict: Equatable {
    /// It needs the user. `notes` go into the alert's context.
    case tell([String: String])
    /// Logged and listed as handled, nothing more.
    case quiet(AlertQuiet, [String: String])
    /// The same event as one already logged.
    case drop
}

/// Decides whether something is worth interrupting for: is there anything to do,
/// has it lasted, and is it new for this Mac? Malware, a fake app and a
/// protection that is off always get through.
@MainActor
final class AlertJudge {
    let memory: AlertMemory

    /// How long each kind may go on before it matters.
    static let busyApp: TimeInterval = 10 * 60
    static let load: TimeInterval = 5 * 60
    static let internet: TimeInterval = 2 * 60
    /// A busy processor that is new here but common elsewhere. Longer than this,
    /// and the user hears about it anyway.
    static let busyElsewhere: TimeInterval = 30 * 60

    /// How many other Macs see this too, when many do. Asked only about a busy
    /// processor, and only ever to wait longer. Nothing here decides about security.
    var others: (Incident) -> Int? = { _ in nil }

    /// The time an open alert really went on: a server that stops and starts, or a
    /// Mac that sleeps, does not add up.
    private var held: [UUID: (total: TimeInterval, last: Date)] = [:]
    private var keys: [UUID: String] = [:]

    init(memory: AlertMemory) { self.memory = memory }

    func key(_ i: Incident) -> String {
        if let k = keys[i.id] { return k }
        let k = AlertSubject.key(template: i.templateKey, signature: i.signature, context: i.context)
        keys[i.id] = k
        return k
    }

    /// Asked on every reading, with the event's own identity and start.
    func verdict(for i: Incident, now: Date) -> AlertVerdict {
        let busy = hold(i, now)
        let key = key(i)
        if i.templateKey == "event.panic" { return restart(i) }
        if Self.always(i) || memory.alwaysTell.contains(key) { return .tell([:]) }
        if i.severity == .info { return .quiet(.noted, [:]) }

        switch i.detectorID {
        case "cpu.runaway":
            guard let u = memory.usual(key, besides: i.id) else {
                if busy < Self.busyApp { return .quiet(.short, [:]) }
                return elsewhere(i, busy) ?? .tell([:])
            }
            let notes = ["usual": String(Int(u.length)), "times": String(u.times)]
            return busy >= max(Self.busyApp, 3 * u.length) ? .tell(notes) : .quiet(.usual, notes)

        case "load":
            if !i.isLoud, memory.dismissed(i.signature, within: dismissRenagInterval, of: now) { return .quiet(.dismissed, [:]) }
            if busy < Self.load { return .quiet(.short, [:]) }
            // Only a busy processor: a full memory or a hot Mac needs the user, however common.
            if !i.isLoud, i.context["parts"] == "cpu", let app = i.context["topCPU"], !memory.alwaysTell.contains(AlertSubject.others(app)), let v = elsewhere(i, busy) { return v }
            return .tell([:])

        case "internet":
            if !i.isLoud, memory.dismissed(i.signature, within: dismissRenagInterval, of: now) { return .quiet(.dismissed, [:]) }
            // A line that is often a little slow is this network's normal. No
            // internet at all never is.
            if i.templateKey != "network.offline", let net = i.context["net"],
               let u = memory.usual(key, besides: i.id, where: { $0.context["net"] == net }) {
                let notes = ["usual": String(Int(u.length)), "times": String(u.times)]
                return busy >= max(Self.busyApp, 3 * u.length) ? .tell(notes) : .quiet(.usual, notes)
            }
            return busy >= Self.internet ? .tell([:]) : .quiet(.short, [:])

        case "security.unexpectedListener":
            // On Wi-Fi anyone can join, an open port is always worth saying.
            if i.context["away"] != nil { return .tell([:]) }
            return memory.knows(key, besides: i.id) ? .quiet(.seen, [:]) : .tell([:])

        case "security.suspectProcess":
            if let why = Self.tool(i.context) { return .quiet(.tool, ["by": why]) }
            return memory.knows(key, besides: i.id) ? .quiet(.seen, [:]) : .tell([:])

        case "security.persistenceNew":
            // The same item with the same program. A changed one is news.
            let now = i.contentKeys
            let same = memory.knows(key, besides: i.id) { $0.signature == i.signature && ($0.context[Incident.ContextKey.content].map { Set($0.split(separator: ",").map(String.init)) == Set(now) } ?? true) }
            return same ? .quiet(.seen, [:]) : .tell([:])

        case "event.crash":
            return Self.isApp(i.context["path"]) ? .tell([:]) : .quiet(.helper, [:])

        case "security.suspectConnection" where i.templateKey == "network.connNewCountry":
            return .quiet(.noted, [:])

        default:
            return i.templateKey == "network.guestsApart" ? .quiet(.checked, [:]) : .tell([:])
        }
    }

    private func elsewhere(_ i: Incident, _ busy: TimeInterval) -> AlertVerdict? {
        guard busy < Self.busyElsewhere, let n = others(i) else { return nil }
        return .quiet(.others, ["others": String(n)])
    }

    /// Never kept quiet, whatever happened before.
    static func always(_ i: Incident) -> Bool {
        if i.category == .security && i.severity == .issue { return true }
        return i.templateKey == "security.impersonation" || i.templateKey == "security.xprotectDetection" || i.detectorID == "event.smart"
    }

    // MARK: Restarts

    /// One crash of the whole Mac can leave two dates behind: the report's, and the
    /// moment the Mac came back. Within half an hour they are one.
    private func restart(_ i: Incident) -> AlertVerdict {
        let at = i.evidenceAt ?? i.startedAt
        func when(_ e: AlertMemory.Event) -> Date { e.context["evidence_ts"].flatMap(TimeInterval.init).map(Date.init(timeIntervalSince1970:)) ?? e.start }
        var past: [Date] = []
        for e in memory.events("restart") where e.id != i.id {
            let t = when(e)
            if abs(t.timeIntervalSince(at)) < 30 * 60 { return .drop }
            if t < at { past.append(t) }
        }
        // A pattern is restarts that keep coming, not two in half a year.
        var all = [at]
        for t in past.sorted(by: >) where all.last!.timeIntervalSince(t) <= 14 * 24 * 3600 { all.append(t) }
        guard all.count > 1 else { return .tell([:]) }
        let days = max(1, Int((at.timeIntervalSince(all.last!) / 86_400).rounded()))
        return .tell(["times": String(all.count), "days": String(days)])
    }

    // MARK: Programs

    /// Why an unusual-looking program is ordinary here: a developer tool keeps it,
    /// macOS or the Simulator owns it, or a tool the user runs started it.
    static func tool(_ c: [String: String]) -> String? {
        let path = c["path"] ?? ""
        if ["/System/", "/usr/libexec/", "/usr/sbin/", "/usr/bin/", "/bin/", "/sbin/"].contains(where: path.hasPrefix) { return "macOS" }
        if path.contains("/CoreSimulator/") || path.hasPrefix("/Volumes/VOLUME") { return "Simulator" }
        let folders = ["/target/", "/node_modules/", "/.venv/", "/venv/", "/.cargo/", "/.rustup/", "/DerivedData/", "/.build/", "/ms-playwright/", "/.pyenv/",
                       "/homebrew/", "/Cellar/", "/.npm/", "/.cache/", "/.local/", "/uv/"]
        if folders.contains(where: path.contains) || ProcessPosture.buildOutputRoot(path) != nil { return "folder" }
        let by = c["runBy"]?.components(separatedBy: " ‹ ") ?? []
        let tools = ["terminal", "iterm", "warp", "ghostty", "claude", "codex", "cursor", "zed", "code", "zsh", "bash", "fish", "tmux", "cargo", "node", "python", "xcode", "chatgpt", "gemini", "grok"]
        return by.first { b in tools.contains { b.lowercased().hasPrefix($0) } }
    }

    /// An app the user opens, not a helper, a build or something in a temporary folder.
    static func isApp(_ path: String?) -> Bool {
        guard let path, path.contains(".app/") else { return false }
        let no = ["/System/", "/private/", "/tmp/", "/var/", "/Volumes/VOLUME", "/Library/Developer/"]
        return !no.contains(where: path.hasPrefix) && !path.contains("/DerivedData/") && !path.contains("/.build/") && !path.contains("/worktrees/")
            && !path.contains("/ms-playwright/")
    }

    // MARK: Time

    private func hold(_ i: Incident, _ now: Date) -> TimeInterval {
        guard let h = held[i.id] else {
            let so = i.context["busy"].flatMap(TimeInterval.init) ?? max(0, min(now.timeIntervalSince(i.startedAt), 24 * 3600))
            held[i.id] = (so, now)
            return so
        }
        let step = now.timeIntervalSince(h.last)
        // A longer silence means it had stopped, or the Mac slept.
        let total = h.total + (step > 0 && step <= 60 ? step : 0)
        held[i.id] = (total, now)
        return total
    }

    func busy(_ id: UUID) -> TimeInterval? { held[id]?.total }

    // MARK: What the engine reports

    /// Open since before a restart. How long it really went on is unknown, so the
    /// clock starts again.
    func resumed(_ i: Incident, at now: Date) { held[i.id] = (0, now) }
    func opened(_ i: Incident) { memory.note(i) }
    func updated(_ i: Incident) { memory.note(i) }
    func closed(_ i: Incident, at now: Date) { memory.ended(i.id, at: now, busy: held[i.id]?.total) }
    /// It can no longer come back as itself.
    func forget(_ id: UUID) { held[id] = nil; keys[id] = nil }
    func answered(_ signature: String, _ feedback: IncidentFeedback, at now: Date) { memory.answered(signature, feedback, at: now) }
}
