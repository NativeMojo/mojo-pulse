import Foundation

/// Where a kind of code package comes from. The raw value is the word in the list from MojoVerify.
enum PackKind: String, Codable, Sendable, CaseIterable {
    case npm, pypi, gem, crates, go
    var shop: String { switch self { case .npm: "npm"; case .pypi: "PyPI"; case .gem: "RubyGems"; case .crates: "crates.io"; case .go: "Go" } }
}

/// One folder that packages are installed in.
struct PackSpot: Codable, Equatable, Hashable, Sendable { var kind: PackKind, path: String, stamp = "" }

/// A project, or a folder that all of this Mac shares.
struct PackFound: Equatable, Sendable { var id: String, name: String, path: String, isProject = true, spots: [PackSpot] }

struct PackLine: Hashable, Sendable {
    let kind: PackKind, name: String, version: String
    /// It runs something by itself while it is installed.
    var runs = false
    /// It came from a place of its own, not from the public shop. Then a listed name can be another package.
    var own = false
    /// "npm⇥chalk", as in the list.
    var key: String { "\(kind.rawValue)\t\(name)" }
}

/// Plain looks at folders. They are much faster than FileManager, and never follow a link.
enum Folder {
    struct Entry { let name: String, isFolder: Bool, isLink: Bool }
    static func list(_ path: String) -> [Entry]? {
        guard let d = opendir(path) else { return nil }; defer { closedir(d) }
        var out: [Entry] = []
        while let e = readdir(d) {
            let n = withUnsafePointer(to: &e.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: Int(e.pointee.d_namlen) + 1) { String(cString: $0) } }
            if n == "." || n == ".." { continue }
            out.append(Entry(name: n, isFolder: e.pointee.d_type == DT_DIR, isLink: e.pointee.d_type == DT_LNK))
        }
        return out
    }
    static func folders(_ path: String) -> [String] { (list(path) ?? []).filter { $0.isFolder && !$0.name.hasPrefix(".") }.map { "\(path)/\($0.name)" } }
    static func info(_ path: String) -> stat? { var s = stat(); return lstat(path, &s) == 0 ? s : nil }
    static func exists(_ path: String) -> Bool { info(path) != nil }
    static func isFolder(_ path: String) -> Bool { info(path).map { $0.st_mode & S_IFMT == S_IFDIR } ?? false }
    static func changed(_ path: String) -> Date? { info(path).map { date($0.st_mtimespec) } }
    static func born(_ path: String) -> Date? { info(path).map { date($0.st_birthtimespec) } }
    static func date(_ t: timespec) -> Date { Date(timeIntervalSince1970: Double(t.tv_sec) + Double(t.tv_nsec) / 1e9) }
    /// A file up to a size, so nothing huge is read by accident.
    static func read(_ path: String, most: Int = 40_000_000) -> Data? {
        guard let s = info(path), s.st_mode & S_IFMT == S_IFREG, s.st_size <= most else { return nil }; return FileManager.default.contents(atPath: path)
    }
    static func json(_ path: String, most: Int = 40_000_000) -> [String: Any]? { read(path, most: most).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } }
    /// The same place, without links on the way. Nil when it is not there.
    static func real(_ path: String) -> String? { guard let r = realpath(path, nil) else { return nil }; defer { free(r) }; return String(cString: r) }
    static func name(_ path: String) -> String { (path as NSString).lastPathComponent }
    static func parent(_ path: String) -> String { (path as NSString).deletingLastPathComponent }
}

/// Places Pulse leaves alone: macOS would ask the user first, or they are on another disk, where a look can take forever.
struct ShutFolders: Sendable {
    let all: [String]
    init(_ home: String, _ closed: (String) -> Bool) {
        // The home folder can be a link itself.
        let real = Folder.real(home) ?? home, homes = real == home ? [home] : [home, real]
        all = homes.flatMap { h in ["Documents", "Desktop", "Downloads", "Library/Mobile Documents", "Library/CloudStorage"].map { "\(h)/\($0)" } }.filter(closed) + Self.disks(real)
    }
    func has(_ path: String) -> Bool { all.contains { path == $0 || path.hasPrefix($0 + "/") } }
    /// Where a link leads, when Pulse may look there.
    func open(_ path: String) -> String? { Folder.real(path).flatMap { has($0) ? nil : $0 } }

