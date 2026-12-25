import Foundation
import Sparkle
import Testing
@testable import MojoPulse

private let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/Los_Angeles")!; return c }()
private func day(_ d: Int, _ h: Int, _ m: Int = 0) -> Date { cal.date(from: DateComponents(year: 2027, month: 1, day: d, hour: h, minute: m))! }
private let now = day(14, 9, 12)
private let hour = 3600.0, week = UpdateLog.week
private let v22 = PulseVersion(name: "2.2.0", build: "290", bytes: 21_384_419, news: ["Small fixes."], found: now)
private let v23 = PulseVersion(name: "2.3.0", build: "295", bytes: 22_000_000, found: now)
private func log(_ v: PulseVersion = v22, itself: Bool = false) -> UpdateLog { var l = UpdateLog(); l.saw(v, updatesItself: itself, now: now); return l }

@Suite("When Pulse speaks about its own update") struct UpdateRules {
    @Test func namesAndOrder() {
        #expect(v22.short == "2.2" && PulseVersion.short("2.2.1") == "2.2.1" && PulseVersion.short("3.0") == "3.0")
        #expect(PulseVersion.isNewer("1000", than: "999") && !PulseVersion.isNewer("290", than: "290"))
    }

    @Test func asksAtOnceAndKeepsWhenItWasFound() {
        var l = log()
        #expect(l.card(.idle, now: now) == .ready && l.shouldTell(updatesItself: false, now))
        l.told = "290"
        #expect(!l.shouldTell(updatesItself: false, now) && l.card(.idle, now: now) == .ready)
        // The next daily check finds the same one.
        l.saw(v22, updatesItself: false, now: now + 24 * hour)
        #expect(l.found?.found == now && !l.shouldTell(updatesItself: false, now + 24 * hour))
    }

    @Test func notNowAsksOnceMoreInAWeek() {
        var l = log(); l.told = "290"
        l.notNow(now)
        #expect(l.card(.idle, now: now + week - 60) == nil && l.card(.idle, now: now + week) == .ready)
        l.saw(v22, updatesItself: false, now: now + 24 * hour)
        #expect(l.card(.idle, now: now + 25 * hour) == nil, "a daily check does not ask sooner")
        l.notNow(now + week)
        #expect(l.card(.idle, now: now + 50 * week) == nil)
        l.saw(v23, updatesItself: false, now: now + 8 * 24 * hour)
        #expect(l.card(.idle, now: now + 8 * 24 * hour) == .ready && l.shouldTell(updatesItself: false, now + 8 * 24 * hour))
    }

    @Test func skipLastsUntilTheNextVersion() {
        var l = log(); l.skip()
        #expect(l.card(.idle, now: now + 50 * week) == nil && !l.mayInstallAlone("290") && l.mayInstallAlone("295"))
        #expect(l.found != nil, "Settings can still offer it")
        l.saw(v23, updatesItself: false, now: now)
        #expect(l.card(.idle, now: now) == .ready)
    }

    @Test func withTheSwitchOnItAsksOnlyWhenNoQuietMomentComes() {
        var l = log(itself: true)
        #expect(l.card(.idle, now: now + 2 * 24 * hour) == nil && l.card(.idle, now: now + 3 * 24 * hour) == .ready)
        #expect(!l.shouldTell(updatesItself: true, now + 3 * 24 * hour))
        l.askNow(now)
        #expect(l.card(.idle, now: now) == .ready)
        l.notNow(now); l.askNow(now)
        #expect(l.card(.idle, now: now) == nil, "someone who said not now is not asked again the same day")
    }

    @Test func somethingUnderWayComesFirst() {
        var l = log(); l.skip()
        #expect(l.card(.getting(1, of: 2), now: now) == .getting(1, of: 2) && l.card(.waiting, now: now) == .waiting && l.card(.failed(.noRoom), now: now) == .failed(.noRoom))
    }

