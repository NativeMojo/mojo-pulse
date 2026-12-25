import Foundation
import Testing
@testable import MojoPulse

/// Says whatever a test puts in `now`.
@MainActor private final class Stub: MultiDetector {
    let id = "stub"
    var now: [Incident] = []
    func evaluateAll(signals: Signals) -> [Incident] { now.map { i in Incident(category: i.category, severity: i.severity, detectorID: i.detectorID, templateKey: i.templateKey, context: i.context, signature: i.signature, startedAt: signals.timestamp, reopenWindow: i.reopenWindow) } }
}

/// The engine with a judge, one stub detector and everything it announced.
@MainActor private final class Court {
    let stub = Stub(), feedback = InMemoryFeedbackStore(), log = RecordingPersistence(), memory: AlertMemory
    private(set) var engine: DetectorEngine!
    private(set) var told: [Incident] = [], red: [Incident] = []

    init(_ past: [IncidentRecord] = [], defaults: UserDefaults? = nil, others: Set<String> = []) {
        memory = AlertMemory(load: { (past.reversed(), [:]) }, defaults: defaults)
        let judge = AlertJudge(memory: memory)
        judge.others = { i in (i.context["name"] ?? i.context["topCPU"]).flatMap { others.contains($0) ? 20 : nil } }
        engine = DetectorEngine(detectors: [], multiDetectors: [stub], feedback: feedback, persistence: log, judge: judge)
        engine.onIncidentOpened = { [weak self] in self?.told.append($0) }
        engine.onIncidentEscalated = { [weak self] in self?.red.append($0) }
    }
    /// Holds `i` from `start` for `length`, one reading every 5 s.
    func hold(_ i: [Incident], from start: TimeInterval = 0, for length: TimeInterval) {
        stub.now = i
        for t in stride(from: start, through: start + length, by: 5) { engine.tick(signals: signals(at: t)) }
    }
    func clear(at t: TimeInterval) { stub.now = []; engine.tick(signals: signals(at: t)) }
    var shown: [String] { engine.activeIncidents.map(\.templateKey) }
}

private func found(_ template: String, _ detector: String, _ context: [String: String] = [:], _ signature: String? = nil, _ category: IncidentCategory = .cpu, _ severity: IncidentSeverity = .watch, reopen: TimeInterval = 0) -> Incident {
    Incident(category: category, severity: severity, detectorID: detector, templateKey: template, context: context, signature: signature ?? template, startedAt: t0, reopenWindow: reopen)
}
private func busy(_ app: String) -> Incident { found("cpu.runaway", "cpu.runaway", ["name": app], "cpu:runaway:\(app)", reopen: 1800) }
private func port(_ project: String, _ signature: String = "a", away: Bool = false) -> Incident {
    found("security.devServerExposed", "security.unexpectedListener", ["process": "node", "script": "/srv/\(project)/server.js", "path": "/opt/homebrew/bin/node"].merging(away ? ["away": "Café"] : [:]) { $1 },
          "security:listeners:\(away ? "away:" : "")\(signature)", .security, away ? .issue : .watch)
}
private func before(_ i: Incident, days: Double, minutes: Double, _ extra: [String: String] = [:]) -> IncidentRecord {
    let start = t0.addingTimeInterval(-days * 86_400)
    return IncidentRecord(id: UUID(), signature: i.signature, category: i.category, severity: i.severity, detectorID: i.detectorID, templateKey: i.templateKey,
                          startedAt: start, endedAt: start.addingTimeInterval(minutes * 60), context: i.context.merging(extra) { $1 })
}

@Suite @MainActor struct AlertJudgeTests {
    // MARK: Busy apps

    @Test func aBusyAppIsToldOnceItHasLasted() {
        let c = Court()
        c.hold([busy("Xcode")], for: 9 * 60)
        #expect(c.told.isEmpty && c.shown.isEmpty)
        #expect(c.log.started.count == 1 && c.log.started[0].context["quiet"] == "short")   // still in the history
        c.hold([busy("Xcode")], from: 9 * 60 + 5, for: 10 * 60)
        #expect(c.told.count == 1 && c.shown == ["cpu.runaway"])
        #expect(c.engine.activeIncidents[0].context["quiet"] == nil)
    }

