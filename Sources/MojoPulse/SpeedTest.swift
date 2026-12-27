import Foundation

/// The network test. The number is not the point: a run fills the line while it
/// watches every step on the way, so it can say where things get stuck and what
/// to try. `NetDoctor` does the judging; this only measures.
///
///   1. link      what this Mac is on, and who shares the air
///   2. path      the router, the provider's first step, and whether the test's
///                servers can be reached at all
///   3. idle      how quickly each step answers when nothing is busy, and names
///   4. download  fills the line one way while the steps keep being asked
///   5. upload    and the other way
///
/// A quick check stops after 3 and moves almost nothing. Speeds are measured
/// against Apple's servers, the same ones macOS's own `networkquality` uses,
/// or Cloudflare's when Apple's do not answer.

// MARK: - Result

struct SpeedTestResult: Codable, Sendable, Identifiable {
    let id: UUID
    let at: Date

    // Link
    let interfaceKind: String        // "Wi-Fi" / "Ethernet" / "Other"
    let interfaceName: String?
    let ssid: String?
    let rssi: Int?
    let noise: Int?
    let txRateMbps: Double?
    let channel: String?

    // Identity / route
    let publicIP: String?
    let colo: String?                // Cloudflare PoP we measured against
    let isp: String?
    let gatewayIP: String?
    let ispHopIP: String?

    // Throughput
    let downMbps: Double?
    let upMbps: Double?
    let ttfbMs: Double?
    let dataUsedMB: Double

    // Latency (medians, ms) per segment
    let inetIdleMs: Double?
    let inetLoadedDownMs: Double?
    let inetLoadedUpMs: Double?
    let gwIdleMs: Double?
    let gwLoadedDownMs: Double?
    let gwLoadedUpMs: Double?
    let ispIdleMs: Double?
    let ispLoadedDownMs: Double?
    let ispLoadedUpMs: Double?

    // Quality
    let jitterMs: Double?            // loaded, internet anchor
    let lossPctGateway: Double?
    let lossPctInternet: Double?
    let rpm: Int?                    // ≈ responsiveness under load (60000 / loaded RTT)
    let gradeDown: String?           // bufferbloat letter grade
    let gradeUp: String?

    // DNS
    let resolverIP: String?
    let dnsResolverMs: Double?
    let dnsFullMs: Double?

    // Verdict
    let verdictStatus: String        // healthy / degraded / problem
    let culprit: String              // none / wifi / router / isp / internet / dns
    let headline: String
    let findings: [SpeedTestFinding]

    let usualDownMbps: Double?       // what was usual when it ran
    let loadProvider: String?        // "Apple · uslax1" / nil = Cloudflare
    /// Everything the test found, for judging it. Missing in tests from before
    /// Pulse kept it.
    var facts: TestFacts?
}

struct SpeedTestFinding: Codable, Sendable, Identifiable, Hashable {
    enum Grade: String, Codable, Sendable { case ok, warn, bad }
    let grade: Grade
    let text: String
    var id: String { text }
}

extension SpeedTestResult {
    /// The network it ran on, under the same name the rest of Pulse uses.
    var network: String { interfaceKind == "Wi-Fi" ? ssid ?? "wifi" : "ethernet" }
    var networkName: String { interfaceKind == "Wi-Fi" ? ssid ?? "Wi-Fi" : "Ethernet" }
}

// MARK: - Live state

enum SpeedTestPhase: Equatable, Sendable {
    case idle, link, path, baseline, download, upload, done
    var isRunning: Bool { self != .idle && self != .done }
}

enum PathSegment: String, Codable, Sendable, CaseIterable { case gateway, ispEdge, internet, second }

/// One answer, or its absence, and when it was asked for.
struct RTTPoint: Sendable { let t: Double, ms: Double?, segment: PathSegment, phase: SpeedTestPhase }
struct ThroughputPoint: Sendable { let t: Double, mbps: Double }

// MARK: - Counting bytes

