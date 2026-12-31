import CryptoKit
import Foundation

/// One line of the list: a name, the versions that are bad, and who says so.
struct BadEntry: Codable, Equatable, Sendable {
    var kind: String, name: String
    /// ["*"]: every version. ["?"]: the source names no version.
    var versions: [String]
    /// An OSV number such as "MAL-2026-1234", or a web address.
    var report = "", at: Date?, safe: String?

    var key: String { "\(kind)\t\(name)" }
    var isAll: Bool { versions == ["*"] }
    var isNameOnly: Bool { versions == ["?"] }
    func has(_ version: String?) -> Bool { !isHolder(version) && (isAll || version.map { versions.contains($0) } ?? false) }
    /// This one is on the list, by its version or by its name alone.
    func means(_ version: String?) -> Bool { has(version) || isNameOnly && !isHolder(version) }
    /// When npm takes a bad package away, it leaves an empty one with this version. That one is safe under every name.
    func isHolder(_ version: String?) -> Bool { kind == "npm" && version.map { $0 == "0.0.0-stage" || $0.firstMatch(of: /-security(\.[0-9]+)?$/) != nil } ?? false }
    var url: URL? {
        if report.hasPrefix("https://") { return URL(string: report) }
        return report.wholeMatch(of: /[A-Z]+-[A-Za-z0-9-]+/) == nil ? nil : URL(string: "https://osv.dev/vulnerability/\(report)")
    }

    /// kind ⇥ name ⇥ versions ⇥ report ⇥ added ⇥ safe version. More columns may come later.
    init?(line: some StringProtocol) {
        let c = String(line).split(separator: Character("\t"), omittingEmptySubsequences: false).map(String.init); guard c.count >= 3, !c[0].isEmpty, !c[1].isEmpty, !c[2].isEmpty else { return nil }
        kind = c[0]; name = c[1]; versions = c[2].split(separator: ",").map(String.init); report = c.count > 3 ? c[3] : ""
        at = c.count > 4 ? BadList.time(c[4]) : nil; safe = c.count > 5 ? c[5].nonEmpty : nil
    }
    init(kind: String, name: String, versions: [String], report: String = "", at: Date? = nil, safe: String? = nil) { self.kind = kind; self.name = name; self.versions = versions; self.report = report; self.at = at; self.safe = safe }
}

/// The list of known bad add-ons that MojoVerify makes. It is a small signed page that names its parts by what
/// is in them, so only what is new is downloaded, and nothing can be put in on the way. See docs/bad-list.md.
enum BadList {
    struct Part: Codable, Equatable, Sendable { let url: URL, sha256: String, bytes: Int }
    struct Index: Codable, Equatable, Sendable {
        let version: Int, made: Date, entries: Int
        /// The oldest and biggest first. A later part has the last word about a name.
        let parts: [Part]
    }
    /// The page as it comes: the index as bytes, who signed it, and the signature.
    struct Sealed: Codable, Sendable { let payload: Data, key: String, signature: Data }

    enum Failure: Error, Equatable { case offline, unsigned, old, broken }

    /// The public halves of MojoVerify's keys. More than one, so a key can be changed.
    /// The second one is a spare that MojoVerify keeps apart, for the day the first one has to go.
    static let keys = ["2027-a": "vtWTur/l1HFBvliAMbydl6qiqkYfTlES+7DrwH4LSHI=", "2027-b": "S3Jg6jMU5JjiV0GLAbklOViXiaPaiP5Eao86D0irGDM="]
    static let address = URL(string: "https://api.mojoverify.com/api/tools/addons/list")!
    private static let most = (parts: 12, bytes: 60_000_000)

    static func open(_ d: Data, keys: [String: String] = keys) throws(Failure) -> Index {
        let coder = JSONDecoder(); guard let s = try? coder.decode(Sealed.self, from: d) else { throw .broken }
        guard let k = keys[s.key].flatMap({ Data(base64Encoded: $0) }).flatMap({ try? Curve25519.Signing.PublicKey(rawRepresentation: $0) }), k.isValidSignature(s.signature, for: s.payload) else { throw .unsigned }
        coder.dateDecodingStrategy = .iso8601
        guard let i = try? coder.decode(Index.self, from: s.payload), i.version == 1, !i.parts.isEmpty, i.parts.count <= most.parts, i.parts.allSatisfy({ $0.bytes <= most.bytes && $0.url.scheme == "https" && $0.sha256.wholeMatch(of: /[0-9a-f]{64}/) != nil }) else { throw .broken }
        return i
    }

    static func time(_ s: String) -> Date? { s.isEmpty ? nil : try? Date(s.count == 17 ? s.dropLast() + ":00Z" : s, strategy: .iso8601) }

