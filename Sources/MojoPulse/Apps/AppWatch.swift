import AppKit
import Combine
import Foundation

/// Knows every app on this Mac: who made it, what it can do, and what each update changed.
/// It reads files that are already here and sends nothing.
@MainActor final class AppWatch: ObservableObject {
    @Published private(set) var memory: AppMemory { didSet { told = nil } }
    /// The last findings: the rules ask every few seconds, and the answer changes about once a day.
    private var told: (at: Date, all: [AppFinding])?
    /// How far the first reading is.
    @Published private(set) var progress: Progress?
    /// The Applications folder could not be opened.
    @Published private(set) var failed = false
    struct Progress: Equatable { var done: Int, all: Int, path: String? }
    /// The rules may have found something, or an answer came in.
    var onChange: (() -> Void)?

    private let file: AppFile?, reader: AppReader
    private var task: Task<Void, Never>?, bag: Set<AnyCancellable> = [], busy = false
    /// An app that is being changed right now is read once its files stand still.
    private var moving: [String: String] = [:]

    init(file: AppFile?, reader: AppReader = .live) { self.file = file; self.reader = reader; memory = file?.read() ?? AppMemory() }

    /// Waits a little, so Pulse is not busy right after login.
    func start(after wait: Duration = .seconds(90), every: Duration = .seconds(300)) {
        task?.cancel()
        task = Task { [weak self] in
            try? await Task.sleep(for: wait)
            while !Task.isCancelled { await self?.look(); try? await Task.sleep(for: self?.moving.isEmpty == false ? .seconds(30) : every) }
        }
        // The best moment to look at a new app is when it opens.
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification).compactMap { ($0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleURL?.path }
            .sink { [weak self] p in Task { @MainActor in if self?.memory.since != nil { await self?.look(opened: p) } } }.store(in: &bag)
    }
    func stop() { task?.cancel(); task = nil; bag = [] }

    /// Reads what is new since the last time, one app after the other. `opened` is running, so its files are complete.
    func look(opened: String? = nil, now: Date? = nil) async {
        guard !busy else { return }
        busy = true; defer { busy = false; progress = nil }
        let reader = reader
        guard let found = await Task.detached(priority: .utility, operation: { reader.list() }).value else { failed = true; return }
        if failed { failed = false }
        // First who left: one that moved is still the same app.
        memory.miss(Set(found.map(\.path)), now: now ?? Date())
        let first = memory.since == nil, same = memory.rules == AppBytes.rules, due = found.filter { memory.isDue($0) }
        var ready: [AppFound] = []
        if first || !same { ready = due } else {
            let before = moving; moving = [:]
            for f in due { if f.path == opened || before[f.path] == f.stamp { ready.append(f) } else { moving[f.path] = f.stamp } }
        }
        if first { progress = Progress(done: found.count - due.count, all: found.count, path: ready.first?.path) }
        for (n, f) in ready.enumerated() {
            if Task.isCancelled { save(); return }
            if first { progress?.path = f.path }
            let v = await Task.detached(priority: .utility) { reader.read(f) }.value
            memory.take(f, v, now: now ?? Date(), first: first, sameRules: same)
            if first { progress?.done += 1; if n % 10 == 9 { save() } }
        }
        if first { memory.since = now ?? Date() }
        memory.rules = AppBytes.rules
        if first || !ready.isEmpty { save(); onChange?() }
    }

    /// Somebody looks at the page. What this starts goes on when the page closes.
    func opened() { Task { await look() } }

    /// Reads one app again, because the user asked.
    func readAgain(_ id: String) async {
        guard let r = memory.apps[id], let f = AppReader.one(URL(fileURLWithPath: r.path)) else { return }
        let reader = reader, v = await Task.detached(priority: .userInitiated) { reader.read(f) }.value
        memory.take(f, v, now: Date(), first: r.since == nil); save(); onChange?()
    }

    func answer(_ id: String, _ what: String, _ yes: Bool) { memory.answer(id, what, yes); save(); onChange?() }

    private static let disk = DispatchQueue(label: "apps.disk", qos: .utility)
    private func save() { guard let file else { return }; let m = memory; Self.disk.async { file.write(m) } }

    // MARK: Alerts

    /// What the menu and Alerts say, once for each. After a week it stays on the page only.
    func findings(now: Date = Date()) -> [AppFinding] {
        if let told, abs(now.timeIntervalSince(told.at)) < 60 { return told.all }
        let all: [AppFinding] = memory.here.compactMap { r in
            guard r.path != Bundle.main.bundlePath else { return nil }
            func make(_ k: AppFinding.Kind, _ c: AppChange?, _ at: Date) -> AppFinding? { now.timeIntervalSince(at) < 7 * 86400 ? AppFinding(kind: k, id: r.id, name: r.name, path: r.path, version: c?.to ?? r.now, change: c, at: at) : nil }
            switch memory.state(r, now: now) {
            case .maker(let c): return make(.maker, c, c.to.at)
            case .hidden(let c): return make(.hidden, c, c.to.at)
            case .person: return make(.person, nil, r.since ?? now)
            default: return nil
            }
        }
        .sorted { ($0.at, $0.id) > ($1.at, $1.id) }
        told = (now, all); return all
    }

    /// An answer to an alert, or one that was taken back: "apps:hidden:com.example.app|4.1".
    func allowed(_ signature: String, _ yes: Bool) {
        let p = signature.components(separatedBy: ":"); guard p.count >= 3, p[0] == "apps", let kind = AppFinding.Kind(rawValue: p[1]) else { return }
        let rest = p.dropFirst(2).joined(separator: ":")
        guard let r = memory.apps.values.filter({ rest.hasPrefix($0.id + "|") }).max(by: { $0.id.count < $1.id.count }) else { return }
        answer(r.id, kind == .person ? "person" : "\(kind.rawValue)|\(rest.dropFirst(r.id.count + 1))", yes)
    }

    #if DEBUG
    func preview(_ m: AppMemory, _ p: Progress? = nil, failed f: Bool = false) { memory = m; progress = p; failed = f }
    #endif
}

/// Something worth telling the user once.
struct AppFinding: Equatable, Sendable {
    enum Kind: String, Sendable { case maker, hidden, person }
    var kind: Kind, id: String, name: String, path: String, version: AppVersion, change: AppChange?, at: Date
    var signature: String { "apps:\(kind.rawValue):\(id)|\(change.map { $0.answer.components(separatedBy: "|").dropFirst().joined(separator: "|") } ?? "new")" }
}
