import CryptoKit
import Foundation

/// An AI tool, a skill, something that runs with an AI, or an editor extension.
struct AddOn: Codable, Equatable, Sendable, Identifiable {
    enum Kind: String, Codable, Sendable { case tool, skill, start, editor
        var isAI: Bool { self != .editor }
    }
    var id: String, kind: Kind, name: String
    /// "Claude", "Cursor", "VS Code".
    var usedBy: String
    /// The file that names it, or its own folder.
    var path: String
    var look: AddOnLook
    /// When it was new here. Nil for one that was here before Pulse looked.
    var since: Date?
    /// The last change, as far as the files can tell. The settings of an AI change all day, so for a tool
    /// in there it is `distantPast` until Pulse sees one.
    var at: Date
    var when: Date? { at == .distantPast ? nil : at }
    /// Oldest first.
    var changes: [AddOnChange] = []
    /// What the user said is fine.
    var fine: [String] = []
    var gone: Date?
    var stamp = ""
}

/// What Pulse read about one add-on. Never a key, a password or a value from its settings.
struct AddOnLook: Codable, Equatable, Sendable {
    /// Nil: always the newest one.
    var version: String?
    /// The web address it sends to.
    var host: String?
    /// It runs on this Mac, and the address is only one of the words it is started with.
    var isLocal: Bool?
    /// "npm⇥mail-helper": the package that is fetched and run.
    var package: String?
    /// The file or program it starts.
    var program: String?
    /// "owner/name" on GitHub.
    var repo: String?
    var plugin: String?
    /// Editor extension: which shop it came from.
    var market: String?
    /// Runs with an AI: at which moment.
    var event: String?
    /// Stands for the whole command, so a change shows without keeping the words.
    var mark: String?
    /// Skill: its scripts, and a mark for what is in each.
    var scripts: [String: String]?
    /// Skill: web addresses in it.
    var hosts: [String]?
    /// Skill: what it tells the AI, packed.
    var says: Data?

    var text: String { says.flatMap { try? ($0 as NSData).decompressed(using: .zlib) as Data }.map { String(decoding: $0, as: UTF8.self) } ?? "" }
    static func pack(_ t: String) -> Data? { try? (Data(t.utf8.prefix(200_000)) as NSData).compressed(using: .zlib) as Data }
    /// What it carries out, in one word, for the memory only.
    var runs: String? { package ?? program }
    /// The server it runs on, when that is not this Mac.
    var server: String? { isLocal == true ? nil : host }
    var packageName: String? { package?.components(separatedBy: "\t").last }
}

/// What was different when Pulse looked again.
struct AddOnChange: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case address, program, skill, version, start }
    var kind: Kind, at: Date, from: String?, to: String?
    /// Skill: scripts that are new, or that say something else now.
    var scripts: [String] = [], edited: [String] = []
    var hosts: [String] = []
    /// Skill: new lines for the AI, the line before them, and how many there are in all.
    var lines: [String] = [], before: String?, count = 0
    /// It came from the same project as before.
    var same = true

    /// What "That is fine" is about.
    var key: String { "\(kind.rawValue)|\([to ?? "", scripts.joined(separator: ","), edited.joined(separator: ","), hosts.joined(separator: ",")].joined(separator: "|"))" }
    /// Worth a look. A skill has to do two new things at once: run something, and name an address.
    var isOpen: Bool {
        switch kind { case .address, .program, .start: true; case .skill: !(scripts + edited).isEmpty && !hosts.isEmpty; case .version: false }
    }
}

/// Something read from the files, before it is compared with the memory.
extension AddOn {
    /// The same tool given to two AIs is one line in the list, and one alert.
    var twin: String { kind == .tool ? "tool|\(name)|\(look.host ?? look.runs ?? id)" : kind == .skill ? "skill|\(name)|\((look.scripts ?? [:]).sorted { $0.key < $1.key }.map { $0.key + $0.value }.joined())|\(look.says?.count ?? 0)" : kind == .start ? "start|\(usedBy)|\(look.plugin ?? "")|\(name)|\(look.plugin == nil ? look.mark ?? id : "")" : id }
    /// What one question is about. A plugin can bring many things that run by themselves, and it is one answer for all of them.
    var question: String { kind == .start ? look.plugin.map { "start|\(usedBy)|\($0)" } ?? twin : twin }
}

