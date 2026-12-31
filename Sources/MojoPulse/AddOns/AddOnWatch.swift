import AIModel
import Combine
import Foundation

/// Knows every code package, editor extension and AI tool on this Mac, compares them with the list of known bad
/// ones, and tells when an AI tool changes. It reads files that are already here and sends nothing about them.
@MainActor final class AddOnWatch: ObservableObject {
    @Published private(set) var memory: AddOnMemory { didSet { told = nil } }
    private var told: (at: Date, all: [AddOnFinding])?
    /// How far the first reading is.
    @Published private(set) var progress: Progress?
    struct Progress: Equatable { var done: Int, all: Int, name: String?
        /// What was read so far, for the tour.
        var so = AddOnMemory()
    }
    /// The newest list did not come.
    @Published private(set) var listFailed = false
    @Published private(set) var fetching = false
    /// The rules may have found something, or an answer came in.
    var onChange: (() -> Void)?
    /// Installs that Pulse saw since then, and the apps on this Mac.
    var installs: (Date) -> [Install] = { _ in [] }, apps: () -> [AddOnMatch.App] = { [] }

    let settings: Settings?
    private let file: AddOnFile?, list: BadListStore?, packs: PackReader, home: String
    private var task: Task<Void, Never>?, bag: Set<AnyCancellable> = [], busy = false, again = false
    private var lookedAt = Date.distantPast, listAt = Date.distantPast, seenTo = Date(), log: [Install] = [], dirty = true, comparedApps = 0
    /// The last time everything was read. Nil before the first time.
    var checkedAt: Date? { memory.since == nil ? nil : fixedAt ?? (lookedAt == .distantPast ? nil : lookedAt) }
    private var fixedAt: Date?
    /// Somebody is installing something: look there once it had time to finish.
    private var dueAt: Date?

    init(settings: Settings?, file: AddOnFile?, list: BadListStore?, packs: PackReader = PackReader()) { self.settings = settings; self.file = file; self.list = list; self.packs = packs; home = packs.home; memory = file?.read() ?? AddOnMemory(); memory.update() }

    var looksForBad: Bool { looks ?? settings?.badAddOnsEnabled ?? true }
    /// Only for drawings: the switch, without changing a setting.
    private var looks: Bool?
    var watchesAI: Bool { settings?.aiToolsWatched ?? true }

    /// Waits until the rest of Pulse and the Mac have settled.
    func start(after wait: Duration = .seconds(120)) {
        task?.cancel()
        task = Task { [weak self] in
            try? await Task.sleep(for: wait)
            while !Task.isCancelled { await self?.tick(); try? await Task.sleep(for: .seconds(20)) }
        }
        guard let settings else { return }
        settings.$badAddOnsEnabled.dropFirst().removeDuplicates().afterChange().sink { [weak self] on in Task { @MainActor in guard let self else { return }; self.dirty = true; self.listAt = .distantPast; self.listFailed = false; if on { await self.tick() } else { self.forgetBad() } } }.store(in: &bag)
        settings.$aiToolsWatched.dropFirst().removeDuplicates().afterChange().sink { [weak self] _ in Task { @MainActor in await self?.look(walk: false) } }.store(in: &bag)
    }
    func stop() { task?.cancel(); task = nil; bag = [] }

    private func tick(now: Date = Date()) async {
        let new = installs(seenTo); if let last = new.last { seenTo = last.at; log = Array((log + new).suffix(60)); dueAt = now.addingTimeInterval(20) }
        let soon = dueAt.map { $0 <= now } ?? false, walk = memory.walked.map { now.timeIntervalSince($0) > 3 * 3600 } ?? true
        if soon || walk || now.timeIntervalSince(lookedAt) > 150 { if soon { dueAt = nil }; await look(walk: walk, near: soon ? new.isEmpty ? log.suffix(8).map(\.folder) : new.map(\.folder) : []) }
        await refreshList(now: now)
    }

