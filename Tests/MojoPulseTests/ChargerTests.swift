import Foundation
import Testing
@testable import MojoPulse

private let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/Los_Angeles")!; return c }()
private func at(_ h: Int, _ m: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: h, minute: m))! }

private func mac(_ percent: Int, plugged: Bool = true, watts: Int? = 65, _ flow: PowerFlow? = PowerFlow(incoming: 60, used: 80), fall: ChargeFall? = nil, charging: Bool = true) -> BatterySnapshot {
    BatterySnapshot(percent: percent, isCharging: charging, isPluggedIn: plugged, healthLabel: "Good", healthCondition: nil, timeToFullMinutes: nil, timeToEmptyMinutes: nil, healthPercent: 87, cycleCount: 208,
                    designCapacitymAh: nil, fullChargeCapacitymAh: nil, temperatureC: nil, voltageV: nil, adapterWatts: watts, adapterName: nil, flow: flow, fall: fall)
}
private let falling = ChargeFall(since: at(16, 20), from: 63, low: 30, minutesLeft: 75, incoming: 60, used: 80)
private let empty = ChargeFall(since: at(16, 20), from: 63, low: 8, minutesLeft: 20, incoming: 60, used: 80, almostEmptyAt: at(18, 24))

/// Feeds a level that moves by `perMinute` and returns what was said each minute.
private func run(_ w: inout FallWatch, from: Double, perMinute: Double, minutes: Int, start: Int = 0, plugged: Bool = true, adapter: Int? = 65, _ flow: PowerFlow? = PowerFlow(incoming: 60, used: 80), wattHours: Double? = nil) -> [ChargeFall?] {
    (0..<minutes).map { m in
        w.add(percent: Int((from + perMinute * Double(m)).rounded(.up)), isPluggedIn: plugged, adapterWatts: adapter, flow: flow, wattHours: wattHours, now: t0.addingTimeInterval(Double(start + m) * 60))
    }
}

@Suite struct PowerReaderTests {
    @Test func readsBothSides() {
        #expect(PowerReader.flow(isPluggedIn: true, milliwattsIn: 60119, milliwattsUsed: 63530, milliamps: -290, millivolts: 11400) == PowerFlow(incoming: 60.119, used: 63.53))
        #expect(PowerReader.flow(isPluggedIn: false, milliwattsIn: 0, milliwattsUsed: 9000, milliamps: -1200, millivolts: 12000) == PowerFlow(incoming: nil, used: 14.4))
        #expect(PowerReader.flow(isPluggedIn: false, milliwattsIn: 0, milliwattsUsed: 9000, milliamps: 0, millivolts: 12000) == PowerFlow(incoming: nil, used: 9))
    }
    @Test func justPluggedInIsMeasuring() {
        #expect(PowerReader.flow(isPluggedIn: true, milliwattsIn: 0, milliwattsUsed: 14000, milliamps: 3000, millivolts: 12000)?.isMeasuring == true)
    }
    @Test func nothingOrNonsenseIsNotReported() {
        #expect(PowerReader.flow(isPluggedIn: true, milliwattsIn: nil, milliwattsUsed: nil, milliamps: -100, millivolts: 12000) == nil)
        #expect(PowerReader.flow(isPluggedIn: true, milliwattsIn: -5, milliwattsUsed: 60000, milliamps: nil, millivolts: nil) == nil)
        #expect(PowerReader.flow(isPluggedIn: true, milliwattsIn: 9_000_000, milliwattsUsed: 60000, milliamps: nil, millivolts: nil) == nil)
        #expect(PowerReader.flow(isPluggedIn: false, milliwattsIn: nil, milliwattsUsed: nil, milliamps: nil, millivolts: nil) == nil)
    }
    @Test func advisesTheNextSizeUp() {
        #expect(ChargerAdvice.watts(using: 80, have: 65) == 96)
        #expect(ChargerAdvice.watts(using: 63, have: 65) == 96)
        #expect(ChargerAdvice.watts(using: 20, have: 20) == 30)
        #expect(ChargerAdvice.watts(using: 100, have: 96) == 140)
        #expect(ChargerAdvice.watts(using: 100, have: 140) == nil)
        #expect(ChargerAdvice.watts(using: 130, have: 96) == nil)
    }
}