    @Test func survivesBeingSaved() throws {
        var l = log(); l.notNow(now); l.change = .init(from: "2.1.0", to: v22, byItself: true, windowOpen: false, began: false)
        #expect(try JSONDecoder().decode(UpdateLog.self, from: JSONEncoder().encode(l)) == l)
    }
}

@Suite("After Pulse opens again") struct UpdateResults {
    private func change(byItself: Bool, began: Bool, closed: Date?) -> UpdateLog {
        var l = log(itself: byItself); l.change = .init(from: "2.1.0", to: v22, byItself: byItself, windowOpen: false, began: began); l.closedAt = closed; return l
    }

    @Test func itWorked() {
        var l = change(byItself: false, began: true, closed: now)
        let old1 = l.started(build: "290", now: now + 4.2)
        #expect(!old1)
        #expect(l.done == UpdateDone(before: "2.1.0", now: v22, at: now + 4.2, seconds: 4, byItself: false) && l.found == nil && l.change == nil)
        #expect(l.card(.idle, now: now + week) == .done(l.done!) && l.card(.idle, now: now + week + 60) == nil)
    }

    @Test func itWentInWhilePulseWasClosed() {
        // The Mac was off for the night: "closed for 9 hours" would say nothing.
        var l = change(byItself: true, began: false, closed: now)
        let old2 = l.started(build: "290", now: now + 9 * hour)
        #expect(!old2)
        #expect(l.done == UpdateDone(before: "2.1.0", now: v22, at: now, seconds: nil, byItself: true))
    }

    @Test func stillTheOldVersion() {
        var l = change(byItself: false, began: true, closed: now)
        let old3 = l.started(build: "284", now: now + 5)
        #expect(old3 && l.done == nil && l.found?.build == "290" && l.gaveUp == nil)
        // Alone it does not try again, or it would close Pulse night after night.
        l = change(byItself: true, began: true, closed: now)
        let old4 = l.started(build: "284", now: now + 5)
        #expect(old4 && !l.mayInstallAlone("290") && l.card(.idle, now: now + 5) == .ready)
        // Never started: a crash or a power cut before Pulse closed.
        l = change(byItself: true, began: false, closed: nil)
        let old5 = l.started(build: "284", now: now + 5)
        #expect(!old5 && l.done == nil && l.mayInstallAlone("290"))
    }

    @Test func installedByHand() {
        var l = log()
        let old6 = l.started(build: "290", now: now)
        #expect(!old6 && l.found == nil && l.done == nil && l.card(.idle, now: now) == nil)
        l = log(); let old7 = l.started(build: "284", now: now)
 #expect(!old7 && l.card(.idle, now: now) == .ready)
    }
}

@Suite("The words about an update") struct UpdateWordsTests {
    private func t(_ c: UpdateCard) -> UpdateCardText { .make(c, found: v22, have: "2.1.0", now: now, calendar: cal) }

    @Test func cards() {
        #expect(t(.ready).title == "Mojo Pulse 2.2 is ready" && t(.ready).text == "You have 2.1. It takes a few seconds." && t(.ready).buttons.map(\.label) == ["Update now", "Not now"])
        #expect(t(.getting(8_100_000, of: 21_384_419)).text == "8 of 21 MB" && t(.getting(0, of: 0)).bar == .moving)
        #expect(t(.waiting).title == "2.2 installs after the network test" && t(.waiting).buttons.map(\.label) == ["Update now anyway"])
        #expect(t(.failed(.notSigned)).text == "It was not signed by Native Mojo, so it was deleted. You still have 2.1, and it is safe." && t(.failed(.notSigned)).look == .tone(.serious))
        #expect(t(.failed(.notReplaced)).buttons.map(\.label) == ["Try again", "Get it from our website"])
        let night = UpdateDone(before: "2.1.0", now: v22, at: day(14, 3, 10), seconds: 4, byItself: true)
        #expect(t(.done(night)).title == "Pulse updated itself to 2.2" && t(.done(night)).text == "Last night at 3:10\u{202F}AM".replacingOccurrences(of: "\u{202F}", with: AlertWords.clock(day(14, 3, 10), calendar: cal).contains("\u{202F}") ? "\u{202F}" : " "))
        #expect(UpdateWords.done(night, now: now, calendar: cal).hasSuffix(", while this Mac was not in use"))
        #expect(UpdateWords.facts(done: night, found: nil, have: "2.2.0").map(\.1) == ["2.1.0", "2.2.0", "4 seconds"])
        #expect(UpdateWords.facts(done: nil, found: v22, have: "2.1.0").map(\.1) == ["2.1.0", "2.2.0", "21 MB"])
    }

