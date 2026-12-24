import Foundation

public struct Action: Codable, Sendable { public let time: Date, kind: String, detail: String, folder: String
    public init(time: Date, kind: String, detail: String, folder: String) { self.time = time; self.kind = kind; self.detail = detail; self.folder = folder } }
public struct Session: Codable, Sendable { public var folder: String, model: String, approval: String, commands: Int, started: Date, last: Date
    public init(folder: String, model: String, approval: String, commands: Int, started: Date, last: Date) { self.folder = folder; self.model = model; self.approval = approval; self.commands = commands; self.started = started; self.last = last } }

/// What one AI wrote in its own record today.
public struct Record: Codable, Sendable {
    public init() {}
    public var commands = 0, filesRead: Set<String> = [], filesChanged: Set<String> = [], webSearches = 0
    public var toolCalls: [String: Int] = [:]
    public var byFolder: [String: Int] = [:], changedByFolder: [String: Set<String>] = [:]
    public var sessions: [Session] = [], recent: [Action] = []
    /// Five-minute slots of today with activity, 0…287.
    public var slots: Set<Int> = []
    public var readable = "yes"
    public var bytesOnDisk: UInt64 = 0, bytesRead: UInt64 = 0, seconds = 0.0

    mutating func merge(_ o: Record) {
        commands += o.commands; filesRead.formUnion(o.filesRead); filesChanged.formUnion(o.filesChanged); webSearches += o.webSearches
        toolCalls.merge(o.toolCalls, uniquingKeysWith: +); byFolder.merge(o.byFolder, uniquingKeysWith: +)
        changedByFolder.merge(o.changedByFolder) { $0.union($1) }
        sessions += o.sessions; recent += o.recent; slots.formUnion(o.slots); bytesOnDisk += o.bytesOnDisk; bytesRead += o.bytesRead
    }
}

/// Remembers how far each file was read, so the next look only reads what was
/// added. Starts over when the day changes.
public final class RecordMemory: @unchecked Sendable {
    /// One file: what it said so far, and where that ends.
    final class File { var offset = 0, r = Record(), s: Session?, folder = "" }
    private let lock = NSLock(), busy = NSLock()
    private var files: [String: File] = [:], since = Date.distantPast
    private(set) var claudeIDs = RecordReader.Once(), codexIDs = RecordReader.Once()
    public init() {}
    func file(_ u: URL) -> File { lock.withLock { if let f = files[u.path] { return f }; let f = File(); files[u.path] = f; return f } }
    public func readAll(since day: Date = Calendar.current.startOfDay(for: Date()), home: String = NSHomeDirectory()) -> [String: Record] {
        busy.withLock {
            if day != since { since = day; files = [:]; claudeIDs = .init(); codexIDs = .init() }
            return RecordReader.readAll(since: day, home: home, memory: self)
        }
    }
}

/// Reads today's part of each AI's record. Records can be gigabytes, so it
/// finds where today starts by halving, and only parses lines that matter.
public enum RecordReader {
    /// How many of the latest actions are kept.
    static let keptActions = 200
    static func readAll(since: Date, home: String, memory: RecordMemory) -> [String: Record] {
        var out: [String: Record] = [:]; let lock = NSLock()
        let jobs: [(String, () -> Record)] = [("claude", { claude(since, home, memory) }), ("chatgpt", { codex(since, home, memory) }), ("grok", { grok(since, home, memory) }), ("gemini", { gemini(since, home) })]
        DispatchQueue.concurrentPerform(iterations: jobs.count) { i in
            let t = Date(); var r = jobs[i].1(); r.seconds = Date().timeIntervalSince(t)
            r.recent = Array(r.recent.sorted { $0.time > $1.time }.prefix(keptActions)); r.sessions.sort { $0.last > $1.last }
            lock.lock(); out[jobs[i].0] = r; lock.unlock()
        }
        return out
    }

    // MARK: Claude

