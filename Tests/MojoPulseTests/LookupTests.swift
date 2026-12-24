import Foundation
import Testing
@testable import MojoPulse

/// A stand-in for MojoVerify that answers with a fixed status and counts calls.
/// No test in this file touches the network or a real key.
private final class FakeService: @unchecked Sendable {
    private let lock = NSLock()
    private var _status: Int?
    private var _calls = 0
    private var _lines: [String] = []

    init(status: Int?) { _status = status }

    /// nil means "no answer at all".
    var status: Int? {
        get { lock.withLock { _status } }
        set { lock.withLock { _status = newValue } }
    }
    var calls: Int { lock.withLock { _calls } }
    var lines: [String] { lock.withLock { _lines } }

    var send: LookupTransport.Send {
        { request in
            let status = self.lock.withLock { self._calls += 1; return self._status }
            guard let status else { throw URLError(.notConnectedToInternet) }
            let body = status == 200 ? #"{"data":{"country_code":"US","city":"Springfield"}}"# : "{}"
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            return (Data(body.utf8), response)
        }
    }

    func log(_ name: String) -> ServiceLog {
        ServiceLog(name: name) { line in self.lock.withLock { self._lines.append(line) } }
    }

    func geo() -> GeoIPClient {
        GeoIPClient(send: send, apiKey: { "test-key" }, log: log("addresses"))
    }
}

@Suite struct LookupErrorTests {
    @Test func statusCodesMapToReasons() {
        #expect(LookupError(httpStatus: 200) == nil)
        #expect(LookupError(httpStatus: 401) == .notAuthorized)
        #expect(LookupError(httpStatus: 403) == .notAuthorized)
        #expect(LookupError(httpStatus: 404) == .notFound)
        #expect(LookupError(httpStatus: 429) == .rateLimited)
        #expect(LookupError(httpStatus: 503) == .server(503))
    }

    @Test func geoLookupsReportWhy() async {
        for (status, expected) in [(403, LookupError.notAuthorized), (404, .notFound), (500, .server(500))] {
            let result = await FakeService(status: status).geo().result(for: "8.8.8.8")
            #expect(result == .failure(expected))
        }
        let offline = await FakeService(status: nil).geo().result(for: "8.8.8.8")
        #expect(offline == .failure(.network))
    }

    @Test("A private address is refused before anything is sent")
    func privateAddresses() async {
        let service = FakeService(status: 200)
        let result = await service.geo().result(for: "192.168.1.10", userInitiated: true)
        #expect(result == .failure(.notPublic))
        #expect(service.calls == 0)
    }

    @Test func domainLookupsReportWhy() async {
        for (status, expected) in [(401, LookupError.notAuthorized), (404, .notFound), (502, .server(502))] {
            let service = FakeService(status: status)
            let client = DomainLookupClient(send: service.send, apiKey: { "test-key" }, log: service.log("domains"))
            guard case .failure(let error) = await client.lookup("example.com") else {
                Issue.record("expected a failure"); continue
            }
            #expect(error == expected)
        }
    }

    @Test func aBuildWithoutAKeyNeverCalls() async {
        let service = FakeService(status: 200)
        let client = GeoIPClient(send: service.send, apiKey: { "" }, log: service.log("addresses"))
        let result = await client.result(for: "8.8.8.8")
        #expect(result == .failure(.noKey))
        #expect(service.calls == 0)
    }
}

@Suite struct LookupBackoffTests {
    @Test("A refused key stops lookups for every address, not just the one that failed")
    func refusedKey() async {
        let service = FakeService(status: 401)
        let client = service.geo()
        for i in 1...50 { _ = await client.result(for: "8.8.8.\(i)", now: t0) }
        #expect(service.calls == 1)
    }

    @Test func recoversWithASingleTrial() async {
        let service = FakeService(status: 401)
        let client = service.geo()
        _ = await client.result(for: "8.8.8.1", now: t0)
        service.status = 200
        let held = await client.result(for: "8.8.8.2", now: t0 + 60)
        #expect(held == .failure(.onHold))
        let later = await client.result(for: "8.8.8.2", now: t0 + ServiceBackoff.firstPause + 1)
        #expect((try? later.get())?.countryCode == "US")
        let next = await client.result(for: "8.8.8.3", now: t0 + ServiceBackoff.firstPause + 2)
        #expect((try? next.get()) != nil)
    }

    @Test("An address someone typed is tried even while background lookups are on hold")
    func typedAddress() async {
        let service = FakeService(status: 401)
        let client = service.geo()
        _ = await client.result(for: "8.8.8.1", now: t0)
        service.status = 200
        let typed = await client.result(for: "8.8.8.1", userInitiated: true, now: t0 + 1)
        #expect((try? typed.get()) != nil)
    }

