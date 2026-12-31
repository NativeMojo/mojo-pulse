import AIModel
import AppKit
import Foundation

// The guide for something that is known to be bad: stop it, remove it, change the keys. From the design signed off
// on 2026-12-31. Pulse does three things here that it does nowhere else, each only after a click: it asks programs to
// quit, it moves one folder of downloaded packages to the Trash, and it asks MojoVerify how old one address is.

// MARK: - 1. Programs that use it now

struct AddOnProgram: Equatable, Sendable, Identifiable {
    enum Kind: Equatable, Sendable { case works, window, runs, open }
    struct One: Equatable, Sendable { let id: ProcID, path: String }
    var id: String, name: String, kind: Kind
    /// The app to ask. Empty for a program that is no app.
    var app = ""
    /// Whose icon it gets, and which app has its window.
    var face = "", window = ""
    /// The copies of the app that it belongs to. The same app can be open twice, once for the user and once for a tool.
    var copies: Set<pid_t> = []
    var all: [One] = [], since: Date

    static let shells: Set<String> = ["zsh", "bash", "sh", "fish", "tcsh", "csh", "ksh", "dash", "nu", "pwsh"]
    /// These hold many windows of the user. What runs in them is listed by itself.
    static let holders: Set<String> = ["login", "tmux", "screen"]
    /// Terminals and shells wait for this one. Others are asked to end.
    static func signal(_ path: String) -> Int32 { shells.contains(Folder.name(path)) ? SIGHUP : SIGTERM }
}

enum AddOnPrograms {
    /// Projects inside a project that have packages of their own, without the bad one. What works there has nothing to do with it.
    static func others(_ c: BadCase, _ m: AddOnMemory) -> [String] {
        let mine = Set(c.places.map(\.id)), kinds = Set(c.places.compactMap(\.kind))
        return m.sets.values.filter { s in s.isProject && !mine.contains(s.id) && s.spots.contains { kinds.contains($0.kind) } && c.places.contains { $0.isProject && s.path.hasPrefix($0.path + "/") } }.map(\.path)
    }
    /// Everything that uses it right now.
    static func now(_ c: BadCase, but: [String] = [], home: String = NSHomeDirectory()) -> [AddOnProgram] {
        switch c.kind {
        case .package:
            // Projects: whatever works in them. For all of this Mac: whatever was started from its folder.
            return group(ProcessTable.working(in: folders(c).filter { $0 != home && $0.hasPrefix("/") }, but: but))
        case .app: let paths = c.places.map(\.path); return group(ProcessTable.mine { p in paths.contains { p.path.hasPrefix($0 + "/") } }, open: true)
        case .editor, .tool, .skill: let names = Set(c.places.map(\.name)); return group(ProcessTable.mine { p in ProcessTable.engine(p).map { names.contains($0.name) } ?? false || names.contains(app(p.path).map(title) ?? "") }, open: true)
        }
    }

    /// A tool for all of this Mac brings its own packages along, so all of the tool counts, not only the bad part in it.
    static func folders(_ c: BadCase) -> [String] {
        c.places.map { p in
            guard !p.isProject, let f = p.folder else { return p.path }
            if let r = f.range(of: "/_npx/") { return String(f[..<r.upperBound] + f[r.upperBound...].prefix { $0 != "/" }) }
            if p.kind == .npm, let s = p.spot, f.hasPrefix(s + "/") { let w = f.dropFirst(s.count + 1).split(separator: "/"); return "\(s)/\(w.prefix(w.first?.hasPrefix("@") == true ? 2 : 1).joined(separator: "/"))" }
            if p.kind == .pypi, let r = f.range(of: "/lib/python"), Folder.exists("\(f[..<r.lowerBound])/pyvenv.cfg") { return String(f[..<r.lowerBound]) }
            return f
        }
    }

    /// "/Applications/Visual Studio Code.app/…/Code Helper.app/…" is Visual Studio Code.
    static func app(_ path: String) -> String? { path.range(of: ".app/").map { String(path[..<$0.lowerBound]) + ".app" } }
    static func title(_ app: String) -> String { let n = Folder.name(app).replacing(/\.app$/, with: ""); return ["Visual Studio Code": "VS Code", "Visual Studio Code - Insiders": "VS Code Insiders", "iTerm": "iTerm"][n] ?? n }

