import Foundation
import Testing
@testable import MojoPulse

private let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/Los_Angeles")!; return c }()
private func day(_ d: Int, _ h: Int, _ m: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: m))! }
private let now = day(23, 13, 14)

private func alert(_ key: String, _ c: [String: String] = [:], _ sev: IncidentSeverity = .watch, _ cat: IncidentCategory = .security, at: Date = day(16, 21, 10), sig: String? = nil) -> Incident {
    Incident(category: cat, severity: sev, detectorID: key, templateKey: key, context: c, signature: sig ?? "\(key):\(c["name"] ?? c["process"] ?? "")", startedAt: at)
}
private func text(_ i: Incident, _ scene: AlertScene = AlertScene(), live: AlertLive? = nil) -> AlertText {
    AlertText.make(AlertGroup(id: "x", incidents: [i]), scene: scene, live: live, now: now, calendar: cal)
}
private let restarts = alert("event.panic", ["evidence_ts": "\(Int(day(22, 15, 12).timeIntervalSince1970))", "times": "3", "days": "10", "cause": "graphics"], .watch, .system)
private let memory = alert("memory.critical", ["topProcess": "Docker (18 GB)", "topMemory": "Docker", "parts": "memory,swap,cpu,thermal"], .watch, .memory, at: now.addingTimeInterval(-14 * 60 - 5), sig: "load")
private let project = alert("security.unexpectedListener", ["process": "node", "project": "my-site", "port": "5173", "runBy": "Terminal"])

@Suite struct AlertGroupTests {
    @Test func startupItemsShareOneRowAndKeepTheirPlace() {
        let g = AlertGroup.make([alert("security.unexpectedListener", ["process": "a"]), alert("security.persistenceNew", ["name": "x"]), alert("system.updatesPending"), alert("security.persistenceNew", ["name": "y"])])
        #expect(g.map(\.key) == ["security.unexpectedListener", "security.persistenceNew", "system.updatesPending"])
        #expect(g[1].incidents.count == 2)
    }

    @Test func headerCounts() {
        let watch = AlertGroup(id: "1", incidents: [memory]), bad = AlertGroup(id: "2", incidents: [alert("security.impersonation", [:], .issue)]), later = AlertGroup(id: "3", incidents: [project])
        #expect(AlertGroup.summary([]) == "Nothing needs you" && AlertGroup.summary([later]) == "Nothing needs you now")
        #expect(AlertGroup.summary([watch, watch, later]) == "2 need you, none serious" && AlertGroup.summary([watch]) == "1 needs you, none serious")
        #expect(AlertGroup.summary([bad, watch]) == "1 serious, 1 more needs you" && AlertGroup.summary([bad, later]) == "1 serious")
        #expect(AlertGroup.pressing([bad, watch, later]) == 2)
    }

    @Test("What needs the user comes before what can wait, whatever came first")
    func places() {
        let g = AlertGroup.make([project, alert("system.updatesPending"), memory, restarts, alert("security.impersonation", [:], .issue)])
        #expect(g.map(\.place) == [.now, .needs, .needs, .time, .time])
        #expect(g.map(\.key).prefix(3) == ["security.impersonation", "memory.critical", "event.panic"])
        func place(_ i: Incident) -> AlertGroup.Place { AlertGroup(id: "", incidents: [i]).place }
        #expect(place(alert("security.unexpectedListener", ["process": "a", "away": "Cafe"])) == .needs)
        #expect(place(alert("event.crash", ["count": "4"])) == .needs && place(alert("event.crash")) == .time)
        #expect(place(alert("event.panic")) == .time)
    }
}

