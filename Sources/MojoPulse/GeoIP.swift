import Foundation

/// Geo + threat intelligence for one remote IP, from mojoverify's
/// `/api/system/geoip/lookup` endpoint. This is the ONLY part of Pulse that
/// sends data off the Mac, and only when the user opts in — and only ever a
/// *public* remote IP (never a LAN/loopback address). See `IPClass.isPublic`.
struct GeoInfo: Sendable, Equatable {
    let ip: String
    let countryCode: String?
    let countryName: String?
    let region: String?
    let city: String?
    let latitude: Double?
    let longitude: Double?
    let timezone: String?

    let asn: String?
    let asnOrg: String?
    let isp: String?
    let connectionType: String?

    let isTor: Bool
    let isVPN: Bool
    let isProxy: Bool
    let isCloud: Bool
    let isDatacenter: Bool
    let isMobile: Bool
    let isKnownAttacker: Bool
    let isKnownAbuser: Bool
    let isThreat: Bool
    let isSuspicious: Bool
    let threatLevel: String?     // "low" / "medium" / "high"
    let riskScore: Int?
    let expiresAt: Date?         // server's expires_at — drives the persistent cache TTL

    /// Worth-a-look: a routing/anonymity flag or a non-low threat reading.
    /// Datacenter/cloud alone is NOT flagged — lots of legitimate traffic is
    /// cloud-hosted; it's shown as an informational tag instead.
    var isFlagged: Bool {
        isTor || isVPN || isProxy || isKnownAttacker || isKnownAbuser || isThreat
            || threatLevel == "medium" || threatLevel == "high"
    }

    /// Coarse severity for colouring a pin/row.
    enum Risk: Int, Sendable { case normal, datacenter, watch, alert }
    var risk: Risk {
        if isKnownAttacker || isKnownAbuser || isThreat || threatLevel == "high" || (riskScore ?? 0) >= 70 {
            return .alert
        }
        if isTor || isVPN || isProxy || threatLevel == "medium" || (riskScore ?? 0) >= 40 {
            return .watch
        }
        if isDatacenter || isCloud { return .datacenter }
        return .normal
    }

    /// Short tags for the UI (routing/hosting class), most-severe first.
    var tags: [String] {
        var t: [String] = []
        if isKnownAttacker { t.append("known attacker") }
        if isKnownAbuser { t.append("abuser") }
        if isTor { t.append("Tor") }
        if isVPN { t.append("VPN") }
        if isProxy { t.append("proxy") }
        if isDatacenter { t.append("datacenter") } else if isCloud { t.append("cloud") }
        if isMobile { t.append("mobile") }
        return t
    }

    /// "City, US" / "United States" / nil. Compact place label.
    var placeLabel: String? {
        if let city, let cc = countryCode { return "\(city), \(cc)" }
        return countryName ?? countryCode
    }
}

// MARK: - Own-egress reading

/// Helpers for the ONE address that is "us": the Mac's own public IP.
/// Reading your own egress is a different job from judging a remote host —
/// the questions are "who carries my traffic" and "does my exit look like
/// my VPN", and the reputation bar must sit much higher (see `ownReputation`).
extension GeoInfo {
    /// Who carries the traffic — ISP first, AS organisation as fallback.
    var carrierName: String? { isp ?? asnOrg }

    /// "Free SAS · Saint-Julien-du-Sault" — compact carrier + place line.
    var egressLine: String? {
        guard let carrierName else { return placeLabel }
        if let place = city ?? countryName { return "\(carrierName) · \(place)" }
        return carrierName
    }

    /// The egress reads as an anonymized/hosted exit rather than a home line.
    /// Used to *verify* an active VPN: tunnel interface up + exit that looks
    /// like a VPN. (Absence is NOT proof of a leak — corporate VPNs exit via
    /// plain office lines — so callers only ever upgrade wording on true.)
    var looksLikeVPNExit: Bool { isVPN || isProxy || isTor || isDatacenter || isCloud }