    @Test func whatIsNormalForAnAppIsLearned() {
        let c = Court((1...6).map { before(busy("Xcode"), days: Double($0), minutes: 5) })
        c.hold([busy("Xcode"), busy("Stuck")], for: 12 * 60)
        #expect(c.told.map { $0.context["name"] } == ["Stuck"])   // new to this Mac: 10 minutes is enough
        c.hold([busy("Xcode"), busy("Stuck")], from: 12 * 60 + 5, for: 4 * 60)
        #expect(c.told.count == 2 && c.told.last?.context["usual"] == "300" && c.told.last?.context["times"] == "6")   // three times its usual
    }

    // MARK: What other Macs see

    @Test func aNewAppThatIsBusyEverywhereWaitsHalfAnHour() {
        let c = Court(others: ["Google Chrome"])
        c.hold([busy("Google Chrome"), busy("Stuck")], for: 12 * 60)
        #expect(c.told.map { $0.context["name"] } == ["Stuck"])
        c.hold([busy("Google Chrome")], from: 12 * 60 + 5, for: 17 * 60)
        #expect(c.told.count == 1)
        c.hold([busy("Google Chrome")], from: 29 * 60 + 10, for: 2 * 60)
        #expect(c.told.count == 2)   // much longer than that is worth a look, however common
    }

    @Test func thisMacsOwnHabitComesBeforeOtherMacs() {
        let c = Court((1...6).map { before(busy("Xcode"), days: Double($0), minutes: 5) }, others: ["Xcode"])
        c.hold([busy("Xcode")], for: 16 * 60)
        #expect(c.told.count == 1)
    }

    @Test func aBusyMacWaitsOnlyWhenNothingElseIsWrong() {
        func load(_ parts: String, _ severity: IncidentSeverity = .watch) -> Incident { found("cpu.sustained.watch", "load", ["parts": parts, "topCPU": "mediaanalysisd"], "load", .cpu, severity) }
        let quiet = Court(others: ["mediaanalysisd"]); quiet.hold([load("cpu")], for: 20 * 60)
        #expect(quiet.told.isEmpty && quiet.memory.kept(now: t0.addingTimeInterval(20 * 60)).map(\.key) == ["others|mediaanalysisd"])
        quiet.hold([load("cpu")], from: 20 * 60 + 5, for: 12 * 60); #expect(quiet.told.count == 1)
        let hot = Court(others: ["mediaanalysisd"]); hot.hold([load("cpu,heat")], for: 7 * 60); #expect(hot.told.count == 1)
        let bad = Court(others: ["mediaanalysisd"]); bad.hold([load("cpu", .issue)], for: 7 * 60); #expect(!bad.told.isEmpty)
        let asked = Court(others: ["mediaanalysisd"]); asked.memory.tell("others|mediaanalysisd", true); asked.hold([load("cpu")], for: 7 * 60); #expect(asked.told.count == 1)
    }

    @Test func otherMacsNeverQuietSecurity() {
        let c = Court(others: ["Docker"])
        c.hold([found("security.impersonation", "security.impersonation", ["name": "Docker"], nil, .security, .issue)], for: 60)
        #expect(c.told.count == 1)
    }

    @Test func aSleepingMacIsNotABusyOne() {
        let c = Court()
        c.hold([busy("Xcode")], for: 60)
        c.hold([busy("Xcode")], from: 8 * 3600, for: 60)
        #expect(c.told.isEmpty)
    }

    @Test func pausesDoNotCount() {
        let c = Court()
        for n in 0..<8 { c.hold([busy("Xcode")], from: Double(n) * 600, for: 60); c.clear(at: Double(n) * 600 + 65) }
        #expect(c.told.isEmpty && c.log.started.count == 1)   // one event of 8 minutes in 80
    }

    // MARK: Ports

    @Test func anOpenPortIsToldTheFirstTimeOnly() {
        let c = Court([before(port("shop"), days: 3, minutes: 60)])
        c.hold([port("shop", "b"), port("blog", "c")], for: 10)
        #expect(c.told.map(\.signature) == ["security:listeners:c"])
        #expect(c.log.started.first { $0.signature.hasSuffix(":b") }?.context["quiet"] == "seen")
        c.hold([port("blog", "c")], from: 15, for: 600)
        #expect(c.shown.count == 1)   // told stays told until it is over
    }

