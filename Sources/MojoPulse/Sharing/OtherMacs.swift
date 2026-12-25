import Foundation

/// "Learn from other Macs": sends a few counts a week once the user turned it on,
/// and knows what many other Macs reported. Off, it asks for nothing and sends
/// nothing. Turning it off deletes what this Mac sent, however long that takes.
@MainActor
final class OtherMacs: ObservableObject {
    struct Sent: Codable, Equatable { let week: String, at: Date, facts: [ShareFact] }
    struct Attempt: Codable, Equatable { let week: String, facts: [ShareFact] }
    enum Trouble: String, Codable { case unreachable, full, nothing, failed }

    /// Everything that has to survive a restart. The key is in the keychain.
    struct Saved: Codable, Equatable {
        var on = false
        /// Turned off, and what this Mac sent is not deleted yet.
        var leaving = false
        /// MojoVerify takes no more reports from this Mac.
        var refused = false
        /// The one offer Pulse makes was answered.
        var asked = false
        /// This Mac's number, for support.
        var id: String?
        var sent: Sent?
        var attempt: Attempt?
        var trouble: Trouble?
        var next: Date?
        var tries = 0
        var deletedOn: Date?
        var news: ShareNews?, newsAt: Date?
    }

    /// What the row in Settings says.
    enum State: Equatable { case off, settingUp, unreachable, full, nothing, on, late, refused, deleting, notDeleted, deleted(Date) }

    @Published private(set) var saved: Saved { didSet { if saved != oldValue { store() } } }
    @Published private(set) var working = false

    private let client: ShareClient, keys: ShareKeys, memory: AlertMemory, defaults: UserDefaults?
    private let records: @Sendable (Date) throws -> [IncidentRecord]
    private let read: @Sendable (String) -> String?
    private let clock: () -> Date, spread: () -> Double
    let os: Int
    private var again = false, rejoined = false, timer: Task<Void, Never>?
    /// What programs are called by their signatures, as far as it is known.
    private var ids: [String: String?] = [:]

    private static let place = "otherMacs"
    static let day: TimeInterval = 86400
    static let bundled = PublicApps.bundled

    init(memory: AlertMemory, records: @escaping @Sendable (Date) throws -> [IncidentRecord], client: ShareClient = ShareClient(), keys: ShareKeys = ShareKeychain(), defaults: UserDefaults? = .standard,
         read: @escaping @Sendable (String) -> String? = SoftwareID.read, clock: @escaping () -> Date = Date.init, spread: @escaping () -> Double = { .random(in: 0..<1) },
         os: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion) {
        self.memory = memory; self.records = records; self.client = client; self.keys = keys; self.defaults = defaults
        self.read = read; self.clock = clock; self.spread = spread; self.os = os
        saved = defaults?.data(forKey: Self.place).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
    }

    /// For the app: this Mac's own history.
    convenience init(memory: AlertMemory, database: Database?) {
        self.init(memory: memory, records: { since in
            guard let database else { throw Database.DBError.prepareFailed }
            return try database.fetchRecentIncidents(limit: AlertMemory.limit).filter { $0.startedAt >= since }
        })
    }

    private func store() { if let defaults, let data = try? JSONEncoder().encode(saved) { defaults.set(data, forKey: Self.place) } }

    // MARK: What the screens show

    var state: State {
        if !saved.on {
            if saved.leaving { return working || saved.trouble == nil ? .deleting : .notDeleted }
            return saved.deletedOn.map(State.deleted) ?? .off
        }
        if saved.refused { return .refused }
        switch saved.trouble {
        case .full: return .full
        case .nothing: return .nothing
        case .unreachable where saved.sent == nil: return working ? .settingUp : .unreachable
        case .unreachable, .failed: return .late
        case nil: return saved.sent == nil ? .settingUp : .on
        }
    }
    var isOn: Bool { saved.on }
    /// The one offer: only to someone who never decided.
    var canOffer: Bool { !saved.on && !saved.asked && !saved.leaving && saved.deletedOn == nil }
    var apps: PublicApps { saved.news.map { PublicApps(apps: $0.apps) } ?? Self.bundled }

