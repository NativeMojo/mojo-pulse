import Foundation

/// One AI product: how to recognise its processes and who it talks to.
/// One table, in the spirit of My Maestro's `engines.rs`: adding an AI is a row.
public struct Engine: Sendable {
    public let id: String
    public let name: String
    /// Any process whose path contains one of these belongs to the app.
    let appMarks: [String]
    /// Executable names that are the command line.
    let binaries: Set<String>
    /// Path pieces for binaries whose file name says nothing (`versions/2.1.3`).
    let pathMarks: [String]
    /// Starts other AIs. Something it starts belongs to the nearest AI, not to it.
    public let runsOthers: Bool
    public let localModels: Bool

    init(_ id: String, _ name: String, app: [String] = [], bin: Set<String> = [], path: [String] = [], runsOthers: Bool = false, local: Bool = false) {
        self.id = id; self.name = name; appMarks = app; binaries = bin; pathMarks = path
        self.runsOthers = runsOthers; localModels = local
    }

    public static let all: [Engine] = [
        Engine("claude", "Claude", app: ["/Claude.app/"], bin: ["claude"], path: ["/.local/share/claude/versions/", "/Claude/claude-code/"]),
        Engine("chatgpt", "ChatGPT", app: ["/ChatGPT.app/", "/ChatGPT Classic.app/", "/Codex.app/"], bin: ["codex", "codex-code-mode-host"]),
        Engine("gemini", "Gemini", app: ["/Antigravity.app/", "/Gemini.app/"], bin: ["agy", "gemini"]),
        Engine("grok", "Grok", app: ["/Grok Build.app/", "/Grok.app/"], bin: ["grok"], path: ["/.grok/bin/", "/.grok/downloads/"]),
        Engine("ollama", "Ollama", app: ["/Ollama.app/"], bin: ["ollama"], local: true),
        Engine("lmstudio", "LM Studio", app: ["/LM Studio.app/"], bin: ["lms"], local: true),
        Engine("cursor", "Cursor", app: ["/Cursor.app/"], bin: ["cursor-agent"]),
        Engine("windsurf", "Windsurf", app: ["/Windsurf.app/"]),
        Engine("copilot", "Copilot", app: ["/Copilot.app/", "/GitHub Copilot"], bin: ["copilot"]),
        Engine("opencode", "OpenCode", bin: ["opencode"]),
        Engine("perplexity", "Perplexity", app: ["/Perplexity.app/", "/Comet.app/"]),
        Engine("maestro", "My Maestro", app: ["/My Maestro.app/"], bin: ["my-maestro"], runsOthers: true),
    ]
    public static func named(_ id: String) -> Engine? { all.first { $0.id == id } }

    public enum Surface: String, Codable, Sendable { case app, commandLine }

    /// Which AI a process IS, from its path (and its script, for `node …/gemini`).
    public static func identify(path: String, script: String? = nil) -> (Engine, Surface)? {
        let file = (path as NSString).lastPathComponent
        for e in all {
            // The command line can ship inside the app, so test it first.
            if e.binaries.contains(file) || e.pathMarks.contains(where: path.contains) { return (e, .commandLine) }
            if e.appMarks.contains(where: path.contains) { return (e, .app) }
        }
        if let script {
            let s = (script as NSString).lastPathComponent
            if let e = all.first(where: { $0.binaries.contains(s) }) { return (e, .commandLine) }
        }
        return nil
    }

    /// The installed app, when there is one.
    public func appPath(home: String = NSHomeDirectory()) -> String? {
        appMarks.lazy.map { $0.trimmingCharacters(in: ["/"]) }.filter { $0.hasSuffix(".app") }.flatMap { ["/Applications/\($0)", "\(home)/Applications/\($0)"] }.first { FileManager.default.fileExists(atPath: $0) }
    }

    /// What is installed, running or not.
    public static func installed(home: String = NSHomeDirectory()) -> [(engine: Engine, app: Bool, commandLine: Bool)] {
        let fm = FileManager.default
        let dirs = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.grok/bin", "\(home)/bin"]
        return all.compactMap { e in
            let app = e.appMarks.contains { m in
                let n = m.trimmingCharacters(in: ["/"])
                return n.hasSuffix(".app") && (fm.fileExists(atPath: "/Applications/\(n)") || fm.fileExists(atPath: "\(home)/Applications/\(n)"))
            }
            let cli = e.binaries.contains { b in dirs.contains { fm.isExecutableFile(atPath: "\($0)/\(b)") } }
            return app || cli ? (e, app, cli) : nil
        }
    }
}
