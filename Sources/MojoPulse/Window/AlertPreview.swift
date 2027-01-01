#if DEBUG
import Foundation

/// Made-up alerts and events for the Alerts and History pages.
@MainActor enum AlertPreviews {
    private static func at(_ daysAgo: Int, _ h: Int, _ m: Int) -> Date {
        let cal = Calendar.current
        return cal.date(bySettingHour: h, minute: m, second: 0, of: cal.date(byAdding: .day, value: -daysAgo, to: Date())!)!
    }
    private static func make(_ key: String, _ cat: IncidentCategory, _ sev: IncidentSeverity = .watch, _ c: [String: String] = [:], _ from: Date, _ sig: String? = nil) -> Incident {
        Incident(category: cat, severity: sev, detectorID: key, templateKey: key, context: c, signature: sig ?? "\(key):\(c["name"] ?? c["process"] ?? c["app"] ?? "")", startedAt: from)
    }
    private static let home = NSHomeDirectory()

    /// Names for the website's pictures: tools anyone might have.
    static let server = Film.on ? "media-server" : "livekit-server", crashed = Film.on ? "ffmpeg" : "eza"
    static let startups: [[String: String]] = [
        item("com.docker.helper", "/Applications/Docker.app/Contents/MacOS/com.docker.helper", .named, maker: "Docker Inc", login: "Docker"),
        item("sh.brew.redis", "/opt/homebrew/opt/redis/bin/redis-server", .nobody, login: "redis-server"),
        item("com.example.sync.agent", home + "/bin/sync", .nobody, login: "sync")]
    /// A startup item as the scanner describes it.
    static func item(_ label: String, _ runs: String?, by: String? = nil, _ sign: StartupItem.Sign?, maker: String? = nil, login: String? = nil) -> [String: String] {
        typealias K = StartupItem.Key
        return ["name": label, "path": by.map { "/usr/bin/\($0)" } ?? runs, "location": "User LaunchAgents", K.file: home + "/Library/LaunchAgents/\(label).plist", K.runs: runs, K.by: by, K.sign: sign?.rawValue, K.maker: maker, K.login: login].compactMapValues { $0 }
    }
    /// Every kind of line an item can have.
    private static let kinds: [[String: String]] = [
        item("com.google.update.agent", home + "/Library/Updates/update", .nobody, login: "update"), item("com.example.tool.plist", nil, .unread), item("com.example.nightly", home + "/Projects/api/bin/nightly", .nobody, login: "nightly"),
        item("com.example.fetch", nil, by: "curl", .nobody, login: "curl"), item("com.example.old-helper", home + "/bin/old", .stranger, login: "old"), item("com.example.sync.agent", home + "/bin/sync", nil),
        item("com.google.GoogleUpdater.wake", home + "/Library/Application Support/Google/GoogleUpdater/GoogleUpdater.app/Contents/MacOS/GoogleUpdater", .named, maker: "Google LLC", login: "GoogleUpdater or Google LLC"), item("com.example.host-care.501", home + "/.local/share/care/care.py", by: "python3.14", .nobody, login: "nice")]
    static func record(_ key: String, _ c: [String: String], days: Int, minutes: Double, _ sig: String) -> IncidentRecord {
        let i = make(key, .cpu, .watch, c, at(days, 9, 30), sig)
        return IncidentRecord(id: i.id, signature: i.signature, category: i.category, severity: i.severity, detectorID: i.detectorID, templateKey: i.templateKey, startedAt: i.startedAt, endedAt: i.startedAt.addingTimeInterval(minutes * 60), context: i.context)
    }