/// Counts payload bytes across all in-flight streams. Download bytes arrive in
/// `didReceive`, upload progress in `didSendBodyData`; the engine's 10 Hz
/// sampler reads the totals and differentiates. Lock-guarded — session
/// callbacks land on URLSession's own queue.
private final class ThroughputMeter: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var received: Int64 = 0
    private var sent: Int64 = 0
    /// Keyed by object identity, NOT taskIdentifier — identifiers are only
    /// unique within one session, and with one session per stream every
    /// phase's tasks collide on the same small integers (which cross-wired
    /// their progress baselines and zeroed the upload numbers).
    private var lastSentByTask: [ObjectIdentifier: Int64] = [:]
    private var firstByteAtMs: Double?
    private var badStatus: Int?

    /// A stream finished (any reason). The engine respawns it — in the same
    /// session, so the warm connection is reused — if the phase is still live.
    var onTaskFinished: (@Sendable (URLSessionTask) -> Void)?

    var totalReceived: Int64 { lock.withLock { received } }
    var totalSent: Int64 { lock.withLock { sent } }
    var firstByteMs: Double? { lock.withLock { firstByteAtMs } }
    var lastBadStatus: Int? { lock.withLock { badStatus } }

    func resetTTFB() { lock.withLock { firstByteAtMs = nil } }
    /// Called between phases so an HTTP status left by the download can't be
    /// misattributed to the upload (and vice versa).
    func resetStatus() { lock.withLock { badStatus = nil } }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            lock.withLock { badStatus = http.statusCode }
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.withLock {
            if firstByteAtMs == nil { firstByteAtMs = ICMPPacket.monotonicMs() }
            received += Int64(data.count)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didSendBodyData bytesSent: Int64, totalBytesSent: Int64,
                    totalBytesExpectedToSend: Int64) {
        lock.withLock {
            let key = ObjectIdentifier(task)
            let prior = lastSentByTask[key] ?? 0
            sent += totalBytesSent - prior
            lastSentByTask[key] = totalBytesSent
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        _ = lock.withLock { lastSentByTask.removeValue(forKey: ObjectIdentifier(task)) }
        onTaskFinished?(task)
    }
}

// MARK: - Engine

@MainActor final class SpeedTestEngine: ObservableObject {
    @Published private(set) var phase: SpeedTestPhase = .idle
    /// What a running test knows so far, a few times a second.
    @Published private(set) var live = TestRun()
    @Published private(set) var router: String?
    /// The last test or quick check since Pulse opened. Quick checks are not kept.
    @Published private(set) var result: SpeedTestResult?
    @Published private(set) var history: [SpeedTestResult] = []

    /// A finished test is in the event log.
    var onJournal: (() -> Void)?
    /// What other apps use right now, in Mbps, and the switch for watching closely.
    var appUse: () -> [(name: String, mbps: Double)] = { [] }
    var watchApps: (Bool) -> Void = { _ in }
    var providerName: () -> String? = { nil }
    var vpnName: () async -> String? = { nil }

    private let database: Database?, wifi: WiFiCollector
    private var runTask: Task<Void, Never>?, ticker: Task<Void, Never>?, runStart = Date(), stageStart = 0.0
    private var pingers: [PathSegment: ICMPPinger] = [:]
    private var points: [RTTPoint] = [], downSeries: [ThroughputPoint] = [], upSeries: [ThroughputPoint] = [], link: String?
    private var links: [(phase: SpeedTestPhase, t: Double, link: AirLink)] = [], apps: [[String: Double]] = []

    /// One URLSession per load stream. Requests inside a single session
    /// coalesce onto ONE HTTP/2 connection — 8 "streams" become 1 TCP flow,
    /// and when that flow stalls everything reads zero (observed live).
    /// Separate sessions = real parallel connections, the way every
    /// commercial speed test measures.
    private var loadSessions: [URLSession] = []

    private func addLoadSession(delegate: URLSessionDataDelegate, config: URLSessionConfiguration) -> URLSession {
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        loadSessions.append(session)
        return session
    }

    private func teardownSessions() {
        for session in loadSessions { session.invalidateAndCancel() }
        loadSessions = []
    }