@Suite struct FallWatchTests {
    /// 23 December, 1 to 7:05 PM, as this feature's first Mac recorded it.
    private static let day: [(Int, Int, Int)] = [(13, 12, 73), (13, 27, 74), (13, 49, 75), (13, 59, 74), (14, 1, 73), (14, 17, 72), (14, 19, 71), (14, 41, 70), (14, 43, 69), (14, 55, 68), (14, 58, 67), (15, 2, 66), (15, 14, 65), (15, 19, 64), (15, 22, 63), (16, 23, 62), (16, 37, 61), (16, 40, 60), (16, 42, 59), (16, 44, 58), (16, 46, 57), (16, 48, 56), (16, 53, 55), (16, 55, 54), (16, 57, 53), (16, 59, 52), (17, 3, 51), (17, 11, 50), (17, 12, 49), (17, 15, 48), (17, 16, 47), (17, 18, 46), (17, 20, 45), (17, 22, 44), (17, 25, 43), (17, 28, 42), (17, 30, 41), (17, 33, 40), (17, 34, 39), (17, 36, 38), (17, 38, 37), (17, 40, 36), (17, 41, 35), (17, 42, 34), (17, 45, 33), (17, 47, 32), (17, 48, 31), (17, 50, 30), (17, 51, 29), (17, 52, 28), (17, 54, 27), (17, 56, 26), (17, 58, 25), (18, 0, 24), (18, 2, 23), (18, 3, 22), (18, 5, 21), (18, 6, 20), (18, 8, 19), (18, 10, 18), (18, 11, 17), (18, 13, 16), (18, 15, 15), (18, 16, 14), (18, 18, 13), (18, 20, 12), (18, 22, 11), (18, 24, 10), (18, 27, 9), (18, 31, 8), (18, 35, 7), (18, 38, 6), (18, 47, 7), (19, 5, 8), (19, 10, 8)]

    private func replay(_ flow: PowerFlow?) -> [(at: Date, fall: ChargeFall?)] {
        var w = FallWatch(), out: [(Date, ChargeFall?)] = [], i = 0
        var t = at(13, 12)
        while t <= at(19, 10) {
            while i + 1 < Self.day.count, at(Self.day[i + 1].0, Self.day[i + 1].1) <= t { i += 1 }
            out.append((t, w.add(percent: Self.day[i].2, isPluggedIn: true, adapterWatts: 65, flow: flow, wattHours: nil, now: t)))
            t += 60
        }
        return out
    }