    /// Disks of other computers, drives that were plugged in, and everything that is mounted inside the home folder.
    private static func disks(_ home: String) -> [String] {
        let n = getfsstat(nil, 0, MNT_NOWAIT); guard n > 0 else { return [] }
        var all = Array<statfs>(repeating: statfs(), count: Int(n) + 8); let got = getfsstat(&all, Int32(all.count * MemoryLayout<statfs>.stride), MNT_NOWAIT)
        return all.prefix(max(0, Int(got))).compactMap { d in
            let at = withUnsafeBytes(of: d.f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            return at != "/" && !(home + "/").hasPrefix(at + "/") && (d.f_flags & UInt32(MNT_LOCAL) == 0 || at.hasPrefix("/Volumes/") || at.hasPrefix(home + "/")) ? at : nil
        }
    }
}

/// Finds the code packages that are really installed on this Mac. What a project only plans to install is not here.
struct PackReader: Sendable {
    var home = NSHomeDirectory()
    /// Homebrew, and the other places outside the home folder. Tests have their own.
    var outside = true
    /// Folders macOS keeps closed until the user allows it.
    var closed: @Sendable (String) -> Bool = { FolderAccess.isClosed($0) }

    // MARK: Where they are

    private static let never: Set<String> = ["node_modules", "Library", "DerivedData", "Pods", "Applications", "Pictures", "Movies", "Music", "Public", "site-packages", "__pycache__", "Downloads"]
    private static let bundles: Set<String> = ["app", "framework", "xcodeproj", "xcworkspace", "photoslibrary", "bundle", "xcassets", "xcarchive", "dSYM", "playground", "sparsebundle", "imovielibrary", "musiclibrary"]
    static let guarded = ["Documents", "Desktop"]
    /// Of the folders macOS protects, those that are there and that Pulse may not open.
    func shut() -> [String] { Self.guarded.filter { Folder.isFolder("\(home)/\($0)") && closed("\(home)/\($0)") } }

    /// Every project in the home folder. A project is a folder with a Git history, or the topmost one with packages in it.
    func projects() -> [PackFound] {
        var out: [String: PackFound] = [:], budget = 250_000, shut = Set(ShutFolders(home, closed).all)
        shut.insert("\(home)/Library")
        func walk(_ dir: String, _ depth: Int, _ project: String?) {
            guard budget > 0, !Task.isCancelled, let all = Folder.list(dir) else { return }
            budget -= 1
            var mine = project
            // `.git` is a file in a second copy of a project.
            if depth > 0, all.contains(where: { $0.name == ".git" }) { mine = dir }
            func add(_ kind: PackKind, _ path: String) {
                let p = mine ?? dir; mine = p
                out[p, default: PackFound(id: p, name: Folder.name(p), path: p, spots: [])].spots.append(PackSpot(kind: kind, path: path))
            }
            if depth > 0 {
                // Python can also be set up in the project folder itself.
                if all.contains(where: { $0.name == "pyvenv.cfg" }) { for s in Self.python(in: dir) { add(.pypi, s) } }
                if all.contains(where: { $0.name == "node_modules" && $0.isFolder }) { add(.npm, "\(dir)/node_modules") }
                for e in all where e.isFolder && [".venv", "venv", "env", ".env"].contains(e.name) { for s in Self.python(in: "\(dir)/\(e.name)") { add(.pypi, s) } }
            }
            for e in all where e.isFolder && !Self.never.contains(e.name) {
                let p = "\(dir)/\(e.name)"
                if shut.contains(p) || depth == 0 && e.name.hasPrefix(".") { continue }
                // An AI keeps its own copies of a project in there.
                if e.name == ".claude" { if Folder.isFolder("\(p)/worktrees") { walk("\(p)/worktrees", depth + 2, nil) }; continue }
                if e.name == ".worktrees" { walk(p, depth + 1, nil); continue }
                if e.name.hasPrefix(".") || Self.bundles.contains((e.name as NSString).pathExtension) || depth > 8 { continue }
                if depth > 0, ["venv", "env"].contains(e.name), Folder.exists("\(p)/pyvenv.cfg") { continue }
                if depth > 0, all.count < 40, AddOnTrash.isEnv(p) { for s in Self.python(in: p) { add(.pypi, s) }; continue }
                walk(p, depth + 1, mine)
            }
        }
        walk(home, 0, nil)
        return out.values.sorted { $0.path < $1.path }
    }

