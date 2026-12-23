import Foundation

/// Stable names for tools and projects whose paths and command lines change on
/// every run: a build lands in a new worktree, a test server starts from a fresh
/// temp folder, a version number moves. Grouping and "Always ignore" key on
/// these, so the user's answer about a tool still applies the next time it runs.
///
/// Pure string work apart from the `projectRoot` lookup callers pass in.
enum ToolIdentity {

    // MARK: Interpreters

    /// Runtimes whose own name says nothing — the script is the story. Compared
    /// by stem, so "python3.12" matches "python".
    static func isInterpreter(_ name: String) -> Bool {
        let stem = name.lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "0123456789."))
        return ["node", "bun", "deno", "python", "ruby", "perl", "php",
                "java", "rscript", "uv", "electron"].contains(stem)
    }

    // MARK: Keys

    /// What an ignore on a suspect process covers: the app, the project that
    /// built it or owns its script, or the tool itself.
    static func suspectKey(
        name: String, path: String, command: String?, scriptPath: String?, bundleID: String?,
        projectRoot: (String) -> String?
    ) -> String {
        if let bundleID, !bundleID.isEmpty { return "app:\(bundleID)" }
        if isInterpreter(name) {
            let tool = normalizedPath(path)
            if let scriptPath {
                return "script:\(tool)|\(normalizedPath(projectRoot(scriptPath) ?? scriptPath))"
            }
            if let module = module(in: command) { return "module:\(tool)|\(module)" }
            // Inline code (`python -c …`) never widens past its own text.
            if let command { return "inline:\(tool)|\(normalizedText(command))" }
        }
        if let workspace = tempWorkspace(path) { return "workspace:\(workspace)" }
        if let root = ProcessPosture.buildOutputRoot(path) { return "project:\(normalizedPath(root))" }
        return "tool:\(normalizedPath(path))"
    }

    /// What one listener card covers: an app, one script, or one binary. Narrower
    /// than `suspectKey` — two servers in one project stay separate cards.
    static func listenerKey(process: String, path: String?, command: String?, scriptPath: String?) -> String {
        if isInterpreter(process) {
            let tool = process.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "0123456789."))
            if let scriptPath { return "script:\(tool)|\(normalizedPath(scriptPath))" }
            if let module = module(in: command) { return "module:\(tool)|\(module)" }
            if let command { return "inline:\(tool)|\(normalizedText(command))" }
        }
        guard let path, !path.isEmpty else { return "name:\(process)" }
        if let app = outermostApp(path) { return "app:\(normalizedPath(app))" }
        return "tool:\(normalizedPath(path))"
    }

    /// What a startup item runs, stable across app updates.
    static func launchFingerprint(program: String?, arguments: [String]) -> String {
        ([program ?? ""] + arguments)
            .map { $0.hasPrefix("/") ? normalizedPath($0) : normalizedText($0) }
            .joined(separator: "|")
    }

    // MARK: Normalising

    /// `path` with the parts that change between runs taken out: checkout names
    /// under worktree folders, temp-folder prefixes and suffixes, build hashes,
    /// UUIDs and version numbers.
    static func normalizedPath(_ path: String) -> String {
        var rest = path.split(separator: "/").map(String.init)[...]
        var out: [String] = []
        var inTemp = false

        if let n = tempPrefixLength(Array(rest)) {
            rest = rest.dropFirst(n)
            out.append("<tmp>")
            inTemp = true
        }
        while let c = rest.popFirst() {
            // <repo>/.worktrees/<x>/… and <repo>/.claude/worktrees/<x>/… are the
            // same project as <repo>; ~/.codex/worktrees/<x>/… has no parent repo.
            if c == ".worktrees", !rest.isEmpty {
                rest = rest.dropFirst()
                continue
            }
            if c == "worktrees", !rest.isEmpty, let last = out.last, last == ".claude" || last == ".codex" {
                rest = rest.dropFirst()
                if last == ".claude" { out.removeLast() } else { out += ["worktrees", "*"] }
                continue
            }
            out.append(normalizedComponent(c, inTemp: inTemp))
        }
        return (inTemp ? "" : "/") + out.joined(separator: "/")
    }

    /// The named `mktemp` folder a binary lives in ("/tmp/verify.Ab3dE6gH/…" →
    /// "<tmp>/verify"): one run of one tool, whatever it unpacks there. nil for
    /// mktemp's own default name, which says nothing about who made it.
    static func tempWorkspace(_ path: String) -> String? {
        let comps = path.split(separator: "/").map(String.init)
        guard let n = tempPrefixLength(comps), n + 1 < comps.count else { return nil }
        let folder = comps[n], name = normalizedComponent(folder, inTemp: true)
        guard name != normalizedText(folder), !["tmp", "temp", ""].contains(name.lowercased()) else { return nil }
        return "<tmp>/\(name)"
    }

    /// The same for free text such as a command line.
    static func normalizedText(_ s: String) -> String {
        var t = s
        t = replace(#"\b[0-9a-fA-F]{8,}(-[0-9a-fA-F]{4,})*\b"#, in: t, with: "#")
        t = replace(#"\d+"#, in: t, with: "#")
        return t
    }

    private static func normalizedComponent(_ c: String, inTemp: Bool) -> String {
        var t = c
        // mktemp-style tail ("probe.NdNGoHNz"), only under a temp folder —
        // elsewhere the same shape is a real name ("com.apple.WebKit").
        if inTemp, let r = t.range(of: #"[.\-_][A-Za-z0-9]{6,12}$"#, options: .regularExpression),
           looksRandom(t[t.index(after: r.lowerBound)...]) {
            t = String(t[..<r.lowerBound])
        }
        t = replace(#"-[0-9a-f]{16}$"#, in: t, with: "")   // cargo's metadata hash
        t = replace(#"-[a-z]{28}$"#, in: t, with: "")       // Xcode DerivedData
        return normalizedText(t)
    }

    /// Mixed digits and letters, or capitals away from the front: a generated
    /// suffix rather than a word.
    private static func looksRandom(_ s: Substring) -> Bool {
        let hasDigit = s.contains(where: \.isNumber), hasLetter = s.contains(where: \.isLetter)
        if hasDigit && hasLetter { return true }
        return s.contains(where: \.isLowercase) && s.dropFirst().contains(where: \.isUppercase)
    }

    /// How many leading components are a temp folder, nil when it isn't one.
    private static func tempPrefixLength(_ comps: [String]) -> Int? {
        let c = comps.first == "private" ? Array(comps.dropFirst()) : comps
        let lead = comps.count - c.count
        if c.first == "tmp" { return lead + 1 }
        // /var/folders/xx/yyyy/T
        if c.count >= 5, c[0] == "var", c[1] == "folders", c[4] == "T" { return lead + 5 }
        return nil
    }

    private static func replace(_ pattern: String, in s: String, with r: String) -> String {
        s.replacingOccurrences(of: pattern, with: r, options: .regularExpression)
    }

    /// The module of a `python -m http.server` style command.
    private static func module(in command: String?) -> String? {
        guard let tokens = command?.split(separator: " "), let i = tokens.firstIndex(of: "-m"),
              i + 1 < tokens.count, tokens[1..<i].allSatisfy({ $0.hasPrefix("-") }) else { return nil }
        return String(tokens[i + 1])
    }

    private static func outermostApp(_ path: String) -> String? {
        let comps = path.split(separator: "/")
        guard let i = comps.firstIndex(where: { $0.hasSuffix(".app") }) else { return nil }
        return "/" + comps[...i].joined(separator: "/")
    }

    /// Nearest ancestor of `path` holding a `.git`, never the home folder itself
    /// or anything outside it.
    static func gitProjectRoot(of path: String) -> String? {
        let home = NSHomeDirectory()
        var cur = (path as NSString).deletingLastPathComponent
        while cur.hasPrefix(home + "/") {
            if FileManager.default.fileExists(atPath: cur + "/.git") { return cur }
            cur = (cur as NSString).deletingLastPathComponent
        }
        return nil
    }
}

/// Small deterministic string hash so a signature stays short and stable across
/// runs. (Swift's `Hashable` is per-process randomized, which would break
/// signature continuity — hence rolling our own.)
func djb2(_ s: String) -> String {
    var hash: UInt64 = 5381
    for byte in s.utf8 {
        hash = (hash &* 33) &+ UInt64(byte)
    }
    return String(hash, radix: 36)
}
