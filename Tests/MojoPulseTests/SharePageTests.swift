import Foundation
import Testing
@testable import MojoPulse

private let docker = "9BNSXJN65R:com.docker.docker", chrome = "EQHXZ8M8AV:com.google.Chrome", photos = "apple:com.apple.mediaanalysisd"
private let apps = PublicApps(apps: [.init(name: "Docker", software: [docker]), .init(name: "Google Chrome", software: [chrome])])
private var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; c.locale = Locale(identifier: "en_US"); return c }
private let now = ISO8601DateFormatter().date(from: "2026-12-24T12:00:00Z")!
private func day(_ d: Double) -> Date { now.addingTimeInterval(d * 86_400) }

@Suite @MainActor struct ShareTextTests {
    private let two = [ShareFact(kind: .busy, software: chrome, often: .many), ShareFact(kind: .allowed, about: .openPort, often: .once)]

    @Test func theRowSaysWhatIsGoingOn() {
        #expect(ShareText.row(.off) == ShareText.row(.on) && ShareText.row(.off).text == "Shares a few counts with MojoVerify once a week.")
        // Only what the user can do something about has a button.
        let all: [OtherMacs.State] = [.off, .settingUp, .unreachable, .full, .nothing, .on, .late, .refused, .deleting, .notDeleted, .deleted(now)]
        #expect(all.filter { ShareText.row($0).retry } == [.unreachable, .notDeleted])
        #expect(ShareText.row(.deleted(day(-1)), now: now).text.hasPrefix("Everything this Mac sent was deleted on "))
    }

    @Test func thePageSaysWhenItSent() {
        func sub(_ change: (inout OtherMacs.Saved) -> Void) -> String { var s = OtherMacs.Saved(on: true); change(&s); return ShareText.subtitle(s, now: now, calendar: utc) }
        func sent(_ d: Double, _ next: Double, _ n: Int = 2) -> String { sub { $0.sent = .init(week: "", at: day(d), facts: Array(two.prefix(n))); $0.next = day(next) } }
        #expect(sub { $0.on = false } == "Nothing has been sent. This is what the first report would hold.")
        #expect(sub { $0.on = false; $0.deletedOn = now } == "Nothing is sent now. This is what a report would hold.")
        #expect(sub { _ in } == "Nothing has been sent yet. This is what the first report will hold.")
        #expect(sent(0, 7.5) == "2 counts, sent today. The next report goes out next week.")
        #expect(sent(-1, 1, 1) == "1 count, sent yesterday. The next report goes out tomorrow.")
        #expect(sent(-4, 3) == "2 counts, sent Dec 20. The next report goes out in 3 days.")
        #expect(sent(-8, -0.1) == "2 counts, sent Dec 16. The next report goes out today.")
        #expect(sub { $0.sent = .init(week: "", at: now, facts: two); $0.refused = true } == "2 counts, sent today. MojoVerify takes no more reports from this Mac.")
    }

    @Test func eachLineIsShownInWordsAndAsItIsSent() {
        #expect(ShareText.line(two[0], apps) == .init(icon: "macwindow", what: "Google Chrome", happened: "Kept the processor busy", often: "6 or more times", exact: "busy \(chrome) 6+"))
        #expect(ShareText.line(two[1], apps) == .init(icon: "bell", what: "Alerts about open ports", happened: "You allowed them", often: "Once", exact: "allowed open-port 1"))
        let part = ShareText.line(.init(kind: .busy, software: photos, often: .few), apps)
        #expect(part.icon == "cpu" && part.what == "Photo analysis, part of macOS")
    }

    @Test func whatCameBackStartsWithWhatMattersHere() {
        func rec(_ template: String, _ c: [String: String], _ d: Double, _ sig: String) -> IncidentRecord {
            IncidentRecord(id: UUID(), signature: sig, category: .cpu, severity: .watch, detectorID: template, templateKey: template, startedAt: day(-d), endedAt: day(-d).addingTimeInterval(240), context: c)
        }
        let past = (1...6).map { rec("cpu.runaway", ["name": "Google Chrome", "quiet": "usual"], Double($0), "cpu:runaway:Google Chrome") }
            + (1...2).map { rec("cpu.sustained.watch", ["topCPU": "mediaanalysisd", "parts": "cpu", "quiet": "others", "others": "20"], Double($0), "load") }
        let memory = AlertMemory(load: { (past.sorted { $0.startedAt > $1.startedAt }, [:]) }, defaults: nil)
        let news = ShareNews(macs: 60, apps: apps.apps, common: [.init(kind: "memory", software: docker, seen_on: 40), .init(kind: "busy", software: chrome, seen_on: 20), .init(kind: "busy", software: photos, seen_on: 20), .init(kind: "dismissed", about: "open-port", seen_on: 20), .init(kind: "later", software: docker, seen_on: 20)])
        let rows = ShareText.back(news, apps, memory, now: now) { ["Google Chrome": chrome, "mediaanalysisd": photos][$0.name] }
        #expect(rows.map(\.title) == ["Photo analysis keeps the processor busy", "Google Chrome keeps the processor busy", "Docker uses the most memory"])
        #expect(rows.map(\.text) == ["Kept quiet here twice this week", "Already normal on this Mac", "It has not happened here this week"])
        #expect(ShareText.back(nil, apps, memory, now: now) { _ in nil }.isEmpty)
    }