    static let idleSeconds = 4.0, loadSeconds = 10.0
    private static let downloadStreams = 8, uploadStreams = 6, maxStreams = 16
    /// Two places that answer from nearly everywhere. Both have to agree before
    /// anything is called lost.
    private static let anchor = "1.1.1.1", secondAnchor = "8.8.8.8"

    /// Where the load phases point. Apple's mensura — the same infrastructure
    /// the system `networkquality` tool tests against — is primary: it exists
    /// exactly for this, needs no key, and serves one huge object per
    /// connection so a full test is a handful of requests. Cloudflare's
    /// speed endpoints are the fallback; they rate-limit bursty request
    /// patterns (observed live: HTTP 429 after chunked runs), and 403 any
    /// single request over ~90 MB — hence the 50 MB chunks.
    struct LoadProvider: Sendable {
        let name: String
        let downloadURL: URL
        let uploadURL: URL
        let canaryDownloadURL: URL
        let edge: String?
    }

    private static let cloudflareProvider = LoadProvider(
        name: "Cloudflare",
        downloadURL: URL(string: "https://speed.cloudflare.com/__down?bytes=50000000")!,
        uploadURL: URL(string: "https://speed.cloudflare.com/__up")!,
        canaryDownloadURL: URL(string: "https://speed.cloudflare.com/__down?bytes=100000")!,
        edge: nil)

    private var provider = SpeedTestEngine.cloudflareProvider

    /// Servers that answer and let data through, or nil when something is in the way.
    private static func selectProvider() async -> LoadProvider? {
        if let apple = await fetchMensuraConfig(), await canaryOK(apple) { return apple }
        return await canaryOK(cloudflareProvider) ? cloudflareProvider : nil
    }

    /// 100 KB down + 200 KB up against the chosen provider before committing
    /// the load phases to it. Catches rate-limiting (429), refused uploads,
    /// and dead endpoints in about a second — instead of a 10 s phase
    /// discovering it and a "—" where a number should be.
    private static func canaryOK(_ provider: LoadProvider) async -> Bool {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        var down = URLRequest(url: provider.canaryDownloadURL)
        down.timeoutInterval = 6
        guard let (_, downResp) = try? await session.data(for: down),
              let downHTTP = downResp as? HTTPURLResponse,
              (200..<300).contains(downHTTP.statusCode) else { return false }
        var up = URLRequest(url: provider.uploadURL)
        up.timeoutInterval = 6
        up.httpMethod = "POST"
        up.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        guard let (_, upResp) = try? await session.upload(for: up, from: Data(count: 200_000)),
              let upHTTP = upResp as? HTTPURLResponse,
              (200..<300).contains(upHTTP.statusCode) else { return false }
        return true
    }

    private static func fetchMensuraConfig() async -> LoadProvider? {
        guard let url = URL(string: "https://mensura.cdn-apple.com/api/v1/gm/config") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 4
        guard let (data, response) = try? await URLSession.shared.data(for: req),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let urls = obj["urls"] as? [String: Any],
              let downStr = urls["large_https_download_url"] as? String,
              let upStr = urls["https_upload_url"] as? String,
              let down = URL(string: downStr), let up = URL(string: upStr) else { return nil }
        // "uslax1-edge-fx-036.aaplimg.com" → "uslax1"
        let edge = (obj["test_endpoint"] as? String)?.split(separator: "-").first.map(String.init)
        let small = (urls["small_https_download_url"] as? String).flatMap(URL.init(string:)) ?? down
        return LoadProvider(name: "Apple", downloadURL: down, uploadURL: up,
                            canaryDownloadURL: small, edge: edge)
    }

    init(database: Database?, wifi: WiFiCollector) {
        self.database = database; self.wifi = wifi
        if let database { history = (try? database.fetchSpeedTests(limit: 200)) ?? [] }
    }

    // MARK: Control

    func run(quick: Bool = false) {
        guard !phase.isRunning else { return }
        points = []; downSeries = []; upSeries = []; links = []; apps = []; router = nil
        if wifi.current == .initial { wifi.sample() }
        runStart = Date(); stageStart = 0; live = TestRun(quick: quick, wifi: wifi.current.onWiFi)
        phase = .link; if !quick { watchApps(true) }
        ticker = Task { [weak self] in while !Task.isCancelled { self?.tick(); try? await Task.sleep(for: .milliseconds(300)) } }
        runTask = Task { [weak self] in await self?.execute(quick: quick) }
    }

