import Foundation
import Security

/// Why MojoVerify did not take something.
enum ShareError: Error, Equatable, Sendable {
    /// No answer, or an answer that says "not now" for everyone.
    case offline
    /// Its answer, with its own word for the reason.
    case refused(Int, String)

    /// It does not know this Mac's key, so there is nothing of this Mac left there.
    var isUnknown: Bool { self == .refused(401, "unknown_key") }
}

/// What everyone gets back: the app list, and what many Macs reported.
struct ShareNews: Codable, Equatable, Sendable {
    struct Common: Codable, Equatable, Sendable { let kind: String; var software: String?, about: String?; let seen_on: Int; var often: String? }
    /// How many Macs share, rounded down. nil while there are too few.
    var macs: Int?
    let apps: [PublicApps.App]
    let common: [Common]
}

/// The four calls sharing makes. No cookies, no name, and an app name instead of
/// the usual line about this Mac.
struct ShareClient: Sendable {
    var send: LookupTransport.Send = { try await session.data(for: $0) }
    var base = URL(string: "https://api.mojoverify.com/api/tools")!

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpShouldSetCookies = false; c.httpCookieAcceptPolicy = .never; c.urlCache = nil; c.timeoutIntervalForRequest = 20
        c.httpAdditionalHeaders = ["User-Agent": "MojoPulse", "Accept-Language": "en"]
        return URLSession(configuration: c)
    }()

    struct Joined: Decodable, Sendable { let id: String, key: String }
    struct Report: Encodable, Sendable { var version = 1; let os: Int; let week: String; let facts: [ShareFact] }
    private struct Empty: Codable {}

    func join() async throws(ShareError) -> Joined { try await call("install/register", body: Empty()) }
    func news() async throws(ShareError) -> ShareNews { try await call("alerts/list") }
    func report(_ r: Report, key: String) async throws(ShareError) { let _: Empty = try await call("alerts/report", key: key, body: r) }
    func leave(key: String) async throws(ShareError) { let _: Empty = try await call("install/optout", key: key, body: Empty()) }

    private struct Answer<T: Decodable>: Decodable { let data: T }
    private struct Refusal: Decodable { let error: String? }

    private func call<T: Decodable>(_ path: String, key: String? = nil, body: (any Encodable)? = nil) async throws(ShareError) -> T {
        var r = URLRequest(url: base.appending(path: path))
        if let body {
            // Always in the same order: a second try is the same report, letter for letter.
            let coder = JSONEncoder(); coder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            guard let data = try? coder.encode(body) else { throw .refused(400, "unreadable") }
            r.httpMethod = "POST"; r.httpBody = data; r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if let key { r.setValue("install \(key)", forHTTPHeaderField: "Authorization") }
        guard let (data, response) = try? await send(r), let status = (response as? HTTPURLResponse)?.statusCode, status < 500 else { throw .offline }
        guard (200..<300).contains(status) else { throw .refused(status, (try? JSONDecoder().decode(Refusal.self, from: data))?.error ?? "") }
        // A sign-in page of a hotel Wi-Fi also answers 200.
        guard let answer = try? JSONDecoder().decode(Answer<T>.self, from: data) else { throw .offline }
        return answer.data
    }
}

/// Where this Mac's key is kept.
protocol ShareKeys: Sendable {
    /// nil when there is none. Throws when it cannot be told.
    func read() throws -> String?
    func write(_ key: String) throws
    func delete() throws
}

/// The login keychain, on this Mac only.
struct ShareKeychain: ShareKeys {
    struct Failure: Error { let status: OSStatus }
    var service = "Mojo Pulse alert sharing"
    private var item: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "mojoverify", kSecAttrSynchronizable as String: false]
    }

    func read() throws -> String? {
        var found: CFTypeRef?
        let s = SecItemCopyMatching(item.merging([kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]) { $1 } as CFDictionary, &found)
        if s == errSecItemNotFound { return nil }
        guard s == errSecSuccess, let data = found as? Data, let key = String(data: data, encoding: .utf8) else { throw Failure(status: s) }
        return key
    }
    func write(_ key: String) throws {
        try delete()
        let s = SecItemAdd(item.merging([kSecValueData as String: Data(key.utf8), kSecAttrLabel as String: service]) { $1 } as CFDictionary, nil)
        guard s == errSecSuccess else { throw Failure(status: s) }
    }
    func delete() throws {
        let s = SecItemDelete(item as CFDictionary)
        guard s == errSecSuccess || s == errSecItemNotFound else { throw Failure(status: s) }
    }
}