    /// `lib/python3.12/site-packages` of one Python.
    static func python(in root: String) -> [String] { Folder.folders("\(root)/lib").filter { Folder.name($0).hasPrefix("python") }.map { "\($0)/site-packages" }.filter(Folder.isFolder) }

    /// Folders with packages that no project owns.
    func shared() -> [PackFound] {
        let h = home, brew = outside ? ["/opt/homebrew", "/usr/local"] : []
        func inside(_ dirs: [String], _ rest: String) -> [String] { dirs.map { "\($0)/\(rest)" } }
        func add(_ id: String, _ name: String, _ kind: PackKind, _ paths: [String]) -> PackFound? {
            let real = paths.filter(Folder.isFolder); guard !real.isEmpty else { return nil }
            return PackFound(id: "all:\(id)", name: name, path: real[0], isProject: false, spots: real.map { PackSpot(kind: kind, path: $0) })
        }
        let node = inside(brew, "lib/node_modules") + inside(Folder.folders("\(h)/.nvm/versions/node") + Folder.folders("\(h)/.volta/tools/image/packages") + Folder.folders("\(h)/.asdf/installs/nodejs"), "lib/node_modules")
            + inside(Folder.folders("\(h)/.local/share/fnm/node-versions"), "installation/lib/node_modules") + ["\(h)/.npm-global/lib/node_modules", "\(h)/.bun/install/global/node_modules"] + inside(Folder.folders("\(h)/Library/pnpm/global"), "node_modules")
        let python = brew.flatMap(Self.python) + Folder.folders("\(h)/.pyenv/versions").flatMap(Self.python) + Folder.folders("\(h)/Library/Python").flatMap { Self.python(in: $0) + ["\($0)/lib/python/site-packages"] }
            + (outside ? Folder.folders("/Library/Frameworks/Python.framework/Versions").flatMap(Self.python) : []) + ["miniconda3", "anaconda3", "miniforge3"].flatMap { Self.python(in: "\(h)/\($0)") + Folder.folders("\(h)/\($0)/envs").flatMap(Self.python) }
        let gems = (Folder.folders("\(h)/.gem/ruby") + Folder.folders("\(h)/.local/share/gem/ruby") + (Folder.folders("\(h)/.rbenv/versions") + brew).flatMap { Folder.folders("\($0)/lib/ruby/gems") }).map { "\($0)/gems" }
        return [add("npm", "npm tools", .npm, node), add("npx", "Run with npx", .npm, inside(Folder.folders("\(h)/.npm/_npx"), "node_modules")),
                add("python", "Python", .pypi, python), add("pytools", "Python tools", .pypi, (Folder.folders("\(h)/.local/share/uv/tools") + Folder.folders("\(h)/.local/pipx/venvs")).flatMap(Self.python)), add("uv", "Run with uv", .pypi, ["\(h)/.cache/uv/archive-v0"]),
                add("gem", "Ruby", .gem, gems), add("crates", "Rust", .crates, Folder.folders("\(h)/.cargo/registry/src")), add("go", "Go", .go, ["\(h)/go/pkg/mod/cache/download"]),
                add("claude", "Claude plugins", .npm, Self.modules(under: "\(h)/.claude/plugins", 7) + Self.modules(under: "\(h)/Library/Application Support/Claude/Claude Extensions", 4))].compactMap { $0 }
    }
    /// The topmost `node_modules` folders under a place that is not a project.
    private static func modules(under dir: String, _ depth: Int) -> [String] {
        guard depth > 0 else { return [] }
        let f = Folder.folders(dir); if let m = f.first(where: { $0.hasSuffix("/node_modules") }) { return [m] }
        return f.flatMap { modules(under: $0, depth - 1) }
    }