    static func alerts(_ state: String, _ router: PulseRouter, _ s: PulseServices) {
        // `quiet.others` and `memory.others`: the same, with sharing on.
        let others = state.hasSuffix(".others"), state = state.replacingOccurrences(of: ".others", with: "")
        s.sharing.preview(others ? SharePreviews.on() : OtherMacs.Saved(asked: state != "quiet"), ids: SharePreviews.ids)
        s.engine.activeIncidents.forEach { s.engine.recordFeedback(.dismissed, for: $0) }
        let server = make("security.unexpectedListener", .security, .watch, ["process": server, "port": Film.on ? "8096" : "52685, 52688, 52754", "path": home + "/Library/Caches/\(server)", "pid": "1"], at(7, 21, 10))
        let more = [item("sh.brew.postgresql@17", "/opt/homebrew/opt/postgresql@17/bin/postgres", .nobody, login: "postgres"), item("com.example.nightly", home + "/Projects/api/bin/nightly", .nobody, login: "nightly"), item("com.example.host-care.501", home + "/.local/share/care/care.py", by: "python3.14", .nobody, login: "nice")]
        let startup = (startups + (Film.on ? [] : more)).sorted { $0["name"]! > $1["name"]! }.map { make("security.persistenceNew", .security, .watch, $0, at(7, 21, 12)) }
        let updates = make("system.updatesPending", .security, .watch, ["count": "3"], at(7, 21, 14))
        let crash = make("event.crash", .app, .watch, ["app": crashed, "count": "1", "reason": "Shut itself down after a fatal internal error", "rawReason": "EXC_CRASH (SIGABRT) · Abort trap: 6", "crashedIn": crashed, "evidence_ts": "\(Int(at(1, 18, 58).timeIntervalSince1970))", "report": "/etc/hosts"], at(1, 18, 58))
        let fake = make("security.impersonation", .security, .issue, ["name": "Google Chrome", "brand": "Google Chrome", "signer": "Unsigned", "path": home + "/Downloads/Google Chrome.app/Contents/MacOS/Google Chrome", "pid": "1", "runBy": "Finder"], Date().addingTimeInterval(-125))
        AlertLook.preview[server.signature] = AlertLive(pid: 1, running: true, openedAt: at(7, 21, 9), signer: .nobody, startedBy: "Terminal")
        AlertLook.preview[fake.signature] = AlertLive(pid: 1, running: true, openedAt: Date().addingTimeInterval(-130), signer: .nobody, startedBy: "Finder", realOne: true)
        let board = [server] + startup + [updates, crash]
        AlertLook.waiting = state == "wait"
        AlertLook.scene = AlertScene(network: "Home Wi-Fi", open: ["Docker"], update: at(12, 9, 0), uptime: state == "memory" ? 31.2 * 86400 : nil, reports: 3, isFirst: state == "serious")
        s.engine.memory.preview([])
        if state.hasPrefix("update") {
            _ = past(s, "", others)
            s.engine.resume([updates]); router.alert = AlertsPage.update
            UpdatePreviews.show(state.split(separator: ".").dropFirst().first.map(String.init) ?? "", s.updater)
            return
        }
        switch state {
        case "", "restart", "small", "memory", "port", "quiet", "serious", "nohistory", "empty":
            let now = past(s, state, others)
            s.engine.resume(state == "empty" ? [] : state == "nohistory" ? [now.memory] : state == "serious" ? [fake, now.port] : [now.restart, now.memory, now.port])
            router.alert = switch state { case "memory": now.memory.signature; case "port": now.port.signature; case "quiet": AlertsPage.quiet; default: nil }
        case "wait": break
        case let k where k.hasPrefix("key="):
            // Any kind, with the values its detector would send.
            let key = String(k.dropFirst(4)).split(separator: "+"), all = ["name": "node", "process": "node", "app": "Notely", "pct": "38", "reasons": "unsigned, running from a hidden folder", "path": home + "/bin/tool", "ssid": "Cafe Wi-Fi", "net": "Home Wi-Fi", "from": "20", "to": "90", "mins": "12", "ip": "203.0.113.7", "who": "Unknown device", "place": "Germany", "freeGB": "9.2", "freePct": "2", "health": "71", "cycles": "940", "services": "Screen Sharing", "security": "Open", "rtt": "210", "delta": "140", "topProcess": "Docker (18 GB)", "count": "3", "gatewayIP": "192.168.1.1", "used": "30.1", "total": "32", "plugin": "XProtectRemediatorPirrit", "status": "Found and removed", "evidence": "The router and another device have the same hardware address."]
            s.engine.resume([make(String(key[0]), .security, key.count > 1 ? .issue : .watch, all, Date().addingTimeInterval(-14 * 60))])
        case "old", "oldserious": s.engine.resume(state == "old" ? board : board + [fake])
        case "cafe", "cafenovpn":
            // Open Wi-Fi, with a VPN that carries only some traffic or with none.
            let open = make("security.insecureWifi", .security, .watch, ["ssid": "Cafe Guest", "security": "Open"].merging(state == "cafe" ? ["vpn": VPNUse.some.rawValue] : [:]) { $1 }, Date().addingTimeInterval(-6 * 60))
            s.engine.resume([open]); router.alert = open.signature
        case let k where k.hasPrefix("startup."):
            let team = ["website", "team1", "team2", "team3"].enumerated().map { n, t in make("security.persistenceNew", .security, .watch, item("com.example.maestro.v4.\(t)", home + "/.local/share/maestro/v4/\(t)/v4_project.py", by: "python3.14", .nobody, login: "python3.14"), n == 0 ? at(2, 20, 15) : at(0, 0, n)) }
            let mixed = [startups[2], startups[0], startups[1]].enumerated().map { make("security.persistenceNew", .security, .watch, $1, $0 == 2 ? at(1, 9, 0) : at(0, 0, 9)) }
            let now = switch k.dropFirst(8) { case "mixed": mixed; case "one": [mixed[0]]; case "kinds": kinds.map { make("security.persistenceNew", .security, .watch, $0, at(0, 0, 5)) }; default: team }
            if k == "startup.open" { AlertLook.openedItems = [team[0].signature] } else if k == "startup.kinds" { AlertLook.openedItems = Set(now.map(\.signature)) }
            s.engine.resume(now); router.alert = now[0].signature
        case "startup", "updates", "crash": s.engine.resume(board); router.alert = ["startup": startup[0], "updates": updates, "crash": crash][state]?.signature
        case "suspect":
            let odd = make("security.suspectProcess", .security, .watch, ["name": "python3.12", "signer": "Ad-hoc", "path": "/private/tmp/work/env/bin/python3.12", "cmd": "/private/tmp/work/env/bin/python3.12 \(home)/Projects/app/tools/watch.py --seconds 180", "script": home + "/Projects/app/tools/watch.py", "runBy": "claude ‹ iTerm2", "reasons": "no developer identity (ad-hoc signature), running from a temporary folder, first seen in the last day", "procs": "4", "exact_sig": "x"], Date().addingTimeInterval(-400))
            AlertLook.preview[odd.signature] = AlertLive(pid: 1, running: true, signer: .nobody)
            s.engine.resume(board + [odd]); router.alert = odd.signature
        case "ai", "aiTool":
            let place = make("ai.newPlace", .security, .watch, ["name": "Codex", "program": "python", "place": "203.0.113.66", "sent": "240 MB"], at(0, 0, 5))
            let tool = make("ai.newTool", .security, .watch, ["name": "Codex", "tool": "computer-use", "screen": "yes"], at(0, 0, 4))
            s.engine.resume(board + [place, tool]); router.alert = (state == "ai" ? place : tool).signature
        case "charger", "chargerbad", "chargerblind":
            var p = ProcessSnapshot.empty; p.sampledAt = Date()
            p.topGroupsByCPU = ["Xcode", "Claude", "Python"].enumerated().map { ProcGroup(root: ProcInfo(pid: $0 + 2, name: $1, path: "/", cpuPercent: 90, memoryBytes: 0), cpuPercent: 90, memoryBytes: 0, count: 1) }
            let b = PreviewFakes.charger(state == "charger" ? "losing" : state == "chargerbad" ? "almostempty" : "blind")!, f = b.fall!
            let i = make(f.isAlmostEmpty ? "battery.chargerCritical" : "battery.charger", .battery, f.isAlmostEmpty ? .issue : .watch, ChargerDetector.context(b, f, p, Date()), f.since)
            s.engine.resume(board.filter { $0.templateKey != "event.crash" } + [i]); router.alert = i.signature
        case "addons", "addonbad", "addoneditor", "addonaddress", "addonskill", "addonstart", "addonmaybe", "addonkeys", "addonprogram", "addonred", "addonyellow":
            let all = AddOnSamples.incidents, kind = String(state.dropFirst(5))
            s.engine.resume(state == "addonyellow" ? [all[2], all[3]] : state == "addonred" ? [all[0], all[1]] : state == "addons" ? Array(all[0...4]) : kind == "editor" ? [all[1]] : all.filter { $0.templateKey == "addons.\(kind)" }.prefix(1).map { $0 }); router.alert = s.engine.activeIncidents.first?.signature
        case "apps", "appmaker", "apphidden", "appperson":
            s.engine.resume(AppSamples.incidents); router.alert = s.engine.activeIncidents.first { $0.templateKey == "apps." + (state == "apps" ? "maker" : state.dropFirst(3)) }?.signature
        case "around":
            let (_, id) = AroundSamples.airMemory(tracker: true, added: true); var st = AroundSamples.strangers(AroundSamples.home(stranger: true))[0]; st.reach.until = Date()
            let f: [AroundFinding] = [.tracker(.init(id: id, places: ["Corner Cafe", "Office", "Library Guest"], from: AroundSamples.today(9, 20), until: AroundSamples.now)), .stranger(st), .input(.init(address: "02-05", name: "BT Keyboard K380", types: true, at: AroundSamples.today(13, 12))),
                                      .camera(.init(key: "Harbor Hotel Guest", network: "Harbor Hotel Guest", count: 1, maker: "Hikvision", at: AroundSamples.today(8, 0))), .copy(.init(key: "Home Wi-Fi", network: "Home Wi-Fi", name: "Printer", id: "x", maker: "Espressif", other: "HP", at: AroundSamples.today(7, 0))), .popups(at: AroundSamples.today(6, 0), count: 40)]
            s.engine.resume(f.map(AroundDetector.incident)); router.alert = s.engine.activeIncidents.first { $0.templateKey == "around.tracker" }?.signature
        case "flags", "flagused", "flagname", "flagair":
            func one(_ what: AroundMemory.Flag.What, _ text: String?, _ t: Date, away: TimeInterval? = nil) -> AroundFinding { .flagged(.init(key: "Home Wi-Fi", network: "Home Wi-Fi", id: AroundSamples.gadget, name: "Espressif device", noun: "gadget", picture: "chip_w", ip: "192.168.1.90", event: .init(at: t, what: what, text: text, away: away))) }
            let air = AroundFinding.Flagged(key: "air", id: "s", name: "Party Speaker", noun: "speaker", picture: "speaker_w", event: .init(at: AroundSamples.today(14, 35), what: .back, away: 7200))
            let f = [one(.used, "File Sharing", AroundSamples.today(14, 40)), one(.back, nil, AroundSamples.today(13, 0), away: 3 * 86400), one(.name, "Hallway", AroundSamples.today(12, 0)), .flagged(air)]
            s.engine.resume(f.map(AroundDetector.incident)); router.alert = s.engine.activeIncidents.first { $0.context["what"] == (state == "flagname" ? "name" : "used") }?.signature
            if state == "flagair" { router.alert = s.engine.activeIncidents.first { $0.context["key"] == "air" }?.signature }
        case "many":
            let names = (1...120).map { "a-very-long-program-name-that-keeps-going-and-going-number-\($0)" }
            s.engine.resume(names.enumerated().map { make("cpu.runaway", .cpu, .watch, ["name": $1, "pct": "104", "launchedBy": "Visual Studio Code Insiders"], at(1, 9, $0 % 60)) } + (1...40).map { make("security.persistenceNew", .security, .watch, item("com.example.tool-\($0)", "/usr/bin/true", .named, maker: "Apple", login: "true"), at(2, 9, $0)) })
            if let f = s.engine.activeIncidents.first(where: { $0.templateKey == "security.persistenceNew" }) { router.alert = f.signature }
        default: s.engine.resume(board)
        }
    }

