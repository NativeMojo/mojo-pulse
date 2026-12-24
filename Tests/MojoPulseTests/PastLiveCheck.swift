import Foundation
import Testing
@testable import MojoPulse

/// Reads a copy of this Mac's own readings: PULSE_COPY=/path/copy.sqlite3 swift test --skip-build --filter PastLiveCheck
@Suite(.enabled(if: ProcessInfo.processInfo.environment["PULSE_COPY"] != nil)) struct PastLiveCheck {
    @Test func readsRealHistory() throws {
        let db = try Database.open(at: URL(fileURLWithPath: ProcessInfo.processInfo.environment["PULSE_COPY"]!)), tests = (try? db.fetchSpeedTests(limit: 200)) ?? []
        for span in PastSpan.allCases {
            let t = Date(), r = PastTab.read(db, "none", false, span, mine: [], everyone: tests); let ms = Date().timeIntervalSince(t) * 1000
            print("LIVE", span.rawValue, "\(Int(ms)) ms", "usual", r.reading.usual.map { Int($0) } ?? -1, "down for", Int(r.reading.downtime), "s", "events", r.reading.events.count, "tests", r.reading.tests.count, "started", r.reading.started as Any, "plots", NetMetric.allCases.map { r.reading.plots[$0]?.first.compactMap { $0 }.count ?? 0 })
            for e in r.reading.events.prefix(6) { print("LIVE   ", e.start, e.title(now: Date()), "|", e.text) }
            #expect(ms < 1500)
        }
        for t in TestBook(tests).all.prefix(6) { print("LIVE test", t.at, t.interfaceKind, Int(t.downMbps ?? 0), Int(t.upMbps ?? 0), TestBook(tests).story(t).label, "was:", t.culprit) }
    }
}
