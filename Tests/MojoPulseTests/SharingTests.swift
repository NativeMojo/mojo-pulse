import Foundation
import Testing
@testable import MojoPulse

private let docker = "9BNSXJN65R:com.docker.docker", chrome = "EQHXZ8M8AV:com.google.Chrome", photos = "apple:com.apple.mediaanalysisd"
private let apps = PublicApps(apps: [.init(name: "Docker", software: [docker]), .init(name: "Google Chrome", software: [chrome])])
/// What the test Mac's programs are signed as.
private let signed: @Sendable (String) -> String? = {
    ["/Applications/Docker.app": docker, "/Applications/Google Chrome.app": chrome, "/System/x/mediaanalysisd": photos, "/Applications/Secret Project.app": "ABCDE12345:com.acme.secret"][SoftwareID.target($0) ?? ""]
}

private func rec(_ template: String, _ c: [String: String], days: Double = 1, minutes: Double = 12, _ signature: String? = nil, _ category: IncidentCategory = .cpu) -> IncidentRecord {
    let start = t0.addingTimeInterval(-days * 86_400)
    return IncidentRecord(id: UUID(), signature: signature ?? template, category: category, severity: .watch, detectorID: template, templateKey: template, startedAt: start, endedAt: start.addingTimeInterval(minutes * 60), context: c)
}
private func busy(_ name: String, days: Double = 1, _ extra: [String: String] = [:]) -> IncidentRecord {
    rec("cpu.runaway", ["name": name, "appPath": "/Applications/\(name).app/Contents/MacOS/x"].merging(extra) { $1 }, days: days, "cpu:runaway:\(name)")
}
private typealias Answers = [String: [AlertMemory.Answer]]
@MainActor private func memory(_ r: [IncidentRecord], _ a: Answers = [:]) -> AlertMemory { AlertMemory(load: { (r.sorted { $0.startedAt > $1.startedAt }, a) }, defaults: nil) }
private func answer(_ f: IncidentFeedback, days: Double = 1) -> AlertMemory.Answer { .init(feedback: f, at: t0.addingTimeInterval(-days * 86_400)) }

/// The facts a report would hold, as the lines that are sent.
@MainActor private func lines(_ m: AlertMemory) -> [String] {
    let seen = ShareCount.seen(m, now: t0), ids = Dictionary(uniqueKeysWithValues: seen.compactMap { s in signed(s.path ?? OtherMacs.guess(s.name)).map { (s, $0) } })
    return ShareCount.facts(seen, ids: ids, apps: apps, answers: ShareCount.answers(m, now: t0)).facts.map(\.line)
}

@Suite @MainActor struct ShareCountTests {
    @Test func numbersAreRounded() {
        #expect([1, 2, 5, 6, 400].map { ShareOften($0).rawValue } == ["1", "2-5", "2-5", "6+", "6+"])
    }

    @Test func aWeekOfAlertsBecomesAFewCounts() {
        let load = ["topMemory": "Docker", "topMemoryPath": "/Applications/Docker.app/Contents/MacOS/com.docker.backend", "topCPU": "node", "parts": "cpu,memory"]
        let m = memory((1...6).map { busy("Google Chrome", days: Double($0)) } + [rec("memory.pressure.warning", load, "load"), rec("event.crash", ["app": "Docker", "path": "/Applications/Docker.app/Contents/MacOS/Docker"], days: 2, "crash:Docker")])
        #expect(Set(lines(m)) == ["busy \(chrome) 6+", "memory \(docker) 1", "crash \(docker) 1"])
        #expect(lines(m).first == "busy \(chrome) 6+")   // the most frequent on top
    }

    @Test func aCrashReportThatHidesTheFolderStillNamesTheApp() {
        #expect(lines(memory([rec("event.crash", ["app": "Docker", "path": "/Volumes/VOLUME/*/Docker.app/Contents/MacOS/Docker"], "crash:Docker")])) == ["crash \(docker) 1"])
        #expect(SoftwareID.read(OtherMacs.guess("Safari")) == "apple:com.apple.Safari")
    }

    @Test func onlyThisWeekCounts() {
        #expect(lines(memory([busy("Docker", days: 7.5)])).isEmpty)
        #expect(lines(memory([busy("Docker", days: 6.5)])) == ["busy \(docker) 1"])
    }

