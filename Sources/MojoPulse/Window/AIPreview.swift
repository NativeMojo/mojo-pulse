#if DEBUG
import AIModel
import Foundation

/// Sample data in the shape of the design's boards, for states that a healthy
/// Mac does not show. `records` turns on reading for this process only.
@MainActor enum AIPreview {
    /// What is open, searched for or shown on top of the page.
    static var pick: AIPick?, totals: AITotals?, search: String?, lookup: AIContext.Lookup?, busy = false
    /// The map as it was this many minutes ago.
    static var back: Int?
    static func clear() { pick = nil; totals = nil; search = nil; lookup = nil; busy = false; back = nil }
    /// Makes the sample read like the Mac in the drawings: 14 cores, and no real names.
    static func adjust(_ c: inout AIContext) {
        guard busy else { return }
        c.cores = 14; c.network = "Home Wi-Fi"; c.signer = { _ in "No developer" }; c.device = { $0 == "192.168.1.24" ? "Living room iPad" : nil }; c.portSignature = { "security:listeners:\($0)" }; c.allowedPorts = []
        c.lastUsed = { _ in Calendar.current.date(bySettingHour: 16, minute: 12, second: 0, of: Date(timeIntervalSinceNow: -86400)) }
        if let lookup { c.lookup = { _ in lookup } }
    }

    /// The states of the "Click anything" boards: `ax`, `ax.program`, `ax.odd` and so on.
    static func boards(_ state: String, _ router: PulseRouter, _ ai: AIMonitor) {
        busy = true; var s = AISample.snapshot(), odd: [AIOddity] = [], feed = AIMonitor.Feed.ok
        let gb = 1_073_741_824.0, used = UInt64(35.7 * gb), all = UInt64(48 * gb)
        totals = .make(s.engines, cores: 14, cpuUsed: 32, memoryUsed: used, memoryTotal: all)
        switch state {
        case "program": pick = .program("claude", "python")
        case "programlow": pick = .program("chatgpt", "python")
        case "place": pick = .place("GitHub")
        case "placelow": pick = .place("Google")
        case "claude", "chatgpt", "gemini", "ollama", "grok": pick = .ai(state)
        case "chip": pick = .program("claude", "bash")
        case "chipone": pick = .program("claude", "redis-server")
        case "helpers": pick = .helpers("chatgpt")
        case "more": pick = .morePlaces
        case "model": pick = .model
        case "coming": pick = .coming
        case "ports": pick = .ports
        case "odd", "oddquiet":
            s = AISample.snapshot(odd: true); odd = AIFacts.oddities(s.lines, seen: [], watchingSince: .distantPast); if state == "odd" { pick = .place("203.0.113.66") }
        case "rest":
            // Some time later: nothing works, and what was used is over.
            let now = FlowWatcher.minute(Date()); s.incoming = []
            for i in s.engines.indices where s.engines[i].running { s.engines[i].cpu = 0.03 }
            for i in s.lines.indices { s.lines[i].seconds = [:]; s.lines[i].minutes = s.lines[i].minutes.filter { $0.key < now - 6 } }
            totals = .make(s.engines, cores: 14, cpuUsed: 6, memoryUsed: used, memoryTotal: all)
        case "port":
            s.ports = s.ports.map { AIModel.OpenPort(engine: $0.engine, program: $0.program, port: $0.port, thisMacOnly: $0.port != 8000) }
            s.incoming.append(Incoming(engine: "chatgpt", via: "python", port: 8000, from: "192.168.1.24", thisMac: false)); pick = .ports
        case "blind": ai.preview(snapshot: s, feed: .ok, records: nil); s.watchedSince = nil; s.lines = []; s.incoming = []; s.ports = []; feed = .failed(lastGood: Date(timeIntervalSinceNow: -700)); pick = .program("claude", "python")
        case "finished": s.lines.append(AISample.line("claude", "curl", Place(name: "GitHub", sure: .service, country: "United States"), [("140.82.116.5", 0.2, 0.3, 1, 0, 2)], 57...59, ran: 3)); pick = .program("claude", "curl")
        case "asking", "failed", "off": lookup = state == "asking" ? .asking : state == "failed" ? .failed : .off; s = AISample.snapshot(unnamed: true); pick = .place("34.149.66.137")
        case "over": router.aiEngine = "claude"
        case "procs", "one", "none", "list": router.aiEngine = "claude"; router.aiFocus = AIFocus(tab: .processes, group: "python", process: state == "one" ? s.engines[0].list.first { $0.id.pid == 48213 }?.id : nil); if state == "none" { search = "postgres" }
        case "conns": router.aiEngine = "claude"; router.aiFocus = AIFocus(tab: .connections)
        case "heavy": var e = s.engines; e[1].cpu = 0.68 * 14; e[1].memory = UInt64(21.4 * gb); totals = .make(e, cores: 14, cpuUsed: 92, memoryUsed: UInt64(45.9 * gb), memoryTotal: all)
        case "first": totals = .make(s.engines, cores: 14, cpuUsed: nil, memoryUsed: used, memoryTotal: all)
        case "noai": s = AISample.snapshot(); for i in s.engines.indices { s.engines[i] = AIState(id: s.engines[i].id, name: s.engines[i].name, app: true, commandLine: true) }; s.lines = []; s.incoming = []; s.ports = []; totals = .make(s.engines, cores: 14, cpuUsed: 14, memoryUsed: UInt64(12.1 * gb), memoryTotal: all)
        case "unread": totals = AITotals(cpu: .init(value: "Unknown", note: "Pulse could not read it. It will try again in 1 minute"), memory: .init(value: "Unknown", note: "Pulse could not read it. It will try again in 1 minute"))
        default: break
        }
        ai.preview(snapshot: s, feed: feed, records: AISample.records(), access: AISample.access(), seen: [AISeen(kind: .ai, ai: "grok", name: "", detail: "", first: .distantPast, last: Date(timeIntervalSinceNow: -86400), allowed: false)], oddities: odd, model: ("qwen3", UInt64(8.1 * gb), Date(timeIntervalSinceNow: -840)), busy: worked(s))
        ai.readsRecords = true
    }
    static func worked(_ s: Snapshot) -> AIBusy { var b = AIBusy(); b.take(s); return b }