    func cancel() { runTask?.cancel() }

    /// The window closed: stop at once.
    func cancelAndReset() { cancel(); if phase.isRunning { finish(nil) } }

    private func finish(_ r: SpeedTestResult?) {
        guard phase.isRunning else { return }
        ticker?.cancel(); ticker = nil; stopPingers(); teardownSessions(); runTask = nil
        if !live.quick { watchApps(false) }
        if let r { result = r }
        phase = r == nil ? .idle : .done
    }

    private func enter(_ p: SpeedTestPhase) { phase = p; stageStart = elapsed(); tick() }
    private func elapsed() -> Double { Date().timeIntervalSince(runStart) }

    // MARK: What the page shows meanwhile

    /// About how long each part takes.
    static func length(_ s: TestRun.Stage, quick: Bool) -> Double {
        switch s { case .link: 0.5; case .path: 3; case .idle: idleSeconds + 0.5; case .download, .upload: quick ? 0 : loadSeconds + 0.5 }
    }
    static func left(_ s: TestRun.Stage, for seconds: Double, quick: Bool) -> (seconds: Int, progress: Double) {
        let all: [TestRun.Stage] = [.link, .path, .idle, .download, .upload], whole = all.reduce(0) { $0 + length($1, quick: quick) }
        let left = max(0, length(s, quick: quick) - seconds) + all.filter { $0 > s }.reduce(0) { $0 + length($1, quick: quick) }
        return (Int(left.rounded()), 1 - left / whole)
    }

    private var stage: TestRun.Stage { switch phase { case .path: .path; case .baseline: .idle; case .download: .download; case .upload: .upload; default: .link } }

    private func tick() {
        guard phase.isRunning else { return }
        var l = live; l.stage = stage
        let t = Self.left(l.stage, for: elapsed() - stageStart, quick: l.quick); l.secondsLeft = t.seconds; l.progress = max(l.progress, t.progress)
        if l.wifi, let a = AirReader.link() { links.append((phase, elapsed(), a)); l.link = a }
        func now(_ s: PathSegment) -> Double? { Self.median(points.suffix(90).filter { $0.segment == s && $0.phase == phase }.suffix(10).compactMap(\.ms)) }
        if phase == .baseline || phase == .download || phase == .upload { l.now = StepDelay(router: now(.gateway) ?? l.now.router, provider: now(.ispEdge) ?? l.now.provider, internet: now(.internet) ?? now(.second) ?? l.now.internet) }
        if phase == .download { l.down = SpeedReading.recent(downSeries); l.line = SpeedReading.line(downSeries, from: nil) }
        if phase == .upload { l.up = SpeedReading.recent(upSeries); l.line = SpeedReading.line(upSeries, from: stageStart) }
        if l != live { live = l }
        if !l.quick, phase != .link, phase != .path { let use = appUse(); apps.append(Dictionary(use.map { ($0.name, $0.mbps) }, uniquingKeysWith: +)) }
    }

    // MARK: The run