    /// One line for each app or program, however many processes it has.
    static func group(_ all: [Started], open: Bool = false, engine: (Proc) -> Engine? = ProcessTable.engine) -> [AddOnProgram] {
        var out: [AddOnProgram] = []
        func add(_ id: String, _ name: String, _ kind: AddOnProgram.Kind, app: String = "", face: String = "", window: String = "", _ p: Proc, _ s: Started) {
            let one = AddOnProgram.One(id: ProcID(pid: p.pid, start: p.start), path: p.path), at = Date(timeIntervalSince1970: Double(p.start) / 1e6)
            let copies = app.isEmpty ? [] : Set(([p] + s.from).filter { $0.path.hasPrefix(app + "/") }.map(\.pid))
            if let i = out.firstIndex(where: { $0.id == id }) { out[i].all.append(one); out[i].copies.formUnion(copies); out[i].since = min(out[i].since, at); if kind == .works { out[i].kind = .works } } else { out.append(AddOnProgram(id: id, name: name, kind: kind, app: app, face: face.nonEmpty ?? app, window: window.nonEmpty ?? app, copies: copies, all: [one], since: at)) }
        }
        for s in all {
            let p = s.proc, top = ([p] + s.from).compactMap { app($0.path) }.last ?? ""
            guard !p.path.isEmpty, !p.path.hasPrefix("/System/"), !p.path.hasPrefix("/usr/libexec/"), !p.path.hasPrefix("/usr/sbin/"), !AddOnProgram.holders.contains(Folder.name(p.path).lowercased()) else { continue }
            if let e = engine(p) {
                // An AI in an app of its own is asked as an app. One in a terminal is only that program.
                let own = !top.isEmpty && Engine.identify(path: top + "/")?.0.id == e.id
                add(own ? "app|\(top)" : "ai|\(e.id)", own ? title(top) : e.name, open ? .open : .works, app: own ? top : "", face: own ? top : e.appPath() ?? "", window: top, p, s)
            } else if AddOnProgram.shells.contains(Folder.name(p.path)) {
                if top.isEmpty { add("shell|\(p.name)", p.name, .window, p, s) } else { add("app|\(top)", title(top), .window, app: top, p, s) }
            } else if let a = app(p.path) { add("app|\(a)", title(a), open ? .open : .works, app: a, p, s) } else {
                add("run|\(p.name)", ["node": "Node", "python": "Python", "ruby": "Ruby", "bun": "Bun", "deno": "Deno"][p.name] ?? p.name, .runs, window: top, p, s)
            }
        }
        let rank: [AddOnProgram.Kind: Int] = [.works: 0, .open: 0, .window: 1, .runs: 2]
        return out.sorted { (rank[$0.kind]!, $0.since) < (rank[$1.kind]!, $1.since) }
    }

    /// Asks a program to quit, the normal way. `hard`: ends it, and what it has not saved is lost.
    @MainActor static func quit(_ p: AddOnProgram, hard: Bool = false) {
        let apps = p.app.isEmpty ? [] : NSWorkspace.shared.runningApplications.filter { $0.bundleURL?.path == p.app && p.copies.contains($0.processIdentifier) }
        for a in apps { if hard { a.forceTerminate() } else { a.terminate() } }
        guard apps.isEmpty || hard else { return }
        // Only what is still that same program: a number can have been given to another.
        for o in p.all where o.id.pid > 1 && ProcessTable.isRunning(o.id, path: o.path) { kill(o.id.pid, hard ? SIGKILL : AddOnProgram.signal(o.path)) }
    }
    @MainActor static func show(_ p: AddOnProgram) {
        let a = p.window.nonEmpty ?? p.app; guard !a.isEmpty else { return }
        NSWorkspace.shared.runningApplications.first { $0.bundleURL?.path == a }?.activate()
    }
}

extension AddOnProgram.Kind: Hashable {}

// MARK: - 2. The Trash

enum AddOnTrash {
    struct Moved: Codable, Equatable, Sendable { var from: String, to: String }