    static func apply(_ state: String, _ router: PulseRouter, _ ai: AIMonitor) async {
        if state == "ax" || state.hasPrefix("ax.") { boards(String(state.dropFirst(3)), router, ai); return }
        if state.hasPrefix("am.") { AICalm.apply(String(state.dropFirst(3)), ai); return }
        switch state {
        case "live": ai.readsRecords = true
        case "today": ai.readsRecords = true; ai.preview(since: Date(timeIntervalSinceNow: -9e5)); router.aiTab = .today
        case "access": ai.readsRecords = true; router.aiTab = .access
        case "today-line": MyMaestro.previewInstalled = false; await apply("today-off", router, ai)
        case "today-off": router.aiTab = .today; ai.preview(snapshot: sample(), feed: .ok, records: nil, seen: seen, since: Date(timeIntervalSinceNow: -9e5), slots: ["claude": [98, 99, 100, 130, 131], "chatgpt": [120, 121]])
        case "empty": ai.preview(snapshot: Snapshot(), feed: .ok, records: nil)
        case "looking": ai.preview(snapshot: nil, feed: .starting, records: nil)
        case "blind": var s = sample(); s.watchedSince = nil; s.lines = []; s.incoming = []; s.ports = []; ai.preview(snapshot: s, feed: .failed(lastGood: Date(timeIntervalSinceNow: -700)), records: nil)
        case "sample": let s = sample(); ai.preview(snapshot: s, feed: .ok, records: nil, model: ("qwen3", 8_100_000_000, nil), busy: worked(s))
        case "odd":
            var s = sample(); let now = FlowWatcher.minute(Date())
            s.lines.append(Line(engine: "chatgpt", via: "python", place: Place(name: "203.0.113.66", sure: .unknown), minutes: [now - 5: Bytes(rx: 1_000_000, tx: 120_000_000), now: Bytes(rx: 0, tx: 120_000_000)], info: RouteInfo(process: "python", chain: ["codex", "zsh", "python"], first: Date(timeIntervalSinceNow: -360))))
            let o = AIFacts.oddities(s.lines, seen: [], watchingSince: .distantPast)
            ai.preview(snapshot: s, feed: .ok, records: ["chatgpt": record(Date(timeIntervalSinceNow: -361))], oddities: o)
        default: ai.readsRecords = true; router.aiEngine = state
        }
    }
    static func record(_ t: Date) -> AIRecord { var r = AIRecord(); r.recent = [Action(time: t, kind: "command", detail: "python upload.py --all ./exports", folder: "/w/weather-bar")]; return r }
    static var seen: [AISeen] { [AISeen(kind: .tool, ai: "chatgpt", name: "computer-use", detail: "", first: Date(timeIntervalSinceNow: -5000), last: Date(), allowed: false), AISeen(kind: .place, ai: "claude", name: "npm registry", detail: "node", first: Date(timeIntervalSinceNow: -3000), last: Date(), allowed: false)] }
    static func sample() -> Snapshot {
        var s = Snapshot(); s.watchedSince = Date(timeIntervalSinceNow: -3600); let now = FlowWatcher.minute(Date())
        s.engines = [AIState(id: "claude", name: "Claude", app: true, commandLine: true, running: true, processes: 148, memory: 4_100_000_000, programs: ["git": 9, "node": 18]), AIState(id: "chatgpt", name: "ChatGPT", app: true, commandLine: true, running: true, processes: 51, memory: 1_900_000_000, programs: ["python": 3]), AIState(id: "gemini", name: "Gemini", app: false, commandLine: true, running: true, processes: 6), AIState(id: "ollama", name: "Ollama", app: true, commandLine: true, running: true, processes: 2), AIState(id: "grok", name: "Grok", app: true, commandLine: true)]
        func l(_ e: String, _ v: String?, _ p: String, _ out: UInt64, _ inn: UInt64, _ m: ClosedRange<Int>) -> Line { let n = UInt64(m.count); return Line(engine: e, via: v, place: Place(name: p, sure: .service), minutes: Dictionary(uniqueKeysWithValues: m.map { (now - 59 + $0, Bytes(rx: inn * 1_000_000 / n, tx: out * 1_000_000 / n)) }), seconds: AISample.seconds(Double(inn) / Double(n) / 0.06, Double(out) / Double(n) / 0.06), info: RouteInfo(process: v ?? e)) }
        s.lines = [l("claude", nil, "Anthropic", 38, 4, 0...59), l("claude", "git", "GitHub", 6, 3, 52...59), l("claude", "node", "npm registry", 2, 11, 50...59), l("chatgpt", nil, "OpenAI", 71, 9, 12...59), l("chatgpt", "python", "Amazon cloud", 7, 6, 38...59), l("gemini", nil, "Google", 1, 3, 44...59)]
        s.incoming = [Incoming(engine: "chatgpt", via: "python", port: 8000, from: "Chrome", thisMac: true)]; s.ports = [AIModel.OpenPort(engine: "chatgpt", program: "python", port: 8000, thisMacOnly: true)]
        return s
    }
}

