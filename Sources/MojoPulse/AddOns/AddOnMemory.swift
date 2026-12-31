import Foundation

/// The packages of one project, or of a folder all of this Mac shares.
struct PackSet: Codable, Equatable, Sendable, Identifiable {
    var id: String, name: String, path: String, isProject: Bool, spots: [PackSpot]
    /// "npm⇥chalk⇥5.6.2", one on each line.
    var packs = "", count = 0
    /// Names of packages that run something by themselves while they are installed.
    var running: [String] = []
    /// Names of packages that did not come from the public shop.
    var own: [String]?
    /// The last install.
    var at: Date
    var kinds: [PackKind] { PackKind.allCases.filter { k in spots.contains { $0.kind == k } } }
    var lines: [Substring] { packs.split(separator: "\n") }

    init(_ f: PackFound, _ all: Set<PackLine>, at: Date) {
        id = f.id; name = f.name; path = f.path; isProject = f.isProject; spots = f.spots; self.at = at
        // A package can be there twice, once with a script and once without.
        packs = Set(all.map { "\($0.key)\t\($0.version)" }).sorted().joined(separator: "\n"); count = packs.isEmpty ? 0 : packs.utf8.reduce(1) { $0 + ($1 == 10 ? 1 : 0) }
        running = Set(all.filter(\.runs).map(\.name)).sorted(); let o = Set(all.filter(\.own).map(\.name)).sorted(); own = o.isEmpty ? nil : o
    }
    init(id: String, name: String, path: String, isProject: Bool = true, spots: [PackSpot], packs: String = "", count: Int, running: [String] = [], at: Date) { self.id = id; self.name = name; self.path = path; self.isProject = isProject; self.spots = spots; self.packs = packs; self.count = count; self.running = running; self.at = at }
}

/// Something on this Mac that is on the list.
struct BadCase: Codable, Equatable, Sendable, Identifiable {
    enum Kind: String, Codable, Sendable { case package, editor, tool, skill, app }
    struct Place: Codable, Equatable, Sendable {
        /// The project, or the add-on or app itself.
        var id: String, name: String, isProject: Bool, path: String
        /// Where the package lies, and the folder it was installed with.
        var folder: String?, spot: String?
        var kind: PackKind?, runs = false, asked: [String] = [], direct = false, born: Date?
    }
    /// Who started the install, when Pulse saw it.
    struct Came: Codable, Equatable, Sendable { var who: String, isAI: Bool, at: Date }

    var id: String, kind: Kind, name: String, version: String?, entry: BadEntry
    var places: [Place]
    var found: Date
    var came: Came?
    var keys: [RiskKey] = [], changed: [String] = []
    /// Not on this Mac any more.
    var gone: Date?
    /// Taken off the list: it was a false alarm.
    var off: Date?
    /// The user is done with it.
    var done = false
    // How far the guide is, so it opens at the same step. All of these can be missing in an older file.
    var step: Int?
    /// When nothing used it any more, and how many programs that were.
    var stopped: Date?, programs: Int?
    /// What Pulse put in the Trash for the user.
    var moved: [AddOnTrash.Moved]?
    /// It was gone, and something installed it again.
    var again: Date?
    /// The last key that was changed.
    var keysAt: Date?
    /// Why it is only a maybe, when the list itself is sure. A skill can name a bad address to warn about it, and a
    /// package from a shop of its own can share a name with a bad one.
    enum Doubt: String, Codable, Sendable { case named, own }
    var doubt: Doubt?

    /// Its version is on the list. Otherwise only its name is, and that alone proves nothing.
    var isSure: Bool { !entry.isNameOnly }
    var installed: Date? { places.compactMap(\.born).min() }
    var ran: Bool { kind != .package || places.contains(where: \.runs) }
    var left: [RiskKey] { keys.filter { !changed.contains($0.id) } }

