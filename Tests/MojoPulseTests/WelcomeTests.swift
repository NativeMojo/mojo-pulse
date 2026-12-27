import Foundation
import Testing
@testable import MojoPulse

/// A Mac whose settings are a value, and a list of what was done to them.
@MainActor private final class FakeMac: WelcomeHost {
    var state: WelcomeState, did: [String] = []
    /// What macOS makes of a request to open at login, and of the notification question.
    var login = WelcomeState.Login.on, answer = WelcomeState.Permission.allowed
    var onAsk: () async -> Void = {}
    init(_ s: WelcomeState = WelcomeState()) { state = s }
    func read() async -> WelcomeState { state }
    func set(_ t: WelcomeThing, _ on: Bool) {
        did.append("\(t.rawValue) \(on ? "on" : "off")")
        switch t {
        case .login: state.login = on ? login : .off
        case .updates: state.updates = on
        case .notices: state.notices = on
        case .places: state.looksUp = on; state.watches = on
        case .macs: state.sharing = on; state.macs = on ? .settingUp : .off
        }
    }
    func decline(_ t: WelcomeThing) { did.append("\(t.rawValue) declined") }
    func askMacOS() async { did.append("ask"); await onAsk(); state.permission = answer }
}
@MainActor private func model(_ mac: FakeMac, new: Bool = true, disk: Bool = false) async -> WelcomeModel {
    let m = WelcomeModel(host: mac, log: WelcomeLog(isNew: new), defaults: nil, onDisk: disk)
    await m.prepare(); return m
}
private func fresh() -> UserDefaults { let n = "welcome-\(UUID().uuidString)"; let d = UserDefaults(suiteName: n)!; d.removePersistentDomain(forName: n); return d }

@Suite("When Pulse asks") struct WelcomeLogTests {
    @Test func aNewMacIsRememberedEvenWhenItHasHistoryByTheSecondStart() {
        let d = fresh()
        #expect(WelcomeLog.read(d, hadData: false).opensWindow)
        #expect(WelcomeLog.read(d, hadData: true) == WelcomeLog(isNew: true, over: false))
        WelcomeLog(isNew: true, over: true).write(d)
        #expect(!WelcomeLog.read(d, hadData: false).opensWindow)
    }
    @Test func whoeverHasPulseGetsNoWindow() {
        let old = WelcomeLog.read(fresh(), hadData: true)
        #expect(!old.isNew && !old.opensWindow)
    }
    @Test func theCardCountsWhatIsOffAndComesOnce() {
        var s = WelcomeState(); s.login = .on; s.permission = .allowed
        #expect(WelcomeLog(isNew: false).card(s) == 3)
        #expect(WelcomeLog(isNew: true).card(s) == nil && WelcomeLog(isNew: false, over: true).card(s) == nil)
        s.updates = true; s.looksUp = true; s.watches = true
        #expect(WelcomeLog(isNew: false).card(s) == 1)
        s.declinedMacs = true
        #expect(WelcomeLog(isNew: false).card(s) == nil, "all that is off was already turned down")
        s.declinedMacs = false; s.sharing = true
        #expect(WelcomeLog(isNew: false).card(s) == nil)
    }
    @Test func oneOfTheTwoAddressSwitchesIsNotEnough() {
        var s = WelcomeState(); s.looksUp = true
        #expect(!s.isOn(.places)); s.watches = true; #expect(s.isOn(.places))
    }
}

@Suite("Choosing") @MainActor struct WelcomeChoiceTests {
    @Test func whatSendsSomethingIsNeverSuggested() async {
        let m = await model(FakeMac())
        #expect(m.page == .choose && m.offered == WelcomeThing.allCases && m.chosen == [.login, .updates, .notices])
    }

    @Test func nothingChangesBeforeTheButton() async {
        let mac = FakeMac(), m = await model(mac)
        m.flip(.login); m.flip(.login); m.flip(.places); m.answer(true); m.flip(.macs); m.answer(false)
        await m.refresh()
        #expect(mac.did.isEmpty && !m.log.over && m.chosen == [.login, .updates, .notices, .places])
    }

    @Test func theTwoThatSendExplainThemselvesFirst() async {
        let m = await model(FakeMac())
        m.flip(.macs); #expect(m.page == .explain(.macs) && !m.chosen.contains(.macs))
        m.answer(false); #expect(m.page == .choose && !m.chosen.contains(.macs))
        m.flip(.macs); m.answer(true); #expect(m.chosen.contains(.macs))
        m.flip(.macs); #expect(m.page == .choose && !m.chosen.contains(.macs), "turning it off again needs no page")
    }

