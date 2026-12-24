import Foundation

public struct Tool: Codable, Sendable { public let name: String, usedBy: String, online: Bool; public let host: String? }
public struct Limit: Codable, Sendable { public let name: String, usedPercent: Double, resets: Date?, asOf: Date
    public init(name: String, usedPercent: Double, resets: Date?, asOf: Date) { self.name = name; self.usedPercent = usedPercent; self.resets = resets; self.asOf = asOf } }
public struct Access: Codable, Sendable {
    public init() {}
    public var tools: [Tool] = []
    /// asks / runsFreely / unknown, with the setting it came from.
    public var approvals: [String: String] = [:]
    public var signIns: [String: String] = [:]
    public var limits: [String: [Limit]] = [:]
    public var plans: [String: String] = [:]
}

/// What each AI is set up to do. Names, hosts and file permissions only: no
/// token, key or header value is ever read into the result.
public enum AccessReader {
    /// The AIs whose plan can be read on this Mac.
    public static let withPlans = ["claude", "chatgpt", "gemini", "grok"]

    public static func read(records: [String: Record], home: String = NSHomeDirectory(), askTools: Bool = true) -> Access {
        var a = Access(); a.tools = tools(home)
        // Newest session decides. "bypass" and "never ask + full access" both mean free rein.
        for (id, r) in records { if let s = r.sessions.first(where: { !$0.approval.isEmpty }) { a.approvals[id] = verdict(s.approval) } }
        a.signIns = signIns(home)
        if let l = claudeLimits(home) { a.limits["claude"] = l }
        // Asking is always current; the record is only as new as the last turn.
        if let (l, p) = (askTools ? codexLive(home) : nil) ?? codexLimits(home) { a.limits["chatgpt"] = l; a.plans["chatgpt"] = p }
        if askTools {
            if let j = ask("\(home)/.local/bin/agy", ["usage", "--output-format", "json"]), let groups = ((j["command"] as? [String: Any])?["data"] as? [String: Any])?["groups"] as? [[String: Any]] {
                a.limits["gemini"] = groups.flatMap { g in (g["buckets"] as? [[String: Any]] ?? []).compactMap { b in
                    (b["remaining_fraction"] as? NSNumber).map { Limit(name: b["window"] as? String ?? "", usedPercent: (1 - $0.doubleValue) * 100, resets: (b["reset_time"] as? String).flatMap(RecordReader.date), asOf: Date()) } } }
            }
            if let j = ask("\(home)/.grok/bin/grok", ["usage", "--json"]), let u = (j["usedPercent"] as? NSNumber)?.doubleValue {
                a.limits["grok"] = [Limit(name: "plan", usedPercent: u, resets: (j["resetsAt"] as? String).flatMap(RecordReader.date), asOf: Date())]
                a.plans["grok"] = j["plan"] as? String
            }
        }
        return a
    }

    public static func verdict(_ approval: String) -> String {
        let s = approval.lowercased()
        if s.contains("bypass") || s.contains("dontask") || (s.contains("never") && s.contains("full-access")) { return "runsFreely" }
        if s == "auto" { return "checksItself" } // runs without asking, but a second check can stop it
        if s.contains("acceptedits") { return "editsFreely" }
        if s.contains("never") { return "runsInFolder" }
        return s.isEmpty || s == "/" ? "unknown" : "asks"
    }

    public static func tools(_ home: String = NSHomeDirectory()) -> [Tool] {
        var out: [Tool] = []
        func add(_ servers: [String: Any]?, _ who: String) { for (n, v) in servers ?? [:] { let u = (v as? [String: Any]).flatMap { ($0["url"] ?? $0["serverUrl"]) as? String }; out.append(Tool(name: n, usedBy: who, online: u != nil, host: u.flatMap { URL(string: $0)?.host })) } }
        if let j = json("\(home)/.claude.json") {
            add(j["mcpServers"] as? [String: Any], "claude")
            for p in (j["projects"] as? [String: Any] ?? [:]).values { add((p as? [String: Any])?["mcpServers"] as? [String: Any], "claude") }
        }
        add(json("\(home)/Library/Application Support/Claude/claude_desktop_config.json")?["mcpServers"] as? [String: Any], "claude")
        add(json("\(home)/.gemini/config/mcp_config.json")?["mcpServers"] as? [String: Any], "gemini")
        out += toml("\(home)/.codex/config.toml", "chatgpt") + toml("\(home)/.grok/config.toml", "grok")
        var seen = Set<String>(); return out.filter { seen.insert($0.usedBy + "/" + $0.name).inserted }.sorted { ($0.usedBy, $0.name) < ($1.usedBy, $1.name) }
    }