    static func claude(_ since: Date, _ home: String, _ memory: RecordMemory = RecordMemory()) -> Record {
        // A resumed or forked session copies old lines, so a command counts once by its id.
        let ids = memory.claudeIDs
        return each(files(home + "/.claude/projects", "jsonl", since)) { url in
            let f = memory.file(url); var r = f.r, s = f.s, folder = f.folder
            let size = lines(url, since, from: &f.offset, need: ["\"tool_use\"", "\"permissionMode\""]) { j, t in
                if let c = j["cwd"] as? String { folder = c }
                let m = j["message"] as? [String: Any]
                if s == nil { s = Session(folder: folder, model: "", approval: "", commands: 0, started: t, last: t) }
                s!.last = max(s!.last, t); s!.folder = folder
                if let x = m?["model"] as? String, !x.hasPrefix("<") { s!.model = x }
                if let x = j["permissionMode"] as? String { s!.approval = x }
                for b in m?["content"] as? [[String: Any]] ?? [] where b["type"] as? String == "tool_use" {
                    guard let id = b["id"] as? String, ids.first(id), let n = b["name"] as? String else { continue }
                    let i = b["input"] as? [String: Any] ?? [:]; r.slots.insert(slot(t))
                    switch n {
                    case "Bash": r.commands += 1; s!.commands += 1; r.byFolder[folder, default: 0] += 1; r.recent.append(Action(time: t, kind: "command", detail: i["command"] as? String ?? "", folder: folder))
                    case "Read": if let p = i["file_path"] as? String { r.filesRead.insert(p); r.recent.append(Action(time: t, kind: "read", detail: p, folder: folder)) }
                    case "Edit", "Write", "MultiEdit", "NotebookEdit": if let p = (i["file_path"] ?? i["notebook_path"]) as? String { r.filesChanged.insert(p); r.changedByFolder[folder, default: []].insert(p); r.recent.append(Action(time: t, kind: "change", detail: p, folder: folder)) }
                    case "WebSearch", "WebFetch": r.webSearches += 1; r.recent.append(Action(time: t, kind: "web", detail: "", folder: folder))
                    default: if n.hasPrefix("mcp__") { r.toolCalls[n.components(separatedBy: "__")[1], default: 0] += 1 }
                    }
                }
            }
            (r.bytesOnDisk, r.bytesRead) = size
            // Helpers a session starts keep their own files. Only list the sessions themselves.
            if let s, !url.path.contains("/subagents/") { r.sessions = [s] }
            r.recent = Array(r.recent.suffix(keptActions)); f.r = r; f.s = s; f.folder = folder
            return r
        }
    }

    // MARK: Codex

    static func codex(_ since: Date, _ home: String, _ memory: RecordMemory = RecordMemory()) -> Record {
        let ids = memory.codexIDs
        return each(files(home + "/.codex/sessions", "jsonl", since)) { url in
            let f = memory.file(url); var r = f.r, s = f.s ?? Session(folder: "", model: "", approval: "", commands: 0, started: .distantFuture, last: .distantPast)
            let size = lines(url, since, from: &f.offset, need: ["\"CommandExecution\"", "\"FileChange\"", "\"McpToolCall\"", "\"turn_context\"", "\"web_search\""]) { j, t in
                guard let p = j["payload"] as? [String: Any] else { return }
                s.started = min(s.started, t); s.last = max(s.last, t)
                if j["type"] as? String == "turn_context" {
                    s.folder = plain(p["cwd"] as? String ?? s.folder); s.model = p["model"] as? String ?? s.model
                    let box = (p["sandbox_policy"] as? [String: Any])?["type"] as? String ?? p["sandbox_policy"] as? String ?? ""
                    s.approval = "\(p["approval_policy"] as? String ?? "")/\(box)"; return
                }
                guard p["type"] as? String == "item_completed", let it = p["item"] as? [String: Any], let id = it["id"] as? String, ids.first(id) else { return }
                r.slots.insert(slot(t)); let dir = plain(it["cwd"] as? String ?? s.folder)
                switch it["type"] as? String {
                case "CommandExecution":
                    r.commands += 1; s.commands += 1; r.byFolder[dir, default: 0] += 1
                    let c = (it["command"] as? [String])?.last ?? it["command"] as? String ?? ""
                    r.recent.append(Action(time: t, kind: "command", detail: c, folder: dir))
                    for x in it["parsed_cmd"] as? [[String: Any]] ?? [] where x["type"] as? String == "read" { if let f = (x["path"] ?? x["name"]) as? String { r.filesRead.insert(f.hasPrefix("/") ? f : dir + "/" + f) } }
                case "FileChange":
                    let fs = (it["changes"] as? [String: Any]).map { Array($0.keys) } ?? (it["changes"] as? [[String: Any]] ?? []).compactMap { $0["path"] as? String }
                    for f in fs { r.filesChanged.insert(f); r.changedByFolder[s.folder, default: []].insert(f); r.recent.append(Action(time: t, kind: "change", detail: f, folder: s.folder)) }
                case "McpToolCall": r.toolCalls[it["server"] as? String ?? "?", default: 0] += 1
                default: break
                }
            }
            (r.bytesOnDisk, r.bytesRead) = size
            if s.last > .distantPast { r.sessions = [s] }
            r.recent = Array(r.recent.suffix(keptActions)); f.r = r; f.s = s
            return r
        }
    }

    // MARK: Grok and Gemini

    static func grok(_ since: Date, _ home: String, _ memory: RecordMemory = RecordMemory()) -> Record {
        each(files(home + "/.grok/sessions", "jsonl", since).filter { $0.lastPathComponent == "events.jsonl" }) { url in
            let f = memory.file(url); var r = f.r
            let size = lines(url, since, from: &f.offset, need: ["\"tool_started\""]) { j, t in
                let n = "\(j["tool_name"] ?? j["tool"] ?? j["name"] ?? "")"; r.slots.insert(slot(t))
                if n.contains("bash") || n.contains("command") || n.contains("terminal") { r.commands += 1 }
            }
            (r.bytesOnDisk, r.bytesRead) = size; f.r = r
            return r
        }
    }

