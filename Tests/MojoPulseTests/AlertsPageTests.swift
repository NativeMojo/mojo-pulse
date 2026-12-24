import Foundation
import Testing
@testable import MojoPulse

private let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/Los_Angeles")!; return c }()
private func day(_ d: Int, _ h: Int, _ m: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: m))! }
private let now = day(23, 13, 14)

private func alert(_ key: String, _ c: [String: String] = [:], _ sev: IncidentSeverity = .watch, _ cat: IncidentCategory = .security, at: Date = day(16, 21, 10), sig: String? = nil) -> Incident {
    Incident(category: cat, severity: sev, detectorID: key, templateKey: key, context: c, signature: sig ?? "\(key):\(c["name"] ?? c["process"] ?? "")", startedAt: at)
}
private func text(_ i: Incident, network: String? = nil, live: AlertLive? = nil) -> AlertText {
    AlertText.make(AlertGroup(id: "x", incidents: [i]), network: network, live: live, now: now, calendar: cal)
}

@Suite struct AlertGroupTests {
    @Test func startupItemsShareOneRowAndKeepTheirPlace() {
        let g = AlertGroup.make([alert("security.unexpectedListener", ["process": "a"]), alert("security.persistenceNew", ["name": "x"]), alert("system.updatesPending"), alert("security.persistenceNew", ["name": "y"])])
        #expect(g.map(\.key) == ["security.unexpectedListener", "security.persistenceNew", "system.updatesPending"])
        #expect(g[1].incidents.count == 2)
    }

    @Test func headerCounts() {
        let watch = AlertGroup(id: "1", incidents: [alert("cpu.runaway")]), bad = AlertGroup(id: "2", incidents: [alert("security.impersonation", [:], .issue)])
        #expect(AlertGroup.summary([]) == "Nothing to review")
        #expect(AlertGroup.summary([watch, watch]) == "2 to review, none serious")
        #expect(AlertGroup.summary([bad, watch]) == "1 serious, 1 to review")
        #expect(AlertGroup.summary([bad]) == "1 serious")
    }
}

@Suite struct AlertTextTests {
    @Test func openPortReadsAsDrawn() {
        let i = alert("security.unexpectedListener", ["process": "livekit-server", "port": "52685, 52688, 52754"])
        let t = text(i, network: "Home Wi-Fi")
        #expect(t.title == "livekit-server is open to your network")
        #expect(t.when == "Since 16 Dec, 9:10 PM")
        #expect(t.what == "This app accepts connections from other devices on Home Wi-Fi, on 3 ports.")
        #expect(text(i).what.contains("other devices on your network"))
        #expect(!t.matters!.hasPrefix("Yes"))
        #expect(text(alert("security.unexpectedListener", ["process": "a", "port": "80"], .issue)).matters!.hasPrefix("Yes"))
    }

    @Test func impersonationReadsAsDrawn() {
        let i = alert("security.impersonation", ["name": "Google Chrome", "brand": "Google Chrome", "signer": "Unsigned", "path": NSHomeDirectory() + "/Downloads/Google Chrome.app/Contents/MacOS/Google Chrome", "runBy": "Finder"], .issue, at: now.addingTimeInterval(-125))
        let live = AlertLive(pid: 9, running: true, openedAt: day(23, 13, 12), signer: .nobody, connections: .count(2, flagged: 0, unchecked: 0))
        let t = text(i, live: live)
        #expect(t.row == "Fake Google Chrome" && t.sub == "Running from Downloads")
        #expect(t.when == "Found 2 minutes ago, still running")
        #expect(t.what == "An app using the name Google Chrome is running from your Downloads folder. The real one is signed by Google. This one has no signature.")
        let f = AlertText.facts(AlertGroup(id: "x", incidents: [i]), live: live, now: now, calendar: cal)
        #expect(f.map(\.name) == ["Signed by", "Location", "Opened by", "Connected to"])
        #expect(f.map(\.value) == ["Nobody", "~/Downloads/Google Chrome.app", "Finder, 1:12 PM", "2 addresses, none flagged"])
    }

    /// Something Pulse has not looked at, or could not, is never an all-clear.
    @Test func unknownIsSaid() {
        let g = AlertGroup(id: "x", incidents: [alert("security.impersonation", ["name": "A", "brand": "Slack", "path": "/tmp/A"], .issue)])
        func fact(_ n: String, _ l: AlertLive?) -> String? { AlertText.facts(g, live: l, now: now, calendar: cal).first { $0.name == n }?.value }
        #expect(fact("Connected to", nil) == "Checking")
        #expect(fact("Connected to", AlertLive(connections: .failed)) == "Could not check")
        #expect(fact("Connected to", AlertLive(connections: .count(3, flagged: 0, unchecked: 1))) == "3 addresses, not checked")
        #expect(fact("Connected to", AlertLive(connections: .count(3, flagged: 1, unchecked: 1))) == "3 addresses, 1 flagged")
        #expect(fact("Signed by", AlertLive(signer: .unknown)) == "Unknown")
        #expect(text(g.lead).what.hasSuffix("Pulse cannot tell who signed this one."))
        #expect(text(g.lead).when.hasPrefix("Found") && !text(g.lead).when.contains("running"))
    }