    /// Somebody looks at the page. What this starts goes on when the page closes.
    func opened() { Task { await look(walk: memory.walked == nil); await refreshList() } }

    /// Reads again right away, and compares again even when nothing looks different.
    func recheck(near: [String] = []) async { dirty = true; await look(walk: false, near: near) }

    /// Reads what is new since the last time. `walk`: also searches for new projects. `near`: folders where something was just installed.
    func look(walk: Bool, near: [String] = [], now: Date? = nil) async {
        guard !busy else { again = true; return }
        busy = true; defer { busy = false; progress = nil }
        // What Go keeps lies too far down to see from above that something is new.
        let packs = packs, known = memory.sets, first = memory.since == nil, full = walk || dirty && looksForBad && memory.list != nil
        // Where something bad was, it can come back, also after the whole folder was gone.
        let near = near + memory.cases.values.filter { $0.off == nil }.flatMap(\.places).filter(\.isProject).map(\.path)
        lookedAt = now ?? Date()
        // Where packages are, and which of those places changed.
        let (found, stamped, shut, away): ([PackFound], [String: [PackSpot]], [String], Set<String>) = await Task.detached(priority: .background) {
            func again(_ s: PackSet) -> PackFound { PackFound(id: s.id, name: s.name, path: s.path, isProject: s.isProject, spots: s.spots.map { PackSpot(kind: $0.kind, path: $0.path) }) }
            // What macOS keeps closed now is left as it was: a look there would make macOS ask.
            var all: [PackFound]; let shut = ShutFolders(packs.home, packs.closed), away = Set(known.values.filter { shut.has($0.path) }.map(\.id))
            if walk {
                all = packs.projects() + packs.shared()
                // A project the search does not come to, such as one in a hidden folder, is not gone.
                let ids = Set(all.map(\.id)), seen = Set(all.flatMap(\.spots).map(\.path))
                for s in known.values where s.isProject && !ids.contains(s.id) { var f = again(s); f.spots = f.spots.filter { !seen.contains($0.path) && !shut.has($0.path) && Folder.isFolder($0.path) }; if !f.spots.isEmpty { all.append(f) } }
            } else { all = known.values.map(again) }
            // A new project, where an install was seen.
            for p in packs.near(near) { if let i = all.firstIndex(where: { $0.id == p.id }) { all[i].spots += p.spots.filter { s in !all[i].spots.contains { $0.path == s.path } } } else { all.append(p) } }
            all.removeAll { away.contains($0.id) }
            let spots = Dictionary(all.map { f in (f.id, f.spots.compactMap { s in PackReader.stamp(s).map { PackSpot(kind: s.kind, path: s.path, stamp: $0) } }) }, uniquingKeysWith: { a, _ in a })
            return (all.filter { !(spots[$0.id] ?? []).isEmpty }, spots, packs.shut(), away)
        }.value
        let due = found.filter { known[$0.id]?.spots != stamped[$0.id] || full && $0.spots.contains { $0.kind == .go } }.sorted { ($0.isProject ? 0 : 1, $0.path) < ($1.isProject ? 0 : 1, $1.path) }
        if first {
            // The few small files come first, so the tour has something to show.
            let ai = watchesAI, home = home, (early, brew) = await Task.detached(priority: .utility) { (AddOnReader(home: home, closed: packs.closed).all(ai: ai), packs.brew()) }.value
            var so = AddOnMemory(); so.take(early, ai: false, now: lookedAt, first: true); if ai { so.take(early, ai: true, now: lookedAt, first: true) }; so.brew = brew.map { .init(count: $0.count, at: $0.at) }
            progress = Progress(done: 0, all: found.count, name: due.first?.name, so: so)
        }
        var new: [PackSet] = [], seen: Set<Int> = []
        for f in due {
            if Task.isCancelled { return }
            if first { progress?.name = f.name }
            var f = f; f.spots = stamped[f.id] ?? []
            let one = f
            new.append(await Task.detached(priority: .background) { PackSet(one, one.spots.reduce(into: Set<PackLine>()) { $0.formUnion(PackReader.read($1)) }, at: one.spots.compactMap(PackReader.last).max() ?? Date()) }.value)
            if first, let s = new.last, var p = progress {
                seen.formUnion(await Task.detached(priority: .background) { s.lines.map(\.hashValue) }.value)
                p.done += 1; p.so.sets[s.id] = s; p.so.code = seen.count; progress = p; try? await Task.sleep(for: .milliseconds(40))
            }
        }
        var m = memory; let time = now ?? Date(), had = m
        // What macOS keeps closed now is not gone, only out of sight.
        m.take(new, here: Set(found.map(\.id)).union(away).union(known.keys.filter { id in shut.contains { id.hasPrefix("\(home)/\($0)/") } })); m.closed = shut; if walk { m.walked = time }

        // The rest are a few small files.
        let ai = watchesAI, projects = found.filter(\.isProject).map(\.path), home = home
        let (others, unread, brew, code) = await Task.detached(priority: .utility) { [sets = m.sets, count = m.code, same = new.isEmpty && known.count == found.count] in
            let r = AddOnReader(home: home, projects: projects, closed: packs.closed), all = r.all(ai: ai)
            return (all, r.unread.files, packs.brew(), same ? count : Set(sets.values.flatMap(\.lines)).count)
        }.value
        m.take(others, ai: false, now: time, first: first, unread: unread); m.code = code; m.brew = brew.map { .init(count: $0.count, at: $0.at) }
        if ai { m.take(others, ai: true, now: time, first: m.aiSince == nil, unread: unread); m.aiSince = m.aiSince ?? time } else { m.addOns = m.addOns.filter { !$0.value.kind.isAI }; m.aiSince = nil }
        m.since = m.since ?? time
        // An answer can have come in while this was reading.
        for (id, r) in memory.addOns where m.addOns[id] != nil { m.addOns[id]!.fine = r.fine }
        m.cases = memory.cases; m.near = memory.near; m.list = memory.list; m.toured = memory.toured; m.invited = memory.invited
        if m != had { dirty = dirty || m.sets != had.sets || m.addOns != had.addOns; memory = m; save() }
        await compare(now: time)
        onChange?()
        if again { again = false; Task { await look(walk: false) } }
    }