    @Test func whatEndedBeforeItMatteredIsNotCounted() {
        #expect(lines(memory([busy("Docker", ["quiet": "short"])])).isEmpty)
        #expect(lines(memory([busy("Docker", ["quiet": "usual"])])) == ["busy \(docker) 1"])   // normal here is worth knowing elsewhere
    }

    @Test func anAppThatIsNotPublicNeverLeaves() {
        let m = memory([busy("Secret Project"), busy("Secret Project", days: 2), busy("notarized-nowhere"), busy("Docker")])
        let seen = ShareCount.seen(m, now: t0), ids = Dictionary(uniqueKeysWithValues: seen.compactMap { s in signed(s.path ?? "").map { (s, $0) } })
        let made = ShareCount.facts(seen, ids: ids, apps: apps, answers: [])
        #expect(made.facts.map(\.line) == ["busy \(docker) 1"] && made.hidden == 3)
    }

    @Test func answersCountByKindOfAlert() {
        let r = [rec("security.unexpectedListener", ["process": "node"], "security:listeners:a", .security), rec("network.offline", [:], "offline", .network), rec("cpu.runaway", ["name": "Secret Project", "quiet": "short"], "cpu:runaway:Secret Project")]
        let m = memory(r, ["security:listeners:a": [answer(.mutedForever)], "offline": [answer(.dismissed), answer(.dismissed, days: 2)], "cpu:runaway:Secret Project": [answer(.dismissed), answer(.dismissed, days: 8)]])
        #expect(Set(lines(m)) == ["allowed open-port 1", "dismissed internet-drop 2-5", "dismissed busy-app 1"])
    }