    /// A Python folder with nothing of the user in it. Python can also be set up in the middle of a project.
    static func isEnv(_ path: String) -> Bool {
        guard Folder.exists("\(path)/pyvenv.cfg"), let all = Folder.list(path) else { return false }
        return all.allSatisfy { ["bin", "lib", "lib64", "include", "share", "etc", "man", "pyvenv.cfg", ".gitignore", "CACHEDIR.TAG", ".lock", ".DS_Store"].contains($0.name) }
    }
    /// Only a folder that holds nothing but downloaded packages, inside the home folder, and never a link.
    static func may(_ path: String, home: String = NSHomeDirectory()) -> Bool {
        guard path.hasPrefix(home + "/"), !path.components(separatedBy: "/").contains(".."), Folder.isFolder(path) else { return false }
        let name = Folder.name(path), rest = path.dropFirst(home.count + 1).split(separator: "/")
        // In "lib" and "global" are the tools for all of this Mac, npm among them.
        if name == "node_modules" { return !["lib", "global"].contains(Folder.name(Folder.parent(path))) }
        if isEnv(path) { return true }
        if rest.count == 3, rest[0] == ".npm", rest[1] == "_npx" { return true }
        return rest.starts(with: [".cargo", "registry", "src"]) && rest.count == 5
    }
    /// Moves them, and says where they are now.
    static func move(_ paths: [String], home: String = NSHomeDirectory()) -> (moved: [Moved], refused: Bool) {
        var out: [Moved] = [], refused = false
        for p in paths where Folder.exists(p) {
            var to: NSURL?
            guard may(p, home: home), (try? FileManager.default.trashItem(at: URL(fileURLWithPath: p), resultingItemURL: &to)) != nil, let t = to?.path else { refused = true; continue }
            out.append(Moved(from: p, to: t))
        }
        return (out, refused)
    }
    /// It can come back while it is still in the Trash and nothing took its place.
    static func can(_ m: [Moved]) -> Bool { !m.isEmpty && m.allSatisfy { Folder.exists($0.to) && !Folder.exists($0.from) } }
    static func back(_ m: [Moved]) -> Bool { can(m) && m.allSatisfy { (try? FileManager.default.moveItem(atPath: $0.to, toPath: $0.from)) != nil } }
}

// MARK: - 3. How it leaves this Mac

struct AddOnPlan: Equatable {
    /// Folders Pulse can move to the Trash.
    var trash: [String] = []
    /// What to type in the Terminal, and where.
    var line: String?, inside = ""
    var get = "", getText = ""
    /// Nothing for the Trash: what the user does instead.
    var title = "", text = "", app = "", appName = "", show: [String] = []