    /// Looks for names in the files, line by line, without keeping the list in memory. Nil when a file cannot be read.
    static func find(_ wanted: Set<String>, in files: [URL]) -> [String: BadEntry]? {
        var out: [String: BadEntry] = [:]; guard !wanted.isEmpty else { return out }
        let marks = Set(wanted.map { mark(Array($0.utf8)[...]) })
        for f in files {
            guard let d = try? Data(contentsOf: f, options: .mappedIfSafe) else { return nil }
            d.withUnsafeBytes { (b: UnsafeRawBufferPointer) in
                var i = 0; let n = b.count
                while i < n {
                    let end = memchr(b.baseAddress! + i, 10, n - i).map { b.baseAddress!.distance(to: $0) } ?? n
                    // A line that starts with "-" takes a name back.
                    let back = b[i] == 45, from = back ? i + 1 : i
                    var tabs = 0, j = from; while j < end { if b[j] == 9 { tabs += 1; if tabs == 2 { break } }; j += 1 }
                    if marks.contains(mark(b[from..<j])) {
                        let key = String(decoding: b[from..<j], as: UTF8.self)
                        if wanted.contains(key) { if back { out[key] = nil } else if let e = BadEntry(line: String(decoding: b[from..<end], as: UTF8.self)) { out[key] = e } }
                    }
                    i = end + 1
                }
            }
        }
        return out
    }
    private static func mark<C: Collection>(_ b: C) -> UInt64 where C.Element == UInt8 { var h: UInt64 = 0xcbf29ce484222325; for x in b { h = (h ^ UInt64(x)) &* 0x100000001b3 }; return h }
}

/// The copy of the list on this Mac, and how it gets a newer one. It asks for the same page as everybody,
/// so MojoVerify learns nothing about this Mac.
struct BadListStore: Sendable {
    var folder: URL
    var keys = BadList.keys
    var send: LookupTransport.Send = { try await session.data(for: $0) }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpShouldSetCookies = false; c.httpCookieAcceptPolicy = .never; c.urlCache = nil; c.timeoutIntervalForRequest = 30; c.timeoutIntervalForResource = 600
        c.httpAdditionalHeaders = ["User-Agent": "MojoPulse", "Accept-Language": "en"]
        return URLSession(configuration: c)
    }()
    static func standard() -> BadListStore? { (try? Database.storageURL()).map { BadListStore(folder: $0.deletingLastPathComponent().appendingPathComponent("bad-list", isDirectory: true)) } }

    private var page: URL { folder.appendingPathComponent("index.json") }
    private func file(_ p: BadList.Part) -> URL { folder.appendingPathComponent("\(p.sha256).txt") }

    private func has(_ p: BadList.Part) -> Bool { Folder.info(file(p).path).map { Int($0.st_size) == p.bytes } ?? false }

    /// The last good list. Its signature is checked again, so nobody can put in one of their own.
    func current() -> (index: BadList.Index, files: [URL])? {
        guard let d = try? Data(contentsOf: page), let i = try? BadList.open(d, keys: keys) else { return nil }
        return i.parts.allSatisfy(has) ? (i, i.parts.map(file)) : nil
    }

    /// Gets the newest list. True when something in it is different.
    func refresh() async throws(BadList.Failure) -> Bool {
        let old = current(), data = try await get(BadList.address, most: 200_000), new = try BadList.open(data, keys: keys)
        // Somebody could hand out an old list, to hide what was added since.
        if let o = old?.index, new.made < o.made { throw .old }
        if let o = old?.index, new == o { return false }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for p in new.parts where !has(p) {
            let d = try await get(p.url, most: p.bytes); guard d.count == p.bytes else { throw .broken }
            guard SHA256.hash(data: d).map({ String(format: "%02x", $0) }).joined() == p.sha256 else { throw .broken }
            guard (try? d.write(to: file(p), options: .atomic)) != nil else { throw .broken }
        }
        guard (try? data.write(to: page, options: .atomic)) != nil else { throw .broken }
        let keep = Set(new.parts.map { file($0).lastPathComponent } + ["index.json"])
        for f in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where !keep.contains(f.lastPathComponent) && f.pathExtension == "txt" { try? FileManager.default.removeItem(at: f) }
        return old?.index.parts != new.parts
    }

    private func get(_ u: URL, most: Int) async throws(BadList.Failure) -> Data {
        guard let (d, r) = try? await send(URLRequest(url: u)), (r as? HTTPURLResponse)?.statusCode == 200 else { throw .offline }
        guard d.count <= most else { throw .broken }; return d
    }
}
