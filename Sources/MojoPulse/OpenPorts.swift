import Foundation

/// Whether a listening socket is reachable from the network or only from this
/// Mac. This is the distinction that actually matters: a dev server bound to
/// 127.0.0.1 is invisible to the outside world, while one on 0.0.0.0/* is part
/// of your attack surface.
enum PortExposure: String, Sendable {
    case loopback   // bound to localhost — not reachable from the network
    case network    // bound to a routable or wildcard address — reachable
}

/// One TCP port currently in the LISTEN state, as seen by `lsof`.
struct OpenPort: Sendable, Equatable, Hashable, Identifiable {
    let process: String
    let pid: Int
    let port: Int
    let address: String
    let exposure: PortExposure
    let isAppleSystem: Bool
    /// Full executable path (from `ps`), nil if it couldn't be resolved.
    let path: String?

    var id: String { "\(process)-\(pid)-\(address)-\(port)" }

    /// Human-readable bind scope for the row's secondary line.
    var addressLabel: String {
        switch address {
        case "*", "0.0.0.0": return "all interfaces"
        case "::": return "all interfaces (IPv6)"
        case "127.0.0.1", "::1": return "localhost"
        default: return address
        }
    }
}

/// Observable wrapper that runs the (cheap, unprivileged) port scan off the main
/// actor and publishes the result. Owned by the Open Ports panel; refreshed on
/// open and on a slow timer while visible.
@MainActor
final class OpenPortsModel: ObservableObject {
    @Published private(set) var ports: [OpenPort] = []
    @Published private(set) var scanning = false
    @Published private(set) var scannedOnce = false
    /// Whether the last read covered every user's programs, not only this one's.
    @Published private(set) var complete = false
    /// The last read failed. `ports` then still holds the one before it.
    @Published private(set) var failed = false
    @Published private(set) var readAt: Date?

    var networkCount: Int { ports.lazy.filter { $0.exposure == .network }.count }

    func refresh() {
        scanning = true
        Task.detached(priority: .userInitiated) {
            let result = PortScanner.read()
            result?.ports.forEach { _ = PortsReport.displayName($0) }   // reads app names from disk, so not on the main thread
            await MainActor.run { [weak self] in self?.show(result) }
        }
    }

    /// Internal so tests and page previews can stand in for the Mac.
    func show(_ result: PortReading?) {
        scanning = false
        scannedOnce = true
        failed = result == nil
        guard let result else { return }
        ports = result.ports
        complete = result.complete
        readAt = Date()
    }
}

/// What one look at the listening ports found.
struct PortReading: Sendable, Equatable {
    var ports: [OpenPort]
    /// False when only this user's own programs could be seen. Remote login,
    /// screen sharing and file sharing are run by the system, so without this
    /// nothing can be said about them.
    var complete: Bool
}

// MARK: - Scanner (off-main)

enum PortScanner {
    /// Every TCP listener, or none when the list couldn't be read.
    static func scan() -> [OpenPort] { read()?.ports ?? [] }

    /// Enumerate every TCP listener; nil when the list couldn't be read.
    /// Unprivileged: `lsof` shows only the user's own processes, so `netstat`,
    /// which lists every socket, adds the ones the system and other users hold.
    /// We never escalate to read more (no admin prompt, by design). One `ps` call
    /// recovers full executable paths (lsof truncates COMMAND to ~9 chars) so
    /// names read nicely and Apple-system binaries are classified.
    static func read() -> PortReading? {
        guard let out = Shell.complete("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN"], timeout: 15) else { return nil }
        let everyone = Shell.complete("/usr/sbin/netstat", ["-anv", "-p", "tcp"], timeout: 10, successOnly: true).flatMap(parseNetstat)
        let pathByPid = pidPaths()

        var seen = Set<String>()
        var result: [OpenPort] = []
        for line in out.split(separator: "\n").dropFirst() {
            let tokens = line.split(separator: " ").map(String.init)
            guard let listenIdx = tokens.lastIndex(of: "(LISTEN)"), listenIdx > 0,
                  let command = tokens.first, tokens.count > 1,
                  let pid = Int(tokens[1]),
                  let (address, port) = splitAddressPort(tokens[listenIdx - 1])
            else { continue }

            let path = pathByPid[pid]
            let name = path.map { ($0 as NSString).lastPathComponent } ?? command
            let item = OpenPort(
                process: name.isEmpty ? command : name,
                pid: pid,
                port: port,
                address: address,
                exposure: isLoopback(address) ? .loopback : .network,
                isAppleSystem: path.map(isAppleSystemPath) ?? false,
                path: path
            )
            if seen.insert(item.id).inserted { result.append(item) }
        }