    // MARK: The list

    func tryAgain() { listAt = .distantPast; Task { await refreshList() } }

    /// Every 4 hours, and every hour after one that did not come.
    func refreshList(now: Date = Date()) async {
        guard looksForBad, !fetching, let list, now.timeIntervalSince(listAt) > (listFailed ? 3600 : 4 * 3600) else { return }
        fetching = true; listAt = now; defer { fetching = false }
        do { if try await list.refresh() { dirty = true }; listFailed = false } catch { listFailed = true; NSLog("MojoPulse: the list of bad add-ons did not come: \(error)") }
        await compare(now: now)
    }

    /// Looks up everything in the list, when either of them changed.
    func compare(now: Date) async {
        let apps = apps(), mark = apps.map { "\($0.id)|\($0.version)" }.joined(separator: ",").hashValue
        guard looksForBad, memory.since != nil, let list, let (index, files) = await Task.detached(priority: .utility, operation: { list.current() }).value else { return }
        let new = memory.list?.made != index.made
        // AI tools are not watched now, but one of them was bad. Then the only question is if it is still there.
        let left = watchesAI ? [] : Set(memory.openCases.filter { [.tool, .skill].contains($0.kind) }.map(\.id))
        guard dirty || !left.isEmpty || new && memory.list?.entries != index.entries || mark != comparedApps || memory.list == nil else { if new { memory.list = .init(made: index.made, entries: index.entries); save() }; return }
        dirty = false; comparedApps = mark
        let was = memory, home = home, closed = packs.closed, (found, unread) = await Task.detached(priority: .utility) { () -> (AddOnMatch.Result?, Set<String>) in
            var m = was; let shut = ShutFolders(home, closed); guard !left.isEmpty else { return (AddOnMatch.run(m, apps: apps, files: files, home: home, shut: shut, now: now), []) }
            let r = AddOnReader(home: home, projects: m.sets.values.filter(\.isProject).map(\.path), closed: closed); m.take(r.tools() + r.skills(), ai: true, now: now, first: true)
            var out = AddOnMatch.run(m, apps: apps, files: files, home: home, shut: shut, now: now); out?.hits.removeAll { [.tool, .skill].contains($0.kind) && !left.contains($0.id) }; return (out, r.unread.files)
        }.value
        // It can have been switched off in the meantime. And a list that is just being replaced says nothing.
        guard looksForBad else { return }; guard let r = found else { dirty = true; return }
        let hits = r.hits.map { h in var h = h; h.came = came(h); return h }
        memory.take(hits, near: r.near, listed: { c in r.entries[c.entry.key].map { $0.means(c.version) } ?? false }, unread: { [ai = watchesAI] c in c.places.contains { unread.contains($0.path) } || !ai && [.tool, .skill].contains(c.kind) && !left.contains(c.id) }, now: now)
        memory.list = .init(made: index.made, entries: index.entries); save(); onChange?()
    }
    private func forgetBad() { memory.cases = [:]; memory.near = []; memory.list = nil; save(); onChange?() }