@Suite struct AlertTextTests {
    @Test("Dates follow the order this Mac writes them in")
    func dayOrder() {
        let cal = Calendar(identifier: .gregorian), day = cal.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 12))!, next = cal.date(from: DateComponents(year: 2027, month: 1, day: 5))!
        func at(_ place: String, _ now: Date) -> String { AlertWords.day(day, now: now, calendar: cal, locale: Locale(identifier: place)) }
        #expect(at("en_US", day) == "Dec 17" && at("en_US", next) == "Dec 17, 2026")
        #expect(at("en_GB", day) == "17 Dec" && at("en_GB", next) == "17 Dec 2026")
        #expect(at("en_DE", day).hasPrefix("17"))
    }

    @Test func openPortReadsAsDrawn() {
        let t = text(project, AlertScene(network: "Home Wi-Fi"), live: AlertLive(pid: 1, running: true, openedAt: day(23, 10, 24)))
        #expect(t.row == "my-site" && t.sub == "Open to your network" && t.title == "my-site is open to your network")
        #expect(t.when == "Started today, 10:24 AM, from Terminal" && t.isFine)
        #expect(t.step == "Nothing to fix while you are at home" && t.why == "This looks like your own project. Allow it once and Pulse stops asking, for every script in the project.")
        #expect(t.what == "A server in your my-site folder answers other devices on this Wi-Fi, not just this Mac. Many developer tools do this by default.")
        #expect(t.more.map(\.title) == ["When it would matter", "To keep it to this Mac"])
        #expect(text(project, live: AlertLive(openedAt: day(17, 21, 9))).when == "Started Dec 17, 9:09 PM, from Terminal")
        // An app nobody knows is not called the user's own.
        let app = text(alert("security.unexpectedListener", ["process": "livekit-server", "port": "52685, 52688, 52754"]), AlertScene(onWiFi: false))
        #expect(app.what == "livekit-server accepts connections from other devices on this network, on 3 ports." && app.step == "Allow it if you use it")
        #expect(!app.why.contains("your own project"))
        let away = text(alert("security.unexpectedListener", ["process": "node", "project": "my-site", "away": "Cafe"]))
        #expect(!away.isFine && away.step == "Stop it while you are here" && !away.why.contains("VPN") && away.matters!.hasPrefix("Yes"))
    }

    @Test func restartsReadAsDrawn() {
        let t = text(restarts, AlertScene(update: day(11, 9, 0), reports: 3))
        #expect(t.row == "Restarted by itself" && t.sub == "3 times in 10 days" && t.title == "This Mac restarted by itself 3 times in 10 days" && t.when == "Last time yesterday, 3:12 PM")
        #expect(t.step == "Install the macOS update" && t.why == "An update has been waiting for 12 days. Updates often fix this kind of crash.")
        #expect(t.matters == "Yes. Once is usually nothing. Three times in 10 days means something is wrong, and you can lose work that is not saved.")
        #expect(t.then.last == "Still happening? Show the crash reports to Apple Support. All 3 are on this Mac.")
        // No update is known, and one report is gone: neither is claimed.
        let bare = text(restarts, AlertScene(reports: 2))
        #expect(bare.step == "Check for a macOS update" && bare.why == "Updates often fix this kind of crash." && bare.then.last == "Still happening? Show the crash reports to Apple Support.")
        #expect(text(alert("event.panic")).matters!.hasPrefix("Once is usually nothing"))
    }

    @Test func fullMemoryReadsAsDrawn() {
        let t = text(memory, AlertScene(open: ["Docker"], uptime: 31.2 * 86400))
        #expect(t.row == "Memory is full" && t.sub == "Docker uses the most" && t.title == "Memory is full, so this Mac is slow" && t.when == "For 14 minutes")
        #expect(t.step == "Quit Docker if you are not using it" && t.why == "It holds 18 GB, more than any other app. Save your work first.")
        #expect(t.what.hasSuffix("The busy processor and the heat come from the same cause, so Pulse tells you once, not three times."))
        #expect(t.then == ["In Docker, open Settings, Resources, and lower the memory limit to 8 GB.", "Restart the Mac. It has been on for 31 days."])
        // Something that cannot be quit like an app is not offered for quitting.
        let hidden = AlertGroup(id: "x", incidents: [memory])
        #expect(text(memory).step == "See what Docker is doing" && AlertButton.first(for: hidden).map(\.label) == ["See what uses memory"])
        #expect(AlertButton.first(for: hidden, scene: AlertScene(open: ["Docker"])).map(\.label) == ["Quit Docker", "See what uses memory"])
        // Fewer parts, fewer claims.
        #expect(!text(alert("memory.critical", ["topProcess": "Docker (18 GB)", "parts": "memory,swap"], .watch, .memory)).what.contains("same cause"))
    }

    @Test func impersonationReadsAsDrawn() {
        let i = alert("security.impersonation", ["name": "Google Chrome", "brand": "Google Chrome", "signer": "Unsigned", "path": NSHomeDirectory() + "/Downloads/Google Chrome.app/Contents/MacOS/Google Chrome", "runBy": "Finder"], .issue, at: now.addingTimeInterval(-125))
        let live = AlertLive(pid: 9, running: true, openedAt: day(23, 13, 12), signer: .nobody, realOne: true), t = text(i, live: live), g = AlertGroup(id: "x", incidents: [i])
        #expect(t.title == "A fake app is running" && t.sub == "Calls itself Google Chrome" && t.when == "Opened today, 1:12 PM")
        #expect(t.step == "Quit it, then move it to the Trash" && t.matters == "Yes. Fake browsers are made to steal passwords and card numbers.")
        #expect(AlertText.proof(g, scene: AlertScene(isFirst: true), live: live) == [
            .init(title: "It calls itself Google Chrome, but Google did not sign it", text: "The real Chrome always carries Google's signature"),
            .init(title: "It runs from your Downloads folder", text: "Apps you install run from Applications"),
            .init(title: "This Mac has never run it before today", text: "Your real Chrome is still in Applications, and it is fine")])
        #expect(text(i, live: AlertLive(running: false)).title == "A fake app was running")
    }

    /// Something Pulse has not looked at, or could not, is never claimed.
    @Test func onlyWhatWasCheckedIsProof() {
        let g = AlertGroup(id: "x", incidents: [alert("security.impersonation", ["name": "A", "brand": "Slack", "path": "/Applications/A.app/Contents/MacOS/A"], .issue)])
        func proof(_ l: AlertLive?, _ scene: AlertScene = AlertScene()) -> [String] { AlertText.proof(g, scene: scene, live: l).map { "\($0.title). \($0.text)" } }
        #expect(proof(AlertLive(signer: .unknown)) == ["It calls itself Slack, but its signature cannot be checked. The real Slack always carries Slack's signature"])
        #expect(proof(nil).first?.contains("cannot be checked") == true)
        #expect(proof(AlertLive(signer: .nobody), AlertScene(isFirst: true)).last?.hasSuffix("At least not since Pulse was installed") == true)
        #expect(!text(g.lead).when.contains("Opened"))
    }

    @Test func everyKindHasPlainWords() {
        let keys = ["addons.bad", "addons.keys", "addons.maybe", "addons.address", "addons.program", "addons.skill", "addons.start", "around.stranger", "around.copy", "around.camera", "around.tracker", "around.input", "around.popups", "apps.maker", "apps.hidden", "apps.person", "battery.charger", "battery.chargerCritical", "thermal.serious", "thermal.critical", "engine.neural", "network.offline", "network.degraded", "network.degrade.latency", "network.degrade.loss", "network.degrade.bloat", "network.degrade.gateway", "network.degrade.rough", "network.degrade.dns", "network.speedtest", "network.egress.change", "network.lan.newDevice", "network.lan.gatewayMAC", "network.connNewCountry",
                    "security.riskyNetwork.arp", "security.riskyNetwork.dns", "security.riskyNetwork.tls", "security.insecureWifi", "security.filevaultOff", "security.sipOff", "security.gatekeeperOff", "security.firewallOff", "security.autoLoginOn", "security.guestOn", "security.persistenceNew", "network.guestsApart", "security.unsignedApp", "security.suspectProcess", "security.impersonation", "security.connFlagged",
                    "security.unexpectedListener", "security.devServerExposed", "security.xprotectDetection", "security.exposedService", "security.exposedServiceRisky", "cpu.runaway", "cpu.sustained.watch", "cpu.sustained.issue", "memory.warn", "memory.critical", "swap.heavy", "swap.severe", "battery.low", "battery.critical", "battery.serviceNeeded", "battery.health", "disk.low", "disk.critical", "event.crash", "event.diskFailing", "event.panic", "system.updatesPending", "something.new"]
        let full = ["name": "tool", "process": "tool", "app": "Tool", "pct": "95", "reasons": "unsigned, running from a hidden folder", "path": "/tmp/tool", "title": "VPN — changed", "what": "Traffic — moved", "why": "It may — matter", "action": "Check — it", "detail": "A · B", "ssid": "Cafe", "net": "Cafe", "from": "20", "to": "90", "reason": "Couldn't launch — a library is missing"]
        for key in keys {
            for c in [[:], full] {
                let i = alert(key, c), t = text(i), h = HistoryText.words([IncidentRecord(i)])
                let all = [t.row, t.sub, t.title, t.when, t.what, t.matters ?? "", t.step, t.why, h.title, h.sub] + t.then + t.more.map(\.text)
                #expect(!all.contains { $0.contains("\u{2014}") }, "\(key) has a dash")
                #expect(!all.contains { $0.contains("  ") || $0.contains("..") || $0.contains("{") }, "\(key) reads badly: \(all)")
                #expect(![t.row, t.sub, t.title, t.what, t.step, t.why, h.title, h.sub].contains(""), "\(key) has a gap")
                #expect(!t.step.hasSuffix(".") && !t.title.hasSuffix("."), "\(key) ends its headline with a dot")
                let g = AlertGroup(id: "x", incidents: [i]), all2 = (AlertButton.first(for: g, hasReport: true) + AlertButton.foot(for: g)).map(\.label)
                // A known bad add-on stays until it is gone, so it has no way to put it aside.
                #expect(AlertButton.foot(for: g).isEmpty == (key == "addons.bad") && Set(all2).count == all2.count, "\(key): \(all2)")
            }
        }
    }
}