    @Test func onOpenWiFiItIsToldAgainEvenWhenAllowed() {
        let c = Court([before(port("shop"), days: 3, minutes: 60)])
        c.feedback.record(.mutedForever, signature: "security:listeners:a", evidenceAt: nil, now: t0)
        c.hold([port("shop", "a", away: true)], for: 10)
        #expect(c.told.count == 1)
    }

    @Test func thePortDetectorAsksPerPlace() {
        let l = ListenerItem(process: "node", port: 3000, path: "/opt/homebrew/bin/node", command: "node /srv/shop/server.js", scriptPath: "/srv/shop/server.js")
        func open(_ security: WiFiSecurity) -> WiFiSnapshot { WiFiSnapshot(interfaceName: "en0", ssid: "Café", security: security, rssi: -50, vpnActive: false, vpnInterface: nil) }
        let home = UnexpectedListenerDetector().evaluateAll(signals: signals(wifi: open(.wpa2), security: security(listeners: [l])))[0]
        let away = UnexpectedListenerDetector().evaluateAll(signals: signals(wifi: open(.none), security: security(listeners: [l])))[0]
        #expect(home.severity == .watch && home.context["away"] == nil && away.severity == .issue && away.context["away"] == "Café")
        #expect(home.signature != away.signature)
        let allowed = UnexpectedListenerDetector { s, _ in s == home.signature }.evaluateAll(signals: signals(wifi: open(.none), security: security(listeners: [l])))
        #expect(allowed.map(\.severity) == [.watch])
    }

    // MARK: Never kept quiet

    @Test func realDangerAlwaysGetsThrough() {
        let fake = found("security.impersonation", "security.suspectProcess", ["name": "Slack", "path": "/Users/x/target/debug/Slack"], "s", .security, .issue)
        let wall = found("security.firewallOff", "security.firewall", [:], "security:firewall:off", .security)
        let c = Court((1...9).flatMap { [before(fake, days: Double($0), minutes: 5), before(wall, days: Double($0), minutes: 5)] })
        c.hold([fake, wall], for: 5)
        #expect(c.told.count == 2 && c.shown == ["security.impersonation", "security.firewallOff"])
    }

    // MARK: Programs, startup items, crashes

    private func odd(_ path: String, runBy: String? = nil) -> Incident {
        found("security.suspectProcess", "security.suspectProcess", ["name": "helper", "path": path].merging(runBy.map { ["runBy": $0] } ?? [:]) { $1 }, path, .security)
    }
    @Test func developerToolsAreNotStrangers() {
        let c = Court()
        c.hold([odd("/Users/x/app/target/debug/helper"), odd("/private/tmp/a/helper", runBy: "zsh ‹ Terminal"), odd("/Users/x/Downloads/helper", runBy: "Finder"), odd("/usr/libexec/helper")], for: 10)
        #expect(c.told.map(\.signature) == ["/Users/x/Downloads/helper"])
        #expect(c.log.started.compactMap { $0.context["by"] }.sorted() == ["folder", "macOS", "zsh"])
    }

    @Test func aStartupItemIsNewOnlyOnceUnlessItsProgramChanges() {
        func item(_ content: String) -> Incident { found("security.persistenceNew", "security.persistenceNew", ["name": "com.docker", "content_keys": content], "p", .security) }
        let past = [before(item("one"), days: 8, minutes: 60)]
        let same = Court(past), changed = Court(past)
        same.hold([item("one")], for: 5); changed.hold([item("two")], for: 5)
        #expect(same.told.isEmpty && changed.told.count == 1)
    }

    @Test func onlyRealAppsThatCrashAreTold() {
        func crash(_ app: String, _ path: String?) -> Incident { found("event.crash", "event.crash", ["app": app].merging(path.map { ["path": $0] } ?? [:]) { $1 }, "event:crash:\(app)", .app) }
        let c = Court()
        c.hold([crash("Pages", "/Applications/Pages.app/Contents/MacOS/Pages"), crash("node", "/opt/homebrew/bin/node"), crash("Dev", "/Users/x/app/.build/Dev.app/Contents/MacOS/Dev"), crash("agent", nil)], for: 5)
        #expect(c.told.map { $0.context["app"] } == ["Pages"])
    }

