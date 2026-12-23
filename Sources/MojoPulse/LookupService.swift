import Foundation

/// Why a MojoVerify lookup produced nothing.
enum LookupError: Error, Equatable, Sendable {
    /// This build has no API key.
    case noKey
    /// A private or local address, which never leaves this Mac.
    case notPublic
    /// 401 or 403: the key isn't accepted.
    case notAuthorized
    /// 404: no such endpoint, or nothing known about this item.
    case notFound
    /// 429.
    case rateLimited
    /// Any other non-success status.
    case server(Int)
    /// No answer at all.
    case network
    /// An answer that couldn't be read.
    case badResponse
    /// Not asked: this item failed moments ago, or the service is being given a
    /// rest after repeated failures.
    case onHold

    /// nil for a successful status.
    init?(httpStatus: Int) {
        switch httpStatus {
        case 200..<300: return nil
        case 401, 403: self = .notAuthorized
        case 404: self = .notFound
        case 429: self = .rateLimited
        default: self = .server(httpStatus)
        }
    }

    /// For the log. Never includes what was looked up.
    var summary: String {
        switch self {
        case .noKey: return "no API key in this build"
        case .notPublic: return "not a public address"
        case .notAuthorized: return "key not accepted (HTTP 401/403)"
        case .notFound: return "not found (HTTP 404)"
        case .rateLimited: return "too many requests (HTTP 429)"
        case .server(let code): return "server error (HTTP \(code))"
        case .network: return "no answer from the server"
        case .badResponse: return "unreadable answer"
        case .onHold: return "on hold"
        }
    }
}

/// Decides when to stop asking a service that keeps refusing. A refused key or a
/// moved endpoint fails for every address alike, so retrying each one on its own
/// timer (thousands of calls a day) achieves nothing.
///
/// Once on hold it stays silent for a while, then lets a single request through
/// to see whether things have changed, doubling the wait each time they haven't.
struct ServiceBackoff: Sendable {
    static let firstPause: TimeInterval = 5 * 60
    static let longestPause: TimeInterval = 6 * 3600
    /// A refused key is conclusive. A 404 or a server error can be about one
    /// item, so those take a few in a row.
    static let failuresBeforePause = 3

    private(set) var pausedUntil: Date?
    private var pauses = 0
    private var streak = 0
    private var probing = false

    /// Whether a request may go out now. While recovering, only one at a time.
    mutating func admit(at now: Date) -> Bool {
        guard let pausedUntil else { return true }
        guard now >= pausedUntil, !probing else { return false }
        probing = true
        return true
    }

    mutating func succeeded() { self = ServiceBackoff() }

    mutating func failed(_ error: LookupError, at now: Date) {
        probing = false
        switch error {
        case .notAuthorized, .notFound, .rateLimited, .server: break
        // Being offline is the Mac's state, not the service's: don't make the
        // user wait out a pause once they're back.
        case .network, .badResponse, .noKey, .notPublic, .onHold: return
        }
        // Requests already in flight when the pause began all fail together;
        // that's one failure, not many.
        if let pausedUntil, now < pausedUntil { return }
        streak += 1
        guard pauses > 0 || error == .notAuthorized || streak >= Self.failuresBeforePause else { return }
        pausedUntil = now.addingTimeInterval(min(Self.firstPause * pow(2, Double(pauses)), Self.longestPause))
        pauses += 1
    }
}

/// Logs a service's state when it changes, and only then.
struct ServiceLog: Sendable {
    let name: String
    var write: @Sendable (String) -> Void = { NSLog("%@", $0) }
    private var last: LookupError?

    init(name: String, write: @escaping @Sendable (String) -> Void = { NSLog("%@", $0) }) {
        self.name = name
        self.write = write
    }

    mutating func note(_ error: LookupError?) {
        guard error != .onHold, error != .notPublic, error != last else { return }
        write("MojoPulse: \(name) " + (error.map { "failing — \($0.summary)" } ?? "working again"))
        last = error
    }
}

/// Sends a request and reads the `data` object MojoVerify wraps its answers in.
enum LookupTransport {
    typealias Send = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    static func fetch(_ request: URLRequest, via send: Send) async -> Result<Data, LookupError> {
        guard let (data, response) = try? await send(request), let http = response as? HTTPURLResponse else {
            return .failure(.network)
        }
        if let error = LookupError(httpStatus: http.statusCode) { return .failure(error) }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let inner = object["data"] as? [String: Any],
              let payload = try? JSONSerialization.data(withJSONObject: inner) else {
            return .failure(.badResponse)
        }
        return .success(payload)
    }

    static func object(_ payload: Data) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: payload) as? [String: Any]) ?? [:]
    }
}