@Suite struct AlertLookTests {
    /// Looks at this test runner itself: found by its exact path, or not at all.
    @Test func findsOnlyTheExactProgram() async {
        let me = Int(ProcessInfo.processInfo.processIdentifier), path = ProcessPath.resolve(pid: me, fallback: "")
        let live = await AlertLook.run(AlertGroup(id: "x", incidents: [alert("security.impersonation", ["name": "runner", "path": path, "pid": "\(me)"])]))
        #expect(live.pid == me && live.running == true)
        #expect(live.openedAt.map { $0 < Date() && $0 > Date().addingTimeInterval(-86400) } == true)
        #expect(live.signer != nil)
        let gone = await AlertLook.run(AlertGroup(id: "x", incidents: [alert("security.impersonation", ["name": "runner", "path": "/tmp/not-here/runner", "pid": "\(me)"])]))
        #expect(gone.pid == nil && gone.running == false)
    }
}

@Suite struct AlertButtonTests {
    private func group(_ i: Incident...) -> AlertGroup { AlertGroup(id: "x", incidents: i) }
    private func first(_ g: AlertGroup, _ scene: AlertScene = AlertScene(), _ live: AlertLive? = nil, report: Bool = false) -> [String] { AlertButton.first(for: g, scene: scene, live: live, hasReport: report).map(\.label) }
    private func foot(_ g: AlertGroup, asked: Bool = false) -> [String] { AlertButton.foot(for: g, wasAsked: asked).map(\.label) }