    /// Seven made-up months, with the alerts of the drawings at their end.
    private static func past(_ s: PulseServices, _ state: String, _ others: Bool) -> (restart: Incident, memory: Incident, port: Incident) {
        func log(_ i: Incident, _ minutes: Double?, _ more: [String: String] = [:]) -> IncidentRecord {
            IncidentRecord(id: i.id, signature: i.signature, category: i.category, severity: i.severity, detectorID: i.detectorID, templateKey: i.templateKey, startedAt: i.startedAt,
                           endedAt: minutes.map { i.startedAt.addingTimeInterval($0 * 60) }, context: i.context.merging(more) { $1 })
        }
        func restart(_ days: Int, _ h: Int, _ m: Int, up: Double, _ more: [String: String] = [:]) -> Incident {
            let t = at(days, h, m); return make("event.panic", .system, .watch, ["evidence_ts": "\(Int(t.timeIntervalSince1970))", "cause": "graphics", "uptime": "\(Int(up * 86400))"].merging(more) { $1 }, t, "event:panic:\(days)")
        }
        func full(_ from: Date, _ more: [String: String] = [:]) -> Incident {
            make("memory.critical", .memory, .watch, ["topProcess": "Docker (18 GB)", "topMemory": "Docker", "used": "63.0", "total": "64", "parts": "memory,swap,cpu,thermal"].merging(more) { $1 }, from, "load")
        }
        func port(_ name: String, _ from: Date) -> Incident { make("security.unexpectedListener", .security, .watch, ["process": "node", "project": name, "port": "5173", "path": "/opt/homebrew/bin/node", "cmd": "node \(home)/Projects/\(name)/server.js", "script": home + "/Projects/\(name)/server.js", "runBy": "Terminal"], from, "security:listeners:\(name)") }
        let last = restart(1, 15, 12, up: 3.4, ["times": "3", "days": "10"]), memory = full(Date().addingTimeInterval(-14 * 60)), site = port("my-site", at(0, 0, 40))
        var rows = [log(restart(212, 9, 30, up: 4), 0), log(restart(10, 11, 5, up: 6.2), 0), log(restart(5, 16, 40, up: 1.4), 0), log(last, nil), log(memory, nil), log(site, nil)]
        for (days, minutes) in [(25, 5.2), (19, 7), (13, 9), (7, 11)] { rows.append(log(full(at(days, 14, 20)), minutes, days == 7 ? ["did": "quit Docker", "did_at": "\(Int(at(7, 14, 20).timeIntervalSince1970) + 9 * 60)"] : [:])) }
        let old = ["shop", "blog", "notes", "api"].enumerated().map { port($1, at(40 + $0 * 9, 10, 0)) }; rows += old.map { log($0, 60) }
        if others { rows += SharePreviews.photosQuiet }
        for d in 1...25 { rows.append(log(make("cpu.runaway", .cpu, .watch, ["name": "Xcode"], at(d, 10, 12), "cpu:runaway:Xcode"), 3.5, d <= 6 ? ["quiet": "usual"] : [:])) }
        for d in 1...4 { rows.append(log(make("network.offline", .network, .watch, [:], at(d, 9, 3), "internet"), 0.7, ["quiet": "short"])) }
        rows.append(log(make("network.guestsApart", .network, .watch, ["ssid": "Hotel Wi-Fi"], at(3, 20, 15), "network:apart:hotel"), 60, ["quiet": "checked"]))
        for d in 2...3 { rows.append(log(make("event.crash", .app, .watch, ["app": "Notely Helper"], at(d, 17, 45), "event:crash:notely"), 0, ["quiet": "helper"])) }
        let docker = make("security.persistenceNew", .security, .watch, ["name": "com.docker.helper"], at(4, 8, 30), "security:persistence:docker"); rows.append(log(docker, 1, ["quiet": "seen"]))
        var answers = Dictionary(uniqueKeysWithValues: old.map { ($0.signature, [AlertMemory.Answer(feedback: .mutedForever, at: $0.startedAt)]) })
        answers[docker.signature] = [.init(feedback: .mutedForever, at: at(15, 12, 0))]
        AlertLook.preview[site.signature] = AlertLive(pid: 1, running: true, openedAt: at(0, 0, 40), signer: .nobody, startedBy: "Terminal")
        s.engine.memory.preview(rows, answers: answers, failed: state == "nohistory")
        return (last, memory, site)
    }