    private func execute(quick: Bool) async {
        let id = runStart
        func stopped() -> Bool { Task.isCancelled || runStart != id }
        defer { if runStart == id { finish(nil) } }

        // 1. The link, and who else is in the air.
        let gateway = await GatewayFinder.defaultGateway()
        if stopped() { return }
        // The link the router is on decides, not whether Wi-Fi happens to be on too.
        if let g = gateway, let w = wifi.current.interfaceName { live.wifi = g.interface == w && wifi.current.hasWiFiLink }
        let wireless = live.wifi, air = wireless ? await AirReader.read() : nil; link = gateway?.interface
        if stopped() { return }
        router = gateway?.ip
        if let air { live.link = air.link; live.sharing = air.link.channel.flatMap { c in air.link.band.map { Air.sharing(c, air.link.width ?? 20, $0, air.others) } } }
        let cable = wireless ? nil : await Self.cable(gateway?.interface)
        live.cable = cable
        let past = TestBook(history).on(wireless ? wifi.current.ssid ?? "wifi" : "ethernet"), known = TestBook.usual(past)
        live.usualDown = known.down

        // 2. The way out, and whether anything stands in it.
        if stopped() { return }
        enter(.path)
        async let traced = ICMPTrace.discover(to: Self.anchor, maxHops: 5), asked = SignInCheck.ask(), servers = quick ? nil : Self.selectProvider()
        let (hops, web, found) = await (traced, asked, servers)
        if stopped() { return }
        let edge = Self.pickISPEdge(hops: hops, gatewayIP: gateway?.ip)

        // 3. When nothing is busy.
        enter(.baseline)
        startPingers(gateway: gateway?.ip, ispHop: edge?.ip)
        async let names = Self.names()
        try? await Task.sleep(for: .seconds(Self.idleSeconds))
        let (resolver, dns) = await names
        if stopped() { return }
        let main: PathSegment = Self.median(points.filter { $0.segment == .internet }.compactMap(\.ms)) == nil ? .second : .internet
        func delays(_ p: SpeedTestPhase, after: Double = 0) -> StepDelay {
            func m(_ s: PathSegment) -> Double? { Self.median(points.filter { $0.segment == s && $0.phase == p && $0.t >= after }.dropFirst(p == .baseline ? 1 : 0).compactMap(\.ms)) }
            return StepDelay(router: m(.gateway), provider: m(.ispEdge), internet: m(main))
        }
        var f = TestFacts(quick: quick, wifi: wireless)
        f.idle = delays(.baseline); f.dnsMs = dns; f.resolver = resolver
        live.idle = f.idle.internet; live.dnsMs = dns
        if let air { f.link = air.link; f.sharing = live.sharing; f.free = Air.free(air); f.faster = air.faster }
        f.bestRate = known.rate; f.cable = cable; f.vpn = wifi.current.vpnProtects; f.vpnName = f.vpn ? await vpnName() : nil
        f.usualDelay = usualDelay; f.usualDown = known.down; f.usualUp = known.up; f.bestDown = known.best
        f.block = Self.block(quick: quick, router: f.idle.router != nil, internet: f.idle.internet != nil, web: web, servers: found != nil)
        if stopped() { return }

        // 4 and 5. Both ways, as fast as it goes.
        if !quick, f.block == nil, let found {
            provider = found
            let meter = ThroughputMeter(), config = URLSessionConfiguration.ephemeral
            config.httpMaximumConnectionsPerHost = 2; config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData; config.timeoutIntervalForRequest = 15; config.waitsForConnectivity = false
            enter(.download)
            f.downMbps = await load(meter, config, .download); if stopped() { return }
            live.down = f.downMbps; let began = stageStart; f.down = f.downMbps == nil ? StepDelay() : delays(.download, after: began + 2)
            enter(.upload); meter.resetStatus()
            f.upMbps = await load(meter, config, .upload); if stopped() { return }
            f.up = f.upMbps == nil ? StepDelay() : delays(.upload, after: stageStart + 2)
            f.usedMB = Double(meter.totalReceived + meter.totalSent) / 1e6
            if f.downMbps == nil, f.upMbps == nil { f.block = .servers }
            let busy = links.filter { ($0.phase == .download || $0.phase == .upload) && $0.t >= began + 1.5 }.map(\.link)
            if !busy.isEmpty { f.link = Self.typical(busy, or: f.link) }
            f.others = Self.others(apps).mbps; f.otherApp = Self.others(apps).app
        }
        stopPingers()
        f.routerLoss = loss(.gateway)
        // The place that lost less: one of them having a bad day is not this network.
        f.internetLoss = [loss(.internet), loss(.second)].compactMap { $0 }.filter { $0.lost < $0.sent }.min { $0.percent < $1.percent } ?? (f.idle.internet == nil ? nil : loss(main))

        let story = TestStory(f), r = Self.result(f, story, at: runStart, wifi: wifi.current, gateway: gateway, hop: edge?.ip, isp: providerName(), server: provider.name == "Cloudflare" ? nil : [provider.name, provider.edge].compactMap { $0 }.joined(separator: " · "))
        finish(r)
        if !quick, f.block == nil { persist(r) }
    }