    @Test func malwareAndFakeAppsAreNeverSentNotEvenAsAnAnswer() {
        let r = ["security.impersonation", "security.xprotectDetection"].map { rec($0, ["name": "Docker", "app": "Docker"], $0, .security) }
        #expect(lines(memory(r, ["security.impersonation": [answer(.mutedForever)], "security.xprotectDetection": [answer(.dismissed)]])).isEmpty)
        for t in r.map(\.templateKey) { #expect(ShareAbout(template: t) == nil && ShareCount.app(template: t, context: ["name": "Docker", "app": "Docker"]) == nil) }
    }

    @Test func aReportHoldsNothingPrivate() throws {
        let secret = ["path": "/Users/sam/Secret/run.sh", "project": "Moonshot", "script": "/Users/sam/Secret/x.py", "ssid": "Sam's Wi-Fi", "ip": "192.168.1.44", "who": "Sam's iPhone", "cmd": "--token abc"]
        let r = [busy("Docker", secret), busy("Moonshot", secret), rec("security.unexpectedListener", secret, "security:listeners:a", .security)]
        let m = memory(r, ["security:listeners:a": [answer(.mutedForever)]])
        let seen = ShareCount.seen(m, now: t0), ids = Dictionary(uniqueKeysWithValues: seen.compactMap { s in signed(s.path ?? "").map { (s, $0) } })
        let facts = ShareCount.facts(seen, ids: ids, apps: apps, answers: ShareCount.answers(m, now: t0)).facts
        let sent = try #require(String(data: JSONEncoder().encode(ShareClient.Report(os: 26, week: ShareCount.week(t0), facts: facts)), encoding: .utf8))
        #expect(facts.count == 2)
        for word in ["sam", "Sam", "Secret", "Moonshot", "Users", "192", "token", "Wi-Fi", "iPhone", "node"] { #expect(!sent.contains(word), "\(word)") }
        let kept = ShareCount.kept(r, hidden: 1)
        #expect(kept.apps == 1 && kept.names == 2 && kept.addresses == 1 && kept.files == 5)
    }

    @Test func theWeekIsTheOneMojoVerifyCounts() {
        func week(_ s: String) -> String { ShareCount.week(ISO8601DateFormatter().date(from: s)!) }
        #expect(week("2026-12-24T12:00:00Z") == "2026-W52")
        #expect(week("2027-01-03T23:59:59Z") == "2026-W53" && week("2027-01-04T00:00:00Z") == "2027-W01")
        #expect(week("2026-12-28T00:30:00+02:00") == "2026-W52")   // still Sunday in UTC
    }

    @Test func aReportIsNeverTooLong() {
        let many = PublicApps(apps: (0..<300).map { .init(name: "App \($0)", software: ["TEAM:app\($0)"]) })
        let seen = (0..<300).map { ShareSeen(kind: .busy, name: "App \($0)", path: nil, times: 1) }
        #expect(ShareCount.facts(seen, ids: Dictionary(uniqueKeysWithValues: seen.enumerated().map { ($1, "TEAM:app\($0)") }), apps: many, answers: []).facts.count == 200)
    }

    @Test func everyKindOfAlertHasWords() { for a in ShareAbout.allCases { #expect(!a.words.isEmpty) } }
}

@Suite struct SoftwareIDTests {
    @Test func aHelperCountsForItsApp() {
        #expect(SoftwareID.target("/Applications/Google Chrome.app/Contents/Frameworks/X.framework/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper") == "/Applications/Google Chrome.app")
        #expect(SoftwareID.target("/usr/libexec/syspolicyd") == "/usr/libexec/syspolicyd")
    }
    @Test func whatRunsTheUsersOwnCodeIsNobodysApp() {
        for p in ["/opt/homebrew/bin/node", "/opt/homebrew/Cellar/python@3.13/3.13.1/bin/python3.13", "/bin/zsh", "/usr/bin/swift", "/Applications/Xcode.app/Contents/Developer/usr/libexec/swift/pm/swiftpm-testing-helper", "relative/path", "/Applications/*.app", ""] { #expect(SoftwareID.target(p) == nil, "\(p)") }
    }
    @Test func aPartOfMacOSIsReadFromItsSignature() {
        #expect(SoftwareID.read("/System/Library/CoreServices/Finder.app") == "apple:com.apple.finder")
        #expect(SoftwareID.read("/nowhere/Nothing.app") == nil)
        #expect(SoftwareID.read("/System/Library/CoreServices/finder.app") == nil)   // a command with the name of an app is not that app
    }
    @Test func theListInTheAppIsReadable() {
        let l = PublicApps.bundled
        #expect(l.apps.count > 20 && l.has(chrome) && l.has(photos) && !l.has("ABCDE12345:com.acme.secret"))
        #expect(l.name(photos) == "Photo analysis, part of macOS" && l.name(chrome) == "Google Chrome")
        for id in l.apps.flatMap(\.software) { #expect(id.range(of: #"^[A-Z0-9]{10}:[A-Za-z0-9.\-]+$"#, options: .regularExpression) != nil, "\(id)") }
        let all = l.apps.flatMap(\.software); #expect(Set(all).count == all.count)
    }
}

// MARK: - The service

/// A MojoVerify that answers what a test tells it to, and notes what it was asked.
private final class Server: @unchecked Sendable {
    private let lock = NSLock()
    private var asked: [(path: String, key: String?, body: String)] = [], answers: [String: [(Int, String)]] = [:], gate: (path: String, wait: @Sendable () async -> Void)?
    static let list = #"{"data":{"macs":60,"apps":[{"name":"Docker","software":["\#(docker)"]},{"name":"Google Chrome","software":["\#(chrome)"]}],"common":[{"kind":"busy","software":"\#(chrome)","seen_on":20},{"kind":"memory","software":"\#(docker)","seen_on":40},{"kind":"busy","software":"\#(photos)","seen_on":20}]}}"#

    var calls: [String] { lock.withLock { asked.map(\.path) } }
    var sent: [(path: String, key: String?, body: String)] { lock.withLock { asked } }
    /// Answers for one path, used up in order; then the usual good answer again. 0 is no answer.
    func say(_ path: String, _ list: (Int, String)...) { lock.withLock { answers[path, default: []] += list } }
    func hold(_ path: String, _ wait: @escaping @Sendable () async -> Void) { lock.withLock { gate = (path, wait) } }

    var client: ShareClient {
        ShareClient(send: { [self] r in
            let path = r.url!.path.replacingOccurrences(of: "/api/tools/", with: ""), key = r.value(forHTTPHeaderField: "Authorization")
            let (answer, wait) = lock.withLock { () -> ((Int, String), (@Sendable () async -> Void)?) in
                asked.append((path, key, r.httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? ""))
                let usual = path == "install/register" ? (200, #"{"data":{"id":"b77de7b9","key":"mvi-1"}}"#) : path == "alerts/list" ? (200, Self.list) : (200, #"{"data":{}}"#)
                return (answers[path]?.isEmpty == false ? answers[path]!.removeFirst() : usual, gate?.path == path ? gate?.wait : nil)
            }
            if let wait { await wait() }
            guard answer.0 > 0 else { throw URLError(.notConnectedToInternet) }
            return (Data(answer.1.utf8), HTTPURLResponse(url: r.url!, statusCode: answer.0, httpVersion: nil, headerFields: nil)!)
        })
    }
    static func no(_ status: Int, _ word: String) -> (Int, String) { (status, #"{"status":false,"code":\#(status),"error":"\#(word)"}"#) }
}

private final class Keys: ShareKeys, @unchecked Sendable {
    struct Locked: Error {}
    var key: String?, locked = false, readOnly = false
    func read() throws -> String? { if locked { throw Locked() }; return key }
    func write(_ k: String) throws { if locked || readOnly { throw Locked() }; key = k }
    func delete() throws { if locked { throw Locked() }; key = nil }
}

/// A Mac with sharing, whose clock a test moves.
@MainActor private final class Mac {
    let server = Server(), keys = Keys(), defaults: UserDefaults, memory: AlertMemory
    var now = t0
    private(set) var macs: OtherMacs!
    init(_ records: [IncidentRecord] = [busy("Google Chrome")], broken: Bool = false) {
        let name = "sharing-tests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: name)!; defaults.removePersistentDomain(forName: name)
        memory = MojoPulseTests.memory(records)
        start(records, broken)
    }
    /// The same as quitting and opening Pulse.
    func start(_ records: [IncidentRecord] = [busy("Google Chrome")], _ broken: Bool = false) {
        struct Unreadable: Error {}
        macs = OtherMacs(memory: memory, records: { _ in if broken { throw Unreadable() }; return records }, client: server.client, keys: keys, defaults: defaults, read: signed, clock: { [unowned self] in now }, spread: { 0.5 }, os: 26)
    }
    /// Turns it on or off and waits until everything is done.
    func on() async { macs.turnOn(); await settle() }
    func off() async { macs.turnOff(); await settle() }
    func settle() async { for _ in 0..<400 { await Task.yield(); if !macs.working { try? await Task.sleep(for: .milliseconds(2)); if !macs.working { return } } else { try? await Task.sleep(for: .milliseconds(2)) } } }
    func later(_ days: Double) async { now += days * 86_400; await macs.look() }
}

@Suite @MainActor struct OtherMacsTests {
    @Test func offItAsksForNothing() async {
        let m = Mac()
        await m.later(3); await m.later(3)
        #expect(m.server.calls.isEmpty && m.macs.state == .off && m.macs.canOffer)
        #expect(await m.macs.list()?.facts.map(\.line) == ["busy \(chrome) 1"])   // the list can be seen without asking anyone
        #expect(m.server.calls.isEmpty)
    }

    @Test func turnedOnItJoinsAndSendsOnce() async throws {
        let m = Mac(); await m.on()
        #expect(m.server.calls == ["install/register", "alerts/list", "alerts/report"])
        let report = try #require(m.server.sent.last)
        #expect(m.server.sent[0].body == "{}" && m.server.sent[0].key == nil && m.server.sent[1].key == nil && report.key == "install mvi-1")
        let body = try #require(try JSONSerialization.jsonObject(with: Data(report.body.utf8)) as? [String: Any])
        #expect(Set(body.keys) == ["version", "os", "week", "facts"] && body["week"] as? String == ShareCount.week(t0) && body["os"] as? Int == 26)
        #expect((body["facts"] as? [[String: String]]) == [["kind": "busy", "software": chrome, "often": "1"]])
        #expect(m.macs.state == .on && m.macs.saved.id == "b77de7b9" && m.keys.key == "mvi-1" && !m.macs.canOffer)
        await m.later(6.9); #expect(m.server.calls.count == 3)
        #expect(m.defaults.data(forKey: "otherMacs").map { String(decoding: $0, as: UTF8.self).contains("mvi-1") } == false)   // the key is only in the keychain
    }

    @Test func theNextReportIsAWeekLaterEvenAfterARestart() async {
        let records = (0...12).map { busy("Google Chrome", days: Double(-$0)) }, m = Mac(records); await m.on()
        m.start(records); #expect(m.macs.state == .on)
        await m.later(7.6)
        #expect(m.server.calls.filter { $0 == "alerts/report" }.count == 2 && m.server.calls.filter { $0 == "install/register" }.count == 1)
        #expect(m.server.sent.last?.body.contains(ShareCount.week(m.now)) == true && ShareCount.week(m.now) != ShareCount.week(t0))
    }

    @Test func noConnectionIsTriedAgainWithTheSameReport() async {
        let m = Mac(); m.server.say("install/register", (0, "")); await m.on()
        #expect(m.macs.state == .unreachable && m.macs.isOn && m.server.calls == ["install/register"])
        await m.later(0.001); #expect(m.server.calls.count == 1)   // not at once
        m.server.say("alerts/report", (0, "")); await m.later(0.1)
        #expect(m.macs.state == .unreachable && m.macs.saved.attempt?.facts.count == 1)
        await m.later(0.1)
        let reports = m.server.sent.filter { $0.path == "alerts/report" }
        #expect(reports.count == 2 && m.macs.state == .on && m.macs.saved.attempt == nil)
        #expect(reports.first?.body == reports.last?.body)
    }

    @Test func aReportThatDidArriveIsDone() async {
        let m = Mac(); m.server.say("alerts/report", Server.no(409, "already_reported")); await m.on()
        #expect(m.macs.state == .on && m.macs.saved.sent?.facts.count == 1)
    }

    @Test func aForgottenKeyIsReplacedOnce() async {
        let m = Mac(); m.server.say("alerts/report", Server.no(401, "unknown_key")); await m.on()
        #expect(m.server.calls.filter { $0 == "install/register" }.count == 2 && m.macs.state == .on)
        let n = Mac(); n.server.say("alerts/report", Server.no(401, "unknown_key"), Server.no(401, "unknown_key")); await n.on()
        #expect(n.server.calls.filter { $0 == "install/register" }.count == 2 && n.macs.state == .late)   // and not for ever
    }

    @Test func aRefusedMacStopsButCanStillDelete() async {
        let m = Mac(); m.server.say("alerts/report", Server.no(403, "revoked")); await m.on()
        #expect(m.macs.state == .refused)
        let n = m.server.calls.count; await m.later(30); #expect(m.server.calls.count == n)
        await m.off(); #expect(m.server.calls.last == "install/optout" && m.keys.key == nil && m.macs.state == .off)
    }

    @Test func noRoomWaitsAWeek() async {
        let m = Mac((0...8).map { busy("Google Chrome", days: Double(-$0)) }); m.server.say("install/register", Server.no(429, "registrations_full")); await m.on()
        #expect(m.macs.state == .full); await m.later(6.9); #expect(m.server.calls.count == 1)
        await m.later(0.2); #expect(m.macs.state == .on)
    }

    @Test func aRejectedReportIsNotSentAgainAsItIs() async {
        let m = Mac(); m.server.say("alerts/report", Server.no(400, "facts")); await m.on()
        #expect(m.macs.state == .late && m.macs.saved.attempt == nil)
        let n = m.server.calls.count; await m.later(0.5); #expect(m.server.calls.count == n)
        await m.later(1); #expect(m.macs.state == .on)
    }

    @Test func nothingToCountSendsNothing() async {
        let m = Mac([]); await m.on()
        #expect(m.macs.state == .nothing && !m.server.calls.contains("alerts/report"))
    }

    @Test func anUnreadableHistorySendsNothing() async {
        let m = Mac(broken: true); await m.on()
        #expect(await m.macs.list() == nil); #expect(m.macs.state == .late && !m.server.calls.contains("alerts/report"))
    }

    @Test func turningOffDeletesAndForgets() async {
        let m = Mac(); await m.on(); #expect(m.macs.saved.news != nil); await m.off()
        #expect(m.server.sent.last?.path == "install/optout" && m.server.sent.last?.key == "install mvi-1")
        #expect(m.macs.state == .deleted(t0) && m.keys.key == nil && m.macs.saved.sent == nil && m.macs.saved.news == nil && m.macs.saved.id == nil && !m.macs.canOffer)
        let n = m.server.calls.count; await m.later(30); #expect(m.server.calls.count == n)
    }

    @Test func deletingIsTriedUntilItWorksEvenAfterARestart() async {
        let m = Mac(); await m.on(); m.server.say("install/optout", (0, ""), (503, "")); await m.off()
        #expect(m.macs.state == .notDeleted && m.keys.key == "mvi-1")
        m.start(); await m.later(0.1); #expect(m.macs.state == .notDeleted)
        await m.later(0.2); #expect(m.macs.state == .deleted(m.now) && m.keys.key == nil)
    }

    @Test func alreadyGoneIsGone() async {
        let m = Mac(); await m.on(); m.server.say("install/optout", Server.no(401, "unknown_key")); await m.off()
        #expect(m.macs.state == .deleted(t0))
    }

    @Test(arguments: ["install/register", "alerts/list", "alerts/report"]) func turnedOffHalfwayNothingStays(_ step: String) async {
        let m = Mac(), macs = m.macs!
        m.server.hold(step) { await macs.turnOff() }
        await m.on()
        #expect(m.server.calls.last == "install/optout" && m.keys.key == nil && !m.macs.isOn && !m.macs.saved.leaving, "\(m.server.calls)")
        #expect(step == "alerts/report" || !m.server.calls.contains("alerts/report"))
    }

    @Test func turnedOnAgainBeforeItWasDeletedItDeletesFirst() async {
        let m = Mac(); await m.on(); m.server.say("install/optout", (0, "")); await m.off(); await m.on()
        #expect(m.server.calls.suffix(4) == ["install/optout", "install/register", "alerts/list", "alerts/report"] && m.macs.state == .on && m.macs.saved.deletedOn == nil)
    }

    @Test func aKeyThatCannotBeKeptIsGivenBack() async {
        let m = Mac(); m.keys.readOnly = true; await m.on()
        #expect(m.server.calls == ["install/register", "install/optout"] && m.macs.saved.sent == nil && m.macs.state != .on)
        let n = Mac(); n.keys.locked = true; await n.on(); #expect(n.server.calls.isEmpty)   // it might have a key already
    }

    @Test func aHotelSignInPageIsNoAnswer() async {
        let m = Mac(); m.server.say("install/register", (200, "<html>Welcome</html>")); await m.on()
        #expect(m.macs.state == .unreachable && m.keys.key == nil)
    }

    // MARK: What it does with the answer

    private func incident(_ template: String, _ c: [String: String]) -> Incident { Incident(category: .cpu, severity: .watch, detectorID: template, templateKey: template, context: c, signature: template, startedAt: t0) }
    private func ready() -> OtherMacs {
        let m = Mac(), news = try! JSONDecoder().decode([String: ShareNews].self, from: Data(Server.list.utf8))["data"]!
        m.macs.preview(.init(on: true, news: news), ids: ["/Applications/Docker.app": docker, "/Applications/Google Chrome.app": chrome]); return m.macs
    }

    @Test func otherMacsQuietOnlyABusyProcessor() {
        let o = ready(), chromeBusy = incident("cpu.runaway", ["name": "Google Chrome"])
        #expect(o.quiets(chromeBusy) == 20)
        let full = incident("memory.pressure.warning", ["topMemory": "Docker"])
        #expect(o.quiets(full) == nil && o.known(full)?.macs == 40)   // shown in the alert, but never keeps it quiet
        #expect(o.known(incident("cpu.runaway", ["name": "Docker"])) == nil)   // known for memory, not for this
        for t in ["security.impersonation", "security.xprotectDetection", "security.connFlagged", "security.suspectProcess"] { #expect(o.known(incident(t, ["name": "Google Chrome", "app": "Google Chrome"])) == nil) }
        o.preview(.init(on: false, news: o.saved.news), ids: ["/Applications/Google Chrome.app": chrome]); #expect(o.quiets(chromeBusy) == nil)
    }
}