    /// Anyone can send a report, so a name nobody here knows is not shown.
    @Test func aMadeUpNameIsNotShown() {
        let made = "apple:com.apple.call-this-number", memory = AlertMemory(load: { ([], [:]) }, defaults: nil)
        let news = ShareNews(macs: 60, apps: apps.apps, common: [made, "apple:com.apple.x.mds", "ABCDE12345:com.example.secret", photos, "apple:com.apple.Safari"].map { .init(kind: "busy", software: $0, seen_on: 20) })
        #expect(Set(ShareText.back(news, apps, memory, now: now) { _ in nil }.map(\.title)) == ["Photo analysis keeps the processor busy", "Safari keeps the processor busy"])

        // It happened on this Mac, so this Mac knows it.
        let r = IncidentRecord(id: UUID(), signature: "x", category: .cpu, severity: .watch, detectorID: "cpu.runaway", templateKey: "cpu.runaway", startedAt: day(-1), endedAt: day(-1).addingTimeInterval(240), context: ["name": "newthingd"])
        #expect(ShareText.back(news, apps, AlertMemory(load: { ([r], [:]) }, defaults: nil), now: now) { $0.name == "newthingd" ? made : nil }.count == 3)
    }

    @Test func anAlertSaysItIsNotJustYou() {
        let a = ShareText.others(.memory, app: "Docker", isPart: false, seen: 20, macs: 60)
        #expect(a.who == "20 or more of the 60 Macs that share" && a.rest == "also ran out of memory with Docker. It is common with this app, and not a sign that your Mac is broken.")
        let b = ShareText.others(.busy, app: "Photo analysis", isPart: true, seen: 20, macs: nil)
        #expect(b.who == "20 or more Macs that share" && b.rest.contains("common with this part of macOS"))
    }

    @Test func oneDotIsOneMacUpToSixty() {
        #expect(ShareDots.dots(60, 20) == (60, 20) && ShareDots.dots(30, 20) == (30, 20))
        #expect(ShareDots.dots(600, 200) == (60, 20) && ShareDots.dots(100_000, 20) == (60, 2))
        #expect(ShareDots.dots(20, 40) == (40, 40))   // both are rounded down, so they may disagree
    }

    @Test func otherMacsNeverDecideAboutDanger() {
        for on in [true, false] { #expect(ShareText.decides(on).contains("malware, a fake app, or a protection that turns itself off")) }
        #expect(!ShareText.decides(false).contains("other Macs"))
    }
}

@Suite @MainActor struct SharePageTests {
    @Test func theListIsOneStepBehindSettings() {
        let r = PulseRouter(); r.open(.settings)
        r.open(.settings) { $0.sharing = true }
        #expect(r.sharing && r.cameFrom?.title == "Settings")
        r.back(); #expect(r.page == .settings && !r.sharing)
    }
    @Test func aQuestionDoesNotFollowToAnotherPage() {
        let r = PulseRouter(); r.open(.settings); r.question = .start
        r.open(.alerts); #expect(r.question == nil)
    }
    @Test func stoppingAsksOnlyWhenSomethingWasSent() {
        struct NoKeys: ShareKeys { func read() -> String? { nil }; func write(_ key: String) {}; func delete() {} }
        struct Off: Error {}
        let o = OtherMacs(memory: AlertMemory(load: { ([], [:]) }, defaults: nil), records: { _ in [] }, client: ShareClient(send: { _ in throw Off() }), keys: NoKeys(), defaults: nil), r = PulseRouter()
        o.preview(.init(on: true)); r.stopSharing(o); #expect(r.question == nil && !o.isOn)
        o.preview(.init(on: true, sent: .init(week: "", at: now, facts: []))); r.stopSharing(o); #expect(r.question == .stop && o.isOn)
        o.preview(.init(on: true, attempt: .init(week: "", facts: []))); r.question = nil; r.stopSharing(o); #expect(r.question == .stop)   // it may have arrived
    }
}
