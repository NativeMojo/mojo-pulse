import Darwin
import Foundation
import SQLite3

/// What an address is, and how sure we are.
public struct Place: Codable, Sendable, Hashable {
    /// service = the exact service, company = its owner, cloud = only whose
    /// machines it runs on, unknown = just the address.
    public enum Sure: String, Codable, Sendable { case service, company, cloud, unknown }
    public let name: String, sure: Sure
    public var country: String? = nil
    public var flagged = false
    public init(name: String, sure: Sure, country: String? = nil, flagged: Bool = false) { self.name = name; self.sure = sure; self.country = country; self.flagged = flagged }
}

public final class PlaceNamer: @unchecked Sendable {
    /// Names whose addresses we look up ourselves, so a match is the service.
    static let services: [(String, [String])] = [
        ("Anthropic", ["api.anthropic.com", "claude.ai", "statsig.anthropic.com", "mcp-proxy.anthropic.com", "console.anthropic.com", "downloads.claude.ai"]),
        ("OpenAI", ["chatgpt.com", "api.openai.com", "ab.chatgpt.com", "auth.openai.com", "ws.chatgpt.com", "cdn.openai.com", "files.oaiusercontent.com"]),
        ("Google AI", ["generativelanguage.googleapis.com", "cloudcode-pa.googleapis.com", "antigravity.google", "gemini.google.com"]),
        ("xAI", ["api.x.ai", "grok.com", "cli-chat-proxy.grok.com", "accounts.x.ai"]),
        ("GitHub", ["github.com", "api.github.com", "codeload.github.com", "raw.githubusercontent.com", "objects.githubusercontent.com", "ghcr.io"]),
        ("npm registry", ["registry.npmjs.org"]), ("PyPI", ["pypi.org", "files.pythonhosted.org"]),
        ("Ollama", ["ollama.com", "registry.ollama.ai"]), ("Hugging Face", ["huggingface.co"]),
        ("MojoVerify", ["api.mojoverify.com"]), ("Cloudflare speed test", ["speed.cloudflare.com"]),
    ]
    static let clouds: [(String, [String])] = [
        ("Amazon cloud", ["amazon", "aws", "cloudfront"]), ("Google Cloud", ["google cloud", "googleusercontent", "bc.google"]), ("Google", ["google", "1e100"]),
        ("Microsoft cloud", ["microsoft", "azure"]), ("Cloudflare", ["cloudflare"]), ("Fastly", ["fastly"]), ("Akamai", ["akamai"]), ("Apple", ["apple"]),
        ("GitHub", ["github"]), ("DigitalOcean", ["digitalocean"]), ("Hetzner", ["hetzner"]), ("Oracle cloud", ["oracle"]),
    ]
    private var byAddress: [String: String] = [:]
    private var cache: [String: Place] = [:]
    private var reverse: [String: String] = [:]
    private let lock = NSLock()
    private let extra: [(String, [String])]
    public private(set) var cacheHits = 0

    /// `extra`: hosts found in the AIs' own tool settings, e.g. ("maestro", ["…"]).
    public init(extra: [(String, [String])] = []) { self.extra = extra }

    /// Addresses move, so this is run again while watching.
    public func lookUpServices() {
        let all = Self.services + extra; let group = DispatchGroup()
        for (label, hosts) in all { for h in hosts {
            DispatchQueue.global(qos: .utility).async(group: group) {
                let found = Self.resolve(h); self.lock.lock()
                for a in found where self.byAddress[a] == nil { self.byAddress[a] = label }
                self.lock.unlock()
            }
        } }
        _ = group.wait(timeout: .now() + 6)
    }