    // MARK: Restarts

    private func restart(_ daysAgo: Double, shift: Double = 0) -> Incident {
        let at = Int(t0.timeIntervalSince1970 - daysAgo * 86_400 + shift)
        return found("event.panic", "event.panic", ["evidence_ts": "\(at)"], "event:panic:\(at)", .system, .issue)
    }
    @Test func oneRestartWithTwoDatesIsOneAlert() {
        let c = Court([before(restart(0.1), days: 0.1, minutes: 600)])
        c.hold([restart(0.1, shift: 1500)], for: 5)
        #expect(c.told.isEmpty && c.log.started.isEmpty)
    }
    @Test func restartsThatKeepComingAreAPattern() {
        let c = Court([60, 10, 5].map { before(restart($0), days: $0, minutes: 600) })
        c.hold([restart(0)], for: 5)
        #expect(c.told.first?.context["times"] == "3" && c.told.first?.context["days"] == "10")
        let once = Court([before(restart(60), days: 60, minutes: 600)])
        once.hold([restart(0)], for: 5)
        #expect(once.told.count == 1 && once.told[0].context["times"] == nil)
    }

    // MARK: Internet

    @Test func shortDropsStayInTheHistory() {
        func off() -> Incident { found("network.offline", "internet", ["parts": "network.offline"], "internet", .network, .issue, reopen: 900) }
        let c = Court()
        c.hold([off()], for: 90); c.clear(at: 95)
        #expect(c.told.isEmpty && c.log.started.count == 1)
        c.hold([off()], from: 4000, for: 125)
        #expect(c.told.count == 1)
    }

    // MARK: The user's word

    @Test func alertMeWinsOverEverything() throws {
        let store = try #require(UserDefaults(suiteName: "alert-\(UUID())"))
        let c = Court([before(port("shop"), days: 3, minutes: 60)], defaults: store)
        c.hold([port("shop")], for: 5)
        #expect(c.told.isEmpty)
        let kept = c.memory.kept(now: t0.addingTimeInterval(10))
        #expect(kept.count == 1 && kept[0].last.quiet == .seen)
        c.memory.tell(kept[0].key, true)
        c.hold([port("shop")], from: 10, for: 5)
        #expect(c.told.count == 1 && c.memory.kept(now: t0.addingTimeInterval(20)).isEmpty)
        #expect(AlertMemory(defaults: store).alwaysTell == [kept[0].key])   // survives a restart
    }

    @Test func aDismissedSlowdownStaysQuietForADayUnlessItGetsSerious() {
        func full(_ s: IncidentSeverity, _ at: TimeInterval) -> Incident { found("memory.warn", "load", ["evidence_ts": "\(Int(t0.timeIntervalSince1970 + at))"], "load", .memory, s, reopen: 900) }
        let c = Court()
        c.hold([full(.watch, 0)], for: 400)
        c.engine.recordFeedback(.dismissed, for: c.engine.activeIncidents[0], now: t0.addingTimeInterval(400))
        c.hold([full(.watch, 0)], from: 405, for: 400)
        #expect(c.shown.isEmpty)
        c.hold([full(.watch, 5000)], from: 5000, for: 400)            // the next time, the same day
        #expect(c.shown.isEmpty && c.told.count == 1)
        c.clear(at: 5405)
        c.hold([full(.issue, 9000)], from: 9000, for: 400)            // and now it is serious
        #expect(c.told.count == 2)
        c.clear(at: 9405)
        c.hold([full(.watch, 90_000)], from: 90_000, for: 400)        // the next day
        #expect(c.told.count == 3)
    }

    @Test func whatTheUserDidIsKept() {
        let c = Court()
        c.hold([busy("Docker")], for: 11 * 60)
        c.engine.did("quit", about: "cpu:runaway:Docker", now: t0.addingTimeInterval(700))
        c.hold([busy("Docker")], from: 705, for: 10)
        #expect(c.engine.activeIncidents.first?.context["did"] == "quit")
        c.clear(at: 720)
        let last = c.memory.events("cpu|Docker").last
        #expect(last?.context["did"] == "quit" && last?.end == t0.addingTimeInterval(720) && (650...720).contains(last?.busy ?? 0))
    }