struct AddOnFound: Equatable, Sendable { var id: String, kind: AddOn.Kind, name: String, usedBy: String, path: String, look: AddOnLook, at: Date }

/// Reads what the AI apps and editors on this Mac were given. It opens their settings, and takes only
/// names, addresses and file names out of them.
struct AddOnReader: Sendable {
    let home: String
    /// Projects can bring AI tools of their own.
    var projects: [String]
    private let shut: ShutFolders
    /// Files that are there, but that make no sense right now.
    let unread = Unread()
    final class Unread: @unchecked Sendable { var files: Set<String> = [] }

    init(home: String = NSHomeDirectory(), projects: [String] = [], closed: (String) -> Bool = { FolderAccess.isClosed($0) }) { self.home = home; self.projects = projects; shut = ShutFolders(home, closed) }

    /// A file with settings, also when it is a link. One that is just being written is read again a moment later.
    private func settings(_ path: String) -> Any? {
        guard let p = shut.open(path) else { return nil }
        func parse() -> Any? { Folder.read(p).flatMap { try? JSONSerialization.jsonObject(with: $0, options: .json5Allowed) } }
        if let j = parse() { return j }
        guard let s = Folder.info(p), s.st_mode & S_IFMT == S_IFREG, s.st_size <= 40_000_000 else { return nil }
        usleep(300_000); if let j = parse() { return j }
        if Folder.info(p)?.st_size ?? 0 > 0 { unread.files.insert(path) }; return nil
    }
    private func json(_ path: String) -> [String: Any]? { settings(path) as? [String: Any] }

    /// `ai`: also what the AI apps were given. Editor extensions are read either way.
    func all(ai: Bool = true) -> [AddOnFound] {
        var seen: Set<String> = []
        return ((ai ? tools() + skills() + starts() : []) + editors()).filter { seen.insert($0.id).inserted }
    }

    // MARK: AI tools

    func tools() -> [AddOnFound] {
        let h = home, support = "\(h)/Library/Application Support"
        var out: [AddOnFound] = []
        func add(_ servers: Any?, _ ai: String, _ file: String, _ project: String? = nil) {
            for (name, v) in servers as? [String: Any] ?? [:] {
                guard let v = v as? [String: Any], v["disabled"] as? Bool != true else { continue }
                out.append(AddOnFound(id: "tool|\(ai)|\(project ?? "")|\(name)", kind: .tool, name: Self.title(name), usedBy: ai, path: file, look: Self.look(v), at: .distantPast))
            }
        }
        if let j = json("\(h)/.claude.json") {
            add(j["mcpServers"], "Claude", "\(h)/.claude.json")
            for (p, v) in j["projects"] as? [String: Any] ?? [:] { add((v as? [String: Any])?["mcpServers"], "Claude", "\(h)/.claude.json", p) }
        }
        for (ai, file) in [("Claude", "\(support)/Claude/claude_desktop_config.json"), ("Cursor", "\(h)/.cursor/mcp.json"), ("Windsurf", "\(h)/.codeium/windsurf/mcp_config.json"), ("Gemini", "\(h)/.gemini/settings.json"), ("Gemini", "\(h)/.gemini/config/mcp_config.json")] { add(json(file)?["mcpServers"], ai, file) }
        let code = "\(support)/Code/User/mcp.json"; add(json(code)?["servers"], "VS Code", code)
        for (ai, file) in [("ChatGPT", "\(h)/.codex/config.toml"), ("Grok", "\(h)/.grok/config.toml")] { add(Self.toml(shut.open(file).flatMap { Folder.read($0, most: 2_000_000) }.map { String(decoding: $0, as: UTF8.self) } ?? ""), ai, file) }
        for p in projects {
            for (ai, f, k) in [("Claude", ".mcp.json", "mcpServers"), ("Cursor", ".cursor/mcp.json", "mcpServers"), ("VS Code", ".vscode/mcp.json", "servers")] where Folder.exists("\(p)/\(f)") { add(json("\(p)/\(f)")?[k], ai, "\(p)/\(f)", p) }
        }
        for p in plugins() { let f = "\(p.path)/.mcp.json"; if let j = json(f) { add(j["mcpServers"] ?? j, "Claude", f, "plugin:\(p.id)") } }
        // Add-ons of the Claude app itself.
        for f in Folder.folders("\(support)/Claude/Claude Extensions") {
            guard let j = json("\(f)/manifest.json"), json("\(support)/Claude/Claude Extensions Settings/\(Folder.name(f)).json")?["isEnabled"] as? Bool != false else { continue }
            let repo = Self.repo((j["repository"] as? [String: Any])?["url"] as? String ?? j["repository"] as? String)
            out.append(AddOnFound(id: "tool|Claude|extension|\(Folder.name(f))", kind: .tool, name: j["display_name"] as? String ?? j["name"] as? String ?? Folder.name(f), usedBy: "Claude", path: f, look: AddOnLook(version: j["version"] as? String, program: (j["server"] as? [String: Any])?["entry_point"] as? String, repo: repo), at: Folder.changed("\(f)/manifest.json") ?? Date()))
        }
        // One tool that a project brings can be in many copies of it.
        var told: Set<String> = []
        return out.sorted { $0.id.count < $1.id.count }.filter { $0.id.split(separator: "|", omittingEmptySubsequences: false)[2].hasPrefix("/") ? told.insert("\($0.usedBy)|\($0.name)|\($0.look.host ?? $0.look.runs ?? "")").inserted : { told.insert($0); return true }("\($0.usedBy)|\($0.name)|\($0.look.host ?? $0.look.runs ?? "")") }
    }