    static func make(_ c: BadCase) -> AddOnPlan {
        var p = AddOnPlan(); guard let one = c.places.first else { return p }
        // One way out at a time. The same package can also be there for all of this Mac, and that comes after the projects.
        func npx(_ p: BadCase.Place) -> Bool { p.spot?.contains("/_npx/") ?? false }
        let mine = c.places.filter { $0.isProject == one.isProject && npx($0) == npx(one) }
        let safe = c.entry.safe, name = c.name, spots = mine.compactMap(\.spot).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }, projects = c.places.filter(\.isProject)
        p.inside = projects.count == 1 ? AddOnText.quoted(projects[0].name) : projects.isEmpty ? "" : "each project"
        p.show = c.places.compactMap { $0.folder ?? $0.path.nonEmpty }
        switch c.kind {
        case .package where one.kind == .npm && one.isProject:
            p.trash = spots; p.show = spots; let ask = one.direct ? nil : one.asked.first
            if let safe { p.line = npm(one.path, "\(name)@\(safe)", add: true); p.get = "Get the safe version" } else { p.line = npm(one.path, ask ?? name, add: false); p.get = "Get the rest back without it"; if let ask { p.getText = "This takes out \(AddOnText.quoted(ask)), which needs it." } }
        case .package where one.kind == .pypi && one.isProject:
            let envs = Array(Set(spots.map { $0.components(separatedBy: "/lib/python")[0] })).sorted()
            if let mixed = envs.first(where: { Folder.exists($0) && !AddOnTrash.isEnv($0) }) {
                // The user's own files are in there too, so the folder stays.
                let at = mine.first { mixed == $0.path || mixed.hasPrefix($0.path + "/") } ?? one, pip = "\(mixed == at.path ? "" : mixed.hasPrefix(at.path + "/") ? "\(mixed.dropFirst(at.path.count + 1))/" : mixed + "/")bin/pip"; p.show = [mixed]; p.inside = AddOnText.quoted(at.name)
                p.title = "Take it out in the Terminal"; p.text = "Do that in \(p.inside)."; p.line = safe.map { "\(pip) install \"\(name)==\($0)\"" } ?? "\(pip) uninstall \(name)"; return p
            }
            p.trash = envs; p.show = envs; let env = Folder.name(envs.first ?? ".venv")
            if let safe { p.get = "Get the safe version"; p.line = Folder.exists("\(one.path)/uv.lock") ? "uv add \"\(name)==\(safe)\"" : "python3 -m venv \(env) && \(env)/bin/pip install \"\(name)==\(safe)\""; if p.line?.hasPrefix("uv") == false { p.getText = "Then install the rest the way you always do." } } else { p.get = "Get the rest back without it"; p.getText = "Take \(AddOnText.quoted(name)) out of your list of packages. Then install the rest the way you always do." }
        case .package:
            // For all of this Mac.
            if one.kind == .npm, let s = one.spot, s.contains("/_npx/") { p.trash = spots.map(Folder.parent); p.show = p.trash } else if one.kind == .crates { p.trash = mine.compactMap(\.folder) } else {
                p.title = "Take it out in the Terminal"
                switch one.kind {
                case .npm: p.line = "npm uninstall -g \(name)"
                case .pypi: p.line = "python3 -m pip uninstall \(name)"
                case .gem: p.line = "gem uninstall \(name)"
                case .go: p.line = "go clean -modcache"; p.text = "This empties the store of downloaded Go packages. Go gets the good ones again."
                default: break
                }
            }
        case .editor:
            let to = one.name; p.appName = to; p.title = "Uninstall it in \(to)"; p.text = "Open Extensions, find \(name) and press Uninstall. Pulse sees when it is gone."; p.app = editors[to].flatMap { n in ["/Applications/\(n).app", "\(NSHomeDirectory())/Applications/\(n).app"].first(where: Folder.exists) } ?? ""
        case .tool: p.title = "Take it out of \(one.name)"; p.text = "Remove \(AddOnText.quoted(name)) in the settings of \(one.name), or from the file \(AddOnText.quoted(Folder.name(one.path))). Pulse sees when it is gone."; p.show = [one.path]
        case .skill: p.title = "Put the skill in the Trash"; p.text = "Drag the folder \(AddOnText.quoted(Folder.name(one.path))) there yourself. Pulse sees when it is gone."; p.show = [one.path]
        case .app: p.title = "Put the app in the Trash"; p.text = "Drag it there yourself. Pulse sees when it is gone."; p.show = [one.path]
        }
        return p
    }
    static let editors = ["VS Code": "Visual Studio Code", "VS Code Insiders": "Visual Studio Code - Insiders", "Cursor": "Cursor", "Windsurf": "Windsurf", "Antigravity": "Antigravity", "VSCodium": "VSCodium"]

    /// The project says which tool installs its packages, by the file it keeps.
    static func npm(_ project: String, _ what: String, add: Bool) -> String {
        for (file, tool) in [("pnpm-lock.yaml", "pnpm"), ("yarn.lock", "yarn"), ("bun.lock", "bun"), ("bun.lockb", "bun")] where Folder.exists("\(project)/\(file)") { return "\(tool) \(add ? "add" : "remove") \(what)" }
        return "npm \(add ? "install" : "uninstall") \(what)"
    }

    /// The version that is there now, when it is another one.
    static func here(_ c: BadCase, _ m: AddOnMemory) -> String? {
        for p in c.places { for l in m.sets[p.id]?.lines ?? [] where l.hasPrefix("\(c.entry.kind)\t\(c.entry.name)\t") { if let v = l.split(separator: "\t").last.map(String.init), v != c.version, !c.entry.has(v) { return v } } }
        return nil
    }
}

extension BadCase {
    /// The step the guide opens at: 0 what happened, 1 stop it, 2 remove it, 3 the keys, 4 done.
    var opensAt: Int {
        switch state { case .fine, .clear: 4; case .keys: max(2, min(3, step ?? 3)); default: min(2, step ?? 0) }
    }
    /// The guide is for something that is surely bad. The rest keeps its own page.
    var hasGuide: Bool { isSure && off == nil }
}

// MARK: - The guide

/// Goes through it with the user. In practice it does the same with a pretend package, and touches nothing.
@MainActor final class AddOnGuide: ObservableObject {
    let id: String
    var isPractice: Bool { watch == nil }
    private let watch: AddOnWatch?
    @Published private var own: BadCase?
    /// Nil until Pulse looked for the first time.
    @Published private(set) var programs: [AddOnProgram]?
    /// Programs that were asked to quit, and when.
    @Published private(set) var asked: [String: Date] = [:]
    /// macOS did not let Pulse move the folder.
    @Published private(set) var refused = false
    @Published private(set) var moving = false
    /// "Next" was pressed while it was still here.
    @Published private(set) var stillHere = false
    /// What is in the Trash can still come back.
    @Published private(set) var canPutBack = false
    /// The window is covered, so there is no hurry.
    var isSlow = false
    /// In practice, a button that would leave Pulse says so for a moment.
    @Published private(set) var told: String?