    /// Only `[mcp_servers.NAME]` headings and their `url` line.
    static func toml(_ path: String, _ who: String) -> [Tool] {
        guard let s = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        var out: [String: String?] = [:], cur: String?
        for l in s.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if l.hasPrefix("[") {
                let k = l.trimmingCharacters(in: ["[", "]"]).split(separator: ".", maxSplits: 2).map { $0.trimmingCharacters(in: ["\""]) }
                cur = k.count == 2 && k[0] == "mcp_servers" ? k[1] : nil; if let cur, out[cur] == nil { out[cur] = .some(nil) }
            } else if let c = cur, l.hasPrefix("url"), let v = l.split(separator: "\"").dropFirst().first { out[c] = URL(string: String(v))?.host }
        }
        return out.map { Tool(name: $0.key, usedBy: who, online: $0.value != nil, host: $0.value) }
    }

    /// How each sign-in is locked away. The contents are never opened.
    static func signIns(_ home: String) -> [String: String] {
        var o: [String: String] = [:]
        for (id, f) in [("claude", ".claude/.credentials.json"), ("chatgpt", ".codex/auth.json"), ("gemini", ".gemini/oauth_creds.json"), ("grok", ".grok/auth.json")] {
            var st = stat(); if stat("\(home)/\(f)", &st) == 0 { o[id] = st.st_mode & 0o077 == 0 ? "file, only you" : "file, others can read" }
        }
        if o["claude"] == nil, run("/usr/bin/security", ["find-generic-password", "-s", "Claude Code-credentials"]) != nil { o["claude"] = "keychain" }
        return o
    }

    static func claudeLimits(_ home: String) -> [Limit]? {
        guard let s = json("\(home)/Library/Application Support/Claude/plan-usage-history.json")?["samples"] as? [[String: Any]] else { return nil }
        var out: [Limit] = []
        for (k, n) in [("fh", "5 hours"), ("sd", "week")] { if let x = s.last(where: { ($0["u"] as? [String: Any])?[k] != nil }), let v = ((x["u"] as? [String: Any])?[k] as? NSNumber)?.doubleValue { out.append(Limit(name: n, usedPercent: v, resets: nil, asOf: Date(timeIntervalSince1970: ((x["t"] as? NSNumber)?.doubleValue ?? 0) / 1000))) } }
        return out.isEmpty ? nil : out
    }

    /// Codex writes its limits into the session record after every turn.
    static func codexLimits(_ home: String) -> ([Limit], String)? {
        let fs = RecordReader.files(home + "/.codex/sessions", "jsonl", Date().addingTimeInterval(-86400 * 3)).sorted { ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast) > ((try? $1.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast) }
        for f in fs.prefix(5) {
            guard let h = try? FileHandle(forReadingFrom: f), let end = try? h.seekToEnd() else { continue }
            try? h.seek(toOffset: end > 8 << 20 ? end - 8 << 20 : 0); let tail = (try? h.readToEnd()) ?? Data()
            for l in tail.split(separator: 10).reversed() where l.range(of: Data("\"rate_limits\"".utf8)) != nil {
                guard let j = try? JSONSerialization.jsonObject(with: l) as? [String: Any], let r = (j["payload"] as? [String: Any])?["rate_limits"] as? [String: Any] else { continue }
                let at = (j["timestamp"] as? String).flatMap(RecordReader.date) ?? Date()
                let ls = ["primary", "secondary"].compactMap { k -> Limit? in
                    guard let w = r[k] as? [String: Any], let u = (w["used_percent"] as? NSNumber)?.doubleValue else { return nil }
                    return Limit(name: window((w["window_minutes"] as? NSNumber)?.intValue ?? 0), usedPercent: u, resets: (w["resets_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }, asOf: at)
                }
                if !ls.isEmpty { return (ls, r["plan_type"] as? String ?? "") }
            }
        }
        return nil
    }

    /// Asks Codex itself, which takes under a second and uses nothing from the
    /// plan. Codex handles its own sign-in; Pulse never sees it.
    static func codexLive(_ home: String, timeout: Double = 10) -> ([Limit], String)? {
        let places = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "\(home)/bin", "/Applications/Codex.app/Contents/Resources", "/Applications/ChatGPT.app/Contents/Resources"]
        guard let dir = places.first(where: { FileManager.default.isExecutableFile(atPath: $0 + "/codex") }) else { return nil }
        let p = Process(), i = Pipe(), o = Pipe()
        p.executableURL = URL(fileURLWithPath: dir + "/codex"); p.arguments = ["app-server"]; p.standardInput = i; p.standardOutput = o; p.standardError = FileHandle.nullDevice
        var env = ProcessInfo.processInfo.environment; env["PATH"] = "\(dir):/opt/homebrew/bin:/usr/local/bin:" + (env["PATH"] ?? "/usr/bin:/bin"); p.environment = env
        // If Codex has already quit, writing to it must fail, not end Pulse.
        _ = fcntl(i.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        guard (try? p.run()) != nil else { return nil }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { if p.isRunning { p.terminate() } }
        defer { try? i.fileHandleForWriting.close(); if p.isRunning { p.terminate() }; p.waitUntilExit() }
        func say(_ s: String) -> Bool { (try? i.fileHandleForWriting.write(contentsOf: Data((s + "\n").utf8))) != nil }
        guard say(#"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"pulse","title":"Pulse","version":"1"}}}"#) else { return nil }
        var buffer = Data()
        while true {
            let more = o.fileHandleForReading.availableData; if more.isEmpty { return nil }
            buffer += more
            while let end = buffer.firstIndex(of: 10) {
                let line = buffer[buffer.startIndex..<end]; buffer = Data(buffer[buffer.index(after: end)...])
                guard let j = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let id = (j["id"] as? NSNumber)?.intValue, j["method"] == nil else { continue }
                if id == 1 { guard say(#"{"method":"initialized"}"#), say(#"{"id":2,"method":"account/rateLimits/read"}"#) else { return nil } }
                if id == 2 { return codexAnswer(j) }
            }
        }
    }

    static func codexAnswer(_ j: [String: Any], now: Date = Date()) -> ([Limit], String)? {
        guard let r = (j["result"] as? [String: Any])?["rateLimits"] as? [String: Any] else { return nil }
        let ls = ["primary", "secondary"].compactMap { k -> Limit? in
            guard let w = r[k] as? [String: Any], let u = (w["usedPercent"] as? NSNumber)?.doubleValue else { return nil }
            return Limit(name: window((w["windowDurationMins"] as? NSNumber)?.intValue ?? 0), usedPercent: u, resets: (w["resetsAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }, asOf: now)
        }
        return ls.isEmpty ? nil : (ls, r["planType"] as? String ?? "")
    }
    static func window(_ minutes: Int) -> String { minutes == 10080 ? "week" : minutes == 300 ? "5 hours" : "\(minutes) min" }

    static func json(_ p: String) -> [String: Any]? { (try? Data(contentsOf: URL(fileURLWithPath: p))).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } }
    static func ask(_ bin: String, _ args: [String]) -> [String: Any]? { run(bin, args).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } }
    static func run(_ bin: String, _ args: [String], timeout: Double = 15) -> Data? {
        guard FileManager.default.isExecutableFile(atPath: bin) else { return nil }
        let p = Process(), o = Pipe(); p.executableURL = URL(fileURLWithPath: bin); p.arguments = args; p.standardOutput = o; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { if p.isRunning { p.terminate() } }
        let d = o.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit(); return p.terminationStatus == 0 ? d : nil
    }
}
