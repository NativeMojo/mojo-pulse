import Foundation
import Testing
@testable import MojoPulse

/// How many places in use a copy of this Mac's data can name without asking:
/// PULSE_COPY=/path/pulse.sqlite3 PULSE_NET=/path/network.sqlite3 swift test --skip-build --filter GeoLiveCheck
@Suite(.enabled(if: ProcessInfo.processInfo.environment["PULSE_NET"] != nil)) struct GeoLiveCheck {
    @Test func savedAnswersAreFound() async throws {
        let e = ProcessInfo.processInfo.environment, db = try Database.open(at: URL(fileURLWithPath: e["PULSE_COPY"]!)), ips = Shell.run("/usr/bin/sqlite3", ["-readonly", e["PULSE_NET"]!, e["PULSE_SQL"]!], timeout: 10)!.split(separator: "\n").map(String.init).filter(IPClass.isPublic)
        let c = GeoIPClient(send: { _ in throw URLError(.notConnectedToInternet) }, apiKey: { "" }); await c.configure(database: db)
        let t = Date(), known = await c.cached(ips), ms = Date().timeIntervalSince(t) * 1000
        print("LIVE addresses", ips.count, "saved", known.count, "due to be asked again", await c.outdated(ips).count, "in \(Int(ms)) ms")
        print("LIVE countries", Dictionary(grouping: known.values) { $0.countryCode ?? "none" }.mapValues(\.count).sorted { $0.value > $1.value }.map { "\($0.key) \($0.value)" })
    }
}
