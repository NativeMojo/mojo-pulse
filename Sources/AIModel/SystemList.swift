import Darwin
import Foundation

/// The connections macOS leaves out of the live feed.
///
/// The feed skips system services and every program that uses Apple's newer
/// networking, which includes Safari, web views and many Mac apps. macOS's own
/// `nettop` may list them, so it runs beside the feed and fills the gap.
final class SystemList: @unchecked Sendable {
    struct Row: Equatable {
        var pid: pid_t, process: String, udp: Bool
        var local: String, localPort: Int, remote: String, remotePort: Int
        var link: String, listening: Bool, rx: UInt64, tx: UInt64, six = false
        /// The same connection has the same name in every list. One open door has a
        /// line for every network it is open on.
        var line: String { remote.isEmpty ? "\(id)\(six ? 6 : 4)\(link)" : id }
        /// What the feed would call it.
        var id: String { SystemList.id(udp: udp, localPort: localPort, remote: remote, remotePort: remotePort, pid: pid) }
    }
    /// One pass. A program's total also has what its closed connections moved.
    struct List: Equatable { var rows: [Row] = [], totals: [pid_t: Bytes] = [:] }

    static func id(udp: Bool, localPort: Int, remote: String, remotePort: Int, pid: pid_t) -> String {
        let r = remote.hasPrefix("::ffff:") ? String(remote.dropFirst(7)) : String(remote.prefix { $0 != "%" })
        // Without a far end, two programs can share a port.
        return "\(udp ? "u" : "t")\(localPort)>\(r):\(remotePort)" + (r.isEmpty ? "/\(pid)" : "")
    }

    private let q: DispatchQueue, found: (List) -> Void
    private var child: pid_t = 0, input: DispatchSourceRead?, text = Data(), waiting: DispatchWorkItem?, every = 0.0, wanted = false, swept = false, startedAt = Date.distantPast
    /// Called on `q` with every complete list.
    init(on q: DispatchQueue, found: @escaping (List) -> Void) { self.q = q; self.found = found }

    /// On `q`. Starts it, or starts it again with another pause between lists.
    func run(every s: Double) { guard s != every || child == 0 else { return }; stop(); every = s; wanted = true; launch() }
    /// On `q`.
    func stop() { wanted = false; end() }

    private func end() {
        waiting?.cancel(); waiting = nil; input?.cancel(); input = nil; text = Data()
        // It keeps nothing that it would have to save.
        if child > 0 { kill(child, SIGKILL) }; child = 0
    }