    // MARK: After a restart of Pulse

    @Test func aRestartDoesNotTurnQuietIntoTold() {
        let c = Court()
        func open(_ i: Incident, _ told: Bool) -> Incident { Incident(category: i.category, severity: i.severity, detectorID: i.detectorID, templateKey: i.templateKey, context: i.context.merging(told ? ["told": "1"] : [:]) { $1 }, signature: i.signature, startedAt: t0.addingTimeInterval(-7200)) }
        c.engine.resume([open(busy("Xcode"), false), open(port("shop"), true)])
        #expect(c.shown == ["security.devServerExposed"])
        c.hold([busy("Xcode"), port("shop")], for: 60)
        #expect(c.told.isEmpty && c.shown == ["security.devServerExposed"])
    }

    @Test func anUnreadableHistorySaysSo() {
        struct Bad: Error {}
        #expect(AlertMemory(load: { throw Bad() }).failed)
        #expect(!AlertMemory(load: { ([], [:]) }).failed)
    }

    @Test func eventsWithShortPausesAreOneRun() {
        let c = Court([before(busy("a"), days: 1, minutes: 5), before(busy("a"), days: 1 - 20.0 / 1440, minutes: 5), before(busy("a"), days: 0.5, minutes: 5)])
        let runs = c.memory.runs("cpu|a")
        #expect(runs.count == 2 && runs[0].busy == 600 && runs[0].ids.count == 2)
        #expect(c.memory.usual("cpu|a", besides: UUID()) == nil)
    }
}

@Suite @MainActor struct AlertStoryTests {
    private func mac(cpu: Double = 10, memory: MemoryPressure = .normal, swap: UInt64 = 0) -> SystemSnapshot {
        SystemSnapshot(cpuPercent: cpu, memoryPressure: memory, memoryUsedBytes: 63 << 30, memoryTotalBytes: 64 << 30, swapUsedBytes: swap, swapTotalBytes: 0, battery: nil,
                       diskFreeBytes: 0, diskTotalBytes: 0, netBytesInPerSec: 0, netBytesOutPerSec: 0, thermal: SystemSnapshot.empty.thermal, engines: SystemSnapshot.empty.engines)
    }

    @Test func aFullMacIsOneStory() {
        let b = Bench([LoadDetector()])
        for t in stride(from: 0.0, through: 120, by: 5) { b.tick(signals(at: t, system: mac(cpu: 97, memory: .warn, swap: 9 << 30))) }
        #expect(b.opened.count == 1 && b.engine.activeIncidents.count == 1)
        let i = b.engine.activeIncidents[0]
        #expect(i.templateKey == "memory.warn" && i.severity == .watch && i.isLoud && i.context["parts"] == "memory,swap,cpu" && i.context["swap"] == "9.0 GB")
        // The memory frees up, the processor is still busy: the same story goes on.
        for t in stride(from: 125.0, through: 200, by: 5) { b.tick(signals(at: t, system: mac(cpu: 97))) }
        #expect(b.log.started.count == 1 && b.engine.activeIncidents[0].category == .cpu)
    }

    @Test func oldMutesStillCount() {
        let b = Bench([LoadDetector { s, _ in s == "memory:warn" || s == "load:app:Docker" }])
        for t in stride(from: 0.0, through: 60, by: 5) { b.tick(signals(at: t, system: mac(memory: .warn))) }
        #expect(b.opened.isEmpty)
        #expect(AlertWords.appName("Docker (18 GB)") == "Docker" && AlertWords.appName("Docker") == "Docker")
    }

    @Test func aStoryBeginsAgainAfterItWasOver() {
        var s = Story(gap: 900)
        s.hold(red: false, at: t0); let first = s.evidence
        s.hold(red: false, at: t0.addingTimeInterval(600)); #expect(s.evidence == first)
        s.hold(red: true, at: t0.addingTimeInterval(700)); #expect(s.evidence != first)
        s.hold(red: false, at: t0.addingTimeInterval(5000)); #expect(s.redSince == nil && s.since == t0.addingTimeInterval(5000))
    }