    enum State: Equatable, Sendable { case bad, maybe, keys, clear, fine }
    var state: State { off != nil ? .clear : done ? .fine : !isSure ? gone == nil ? .maybe : .fine : gone == nil ? .bad : left.isEmpty ? .fine : .keys }
}

/// A login or a key that lies on this Mac as a file. Pulse knows that it is there, and never opens it.
struct RiskKey: Codable, Equatable, Sendable, Identifiable {
    var id: String, count = 1, path: String

    static func here(_ home: String, projects: [(name: String, path: String)] = []) -> [RiskKey] {
        func one(_ id: String, _ files: [String]) -> RiskKey? { files.map { "\(home)/\($0)" }.first(where: Folder.exists).map { RiskKey(id: id, path: $0) } }
        let pub = Set((Folder.list("\(home)/.ssh") ?? []).filter { $0.name.hasSuffix(".pub") }.map { String($0.name.dropLast(4)) }), ssh = (Folder.list("\(home)/.ssh") ?? []).filter { pub.contains($0.name) || $0.name.hasPrefix("id_") && !$0.name.hasSuffix(".pub") }
        return [one("github", [".config/gh/hosts.yml"]), ssh.isEmpty ? nil : RiskKey(id: "ssh", count: ssh.count, path: "\(home)/.ssh"), one("npm", [".npmrc"]), one("pypi", [".pypirc"]), one("aws", [".aws/credentials"]), one("google", [".config/gcloud/credentials.db", ".config/gcloud/application_default_credentials.json"]),
                one("docker", [".docker/config.json"]), one("kube", [".kube/config"]), one("claude", [".claude/.credentials.json"]), one("chatgpt", [".codex/auth.json"]), one("gemini", [".gemini/oauth_creds.json"])].compactMap { $0 }
            + projects.reduce(into: [RiskKey]()) { all, p in
                // Two projects can have the same name.
                if let f = [".env", ".env.local", ".env.production", ".env.development"].map({ "\(p.path)/\($0)" }).first(where: Folder.exists) { all.append(RiskKey(id: all.contains { $0.id == "env|\(p.name)" } ? "env|\(p.path)" : "env|\(p.name)", path: f)) }
            }
    }
}

/// A package with the name of a bad one, in a version that is fine.
struct NearMiss: Codable, Equatable, Sendable { var set: String, name: String, version: String, entry: BadEntry }

struct AddOnMemory: Codable, Equatable, Sendable {
    /// How long a page keeps pointing at something nobody answered, and how long something is new.
    static let look: TimeInterval = 30 * 86400, recent: TimeInterval = 14 * 86400
    struct Brew: Codable, Equatable, Sendable { var count: Int, at: Date }
    /// The list that was compared last.
    struct List: Codable, Equatable, Sendable { var made: Date, entries: Int }

    /// When Pulse had read all packages for the first time, and all AI tools.
    var since: Date?, aiSince: Date?
    var sets: [String: PackSet] = [:], addOns: [String: AddOn] = [:], brew: Brew?
    /// How many different packages there are.
    var code = 0
    var cases: [String: BadCase] = [:], near: [NearMiss] = []
    /// Folders macOS did not let Pulse open.
    var closed: [String] = []
    var list: List?
    /// The last time all folders were searched for projects.
    var walked: Date?
    /// When the tour was opened, and when the card about it in the menu was answered.
    var toured: Date?, invited: Date?
    /// How AI tools are written down here. When that changes, Pulse starts to compare from anew instead of calling it news.
    var form: Int?
    static let form = 2
    mutating func update() { guard form != Self.form else { return }; form = Self.form; guard aiSince != nil else { return }; addOns = addOns.filter { !$0.value.kind.isAI }; aiSince = nil }

    var here: [AddOn] { addOns.values.filter { $0.gone == nil } }
    func count(_ k: AddOn.Kind...) -> Int { here.count { k.contains($0.kind) } }

    // MARK: Packages

    /// Keeps what was read, and forgets projects that are gone.
    mutating func take(_ new: [PackSet], here: Set<String>) {
        for s in new { sets[s.id] = s }
        sets = sets.filter { here.contains($0.key) }
    }

