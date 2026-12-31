import Foundation
import Testing
@testable import MojoPulse

private let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/Los_Angeles")!; return c }()
private let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 15, minute: 0))!
private func ago(_ days: Int, _ h: Int = 12, _ m: Int = 0) -> Date { cal.date(bySettingHour: h, minute: m, second: 0, of: cal.date(byAdding: .day, value: -days, to: now)!)! }
private func incident(_ key: String, _ cat: IncidentCategory, _ c: [String: String], _ at: Date, _ sig: String) -> Incident {
    Incident(category: cat, severity: .watch, detectorID: key, templateKey: key, context: c, signature: sig, startedAt: at)
}
private func record(_ i: Incident, _ minutes: Double?, _ more: [String: String] = [:]) -> IncidentRecord {
    IncidentRecord(id: i.id, signature: i.signature, category: i.category, severity: i.severity, detectorID: i.detectorID, templateKey: i.templateKey, startedAt: i.startedAt,
                   endedAt: minutes.map { i.startedAt.addingTimeInterval($0 * 60) }, context: i.context.merging(more) { $1 })
}
@MainActor private func memory(_ rows: [IncidentRecord], _ answers: [String: [AlertMemory.Answer]] = [:]) -> AlertMemory {
    AlertMemory(load: { (rows.sorted { $0.startedAt > $1.startedAt }, answers) }, defaults: nil)
}

@Suite @MainActor struct AlertPastTests {
    private func past(_ i: Incident, _ m: AlertMemory, _ scene: AlertScene = AlertScene()) -> AlertPast? { AlertPast.make(AlertGroup(id: "x", incidents: [i]), m, scene: scene, now: now, calendar: cal) }
    private func says(_ p: AlertPast?) -> [String] { p?.facts.map { "\($0.name): \($0.value)" } ?? [] }

    private func restart(_ at: Date, _ days: Double?, _ cause: String? = "graphics", _ more: [String: String] = [:]) -> Incident {
        var c = ["evidence_ts": "\(Int(at.timeIntervalSince1970))"]; c["uptime"] = days.map { "\(Int($0 * 86400))" }; c["cause"] = cause
        return incident("event.panic", .system, c.merging(more) { $1 }, at, "event:panic:\(at)")
    }
    private func full(_ at: Date, _ app: String = "Docker") -> Incident { incident("memory.critical", .memory, ["topProcess": "\(app) (18 GB)", "topMemory": app], at, "load") }

    @Test func threeRestarts() {
        let last = restart(ago(1, 15, 12), 3.4, "graphics", ["times": "3", "days": "10"])
        let m = memory([record(restart(ago(212), 4), 0), record(restart(ago(10), 6.2), 0), record(restart(ago(5), 1.4), 0), record(last, nil)]), p = past(last, m)
        #expect(says(p) == ["Before this: 1 restart in 7 months", "Same cause each time: Yes, a graphics crash", "On before each one: 1 to 6 days"])
        #expect(p?.bars?.map(\.day) == [19, 24, 28] && p?.bars?.map(\.short) == ["14", "19", "23"])
    }

    @Test("A cause or a length that is not known is not made up")
    func unknownRestarts() {
        let last = restart(ago(1), nil, "sleep", ["times": "2", "days": "4"])
        #expect(says(past(last, memory([record(restart(ago(5), 2, nil), 0), record(last, nil)]))) == ["Cause of the last one: A problem with sleep"])
        // One restart on a Mac Pulse has only just met, with nothing in the report.
        let only = restart(ago(1), nil, nil); #expect(past(only, memory([record(only, nil)])) == nil)
    }

    @Test func fullMemoryAndHowItEnded() {
        let i = full(now.addingTimeInterval(-14 * 60)), quit = ["did": "quit Docker", "did_at": "\(Int(ago(7, 14, 20).timeIntervalSince1970) + 9 * 60)"]
        let rows = [record(full(ago(25)), 5.2), record(full(ago(19)), 7), record(full(ago(13)), 9), record(full(ago(7, 14, 20)), 11, quit), record(i, nil)], p = past(i, memory(rows))
        #expect(says(p) == ["In the last 30 days: 5 times, longer each time", "Biggest app each time: Docker", "Last time, Dec 17: You quit Docker, and it ended in 2 min"])
        #expect(p?.bars?.map(\.day) == [4, 10, 16, 22, 29] && p?.bars?.last?.height == 1 && p?.bars?.last?.label == "Now")
        // One that broke the row, another app, and no button pressed.
        let mixed = [record(full(ago(25)), 8), record(full(ago(19), "Chrome"), 7), record(full(ago(13)), 12), record(i, nil)]
        #expect(says(past(i, memory(mixed))) == ["In the last 30 days: 4 times", "Biggest app most times: Docker", "Last time, Dec 11: It ended after 12 min"])
        #expect(says(past(i, memory([record(i, nil)]))) == ["In the last 30 days: Only this once"])
    }

    @Test func anOpenPort() {
        func port(_ name: String, _ at: Date) -> Incident { incident("security.unexpectedListener", .security, ["process": "node", "project": name, "script": "/p/\(name)/a.js"], at, "security:listeners:\(name)") }
        let mine = port("my-site", ago(0, 10, 24)), others = ["a", "b", "c", "d"].map { port($0, ago(40)) }, home = AlertScene(network: "Home Wi-Fi")
        let m = memory(others.map { record($0, 60) } + [record(mine, nil)], Dictionary(uniqueKeysWithValues: others.map { ($0.signature, [.init(feedback: .mutedForever, at: $0.startedAt)]) }))
        #expect(says(past(mine, m, home)) == ["First seen: Today", "Similar projects: You allowed 4 of 4", "This network: Home Wi-Fi, private"])
        #expect(says(past(mine, memory([record(mine, nil)]), AlertScene(network: "Cafe", isOpenWiFi: true))) == ["First seen: Today", "This network: Not secure"])
    }