    @Test func oneMissingAddressDoesNotStopTheRest() {
        var backoff = ServiceBackoff()
        backoff.failed(.notFound, at: t0)
        let first = backoff.admit(at: t0)
        #expect(first)
        backoff.failed(.notFound, at: t0)
        backoff.failed(.notFound, at: t0)
        let afterThree = backoff.admit(at: t0 + 1)
        #expect(!afterThree)
    }

    @Test func waitsLongerEachTimeUpToALimit() {
        var backoff = ServiceBackoff()
        var now = t0
        var waits: [TimeInterval] = []
        for _ in 0..<10 {
            backoff.failed(.notAuthorized, at: now)
            let until = backoff.pausedUntil!
            waits.append(until.timeIntervalSince(now))
            now = until
            let probe = backoff.admit(at: now)
            let second = backoff.admit(at: now)
            #expect(probe)
            #expect(!second)
        }
        #expect(waits[0] == ServiceBackoff.firstPause)
        #expect(waits[1] == ServiceBackoff.firstPause * 2)
        #expect(waits.last == ServiceBackoff.longestPause)
    }

    @Test("A page full of new addresses stays under the limit and leaves room for the rest")
    func pace() async {
        let service = FakeService(status: 200), client = service.geo()
        for i in 1...60 { _ = await client.result(for: "8.8.8.\(i)", purpose: .page, now: t0) }
        #expect(service.calls == LookupPace.Purpose.page.most)
        for i in 1...60 { _ = await client.result(for: "8.8.4.\(i)", now: t0 + 1) }
        #expect(service.calls == LookupPace.Purpose.background.most)
        let typed = await client.result(for: "1.1.1.1", userInitiated: true, now: t0 + 2)
        #expect((try? typed.get()) != nil && service.calls < 30)
        let held = await client.result(for: "8.8.8.60", purpose: .page, now: t0 + 30), problem = await client.currentProblem
        #expect(held == .failure(.onHold) && problem == nil)
        let next = await client.result(for: "8.8.8.60", purpose: .page, now: t0 + LookupPace.window + 3)
        #expect((try? next.get()) != nil)
    }

    @Test("Too many requests: a short rest, and the address itself is not to blame")
    func tooMany() async {
        let service = FakeService(status: 429), client = service.geo()
        for i in 1...20 { _ = await client.result(for: "8.8.8.\(i)", now: t0) }
        #expect(service.calls == 1)
        service.status = 200
        let ready = await client.ready(["8.8.8.1"], now: t0 + 1); #expect(ready == ["8.8.8.1"])
        let later = await client.result(for: "8.8.8.1", now: t0 + ServiceBackoff.busyPause + 1)
        #expect((try? later.get()) != nil)
        let after = await client.result(for: "8.8.8.2", now: t0 + ServiceBackoff.busyPause + 2)
        #expect((try? after.get()) != nil)
    }

    @Test("A full minute doesn't use up the one trial after a pause")
    func paceDuringRecovery() async {
        let service = FakeService(status: 200), client = service.geo()
        for i in 1...24 { _ = await client.result(for: "8.8.8.\(i)", now: t0) }
        service.status = 401; _ = await client.result(for: "1.1.1.1", userInitiated: true, now: t0)
        service.status = nil
        let at = t0 + ServiceBackoff.firstPause + 1
        for i in 1...24 { _ = await client.result(for: "9.9.9.\(i)", userInitiated: true, now: at - 5) }
        service.status = 200
        let full = await client.result(for: "8.8.4.4", now: at); #expect(full == .failure(.onHold))
        let later = await client.result(for: "8.8.4.4", now: at + LookupPace.window); #expect((try? later.get()) != nil)
    }

    @Test("Addresses that just failed don't keep others waiting")
    func failedOnesStepAside() async {
        let service = FakeService(status: 404), client = service.geo()
        _ = await client.result(for: "8.8.8.1", now: t0)
        let soon = await client.ready(["8.8.8.1", "8.8.8.2"], now: t0 + 1), later = await client.ready(["8.8.8.1"], now: t0 + 301)
        #expect(soon == ["8.8.8.2"] && later == ["8.8.8.1"])
    }

    @Test("Being offline doesn't put lookups on hold")
    func offline() {
        var backoff = ServiceBackoff()
        for _ in 0..<10 { backoff.failed(.network, at: t0) }
        let admitted = backoff.admit(at: t0)
        #expect(admitted)
    }
}