    /// Who installed it, when Pulse saw that happen at that time in that folder.
    private func came(_ c: BadCase) -> BadCase.Came? {
        for p in c.places { if let born = p.born, let i = log.last(where: { i in (p.path == i.folder || i.folder.hasPrefix(p.path + "/") || !p.isProject) && (-30...900).contains(born.timeIntervalSince(i.at)) }) {
            if let ai = i.ai.flatMap(Engine.named) { return .init(who: ai.name, isAI: true, at: i.at) }
            if let app = i.app { return .init(who: app, isAI: false, at: i.at) }
        } }
        return nil
    }

    // MARK: Answers

    func fine(_ id: String, _ key: String, _ yes: Bool) { memory.answer(id, key, yes); save(); onChange?() }
    /// A key was changed, so whoever has the old one can do nothing with it.
    func changed(_ id: String, _ key: String, _ yes: Bool) { guard var c = memory.cases[id] else { return }; c.changed.removeAll { $0 == key }; if yes { c.changed.append(key); c.keysAt = Date() } else { c.done = false }; memory.cases[id] = c; save(); onChange?() }
    func done(_ id: String, _ yes: Bool = true) { guard memory.cases[id] != nil else { return }; memory.cases[id]!.done = yes; save(); onChange?() }

    /// Something the guide did, or how far it is.
    func edit(_ id: String, _ f: (inout BadCase) -> Void) { guard var c = memory.cases[id] else { return }; let was = c.state; f(&c); guard c != memory.cases[id] else { return }; memory.cases[id] = c; save(); if c.state != was { onChange?() } }
    /// The tour was opened, or the card about it was answered. Either way the menu does not ask again.
    func toured() { if memory.toured == nil { memory.toured = Date(); save() }; invited() }
    func invited() { if memory.invited == nil { memory.invited = Date(); save(); onChange?() } }

    private static let disk = DispatchQueue(label: "addons.disk", qos: .utility)
    private func save() { guard let file else { return }; let m = memory; Self.disk.async { file.write(m) } }

    // MARK: Alerts

