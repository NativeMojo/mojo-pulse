import Foundation
import Network

/// Every kept test, and what each one says next to the others on its network.
struct TestBook {
    let all: [SpeedTestResult]
    /// Newest first.
    init(_ all: [SpeedTestResult]) { self.all = all.sorted { $0.at > $1.at } }

    func on(_ network: String) -> [SpeedTestResult] { all.filter { $0.network == network } }

    /// What is usual on a network, from the tests given. Two tests make a usual.
    static func usual(_ tests: [SpeedTestResult]) -> (down: Double?, up: Double?, best: Double?, rate: Double?) {
        let clean = tests.filter { $0.facts.map { !NetDoctor.diagnose($0).all.contains(.busyMac) } ?? true }
        func middle(_ k: KeyPath<SpeedTestResult, Double?>) -> Double? { let v = clean.prefix(10).compactMap { $0[keyPath: k] }.sorted(); return v.count < 2 ? nil : v.count % 2 == 1 ? v[v.count / 2] : (v[v.count / 2 - 1] + v[v.count / 2]) / 2 }
        return (middle(\.downMbps), middle(\.upMbps), clean.compactMap(\.downMbps).max(), clean.compactMap { $0.facts?.link.rate }.max())
    }

    /// What a test found. One from before Pulse kept all its facts is judged by
    /// today's rules from the numbers it did keep.
    func facts(_ r: SpeedTestResult) -> TestFacts {
        if let f = r.facts { return f }
        let usual = Self.usual(on(r.network).filter { $0.at < r.at })
        var f = TestFacts(wifi: r.interfaceKind == "Wi-Fi")
        f.link.rssi = r.rssi; f.link.noise = r.noise; f.link.channel = r.channel.flatMap { Self.numbers($0).first }; f.link.width = r.channel.flatMap { Self.numbers($0).dropFirst().first }
        // 2.4 GHz has channels 1 to 14. 6 GHz has those numbers too, but almost never with so narrow a channel.
        if let c = f.link.channel { f.link.band = c > 14 ? .five : (f.link.width ?? 20) <= 40 ? .two : .six }
        f.idle = StepDelay(router: r.gwIdleMs, provider: r.ispIdleMs, internet: r.inetIdleMs); f.down = StepDelay(router: r.gwLoadedDownMs, provider: r.ispLoadedDownMs, internet: r.inetLoadedDownMs); f.up = StepDelay(router: r.gwLoadedUpMs, provider: r.ispLoadedUpMs, internet: r.inetLoadedUpMs)
        // Those tests asked five times a second for about 24 seconds.
        func loss(_ p: Double?) -> Loss? { p.map { Loss(lost: Int(($0 / 100 * 117).rounded()), sent: 117) } }
        f.routerLoss = r.lossPctGateway.flatMap { $0 >= 99 ? nil : loss($0) }; f.internetLoss = r.lossPctInternet.flatMap { $0 >= 99 ? nil : loss($0) }
        f.downMbps = r.downMbps; f.upMbps = r.upMbps; f.usualDown = usual.down; f.usualUp = usual.up; f.bestDown = usual.best; f.resolver = r.resolverIP; f.dnsMs = r.dnsResolverMs; f.usedMB = r.dataUsedMB > 0 ? r.dataUsedMB : nil
        if r.downMbps == nil, r.upMbps == nil { f.block = .servers }
        return f
    }

    /// With the test before it, when this one shows that something was fixed.
    func story(_ r: SpeedTestResult) -> TestStory {
        let f = facts(r); guard !f.quick, let b = on(r.network).first(where: { $0.at < r.at }) else { return TestStory(f) }
        let was = facts(b); return TestStory(f, before: NetDoctor.helped(f, before: was, apart: r.at.timeIntervalSince(b.at)) ? was : nil)
    }

    private static func numbers(_ s: String) -> [Int] { s.split { !$0.isNumber }.compactMap { Int($0) } }
}

/// Whether a network lets requests through, or answers with a page of its own.
/// Asks the same address macOS itself uses for this.
enum SignInCheck {
    enum Answer: Equatable, Sendable { case open, page, nothing }

    static func judge(_ reply: String) -> Answer {
        guard reply.hasPrefix("HTTP/") else { return .nothing }
        let code = reply.split(separator: " ").dropFirst().first.flatMap { Int($0.prefix(3)) } ?? 0
        if (200..<300).contains(code) { return reply.contains("Success") ? .open : .page }
        return (300..<400).contains(code) || code == 511 ? .page : .nothing
    }

    static func ask() async -> Answer {
        await withCheckedContinuation { done in
            // A plain connection: an app may not load an unencrypted page, and an encrypted one can't be answered by the network.
            let c = NWConnection(host: "captive.apple.com", port: 80, using: .tcp), once = Once(), q = DispatchQueue(label: "pulse.signin")
            let end: @Sendable (Answer) -> Void = { a in if once.first() { c.cancel(); done.resume(returning: a) } }
            let got = Reply()
            @Sendable func read() {
                c.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { d, _, over, error in
                    if let d { got.add(d) }
                    let t = got.text
                    if over || error != nil || t.contains("</HTML>") || t.contains("</html>") || t.count > 60_000 { end(judge(t)) } else { read() }
                }
            }
            c.stateUpdateHandler = { s in
                switch s {
                case .ready: c.send(content: Data("GET /hotspot-detect.html HTTP/1.0\r\nHost: captive.apple.com\r\nConnection: close\r\n\r\n".utf8), completion: .contentProcessed { _ in }); read()
                case .failed, .cancelled: end(.nothing)
                default: break
                }
            }
            c.start(queue: q)
            q.asyncAfter(deadline: .now() + 4) { end(judge(got.text)) }
        }
    }

    private final class Once: @unchecked Sendable { private let lock = NSLock(); private var done = false; func first() -> Bool { lock.withLock { defer { done = true }; return !done } } }
    private final class Reply: @unchecked Sendable { private let lock = NSLock(); private var data = Data(); func add(_ d: Data) { lock.withLock { data.append(d) } }; var text: String { lock.withLock { String(decoding: data, as: UTF8.self) } } }
}

/// Speeds in words, and the readings of a running test as a chart.
enum SpeedReading {
    static func speed(_ mbps: Double) -> (value: String, unit: String) {
        mbps >= 1000 ? (String(format: "%.2f", mbps / 1000), "Gbps") : mbps >= 10 ? (String(format: "%.0f", mbps), "Mbps") : (String(format: "%.1f", mbps), "Mbps")
    }
    static func text(_ mbps: Double?) -> String { mbps.map { let v = speed($0); return "\(v.value.hasSuffix(".0") ? String(v.value.dropLast(2)) : v.value) \(v.unit)" } ?? "Not measured" }

    /// The step's readings, half a second at a time, placed on its full length.
    static func line(_ points: [ThroughputPoint], from start: Double?, seconds: Double = 10) -> [Double?] {
        guard let start = start ?? points.first?.t else { return [] }
        var sums = [Double](repeating: 0, count: 21), hits = [Int](repeating: 0, count: 21)
        for p in points { let i = Int(((p.t - start) / seconds * 20).rounded()); if i >= 0, i <= 20 { sums[i] += p.mbps; hits[i] += 1 } }
        return zip(sums, hits).map { $1 > 0 ? $0 / Double($1) : nil }
    }
    /// A number that can be read while it changes: the last second, averaged.
    static func recent(_ points: [ThroughputPoint]) -> Double? { let v = points.suffix(10).map(\.mbps); return v.isEmpty ? nil : v.reduce(0, +) / Double(v.count) }
}