    @Test(arguments: [(14, 3, "Last night"), (13, 22, "Last night"), (14, 8, "Today"), (13, 3, "Yesterday"), (10, 3, "Jan 10")])
    func when(_ d: Int, _ h: Int, _ start: String) { #expect(UpdateCardText.when(day(d, h), now: now, calendar: cal).hasPrefix(start + " at ")) }

    @Test func nothingSaysMojoTheRobotOrUsesDashes() {
        let all: [UpdateCard] = [.ready, .getting(1, of: 2), .waiting, .installing, .failed(.noInternet), .failed(.download), .failed(.noRoom), .failed(.notSigned), .failed(.notReplaced)]
        for c in all { let x = t(c), r = UpdateRow.make(c, found: v22, now: now, calendar: cal); #expect(!(x.title + x.text + r.title + r.sub).contains { "\u{2014}\u{2013}\u{00B7}".contains($0) }) }
    }

    @Test func settings() {
        func h(_ found: PulseVersion?, _ p: UpdatePhase = .idle, _ c: UpdateCheck = .idle) -> UpdateHeader { .make(version: "2.1.0", found: found, phase: p, check: c) }
        #expect(h(nil) == UpdateHeader(text: "Mojo Pulse 2.1.0", button: "Check for updates"))
        #expect(h(nil, .idle, .checking) == UpdateHeader(text: "Looking for a new version", button: "Checking", icon: "clock", enabled: false))
        #expect(h(nil, .idle, .newest).text == "2.1.0 is the newest version.")
        #expect(h(v22) == UpdateHeader(text: "Mojo Pulse 2.1.0. Version 2.2 is ready.", button: "Update to 2.2", main: true, installs: true))
        #expect(h(nil, .idle, .failed(offline: true)).text == "Could not check. There is no internet." && h(nil, .idle, .failed(offline: false)).button == "Try again")
        #expect(!h(v22, .getting(1, of: 2)).enabled)
    }

    @Test func whatIsNew() {
        #expect(UpdateNews.lines("## New\n\nWords before.\n\n- **Off until you turn it on:** see `Settings`.\n- [Privacy](https://example.com) page\n") == ["Off until you turn it on: see Settings.", "Privacy page"])
        #expect(UpdateNews.lines("<h2>New</h2><ul><li>One &amp; two</li><li><b>Three</b></li></ul>") == ["One & two", "Three"])
        #expect(UpdateNews.lines(nil).isEmpty && UpdateNews.lines("No list here.").isEmpty)
        #expect(UpdateNews.lines((1...9).map { "- \($0)" }.joined(separator: "\n")).count == 6)
    }
}

@Suite("Where the menu shows an update") struct UpdateInMenu {
    private func home(_ card: UpdateCard?, _ incidents: [Incident] = []) -> HomeReading {
        var r = HomeReading(); r.groups = AlertGroup.make(incidents); r.checkedAt = now - 70; r.network.state = .normal; r.network.verdict = .safe
        r.update = card; r.found = v22; r.version = "2.1.0"; return r
    }
    private func alert(_ key: String, _ sev: IncidentSeverity = .watch, _ cat: IncidentCategory = .system, _ c: [String: String] = [:]) -> Incident { Incident(category: cat, severity: sev, detectorID: key, templateKey: key, context: c, signature: key + (c["name"] ?? ""), startedAt: now) }

    @Test func calm() {
        let r = home(.ready)
        #expect(r.state == .clear && r.head(now: now, calendar: cal).tone == .ok && r.head(now: now, calendar: cal).text.hasPrefix("1 thing for when you have time."))
        if case .card(let t)? = r.homeUpdate(now: now, calendar: cal) { #expect(t.title == "Mojo Pulse 2.2 is ready") } else { Issue.record("no card") }
        let done = home(.done(UpdateDone(before: "2.1.0", now: v22, at: now, seconds: 4, byItself: false)))
        #expect(done.head(now: now, calendar: cal).text.hasPrefix("Nothing needs you."), "good news is no task")
        #expect(home(nil).homeUpdate(now: now) == nil)
    }

    @Test func withOtherThingsThatCanWait() {
        let r = home(.ready, [alert("system.updatesPending", .watch, .system, ["count": "3"]), alert("security.persistenceNew", .watch, .security, ["name": "Redis"]), alert("security.unexpectedListener", .watch, .security, ["process": "x", "port": "80"])])
        let rows = r.rows(now: now, calendar: cal)
        #expect(rows.rows.count == 2 && rows.all == 4 && r.listTitle == "4 things to review")
        #expect(rows.rows.allSatisfy { $0.button?.look != .main }, "Update now is the one to press")
    }

    @Test func troubleComesFirst() {
        let busy = home(.ready, [alert("memory.critical", .watch, .memory)])
        #expect(busy.state == .review && busy.homeUpdate(now: now) == .line(icon: "pulse", text: "Mojo Pulse 2.2 is ready", button: .init(label: "Update", act: .install)))
        #expect(busy.head(now: now, calendar: cal).title == "1 thing to do" && busy.listTitle == "1 thing to review")
        let fake = home(.ready, [alert("security.impersonation", .issue, .security, ["name": "Chrome"])])
        #expect(fake.state == .serious && fake.homeUpdate(now: now) == nil)
        var getting = fake; getting.update = .getting(8_000_000, of: 21_000_000)
        #expect(getting.homeUpdate(now: now) == .line(icon: "arrow.down.to.line", text: "Getting Mojo Pulse 2.2, 8 of 21 MB", button: .init(label: "Stop", act: .stop)))
    }
}

@Suite("What went wrong with an update") struct UpdateFailures {
    private func sparkle(_ code: Int, _ under: NSError? = nil) -> NSError { NSError(domain: SUSparkleErrorDomain, code: code, userInfo: under.map { [NSUnderlyingErrorKey: $0] } ?? [:]) }

    @Test @MainActor func failures() {
        func f(_ e: NSError, offline: Bool = false) -> UpdateFailure? { Updater.failure(e, offline: offline) }
        #expect(f(sparkle(2001, NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet))) == .noInternet)
        #expect(f(sparkle(2001, NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut))) == .download && f(sparkle(2001), offline: true) == .noInternet)
        #expect(f(sparkle(2001, NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC)))) == .noRoom && f(sparkle(3000)) == .download)
        #expect(f(sparkle(3001)) == .notSigned && f(sparkle(3002)) == .notSigned && f(sparkle(4005, sparkle(3002))) == .notSigned)
        #expect(f(sparkle(4005)) == .notReplaced && f(sparkle(4012)) == .notReplaced && f(sparkle(1003)) == .notReplaced)
        #expect(f(sparkle(4007)) == nil, "the person said no")
    }

    @Test func away() {
        #expect(!Away.isAway(idle: 299, screenHeld: false) && Away.isAway(idle: 300, screenHeld: false))
        #expect(!Away.isAway(idle: 900, screenHeld: true) && Away.isAway(idle: 1800, screenHeld: true))
    }
}