    @Test func everyKindHasPlainWords() {
        let keys = ["battery.charger", "battery.chargerCritical", "thermal.serious", "thermal.critical", "engine.neural", "network.offline", "network.degraded", "network.degrade.latency", "network.degrade.loss", "network.degrade.bloat", "network.degrade.gateway", "network.degrade.rough", "network.degrade.dns", "network.speedtest", "network.egress.change", "network.lan.newDevice", "network.lan.gatewayMAC", "network.connNewCountry",
                    "security.riskyNetwork.arp", "security.riskyNetwork.dns", "security.riskyNetwork.tls", "security.insecureWifi", "security.filevaultOff", "security.sipOff", "security.gatekeeperOff", "security.firewallOff", "security.autoLoginOn", "security.guestOn", "security.persistenceNew", "security.unsignedApp", "security.suspectProcess", "security.impersonation", "security.connFlagged",
                    "security.unexpectedListener", "security.devServerExposed", "security.xprotectDetection", "security.exposedService", "security.exposedServiceRisky", "cpu.runaway", "cpu.sustained.watch", "cpu.sustained.issue", "memory.warn", "memory.critical", "swap.heavy", "swap.severe", "battery.low", "battery.critical", "battery.serviceNeeded", "battery.health", "disk.low", "disk.critical", "event.crash", "event.diskFailing", "event.panic", "system.updatesPending", "something.new"]
        let full = ["name": "tool", "process": "tool", "app": "Tool", "pct": "95", "reasons": "unsigned, running from a hidden folder", "path": "/tmp/tool", "title": "VPN — changed", "what": "Traffic — moved", "why": "It may — matter", "action": "Check — it", "detail": "A · B", "ssid": "Cafe", "net": "Cafe", "from": "20", "to": "90", "reason": "Couldn't launch — a library is missing"]
        for key in keys {
            for c in [[:], full] {
                let i = alert(key, c), t = text(i), h = HistoryText.words([IncidentRecord(i)])
                let all = [t.row, t.sub, t.title, t.when, t.what, t.matters ?? "", t.fix ?? "", t.note ?? "", h.title, h.sub]
                #expect(!all.contains { $0.contains("\u{2014}") }, "\(key) has a dash")
                #expect(!all.contains { $0.contains("  ") || $0.contains("..") || $0.contains("{") }, "\(key) reads badly: \(all)")
                #expect(![t.row, t.sub, t.title, t.what, h.title, h.sub].contains(""), "\(key) has a gap")
                #expect(!AlertButton.row(for: AlertGroup(id: "x", incidents: [i]), live: nil).isEmpty)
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
        #expect(live.connections != nil)
        let gone = await AlertLook.run(AlertGroup(id: "x", incidents: [alert("security.impersonation", ["name": "runner", "path": "/tmp/not-here/runner", "pid": "\(me)"])]))
        #expect(gone.pid == nil && gone.running == false && gone.connections == nil)
    }
}

@Suite struct AlertButtonTests {
    private func labels(_ i: [Incident], _ live: AlertLive? = nil, report: Bool = false) -> [String] { AlertButton.row(for: AlertGroup(id: "x", incidents: i), live: live, hasReport: report).map(\.label) }

    @Test func drawnRows() {
        #expect(labels([alert("security.unexpectedListener")]) == ["Allow this app", "Dismiss", "Remind me in 1 hour", "Show process"])
        let fake = alert("security.impersonation", ["path": "/x"], .issue)
        #expect(labels([fake], AlertLive(pid: 4, running: true)) == ["Quit it now", "Show in Finder", "See connections", "I trust this app"])
        #expect(labels([fake], AlertLive(running: false)) == ["Show in Finder", "I trust this app"])
        #expect(labels([alert("security.persistenceNew"), alert("security.persistenceNew")]).first == "Allow all 2")
    }

    @Test func quitIsOnlyOfferedForARunningProgram() {
        let hot = alert("cpu.runaway", ["name": "tool"])
        #expect(!labels([hot]).contains("Quit it now"))
        #expect(labels([hot], AlertLive(pid: 4)).contains("Quit it now"))
        #expect(labels([alert("event.crash")], report: true).first == "See report")
        #expect(labels([alert("event.crash")]).first == "Dismiss")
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

    @Test func connectionsAreCountedByAddress() {
        let out = "x 1 me 5u IPv4 0 0t0 TCP 10.0.0.2:5000->1.2.3.4:443 (ESTABLISHED)\nx 1 me 6u IPv4 0 0t0 TCP 10.0.0.2:5001->1.2.3.4:443 (ESTABLISHED)\nx 1 me 7u IPv6 0 0t0 TCP [fe80::1]:5002->[2001:db8::5]:443 (ESTABLISHED)\nx 1 me 8u IPv4 0 0t0 TCP 127.0.0.1:1->127.0.0.1:2 (ESTABLISHED)\nx 1 me 9u IPv4 0 0t0 TCP *:80 (LISTEN)"
        #expect(AlertWords.remotes(lsof: out) == ["1.2.3.4", "2001:db8::5"])
    }

    @Test func scriptFoldersStayInsideHome() {
        let home = NSHomeDirectory()
        #expect(AlertWords.scriptFolders(home + "/P/app/tools/x.py") { $0 == home + "/P/app" } == [home + "/P/app", home + "/P"])
        #expect(AlertWords.scriptFolders("/tmp/x.py") { _ in false } == [])
        #expect(AlertWords.scriptFolders(nil) == [])
    }
}