    @Test func startTurnsOnWhatWasChosenAndThenAsksMacOS() async {
        let mac = FakeMac(), m = await model(mac)
        mac.onAsk = { [unowned m] in #expect(m.page == .asking && m.done == [.login, .updates]) }
        await m.start()
        #expect(mac.did == ["macs declined", "places declined", "login on", "updates on", "ask"] || mac.did == ["places declined", "macs declined", "login on", "updates on", "ask"])
        #expect(m.page == .result && m.log.over && m.held.isEmpty && m.done == [.login, .updates, .notices] && m.left == [.places, .macs])
    }

    @Test func withoutNotificationsMacOSIsNotAsked() async {
        let mac = FakeMac(), m = await model(mac)
        m.flip(.notices); await m.start()
        #expect(m.page == .result && !mac.did.contains("ask") && mac.did.contains("notices off") && m.left.contains(.notices))
    }

    @Test func alreadyAnsweredIsNotAskedAgain() async {
        var s = WelcomeState(); s.permission = .allowed
        let mac = FakeMac(s), m = await model(mac)
        await m.start()
        #expect(m.page == .result && !mac.did.contains("ask"))
    }

    @Test func skippingDoesNotWaitForMacOS() async {
        let mac = FakeMac(), m = await model(mac)
        mac.onAsk = { [unowned m] in m.skip(); #expect(m.page == .result && m.left.contains(.notices)) }
        await m.start()
        #expect(m.page == .result && m.done.contains(.notices), "an answer that comes later still counts")
    }

    @Test func whatMacOSHoldsBackIsNamedAndClearsUpByItself() async {
        let mac = FakeMac(); mac.login = .heldBack; mac.answer = .blocked
        let m = await model(mac); m.flip(.macs); m.answer(true)
        mac.onAsk = { mac.state.macs = .unreachable; mac.state.offline = true }
        await m.start()
        #expect(m.held == [.login, .notices, .macs] && m.done == [.updates] && m.left == [.places])
        mac.state.login = .on; mac.state.permission = .allowed; mac.state.macs = .on
        await m.refresh()
        #expect(m.held.isEmpty && m.done == [.login, .updates, .notices, .macs])
    }

    @Test("While macOS blocks notifications, turning on something else leaves Pulse's own switch alone")
    func blockedNoticesStayAsTheyWere() async {
        var s = WelcomeState(); s.permission = .blocked
        let mac = FakeMac(s), m = await model(mac); #expect(!m.chosen.contains(.notices)); await m.start()
        #expect(!mac.did.contains("notices off") && mac.state.notices)
    }

    @Test func aRefusalWithoutAReasonIsNotCalledOn() async {
        let mac = FakeMac(); mac.login = .off
        let m = await model(mac); await m.start()
        #expect(m.held == [.login] && !m.left.contains(.login))
    }

    @Test func notNowLeavesEverythingAsItWas() async {
        let mac = FakeMac(), before = mac.state, m = await model(mac)
        m.flip(.places); m.answer(true); m.close()
        #expect(mac.state == before && mac.did.allSatisfy { $0.hasSuffix("declined") } && mac.did.contains("macs declined") && m.log.over)
    }

    @Test func closingTheLastPageTakesNothingBack() async {
        let mac = FakeMac(), m = await model(mac)
        await m.start(); let after = mac.did; m.close()
        #expect(mac.did == after && mac.state.login == .on)
    }

    @Test func whoeverHasPulseSeesOnlyWhatIsOff() async {
        var s = WelcomeState(); s.login = .on; s.permission = .allowed
        let mac = FakeMac(s), m = await model(mac, new: false)
        #expect(m.offered == [.updates, .places, .macs] && m.chosen == [.updates] && m.card == 3)
        await m.start()
        #expect(mac.did.filter { !$0.hasSuffix("declined") } == ["updates on"] && m.card == nil && mac.state.login == .on)
    }

    @Test func aNoFromBeforeIsRespected() async {
        var s = WelcomeState(); s.notices = false; s.permission = .allowed
        let mac = FakeMac(s), m = await model(mac, new: false)
        #expect(m.offered.contains(.notices) && !m.chosen.contains(.notices))
        await m.start(); #expect(!mac.did.contains("notices on"))
    }

    @Test func fromTheDiskItAsksToMoveEachTime() async {
        let mac = FakeMac(), m = await model(mac, disk: true)
        #expect(m.page == .disk); await m.start(); m.close()
        #expect(m.page == .disk && mac.did.isEmpty && !m.log.over && m.log.opensWindow)
        await m.move { false }; #expect(!m.moving, "it can be tried again")
        await m.move { true }; #expect(m.moving)
    }
}

@Suite("The words of the welcome window") @MainActor struct WelcomeTextTests {
    @Test func leftOff() {
        #expect(WelcomeText.left([.places, .macs]) == "where your apps connect, and other Macs. You find both in Settings.")
        #expect(WelcomeText.left([.macs]) == "other Macs. You find it in Settings.")
        #expect(WelcomeText.left([.login, .updates, .notices]) == "opening at login, updating itself, and notifications. You find them all in Settings.")
        #expect(WelcomeText.left([]) == nil)
    }
    @Test func theLeftSideNamesWhoIsWaitedFor() {
        #expect(WelcomeText.side(.result, isNew: true, held: []).title == "You are all set")
        #expect(WelcomeText.side(.result, isNew: true, held: [.login, .notices, .macs]).text == "Pulse is running and watching. A few extras are waiting for macOS.")
        #expect(WelcomeText.side(.result, isNew: true, held: [.macs]).text == "Pulse is running and watching. One extra is waiting for MojoVerify.")
        #expect(WelcomeText.side(.choose, isNew: false, held: []).title == "Pulse can do more" && WelcomeText.side(.disk, isNew: false, held: []).title == "Welcome to Mojo Pulse")
    }
    @Test func noInternetIsSaidOnlyWhenThereIsNone() {
        var s = WelcomeState(); s.macs = .unreachable; s.offline = true
        #expect(WelcomeText.held(.macs, s).sub == "No internet. Nothing was sent. Pulse tries again by itself.")
        s.offline = false; #expect(WelcomeText.held(.macs, s).sub == "Nothing was sent. Pulse tries again by itself.")
    }

    private func home(_ change: (inout SecuritySnapshot) -> Void = { _ in }, wifi: SecurityWiFi = .fine(name: "Home", how: "WPA3", router: true), _ incidents: [Incident] = []) -> HomeReading {
        var s = SecuritySnapshot.empty
        s.scanned = true; s.fileVault = .ok; s.sip = .ok; s.gatekeeper = .ok; s.firewall = .ok; s.autoLogin = .ok; s.guestAccount = .ok; s.xprotect.automaticScans = true; change(&s)
        var r = HomeReading(); r.groups = AlertGroup.make(incidents); r.securityOn = true; r.checkedAt = Date(); r.network.state = .normal; r.network.verdict = .safe
        r.security = .make(s, sharing: SharingState(on: [:]), incidents: incidents, allowed: [], wifi: wifi, updates: .waiting(0)); return r
    }
    @Test func theCheckClaimsNoMoreThanItFound() {
        #expect(WelcomeText.check(home(), isFirst: true) == HomeHead(tone: .ok, title: "Your Mac is fine", text: "The first check is done. All 13 security checks passed."))
        #expect(WelcomeText.check(home(), isFirst: false).text == "All 13 security checks passed.")
        #expect(WelcomeText.check(home(wifi: .unread("No answer.")), isFirst: true).text == "The first check is done. 12 of 13 security checks passed, 1 had no answer.")
        let off = home({ $0.firewall = .problem }), said = WelcomeText.check(off, isFirst: true)
        if said.tone == .ok { #expect(said.text == "The first check is done. 12 of 13 security checks passed. The rest can wait.") } else { #expect(said.text.contains("Press Look around")) }
    }
    @Test func aCheckThatStillRunsIsNoGoodNews() {
        var r = HomeReading(); r.securityOn = true; r.checking = true; r.network.state = .normal; r.network.verdict = .safe
        #expect(WelcomeText.check(r, isFirst: true) == HomeHead(tone: .neutral, title: "Checking your Mac", text: "The first check is still running."))
        r.checking = false; r.security = nil
        #expect(WelcomeText.check(r, isFirst: true).tone == .neutral, "the ports are not read yet")
        #expect(WelcomeText.check(home(wifi: .checking), isFirst: true).tone == .neutral)
        r.securityOn = false
        #expect(WelcomeText.check(r, isFirst: true).text == "Security checks are off.")
    }
    @Test func aProblemIsSaid() {
        let fake = Incident(category: .security, severity: .issue, detectorID: "security.impersonation", templateKey: "security.impersonation", context: ["name": "Chrome", "brand": "Chrome"], signature: "x", startedAt: Date())
        let h = WelcomeText.check(home([fake]), isFirst: true)
        #expect(h.tone == .serious && h.title == "A fake app is running" && h.text == "The first check is done. Press Look around to see what to do.")
    }
    private func home(_ i: [Incident]) -> HomeReading { home({ _ in }, i) }
}

@Suite("The card in the menu") struct WelcomeCardTests {
    private func home(_ more: Int?, _ update: UpdateCard? = nil, _ i: [Incident] = []) -> HomeReading {
        var r = HomeReading(); r.groups = AlertGroup.make(i); r.checkedAt = Date(); r.network.state = .normal; r.network.verdict = .safe; r.more = more; r.update = update; return r
    }
    private func alert(_ key: String, _ n: Int = 0) -> Incident { Incident(category: .system, severity: .watch, detectorID: key, templateKey: key, context: ["name": "x\(n)", "process": "x\(n)", "port": "80", "count": "3"], signature: "\(key)\(n)", startedAt: Date()) }

    @Test func onlyOnACalmMac() {
        #expect(home(3).showsMore && !home(nil).showsMore && !home(3, .ready).showsMore)
        #expect(!home(3, nil, [alert("memory.critical")]).showsMore)
        var r = home(3); r.network.hasLink = false; #expect(!r.showsMore)
    }
    @Test func itIsNoTask() { #expect(home(3).head(now: Date()).text.hasPrefix("Nothing needs you.") && home(3).waiting == 0) }
    @Test func itTakesTheRoomOfARow() {
        let calm = [alert("system.updatesPending"), alert("security.persistenceNew"), alert("security.unexpectedListener")]
        #expect(home(nil, nil, calm).rows().rows.count == 3)
        #expect(home(3, nil, calm).rows().rows.count == 2)
    }
    @Test func words() { #expect(WelcomeText.more(3) == "3 useful things are still off." && WelcomeText.more(1) == "1 useful thing is still off.") }
}

@Suite("The picture of what leaves this Mac") struct EdgeTests {
    @Test func theSharingPictureStaysAsItWasSignedOff() {
        let m = ShareEdge.Map(width: 612)
        #expect(m.out == [42, 69] && m.homes == [99] && m.held == [137, 164, 191, 218])
    }
    @Test func theMapPictureFits() {
        let m = ShareEdge.Map(width: 572, words: .places)
        #expect(m.out == [42] && m.homes == [72, 99] && m.held == [164, 191, 218])
    }
}

@Suite("Moving to Applications") struct AppPlaceTests {
    private let files = FileManager.default
    private func folder() throws -> URL { let u = files.temporaryDirectory.appendingPathComponent("place-\(UUID().uuidString)"); try files.createDirectory(at: u, withIntermediateDirectories: true); return u }
    /// A little app with a signature of its own.
    private func app(_ dir: URL, build: String, text: String = "x") throws -> URL {
        let u = dir.appendingPathComponent("Little.app"), mac = u.appendingPathComponent("Contents/MacOS")
        try files.createDirectory(at: mac, withIntermediateDirectories: true)
        try files.copyItem(atPath: "/usr/bin/true", toPath: mac.appendingPathComponent("Little").path)
        let info: NSDictionary = ["CFBundleIdentifier": "test.little", "CFBundleExecutable": "Little", "CFBundleVersion": build, "CFBundlePackageType": "APPL", "Note": text]
        try info.write(to: u.appendingPathComponent("Contents/Info.plist"))
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/codesign"); p.arguments = ["-f", "-s", "-", u.path]; p.standardError = FileHandle.nullDevice
        try p.run(); p.waitUntilExit(); try #require(p.terminationStatus == 0)
        return u
    }
    private func build(_ u: URL) -> String? { NSDictionary(contentsOf: u.appendingPathComponent("Contents/Info.plist"))?["CFBundleVersion"] as? String }

    @Test func onlyAReadOnlyVolumeIsTheDownload() {
        #expect(AppPlace.isDisk(URL(fileURLWithPath: "/Volumes/MojoPulse 2.4.0/MojoPulse.app"), readOnly: { _ in true }))
        #expect(!AppPlace.isDisk(URL(fileURLWithPath: "/Volumes/Work/MojoPulse.app"), readOnly: { _ in false }))
        #expect(!AppPlace.isDisk(URL(fileURLWithPath: "/Applications/MojoPulse.app"), readOnly: { _ in true }))
    }

    @Test func itIsCopiedWholeAndLosesTheDownloadMark() throws {
        let disk = try folder(), apps = try folder(); defer { try? files.removeItem(at: disk); try? files.removeItem(at: apps) }
        let from = try app(disk, build: "2"), mark = Data("0081;0;Safari;".utf8)
        for u in [from, from.appendingPathComponent("Contents/MacOS/Little")] { _ = mark.withUnsafeBytes { setxattr(u.path, "com.apple.quarantine", $0.baseAddress, mark.count, 0, 0) } }
        try #require(getxattr(from.path, "com.apple.quarantine", nil, 0, 0, 0) > 0)
        let to = try AppPlace.copy(from, to: apps) { _ in Issue.record("nothing was there") }
        #expect(to.path == apps.appendingPathComponent("Little.app").path && AppPlace.isSame(to, as: from))
        #expect(getxattr(to.path, "com.apple.quarantine", nil, 0, 0, 0) < 0 && getxattr(to.appendingPathComponent("Contents/MacOS/Little").path, "com.apple.quarantine", nil, 0, 0, 0) < 0)
        let left = try files.contentsOfDirectory(atPath: apps.path)
        #expect(left == ["Little.app"], "no half copies stay behind")
        #expect(getxattr(from.path, "com.apple.quarantine", nil, 0, 0, 0) > 0, "the disk is left alone")
    }

    @Test func anOlderOneGoesToTheTrash() throws {
        let disk = try folder(), apps = try folder(); defer { try? files.removeItem(at: disk); try? files.removeItem(at: apps) }
        let from = try app(disk, build: "290"); _ = try app(apps, build: "289")
        var gone: [String] = []
        let to = try AppPlace.copy(from, to: apps) { gone.append($0.lastPathComponent); try files.removeItem(at: $0) }
        #expect(gone == ["Little.app"] && build(to) == "290")
    }

    @Test func theSameOneIsKept() throws {
        let disk = try folder(), apps = try folder(); defer { try? files.removeItem(at: disk); try? files.removeItem(at: apps) }
        let from = try app(disk, build: "290"); try files.copyItem(at: from, to: apps.appendingPathComponent("Little.app"))
        let to = try AppPlace.copy(from, to: apps) { _ in Issue.record("it was the same") }
        #expect(build(to) == "290")
    }

    @Test func aDamagedOneIsNotInstalled() throws {
        let disk = try folder(), apps = try folder(); defer { try? files.removeItem(at: disk); try? files.removeItem(at: apps) }
        let from = try app(disk, build: "2"), old = try app(apps, build: "1")
        try Data("not what was signed".utf8).write(to: from.appendingPathComponent("Contents/MacOS/Little"))
        #expect(throws: (any Error).self) { try AppPlace.copy(from, to: apps) { _ in Issue.record("the old one must stay") } }
        let left = try files.contentsOfDirectory(atPath: apps.path)
        #expect(build(old) == "1" && left == ["Little.app"])
    }

    @Test func theNewOneOpensOnlyOnceTheOldOneHasClosed() async throws {
        let dir = try folder(); defer { try? files.removeItem(at: dir) }
        let opener = dir.appendingPathComponent("open.sh"), note = dir.appendingPathComponent("opened it's")
        try "#!/bin/sh\n/usr/bin/touch \"$1\"\n".write(to: opener, atomically: true, encoding: .utf8)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: opener.path)
        let old = Process(); old.executableURL = URL(fileURLWithPath: "/bin/sleep"); old.arguments = ["30"]; try old.run()
        try AppPlace.open(note, after: old.processIdentifier, with: opener.path)
        try await Task.sleep(for: .milliseconds(600)); #expect(!files.fileExists(atPath: note.path))
        old.terminate(); old.waitUntilExit()
        for _ in 0..<40 where !files.fileExists(atPath: note.path) { try await Task.sleep(for: .milliseconds(100)) }
        #expect(files.fileExists(atPath: note.path))
    }
}