    @Test func drawnRows() {
        #expect(first(group(project), AlertScene(), AlertLive(pid: 4)) == ["Allow my-site", "Stop it"] && foot(group(project)) == ["Dismiss", "Show the process"])
        #expect(first(group(restarts), AlertScene(reports: 3)) == ["Open Software Update", "See the crash reports"] && first(group(restarts)) == ["Open Software Update"])
        #expect(foot(group(restarts)) == ["Remind me tomorrow", "Dismiss"] && foot(group(memory)) == ["Remind me in 1 hour", "Dismiss", "This is normal for Docker"])
        let fake = group(alert("security.impersonation", ["path": "/x"], .issue))
        #expect(first(fake, AlertScene(), AlertLive(pid: 4, running: true)) == ["Quit it now", "Show in Finder"] && foot(fake) == ["I know this app"])
        #expect(first(fake, AlertScene(), AlertLive(running: false)) == ["Show in Finder"])
        #expect(first(group(alert("security.persistenceNew"), alert("security.persistenceNew"))).first == "Allow all 2")
        #expect(foot(group(project), asked: true).last == "Keep this quiet again")
    }

    @Test func quitIsOnlyOfferedForARunningProgram() {
        let hot = group(alert("cpu.runaway", ["name": "tool"]))
        #expect(!first(hot).contains("Quit it now") && first(hot, AlertScene(), AlertLive(pid: 4)).contains("Quit it now"))
        #expect(first(group(alert("event.crash")), report: true) == ["See the report"] && first(group(alert("event.crash"))).isEmpty)
    }

