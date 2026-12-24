import Foundation
import Testing
@testable import MojoPulse

private let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/Los_Angeles")!; return c }()
private func day(_ d: Int, _ h: Int, _ m: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: m))! }
private let now = day(23, 13, 14)

private func event(_ key: String, _ cat: IncidentCategory, _ c: [String: String] = [:], _ at: Date, lasted: TimeInterval? = 60, _ sev: IncidentSeverity = .watch) -> IncidentRecord {
    IncidentRecord(id: UUID(), signature: key, category: cat, severity: sev, detectorID: key, templateKey: key, startedAt: at, endedAt: lasted.map(at.addingTimeInterval), context: c)
}
private func log(_ r: [IncidentRecord], _ f: HistoryFilter = .all, search: String = "") -> HistoryLog { HistoryLog.make(r, filter: f, search: search, now: now, calendar: cal) }

@Suite struct HistoryLogTests {
    private let sample: [IncidentRecord] = (0..<14).map { event("cpu.runaway", .cpu, ["name": $0 % 2 == 0 ? "rustc" : "clang", "launchedBy": "cargo"], day(23, 12, 50 - $0), lasted: $0 == 3 ? 48 : 20) }
        + [event("network.lan.newDevice", .network, ["who": "Unknown device", "ssid": "Home Wi-Fi"], day(23, 11, 2)), event("network.offline", .network, [:], day(22, 9, 12), lasted: 28 * 60, .issue), event("event.crash", .app, ["app": "eza", "reason": "Shut itself down after a fatal internal error"], day(10, 18, 58))]

    @Test func buildsShareARow() {
        let l = log(sample), today = l.days[0]
        #expect(l.days.map(\.title) == ["Today", "Yesterday", "Thu, 10 Dec"])
        #expect(today.rows.map(\.title) == ["Builds used a lot of CPU", "Unknown device joined"])
        #expect(today.rows[0].sub == "rustc and clang, started by cargo")
        #expect(today.rows[0].trail == "14 times, longest 48 sec")
        #expect(today.rows[1].sub == "On Home Wi-Fi" && today.rows[1].trail == "11:02 AM")
        #expect(l.days[1].rows[0].trail == "9:12 AM, 28 min")
        #expect(l.days[2].rows[0].sub == "Fatal internal error")
    }

    @Test func barsCountRowsAndEndToday() {
        let l = log(sample)
        #expect(l.week.count == 7 && l.week.last?.label == "Today" && l.week.last?.isToday == true)
        #expect(l.week.map(\.count) == [0, 0, 0, 0, 0, 1, 2])
        // The older crash is listed, but is not one of the last seven days.
        #expect(l.summary(searching: false) == "3 events in 7 days")
        #expect(log([]).summary(searching: false) == "Nothing in the last 7 days")
    }

    @Test func filtersAndSearch() {
        #expect(log(sample, .network).days.flatMap(\.rows).count == 2)
        #expect(log(sample, .security).days.isEmpty)
        #expect(log(sample, .performance).days.flatMap(\.rows).map(\.title) == ["Builds used a lot of CPU", "eza quit unexpectedly"])
        #expect(log(sample, search: "home wi").summary(searching: true) == "1 match")
        #expect(log(sample, search: "zzz").days.isEmpty)
        // Every kind of event is in one of the three filters.
        for c in [IncidentCategory.cpu, .memory, .swap, .network, .security, .battery, .thermal, .disk, .app, .system] { #expect(HistoryFilter.allCases.dropFirst().filter { $0.includes(c) }.count == 1) }
    }

    @Test func ongoingAndColors() {
        #expect(log([event("network.offline", .network, [:], day(23, 11, 2), lasted: nil)]).days[0].rows[0].trail == "Since 11:02 AM")
        #expect(HistoryText.tone([event("security.impersonation", .security, [:], now, .issue)]) == .serious)
        #expect(HistoryText.tone([event("battery.critical", .battery, [:], now, .issue)]) == .watch)
        #expect(HistoryText.tone([event("event.crash", .app, [:], now)]) == .neutral)
    }

    @Test func thousandsOfEventsAreQuick() {
        let many = (0..<10_000).map { event("cpu.runaway", .cpu, ["name": "p\($0 % 200)"], now.addingTimeInterval(-Double($0) * 60)) }
        let start = Date(), l = log(many), found = log(many, search: "p199 cpu")
        #expect(!l.days.isEmpty && !found.days.isEmpty && Date().timeIntervalSince(start) < 2)
    }
}