    init(_ id: String, _ watch: AddOnWatch) { self.id = id; self.watch = watch }
    init(practice now: Date) { let c = AddOnPractice.bad(now); id = c.id; watch = nil; own = c }

    var item: BadCase? { watch?.memory.cases[id] ?? own }
    /// What the pages read. In practice there is only the pretend package.
    var memory: AddOnMemory {
        if let watch { return watch.memory }
        var m = AddOnMemory(); if let own { m.cases[own.id] = own; if own.moved != nil, installed { m.sets = AddOnPractice.sets(own) } }; return m
    }
    /// Practice: the safe version came.
    @Published private(set) var installed = false
    private func edit(_ f: (inout BadCase) -> Void) { if let watch { watch.edit(id, f) } else if var c = own { f(&c); own = c } }

    func reached(_ n: Int) { if item?.step != n, n < 4 { edit { $0.step = n } }; if n != 2 { stillHere = false } }

    // MARK: Stop it

    /// For the first page: how many programs use it.
    func look() async {
        if isPractice { if programs == nil, item?.stopped == nil { programs = AddOnPractice.programs(AppClock.now) }; return }
        #if DEBUG
        if PageDrawing.sampled { return }
        #endif
        guard let c = item, c.gone == nil else { return }
        let but = AddOnPrograms.others(c, memory); programs = await Task.detached(priority: .userInitiated) { AddOnPrograms.now(c, but: but) }.value
    }

    /// Looks again and again until nothing uses it. True when it was running and all of it stopped.
    func untilStopped() async -> Bool {
        await look()
        if isPractice { var had = programs?.count ?? 0; while !Task.isCancelled { if programs?.isEmpty == true { let n = had; edit { $0.stopped = Date(); $0.programs = n }; return true }; had = max(had, programs?.count ?? 0); try? await Task.sleep(for: .milliseconds(300)) }; return false }
        #if DEBUG
        if PageDrawing.sampled { return false }
        #endif
        // One that quits before the next look still counts.
        var most = programs?.count ?? 0
        while !Task.isCancelled {
            guard let c = item else { return false }
            let but = AddOnPrograms.others(c, memory), now = await Task.detached(priority: .userInitiated) { AddOnPrograms.now(c, but: but) }.value
            if Task.isCancelled { return false }
            if programs != now { programs = now }; if !asked.isEmpty { asked = asked.filter { a in now.contains { $0.id == a.key } } }; most = max(most, now.count)
            if now.isEmpty, most > 0 { let n = most; edit { $0.stopped = Date(); $0.programs = n }; return true }
            try? await Task.sleep(for: .seconds(isSlow ? 6 : 1.2))
        }
        return false
    }
    func quit(_ p: AddOnProgram, hard: Bool = false) {
        asked[p.id] = asked[p.id] ?? Date()
        if isPractice { Task { try? await Task.sleep(for: .milliseconds(700)); programs?.removeAll { $0.id == p.id } } } else { AddOnPrograms.quit(p, hard: hard) }
    }
    func quitAll() { programs?.forEach { quit($0) } }
    /// It was asked some seconds ago and is still there.
    func isStuck(_ p: AddOnProgram, now: Date = Date()) -> Bool { !isPractice && asked[p.id].map { now.timeIntervalSince($0) > 5 } ?? false }

    // MARK: Remove it

