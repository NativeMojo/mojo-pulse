import Darwin
import Foundation

public struct Proc: Sendable {
    public let pid: pid_t, ppid: pid_t, uid: uid_t
    public let start: UInt64        // microseconds since 1970; with the pid, a stable identity
    public let path: String
    public var name: String { ProcessTable.tidy(path) }
}

/// How a process was tied to an AI. Ordered by how direct the evidence is.
public enum Tie: String, Codable, Sendable { case itself, parent, responsible, remembered }

public struct Owner: Sendable {
    public let engine: String
    public let surface: Engine.Surface
    public let tie: Tie
    /// Names from the AI down to this process: ["claude", "zsh", "python"].
    public let chain: [String]
}

/// Every process, and which AI each one belongs to. A full pass is a few
/// milliseconds, so it can run several times a second and on every new
/// connection, which is what keeps short-lived programs from being missed.
public final class ProcessTable: @unchecked Sendable {
    private struct Key: Hashable { let pid: pid_t, start: UInt64 }
    private struct Stranger: Hashable { let key: Key, ppid: pid_t, path: String }
    public private(set) var procs: [pid_t: Proc] = [:]
    private var owners: [Key: Owner] = [:]
    private var strangers: Set<Stranger> = []
    private let lock = NSLock()
    private var appIDs: [String: AppID] = [:]

    private typealias RespFn = @convention(c) (pid_t) -> pid_t
    private static let responsibleFn: RespFn? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid").map { unsafeBitCast($0, to: RespFn.self) }

    private static let me = getpid()
    /// Tests start programs from inside the test itself.
    nonisolated(unsafe) static var countOwnChildren = false

    public init() {}