    // MARK: AI tools and extensions

    /// Compares what was read with what was there before.
    /// `ai`: the AI tools, or the editor extensions. Each has a first time of its own.
    /// `unread`: files that are there, but could not be read. What they named before is not gone.
    mutating func take(_ all: [AddOnFound], ai: Bool, now: Date, first: Bool, unread: Set<String> = []) {
        let before = addOns, all = all.filter { $0.kind.isAI == ai }
        for f in all {
            guard var r = addOns[f.id] else {
                // The same tool in another copy of a project, or a new version of a plugin's script, is not news.
                let twin = before.values.contains { $0.kind == f.kind && $0.usedBy == f.usedBy && $0.name == f.name && (f.kind == .start ? $0.look.plugin == f.look.plugin && (f.look.plugin != nil && $0.look.event == f.look.event || $0.look.mark == f.look.mark) : $0.look.host == f.look.host && $0.look.runs == f.look.runs && f.kind == .tool) }
                var r = AddOn(id: f.id, kind: f.kind, name: f.name, usedBy: f.usedBy, path: f.path, look: f.look, since: first || twin ? nil : now, at: first || twin ? min(f.at, now) : now)
                if f.kind == .start, !first, !twin { r.changes = [AddOnChange(kind: .start, at: now, from: nil, to: f.look.mark)] }
                addOns[f.id] = r; continue
            }
            if let c = Self.change(r, f, now: now) { r.changes.append(c); if r.changes.count > 5 { r.changes.removeFirst() }; r.at = now }
            r.name = f.name; r.path = f.path; r.look = f.look; r.gone = nil; addOns[f.id] = r
        }
        let ids = Set(all.map(\.id))
        func isUnread(_ p: String) -> Bool { unread.contains { p == $0 || ["extensions.json", "installed_plugins.json"].contains(Folder.name($0)) && p.hasPrefix(Folder.parent($0) + "/") } }
        for (id, r) in addOns where !ids.contains(id) && r.kind.isAI == ai && !isUnread(r.path) { if r.gone == nil { addOns[id]!.gone = now } else if let g = r.gone, now.timeIntervalSince(g) > 60 * 86400 { addOns[id] = nil } }
    }

