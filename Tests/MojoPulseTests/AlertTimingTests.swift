import Foundation
import Testing
@testable import MojoPulse

private func cpu(_ percent: Double) -> SystemSnapshot {
    let e = SystemSnapshot.empty
    return SystemSnapshot(
        cpuPercent: percent, memoryPressure: .normal, memoryUsedBytes: 0, memoryTotalBytes: 0,
        swapUsedBytes: 0, swapTotalBytes: 0, battery: nil, diskFreeBytes: 0, diskTotalBytes: 0,
        netBytesInPerSec: 0, netBytesOutPerSec: 0, thermal: e.thermal, engines: e.engines)
}

@Suite @MainActor struct CPUAlertTests {
    /// Feeds `percent` every `step` seconds and returns the time it ended at.
    @discardableResult
    private func run(_ bench: Bench, from start: TimeInterval, for length: TimeInterval,
                     every step: TimeInterval = 5, _ percent: (TimeInterval) -> Double) -> TimeInterval {
        var t = start
        while t <= start + length { bench.tick(signals(at: t, system: cpu(percent(t)))); t += step }
        return t
    }
    private func bench() -> Bench {
        let ignored = InMemoryFeedbackStore()
        return Bench([CPUDetector(isIgnored: { ignored.isSuppressed(signature: $0, evidenceAt: nil, now: $1) })])
    }

    @Test("Opens after 30 s of load however often it's sampled", arguments: [1.0, 2.0, 5.0])
    func opensOnTimeNotSamples(step: TimeInterval) {
        let early = bench(), late = bench()
        run(early, from: 0, for: 20, every: step) { _ in 90 }
        #expect(early.opened.isEmpty)
        run(late, from: 0, for: 35, every: step) { _ in 90 }
        #expect(late.opened.count == 1)
        #expect(late.opened.first?.severity == .watch)
    }

    @Test func hoveringAroundTheThresholdIsOneAlert() {
        let b = bench()
        run(b, from: 0, for: 1800) { t in Int(t / 60) % 2 == 0 ? 97 : 78 }
        #expect(b.opened.count == 1)
        #expect(b.log.closed.isEmpty)
    }

    @Test func swingingBetweenBusyAndPeggedIsOneAlertAndOneNotification() {
        let b = bench()
        run(b, from: 0, for: 1800) { t in Int(t / 120) % 2 == 0 ? 99 : 80 }
        #expect(b.log.started.count == 1)
        #expect(b.opened.count + b.escalated.count == 2)   // one yellow, one red
    }

    @Test func repeatedBurstsContinueOneEvent() {
        let b = bench()
        run(b, from: 0, for: 3600) { t in Int(t / 180) % 2 == 0 ? 92 : 10 }
        #expect(b.log.started.count == 1)
        #expect(b.log.closed.count > 5)
    }

    @Test func closesWhenLoadDrops() {
        let b = bench()
        let t = run(b, from: 0, for: 60) { _ in 92 }
        run(b, from: t, for: 40) { _ in 20 }
        #expect(b.engine.activeIncidents.isEmpty)
    }

    @Test func loadBeforeSleepDoesNotCount() {
        let b = bench()
        run(b, from: 0, for: 25) { _ in 100 }
        run(b, from: 8 * 3600, for: 25) { _ in 100 }
        #expect(b.opened.isEmpty)
    }

    @Test("Mutes from when watch and issue were separate still apply")
    func legacyMutes() {
        let feedback = InMemoryFeedbackStore()
        feedback.record(.mutedForever, signature: "cpu:sustained:watch", evidenceAt: nil, now: t0)
        let b = Bench([CPUDetector(isIgnored: { feedback.isSuppressed(signature: $0, evidenceAt: nil, now: $1) })])
        run(b, from: 0, for: 120) { _ in 90 }
        #expect(b.opened.isEmpty)
        run(b, from: 125, for: 120) { _ in 100 }
        #expect(b.opened.map(\.severity) == [.issue])
    }
}