    static func resolve(_ host: String) -> [String] {
        var hints = addrinfo(); hints.ai_socktype = SOCK_STREAM; var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, "443", &hints, &res) == 0 else { return [] }
        defer { freeaddrinfo(res) }
        var out: [String] = [], p = res
        while let a = p { var b = [CChar](repeating: 0, count: 1025); if getnameinfo(a.pointee.ai_addr, a.pointee.ai_addrlen, &b, 1025, nil, 0, NI_NUMERICHOST) == 0 { out.append(String(cString: b)) }; p = a.pointee.ai_next }
        return out
    }

    /// Reverse names for addresses nothing else explains.
    public func lookUpReverse(_ addresses: Set<String>) {
        let group = DispatchGroup()
        for a in addresses where reverse[a] == nil && byAddress[a] == nil {
            DispatchQueue.global(qos: .utility).async(group: group) {
                var hints = addrinfo(); hints.ai_flags = AI_NUMERICHOST; var res: UnsafeMutablePointer<addrinfo>?
                guard getaddrinfo(a, nil, &hints, &res) == 0, let r = res else { return }; defer { freeaddrinfo(res) }
                var b = [CChar](repeating: 0, count: 1025)
                let name = getnameinfo(r.pointee.ai_addr, r.pointee.ai_addrlen, &b, 1025, nil, 0, NI_NAMEREQD) == 0 ? String(cString: b) : ""
                self.lock.lock(); self.reverse[a] = name; self.lock.unlock()
            }
        }
        _ = group.wait(timeout: .now() + 6)
    }

    public func place(_ address: String) -> Place {
        lock.lock(); defer { lock.unlock() }
        if Self.isPrivate(address) { return Place(name: "Your network", sure: .service) }
        let geo = cache[address] ?? { let g = Self.mojoVerifyCached(address); if let g { cache[address] = g; cacheHits += 1 }; return g }()
        if let s = byAddress[address] { return Place(name: s, sure: .service, country: geo?.country, flagged: geo?.flagged ?? false) }
        // "Google LLC" can be Google itself or anyone renting its machines.
        if let geo { if geo.name == "Google", reverse[address]?.contains("googleusercontent") == true { return Place(name: "Google Cloud", sure: .cloud, country: geo.country, flagged: geo.flagged) }; return geo }
        if let p = Self.published(address) { return p }
        if let r = reverse[address], !r.isEmpty { return Self.classify(r) }
        return Place(name: address, sure: .unknown)
    }

    /// Address blocks these companies publish as their own. Used when nothing
    /// better is known, so common places have a name without any lookup.
    static let blocks: [(String, Place.Sure, [String])] = [
        ("Anthropic", .company, ["160.79.104.0/21"]), ("GitHub", .service, ["140.82.112.0/20", "185.199.108.0/22", "192.30.252.0/22"]),
        ("Cloudflare", .cloud, ["104.16.0.0/13", "104.24.0.0/14", "172.64.0.0/13", "162.158.0.0/15", "188.114.96.0/20", "141.101.64.0/18", "108.162.192.0/18", "173.245.48.0/20", "198.41.128.0/17"]),
        ("Google", .cloud, ["142.250.0.0/15", "172.217.0.0/16", "216.58.192.0/19", "74.125.0.0/16", "209.85.128.0/17", "64.233.160.0/19", "172.253.0.0/16", "108.177.0.0/17", "216.239.32.0/19"]),
        ("Fastly", .cloud, ["151.101.0.0/16", "199.232.0.0/16", "146.75.0.0/17"]), ("Apple", .company, ["17.0.0.0/8"]),
    ]
    static let blocks6: [(String, Place.Sure, String)] = [("Cloudflare", .cloud, "2606:4700:"), ("Google", .cloud, "2607:f8b0:"), ("Google", .cloud, "2a00:1450:"), ("Fastly", .cloud, "2a04:4e42:"), ("Anthropic", .company, "2607:6bc0:")]
    private static let ranges: [(String, Place.Sure, UInt32, UInt32)] = blocks.flatMap { n, s, bs in bs.map { b in
        let p = b.split(separator: "/"), bits = UInt32(p[1])!; return (n, s, number(String(p[0]))!, bits == 0 ? 0 : ~UInt32(0) << (32 - bits)) } }
    static func number(_ a: String) -> UInt32? { let p = a.split(separator: ".").compactMap { UInt32($0) }; return p.count == 4 && p.allSatisfy { $0 < 256 } ? p.reduce(0) { $0 << 8 | $1 } : nil }
    static func published(_ a: String) -> Place? {
        if let n = number(a), let r = ranges.first(where: { n & $0.3 == $0.2 }) { return Place(name: r.0, sure: r.1) }
        return blocks6.first { a.hasPrefix($0.2) }.map { Place(name: $0.0, sure: $0.1) }
    }

    static func classify(_ org: String, country: String? = nil, flagged: Bool = false) -> Place {
        let s = org.lowercased()
        for (label, keys) in [("Anthropic", ["anthropic"]), ("OpenAI", ["openai"])] where keys.contains(where: s.contains) { return Place(name: label, sure: .company, country: country, flagged: flagged) }
        for (label, keys) in clouds where keys.contains(where: s.contains) { return Place(name: label, sure: .cloud, country: country, flagged: flagged) }
        return Place(name: org, sure: .company, country: country, flagged: flagged)
    }

    static func isPrivate(_ a: String) -> Bool {
        if a.hasPrefix("10.") || a.hasPrefix("192.168.") || a.hasPrefix("169.254.") || a.hasPrefix("fe80") || a.hasPrefix("fd") || a.hasPrefix("fc") || a.hasPrefix("224.") || a.hasPrefix("239.") || a.hasPrefix("ff0") { return true }
        let p = a.split(separator: ".").compactMap { Int($0) }
        return p.count == 4 && ((p[0] == 172 && (16...31).contains(p[1])) || (p[0] == 100 && (64...127).contains(p[1])))
    }

    /// Pulse's own saved MojoVerify answers. Read only: nothing is looked up online here.
    nonisolated(unsafe) private static let db: OpaquePointer? = {
        var h: OpaquePointer?
        let p = NSHomeDirectory() + "/Library/Application Support/MojoPulse/pulse.sqlite3"
        return sqlite3_open_v2(p, &h, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK ? h : nil
    }()
    static func mojoVerifyCached(_ address: String) -> Place? {
        var st: OpaquePointer?; guard let db, sqlite3_prepare_v2(db, "SELECT payload FROM geoip_cache WHERE ip = ?1", -1, &st, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(st) }
        sqlite3_bind_text(st, 1, address, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        guard sqlite3_step(st) == SQLITE_ROW, let c = sqlite3_column_text(st, 0), let j = try? JSONSerialization.jsonObject(with: Data(String(cString: c).utf8)) as? [String: Any] else { return nil }
        guard let org = (j["asn_org"] as? String).flatMap({ $0.isEmpty ? nil : $0 }) ?? j["isp"] as? String, !org.isEmpty else { return nil }
        let bad = ["is_known_attacker", "is_known_abuser", "is_threat"].contains { j[$0] as? Bool == true }
        return classify(org, country: j["country_name"] as? String, flagged: bad)
    }
}