    /// Homebrew's own tools and apps: how many, and the last change.
    func brew() -> (count: Int, at: Date)? {
        guard outside else { return nil }
        let dirs = ["/opt/homebrew/Cellar", "/opt/homebrew/Caskroom", "/usr/local/Cellar", "/usr/local/Caskroom"].filter(Folder.isFolder), n = dirs.reduce(0) { $0 + Folder.folders($1).count }
        return n == 0 ? nil : (n, dirs.compactMap(Folder.changed).max() ?? Date())
    }

    // MARK: What is in them

    /// Changes when something was installed in it or taken out.
    static func stamp(_ s: PackSpot) -> String? {
        guard let d = Folder.changed(s.path) else { return nil }
        let notes = s.kind == .npm ? [".package-lock.json", ".modules.yaml", ".yarn-integrity", ".yarn-state.yml", ".bun-tag"].compactMap { Folder.changed("\(s.path)/\($0)") } : []
        // Packages of one maker share a folder, and a new one in there does not change the folder above it.
        let makers = s.kind == .npm ? Self.makers(s.path).reduce(into: UInt64(14_695_981_039_346_656_037)) { h, t in h = (h ^ UInt64(max(0, t.timeIntervalSince1970 * 1000))) &* 1_099_511_628_211 } : 0
        return "\(Int(d.timeIntervalSince1970 * 1000))|\(notes.map { String(Int($0.timeIntervalSince1970 * 1000)) }.joined(separator: ","))|\(makers)"
    }
    private static func makers(_ path: String) -> [Date] { (Folder.list(path) ?? []).filter { $0.isFolder && $0.name.hasPrefix("@") }.map(\.name).sorted().compactMap { Folder.changed("\(path)/\($0)") } }
    /// When the last install happened.
    static func last(_ s: PackSpot) -> Date? { ([Folder.changed(s.path)] + (s.kind == .npm ? [".package-lock.json", ".modules.yaml", ".yarn-integrity", ".yarn-state.yml"].map { Folder.changed("\(s.path)/\($0)") } + makers(s.path).map(Optional.some) : [])).compactMap { $0 }.max() }

    static func read(_ s: PackSpot) -> Set<PackLine> {
        switch s.kind {
        case .npm: return npm(s.path)
        case .pypi:
            // uv keeps each package in a folder with a number for a name.
            let dirs = s.path.hasSuffix("/archive-v0") ? Folder.folders(s.path) : [s.path]
            return Set(dirs.flatMap { (Folder.list($0) ?? []).compactMap { e in e.name.wholeMatch(of: /(.+?)-([^-]+)\.(?:dist|egg)-info/).map { PackLine(kind: .pypi, name: plain(String($0.1)), version: String($0.2)) } } })
        case .gem: return Set(Folder.folders(s.path).compactMap { Folder.name($0).wholeMatch(of: /(.+?)-(\d[^-]*)(?:-.+)?/).map { PackLine(kind: .gem, name: String($0.1), version: String($0.2)) } })
        case .crates: return Set(Folder.folders(s.path).compactMap { Folder.name($0).wholeMatch(of: /(.+?)-(\d+\.\d+\.\d+.*)/).map { PackLine(kind: .crates, name: String($0.1), version: String($0.2)) } })
        case .go: return go(s.path)
        }
    }
    /// PyPI does not tell "_", "-" and "." apart.
    static func plain(_ n: String) -> String { n.lowercased().replacing(/[-_.]+/, with: "-") }