    /// Gemini keeps its record in a private binary form. Commands can be
    /// counted from it, but reading them out would need Google's format.
    static func gemini(_ since: Date, _ home: String) -> Record {
        var r = each(files(home + "/.gemini/antigravity-cli/conversations", "db", since)) { url in
            var r = Record(); guard let d = try? Data(contentsOf: url, options: .mappedIfSafe) else { return r }
            r.bytesOnDisk = UInt64(d.count); r.bytesRead = r.bytesOnDisk; r.commands = count("run_command", in: d)
            return r
        }
        r.readable = "counts only"; return r
    }

    // MARK: Plumbing

    /// Codex writes some folders as `file://` addresses.
    static func plain(_ p: String) -> String { p.hasPrefix("file://") ? (URL(string: p)?.path ?? String(p.dropFirst(7))) : p }

    static func slot(_ d: Date) -> Int { let c = Calendar.current.dateComponents([.hour, .minute], from: d); return (c.hour! * 60 + c.minute!) / 5 }

    final class Once { private var s = Set<String>(); private let l = NSLock(); func first(_ x: String) -> Bool { l.lock(); defer { l.unlock() }; return s.insert(x).inserted } }

    static func files(_ root: String, _ ext: String, _ since: Date) -> [URL] {
        let e = FileManager.default.enumerator(at: URL(fileURLWithPath: root), includingPropertiesForKeys: [.contentModificationDateKey])
        return (e?.compactMap { $0 as? URL } ?? []).filter { $0.pathExtension == ext && ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast) >= since }
    }

    static func each(_ urls: [URL], _ f: @escaping (URL) -> Record) -> Record {
        var out = Record(); let l = NSLock(), gate = DispatchSemaphore(value: 4), g = DispatchGroup()
        for u in urls { gate.wait(); DispatchQueue.global(qos: .utility).async(group: g) { let r = autoreleasepool { f(u) }; l.lock(); out.merge(r); l.unlock(); gate.signal() } }
        g.wait(); return out
    }

    static func count(_ s: String, in d: Data) -> Int {
        let k = Data(s.utf8); var n = 0, from = d.startIndex
        while let r = d.range(of: k, in: from..<d.endIndex) { n += 1; from = r.upperBound }
        return n
    }

    static func date(_ s: String) -> Date? {
        // 2026-12-23T22:39:11.123Z. By hand, because this runs for every line.
        let u = Array(s.utf8.prefix(23)); guard u.count >= 19 else { return nil }
        func n(_ a: Int, _ b: Int) -> Int32 { var v: Int32 = 0; for i in a..<b { v = v * 10 + Int32(u[i]) - 48 }; return v }
        var t = tm(); t.tm_year = n(0, 4) - 1900; t.tm_mon = n(5, 7) - 1; t.tm_mday = n(8, 10); t.tm_hour = n(11, 13); t.tm_min = n(14, 16); t.tm_sec = n(17, 19)
        return Date(timeIntervalSince1970: Double(timegm(&t)))
    }

    /// Calls `body` for each new line dated after `since` that holds one of
    /// `need`. `offset` is where to go on from, and is moved to the end.
    static func lines(_ url: URL, _ since: Date, from offset: inout Int, need: [String], _ body: ([String: Any], Date) -> Void) -> (disk: UInt64, read: UInt64) {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped), !data.isEmpty else { return (0, 0) }
        if data.count == offset { return (UInt64(data.count), 0) }
        var read: UInt64 = 0, done = data.count < offset ? 0 : offset
        let needles = need.map { Array($0.utf8) }, mark = Array("\"timestamp\":\"".utf8), alt = Array("\"ts\":\"".utf8)
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let base = raw.baseAddress!, n = raw.count
            func nextLine(_ i: Int) -> Int { i >= n ? n : (memchr(base + i, 10, n - i).map { base.distance(to: UnsafeRawPointer($0)) + 1 } ?? n) }
            func when(_ i: Int, _ e: Int) -> Date? {
                for m in [mark, alt] { if let p = memmem(base + i, e - i, m, m.count) { let o = base.distance(to: UnsafeRawPointer(p)) + m.count; if o + 24 <= e { return date(String(decoding: UnsafeRawBufferPointer(start: base + o, count: 24), as: UTF8.self)) } } }
                return nil
            }
            // Halve the file until the first line of today is found.
            var lo = done, hi = done > 0 ? done : n
            while hi - lo > 1 << 20 {
                let mid = (lo + hi) / 2; var i = nextLine(mid), t: Date?, tries = 0
                while i < hi, t == nil, tries < 40 { let e = nextLine(i); t = when(i, e); if t == nil { i = e }; tries += 1 }
                if let t, t < since { lo = i } else { hi = mid }
            }
            var i = lo; read = UInt64(n - i); done = i
            while i < n {
                let e = nextLine(i); defer { i = e }
                // The last line may still be being written. Leave it for next time.
                guard raw[e - 1] == 10 else { break }
                done = e
                guard needles.contains(where: { memmem(base + i, e - i, $0, $0.count) != nil }), let t = when(i, e), t >= since else { continue }
                autoreleasepool { if let j = try? JSONSerialization.jsonObject(with: Data(bytes: base + i, count: e - i)) as? [String: Any] { body(j, t) } }
            }
        }
        offset = done
        return (UInt64(data.count), read)
    }
}