    static func change(_ r: AddOn, _ f: AddOnFound, now: Date) -> AddOnChange? {
        let a = r.look, b = f.look
        switch f.kind {
        case .tool:
            if let h = b.host, h != a.host, !sameOwner(a.host, h) { return AddOnChange(kind: .address, at: now, from: a.host, to: h) }
            // A version in the path, as in "tool-0.6.5/server", is only an update.
            func plain(_ r: String?) -> String? { r?.hasPrefix("Port ") == true ? "This Mac" : r?.replacing(/\d+(?:\.\d+)+/, with: "#") }
            if plain(b.runs) != plain(a.runs) { return AddOnChange(kind: .program, at: now, from: a.packageName ?? a.program.map(Folder.name) ?? a.host, to: b.packageName ?? b.program.map(Folder.name) ?? b.host) }
        case .skill:
            let was = a.scripts ?? [:], has = b.scripts ?? [:], new = has.keys.filter { was[$0] == nil }.sorted(), edited = has.keys.filter { was[$0] != nil && was[$0] != has[$0] }.sorted()
            let hosts = (b.hosts ?? []).filter { !(a.hosts ?? []).contains($0) }
            var c = AddOnChange(kind: .skill, at: now, from: a.version, to: b.version, scripts: new, edited: edited, hosts: hosts, same: a.repo == b.repo)
            if a.says != b.says {
                func lines(_ l: AddOnLook) -> [String] { l.text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
                let old = Set(lines(a)), all = lines(b), added = all.indices.filter { !old.contains(all[$0]) }
                c.count = added.count; c.lines = added.prefix(8).map { String(all[$0].prefix(300)) }
                if let i = added.first, i > 0 { c.before = String(all[i - 1].prefix(300)) }
                if added.isEmpty, new.isEmpty, edited.isEmpty, hosts.isEmpty { return a.version != b.version ? AddOnChange(kind: .version, at: now, from: a.version, to: b.version) : nil }
                return c
            }
            if !new.isEmpty || !edited.isEmpty || !hosts.isEmpty { return c }
        case .start: return nil
        case .editor: break
        }
        return a.version != b.version && (a.version != nil || b.version != nil) ? AddOnChange(kind: .version, at: now, from: a.version, to: b.version) : nil
    }
    /// Many websites live under these, each with another owner.
    private static let rented = ["github.io", "workers.dev", "pages.dev", "vercel.app", "netlify.app", "herokuapp.com", "fly.dev", "onrender.com", "run.app", "web.app", "azurewebsites.net", "amazonaws.com", "cloudfront.net", "ngrok.io", "ngrok.app", "ngrok-free.app", "trycloudflare.com", "railway.app", "deno.dev", "replit.app"]
    /// "mcp.linear.app" and "api.linear.app" are one owner.
    static func sameOwner(_ a: String?, _ b: String) -> Bool {
        a.map { owner($0) == owner(b) } ?? false
    }
    static func owner(_ h: String) -> String {
        let p = h.split(separator: "."), last = p.suffix(2).joined(separator: "."); if h.allSatisfy({ $0.isNumber || $0 == "." || $0 == ":" }) { return h }
        // "example.co.uk" is one name, with three parts.
        return p.count > 2 && (rentedAt(h) != nil || p[p.count - 2].count <= 3 && p[p.count - 1].count == 2) ? p.suffix(3).joined(separator: ".") : last
    }
    static func rentedAt(_ h: String) -> String? { rented.first { h.hasSuffix("." + $0) } }

    // MARK: What an add-on's page is about

    enum State: Equatable, Sendable {
        case open(AddOnChange), fine(AddOnChange), changed(AddOnChange), new, plain
        var isOpen: Bool { if case .open = self { true } else { false } }
    }
    func state(_ r: AddOn, now: Date) -> State {
        let odd = r.changes.last { $0.isOpen && now.timeIntervalSince($0.at) < Self.look }
        if let odd { return r.fine.contains(odd.key) ? .fine(odd) : .open(odd) }
        if let c = r.changes.last, now.timeIntervalSince(c.at) < Self.recent { return .changed(c) }
        if let s = r.since, now.timeIntervalSince(s) < Self.recent { return .new }
        return .plain
    }

    /// The same tool in another AI gets the same answer, and so does everything else one plugin runs.
    mutating func answer(_ id: String, _ key: String, _ yes: Bool) {
        guard let one = addOns[id] else { return }
        for (k, var r) in addOns where r.question == one.question {
            for key in one.kind == .start ? r.changes.map(\.key) : [key] { r.fine.removeAll { $0 == key }; if yes { r.fine.append(key) } }
            if r.fine.count > 20 { r.fine.removeFirst(r.fine.count - 20) }; addOns[k] = r
        }
    }

    // MARK: What is on the list

    /// Keeps what the comparison found. A case stays when the package is gone: the keys may still be known to somebody.
    /// `unread`: Pulse did not look at this one, so it is neither here nor gone.
    mutating func take(_ hits: [BadCase], near: [NearMiss], listed: (BadCase) -> Bool, unread: (BadCase) -> Bool = { _ in false }, now: Date) {
        self.near = near
        for h in hits {
            guard var c = cases[h.id] else { cases[h.id] = h; continue }
            // Back again after it was removed: that is a new case.
            if let g = c.gone { c.again = now; c.stopped = nil; c.programs = nil; c.moved = nil; c.keysAt = nil; c.step = !c.done && now.timeIntervalSince(g) < 86400 && c.step != nil ? 2 : nil; c.found = now; c.changed = []; c.done = false; c.came = h.came }
            // Now the version is known to be bad too, so an answer from before does not count.
            if !c.isSure, h.isSure { c.found = now; c.done = false }
            c.entry = h.entry; c.places = h.places; c.gone = nil; c.off = nil; c.came = c.came ?? h.came; c.keys = h.keys + c.keys.filter { k in !h.keys.contains { $0.id == k.id } }; cases[h.id] = c
        }
        for (id, c) in cases where !hits.contains(where: { $0.id == id }) && !unread(c) {
            // The same package in the same place, seen in another light. It is not gone.
            if hits.contains(where: { h in (h.doubt == .own) != (c.doubt == .own) && h.entry.key == c.entry.key && h.version == c.version && c.places.allSatisfy { p in h.places.contains { $0.id == p.id } } }) { cases[id] = nil; continue }
            if !listed(c) { if c.off == nil { cases[id]!.off = now } } else { if c.off != nil { cases[id]!.off = nil }; if c.gone == nil { cases[id]!.gone = now } }
            if let end = c.off ?? c.gone, now.timeIntervalSince(end) > 90 * 86400 { cases[id] = nil }
        }
    }
    /// What a page points at: the worst first, then the newest.
    var openCases: [BadCase] { let rank: [BadCase.State: Int] = [.bad: 0, .keys: 1, .maybe: 2]; return cases.values.filter { rank[$0.state] != nil }.sorted { (rank[$0.state]!, -$0.found.timeIntervalSince1970, $0.id) < (rank[$1.state]!, -$1.found.timeIntervalSince1970, $1.id) } }
}

struct AddOnFile: Sendable {
    let url: URL
    static func standard() -> AddOnFile? { (try? Database.storageURL()).map { AddOnFile(url: $0.deletingLastPathComponent().appendingPathComponent("add-ons.json")) } }
    func read() -> AddOnMemory { (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(AddOnMemory.self, from: $0) } ?? AddOnMemory() }
    func write(_ m: AddOnMemory) {
        guard let d = try? JSONEncoder().encode(m) else { return }
        do { try d.write(to: url, options: .atomic); try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path) } catch { NSLog("MojoPulse: could not save the add-ons: \(error.localizedDescription)") }
    }
}