    static func history(_ state: String, _ s: PulseServices) {
        func row(_ key: String, _ cat: IncidentCategory, _ sev: IncidentSeverity = .watch, _ c: [String: String] = [:], _ from: Date, _ seconds: TimeInterval? = 60) -> IncidentRecord {
            IncidentRecord(id: UUID(), signature: "preview:\(key):\(c["name"] ?? "")", category: cat, severity: sev, detectorID: key, templateKey: key, startedAt: from, endedAt: seconds.map(from.addingTimeInterval), context: c)
        }
        switch state {
        case "empty": s.history.preview([])
        case "failed": s.history.preview([], failed: true)
        case "startup": s.history.preview(["website", "team1", "team2", "team3"].map { row("security.persistenceNew", .security, .watch, item("com.example.maestro.v4.\($0)", home + "/run.py", by: "python3.14", .nobody), at(1, 6, 39)) } + [row("security.persistenceNew", .security, .watch, startups[0], at(2, 9, 12))])
        case "charger": s.history.preview([row("battery.chargerCritical", .battery, .issue, ["from": "63", "low": "6", "pct": "8"], at(0, 0, 5), 140 * 60), row("network.lan.newDevice", .network, .watch, ["who": "Unknown device", "ssid": "Home Wi-Fi"], at(0, 0, 3))])
        case "board":
            var rows = (0..<14).map { row("cpu.runaway", .cpu, .watch, ["name": "rustc", "launchedBy": "cargo", "pct": "180"], at(0, 0, 50 - $0), $0 == 3 ? 48 : 31) }
            rows += [row("network.lan.newDevice", .network, .watch, ["who": "Unknown device", "ssid": "Home Wi-Fi"], at(0, 0, 30)), row("system.updatesPending", .security, .watch, ["count": "3"], at(0, 0, 20))]
            rows += [row("battery.critical", .battery, .issue, ["pct": "9"], at(1, 21, 4)), row("event.crash", .app, .watch, ["app": crashed, "reason": "Shut itself down after a fatal internal error"], at(1, 18, 58)), row("network.offline", .network, .issue, [:], at(1, 9, 12), 28 * 60 + 8)]
            rows += ["Slack", "Xcode", "node"].enumerated().map { row("cpu.runaway", .cpu, .watch, ["name": $1, "pct": "101"], at(1, 8, 40 - $0)) }
            if Film.on {
                rows += [row("security.unexpectedListener", .security, .watch, ["process": server, "port": "8096"], at(2, 16, 20)), row("network.offline", .network, .issue, [:], at(2, 11, 3), 4 * 60), row("cpu.runaway", .cpu, .watch, ["name": "Photos", "pct": "140"], at(2, 9, 41), 380), row("network.lan.newDevice", .network, .watch, ["who": "Printer", "ssid": "Home Wi-Fi"], at(3, 18, 12)), row("system.updatesPending", .security, .watch, ["count": "1"], at(5, 10, 5)), row("event.crash", .app, .watch, ["app": "Notely", "reason": "Shut itself down after a fatal internal error"], at(6, 15, 30))]
            } else { for (day, n) in [(2, 9), (3, 4), (4, 2), (5, 5), (6, 3)] { rows += (0..<n).map { row("security.suspectProcess", .security, .watch, ["name": "tool-\($0)", "reasons": "unsigned, running from a hidden folder"], at(day, 12, 59 - $0)) } } }
            s.history.preview(rows)
        default: break
        }
    }
}
#endif