    // MARK: On and off

    func turnOn() { saved.on = true; saved.asked = true; saved.deletedOn = nil; saved.trouble = nil; saved.next = nil; saved.tries = 0; go() }
    func turnOff() { saved.on = false; saved.leaving = true; saved.trouble = nil; saved.next = nil; saved.tries = 0; go() }
    func declined() { saved.asked = true }
    func tryNow() { saved.next = nil; go() }

    /// Looks now and then whether something is due.
    func start() {
        timer = Task { [weak self] in
            // Not in the middle of starting up.
            try? await Task.sleep(for: .seconds(90))
            while !Task.isCancelled {
                guard let self else { return }
                await self.look()
                try? await Task.sleep(for: .seconds(600))
            }
        }
    }
    func look() async {
        guard saved.leaving || (saved.on && !saved.refused) else { return }
        if let next = saved.next, clock() < next { return }
        await run()
    }
    private func go() { Task { await run() } }

    // MARK: The work, one thing at a time

    func run() async {
        guard !working else { again = true; return }
        working = true; rejoined = false
        repeat { again = false; await step() } while again
        working = false
    }

    private func step() async {
        do {
            if saved.leaving {
                guard try await leave() else { return }
            }
            guard saved.on, !saved.refused else { return }
            guard let key = try keys.read() else { return await join() }
            await report(key)
        } catch {
            NSLog("MojoPulse: the sharing key could not be read or changed")
            wait(.failed, Self.day)
        }
    }

    private func leave() async throws -> Bool {
        if let key = try keys.read() {
            do throws(ShareError) { try await client.leave(key: key) } catch {
                // Already gone is as good as gone.
                if !error.isUnknown { wait(.unreachable, pause(error)); return false }
            }
            try keys.delete()
        }
        if saved.sent != nil || saved.attempt != nil { saved.deletedOn = saved.on ? nil : clock() }
        saved.leaving = false; saved.sent = nil; saved.attempt = nil; saved.id = nil; saved.refused = false; saved.trouble = nil; saved.next = nil; saved.tries = 0
        // What came back was for Macs that share.
        saved.news = nil; saved.newsAt = nil
        return true
    }

    private func join() async {
        let new: ShareClient.Joined
        do throws(ShareError) { new = try await client.join() } catch {
            if error == .refused(429, "registrations_full") { wait(.full, 7 * Self.day) } else { wait(.unreachable, pause(error)) }
            return
        }
        do { try keys.write(new.key) } catch {
            // A key that cannot be kept could never be deleted again.
            NSLog("MojoPulse: the sharing key could not be kept")
            try? await client.leave(key: new.key); wait(.failed, Self.day); return
        }
        saved.id = new.id; saved.trouble = nil; saved.tries = 0
        // Turned off while it was on its way.
        if !saved.on { saved.leaving = true }
        again = true
    }

    private func report(_ key: String) async {
        let week = ShareCount.week(clock())
        if let sent = saved.sent, sent.week == week { saved.trouble = nil; saved.next = max(saved.next ?? .distantPast, sent.at.addingTimeInterval(7 * Self.day)); return }
        await refresh()
        var facts = saved.attempt.flatMap { $0.week == week ? $0.facts : nil }
        if facts == nil {
            guard let list = await list() else { wait(.failed, Self.day); return }
            facts = list.facts
        }
        guard saved.on, let facts else { again = saved.leaving; return }
        guard !facts.isEmpty else { wait(.nothing, Self.day); return }
        saved.attempt = Attempt(week: week, facts: facts)
        do throws(ShareError) {
            // In an order that says nothing.
            try await client.report(.init(os: os, week: week, facts: facts.sorted { $0.line < $1.line }), key: key)
        } catch {
            switch error {
            case .refused(409, _): break   // The first try did arrive.
            case .refused(401, "unknown_key") where !rejoined:
                rejoined = true
                do { try keys.delete(); saved.id = nil; again = true } catch { wait(.failed, Self.day) }
                return
            case .refused(403, "revoked"): saved.refused = true; saved.trouble = nil; saved.attempt = nil; return
            case .offline: wait(.unreachable, saved.sent == nil ? backoff() : Self.day); return
            case .refused: saved.attempt = nil; wait(.failed, Self.day); return
            }
        }
        saved.sent = Sent(week: week, at: clock(), facts: facts); saved.attempt = nil; saved.trouble = nil; saved.tries = 0
        // Always a new week, and never all Macs at once.
        saved.next = clock().addingTimeInterval((7 + spread()) * Self.day)
    }