@Suite struct TimeWindowTests {
    @Test func unevenSamplesAreWeightedByTime() throws {
        var w = TimeWindow(length: 60)
        w.add(0, at: t0)
        w.add(100, at: t0.addingTimeInterval(20))
        for i in 1...10 { w.add(0, at: t0.addingTimeInterval(20 + Double(i))) }
        #expect(try abs(#require(w.average(over: 30)) - 66.7) < 0.1)
    }

    @Test func needsAFullWindow() {
        var w = TimeWindow(length: 60)
        w.add(100, at: t0)
        w.add(100, at: t0.addingTimeInterval(10))
        #expect(w.average(over: 30) == nil)
        #expect(w.average(over: 10) == 100)
    }
}

@Suite @MainActor struct RunawayTests {
    private func proc(_ pid: Int, _ name: String, _ percent: Double) -> ProcInfo {
        ProcInfo(pid: pid, name: name, path: "/u/\(name)", cpuPercent: percent, memoryBytes: 0)
    }
    private func snapshot(at t: TimeInterval, _ hot: [ProcInfo]) -> ProcessSnapshot {
        var s = ProcessSnapshot.empty
        s.sampled = true
        s.hot = hot
        s.sampledAt = t0.addingTimeInterval(t)
        return s
    }
    private func bench() -> Bench { Bench(multi: { _ in [RunawayProcessDetector(isEnabled: { true })] }) }
    private func run(_ b: Bench, _ times: StrideTo<Double>, _ hot: (Double) -> [ProcInfo]) {
        for t in times { b.tick(signals(at: t, processes: snapshot(at: t, hot(t)))) }
    }

    @Test func oneStuckProcessAlerts() {
        let b = bench()
        run(b, stride(from: 0, to: 60, by: 10)) { _ in [proc(1, "stuck", 100)] }
        #expect(b.opened.isEmpty)
        run(b, stride(from: 60, to: 80, by: 10)) { _ in [proc(1, "stuck", 100)] }
        #expect(b.opened.count == 1)
        #expect(b.opened.first?.signature == "cpu:runaway:stuck")
    }

    @Test("A compile of many short processes with one name is not a runaway")
    func compile() {
        let b = bench()
        run(b, stride(from: 0, to: 900, by: 10)) { t in
            let base = Int(t / 30) * 10
            return (0..<8).map { proc(base + $0, "clang", 100) }
        }
        #expect(b.opened.isEmpty)
    }

    @Test func dippingBelowTheOpeningLevelKeepsItOpen() {
        let b = bench()
        run(b, stride(from: 0, to: 600, by: 10)) { t in [proc(1, "stuck", t > 60 && Int(t / 10) % 2 == 0 ? 60 : 95)] }
        #expect(b.opened.count == 1)
        #expect(b.log.closed.isEmpty)
        run(b, stride(from: 600, to: 620, by: 10)) { _ in [] }
        #expect(b.engine.activeIncidents.isEmpty)
    }

    @Test func aReusedPidStartsOver() {
        let b = bench()
        run(b, stride(from: 0, to: 50, by: 10)) { _ in [proc(1, "a", 100)] }
        run(b, stride(from: 50, to: 100, by: 10)) { _ in [proc(1, "b", 100)] }
        #expect(b.opened.isEmpty)
    }

    @Test func rereadingOneSampleDoesNotAdvanceTheClock() {
        let b = bench()
        let s = snapshot(at: 0, [proc(1, "a", 100)])
        for t in stride(from: 0.0, to: 60, by: 2) { b.tick(signals(at: t, processes: s)) }
        #expect(b.opened.isEmpty)
    }

    @Test func timeAsleepDoesNotCount() {
        let b = bench()
        run(b, stride(from: 0, to: 30, by: 10)) { _ in [proc(1, "a", 100)] }
        run(b, stride(from: 7200, to: 7230, by: 10)) { _ in [proc(1, "a", 100)] }
        #expect(b.opened.isEmpty)
    }
}

@Suite @MainActor struct OfflineTests {
    private func run(_ b: Bench, _ times: [TimeInterval], _ state: ReachabilityMonitor.State) {
        for t in times { b.tick(signals(at: t, reachability: state)) }
    }