/// The Mac in the "Click anything" drawings: 243 processes of four AIs.
enum AISample {
    static let folders = ["shop-app", "photo-site", "api-server", "site", "weather-bar"]
    typealias Address = (ip: String, out: Double, inn: Double, connections: Int, open: Int, ago: Double)

    static func processes(_ ai: String, _ name: String, _ n: Int, own: Bool = false, helper: Bool = false, _ mb: Double, _ cpu: Double, _ folders: [String], from first: pid_t, ages: [Double] = [124, 41, 6]) -> [AIProcess] {
        let weights = (0..<n).map { 1 / Double($0 + 2) }, sum = weights.reduce(0, +), chain = own ? [ai == "chatgpt" ? "codex" : ai] : [ai == "chatgpt" ? "codex" : ai, "zsh", name]
        return (0..<n).map { i in AIProcess(id: ProcID(pid: first + pid_t(i * 7), start: UInt64((Date().timeIntervalSince1970 - ages[i % ages.count] * 60 - Double(i)) * 1e6)), name: name, path: "/opt/homebrew/bin/\(name)", chain: chain, own: own, helper: helper, memory: UInt64(mb * weights[i] / sum * 1_048_576), cpu: cpu * weights[i] / sum, folder: folders.isEmpty ? nil : "/w/\(folders[i % folders.count])") }
    }
    static func line(_ ai: String, _ via: String?, _ place: Place, _ a: [Address], _ m: ClosedRange<Int>, users: [ProcID] = [], ran: Double = 1800) -> Line {
        let now = FlowWatcher.minute(Date()), n = Double(m.count), out = a.reduce(0) { $0 + $1.out }, inn = a.reduce(0) { $0 + $1.inn }, last = Date(timeIntervalSinceNow: -(a.map(\.ago).min() ?? 0) * 60)
        var u = users[...]
        let contacts = a.flatMap { x -> [Contact] in
            let k = max(1, x.open); return (0..<k).map { i in Contact(address: x.ip, port: x.ip == "140.82.116.22" ? 22 : 443, process: u.popFirst() ?? ProcID(pid: 900, start: UInt64((last.timeIntervalSince1970 - ran) * 1e6)), bytes: Bytes(rx: UInt64(x.inn * 1e6 / Double(k)), tx: UInt64(x.out * 1e6 / Double(k))), connections: i == 0 ? x.connections - (k - 1) : 1, open: x.open > 0 ? 1 : 0, first: last.addingTimeInterval(-ran), last: Date(timeIntervalSinceNow: -x.ago * 60)) } }
        return Line(engine: ai, via: via, place: place, minutes: Dictionary(uniqueKeysWithValues: m.map { (now - 59 + $0, Bytes(rx: UInt64(inn * 1e6 / n), tx: UInt64(out * 1e6 / n))) }), seconds: a.contains { $0.open > 0 } ? seconds(inn / n / 0.06, out / n / 0.06) : [:], addresses: a.map(\.ip), info: RouteInfo(process: via ?? ai, path: "/opt/homebrew/bin/\(via ?? ai)", chain: ["codex", "zsh", via ?? ""], first: last.addingTimeInterval(-ran), last: last, connections: a.reduce(0) { $0 + $1.connections }), contacts: contacts)
    }