    /// What the menu and Alerts say. A bad one stays until it is gone and the keys are changed. The rest is on the page only after a week.
    func findings(now: Date = Date()) -> [AddOnFinding] {
        if let told, abs(now.timeIntervalSince(told.at)) < 60 { return told.all }
        var all: [AddOnFinding] = memory.openCases.compactMap { c in
            switch c.state { case .bad: AddOnFinding(kind: .bad, at: c.found, bad: c); case .keys: AddOnFinding(kind: .keys, at: c.gone ?? c.found, bad: c); case .maybe: AddOnFinding(kind: .maybe, at: c.found, bad: c); default: nil }
        }
        var twins: Set<String> = []
        for r in memory.here.sorted(by: { $0.id < $1.id }) { if case .open(let c) = memory.state(r, now: now), now.timeIntervalSince(c.at) < 7 * 86400, twins.insert(r.question).inserted { all.append(AddOnFinding(kind: .init(c.kind), at: c.at, add: r, change: c)) } }
        told = (now, all); return all
    }

    /// An answer to an alert, or one that was taken back.
    func allowed(_ signature: String, _ yes: Bool) {
        guard signature.hasPrefix("addons:") else { return }
        if let c = memory.cases.values.first(where: { c in [.keys, .maybe].contains { AddOnFinding(kind: $0, at: c.found, bad: c).signature == signature } }) { done(c.id, yes); return }
        for r in memory.addOns.values { if let c = r.changes.last(where: { AddOnFinding(kind: .init($0.kind), at: $0.at, add: r, change: $0).signature == signature }) { fine(r.id, c.key, yes); return } }
    }

    #if DEBUG
    func preview(_ m: AddOnMemory, _ p: Progress? = nil, failed: Bool = false, looks: Bool = true, checked: Date? = nil) { self.looks = looks; memory = m; progress = p; listFailed = failed; fixedAt = checked }
    #endif
}

/// Something worth telling the user once.
struct AddOnFinding: Equatable, Sendable {
    enum Kind: String, Sendable { case bad, keys, maybe, address, program, skill, start
        init(_ k: AddOnChange.Kind) { switch k { case .address: self = .address; case .program: self = .program; case .skill: self = .skill; case .start, .version: self = .start } }
    }
    var kind: Kind, at: Date, bad: BadCase?, add: AddOn?, change: AddOnChange?
    init(kind: Kind, at: Date, bad: BadCase? = nil, add: AddOn? = nil, change: AddOnChange? = nil) { self.kind = kind; self.at = at; self.bad = bad; self.add = add; self.change = change }
    var id: String { bad?.id ?? add?.id ?? "" }
    var signature: String { "addons:\(kind.rawValue):\(id.replacing("\t", with: " "))|\(change?.key ?? String(Int((bad?.found ?? at).timeIntervalSince1970)))" }
}

extension PackReader {
    /// The projects around folders where something was just installed.
    func near(_ folders: [String]) -> [PackFound] {
        let shut = ShutFolders(home, closed); var out: [String: PackFound] = [:]
        for f in Set(folders) where f.hasPrefix(home + "/") && !shut.has(f) && !f.contains("/node_modules") && !f.contains("/Library/") {
            // Up to the folder with the Git history, or stay where the packages are.
            var top = f, d = f; while d.count > home.count + 1 { if Folder.exists("\(d)/.git") { top = d; break }; d = Folder.parent(d) }
            var at = f, spots: [PackSpot] = []
            while at.count >= top.count, at != home {
                if Folder.isFolder("\(at)/node_modules") { spots.append(PackSpot(kind: .npm, path: "\(at)/node_modules")) }
                for v in ["\(at)/.venv", "\(at)/venv", "\(at)/env"] + (Folder.exists("\(at)/pyvenv.cfg") ? [at] : []) { spots += Self.python(in: v).map { PackSpot(kind: .pypi, path: $0) } }
                if at == top { break }; at = Folder.parent(at)
            }
            if !spots.isEmpty { out[top, default: PackFound(id: top, name: Folder.name(top), path: top, spots: [])].spots += spots.filter { s in !(out[top]?.spots.contains { $0.path == s.path } ?? false) } }
        }
        return Array(out.values)
    }
}