    @Test func theRealAfternoonIsCaught() {
        let said = replay(PowerFlow(incoming: 60, used: 80))
        func when(_ h: Int, _ m: Int) -> ChargeFall? { said.first { $0.at == at(h, m) }!.fall }
        // The flat hour before the steep part ends the first, slow fall.
        #expect(when(16, 15) == nil)
        #expect(when(16, 40)?.from == 63 && when(16, 40)?.since == at(16, 23))
        #expect(when(17, 50)?.low == 30 && when(17, 50)?.from == 63 && when(17, 50)?.isAlmostEmpty == false)
        // It really had 48 minutes from here to 6%, so about an hour to empty.
        #expect((45...65).contains(when(17, 50)?.minutesLeft ?? 0), "\(String(describing: when(17, 50)?.minutesLeft))")
        #expect(when(18, 24)?.isAlmostEmpty == true && when(18, 24)?.almostEmptyAt == at(18, 24))
        // One point up is not enough; two are.
        #expect(when(18, 50)?.isAlmostEmpty == true)
        #expect(when(19, 5) == nil)
    }
    @Test func aMacWithoutReadingsIsCaughtLater() {
        let blind = replay(nil), first = blind.first { $0.at > at(16, 20) && $0.fall != nil }
        #expect(first?.fall?.from == 63 && first?.fall?.low == 58)
        #expect(first?.fall?.used == nil)
    }
    @Test func quietWhenNothingIsWrong() {
        var w = FallWatch()
        // A full battery that settles, on a charger with power to spare.
        #expect(run(&w, from: 100, perMinute: -0.1, minutes: 60, PowerFlow(incoming: 34, used: 34)).allSatisfy { $0 == nil })
        w = FallWatch()
        // High up it costs nobody anything yet.
        #expect(run(&w, from: 99, perMinute: -0.5, minutes: 36).allSatisfy { $0 == nil })
        w = FallWatch()
        // On battery a falling level is no news.
        #expect(run(&w, from: 60, perMinute: -1, minutes: 30, plugged: false, adapter: nil, PowerFlow(incoming: nil, used: 14)).allSatisfy { $0 == nil })
        w = FallWatch()
        // Charging.
        #expect(run(&w, from: 20, perMinute: 0.5, minutes: 60, PowerFlow(incoming: 60, used: 30)).allSatisfy { $0 == nil })
        w = FallWatch()
        // Down a point or two, then level: one busy moment.
        #expect((run(&w, from: 60, perMinute: -0.5, minutes: 5) + run(&w, from: 58, perMinute: 0, minutes: 60, start: 5)).allSatisfy { $0 == nil })
    }
    @Test func unpluggingAndAnotherChargerEndIt() {
        var w = FallWatch()
        #expect(run(&w, from: 60, perMinute: -0.5, minutes: 20).last! != nil)
        var other = w
        #expect(w.add(percent: 50, isPluggedIn: false, adapterWatts: nil, flow: nil, wattHours: nil, now: t0.addingTimeInterval(1200)) == nil)
        #expect(w == FallWatch())
        #expect(other.add(percent: 50, isPluggedIn: true, adapterWatts: 96, flow: PowerFlow(incoming: 90, used: 80), wattHours: nil, now: t0.addingTimeInterval(1200)) == nil)
    }
    @Test func gainingForTenMinutesEndsItBeforeTheLevelShows() {
        var w = FallWatch()
        #expect(run(&w, from: 20, perMinute: -1, minutes: 13).last!?.isAlmostEmpty == true)
        let after = run(&w, from: 8, perMinute: 0, minutes: 15, start: 13, PowerFlow(incoming: 60, used: 50))
        #expect(after[5] != nil && after.last! == nil)
    }
    @Test func almostEmptyStaysUntilItRises() {
        var w = FallWatch()
        _ = run(&w, from: 20, perMinute: -1, minutes: 13)
        #expect(run(&w, from: 8, perMinute: 0, minutes: 90, start: 13, PowerFlow(incoming: 60, used: 60)).allSatisfy { $0?.isAlmostEmpty == true })
    }
    @Test func timeLeftBeforeThereIsAPace() {
        var w = FallWatch()
        // At 9% with 6 Wh and 20 W short: 18 minutes.
        #expect(run(&w, from: 10, perMinute: -0.2, minutes: 9, wattHours: 6).last!?.minutesLeft == 20)
        w = FallWatch()
        #expect(run(&w, from: 10, perMinute: -0.2, minutes: 9, nil).last!?.minutesLeft == nil)
    }
    @Test func aRestartOfPulseCarriesOn() throws {
        let store = try #require(UserDefaults(suiteName: "charger-tests")); defer { store.removePersistentDomain(forName: "charger-tests") }
        var w = FallWatch()
        let before = run(&w, from: 60, perMinute: -0.5, minutes: 20).last!
        w.save(store)
        var again = FallWatch.load(store)
        #expect(again == w)
        let after = again.add(percent: 50, isPluggedIn: true, adapterWatts: 65, flow: PowerFlow(incoming: 60, used: 80), wattHours: nil, now: t0.addingTimeInterval(20 * 60))
        #expect(after?.since == before?.since && after?.from == 60)
        // The next morning it is a new story.
        var late = FallWatch.load(store)
        #expect(late.add(percent: 40, isPluggedIn: true, adapterWatts: 65, flow: PowerFlow(incoming: 60, used: 80), wattHours: nil, now: t0.addingTimeInterval(9 * 3600)) == nil)
        FallWatch().save(store)
        #expect(FallWatch.load(store) == FallWatch())
    }
}

@Suite @MainActor struct ChargerDetectorTests {
    private func state(_ offset: TimeInterval, _ b: BatterySnapshot?, apps: [(String, Double)] = []) -> Signals {
        let e = SystemSnapshot.empty
        let s = SystemSnapshot(cpuPercent: 0, memoryPressure: e.memoryPressure, memoryUsedBytes: 0, memoryTotalBytes: 0, swapUsedBytes: 0, swapTotalBytes: 0, battery: b, diskFreeBytes: 0, diskTotalBytes: 0, netBytesInPerSec: 0, netBytesOutPerSec: 0, thermal: .empty, engines: e.engines)
        var p = ProcessSnapshot.empty; p.sampledAt = t0.addingTimeInterval(offset)
        p.topGroupsByCPU = apps.enumerated().map { ProcGroup(root: ProcInfo(pid: $0 + 2, name: $1.0, path: "/", cpuPercent: $1.1, memoryBytes: 0), cpuPercent: $1.1, memoryBytes: 0, count: 1) }
        return signals(at: offset, system: s, processes: p)
    }
    private func fall(_ since: TimeInterval, low: Int, emptyAt: TimeInterval? = nil) -> ChargeFall { ChargeFall(since: t0.addingTimeInterval(since), from: 63, low: low, minutesLeft: 75, incoming: 60.2, used: 79.8, almostEmptyAt: emptyAt.map { t0.addingTimeInterval($0) }) }