    private func refresh() async {
        if let at = saved.newsAt, clock().timeIntervalSince(at) < 6 * Self.day { return }
        guard let news = try? await client.news(), saved.on else { return }
        saved.news = news; saved.newsAt = clock()
    }

    private func wait(_ why: Trouble, _ time: TimeInterval) { saved.trouble = why; saved.next = clock().addingTimeInterval(time * (why == .full ? 1 : 0.9 + 0.2 * spread())) }
    /// Told no, it asks again tomorrow. With no answer at all, sooner.
    private func pause(_ e: ShareError) -> TimeInterval { e == .offline ? backoff() : Self.day }
    /// Half an hour, then longer each time, up to a day.
    private func backoff() -> TimeInterval { saved.tries += 1; return min(Self.day, 1800 * pow(2, Double(min(saved.tries, 10) - 1))) }

    // MARK: The list

    /// What a report would hold right now. nil when the history cannot be read.
    func list() async -> ShareList? {
        guard !memory.failed else { return nil }
        let now = clock(), seen = ShareCount.seen(memory, now: now), answers = ShareCount.answers(memory, now: now), apps = apps, records = records, read = read
        return await Task.detached {
            guard let week = try? records(now.addingTimeInterval(-Double(ShareCount.days) * 86400)) else { return nil }
            var ids: [ShareSeen: String] = [:]
            for s in seen { ids[s] = read(s.path ?? Self.guess(s.name)) }
            let made = ShareCount.facts(seen, ids: ids, apps: apps, answers: answers)
            return ShareList(facts: made.facts, kept: ShareCount.kept(week.filter { !AlertMemory.journal.contains($0.templateKey) }, hidden: made.hidden), week: ShareCount.week(now))
        }.value
    }

    /// Alerts from before Pulse noted where an app is.
    nonisolated static func guess(_ name: String) -> String { "/Applications/\(name).app" }

    // MARK: What other Macs say

    /// The app an alert is about, when many Macs that share have the same with it.
    func known(_ i: Incident) -> (kind: ShareFact.Kind, software: String, macs: Int)? {
        guard saved.on, let news = saved.news, !news.common.isEmpty, let (kind, name, path) = ShareCount.app(template: i.templateKey, context: i.context), let id = software(path ?? Self.guess(name)),
              let fact = news.common.first(where: { $0.kind == kind.rawValue && $0.software == id }) else { return nil }
        return (kind, id, fact.seen_on)
    }

    /// Only a busy processor may wait because of other Macs.
    func quiets(_ i: Incident) -> Int? { known(i).flatMap { $0.kind == .busy ? $0.macs : nil } }

    /// nil at first: the signature is read in the background, long before it matters.
    func software(_ path: String) -> String? {
        if let id = ids[path] { return id }
        ids[path] = .some(nil)
        let read = read
        Task { [weak self] in
            let id = await Task.detached { read(path) }.value
            self?.ids[path] = .some(id)
            if id != nil { self?.objectWillChange.send() }
        }
        return nil
    }

    #if DEBUG
    /// A made-up state for the previews.
    func preview(_ s: Saved, working: Bool = false, ids: [String: String] = [:]) { saved = s; self.working = working; self.ids = ids.mapValues { .some($0) } }
    #endif
}