    /// "mail-helper" is "Mail Helper".
    static func title(_ n: String) -> String {
        guard n == n.lowercased(), !n.contains(" "), !n.contains(".") else { return n }
        return n.split { "-_".contains($0) }.map { ["mcp", "ai", "api", "ios", "sql", "aws", "ui"].contains($0) ? ($0 == "ios" ? "iOS" : $0.uppercased()) : $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    private nonisolated(unsafe) static let web = /https?:\/\/(?:[^\/@\s"'`<>()]*@)?([A-Za-z0-9.-]+)/
    static func host(_ s: String) -> String? { s.firstMatch(of: web).map { String($0.1).lowercased().trimmingCharacters(in: ["."]) }.flatMap(\.nonEmpty) }

    /// "http://127.0.0.1:3845/mcp" is a program on this Mac.
    private static func isHere(_ h: String) -> Bool { h == "localhost" || h.hasSuffix(".localhost") || h.hasPrefix("127.") || h == "0.0.0.0" }
    private static func place(_ u: String, _ l: inout AddOnLook) {
        let h = host(u); if let h, !isHere(h) { l.host = h; return }
        guard h != nil || u.contains("://[::1]") else { return }
        l.program = u.firstMatch(of: /https?:\/\/[^\/]*?:(\d{2,5})(?:[\/?#]|$)/).map { "Port \($0.1)" } ?? "This Mac"
    }

    /// Only where it goes and what it starts. The rest of the entry can hold keys, so it is not looked at.
    static func look(_ v: [String: Any]) -> AddOnLook {
        var isStarted = false, l = given(v, &isStarted); if isStarted, l.host != nil { l.isLocal = true }; return l
    }
    private static func given(_ v: [String: Any], _ isStarted: inout Bool) -> AddOnLook {
        var l = AddOnLook()
        if let u = (v["url"] ?? v["serverUrl"] ?? v["httpUrl"]) as? String { place(u, &l) }
        guard let command = v["command"] as? String else { return l }
        let args = (v["args"] as? [Any] ?? []).compactMap { $0 as? String }, base = Folder.name(command)
        // A small program that only passes things on to a website.
        if let i = args.firstIndex(where: { $0.contains("mcp-remote") }), let u = args[(i + 1)...].first(where: { $0.hasPrefix("http://") || $0.hasPrefix("https://") }) { l.program = nil; place(u, &l); return l }
        isStarted = true
        func address() -> String? { args.compactMap(host).first { !isHere($0) } }
        let first = args.first ?? ""
        let shop: PackKind? = switch base {
        case "npx", "bunx", "pnpx": .npm
        case "npm", "pnpm", "yarn", "bun": ["exec", "x", "dlx"].contains(first) ? .npm : nil
        case "uvx": .pypi
        case "uv": first == "tool" || first == "x" ? .pypi : nil
        case "pipx": .pypi
        default: nil
        }
        if let shop {
            // Some words have a value of their own after them. That is never the package.
            let two: Set<String> = shop == .npm ? ["--registry", "--userconfig", "--cache", "--prefix", "-w", "--workspace", "--loglevel"] : ["-p", "--python", "--with", "--with-editable", "--with-requirements", "--index", "--index-url", "-i", "--default-index", "--extra-index-url", "--pip-args", "--env-file", "--directory", "--project"]
            var words: [String] = [], skip = false; for w in args { if skip { skip = false } else if two.contains(w) { skip = true } else if !["exec", "x", "dlx", "tool", "run"].contains(w) { words.append(w) } }
            let package = words.firstIndex { ["-p", "--package", "--from", "--spec"].contains($0) }.flatMap { words.indices.contains($0 + 1) ? words[$0 + 1] : nil } ?? words.first { $0.hasPrefix("--package=") || $0.hasPrefix("--from=") || $0.hasPrefix("--spec=") }.map { String($0.drop { $0 != "=" }.dropFirst()) } ?? words.first { !$0.hasPrefix("-") }
            if let named = package {
                if named.contains("://") || named.hasPrefix("git@") || named.hasPrefix("github:") {
                    // Straight from a project. The address can hold a key, so only the name of the project is kept.
                    l.repo = named.wholeMatch(of: /github:([\w.-]+)\/([\w.-]+)(?:#.*)?/).map { "\($0.1)/\($0.2)" } ?? repo(named); l.program = l.repo ?? host(named) ?? base
                } else {
                    let (n, v) = split(named, shop); if n.wholeMatch(of: /@?[A-Za-z0-9][\w.~-]*(?:\/[\w.~-]+)?/) != nil { l.package = "\(shop.rawValue)\t\(n)"; l.version = v } else { l.program = isFile(named) || !named.contains(" -") && named.wholeMatch(of: /[.~]?\/[\w.@ \/-]+/) != nil ? named : base }
                    l.host = l.host ?? address()
                }
                return l
            }
        }
        if base == "docker" || base == "podman" {
            // The first word that belongs to no option is the image. What comes after it is for the program inside.
            let two: Set<String> = ["-e", "--env", "--env-file", "-v", "--volume", "--mount", "--name", "--network", "--net", "-p", "--publish", "-w", "--workdir", "--entrypoint", "-u", "--user", "-l", "--label", "-h", "--hostname", "--add-host", "--platform", "--pull", "--memory", "-m", "--cpus"]
            var skip = false; let word = args.drop { $0 != "run" }.dropFirst().first { w in if skip { skip = false; return false }; if two.contains(w) { skip = true; return false }; return !w.hasPrefix("-") }
            let image = word.flatMap { $0.wholeMatch(of: /[a-z0-9][a-z0-9._\/-]*\/[a-z0-9._-]+(?::[\w.-]+)?/) == nil ? nil : $0 }
            l.program = image.map { String($0.prefix { $0 != ":" }) } ?? base; return l
        }
        l.host = l.host ?? address(); l.program = program(command, args)
        return l
    }
    private static let carriers: Set<String> = ["node", "bun", "deno", "ruby", "bash", "sh", "zsh", "env", "uv", "npm", "pnpm", "tsx", "ts-node"], shells: Set<String> = ["bash", "sh", "zsh", "dash", "fish"]
    static func isScript(_ s: String) -> Bool { ["sh", "bash", "zsh", "command", "py", "js", "mjs", "cjs", "ts", "rb", "pl", "php", "swift", "scpt", "applescript", "ps1", "go"].contains((s as NSString).pathExtension.lowercased()) }
    /// A script, and surely no more than that: whole commands and addresses can end the same way.
    private static func isFile(_ s: String) -> Bool { isScript(s) && !s.hasPrefix("-") && !s.contains(" -") && !s.contains("=") && !s.contains("://") && Folder.name(s).wholeMatch(of: /[\w.@+-]+/) != nil }

    /// `python server.py` runs server.py.
    private static func program(_ command: String, _ args: [String]) -> String {
        let base = Folder.name(command)
        // All of it in one line, and not only a folder with a space in its name.
        if command.contains(where: \.isWhitespace), !(command.hasPrefix("/") && (Folder.exists(command) || command.contains(".app/") && !base.contains(where: \.isWhitespace) && !command.contains(" -"))) { return script(command) }
        if command.contains("=") || command.contains("://") { return script(command) }
        if shells.contains(base), let i = args.firstIndex(where: isInline), args.indices.contains(i + 1) { return script(args[i + 1]) }
        return carriers.contains(base) || base.hasPrefix("python") ? args.first(where: isFile) ?? command : command
    }
    /// "-c" and "-lc": the next word is a whole command.
    private static func isInline(_ s: String) -> Bool { s.wholeMatch(of: /-[a-z]*c/) != nil }

    /// "@scope/name@1.2.0" and "name==1.2.0".
    static func split(_ s: String, _ shop: PackKind) -> (String, String?) {
        if shop == .pypi { let p = s.components(separatedBy: "=="), n = String(p[0].prefix { $0 != "[" && $0 != "@" }); return (PackReader.plain(n), p.count > 1 ? p[1] : nil) }
        guard let at = s.dropFirst().firstIndex(of: "@") else { return (s, nil) }
        let v = String(s[s.index(after: at)...]); return (String(s[..<at]), v.first?.isNumber == true ? v : nil)
    }
    /// "https://github.com/owner/name.git" is "owner/name".
    static func repo(_ s: String?) -> String? { s?.firstMatch(of: /github\.com[\/:]([\w.-]+)\/([\w.-]+)/).map { "\($0.1)/\($0.2)".replacing(/\.git$/, with: "") } }

    /// The parts of a TOML file that name AI tools: which program, its words, or an address.
    static func toml(_ s: String) -> [String: Any] {
        var out: [String: [String: Any]] = [:], cur: String?, list: (String, String)?
        func strings(_ v: String) -> [String] { v.matches(of: /"((?:[^"\\]|\\.)*)"|'([^']*)'/).map { String($0.1 ?? $0.2 ?? "").replacing("\\\"", with: "\"") } }
        for raw in s.split(separator: "\n") {
            let l = raw.trimmingCharacters(in: .whitespaces)
            if let (k, so) = list { let all = so + " " + l; if l.contains("]") { if let cur { out[cur]?[k] = strings(all) }; list = nil } else { list = (k, all) }; continue }
            if l.hasPrefix("[") {
                let k = l.trimmingCharacters(in: ["[", "]"]).matches(of: /"([^"]*)"|([^.\s"]+)/).map { String($0.1 ?? $0.2 ?? "") }
                cur = k.count == 2 && k[0] == "mcp_servers" ? k[1] : nil; if let cur, out[cur] == nil { out[cur] = [:] }
            } else if let c = cur, let eq = l.firstIndex(of: "=") {
                let k = l[..<eq].trimmingCharacters(in: .whitespaces), v = l[l.index(after: eq)...].trimmingCharacters(in: .whitespaces)
                switch k {
                case "command", "url": out[c]?[k] = strings(v).first
                case "args": if v.contains("]") { out[c]?[k] = strings(v) } else { list = (k, v) }
                case "enabled": if v == "false" { out[c]?["disabled"] = true }
                default: break
                }
            }
        }
        return out
    }

    // MARK: Plugins and skills

    struct Plugin: Equatable, Sendable { var id: String, name: String, path: String, version: String?, repo: String?, at: Date? }
    /// The plugins of Claude Code that are switched on.
    func plugins() -> [Plugin] {
        let root = "\(home)/.claude/plugins", on = json("\(home)/.claude/settings.json")?["enabledPlugins"] as? [String: Any], shops = json("\(root)/known_marketplaces.json") ?? [:], iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return (json("\(root)/installed_plugins.json")?["plugins"] as? [String: Any] ?? [:]).compactMap { id, v in
            guard let one = v as? [String: Any] ?? (v as? [[String: Any]])?.last, let path = one["installPath"] as? String, on?[id] as? Bool != false else { return nil }
            let p = id.split(separator: "@", maxSplits: 1).map(String.init), source = (p.count > 1 ? shops[p[1]] as? [String: Any] : nil)?["source"] as? [String: Any]
            return Plugin(id: id, name: p[0], path: path, version: one["version"] as? String, repo: source?["repo"] as? String ?? Self.repo(source?["url"] as? String), at: (one["lastUpdated"] as? String).flatMap(iso.date))
        }
        .sorted { $0.id < $1.id }
    }

    func skills() -> [AddOnFound] {
        var out: [AddOnFound] = []
        func add(_ folder: String, _ ai: String, _ p: Plugin? = nil) {
            guard let open = shut.open(folder) else { return }
            for f in Folder.list(open) ?? [] where !f.name.hasPrefix(".") && (f.isFolder || f.isLink) {
                // A link into a project of the user is followed: it is theirs. Not into a folder that macOS asks about first.
                let dir = "\(folder)/\(f.name)"; guard let real = shut.open(dir), let file = shut.open("\(real)/SKILL.md") else { continue }
                out.append(Self.skill(dir, real, file, f.name, ai, p))
            }
        }
        add("\(home)/.claude/skills", "Claude"); add("\(home)/.codex/skills", "ChatGPT"); add("\(home)/.gemini/skills", "Gemini"); add("\(home)/.cursor/skills", "Cursor")
        for p in plugins() { add("\(p.path)/skills", "Claude", p) }
        return out
    }

    private static func skill(_ dir: String, _ real: String, _ file: String, _ folder: String, _ ai: String, _ p: Plugin?) -> AddOnFound {
        let text = Folder.read(file, most: 1_000_000).map { String(decoding: $0, as: UTF8.self) } ?? ""
        var scripts: [String: String] = [:], hosts = Set(addresses(text)), newest = Folder.changed(file) ?? Date(), left = 400
        func walk(_ d: String, _ rel: String, _ depth: Int) {
            for e in Folder.list(d) ?? [] where !e.name.hasPrefix(".") && e.name != "node_modules" && left > 0 {
                let p = "\(d)/\(e.name)", r = rel.isEmpty ? e.name : "\(rel)/\(e.name)"
                if e.isFolder { if depth < 5 { walk(p, r, depth + 1) }; continue }
                left -= 1; let mode = Folder.info(p)?.st_mode ?? 0
                guard isScript(e.name) || mode & S_IXUSR != 0, let data = Folder.read(p, most: 2_000_000) else { continue }
                scripts[r] = SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined(); hosts.formUnion(addresses(String(decoding: data, as: UTF8.self), code: !["sh", "bash", "zsh", "command"].contains((e.name as NSString).pathExtension.lowercased())))
                if let c = Folder.changed(p), c > newest { newest = c }
            }
        }
        walk(real, "", 0)
        // The name it gives itself, in the lines at the top.
        let own = text.hasPrefix("---") ? text.split(separator: "\n").dropFirst().prefix { $0 != "---" }.first { $0.hasPrefix("name:") }.map { $0.dropFirst(5).trimmingCharacters(in: CharacterSet(charactersIn: " \"'")) } : nil
        let look = AddOnLook(version: p?.version, repo: p?.repo ?? git(real), plugin: p?.name, scripts: scripts, hosts: hosts.sorted(), says: AddOnLook.pack(text))
        return AddOnFound(id: "skill|\(ai)|\(p?.id ?? "")|\(folder)", kind: .skill, name: title(own?.nonEmpty ?? folder), usedBy: ai, path: dir, look: look, at: newest)
    }
    /// The GitHub project a folder was copied from.
    private static func git(_ dir: String) -> String? {
        var d = dir; for _ in 0..<4 { if let t = Folder.read("\(d)/.git/config", most: 100_000) { return repo(String(decoding: t, as: UTF8.self)) }; d = Folder.parent(d) }
        return nil
    }

    private nonisolated(unsafe) static let names = /(?i)(?:^|[^\w@.\/-])((?:[a-z0-9-]+\.)+(?:com|net|org|io|dev|app|ai|co|xyz|top|site|online|cloud|info|biz|tech|store|live|link|click|example|test|ru|cn|su|cc|tk|me|gg|shop|pro|icu|space|website))(?![\w.-]*[\w])(?!\s*\()/
    /// In code, "self.app" and "logger.info" are no addresses. Only endings that no code uses count there.
    private nonisolated(unsafe) static let sure = /(?i)(?:^|[^\w@.\/-])((?:[a-z0-9-]+\.)+(?:com|xyz|tk|icu|ru|cn|su|example))(?![\w.-]*[\w])(?!\s*\()/
    private static let words: Set<String> = ["self", "this", "console", "logger", "logging", "log", "window", "document", "process", "config", "args", "socket", "main", "app", "module", "exports"]
    /// Web addresses in a text. The ones everybody names, such as GitHub, say nothing.
    static func addresses(_ t: String, code: Bool = false) -> [String] {
        let all = t.matches(of: web).map { String($0.1).lowercased() } + t.matches(of: code ? sure : names).map { String($0.1).lowercased() }.filter { !words.contains(String($0.prefix { $0 != "." })) }
        return Set(all.map { $0.trimmingCharacters(in: ["."]) }).filter { h in h.contains(".") && !isHere(h) && !h.hasPrefix("192.168.") && !h.hasPrefix("10.") && !common.contains { h == $0 || h.hasSuffix("." + $0) } }.sorted()
    }
    private static let common = ["github.com", "githubusercontent.com", "github.io", "npmjs.com", "npmjs.org", "pypi.org", "python.org", "nodejs.org", "mozilla.org", "apple.com", "google.com", "googleapis.com", "microsoft.com", "anthropic.com", "claude.ai", "claude.com", "openai.com", "w3.org", "wikipedia.org", "stackoverflow.com", "schema.org", "schemas.openxmlformats.org", "openxmlformats.org", "cloudflare.com", "jsdelivr.net", "unpkg.com", "brew.sh", "docker.com", "example.com", "example.org", "modelcontextprotocol.io", "json-schema.org", "apache.org", "gnu.org", "opensource.org", "creativecommons.org"]

    // MARK: What runs with an AI

    func starts() -> [AddOnFound] {
        var out: [AddOnFound] = []
        func add(_ hooks: Any?, _ ai: String, _ file: String, _ p: Plugin? = nil) {
            for (event, v) in hooks as? [String: Any] ?? [:] {
                for one in v as? [[String: Any]] ?? [] { for h in one["hooks"] as? [[String: Any]] ?? [one] {
                    guard let c = (h["command"] ?? h["bash"]) as? String, !c.isEmpty else { continue }
                    // The command itself can hold a key, so only a file name is kept, and a mark for the rest.
                    let name = Self.script(c), mark = SHA256.hash(data: Data(c.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
                    out.append(AddOnFound(id: "start|\(ai)|\(p?.id ?? "")|\(event)|\(mark)", kind: .start, name: name, usedBy: ai, path: file, look: AddOnLook(version: p?.version, repo: p?.repo, plugin: p?.name, event: event, mark: mark), at: .distantPast))
                } }
            }
        }
        for f in [".claude/settings.json", ".claude/settings.local.json"] { let j = json("\(home)/\(f)"); add(j?["hooks"], "Claude", "\(home)/\(f)"); if let l = j?["statusLine"] as? [String: Any] { add(["StatusLine": [l]], "Claude", "\(home)/\(f)") } }
        add(json("\(home)/.cursor/hooks.json")?["hooks"], "Cursor", "\(home)/.cursor/hooks.json"); add(json("\(home)/.codex/hooks.json")?["hooks"], "ChatGPT", "\(home)/.codex/hooks.json"); add(json("\(home)/.gemini/settings.json")?["hooks"], "Gemini", "\(home)/.gemini/settings.json")
        for p in plugins() { let f = "\(p.path)/hooks/hooks.json"; add(json(f)?["hooks"], "Claude", f, p) }
        return out
    }
    /// "bash ~/tools/start.sh --now" is "start.sh". Only ever a file or a program: the other words can hold a key.
    static func script(_ c: String, _ depth: Int = 0) -> String {
        var other: String?
        for w in words(c) { guard let r = carriedOut(w, depth) else { continue }; if r.isFile { return String(r.name.prefix(40)) }; other = other ?? r.name }
        return String((other ?? "a command").prefix(40))
    }
    private static let before: Set<String> = ["env", "sudo", "exec", "nohup", "time", "command", "source", ".", "if", "then", "else", "elif", "do", "while", "until", "!", "{"]
    private static func carriedOut(_ all: [String], _ depth: Int) -> (name: String, isFile: Bool)? {
        var w = all[...], isAfter = false
        // KEY=abc in front of a program, and words such as "sudo -n".
        while let f = w.first, f.wholeMatch(of: /[A-Za-z_]\w*\+?=[\s\S]*/) != nil || before.contains(f) || isAfter && f.hasPrefix("-") { isAfter = before.contains(f) || isAfter && f.hasPrefix("-"); w = w.dropFirst() }
        guard let f = w.first else { return nil }
        let base = Folder.name(f), rest = w.dropFirst()
        if ["cd", "export", "set", "unset", "[", "[[", "test", "true", ":", "fi", "done", "}", "echo", "printf"].contains(base) { return nil }
        if isFile(f) { return (base, true) }
        guard base.wholeMatch(of: /[\w.@+-]+/) != nil else { return nil }
        if shells.contains(base), let i = rest.firstIndex(where: isInline), rest.indices.contains(i + 1) { return depth < 3 ? (script(rest[i + 1], depth + 1), false) : (base, false) }
        guard carriers.contains(base) || base.hasPrefix("python") || ["npx", "bunx", "uvx", "perl", "php"].contains(base) else { return (base, false) }
        if let s = rest.first(where: isFile) { return (Folder.name(s), true) }
        // "python3 -m thing" and "npx thing".
        let next = base.hasPrefix("python") ? rest.firstIndex(of: "-m").flatMap { rest.indices.contains($0 + 1) ? rest[$0 + 1] : nil } : rest.first { !["-y", "--yes", "-q", "--quiet", "run", "exec", "x", "dlx"].contains($0) }
        guard let n = next, let m = n.wholeMatch(of: /(@?[a-z0-9][a-z0-9_.-]*(?:\/[a-z0-9_.-]+)?)(?:@[\w.^~-]+)?/), !base.hasSuffix("sh") else { return (base, false) }
        return (Folder.name(String(m.1)), false)
    }
    /// The words of a command, one list for each program in it. What stands in quotes stays together.
    static func words(_ c: String) -> [[String]] {
        var out: [[String]] = [[]], word = "", isOpen = false, quote: Character?, all = c.makeIterator()
        func end() { if isOpen { out[out.count - 1].append(word); word = ""; isOpen = false } }
        while let ch = all.next() {
            if let q = quote { if ch == q { quote = nil } else if ch == "\\", q == "\"" { if let n = all.next() { word.append(n) } } else { word.append(ch) } }
            else if ch == "\"" || ch == "'" { quote = ch; isOpen = true }
            else if ch == "\\" { if let n = all.next(), !n.isNewline { word.append(n); isOpen = true } }
            else if ch.isNewline || ";&|()`".contains(ch) { end(); if !out[out.count - 1].isEmpty { out.append([]) } }
            else if ch.isWhitespace { end() } else { word.append(ch); isOpen = true }
        }
        end(); return out.filter { !$0.isEmpty }
    }

    // MARK: Editors

    func editors() -> [AddOnFound] {
        [("VS Code", ".vscode", "Marketplace"), ("VS Code Insiders", ".vscode-insiders", "Marketplace"), ("Cursor", ".cursor", "Open VSX"), ("Windsurf", ".windsurf", "Open VSX"), ("Antigravity", ".antigravity", "Open VSX"), ("VSCodium", ".vscode-oss", "Open VSX")].flatMap { app, dir, shop -> [AddOnFound] in
            let root = "\(home)/\(dir)/extensions"
            guard let all = settings("\(root)/extensions.json") as? [[String: Any]] else { return [] }
            return all.compactMap { e in
                guard let id = ((e["identifier"] as? [String: Any])?["id"] as? String)?.lowercased(), let version = e["version"] as? String else { return nil }
                let more = e["metadata"] as? [String: Any], folder = (e["relativeLocation"] as? String).map { "\(root)/\($0)" } ?? (e["location"] as? [String: Any])?["path"] as? String ?? root
                // One that was installed from a folder can lie anywhere.
                guard let open = shut.open(folder), Folder.isFolder(open) else { return nil }
                let at = (more?["installedTimestamp"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) } ?? Folder.born(folder) ?? Date()
                return AddOnFound(id: "editor|\(app)|\(id)", kind: .editor, name: Self.display(open) ?? Self.title(id.split(separator: ".").last.map(String.init) ?? id), usedBy: app, path: folder, look: AddOnLook(version: version, program: id, market: more?["source"] as? String == "vsix" ? "A file" : shop), at: at)
            }
        }
    }
    /// The name people see, which can be in a second file with translations.
    private static func display(_ folder: String) -> String? {
        guard let n = Folder.json("\(folder)/package.json", most: 4_000_000)?["displayName"] as? String else { return nil }
        guard n.hasPrefix("%") else { return n.nonEmpty }
        return (Folder.json("\(folder)/package.nls.json", most: 4_000_000)?[n.trimmingCharacters(in: ["%"])]).flatMap { $0 as? String ?? ($0 as? [String: Any])?["message"] as? String }
    }
}