    public func refresh() {
        lock.lock(); defer { lock.unlock() }
        var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 256)
        let n = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        var next: [pid_t: Proc] = [:], new: [Proc] = []; next.reserveCapacity(n)
        for pid in pids.prefix(n) where pid > 0 {
            let old = procs[pid]
            guard let p = Self.read(pid, known: old) else { continue }
            next[pid] = p
            if old?.start != p.start || old?.path != p.path { new.append(p) }
        }
        procs = next
        for p in next.values { _ = resolve(p) }
        for p in new { noteInstall(p) }
        if strangers.count > 4 * max(next.count, 500) { strangers.removeAll(keepingCapacity: true) }
        if owners.count > 20_000 { let live = Set(next.values.map { Key(pid: $0.pid, start: $0.start) }); owners = owners.filter { live.contains($0.key) } }
    }

    /// Installs that were seen, oldest first.
    private var installs: [Install] = []
    private func noteInstall(_ p: Proc) {
        guard p.uid == getuid(), let tool = Install.tool(path: p.path, words: { Self.arguments(p.pid) }), let folder = Self.folder(p.pid) else { return }
        let at = Date(timeIntervalSince1970: Double(p.start) / 1e6)
        // One install starts many helpers in the same folder.
        if installs.contains(where: { $0.folder == folder && abs($0.at.timeIntervalSince(at)) < 5 }) { return }
        installs.append(Install(at: at, tool: tool, folder: folder, ai: resolve(p)?.engine, app: starter_(p.pid))); if installs.count > 60 { installs.removeFirst() }
    }
    public func installs(after: Date) -> [Install] { lock.lock(); defer { lock.unlock() }; return installs.filter { $0.at > after } }

    /// The owner of one pid, looking the process up right now if it is new.
    public func owner(of pid: pid_t) -> (Proc, Owner?)? {
        lock.lock(); defer { lock.unlock() }
        guard let p = Self.read(pid, known: procs[pid]) ?? procs[pid] else { return nil }
        procs[pid] = p
        return (p, resolve(p))
    }

    /// The app a program file belongs to.
    public func app(path: String, process: String) -> AppID { lock.lock(); defer { lock.unlock() }; return app_(path, process) }
    private func app_(_ path: String, _ process: String) -> AppID {
        if path.isEmpty { return AppID.of(path: path, process: process) }
        if let a = appIDs[path] { return a }
        if appIDs.count > 5000 { appIDs = [:] }
        let a = AppID.of(path: path, process: process); appIDs[path] = a; return a
    }
    /// The program a macOS helper is working for: Safari, or an app with a web view.
    public func behind(_ pid: pid_t) -> pid_t { let r = Self.responsibleFn?(pid) ?? pid; return r > 1 ? r : pid }
    /// The app whose window or terminal a program was started from.
    public func starter(of pid: pid_t) -> String? { lock.lock(); defer { lock.unlock() }; return starter_(pid) }
    private func starter_(_ pid: pid_t) -> String? {
        var at = procs[pid]?.ppid ?? 0
        for _ in 0..<15 { guard at > 1, let p = procs[at] else { return nil }; if p.path.contains(".app/") { return app_(p.path, p.name).name }; at = p.ppid }
        return nil
    }
    /// Every app with a process running, and its oldest process.
    public func runningApps() -> [String: pid_t] {
        lock.lock(); defer { lock.unlock() }
        var out: [String: (pid_t, UInt64)] = [:]
        for p in procs.values { let k = app_(p.path, p.name).key; if let o = out[k], o.1 <= p.start { continue }; out[k] = (p.pid, p.start) }
        return out.mapValues(\.0)
    }

    public func families() -> [String: [(Proc, Owner)]] {
        lock.lock(); defer { lock.unlock() }
        var out: [String: [(Proc, Owner)]] = [:]
        for p in procs.values { if let o = resolve(p) { out[o.engine, default: []].append((p, o)) } }
        return out
    }

    private func resolve(_ p: Proc) -> Owner? {
        let key = Key(pid: p.pid, start: p.start)
        if let o = owners[key] { return o }
        let me = Stranger(key: key, ppid: p.ppid, path: p.path)
        if strangers.contains(me) { return nil }
        let found = trace(p)
        if let found { owners[key] = found } else { strangers.insert(me) }
        return found
    }

    private func trace(_ p: Proc) -> Owner? {
        // What Pulse starts itself, such as asking an AI for its limits, is not AI activity.
        var a = p, guardSet: Set<pid_t> = []
        while a.ppid > 1, guardSet.insert(a.pid).inserted { if Self.countOwnChildren { break }; if a.pid == Self.me || a.ppid == Self.me { return nil }; guard let up = procs[a.ppid] ?? Self.read(a.ppid, known: nil) else { break }; if up.path.hasSuffix("/MojoPulse") { return nil }; a = up }
        if let (e, s) = Self.identify(p) { return Owner(engine: e.id, surface: s, tie: .itself, chain: [p.name]) }
        // 1. Up the parents. The nearest AI wins.
        var chain = [p.name], cur = p, seen: Set<pid_t> = [p.pid]
        while cur.ppid > 1, !seen.contains(cur.ppid) {
            guard let up = procs[cur.ppid] ?? Self.read(cur.ppid, known: nil) else { break }
            // A parent that started after its child is a reused pid.
            if up.start > cur.start { break }
            seen.insert(up.pid); procs[up.pid] = up; chain.insert(up.name, at: 0)
            if let (e, s) = Self.identify(up) { return Owner(engine: e.id, surface: s, tie: .parent, chain: chain) }
            if let o = owners[Key(pid: up.pid, start: up.start)] { return Owner(engine: o.engine, surface: o.surface, tie: .remembered, chain: o.chain + chain.dropFirst()) }
            cur = up
        }
        // 2. Detached from its parent: macOS still remembers who is responsible.
        if let f = Self.responsibleFn {
            let r = f(p.pid); if r == Self.me, !Self.countOwnChildren { return nil }
            if r > 1, r != p.pid, !seen.contains(r), let q = procs[r] ?? Self.read(r, known: nil), let (e, s) = Self.identify(q) {
                return Owner(engine: e.id, surface: s, tie: .responsible, chain: [q.name] + chain)
            }
        }
        return nil
    }

    private static func identify(_ p: Proc) -> (Engine, Engine.Surface)? {
        if let hit = Engine.identify(path: p.path) { return hit }
        let f = (p.path as NSString).lastPathComponent
        guard f == "node" || f == "bun" || f.hasPrefix("python") else { return nil }
        return Engine.identify(path: p.path, script: arguments(p.pid).dropFirst().first { !$0.hasPrefix("-") })
    }

    static func read(_ pid: pid_t, known: Proc?) -> Proc? {
        var i = proc_bsdinfo()
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &i, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 else { return nil }
        let start = i.pbi_start_tvsec * 1_000_000 + i.pbi_start_tvusec
        // The path can change once after a fork (exec), so only trust it after a moment.
        if let known, known.start == start, known.ppid == pid_t(i.pbi_ppid), UInt64(Date().timeIntervalSince1970 * 1e6) &- start > 3_000_000 { return known }
        var b = [CChar](repeating: 0, count: 4096)
        let path = proc_pidpath(pid, &b, 4096) > 0 ? String(cString: b) : withUnsafePointer(to: &i.pbi_comm) { $0.withMemoryRebound(to: CChar.self, capacity: 16) { String(cString: $0) } }
        return Proc(pid: pid, ppid: pid_t(i.pbi_ppid), uid: i.pbi_uid, start: start, path: path)
    }

    /// The same process is still running, and its number was not given to another.
    public static func isRunning(_ id: ProcID, path: String) -> Bool { read(id.pid, known: nil).map { $0.start == id.start && $0.path == path } ?? false }

    /// The file a running process was started from.
    public static func path(_ pid: pid_t) -> String? { var b = [CChar](repeating: 0, count: 4096); return proc_pidpath(pid, &b, 4096) > 0 ? String(cString: b) : nil }

    /// The folder a process is working in.
    public static func folder(_ pid: pid_t) -> String? {
        var i = proc_vnodepathinfo(); let n = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &i, n) == n else { return nil }
        let p = withUnsafePointer(to: &i.pvi_cdir.vip_path) { $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) } }
        return p.isEmpty ? nil : p
    }

    /// Command-line words of one of the user's own processes.
    public static func arguments(_ pid: pid_t) -> [String] {
        var mib = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0 else { return [] }
        let argc = Int(buf.withUnsafeBytes { $0.load(as: Int32.self) })
        var i = 4
        while i < size, buf[i] != 0 { i += 1 }
        while i < size, buf[i] == 0 { i += 1 }
        var out: [String] = []
        while out.count < argc, i < size {
            let s = i; while i < size, buf[i] != 0 { i += 1 }
            out.append(String(decoding: buf[s..<i], as: UTF8.self)); i += 1
        }
        return out
    }

    /// "python3.12" → "python"; "…/claude/versions/2.1.3" → "claude".
    static func tidy(_ path: String) -> String {
        let f = (path as NSString).lastPathComponent
        if path.contains("/claude/versions/") || path.contains("/claude-code/") { return "claude" }
        if f.lowercased().hasPrefix("python") { return "python" }
        if f == "git" || f.hasPrefix("git-") { return "git" }
        if f.contains("headless") || f.contains("Chrome for Testing") || f.contains("Chromium") { return "Test browser" }
        return f
    }
}