    func trash() {
        guard !moving, let c = item else { return }; moving = true; refused = false
        let paths = AddOnPlan.make(c).trash
        Task {
            if isPractice { try? await Task.sleep(for: .milliseconds(600)); edit { $0.moved = [.init(from: "", to: "")]; $0.gone = Date() }; canPutBack = true; moving = false; return }
            let r = await Task.detached(priority: .userInitiated) { AddOnTrash.move(paths) }.value
            if !r.moved.isEmpty { edit { $0.moved = r.moved }; canPutBack = true }; refused = r.refused; moving = false
            await watch?.recheck(near: c.places.map(\.path))
        }
    }
    func putBack() {
        guard !moving, let c = item, let m = c.moved else { return }
        if isPractice { installed = false; edit { $0.moved = nil; $0.gone = nil }; return }
        moving = true
        Task {
            // Not something that came back by itself, so it is no new case.
            if await Task.detached(priority: .userInitiated, operation: { AddOnTrash.back(m) }).value { edit { $0.moved = nil; $0.gone = nil; $0.step = 2 } }
            moving = false; await watch?.recheck(near: c.places.map(\.path))
        }
    }
    /// Reads the folders again whenever something in them changed.
    func untilGone() async {
        guard let watch else { return }
        #if DEBUG
        if PageDrawing.sampled { return }
        #endif
        var last: [Date?]?
        while !Task.isCancelled, let c = item {
            let marks = await Task.detached { Self.marks(c) }.value
            if let l = last, l != marks { try? await Task.sleep(for: .seconds(1)); await watch.recheck(near: c.places.map(\.path)); if item?.gone != nil { stillHere = false; refused = false } }
            last = marks; let back = await Task.detached { [m = item?.moved] in m.map(AddOnTrash.can) ?? false }.value; if back != canPutBack { canPutBack = back }
            try? await Task.sleep(for: .seconds(isSlow ? 8 : 2))
        }
    }
    private nonisolated static func marks(_ c: BadCase) -> [Date?] {
        c.places.flatMap { p in [p.path, Folder.parent(p.path), p.folder, p.spot, p.spot.map { "\($0)/.package-lock.json" }, c.kind == .editor ? "\(Folder.parent(p.path))/extensions.json" : nil].map { $0.flatMap(Folder.changed) } }
    }
    /// "Next": goes on when it is gone. True then.
    func isGone() async -> Bool {
        if isPractice { return item?.gone != nil }
        if item?.gone == nil { await watch?.recheck(near: item?.places.map(\.path) ?? []) }
        stillHere = item?.gone == nil; return !stillHere
    }
    /// Practice: what the line in the Terminal would do.
    func pretendInstall() { guard isPractice, item?.gone != nil else { return }; Task { try? await Task.sleep(for: .milliseconds(900)); installed = true } }

    // MARK: Keys

    func changed(_ key: String, _ yes: Bool) { if let watch { watch.changed(id, key, yes) } else { edit { c in c.changed.removeAll { $0 == key }; if yes { c.changed.append(key); c.keysAt = Date() } } } }

    /// Practice opens nothing. It says so on the button.
    func pretend(_ label: String) { told = label; Task { try? await Task.sleep(for: .seconds(1.6)); if told == label { told = nil } } }

    #if DEBUG
    func preview(_ p: [AddOnProgram]?, asked a: [String: Date] = [:], refused r: Bool = false, installed i: Bool = false, back: Bool = true, practice c: BadCase? = nil) { programs = p; asked = a; refused = r; installed = i; canPutBack = back; if let c { own = c } }
    #endif
}

// MARK: - Practice

/// A package that does not exist, in a project that does not exist.
enum AddOnPractice {
    static func bad(_ now: Date, _ calendar: Calendar = .current) -> BadCase {
        func ago(_ m: Double) -> Date { max(calendar.startOfDay(for: now), now.addingTimeInterval(-m * 60)) }
        let p = "/pretend/shop-website"
        return BadCase(id: "practice", kind: .package, name: "tint-shelf", version: "2.1.4", entry: BadEntry(kind: "npm", name: "tint-shelf", versions: ["2.1.4"], at: ago(47), safe: "2.1.3"),
                       places: [.init(id: p, name: "shop-website", isProject: true, path: p, folder: "\(p)/node_modules/tint-shelf", spot: "\(p)/node_modules", kind: .npm, runs: true, asked: ["row-lantern"], born: ago(15))], found: ago(14), came: .init(who: "Claude", isAI: true, at: ago(15)),
                       keys: [RiskKey(id: "github", path: ""), RiskKey(id: "ssh", count: 2, path: ""), RiskKey(id: "npm", path: ""), RiskKey(id: "env|shop-website", path: "\(p)/.env")])
    }
    static func programs(_ now: Date, _ calendar: Calendar = .current) -> [AddOnProgram] {
        func ago(_ m: Double) -> Date { max(calendar.startOfDay(for: now), now.addingTimeInterval(-m * 60)) }
        return [AddOnProgram(id: "1", name: "Claude", kind: .works, app: "Claude", since: ago(22)), AddOnProgram(id: "2", name: "Terminal", kind: .window, app: "Terminal", since: ago(40)), AddOnProgram(id: "3", name: "Node", kind: .runs, since: ago(13))]
    }
    static func sets(_ c: BadCase) -> [String: PackSet] { let p = c.places[0]; return [p.id: PackSet(id: p.id, name: p.name, path: p.path, spots: [], packs: "npm\ttint-shelf\t2.1.3", count: 1, at: Date())] }
}