    @Test("The menu only has a button for what is safe to press without reading more")
    func inTheMenu() {
        func menu(_ g: AlertGroup, _ scene: AlertScene = AlertScene()) -> String? { AlertButton.menu(for: g, scene: scene)?.label }
        #expect(menu(group(restarts)) == "Open Software Update" && menu(group(memory), AlertScene(open: ["Docker"])) == "Quit Docker")
        #expect(menu(group(alert("security.impersonation", ["path": "/x"], .issue))) == "Show in Finder")
        #expect(menu(group(alert("security.persistenceNew"), alert("security.persistenceNew"))) == nil && menu(group(alert("cpu.runaway", ["name": "tool"]))) == nil)
    }
}

@Suite struct AlertWordsTests {
    @Test func portCounts() {
        #expect(AlertWords.portCount("5173, 8080, 9000 +4") == 7)
        #expect(AlertWords.portCount("80") == 1)
        #expect(AlertWords.portCount(nil) == 0)
    }

    @Test func startupNames() {
        #expect(AlertWords.startupName("sh.brew.redis") == "Redis")
        #expect(AlertWords.startupName("sh.brew.postgresql@17") == "PostgreSQL 17")
        #expect(AlertWords.startupName("com.nativemojo.maestro-job-observer.501") == "maestro-job-observer")
        #expect(AlertWords.startupName("com.example.sync.agent") == "sync agent")
        #expect(AlertWords.startupName(nil) == "A new item")
        #expect(AlertWords.startupSource("/opt/homebrew/opt/redis/bin/redis-server") == "Homebrew")
        #expect(AlertWords.startupSource(nil) == "Unknown source")
    }

    @Test func reasonsBecomePhrases() {
        #expect(AlertWords.reasons("no developer identity (ad-hoc signature), running from a temporary folder, first seen in the last day") == ["has no known developer", "is running from a temporary folder", "is new on this Mac"])
        #expect(AlertWords.list(["a", "b", "c"], limit: 5) == "a, b and c")
        #expect(AlertWords.list(["a", "b", "c", "d"]) == "a, b and 2 more")
        #expect(AlertWords.list(["a", "b"]) == "a and b")
    }

    @Test func times() {
        #expect(AlertWords.moment(day(22, 18, 58), now: now, calendar: cal) == "Yesterday, 6:58 PM")
        #expect(AlertWords.moment(day(23, 9, 5), now: now, calendar: cal, inSentence: true) == "9:05 AM")
        #expect(AlertWords.ago(now.addingTimeInterval(-30), now: now, calendar: cal) == "just now")
        #expect(AlertWords.length(48) == "48 sec" && AlertWords.length(1690) == "28 min" && AlertWords.length(7800) == "2 hr 10 min")
    }

    @Test func scriptFoldersStayInsideHome() {
        let home = NSHomeDirectory()
        #expect(AlertWords.scriptFolders(home + "/P/app/tools/x.py") { $0 == home + "/P/app" } == [home + "/P/app", home + "/P"])
        #expect(AlertWords.scriptFolders("/tmp/x.py") { _ in false } == [])
        #expect(AlertWords.scriptFolders(nil) == [])
    }
}