        let own = Set(result.map { "\($0.pid)-\($0.port)" }), ownPorts = Set(result.map(\.port))
        for l in everyone ?? [] {
            if let pid = l.pid { if own.contains("\(pid)-\(l.port)") { continue } } else if ownPorts.contains(l.port) { continue }
            let path = l.pid.flatMap { pathByPid[$0] }
            let name = path.map { ($0 as NSString).lastPathComponent } ?? l.process
            let item = OpenPort(
                process: name.isEmpty ? "Unknown" : name, pid: l.pid ?? 0, port: l.port, address: l.address,
                exposure: isLoopback(l.address) || l.address.hasSuffix("%lo0") ? .loopback : .network,
                isAppleSystem: path.map(isAppleSystemPath) ?? false, path: path
            )
            if seen.insert(item.id).inserted { result.append(item) }
        }

        return PortReading(ports: result.sorted { a, b in
            if a.exposure != b.exposure { return a.exposure == .network }   // reachable first
            if a.port != b.port { return a.port < b.port }
            return a.process.localizedCaseInsensitiveCompare(b.process) == .orderedAscending
        }, complete: everyone != nil)
    }

    struct Listener: Equatable { let address: String, port: Int, process: String, pid: Int? }

    /// The listening rows of `netstat -anv -p tcp`. macOS names the owner either
    /// as "process:pid" or, in older releases, as a bare pid; the heading says
    /// which. nil when the output isn't the table we know.
    static func parseNetstat(_ out: String) -> [Listener]? {
        let lines = out.split(separator: "\n")
        guard let head = lines.first(where: { $0.contains("(state)") }), let state = head.range(of: "(state)") else { return nil }
        let after = head[state.upperBound...].split(separator: " ").map(String.init)
        let named = after.firstIndex(of: "process:pid"), bare = after.firstIndex(of: "pid")
        return lines.compactMap { line in
            let t = line.split(separator: " ").map(String.init)
            guard t.count > 5, t[0].hasPrefix("tcp"), t[5] == "LISTEN",
                  let dot = t[3].lastIndex(of: "."), let port = Int(t[3][t[3].index(after: dot)...]) else { return nil }
            var process = "", pid: Int?
            let rest = Array(t[6...])
            if let named, named < rest.count {
                // A program name may hold spaces: read on to the "name:123" part.
                var words: [String] = []
                for w in rest[named...] {
                    words.append(w)
                    if let c = w.lastIndex(of: ":"), let n = Int(w[w.index(after: c)...]) {
                        pid = n; words[words.count - 1] = String(w[..<c]); process = words.joined(separator: " "); break
                    }
                }
            } else if let bare, bare < rest.count { pid = Int(rest[bare]) }
            return Listener(address: String(t[3][..<dot]), port: port, process: process, pid: pid)
        }
    }

    private static func pidPaths() -> [Int: String] {
        guard let out = Shell.run("/bin/ps", ["-axo", "pid=,comm="]) else { return [:] }
        var map: [Int: String] = [:]
        for line in out.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
            guard parts.count == 2, let pid = Int(parts[0].trimmingCharacters(in: .whitespaces)) else { continue }
            map[pid] = parts[1].trimmingCharacters(in: .whitespaces)
        }
        return map
    }

    /// "*:8090", "127.0.0.1:5000", "[::1]:631", "[::]:22" → (address, port).
    static func splitAddressPort(_ token: String) -> (String, Int)? {
        guard let colon = token.lastIndex(of: ":") else { return nil }
        guard let port = Int(token[token.index(after: colon)...]) else { return nil }
        var addr = String(token[..<colon])
        if addr.hasPrefix("[") && addr.hasSuffix("]") { addr = String(addr.dropFirst().dropLast()) }
        return (addr, port)
    }

    static func isLoopback(_ address: String) -> Bool {
        address == "127.0.0.1" || address.hasPrefix("127.")
            || address == "::1" || address.lowercased() == "localhost"
    }

    /// Mirrors ProcInfo.isAppleSystem: binaries under the OS-owned prefixes are
    /// Apple's; /usr/local is excluded (Homebrew lives there).
    static func isAppleSystemPath(_ path: String) -> Bool {
        if path.hasPrefix("/System/") || path.hasPrefix("/bin/") || path.hasPrefix("/sbin/") { return true }
        if path.hasPrefix("/usr/") && !path.hasPrefix("/usr/local/") { return true }
        return false
    }
}