    /// Why there is nothing to measure, if so. Web pages getting through count as
    /// internet even where pings do not.
    static func block(quick: Bool, router: Bool, internet: Bool, web: SignInCheck.Answer, servers: Bool) -> TestFacts.Block? {
        if servers { return nil }
        if web == .page { return .signIn }
        if !internet, web == .nothing { return router ? .offline : .router }
        return quick ? nil : .servers
    }

    private var usualDelay: Double? {
        let key = live.wifi ? wifi.current.ssid ?? "wifi" : "ethernet"
        return database.flatMap { (try? $0.sentinelBaseline(network: key, metric: "rtt.inet")) ?? nil }.flatMap { $0.samples >= 30 ? $0.value : nil }
    }

    private static func names() async -> (String?, Double?) {
        let r = DNSProbe.systemResolvers().first { $0.contains(".") }; guard let r else { return (nil, nil) }
        return (r, await DNSProbe.resolverRTTMs(server: r))
    }
    private static func cable(_ interface: String?) async -> CableSpeed? { guard let interface else { return nil }; return await Task.detached { CableSpeed.read(interface) }.value }

    // MARK: Filling the line

    private func load(_ meter: ThroughputMeter, _ config: URLSessionConfiguration, _ way: SpeedTestPhase) async -> Double? {
        let down = way == .download, moved: @Sendable () -> Int64 = { down ? meter.totalReceived : meter.totalSent }
        func spawn(_ s: URLSession, _ i: Int) { down ? spawnDownloadStream(session: s, index: i) : spawnUploadStream(session: s, index: i) }
        meter.onTaskFinished = { [weak self, weak meter] task in
            let i = task.taskDescription.flatMap(Int.init)
            Task { @MainActor [weak self] in
                guard let self, self.phase == way, let i, i < self.loadSessions.count else { return }
                // A refused request ends at once. Asking again and again would only hammer the server.
                if let meter, meter.lastBadStatus != nil, moved() < 1_000_000 { return }
                down ? self.spawnDownloadStream(session: self.loadSessions[i], index: i) : self.spawnUploadStream(session: self.loadSessions[i], index: i)
            }
        }
        func add(_ n: Int) { for _ in 0..<n { let s = addLoadSession(delegate: meter, config: config); spawn(s, loadSessions.count - 1) } }
        add(down ? Self.downloadStreams : Self.uploadStreams)
        var samples: [Double] = [], last = moved(), at = ICMPPacket.monotonicMs(), wire = link.flatMap(GatewayFinder.sent)
        for step in 0..<Int(Self.loadSeconds * 10) {
            try? await Task.sleep(for: .milliseconds(100)); if Task.isCancelled { break }
            let bytes = moved(), t = ICMPPacket.monotonicMs(), mbps = Double(bytes - last) * 8 / max(0.02, (t - at) / 1000) / 1e6
            let gap = max(0.02, (t - at) / 1000); last = bytes; at = t; samples.append(mbps)
            if down { downSeries.append(ThroughputPoint(t: elapsed(), mbps: mbps)) }
            // An upload counts as sent once it is in this Mac's own buffers, seconds early.
            // While it runs, show what really leaves, less the 5% that is addressing.
            else if let a = wire, let b = link.flatMap(GatewayFinder.sent) { wire = b; upSeries.append(ThroughputPoint(t: elapsed(), mbps: Double(b &- a) * 8 / gap / 1e6 * 0.95)) }
            else if step >= 15 { upSeries.append(ThroughputPoint(t: elapsed(), mbps: mbps)) }
            // Still climbing after four seconds means more connections are needed to fill it.
            if step == 39, samples.count >= 40 {
                let recent = samples[30..<40].reduce(0, +), prior = samples[20..<30].reduce(0, +)
                if prior > 10, recent > prior * 1.12 { add(down ? Self.maxStreams - Self.downloadStreams : 4) }
            }
        }
        meter.onTaskFinished = nil
        // Ends everything at once, so nothing of this step runs into the next.
        teardownSessions()
        return Self.stableRate(samples)
    }