    @Test func aShortDropIsSilent() {
        let b = Bench([NetworkDetector()])
        run(b, [0, 5, 10, 15], .offline)
        run(b, [18], .online)
        run(b, [20, 25, 30], .offline)
        #expect(b.opened.isEmpty)
    }

    @Test func aRealOutageAlertsFromWhenItBegan() {
        let b = Bench([NetworkDetector()])
        run(b, [0, 5, 10, 15, 20], .offline)
        #expect(b.opened.map(\.startedAt) == [t0])
        run(b, [25], .online)
        #expect(b.engine.activeIncidents.isEmpty)
    }

    @Test func wakingFromSleepRestartsTheDelay() {
        let b = Bench([NetworkDetector()])
        run(b, [0, 5], .offline)
        run(b, [3600, 3605, 3610], .offline)
        #expect(b.opened.isEmpty)
        run(b, [3615, 3620], .offline)
        #expect(b.opened.count == 1)
    }
}

@Suite @MainActor struct EventAlertTests {
    private func events(crashes: [CrashGroup] = [], updates: [String] = []) -> SystemEventsSnapshot {
        var e = SystemEventsSnapshot.empty
        e.scanned = true
        e.crashes = crashes
        e.pendingUpdates = updates
        return e
    }

    @Test func aSingleCrashClearsBeforeRepeatedOnes() {
        let b = Bench(multi: { _ in [CrashDetector()] })
        let once = CrashGroup(app: "once", count: 1, firstCrash: t0, lastCrash: t0)
        let often = CrashGroup(app: "often", count: 3, firstCrash: t0, lastCrash: t0)
        #expect(b.tick(signals(at: 3600, events: events(crashes: [once, often]))).count == 2)
        let later = b.tick(signals(at: 5 * 3600, events: events(crashes: [once, often])))
        #expect(later.map { $0.context["app"] } == ["often"])
    }

    @Test func simulatorCrashesAreRecognised() {
        #expect(SystemEventsScanner.isSimulated(["platform": 7]))
        #expect(SystemEventsScanner.isSimulated(["platform": 1, "is_simulated": 1]))
        #expect(!SystemEventsScanner.isSimulated(["platform": 1]))
        #expect(!SystemEventsScanner.isSimulated([:]))
    }

    @Test("Dismissed updates come back only when the list gains one")
    func updates() {
        let b = Bench([UpdateDetector()])
        let card = b.tick(signals(events: events(updates: ["os 1", "tools 2"])))[0]
        b.engine.recordFeedback(.dismissed, for: card, now: t0)
        #expect(b.tick(signals(at: 7 * 86_400, events: events(updates: ["os 1", "tools 2"]))).isEmpty)
        #expect(b.tick(signals(at: 7 * 86_400, events: events(updates: ["tools 2"]))).isEmpty)
        #expect(b.tick(signals(at: 7 * 86_400, events: events(updates: ["os 2", "tools 2"]))).count == 1)
    }

    @Test func updateIdentityIgnoresTheProductKey() {
        let a = ["Identifier": "os", "Display Version": "1", "Product Key": "x"]
        let b = ["Identifier": "os", "Display Version": "1", "Product Key": "y"]
        #expect(SystemEventsScanner.updateIdentity(a) == SystemEventsScanner.updateIdentity(b))
    }
}

@Suite struct NotificationLimiterTests {
    @Test func aBurstThenAnHourlyRate() {
        var l = NotificationLimiter()
        let first = (0..<10).filter { l.allow("a", at: t0.addingTimeInterval(Double($0))) }
        #expect(first.count == 3)
        let hour = stride(from: 600.0, to: 3600, by: 60).filter { l.allow("a", at: t0.addingTimeInterval($0)) }
        #expect(hour.count == 3)
        let later = l.allow("a", at: t0.addingTimeInterval(3700))
        #expect(later)
    }

    @Test func kindsDoNotShareALimit() {
        var l = NotificationLimiter()
        for _ in 0..<5 { _ = l.allow("a", at: t0) }
        let other = l.allow("b", at: t0)
        #expect(other)
    }
}
