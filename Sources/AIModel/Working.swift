import Darwin
import Foundation

/// A program of the user, and what it was started from, the nearest first.
public struct Started: Sendable {
    public let proc: Proc, from: [Proc]
    public init(_ proc: Proc, from: [Proc]) { self.proc = proc; self.from = from }
}

extension ProcessTable {
    /// The user's own programs that pass a test. Pulse, and what Pulse started, are never among them.
    public static func mine(_ fits: (Proc) -> Bool) -> [Started] {
        var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 256)
        let n = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))), me = getuid(), pulse = getpid()
        var known: [pid_t: Proc] = [:]; for pid in pids.prefix(max(0, n)) where pid > 1 { if let p = read(pid, known: nil) { known[pid] = p } }
        return known.values.filter { $0.uid == me && $0.pid != pulse && fits($0) }.compactMap { p in
            var up: [Proc] = [], at = p
            while at.ppid > 1, up.count < 24, let q = known[at.ppid], q.start <= at.start { if q.pid == pulse { return nil }; up.append(q); at = q }
            return Started(p, from: up)
        }
        .sorted { ($0.proc.start, $0.proc.pid) < ($1.proc.start, $1.proc.pid) }
    }

    /// Those that work in one of these folders, or were started with a file in one of them. `but`: folders inside them that are something else.
    public static func working(in folders: [String], but: [String] = []) -> [Started] {
        let tops = Set(folders.flatMap { [$0, real($0)] }).filter { $0.count > 1 }, others = Set(but.flatMap { [$0, real($0)] }); guard !tops.isEmpty else { return [] }
        func inside(_ s: String) -> Bool { isInside(s, tops, but: others) }
        // The words of a command are only compared. They can hold keys, so nothing of them is kept.
        return mine { p in
            if inside(p.path) || folder(p.pid).map(inside) ?? false { return true }
            // "/opt/homebrew/bin/tool" is a link to where the tool really is.
            let words = arguments(p.pid).dropFirst(); return words.contains(where: inside) || words.first { !$0.hasPrefix("-") }.map { $0.hasPrefix("/") && inside(real($0)) } ?? false
        }
    }
    /// The nearest folder of both lists decides.
    static func isInside(_ s: String, _ tops: Set<String>, but: Set<String>) -> Bool {
        func depth(_ all: Set<String>) -> Int { all.reduce(0) { s == $1 || s.hasPrefix($1 + "/") ? max($0, $1.count) : $0 } }
        return depth(tops) > depth(but)
    }
    private static func real(_ path: String) -> String { guard let r = realpath(path, nil) else { return path }; defer { free(r) }; return String(cString: r) }

    /// Which AI a program is, also when it runs inside Node or Python.
    public static func engine(_ p: Proc) -> Engine? {
        if let (e, _) = Engine.identify(path: p.path) { return e }
        guard ["node", "bun", "python"].contains(p.name) else { return nil }
        return Engine.identify(path: p.path, script: arguments(p.pid).dropFirst().first { !$0.hasPrefix("-") })?.0
    }
}