    private func spawnDownloadStream(session: URLSession, index: Int) {
        var req = URLRequest(url: provider.downloadURL)
        req.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        let task = session.dataTask(with: req)
        task.taskDescription = String(index)   // routes the respawn back to this session
        task.resume()
    }

    private static let uploadBody: Data = {
        var data = Data(count: 16 * 1_048_576)
        data.withUnsafeMutableBytes { raw in
            if let base = raw.baseAddress { arc4random_buf(base, raw.count) }
        }
        return data
    }()

    private func spawnUploadStream(session: URLSession, index: Int) {
        var req = URLRequest(url: provider.uploadURL)
        req.httpMethod = "POST"
        req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let task = session.uploadTask(with: req, from: Self.uploadBody)
        task.taskDescription = String(index)
        task.resume()
    }

    /// The number to report: the windowed MEAN over the stable back-stretch
    /// of the phase (TCP slow-start and the ramp live in the front stretch).
    /// Mean, not median: the 10 Hz deltas telescope back to (bytes at end −
    /// bytes at window start) ÷ time — the true cumulative rate — whereas a
    /// median is defeated by upload progress arriving in multi-MB bursts
    /// (didSendBodyData's cadence): most 100 ms ticks legitimately read zero
    /// with spikes between, and the median of that is zero even while ~100 MB
    /// genuinely moves. Verified against both providers at full concurrency.
    private static func stableRate(_ samples: [Double]) -> Double? {
        guard samples.count >= 20 else { return nil }
        let stable = Array(samples[(samples.count * 2 / 5)...])
        guard !stable.isEmpty else { return nil }
        let mean = stable.reduce(0, +) / Double(stable.count)
        return mean > 0.05 ? mean : nil
    }

    // MARK: Asking every step

    private func startPingers(gateway: String?, ispHop: String?) {
        var to: [(PathSegment, String, Int)] = [(.internet, Self.anchor, 125), (.second, Self.secondAnchor, 200)]
        if let gateway { to.append((.gateway, gateway, 125)) }
        if let ispHop { to.append((.ispEdge, ispHop, 200)) }
        for (segment, host, every) in to {
            guard let p = ICMPPinger(host: host) else { continue }
            pingers[segment] = p
            p.start(intervalMs: every) { [weak self] s in Task { @MainActor [weak self] in
                guard let self, self.phase.isRunning else { return }
                self.points.append(RTTPoint(t: self.elapsed(), ms: s.rttMs, segment: segment, phase: self.phase))
            } }
        }
    }
    private func stopPingers() { for p in pingers.values { p.stop() }; pingers = [:] }

    private func loss(_ s: PathSegment) -> Loss? {
        let p = points.filter { $0.segment == s }; guard p.count >= 10, p.contains(where: { $0.ms != nil }) else { return nil }
        return Loss(lost: p.filter { $0.ms == nil }.count, sent: p.count)
    }

    static func median(_ v: [Double]) -> Double? { let s = v.sorted(); return s.isEmpty ? nil : s[s.count / 2] }

    /// The link as it was for most of the time. Its speed is the upper half: macOS
    /// shows a lower one between bursts.
    static func typical(_ all: [AirLink], or other: AirLink) -> AirLink {
        var out = all.last ?? other
        out.rssi = median(all.compactMap { $0.rssi.map(Double.init) }).map { Int($0) } ?? other.rssi; out.noise = median(all.compactMap { $0.noise.map(Double.init) }).map { Int($0) } ?? other.noise
        let r = all.compactMap(\.rate).sorted(); out.rate = r.isEmpty ? other.rate : r[min(r.count - 1, r.count * 3 / 4)]
        return out
    }

    /// What the other apps used on average, and which one the most.
    static func others(_ all: [[String: Double]]) -> (mbps: Double?, app: String?) {
        guard !all.isEmpty else { return (nil, nil) }
        var sums: [String: Double] = [:]; for a in all { for (n, v) in a { sums[n, default: 0] += v } }
        let n = Double(all.count), top = sums.max { $0.value < $1.value }
        return (sums.values.reduce(0, +) / n, top.flatMap { $0.value / n >= 0.5 ? $0.key : nil })
    }