    @Test func badInternetIsOneStory() {
        let poor = SentinelSnapshot(findings: [.init(kind: .latency, network: "Home", from: 20, to: 200, since: t0), .init(kind: .loss, network: "Home", from: 0, to: 4, since: t0.addingTimeInterval(30))])
        func s(_ t: TimeInterval, _ r: ReachabilityMonitor.State) -> Signals {
            Signals(timestamp: t0.addingTimeInterval(t), thermalState: .nominal, reachability: r, system: .empty, wifi: .initial, security: .empty, processes: .empty, events: .empty, lan: .empty, connections: .empty, sentinel: poor, safety: nil)
        }
        let b = Bench([InternetDetector()])
        b.tick(s(60, .online))
        #expect(b.opened.map(\.templateKey) == ["network.degrade.loss"] && b.opened[0].startedAt == t0)
        for t in stride(from: 65.0, through: 100, by: 5) { b.tick(s(t, .offline)) }
        #expect(b.engine.activeIncidents.map(\.templateKey) == ["network.offline"] && b.log.started.count == 1 && b.escalated.count == 1)
    }

    // MARK: Router

    @Test func guestWiFiIsNotAnAttack() {
        func check(_ owners: [String: String], changed: Bool = false) -> SafetyCheck { NetworkSafetyEngine.arpCheck(gateway: "10.0.0.1", owners: owners, routerChanged: changed) }
        let gw = "b0:a7:b9:00:00:01", other = "3c:22:fb:00:00:02"
        #expect(check(["10.0.0.1": gw, "10.0.0.5": other]).status == .pass)
        let hotel = check(["10.0.0.1": gw, "10.0.0.5": gw, "10.0.0.6": gw, "10.0.0.7": gw], changed: true)
        #expect(hotel.status == .pass && hotel.lookedOdd)
        #expect(check(["10.0.0.1": gw, "10.0.0.254": gw]).status == .pass)            // a router with two addresses
        #expect(check(["10.0.0.1": gw, "10.0.0.5": gw], changed: true).status == .fail) // took over the router's address
        #expect(check([:]).status == .info)
    }

    @Test func meshPointsAreTheSameRouter() {
        #expect(GatewayMACDetector.sameMaker("ac:a7:f1:00:4c:cc", "ac:a7:f1:00:4b:ee"))
        #expect(GatewayMACDetector.sameMaker("ae:a7:f1:00:4c:cc", "ac:a7:f1:00:4b:ee"))   // its guest network
        #expect(!GatewayMACDetector.sameMaker("3c:22:fb:00:00:02", "ac:a7:f1:00:4b:ee"))
    }

    // MARK: Disk, battery, fake apps

    @Test("Red is about room left, not percent", arguments: [(40.0, 4000.0, nil), (18.0, 4000.0, "disk.low"), (4.0, 4000.0, "disk.critical"), (14.0, 128.0, nil), (12.0, 128.0, "disk.low")] as [(Double, Double, String?)])
    func disk(free: Double, total: Double, expected: String?) {
        let s = SystemSnapshot(cpuPercent: 0, memoryPressure: .normal, memoryUsedBytes: 0, memoryTotalBytes: 0, swapUsedBytes: 0, swapTotalBytes: 0, battery: nil,
                               diskFreeBytes: UInt64(free * StorageSize.gigabyte), diskTotalBytes: UInt64(total * StorageSize.gigabyte), netBytesInPerSec: 0, netBytesOutPerSec: 0,
                               thermal: SystemSnapshot.empty.thermal, engines: SystemSnapshot.empty.engines)
        #expect(DiskDetector().evaluate(signals: signals(system: s))?.templateKey == expected)
    }

    @Test func chromesOwnTestBuildIsNotAFake() {
        let info = TrustInfo(label: .adhoc, teamID: nil, hardenedRuntime: false, notarized: false), name = "Google Chrome for Testing"
        #expect(TrustEvaluator.impersonatedBrand(name: name, info: info, path: NSHomeDirectory() + "/Library/Caches/ms-playwright/chromium-1/\(name).app") == nil)
        #expect(TrustEvaluator.impersonatedBrand(name: name, info: info, path: NSHomeDirectory() + "/Downloads/\(name).app") == "Google Chrome")
        #expect(TrustEvaluator.impersonatedBrand(name: "Google Chrome", info: info, path: NSHomeDirectory() + "/Library/Caches/ms-playwright/Google Chrome.app") == "Google Chrome")
    }
}
