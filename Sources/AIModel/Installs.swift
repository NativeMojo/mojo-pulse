import Foundation

/// Somebody is installing packages: what with, in which folder, and who started it.
public struct Install: Sendable, Equatable {
    public let at: Date, tool: String, folder: String
    /// The AI behind it, or the app it was started from.
    public let ai: String?, app: String?
    public init(at: Date, tool: String, folder: String, ai: String?, app: String?) { self.at = at; self.tool = tool; self.folder = folder; self.ai = ai; self.app = app }

    static let tools: Set<String> = ["npm", "npx", "pnpm", "pnpx", "yarn", "bun", "bunx", "pip", "pip3", "pipx", "uv", "uvx", "poetry", "gem", "bundle", "cargo", "go", "code", "cursor"]
    /// Programs that carry another one out, such as `node …/npm install`.
    static let carriers: Set<String> = ["node", "bun", "ruby", "sh", "bash", "zsh", "env"]
    private static let verbs: Set<String> = ["install", "i", "ci", "add", "update", "up", "upgrade", "sync", "dlx", "exec", "x", "create", "init", "get", "run", "--install-extension"]

    /// The tool behind these words of a command line, when they install something.
    /// Only the names of programs are looked at; nothing of the rest is kept.
    static func tool(path: String, words: () -> [String]) -> String? {
        let name = { (p: String) in let f = (p as NSString).lastPathComponent; return f.hasSuffix(".js") || f.hasSuffix(".cjs") || f.hasSuffix(".mjs") ? String(f.prefix { $0 != "." && $0 != "-" }) : f }
        let base = name(path), carried = carriers.contains(base) || base.lowercased().hasPrefix("python")
        guard tools.contains(base) || carried else { return nil }
        // npm renames its own process: "npm install left-pad" is then one single word.
        let w = words().flatMap { $0.split(separator: " ").map(String.init) }; guard !w.isEmpty else { return nil }
        var at = w.firstIndex { tools.contains(name($0)) }
        if at == nil, tools.contains(base) { at = 0 }
        guard let at, at < 4 else { return nil }
        let t = w.indices.contains(at) && tools.contains(name(w[at])) ? name(w[at]) : base
        if ["npx", "pnpx", "bunx", "uvx"].contains(t) { return t }
        let rest = w.dropFirst(at + 1), verb = rest.first { !$0.hasPrefix("-") || $0 == "--install-extension" }
        // `yarn` alone installs, and "npm run build" does not.
        if t == "yarn", rest.isEmpty { return t }
        guard let verb, verbs.contains(verb) else { return nil }
        if verb == "run" { return t == "pipx" ? t : nil }
        if verb == "init" || verb == "create" { return ["npm", "pnpm", "yarn", "bun"].contains(t) ? t : nil }
        return t
    }
}