// MARK: - The comparison

/// Looks up everything on this Mac in the list. Runs in the background, on copies.
enum AddOnMatch {
    struct App: Sendable { var id: String, name: String, path: String, bundle: String?, team: String?, version: String }
    struct Result: Sendable { var hits: [BadCase] = [], near: [NearMiss] = [], entries: [String: BadEntry] = [:] }

    /// The names an add-on can have on the list.
    static func keys(_ a: AddOn) -> [String] {
        let l = a.look
        return [l.package, l.host.map { "host\t\($0)" }, l.repo.map { "repo\t\($0.lowercased())" }].compactMap { $0 }
            + (a.kind == .editor ? l.program.map { id in l.market == "Marketplace" ? ["vscode\t\(id)"] : l.market == "Open VSX" ? ["openvsx\t\(id)"] : ["vscode\t\(id)", "openvsx\t\(id)"] } ?? [] : [])
            + (a.kind == .skill ? (l.hosts ?? []).map { "host\t\($0)" } : [])
    }

    /// Nil when a part of the list could not be read. Then nothing is known, and nothing changes.
    static func run(_ m: AddOnMemory, apps: [App], files: [URL], home: String = NSHomeDirectory(), shut: ShutFolders? = nil, now: Date) -> Result? {
        var wanted = Set(m.cases.values.map(\.entry.key)), packs: [String: [(set: String, version: String)]] = [:]
        for s in m.sets.values { for l in s.lines { if let i = l.lastIndex(of: "\t") { packs[String(l[..<i]), default: []].append((s.id, String(l[l.index(after: i)...]))) } } }
        wanted.formUnion(packs.keys); for a in m.here { wanted.formUnion(keys(a)) }
        for a in apps { if let b = a.bundle { wanted.insert("app\t\(b.lowercased())") }; if let t = a.team { wanted.insert("team\t\(t)") } }
        guard let entries = BadList.find(wanted, in: files) else { return nil }
        var r = Result(); r.entries = entries; guard !r.entries.isEmpty else { return r }
        var hits: [String: BadCase] = [:]
        func hit(_ kind: BadCase.Kind, _ name: String, _ version: String?, _ e: BadEntry, _ p: BadCase.Place, _ doubt: BadCase.Doubt? = nil) {
            let id = "\(e.key)\t\(version ?? "")\(doubt.map { "\t\($0.rawValue)" } ?? "")"; var e = e; if doubt != nil { e.versions = ["?"] }
            hits[id, default: BadCase(id: id, kind: kind, name: name, version: version, entry: e, places: [], found: now, doubt: doubt)].places.append(p)
        }

        for (key, all) in packs {
            guard let e = r.entries[key] else { continue }
            for (id, v) in all {
                guard let s = m.sets[id], !e.isHolder(v) else { continue }
                guard e.means(v), let k = PackKind(rawValue: e.kind) else { r.near.append(NearMiss(set: id, name: e.name, version: v, entry: e)); continue }
                let kind: BadCase.Doubt? = e.isAll && s.own?.contains(e.name) == true ? .own : nil
                if let shut, shut.has(s.path) {
                    // Pulse may not look there now. What it read before still counts.
                    let old = m.cases.values.lazy.filter { $0.gone == nil && $0.entry.key == key && $0.version == v }.flatMap(\.places).first { $0.id == id }
                    hit(.package, e.name, v, e, old ?? .init(id: id, name: s.name, isProject: s.isProject, path: s.path, spot: s.spots.first { $0.kind == k }?.path, kind: k), kind); continue
                }
                let c = PackReader.look(PackLine(kind: k, name: e.name, version: v), in: s.spots)
                // npm's own notes still name it, but somebody deleted its folder.
                if k == .npm, !c.isThere { continue }
                hit(.package, e.name, v, e, .init(id: id, name: s.name, isProject: s.isProject, path: s.path, folder: c.folder, spot: s.spots.first { x in x.kind == k && (c.folder?.hasPrefix(x.path) ?? true) }?.path, kind: k, runs: c.runs, asked: c.asked, direct: c.direct, born: c.born), kind)
            }
        }
        for a in m.here { for key in keys(a) {
            guard let e = r.entries[key] else { continue }
            // Which version of a package runs is only known once it is on this Mac, and then it is found above.
            let version = e.kind == "host" || e.kind == "repo" ? nil : a.look.version; guard e.means(version) else { continue }
            hit(a.kind == .editor ? .editor : a.kind == .tool ? .tool : .skill, a.name, version, e, .init(id: a.id, name: a.usedBy, isProject: false, path: a.path, folder: a.path, runs: true, born: a.kind == .editor ? a.at : a.since), a.kind == .skill && e.kind == "host" && !e.isNameOnly ? .named : nil)
        } }
        for a in apps where Folder.exists(a.path) { for key in [a.bundle.map { "app\t\($0.lowercased())" }, a.team.map { "team\t\($0)" }].compactMap({ $0 }) {
            if let e = r.entries[key], e.means(a.version) { hit(.app, a.name, a.version, e, .init(id: a.id, name: a.name, isProject: false, path: a.path, folder: a.path, runs: true, born: Folder.born(a.path))) }
        } }
        r.hits = hits.values.map { c in
            var c = c; c.places.sort { ($0.isProject ? 0 : 1, $0.name, $0.id) < ($1.isProject ? 0 : 1, $1.name, $1.id) }
            if c.isSure { c.keys = RiskKey.here(home, projects: c.places.filter(\.isProject).map { ($0.name, $0.path) }) }
            return c
        }
        .sorted { $0.id < $1.id }
        r.near.sort { ($0.name, $0.version, $0.set) < ($1.name, $1.version, $1.set) }
        return r
    }
}