    private static func go(_ root: String) -> Set<PackLine> {
        var out: Set<PackLine> = []
        func walk(_ dir: String, _ name: String, _ depth: Int) {
            guard depth < 12, let all = Folder.list(dir) else { return }
            for e in all where e.isFolder {
                if e.name == "@v" {
                    // A capital letter is kept as "!" and a small one.
                    let module = name.replacing(/!([a-z])/) { $0.1.uppercased() }
                    for f in Folder.list("\(dir)/@v") ?? [] where f.name.hasSuffix(".zip") { out.insert(PackLine(kind: .go, name: module, version: String(f.name.dropLast(4)).replacing(/^v/, with: ""))) }
                } else { walk("\(dir)/\(e.name)", name.isEmpty ? e.name : "\(name)/\(e.name)", depth + 1) }
            }
        }
        walk(root, "", 0); return out
    }

    private static let publicShops: Set<String> = ["registry.npmjs.org", "registry.yarnpkg.com", "registry.npmmirror.com"]
    private static func npm(_ dir: String) -> Set<PackLine> {
        // npm writes down everything it installed. Good as long as nothing changed since.
        let note = "\(dir)/.package-lock.json"; var own: [String: String] = [:]
        if let all = Folder.json(note)?["packages"] as? [String: Any] {
            // Where each one came from. When most of them come from one other place, that is a copy of the public shop.
            let from = all.compactMapValues { (($0 as? [String: Any])?["resolved"] as? String).map { $0.hasPrefix("https://") || $0.hasPrefix("http://") ? AddOnReader.host($0) ?? "" : "-" } }, counts = Dictionary(from.values.map { ($0, 1) }, uniquingKeysWith: +)
            func isOwn(_ key: String) -> Bool { from[key].map { h in !publicShops.contains(h) && (h == "-" || counts[h]! * 2 <= from.count) } ?? false }
            if let a = Folder.changed(note), let b = Folder.changed(dir), a.addingTimeInterval(5) >= b { return Set(all.compactMap { key, v in
                guard let v = v as? [String: Any], v["link"] as? Bool != true, let r = key.range(of: "node_modules/", options: .backwards), let version = v["version"] as? String else { return nil }
                return PackLine(kind: .npm, name: v["name"] as? String ?? String(key[r.upperBound...]), version: version, runs: v["hasInstallScript"] as? Bool == true, own: isOwn(key))
            }) }
            // Older notes still say where a package came from.
            for (key, v) in all where isOwn(key) { own[key] = (v as? [String: Any])?["version"] as? String }
        }
        var out: Set<PackLine> = []; walk(dir) { p in if var l = package(p) { l.own = own["node_modules" + p.dropFirst(dir.count)] == l.version; out.insert(l) } }; return out
    }
    /// Every package folder in a `node_modules`, also the ones inside other packages.
    static func walk(_ dir: String, _ depth: Int = 0, _ each: (String) -> Void) {
        guard depth < 12, let all = Folder.list(dir) else { return }
        for e in all where e.isFolder {
            let p = "\(dir)/\(e.name)"
            // pnpm and Bun keep each package in a folder of its own, with links to it.
            if e.name == ".pnpm" || e.name == ".bun" { for x in Folder.list(p) ?? [] where x.isFolder { walk("\(p)/\(x.name)/node_modules", depth + 1, each) } } else if e.name.hasPrefix("@") {
                for x in Folder.list(p) ?? [] where x.isFolder { each("\(p)/\(x.name)"); walk("\(p)/\(x.name)/node_modules", depth + 1, each) }
            } else if !e.name.hasPrefix(".") { each(p); walk("\(p)/node_modules", depth + 1, each) }
        }
    }
    static func package(_ folder: String) -> PackLine? {
        autoreleasepool {
            guard let j = Folder.json("\(folder)/package.json", most: 2_000_000), let n = j["name"] as? String, let v = j["version"] as? String, !n.contains("\t"), !n.contains("\n"), !v.contains("\n") else { return nil }
            return PackLine(kind: .npm, name: n, version: v, runs: runs(j, folder))
        }
    }
    /// npm carries these out by itself, before or after it puts the package in place.
    private static func runs(_ j: [String: Any], _ folder: String) -> Bool {
        let s = j["scripts"] as? [String: Any]; return ["preinstall", "install", "postinstall"].contains { s?[$0] is String } || Folder.exists("\(folder)/binding.gyp")
    }

