import Darwin
import Foundation

/// What a VPN does for this Mac's web traffic. Being connected is not enough:
/// Tailscale and many work VPNs carry only their own addresses, and every web
/// page still goes straight out.
enum VPNUse: String, Sendable, Equatable {
    /// No VPN is connected.
    case none
    /// One is connected, and web traffic goes around it.
    case some
    /// Web traffic goes through it.
    case web

    /// "VPN" and "on" are not enough: the difference matters on open Wi-Fi.
    var words: String { switch self { case .none: "VPN off"; case .some: "VPN for some traffic"; case .web: "VPN for web traffic" } }
}

/// Which way web traffic leaves this Mac. macOS decides that for every address
/// on its own, so Pulse asks for a few and believes only macOS.
struct WebRoute: Equatable, Sendable {
    struct Way: Equatable, Sendable { let host: String, link: String }
    var v4: [Way] = [], v6: [Way] = []

    /// Web servers of large companies, spread over the whole range of addresses,
    /// because some VPNs split it in two. None of them is a name server: a VPN
    /// may carry those and nothing else.
    static let hosts4 = ["17.253.144.10", "23.215.0.136", "104.16.132.229", "142.250.72.14", "151.101.1.69"]
    static let hosts6 = ["2620:149:af0::10", "2606:4700::6810:84e5"]

    static func now() -> WebRoute { let mine = addresses(); return WebRoute(v4: ask(hosts4, mine), v6: ask(hosts6, mine)) }
    private static func ask(_ hosts: [String], _ mine: [String: String]) -> [Way] { hosts.compactMap { h in source(for: h).flatMap { mine[$0] }.map { Way(host: h, link: $0) } } }

    /// The VPN that carries all web traffic. One address that goes around it is
    /// enough for a no.
    var tunnel: String? {
        let all = v4.isEmpty ? v6 : v4
        guard let first = all.first, all.allSatisfy({ NetLinks.isTunnel($0.link) }) else { return nil }
        return first.link
    }
    /// The newer kind of address goes around a VPN that carries the older kind.
    /// Many VPNs block it, and the route alone does not show that.
    var beside: Way? { tunnel == nil || v4.isEmpty ? nil : v6.first { !NetLinks.isTunnel($0.link) } }

    // MARK: Asking macOS

    /// The address of its own this Mac would use towards `host`. Nothing is
    /// sent: a UDP socket that is connected and never written to stays silent.
    private static func source(for host: String) -> String? {
        socket(to: host, SOCK_DGRAM) { fd, to, length in
            guard connect(fd, to, length) == 0 else { return nil }
            var own = sockaddr_storage(), n = socklen_t(MemoryLayout<sockaddr_storage>.size)
            return withUnsafeMutablePointer(to: &own) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &n) == 0 ? text($0) : nil }
            }
        }
    }

    /// Every address this Mac has, and the link it belongs to.
    private static func addresses() -> [String: String] {
        var list: UnsafeMutablePointer<ifaddrs>?, out: [String: String] = [:]
        guard getifaddrs(&list) == 0 else { return out }
        defer { freeifaddrs(list) }
        var p = list
        while let c = p {
            p = c.pointee.ifa_next
            guard let a = c.pointee.ifa_addr, [AF_INET, AF_INET6].contains(Int32(a.pointee.sa_family)), let t = text(a) else { continue }
            out[t] = String(cString: c.pointee.ifa_name)
        }
        return out
    }

    /// Whether a web server really answers. Only for `beside`, where the route
    /// alone does not tell. This does send: one hello and one goodbye.
    static func answers(_ host: String, within seconds: Double = 3) async -> Bool {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .utility).async {
                done.resume(returning: socket(to: host, SOCK_STREAM) { fd, to, length -> Bool? in
                    _ = fcntl(fd, F_SETFL, O_NONBLOCK)
                    if connect(fd, to, length) == 0 { return true }
                    guard errno == EINPROGRESS else { return false }
                    var wait = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0), problem: Int32 = 0, n = socklen_t(4)
                    guard poll(&wait, 1, Int32(seconds * 1000)) == 1 else { return false }
                    return getsockopt(fd, SOL_SOCKET, SO_ERROR, &problem, &n) == 0 && problem == 0
                } ?? false)
            }
        }
    }

    private static func socket<T>(to host: String, _ kind: Int32, _ use: (Int32, UnsafePointer<sockaddr>, socklen_t) -> T?) -> T? {
        var hints = addrinfo(), found: UnsafeMutablePointer<addrinfo>?
        hints.ai_flags = AI_NUMERICHOST | AI_NUMERICSERV; hints.ai_socktype = kind
        guard getaddrinfo(host, "443", &hints, &found) == 0, let i = found?.pointee else { return nil }
        defer { freeaddrinfo(found) }
        let fd = Darwin.socket(i.ai_family, kind, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        return use(fd, i.ai_addr, i.ai_addrlen)
    }

    private static func text(_ a: UnsafePointer<sockaddr>) -> String? {
        var out = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard getnameinfo(a, socklen_t(a.pointee.sa_len), &out, socklen_t(out.count), nil, 0, NI_NUMERICHOST) == 0 else { return nil }
        return String(decoding: out.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
    }
}

/// Decides what the VPN does, and looks into the one case the route leaves open.
@MainActor final class VPNWatch {
    private var proof: (key: String, at: Date, leaks: Bool)?, asking: String?
    private let answers: (String) async -> Bool
    init(answers: @escaping (String) async -> Bool = { await WebRoute.answers($0) }) { self.answers = answers }

    /// `tunnels`: VPN links that are up. Returns the one that matters.
    func use(_ tunnels: [String], _ route: @autoclosure () -> WebRoute, now: Date = Date()) -> (use: VPNUse, link: String?) {
        guard let any = tunnels.first else { proof = nil; return (.none, nil) }
        let r = route()
        guard let link = r.tunnel else { return (.some, any) }
        guard let way = r.beside else { return (.web, link) }
        let key = "\(link) \(way.link)", known = proof.flatMap { $0.key == key ? $0 : nil }
        // Looked at again from time to time: a VPN's own block can be switched off.
        if asking != key, known.map({ now.timeIntervalSince($0.at) > 300 }) ?? true {
            asking = key
            Task { let leaks = await answers(way.host); if asking == key { asking = nil; proof = (key, now, leaks) } }
        }
        return known?.leaks == true ? (.some, any) : (.web, link)
    }
}