    @Test func oneAlertThatTurnsRed() {
        let b = Bench([ChargerDetector()])
        let first = b.tick(state(0, mac(30, fall: fall(-3600, low: 30)), apps: [("kernel_task", 90), ("Xcode", 300), ("Claude", 80), ("Python", 60), ("Mail", 40), ("Notes", 2)]))
        #expect(first.map(\.templateKey) == ["battery.charger"] && first[0].severity == .watch && first[0].startedAt == t0.addingTimeInterval(-3600))
        #expect(first[0].context["apps"] == "Xcode\nClaude\nPython")
        #expect(first[0].context["in"] == "60" && first[0].context["used"] == "80" && first[0].context["advice"] == "96" && first[0].context["charger"] == "65")
        let red = b.tick(state(60, mac(10, fall: fall(-3600, low: 10, emptyAt: 60))))
        #expect(red.map(\.templateKey) == ["battery.chargerCritical"] && red[0].severity == .issue && red[0].id == first[0].id)
        #expect(b.opened.count == 1 && b.escalated.count == 1 && b.log.started.count == 1)
        #expect(b.tick(state(120, mac(12))).isEmpty && b.log.closed == [first[0].id])
    }
    @Test func theNumbersHoldStillForAMinute() {
        let d = ChargerDetector()
        let one = d.evaluate(signals: state(0, mac(30, fall: fall(-60, low: 30)), apps: [("Xcode", 300)]))
        #expect(d.evaluate(signals: state(30, mac(30, fall: fall(-60, low: 30)), apps: [("Claude", 300)]))?.context == one?.context)
        #expect(d.evaluate(signals: state(61, mac(30, fall: fall(-60, low: 30)), apps: [("Claude", 300)]))?.context["apps"] == "Claude")
    }
    @Test func dismissingHoldsUntilTenPercentOrTheNextFall() {
        let b = Bench([ChargerDetector()])
        let i = b.tick(state(0, mac(30, fall: fall(-600, low: 30))))[0]
        b.feedback.record(.dismissed, signature: i.signature, evidenceAt: i.evidenceAt, now: t0.addingTimeInterval(5))
        #expect(b.tick(state(10, mac(25, fall: fall(-600, low: 25)))).isEmpty)
        #expect(b.tick(state(900, mac(10, fall: fall(-600, low: 10, emptyAt: 900)))).count == 1)
        let c = Bench([ChargerDetector()])
        c.feedback.record(.dismissed, signature: i.signature, evidenceAt: i.evidenceAt, now: t0.addingTimeInterval(5))
        #expect(c.tick(state(20_000, mac(50, fall: fall(19_000, low: 50)))).count == 1)
    }
    @Test func aWornBatteryDoesNotHideIt() {
        var worn = mac(8, fall: fall(-600, low: 8, emptyAt: -60)); worn = BatterySnapshot(percent: worn.percent, isCharging: true, isPluggedIn: true, healthLabel: "Poor", healthCondition: "Service Battery", timeToFullMinutes: nil, timeToEmptyMinutes: nil, healthPercent: 60, cycleCount: 900, designCapacitymAh: nil, fullChargeCapacitymAh: nil, temperatureC: nil, voltageV: nil, adapterWatts: 65, adapterName: nil, flow: worn.flow, fall: worn.fall)
        #expect(Bench([BatteryDetector(), ChargerDetector()]).tick(state(0, worn)).contains { $0.templateKey == "battery.chargerCritical" })
    }
    @Test func quietWithoutAFall() {
        #expect(ChargerDetector().evaluate(signals: state(0, mac(30))) == nil)
        #expect(ChargerDetector().evaluate(signals: state(0, nil)) == nil)
        #expect(ChargerDetector().evaluate(signals: state(0, mac(30, plugged: false, fall: fall(-60, low: 30)))) == nil)
    }
}