    /// Own-IP reputation, deliberately stricter than `risk`/`isFlagged`:
    /// only concrete flags may alarm. Live data showed a clean residential
    /// line carrying `threat_level: "high"` + `is_suspicious` with every
    /// concrete flag false — reputation-list noise that is common on shared
    /// addresses and must never paint the user's own network red.
    enum OwnReputation { case clean, mixed, flagged }
    var ownReputation: OwnReputation {
        if isKnownAttacker || isKnownAbuser || isThreat { return .flagged }
        if isSuspicious || threatLevel == "medium" || threatLevel == "high"
            || (riskScore ?? 0) >= 40 {
            return .mixed
        }
        return .clean
    }
}

extension GeoInfo {
    /// Lenient parse from the endpoint's `data` object — every field is
    /// optional/nullable server-side, so we never hard-require one.
    init(ip: String, data d: [String: Any]) {
        func str(_ k: String) -> String? {
            guard let v = d[k] as? String, !v.isEmpty else { return nil }
            return v
        }
        // String fallbacks matter for the threat flags: if the server ever
        // stringifies a value ("true"/"70"), failing to parse it would silently
        // mark a flagged host as clean. Fail safe by reading strings too.
        func bool(_ k: String) -> Bool {
            if let b = d[k] as? Bool { return b }
            if let n = d[k] as? NSNumber { return n.boolValue }
            if let s = (d[k] as? String)?.lowercased() { return s == "true" || s == "1" || s == "yes" }
            return false
        }
        func dbl(_ k: String) -> Double? {
            if let v = d[k] as? Double { return v }
            if let n = d[k] as? NSNumber { return n.doubleValue }
            if let s = d[k] as? String { return Double(s) }
            return nil
        }
        func int(_ k: String) -> Int? {
            if let v = d[k] as? Int { return v }
            if let n = d[k] as? NSNumber { return n.intValue }
            if let s = d[k] as? String { return Int(s) ?? Double(s).map(Int.init) }
            return nil
        }
        self.ip = ip
        countryCode = str("country_code")
        countryName = str("country_name")
        region = str("region")
        city = str("city")
        latitude = dbl("latitude")
        longitude = dbl("longitude")
        timezone = str("timezone")
        asn = str("asn")
        asnOrg = str("asn_org")
        isp = str("isp")
        connectionType = str("connection_type")
        isTor = bool("is_tor")
        isVPN = bool("is_vpn")
        isProxy = bool("is_proxy")
        isCloud = bool("is_cloud")
        isDatacenter = bool("is_datacenter")
        isMobile = bool("is_mobile")
        isKnownAttacker = bool("is_known_attacker")
        isKnownAbuser = bool("is_known_abuser")
        isThreat = bool("is_threat")
        isSuspicious = bool("is_suspicious")
        threatLevel = str("threat_level")
        riskScore = int("risk_score")
        expiresAt = int("expires_at").map { Date(timeIntervalSince1970: TimeInterval($0)) }
    }
}