    /// Into a pipe it writes whole blocks, so a list would come late. In a
    /// terminal every line comes at once, so it gets one of its own. That also
    /// ends it when Pulse quits or crashes: the terminal closes, and macOS ends
    /// the tool. Without its terminal it would keep a processor busy for good,
    /// so nothing may stand between Pulse and the tool: `script` did, and when
    /// Pulse quit just after a start it left the tool running alone.
    private func launch() {
        if !swept { swept = true; Self.sweep() }
        startedAt = Date(); guard let (pid, fd) = Self.spawn(every: max(1, Int(every))) else { return ended() }
        child = pid; _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        let r = DispatchSource.makeReadSource(fileDescriptor: fd, queue: q)
        r.setEventHandler { [weak self] in self?.read(fd) }; r.setCancelHandler { close(fd) }; r.resume(); input = r
        let gone = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: q)
        // It holds on to itself until then, so the tool is always cleared away.
        gone.setEventHandler { [weak self] in var s: Int32 = 0; waitpid(pid, &s, 0); gone.cancel(); if let self, child == pid { child = 0; ended() } }; gone.resume()
    }

    /// The tool with a terminal of its own; `fd` is our side of it. A terminal ends
    /// a program when it closes only if that program opened it as the first of its
    /// session. So a shell does that and then becomes the tool. If Pulse is gone by
    /// then, the terminal does not open or takes no line, and the tool does not start.
    private static func spawn(every s: Int) -> (pid_t, Int32)? {
        let fd = posix_openpt(O_RDWR | O_NOCTTY); guard fd >= 0 else { return nil }
        var name = [CChar](repeating: 0, count: 128), files: posix_spawn_file_actions_t?, how: posix_spawnattr_t?, none = sigset_t(), all = sigset_t(), pid: pid_t = 0
        guard fcntl(fd, F_SETFD, FD_CLOEXEC) == 0, grantpt(fd) == 0, unlockpt(fd) == 0, ptsname_r(fd, &name, name.count) == 0 else { close(fd); return nil }
        posix_spawn_file_actions_init(&files); posix_spawnattr_init(&how); defer { posix_spawn_file_actions_destroy(&files); posix_spawnattr_destroy(&how) }
        for i: Int32 in 0...2 { posix_spawn_file_actions_addopen(&files, i, "/dev/null", O_RDWR, 0) }
        // Our own queues block signals, and a program starts with what its parent blocks.
        sigemptyset(&none); sigfillset(&all); posix_spawnattr_setsigmask(&how, &none); posix_spawnattr_setsigdefault(&how, &all); posix_spawnattr_set_qos_class_np(&how, QOS_CLASS_UTILITY)
        posix_spawnattr_setflags(&how, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_CLOEXEC_DEFAULT))
        var argv: [UnsafeMutablePointer<CChar>?] = (["/bin/sh", "-c", #"exec <>"$0" >&0 && echo && exec "$@""#, String(cString: name)] + arguments(every: s)).map { strdup($0) } + [nil]; defer { argv.forEach { free($0) } }
        guard posix_spawn(&pid, "/bin/sh", &files, &how, &argv, environ) == 0 else { close(fd); return nil }
        return (pid, fd)
    }

    private static let tool = "/usr/bin/nettop"
    static func arguments(every s: Int) -> [String] { [tool, "-n", "-x", "-L", "0", "-s", "\(s)", "-t", "external", "-J", "interface,state,bytes_in,bytes_out"] }

    /// Pulse 1.23 to 2.3 could leave the tool running when it quit. Nobody reads
    /// what that one lists, and it uses more than a whole processor.
    static func sweep() {
        var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 256)
        let n = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        for pid in pids.prefix(max(0, n)) where pid > 1 && ProcessTable.path(pid) == tool {
            guard let p = ProcessTable.read(pid, known: nil), p.uid == getuid(), isLeftover(parent: p.ppid, ProcessTable.arguments(pid)) else { continue }
            kill(pid, SIGKILL)
        }
    }
    /// Started the way Pulse starts it, and whoever started it is gone. The tool
    /// cuts up its last word while reading it, so only the start of that counts.
    static func isLeftover(parent: pid_t, _ words: [String]) -> Bool {
        let ours = arguments(every: 0); guard parent == 1, words.count == ours.count else { return false }
        return zip(words, ours).enumerated().allSatisfy { i, w in i == 6 ? Int(w.0) != nil : i == ours.count - 1 ? w.0.hasPrefix("interface") : w.0 == w.1 }
    }

    /// It stopped by itself. Not more than once a minute if it keeps failing.
    private func ended() {
        end(); guard wanted else { return }
        q.asyncAfter(deadline: .now() + max(1, 60 - Date().timeIntervalSince(startedAt))) { [weak self] in if let self, wanted, child == 0 { launch() } }
    }

    private func read(_ fd: Int32) {
        var b = [UInt8](repeating: 0, count: 65536)
        while true { let n = Darwin.read(fd, &b, b.count); if n == 0 || (n < 0 && errno == EIO) { input?.cancel(); input = nil }; if n <= 0 { break }; text.append(contentsOf: b[..<n]) }
        if text.count > 8_000_000 { text = Data(); return }
        // A list is complete once nothing more follows it.
        waiting?.cancel(); let w = DispatchWorkItem { [weak self] in self?.deliver() }; waiting = w; q.asyncAfter(deadline: .now() + 0.12, execute: w)
    }
    private func deliver() { let t = String(decoding: text, as: UTF8.self); text = Data(); Self.lists(t).forEach(found) }

    static func lists(_ text: String) -> [List] {
        var out: [List] = [], pid: pid_t = 0, name = ""
        for l in text.split(whereSeparator: \.isNewline) {
            // A program's name can have a comma in it, so count from the end.
            var f = l.split(separator: ",", omittingEmptySubsequences: false).map(String.init); if f.last == "" { f.removeLast() }
            guard f.count >= 5 else { continue }
            let n = f.count, first = f[0..<(n - 4)].joined(separator: ",")
            if f[n - 2] == "bytes_in" { out.append(List()); continue }
            guard !out.isEmpty, let rx = UInt64(f[n - 2].isEmpty ? "0" : f[n - 2]), let tx = UInt64(f[n - 1].isEmpty ? "0" : f[n - 1]) else { continue }
            if let (udp, local, remote) = ends(first) {
                guard pid > 0 else { continue }
                out[out.count - 1].rows.append(Row(pid: pid, process: name, udp: udp, local: local.0, localPort: local.1, remote: remote.0, remotePort: remote.1, link: f[n - 4], listening: f[n - 3] == "Listen", rx: rx, tx: tx, six: first.prefix(6).contains("6 ")))
            } else {
                let dot = first.lastIndex(of: "."); pid = dot.flatMap { pid_t(first[first.index(after: $0)...]) } ?? 0; name = dot.map { String(first[..<$0]) } ?? first
                if pid > 0 { out[out.count - 1].totals[pid] = Bytes(rx: rx, tx: tx) }
            }
        }
        return out
    }

    /// "tcp4 192.168.1.20:52000<->1.1.1.1:443" or "udp6 fe80::1%en0.500<->*.*".
    private static func ends(_ s: String) -> (Bool, (String, Int), (String, Int))? {
        guard let space = s.firstIndex(of: " "), let mid = s.range(of: "<->") else { return nil }
        let kind = s[..<space]; guard ["tcp4", "tcp6", "udp4", "udp6", "quic4", "quic6"].contains(String(kind)) else { return nil }
        func end(_ x: Substring) -> (String, Int) {
            guard let i = x.lastIndex(of: kind.hasSuffix("6") ? "." : ":") else { return ("", 0) }
            let a = x[..<i]; return (a == "*" ? "" : String(a.prefix { $0 != "%" }), Int(x[x.index(after: i)...]) ?? 0)
        }
        return (!kind.hasPrefix("tcp"), end(s[s.index(after: space)..<mid.lowerBound]), end(s[mid.upperBound...]))
    }

    /// A VPN carries everyone else's traffic. Counting the carrier too would
    /// count all of it twice.
    static func carriesVPN(_ path: String) -> Bool {
        guard let r = path.range(of: ".systemextension/") ?? path.range(of: ".appex/") else { return false }
        guard let i = NSDictionary(contentsOfFile: path[..<r.upperBound] + "Contents/Info.plist") as? [String: Any] else { return false }
        let one = (i["NSExtension"] as? [String: Any])?["NSExtensionPointIdentifier"] as? String, many = (i["NetworkExtension"] as? [String: Any])?["NEProviderClasses"] as? [String: Any]
        return one == "com.apple.networkextension.packet-tunnel" || many?["com.apple.networkextension.packet-tunnel"] != nil
    }
}