/// Word for word as drawn and signed off on 23 December 2026.
@Suite @MainActor struct ChargerWordsTests {
    private func incident(_ b: BatterySnapshot) -> Incident {
        var p = ProcessSnapshot.empty; p.sampledAt = at(18, 0)
        p.topGroupsByCPU = ["Xcode", "Claude", "Python"].enumerated().map { ProcGroup(root: ProcInfo(pid: $0 + 2, name: $1, path: "/", cpuPercent: 90, memoryBytes: 0), cpuPercent: 90, memoryBytes: 0, count: 1) }
        let f = b.fall!
        return Incident(category: .battery, severity: f.isAlmostEmpty ? .issue : .watch, detectorID: "charger", templateKey: f.isAlmostEmpty ? "battery.chargerCritical" : "battery.charger", context: ChargerDetector.context(b, f, p, at(18, 0)), signature: "battery:charger", startedAt: f.since)
    }
    private func text(_ i: Incident) -> AlertText { AlertText.make(AlertGroup(id: "x", incidents: [i]), now: at(18, 0), calendar: cal) }

    @Test func theAlert() {
        let i = incident(mac(30, fall: falling)), t = text(i), g = AlertGroup(id: "x", incidents: [i])
        #expect(t.row == "Your charger can't keep up" && t.title == t.row && t.sub == "30% and falling" && t.when == "30% and falling, about 1 hr 15 min left")
        #expect(t.what == "This Mac is using more power than its charger can give, so the battery makes up the rest. It has gone from 63% to 30% since 4:20 PM.")
        #expect(t.matters == "Yes, if you keep working like this. The battery will be empty in about 1 hr 15 min, even though the Mac is plugged in.")
        #expect(t.fix == "Use a charger of 96 W or more. If yours is already that big, try another cable, or plug it straight into the Mac and not through a hub. Until then, pause your busiest apps.")
        #expect(t.note == "Dismiss clears this. Pulse tells you again if the battery reaches 10%.")
        #expect(AlertText.facts(g, live: nil, now: at(18, 0)).map { "\($0.name): \($0.value)" } == ["Charger: 65 W, giving 60 W", "This Mac is using: 80 W", "From the battery: 20 W", "Busiest apps: Xcode, Claude and Python"])
        #expect(AlertButton.row(for: g, live: nil).map(\.label) == ["See battery", "Show busiest apps", "Dismiss", "Remind me in 1 hour"])
    }
    @Test func almostEmpty() {
        let t = text(incident(mac(8, fall: empty)))
        #expect(t.row == "Battery is almost empty" && t.sub == "8%, about 20 min left" && t.when == "8%, about 20 min left, and plugged in")
        #expect(t.what == "This Mac is using more power than its charger can give, so the battery is still running down. It was at 63% at 4:20 PM.")
        #expect(t.matters == "Yes. The Mac will go to sleep in about 20 minutes, even though it is plugged in.")
        #expect(t.fix == "Save your work first, then pause or quit your busiest apps. A charger of 96 W or more would stop this.")
        #expect(t.note == "This clears by itself once the battery starts rising.")
    }
    @Test func unknownsAreLeftOut() {
        let f = ChargeFall(since: at(16, 20), from: 63, low: 30), i = incident(mac(30, watts: nil, nil, fall: f)), t = text(i)
        #expect(t.when == "30% and falling")
        #expect(t.matters == "Yes, if you keep working like this. The battery will run out, even though the Mac is plugged in.")
        #expect(t.fix == "Try another cable, or plug the charger straight into the Mac and not through a hub. Until then, pause your busiest apps.")
        #expect(AlertText.facts(AlertGroup(id: "x", incidents: [i]), live: nil, now: at(18, 0)).map(\.name) == ["Busiest apps"])
    }
    @Test func itLeadsTheListUnderAnythingSerious() {
        func other(_ k: String, _ s: IncidentSeverity) -> Incident { Incident(category: .security, severity: s, detectorID: k, templateKey: k, signature: k, startedAt: at(9, 0)) }
        let c = incident(mac(30, fall: falling))
        #expect(AlertGroup.make([other("security.firewallOff", .watch), other("system.updatesPending", .watch), c]).first?.key == "battery.charger")
        #expect(AlertGroup.make([other("security.impersonation", .issue), other("security.firewallOff", .watch), c]).map(\.key).prefix(2) == ["security.impersonation", "battery.charger"])
    }
    @Test func theMenu() {
        var r = HomeReading(); r.securityOn = false; r.checkedAt = at(17, 59); r.vitals.ready = true
        r.groups = AlertGroup.make([incident(mac(30, fall: falling))])
        #expect(r.head(now: at(18, 0), calendar: cal).title == "1 thing to review")
        #expect(r.rows(now: at(18, 0), calendar: cal).rows.map { [$0.title, $0.text] } == [["Your charger can't keep up", "30% and falling, about 1 hr 15 min left"]])
        r.groups = AlertGroup.make([incident(mac(8, fall: empty))])
        let head = r.head(now: at(18, 0), calendar: cal), box = r.serious()
        #expect(head.title == "Battery is almost empty" && head.text == "8%, about 20 min left, and plugged in")
        #expect(box.map { $0.before + $0.name + $0.after } == "This Mac uses more power than its 65 W charger can give. Save your work, then pause or quit your busiest apps.")
        #expect(box?.button == "See what to do" && box?.showsApps == true)
    }
    @Test func history() {
        let r = IncidentRecord(incident(mac(8, fall: empty))), w = HistoryText.words([r])
        #expect(w.title == "Charger could not keep up" && w.sub == "Battery fell from 63% to 8% while plugged in")
    }
}