@Suite struct LookupLogTests {
    @Test("One line per change of state, with no address and no key in it")
    func logging() async {
        let service = FakeService(status: 401)
        let client = service.geo()
        for i in 1...20 { _ = await client.result(for: "8.8.8.\(i)", now: t0) }
        #expect(service.lines.count == 1)
        service.status = 200
        _ = await client.result(for: "8.8.4.4", userInitiated: true, now: t0)
        _ = await client.result(for: "8.8.4.5", userInitiated: true, now: t0)
        #expect(service.lines.count == 2)
        for line in service.lines {
            #expect(!line.contains("8.8."))
            #expect(!line.contains("test-key"))
        }
    }

    @Test func aHealthyServiceLogsNothing() async {
        let service = FakeService(status: 200)
        _ = await service.geo().result(for: "8.8.8.8")
        #expect(service.lines.isEmpty)
    }
}

/// Addresses rarely move, so a saved answer beats asking, and beats no answer.
@Suite struct SavedPlaceTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000), day = 86_400.0
    private func saved(_ service: FakeService, daysPast: Double, city: String = "Shelbyville", country: String? = "DE") async throws -> (GeoIPClient, Database) {
        let db = try Database.open(at: FileManager.default.temporaryDirectory.appendingPathComponent("geo-\(UUID().uuidString).sqlite3"))
        try db.geoipPut(ip: "8.8.8.8", payload: #"{"city":"\#(city)"\#(country.map { #","country_code":"\#($0)""# } ?? "")}"#, expires: now.addingTimeInterval(-daysPast * day))
        let c = service.geo(); await c.configure(database: db); return (c, db)
    }

    @Test func screensUseASavedAnswerForSixMonthsWithoutAsking() async throws {
        let s = FakeService(status: 200), (c, _) = try await saved(s, daysPast: 89)
        #expect(await c.cached("8.8.8.8")?.city == "Shelbyville"); #expect(await c.outdated(["8.8.8.8"], now: now).isEmpty)
        #expect(try await c.result(for: "8.8.8.8", purpose: .page, now: now).get().city == "Shelbyville"); #expect(s.calls == 0)
    }
    @Test func afterThatTheyShowItAndAskAgain() async throws {
        let s = FakeService(status: 200), (c, db) = try await saved(s, daysPast: 91)
        #expect(await c.outdated(["8.8.8.8", "9.9.9.9"], now: now) == ["8.8.8.8"])
        #expect(try await c.result(for: "8.8.8.8", purpose: .page, now: now).get().city == "Shelbyville")
        #expect(await c.renew("8.8.8.8", now: now)?.city == "Springfield"); #expect(await c.cached("8.8.8.8")?.city == "Springfield"); #expect(await c.outdated(["8.8.8.8"], now: now).isEmpty)
        #expect(try db.geoipLoad("8.8.8.8")?.expires == now.addingTimeInterval(90 * day))
    }
    @Test func alertsAskAgainAfterThreeMonths() async throws {
        let s = FakeService(status: 200), (c, _) = try await saved(s, daysPast: 1)
        #expect(await c.recent("8.8.8.8", now: now) == nil)
        #expect(try await c.result(for: "8.8.8.8", now: now).get().city == "Springfield"); #expect(s.calls == 1)
        #expect(try await c.result(for: "8.8.8.8", now: now.addingTimeInterval(89 * day)).get().city == "Springfield"); #expect(s.calls == 1)
        #expect(await c.recent("8.8.8.8", now: now)?.city == "Springfield")
    }
    @Test func anOldAnswerIsKeptWhenAskingFails() async throws {
        let s = FakeService(status: 503), (c, _) = try await saved(s, daysPast: 400)
        #expect(try await c.result(for: "8.8.8.8", now: now).get().city == "Shelbyville"); #expect(s.calls == 1)
        #expect(await c.renew("8.8.8.8", now: now) == nil); #expect(await c.cached(["8.8.8.8", "9.9.9.9"]).keys.sorted() == ["8.8.8.8"])
    }
    @Test func anAnswerWithoutACountryIsAskedAgainWithinAWeek() async throws {
        let (c, _) = try await saved(FakeService(status: 200), daysPast: 1, country: nil); #expect(await c.outdated(["8.8.8.8"], now: now) == ["8.8.8.8"])
        #expect(SavedPlace.expires(GeoInfo(ip: "8.8.8.8", data: [:]), now: now) == now.addingTimeInterval(7 * day))
        #expect(SavedPlace.expires(GeoInfo(ip: "8.8.8.8", data: ["expires_at": 1_800_003_600]), now: now) == now.addingTimeInterval(3600))
        #expect(SavedPlace.expires(GeoInfo(ip: "8.8.8.8", data: ["country_code": "US", "expires_at": 1_800_003_600]), now: now) == now.addingTimeInterval(90 * day))
    }
}