    // MARK: One package, looked at closely

    struct Close: Equatable, Sendable { var folder: String?, born: Date?, runs = false, asked: [String] = [], direct = false
        /// npm: a folder with this name is there. Its own file can name another version than the shop does.
        var isThere = false
    }

    /// Where a package is in a project, since when, and which other package asked for it.
    static func look(_ l: PackLine, in spots: [PackSpot]) -> Close {
        var c = Close(), named: String?
        for s in spots where s.kind == l.kind {
            switch s.kind {
            case .npm:
                walk(s.path) { p in
                    if p.hasSuffix("/node_modules/\(l.name)") { c.isThere = true; named = named ?? p }
                    guard let j = Folder.json("\(p)/package.json", most: 2_000_000), let n = j["name"] as? String else { return }
                    if n == l.name { c.isThere = true }
                    if n == l.name { if j["version"] as? String == l.version, c.folder == nil { c.folder = p; c.born = Folder.born(p); c.runs = runs(j, p) } } else if ["dependencies", "optionalDependencies", "peerDependencies"].contains(where: { (j[$0] as? [String: Any])?[l.name] != nil }), !c.asked.contains(n) { c.asked.append(n) }
                }
                if let j = Folder.json("\(Folder.parent(s.path))/package.json", most: 2_000_000), ["dependencies", "devDependencies", "optionalDependencies"].contains(where: { (j[$0] as? [String: Any])?[l.name] != nil }) { c.direct = true }
            case .pypi:
                for d in s.path.hasSuffix("/archive-v0") ? Folder.folders(s.path) : [s.path] { for e in Folder.list(d) ?? [] {
                    guard let m = e.name.wholeMatch(of: /(.+?)-([^-]+)\.(?:dist|egg)-info/) else { continue }
                    if plain(String(m.1)) == l.name { if String(m.2) == l.version { c.folder = d; c.born = Folder.born("\(d)/\(e.name)") } } else if let t = Folder.read("\(d)/\(e.name)/METADATA", most: 4_000_000).map({ String(decoding: $0, as: UTF8.self) }),
                        t.split(separator: "\n").contains(where: { $0.hasPrefix("Requires-Dist: ") && plain(String($0.dropFirst(15).prefix { $0.isLetter || $0.isNumber || "-_.".contains($0) })) == l.name }) { c.asked.append(String(m.1)) }
                } }
            case .gem, .crates: if let f = Folder.folders(s.path).first(where: { let n = Folder.name($0), full = "\(l.name)-\(l.version)"; return n == full || s.kind == .gem && n.hasPrefix(full + "-") }) { c.folder = f; c.born = Folder.born(f) }
            case .go: c.folder = s.path; c.born = Folder.changed(s.path)
            }
        }
        // Its own file can name another version than the shop did.
        if c.folder == nil, let named { c.folder = named; c.born = Folder.born(named) }
        c.asked = Array(c.asked.sorted().prefix(3)); return c
    }
}

/// What macOS lets Pulse open. Asking this never makes macOS ask the user.
enum FolderAccess {
    private typealias Ask = @convention(c) (CFString, CFDictionary?) -> Int32
    private static let ask: Ask? = dlopen("/System/Library/PrivateFrameworks/TCC.framework/TCC", RTLD_LAZY).flatMap { dlsym($0, "TCCAccessPreflight") }.map { unsafeBitCast($0, to: Ask.self) }
    private static func may(_ service: String) -> Bool { ask.map { $0(service as CFString, nil) == 0 } ?? false }
    static func isClosed(_ path: String) -> Bool {
        if may("kTCCServiceSystemPolicyAllFiles") { return false }
        switch (path as NSString).lastPathComponent { case "Documents": return !may("kTCCServiceSystemPolicyDocumentsFolder"); case "Desktop": return !may("kTCCServiceSystemPolicyDesktopFolder"); case "Downloads": return !may("kTCCServiceSystemPolicyDownloadsFolder"); case "Mobile Documents", "CloudStorage": return true; default: return false }
    }
    static let settings = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles")
}
