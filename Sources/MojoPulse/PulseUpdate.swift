import Foundation

/// A version of Pulse, as the update feed describes it.
struct PulseVersion: Codable, Equatable {
    /// "2.2.0", and the build number that decides what is newer.
    var name: String, build: String
    var bytes: UInt64 = 0
    /// What is new, one line each.
    var news: [String] = []
    var found = Date()

    /// "2.2", but "2.2.1" stays whole.
    var short: String { Self.short(name) }
    static func short(_ name: String) -> String { name.split(separator: ".").count == 3 && name.hasSuffix(".0") ? String(name.dropLast(2)) : name }
    static func isNewer(_ a: String, than b: String) -> Bool { a.compare(b, options: .numeric) == .orderedDescending }
}

enum UpdateFailure: Equatable { case noInternet, download, noRoom, notSigned, notReplaced }

/// What Pulse is doing about a new version right now.
enum UpdatePhase: Equatable {
    case idle
    case getting(UInt64, of: UInt64)
    /// A network test is running, and closing Pulse would cut it short.
    case waiting
    case installing
    case failed(UpdateFailure)

    var isBusy: Bool { switch self { case .getting, .waiting, .installing: true; case .idle, .failed: false } }
}

/// The answer to "Check for updates" in Settings.
enum UpdateCheck: Equatable { case idle, checking, newest, failed(offline: Bool) }

/// An update that worked, shown until someone has seen it.
struct UpdateDone: Codable, Equatable {
    var before: String, now: PulseVersion, at: Date
    /// nil when Pulse was closed for another reason, such as a restart.
    var seconds: Int?
    var byItself: Bool
}

enum UpdateCard: Equatable { case ready, getting(UInt64, of: UInt64), waiting, installing, failed(UpdateFailure), done(UpdateDone) }

/// What Pulse remembers about its own updates, and the rules for when it
/// speaks up. No Sparkle and no clock here, so every rule can be tested.
struct UpdateLog: Codable, Equatable {
    /// Written down before Pulse closes, to tell the next start what happened.
    struct Change: Codable, Equatable {
        var from: String, to: PulseVersion, byItself: Bool, windowOpen: Bool
        /// False while the new version only waits for Pulse to be closed.
        var began: Bool
    }

    /// The newest version seen, nil when this one is the newest.
    var found: PulseVersion?
    /// When to ask about it. `.distantFuture` is never.
    var askFrom: Date?
    var timesLater = 0
    /// Builds: the one to say nothing about, the one macOS already told about,
    /// and the one that did not install when Pulse tried it alone.
    var skipped: String?, told: String?, gaveUp: String?
    var change: Change?
    var closedAt: Date?
    var done: UpdateDone?

    static let week: TimeInterval = 7 * 86400
    /// With the switch on Pulse needs nobody, unless no quiet moment comes.
    static let patience: TimeInterval = 3 * 86400

    mutating func saw(_ v: PulseVersion, updatesItself: Bool, now: Date) {
        if let old = found, old.build == v.build {
            found = v; found!.found = old.found
            return
        }
        found = v; found!.found = now
        timesLater = 0
        askFrom = updatesItself && gaveUp != v.build ? now.addingTimeInterval(Self.patience) : now
    }

    /// Pulse can't do this one alone after all.
    mutating func askNow(_ now: Date) { if timesLater == 0, askFrom ?? .distantFuture > now { askFrom = now } }

    /// Asks once more in a week, and then not again until the next version.
    mutating func notNow(_ now: Date) {
        timesLater += 1
        askFrom = timesLater == 1 ? now.addingTimeInterval(Self.week) : .distantFuture
    }

    mutating func skip() { skipped = found?.build }

    func asks(_ now: Date) -> Bool {
        guard let found, found.build != skipped, let askFrom else { return false }
        return now >= askFrom
    }

    /// Whether macOS should tell about it, once for each version.
    func shouldTell(updatesItself: Bool, _ now: Date) -> Bool { !updatesItself && asks(now) && told != found?.build }

    /// Whether Pulse may get and install this build without being asked.
    func mayInstallAlone(_ build: String) -> Bool { build != skipped && build != gaveUp }

    /// Called once when Pulse starts. True when an update was under way and
    /// this is still the old version.
    mutating func started(build: String, now: Date) -> Bool {
        let c = change, closed = closedAt
        change = nil; closedAt = nil
        if let f = found, !PulseVersion.isNewer(f.build, than: build) { found = nil; askFrom = nil }
        if let d = done, now.timeIntervalSince(d.at) > Self.week { done = nil }
        guard let c else { return false }
        if c.to.build == build {
            let gone = closed.map { now.timeIntervalSince($0) }
            done = UpdateDone(before: c.from, now: c.to, at: c.began ? now : closed ?? now, seconds: c.began ? gone.flatMap { $0 >= 0 && $0 < 120 ? max(1, Int($0.rounded())) : nil } : nil, byItself: c.byItself)
            return false
        }
        guard c.began else { return false }
        if c.byItself { gaveUp = c.to.build; askNow(now) }
        return true
    }

    /// The one thing to show about updates, if anything.
    func card(_ phase: UpdatePhase, now: Date) -> UpdateCard? {
        switch phase {
        case .getting(let part, let all): .getting(part, of: all)
        case .waiting: .waiting
        case .installing: .installing
        case .failed(let why): .failed(why)
        case .idle: asks(now) ? .ready : done.flatMap { now.timeIntervalSince($0.at) < Self.week ? .done($0) : nil }
        }
    }
}

/// Turns what the feed says is new into a few plain lines.
enum UpdateNews {
    static func lines(_ text: String?, limit: Int = 6) -> [String] {
        guard let text else { return [] }
        // Only what is in a list: the rest is an introduction or a link.
        let rows = text.replacingOccurrences(of: "<li>", with: "\n- ", options: .caseInsensitive).split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        return Array(rows.filter { $0.hasPrefix("- ") || $0.hasPrefix("* ") }.map { plain(String($0.dropFirst(2))) }.filter { !$0.isEmpty }.prefix(limit))
    }

    private static func plain(_ s: String) -> String {
        var s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        for mark in ["**", "`"] { s = s.replacingOccurrences(of: mark, with: "") }
        for (code, sign) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "\u{2019}"), ("&amp;", "&")] { s = s.replacingOccurrences(of: code, with: sign) }
        return s.trimmingCharacters(in: .whitespaces)
    }
}