/// Caches and fetches `GeoInfo` for remote IPs. An actor so the cache is
/// race-free off the main thread. Network concurrency is bounded by the
/// session's `httpMaximumConnectionsPerHost`, so the model can request many
/// IPs at once without hammering mojoverify; identical in-flight requests are
/// coalesced. An address that fails isn't retried for a few minutes, and when
/// the service itself keeps refusing, `ServiceBackoff` stops asking altogether.
actor GeoIPClient {
    static let shared = GeoIPClient()

    private let send: LookupTransport.Send
    private let apiKey: @Sendable () -> String
    private let endpoint = "https://api.mojoverify.com/api/system/geoip/lookup"
    private var cache: [String: GeoInfo] = [:]
    private var negativeUntil: [String: Date] = [:]
    private var inFlight: [String: Task<Result<GeoInfo, LookupError>, Never>] = [:]
    private let negativeCooldown: TimeInterval = 300
    private var backoff = ServiceBackoff()
    private var log: ServiceLog
    private var database: Database?

    /// Why lookups are failing right now, nil while they work. For screens that
    /// want to say so instead of waiting forever.
    private(set) var currentProblem: LookupError?

    init(send: LookupTransport.Send? = nil,
         apiKey: @escaping @Sendable () -> String = { Secrets.mojoverifyAPIKey },
         log: ServiceLog = ServiceLog(name: "MojoVerify address lookups")) {
        self.apiKey = apiKey
        self.log = log
        if let send {
            self.send = send
        } else {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.timeoutIntervalForRequest = 6
            cfg.timeoutIntervalForResource = 12
            cfg.httpMaximumConnectionsPerHost = 4
            cfg.waitsForConnectivity = false
            let session = URLSession(configuration: cfg)
            self.send = { try await session.data(for: $0) }
        }
    }

    /// Wire in the SQLite cache (call once at launch). Preloads every non-expired
    /// cached lookup into memory so the map is instant on reopen and we never
    /// re-hit the API for an IP we already resolved.
    func configure(database: Database) {
        self.database = database
        guard let rows = try? database.geoipLoadAll() else { return }
        for (ip, payload) in rows {
            if let data = payload.data(using: .utf8),
               let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                cache[ip] = GeoInfo(ip: ip, data: d)
            }
        }
    }

    /// Synchronous cache peek (no network) — for painting rows we already know.
    func cached(_ ip: String) -> GeoInfo? { cache[ip] }

    /// `result(for:)` for callers that only care whether there's an answer.
    func lookup(_ ip: String) async -> GeoInfo? {
        try? await result(for: ip).get()
    }

    /// Returns the cached result, an in-flight one, or performs the lookup.
    /// `userInitiated` means someone typed this address and is waiting: it always
    /// gets a real attempt, even while background lookups are on hold.
    func result(for ip: String, userInitiated: Bool = false, now: Date = Date()) async -> Result<GeoInfo, LookupError> {
        // Defense in depth: the egress chokepoint enforces the privacy invariant
        // itself, so no caller can ever send a private/LAN IP off the Mac even
        // if it forgets to filter.
        guard IPClass.isPublic(ip) else { return .failure(.notPublic) }
        if let hit = cache[ip] { return .success(hit) }
        if let existing = inFlight[ip] { return await existing.value }

        let key = apiKey()
        guard !key.isEmpty else {
            finish(.noKey)
            return .failure(.noKey)
        }
        if !userInitiated {
            if let until = negativeUntil[ip], until > now { return .failure(.onHold) }
            guard backoff.admit(at: now) else { return .failure(.onHold) }
        }

        // Fetch and persist inside one task. Database is thread-safe (@unchecked
        // Sendable, serialized handle), so writing the cache off-actor is fine.
        let db = database
        let task = Task<Result<GeoInfo, LookupError>, Never> { [send, endpoint] in
            guard let request = Self.request(ip: ip, key: key, endpoint: endpoint) else { return .failure(.badResponse) }
            return await LookupTransport.fetch(request, via: send).map { payload in
                let info = GeoInfo(ip: ip, data: LookupTransport.object(payload))
                let expires = info.expiresAt ?? Date().addingTimeInterval(30 * 86_400)
                try? db?.geoipPut(ip: ip, payload: String(decoding: payload, as: UTF8.self), expires: expires)
                return info
            }
        }
        inFlight[ip] = task
        let result = await task.value
        inFlight[ip] = nil

        switch result {
        case .success(let info):
            cache[ip] = info
            negativeUntil[ip] = nil
            backoff.succeeded()
            finish(nil)
        case .failure(let error):
            negativeUntil = negativeUntil.filter { $0.value > now }
            negativeUntil[ip] = now.addingTimeInterval(negativeCooldown)
            backoff.failed(error, at: now)
            finish(error)
        }
        return result
    }

    private func finish(_ error: LookupError?) {
        currentProblem = error
        log.note(error)
    }

    private static func request(ip: String, key: String, endpoint: String) -> URLRequest? {
        guard var comps = URLComponents(string: endpoint) else { return nil }
        comps.queryItems = [URLQueryItem(name: "ip", value: ip)]
        guard let url = comps.url else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 6
        req.setValue("apikey \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("MojoPulse", forHTTPHeaderField: "User-Agent")
        return req
    }
}