    /// The newest seconds of a line that moves this many KB a second, up and down as real traffic does.
    static func seconds(_ inn: Double, _ out: Double) -> [Int: Bytes] {
        let t = Int(Date().timeIntervalSince1970); return Dictionary(uniqueKeysWithValues: (0..<14).map { i in
            func f(_ n: Int) -> Double { 1000 * (0.25 + 1.5 * AIMotion.chance(n + Int(inn * 10 + out), i)) }; return (t - i, Bytes(rx: UInt64(inn * f(1)), tx: UInt64(out * f(2)))) })
    }

    static func snapshot(odd: Bool = false, unnamed: Bool = false) -> Snapshot {
        var s = Snapshot(); s.watchedSince = Date(timeIntervalSinceNow: -3600); let f = folders, us = "United States"
        var python = processes("claude", "python", 27, 1500, 0.05, [f[0], f[1], f[2]], from: 51877)
        for (i, x) in [(48213, 2, 130.0, 0.38, 412.0), (50122, 0, 38, 0.04, 206), (50871, 1, 12, 0.11, 188), (51877, 0, 6, 0.02, 96)].enumerated() {
            python[i] = AIProcess(id: ProcID(pid: pid_t(x.0), start: UInt64((Date().timeIntervalSince1970 - x.2 * 60) * 1e6)), name: "python", path: "/opt/homebrew/bin/python3.13", chain: ["claude", "zsh", "uv", "python"], memory: UInt64(x.4 * 1_048_576), cpu: x.3, folder: "/w/\(f[x.1])")
        }
        let own = processes("claude", "claude", 52, own: true, 3690, 0.51, Array(f.prefix(4)), from: 40010), git = processes("claude", "git", 10, 140, 0.03, [f[0], f[1]], from: 52000, ages: [6, 2]), gh = processes("claude", "gh", 2, 60, 0.01, [f[0]], from: 52100, ages: [4, 1]), node = processes("claude", "node", 38, 2970, 0.4, [f[1], f[3], f[0]], from: 47000)
        let small: [(String, Int, Double, [String])] = [("bash", 23, 66, [f[0], f[1], f[2]]), ("zsh", 10, 41, [f[0], f[1], f[2]]), ("cut", 2, 3, [f[0]]), ("head", 2, 3, [f[0]]), ("eza", 2, 6, [f[1]]), ("uv", 2, 74, [f[2]]), ("esbuild", 1, 64, [f[1]]), ("redis-server", 1, 11, [f[2]]), ("sleep", 1, 1, [f[0]])]
        var claude = own + git + gh + python + node; for (i, x) in small.enumerated() { claude += processes("claude", x.0, x.1, x.2, x.0 == "bash" ? 0.01 : 0, x.3, from: pid_t(53000 + i * 200)) }
        claude += processes("claude", "QuickLookUIService", 2, helper: true, 48, 0, [], from: 60000)
        let codex = processes("chatgpt", "codex", 31, own: true, 4400, 0.64, [f[4]], from: 30000), gpy = processes("chatgpt", "python", 19, 1330, 0.2, [f[4]], from: 52340, ages: [66, 44])
        let gpt = codex + gpy + processes("chatgpt", "zsh", 1, 4, 0, [f[4]], from: 33000) + processes("chatgpt", "bash", 1, 3, 0, [f[4]], from: 33100) + processes("chatgpt", "node", 1, 88, 0, [f[4]], from: 33200) + processes("chatgpt", "QuickLookUIService", 7, helper: true, 110, 0, [], from: 33300)
        let gem = processes("gemini", "gemini", 1, own: true, 220, 0.05, [f[3]], from: 20000) + processes("gemini", "node", 4, 180, 0, [f[3]], from: 20100) + processes("gemini", "zsh", 1, 10, 0, [f[3]], from: 20200)
        func state(_ id: String, _ name: String, _ app: Bool, _ l: [AIProcess]) -> AIState { AIState(id: id, name: name, app: app, commandLine: true, running: !l.isEmpty, processes: l.count, memory: l.reduce(0) { $0 + $1.memory }, programs: Dictionary(grouping: l.filter { !$0.own && !$0.helper }, by: \.name).mapValues(\.count), list: l, cpu: l.isEmpty ? nil : l.reduce(0) { $0 + ($1.cpu ?? 0) }) }
        s.engines = [state("claude", "Claude", true, claude), state("chatgpt", "ChatGPT", true, gpt), state("gemini", "Gemini", false, gem), state("ollama", "Ollama", true, processes("ollama", "ollama", 2, own: true, 8600, 0.28, [], from: 700)), state("grok", "Grok", true, [])]
        func p(_ n: String, _ sure: Place.Sure = .service, _ c: String? = us) -> Place { Place(name: n, sure: sure, country: c) }
        s.lines = [line("claude", nil, p("Anthropic"), [("160.79.104.10", 38, 4, 68, 6, 0)], 0...59, users: own.map(\.id)), line("claude", "git", p("GitHub"), [("140.82.116.5", 4, 2, 26, 3, 0), ("140.82.116.22", 1, 0.3, 8, 0, 9)], 52...59, users: git.map(\.id)), line("claude", "gh", p("GitHub"), [("140.82.116.6", 1, 1, 7, 1, 0)], 55...59, users: gh.map(\.id)),
            line("claude", "python", p("PyPI"), [("151.101.64.223", 1, 27, 31, 0, 2)], 40...59, users: [python[2].id]), unnamed ? line("claude", "python", Place(name: "34.149.66.137", sure: .unknown), [("34.149.66.137", 6, 3, 12, 3, 0)], 36...59, users: python.map(\.id)) : line("claude", "python", p("Google Cloud", .cloud), [("34.149.66.137", 6, 3, 12, 6, 0), ("34.120.214.181", 2, 1, 4, 0, 4)], 36...59, users: python.map(\.id) + [python[0].id]),
            line("claude", "node", p("npm registry"), [("104.16.27.34", 2, 11, 44, 9, 0)], 50...59, users: node.map(\.id)), line("claude", "curl", p("Fastly", .cloud), [("151.101.1.6", 0.2, 0.3, 1, 0, 41)], 17...18), line("claude", "curl", p("Cloudflare", .cloud), [("104.16.132.229", 0.1, 0.2, 1, 0, 52)], 6...7),
            line("chatgpt", nil, p("OpenAI"), [("162.159.140.245", 64, 8, 27, 4, 0), ("172.66.0.243", 7, 1, 9, 0, 6)], 12...59, users: codex.map(\.id)), line("gemini", nil, p("Google"), [("142.250.189.170", 1, 3, 11, 1, 0)], 44...59, users: gem.map(\.id)),
            line("chatgpt", "python", odd && !Film.on ? Place(name: "203.0.113.66", sure: .unknown) : p("Amazon cloud", .cloud), odd && !Film.on ? [("203.0.113.66", 240, 1, 3, 3, 0)] : [("52.216.44.193", 7, 6, 14, 4, 0)], odd && !Film.on ? 54...59 : 38...59, users: gpy.map(\.id), ran: odd && !Film.on ? 360 : 1800)]
        // On film the odd one out belongs to our own maker's AI, not to someone else's product.
        if odd, Film.on {
            s.lines.append(line("claude", "python", Place(name: "203.0.113.66", sure: .unknown), [("203.0.113.66", 240, 1, 3, 3, 0)], 54...59, users: python.map(\.id), ran: 360)); let n = s.lines.count - 1
            s.lines[n].info.pid = 48213; s.lines[n].info.chain = ["claude", "zsh", "uv", "python"]; s.lines[n].info.first = Date(timeIntervalSinceNow: -360)
        } else if odd { s.lines[s.lines.count - 1].info.pid = 52340; s.lines[s.lines.count - 1].info.first = Date(timeIntervalSinceNow: -360) }
        s.incoming = [Incoming(engine: "chatgpt", via: "python", port: 8000, from: "Google Chrome Helper", thisMac: true, connections: 2)]
        s.incoming[0].minutes = [FlowWatcher.minute(Date()): Bytes(rx: 1_900_000, tx: 240_000)]; s.incoming[0].seconds = seconds(32, 0)
        s.ports = [("claude", "node", 5173), ("chatgpt", "python", 8000), ("claude", "redis-server", 57502), ("ollama", "ollama", 11434)].map { AIModel.OpenPort(engine: $0.0, program: $0.1, port: $0.2, thisMacOnly: true) }
        return s
    }
    static func records() -> [String: AIRecord] {
        func r(_ s: [(String, String, String, Double)], _ recent: [(String, String, String, Double)] = []) -> AIRecord { var r = AIRecord(); r.sessions = s.map { Session(folder: "/w/\($0.0)", model: $0.1, approval: $0.2, commands: 5, started: Date(timeIntervalSinceNow: -$0.3 * 60), last: Date()) }; r.recent = recent.map { Action(time: Date(timeIntervalSinceNow: -$0.3 * 60), kind: $0.0, detail: $0.1, folder: "/w/\($0.2)") }; return r }
        return ["claude": r([("shop-app", "claude-opus-5-6", "default", 124), ("shop-app", "claude-sonnet-5-6", "default", 42), ("photo-site", "claude-opus-5-6", "default", 70), ("api-server", "claude-sonnet-5-6", "bypassPermissions", 132)], [("command", "git push origin main", "shop-app", 1), ("change", "/w/SecurityCollector.swift", "shop-app", 3), ("command", "npm install", "photo-site", 5), ("web", "", "shop-app", 8), ("read", "/w/settings.example.py", "api-server", 10)]), "chatgpt": r([("weather-bar", "gpt-5.5-codex", "never", 60), ("weather-bar", "gpt-5.5-codex", "never", 20)], [("command", "python upload.py --all ./exports", "weather-bar", 6.05)]), "gemini": r([("site", "gemini", "", 30)])]
    }
    static func access() -> Access {
        var a = Access(); func l(_ n: String, _ u: Double, _ h: Double) -> Limit { Limit(name: n, usedPercent: u, resets: Date(timeIntervalSinceNow: h * 3600), asOf: Date()) }
        a.limits = ["claude": [l("5 hours", 34, 1), l("week", 28, 90)], "chatgpt": [l("week", 61, 60)], "gemini": [l("week", 12, 80)], "grok": [l("week", 9, 100)]]; return a
    }
}
#endif