    // MARK: Keeping it

    static func result(_ f: TestFacts, _ story: TestStory, at: Date, wifi: WiFiSnapshot, gateway: (ip: String, interface: String)?, hop: String?, isp: String?, server: String?) -> SpeedTestResult {
        let bad = [.offline, .router].contains(f.block) || (f.busyDelay ?? 0) - (f.idle.internet ?? 0) >= NetDoctor.bad
        return SpeedTestResult(id: UUID(), at: at, interfaceKind: f.wifi ? "Wi-Fi" : "Ethernet", interfaceName: f.wifi ? wifi.interfaceName : gateway?.interface, ssid: f.wifi ? wifi.ssid : nil,
                               rssi: f.link.rssi, noise: f.link.noise, txRateMbps: f.link.rate, channel: f.link.channel.map { c in "ch \(c)\(f.link.width.map { " · \($0) MHz" } ?? "")" },
                               publicIP: nil, colo: nil, isp: isp, gatewayIP: gateway?.ip, ispHopIP: hop, downMbps: f.downMbps, upMbps: f.upMbps, ttfbMs: nil, dataUsedMB: f.usedMB ?? 0,
                               inetIdleMs: f.idle.internet, inetLoadedDownMs: f.down.internet, inetLoadedUpMs: f.up.internet, gwIdleMs: f.idle.router, gwLoadedDownMs: f.down.router, gwLoadedUpMs: f.up.router,
                               ispIdleMs: f.idle.provider, ispLoadedDownMs: f.down.provider, ispLoadedUpMs: f.up.provider, jitterMs: nil, lossPctGateway: f.routerLoss?.percent, lossPctInternet: f.internetLoss?.percent,
                               rpm: nil, gradeDown: nil, gradeUp: nil, resolverIP: f.resolver, dnsResolverMs: f.dnsMs, dnsFullMs: nil,
                               verdictStatus: story.found.problem == .none ? "healthy" : bad ? "problem" : "degraded", culprit: story.found.problem.rawValue, headline: story.head.title, findings: [], usualDownMbps: f.usualDown, loadProvider: server, facts: f)
    }

    private func persist(_ r: SpeedTestResult) {
        history.insert(r, at: 0); if history.count > 200 { history.removeLast(history.count - 200) }
        guard let database else { return }
        do { try database.insertSpeedTest(r) } catch { NSLog("MojoPulse: speed test persist failed: \(error)") }
        // A line in the event log. The user started this, so there is no alert.
        var context = ["headline": r.headline, "culprit": r.culprit]
        if let v = r.downMbps { context["down"] = String(format: "%.0f", v) }
        if let v = r.upMbps { context["up"] = String(format: "%.0f", v) }
        if let v = r.isp { context["detail"] = v }
        let i = Incident(category: .network, severity: .info, detectorID: "speedtest", templateKey: "network.speedtest", context: context, signature: "speedtest.\(r.id.uuidString)", startedAt: r.at, endedAt: Date())
        database.incidentStarted(i); database.incidentClosed(id: i.id, endedAt: Date()); onJournal?()
    }

    static func pickISPEdge(hops: [ICMPTrace.Hop], gatewayIP: String?)
        -> (ttl: Int, ip: String, rtt: Double?)? {
        // First answering hop past the gateway; prefer the first *public* one
        // (the true ISP edge), fall back to a carrier/CGNAT-side hop.
        let candidates = hops.filter { hop in
            guard let ip = hop.ip, !hop.reachedTarget, hop.ttl >= 2 else { return false }
            return ip != gatewayIP
        }
        if let publicHop = candidates.first(where: { !GatewayFinder.isPrivate($0.ip!) }) {
            return (publicHop.ttl, publicHop.ip!, publicHop.rttMs)
        }
        if let any = candidates.first {
            return (any.ttl, any.ip!, any.rttMs)
        }
        return nil
    }
}