    @Test func unreadableHistorySaysNothing() {
        let m = AlertMemory(load: { throw CocoaError(.fileReadUnknown) }, defaults: nil)
        #expect(m.failed && past(full(now), m) == nil)
    }

    // MARK: Kept quiet

    @Test func quietRowsReadAsDrawn() {
        func quiet(_ key: String, _ cat: IncidentCategory, _ c: [String: String], _ sig: String, _ why: String, days: [Int], minutes: Double) -> [IncidentRecord] { days.map { record(incident(key, cat, c, ago($0, 10), sig), minutes, ["quiet": why]) } }
        let docker = incident("security.persistenceNew", .security, ["name": "com.docker.helper"], ago(3), "security:persistence:docker")
        let rows = quiet("cpu.runaway", .cpu, ["name": "Xcode"], "cpu:runaway:Xcode", "usual", days: Array(1...6), minutes: 3.5) + (7...25).map { record(incident("cpu.runaway", .cpu, ["name": "Xcode"], ago($0, 10), "cpu:runaway:Xcode"), 3) }
            + quiet("network.offline", .network, [:], "internet", "short", days: [1, 2, 3, 4], minutes: 0.7) + quiet("network.guestsApart", .network, ["ssid": "Hotel Wi-Fi"], "apart", "checked", days: [2], minutes: 60)
            + quiet("event.crash", .system, ["app": "Notely Helper"], "event:crash:notely", "helper", days: [2, 3], minutes: 0) + [record(docker, 1, ["quiet": "seen"])]
        let m = memory(rows, [docker.signature: [.init(feedback: .mutedForever, at: ago(15))]]), kept = m.kept(now: now)
        #expect(kept.reduce(0) { $0 + $1.events.count } == 14)
        let said = Dictionary(uniqueKeysWithValues: kept.map { AlertQuietRow.make($0, m, now: now, calendar: cal) }.map { ($0.title, $0.text) })
        #expect(said == ["Xcode used a lot of processor, 6 times": "It does this most days, and it always ended within 4 minutes", "The internet dropped, 4 times": "Each time for less than a minute",
                         "Hotel Wi-Fi hides guests from each other": "It can look like a fake router. Pulse checked: the real router is answering", "Notely Helper quit, twice": "It is a helper in the background, not an app you had open",
                         "Docker helper added itself to startup again": "You allowed it on Dec 9"])
    }

    @Test("After Alert me the row stays, so it can be undone")
    func alertMe() {
        let m = memory([record(incident("network.offline", .network, [:], ago(1), "internet"), 0.7, ["quiet": "short"])]), key = m.kept(now: now)[0].key
        m.tell(key, true); #expect(m.kept(now: now).map { AlertQuietRow.make($0, m, now: now, calendar: cal).asked } == [true])
        m.tell(key, false); #expect(AlertQuietRow.make(m.kept(now: now)[0], m, now: now, calendar: cal).asked == false)
    }

    /// Whatever the kind and the reason, the row is a full sentence.
    @Test func everyQuietRowHasWords() {
        for key in ["addons.bad", "addons.keys", "addons.maybe", "addons.address", "addons.program", "addons.skill", "addons.start", "around.stranger", "around.copy", "around.camera", "around.tracker", "around.input", "around.popups", "apps.maker", "apps.hidden", "apps.person", "cpu.runaway", "cpu.sustained.watch", "memory.warn", "swap.heavy", "thermal.serious", "network.offline", "network.degraded", "network.degrade.latency", "network.guestsApart", "network.connNewCountry", "network.lan.newDevice", "network.lan.gatewayMAC", "event.crash", "event.panic",
                    "security.suspectProcess", "security.unsignedApp", "security.unexpectedListener", "security.persistenceNew", "security.connFlagged", "system.updatesPending", "battery.low", "disk.low", "ai.newPlace"] {
            for why in ["usual", "short", "checked", "helper", "tool", "seen", "dismissed", "noted"] {
                let m = memory([record(incident(key, .system, [:], ago(1), "s"), 2, ["quiet": why])])
                for k in m.kept(now: now) {
                    let r = AlertQuietRow.make(k, m, now: now, calendar: cal)
                    #expect(!r.title.isEmpty && !r.text.isEmpty && !(r.title + r.text).contains("  ") && !(r.title + r.text).contains("\u{2014}"), "\(key) \(why): \(r)")
                }
            }
        }
    }
}

@Suite struct PanicReportTests {
    private func read(_ line: String) -> PanicReport { PanicReport("{\"panicString\": \"panic(cpu 2 caller 0xfffffe00): \(line)\\nSystem uptime in nanoseconds: 292800000000000\\n\"}") }
    @Test func causesComeFromTheFirstLine() {
        #expect(read("userspace watchdog timeout: no successful checkins from WindowServer").cause == .graphics)
        #expect(read("Sleep transition timed out after 180 seconds").cause == .sleep)
        #expect(read("zone_map_exhaustion in kalloc").cause == .memory)
        #expect(read("xhci: endpoint stalled").cause == .accessory)
        #expect(read("userspace watchdog timeout: no successful checkins from logd").cause == .stuck)
        #expect(read("Kernel data abort at pc 0x1").cause == .macos)
        #expect(read("something nobody has seen").cause == nil)
        #expect(read("Kernel data abort").uptime == 292_800)
        #expect(PanicReport("not a report") == PanicReport(""))
    }
    @Test func uptimeFromTheWatchdog() { #expect(PanicReport("panic(cpu 1): x total successful checkins in 258145 seconds").uptime == 258_145) }
}