@Suite struct PowerCardTests {
    @Test func losing() {
        let p = BatteryPowerText.make(mac(30, fall: falling))!
        #expect(p.note == "65 W charger" && p.bars.map(\.name) == ["Coming in", "Being used"] && p.bars.map(\.total) == [60, 80])
        #expect(p.bars[1].parts.map(\.source) == [.charger, .shortfall] && p.bars[1].parts.map(\.watts) == [60, 20] && p.scale == 80 && p.bars[0].room == 65)
        #expect(p.legend.map(\.text) == ["From the charger", "From the battery, 20 W"])
        #expect(p.say == "This Mac is using 20 W more than it gets. A charger of 96 W or more would cover it.")
        #expect(BatteryPowerText.make(mac(90))?.say == nil)
        #expect(BatteryText.stats(mac(30, fall: falling)).map(\.value) == ["30", "1:15", "87", "208"])
        #expect(BatteryText.stats(mac(30, fall: falling)).map(\.label).prefix(2) == ["Plugged in, losing charge", "Until empty"])
        #expect(BatteryText.summary(mac(30, fall: falling), drawWatts: nil, parts: []) == "Your charger can't keep up, so the battery is running down.")
    }
    @Test func chargingFullAndUnplugged() {
        let p = BatteryPowerText.make(mac(79, watts: 96, PowerFlow(incoming: 88, used: 34)))!
        #expect(p.legend.map(\.text) == ["Used by this Mac", "Into the battery, 54 W"] && p.say == nil && p.bars[0].parts.map(\.source) == [.charger, .battery])
        #expect(BatteryPowerText.make(mac(100, watts: 96, PowerFlow(incoming: 34, used: 34)))?.legend.map(\.text) == ["Used by this Mac"])
        let b = BatteryPowerText.make(mac(63, plugged: false, watts: nil, PowerFlow(incoming: nil, used: 14), charging: false))!
        #expect(b.note == "Not plugged in" && b.bars.map(\.total) == [14] && b.legend.map(\.text) == ["From the battery"])
        #expect(BatteryPowerText.make(mac(63, plugged: false, watts: nil, nil, charging: false)) == nil)
    }
    @Test func notReported() {
        let f = ChargeFall(since: at(16, 20), from: 63, low: 30, minutesLeft: 75)
        #expect(BatteryPowerText.make(mac(30, nil, fall: f))?.rows.map(\.value) == ["65 W", "This Mac does not report it"])
        #expect(BatteryPowerText.make(mac(30, PowerFlow(incoming: 0, used: 14)))?.rows.last?.value == "Measuring")
        #expect(BatteryText.summary(mac(30, nil, fall: f), drawWatts: nil, parts: []) == "The battery is running down even though this Mac is plugged in.")
    }
    @Test func lowButChargingIsNotCalledFine() {
        #expect(BatteryText.summary(mac(8, PowerFlow(incoming: 60, used: 30)), drawWatts: nil, parts: []) == "This Mac is healthy.")
    }
}
