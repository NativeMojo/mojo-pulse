#if DEBUG
import AIModel
import Foundation

/// The moments of the design "AI map, only real traffic", with its made-up
/// readings: `am.busy`, `am.done`, `am.later`, `am.closed` and the other cases.
@MainActor enum AICalm {
    private static let gb = 1_073_741_824.0
    private static var now: Int { FlowWatcher.minute(Date()) }

    /// `at`: minutes ago → share of the amount. `kb`: a second, in and out, right now.
    private static func line(_ ai: String, _ via: String?, _ place: String, out: Double, in inn: Double, at: ClosedRange<Int>, kb: (out: Double, in: Double) = (0, 0), extra: [Int: Bytes] = [:]) -> Line {
        let n = Double(at.count); var m = Dictionary(uniqueKeysWithValues: at.map { (now - $0, Bytes(rx: UInt64(inn * 1e6 / n), tx: UInt64(out * 1e6 / n))) }); m.merge(extra) { $1 }
        let known = !place.hasPrefix("203."), ip = ["Anthropic": "160.79.104.10", "OpenAI": "162.159.140.245", "GitHub": "140.82.116.5", "npm registry": "104.16.27.34", "Amazon cloud": "52.216.44.193"][place] ?? (known ? "198.51.100.20" : place)
        return Line(engine: ai, via: via, place: Place(name: place, sure: known ? .service : .unknown), minutes: m, seconds: kb.out + kb.in > 0 ? AISample.seconds(kb.in, kb.out) : [:], addresses: [ip], info: RouteInfo(pid: 52340, process: via ?? ai, chain: [ai, "zsh", via ?? ""], first: Date(timeIntervalSinceNow: -360), last: Date(timeIntervalSinceNow: -Double(at.lowerBound) * 60)), contacts: [Contact(address: ip, bytes: Bytes(rx: UInt64(inn * 1e6), tx: UInt64(out * 1e6)), open: at.lowerBound == 0 ? 1 : 0)])
    }
    private static func ai(_ id: String, _ name: String, _ n: Int, cpu: Double, memory: Double, _ programs: [String: Int] = [:], helpers: Int = 0) -> AIState {
        let list = (0..<helpers).map { AIProcess(id: ProcID(pid: pid_t(900 + $0), start: 1), name: "QuickLookUIService", helper: true) }
        return AIState(id: id, name: name, app: id != "gemini", commandLine: true, running: n > 0, processes: n, memory: UInt64(memory * gb), programs: programs, list: list, cpu: n > 0 ? cpu : nil)
    }
    private static let off = [("gemini", "Gemini"), ("grok", "Grok")]

    /// `none-more`: the same moment with a pop-up open.
    static func apply(_ name: String, _ ai: AIMonitor) {
        let parts = name.split(separator: "-").map(String.init), state = parts[0]
        if parts.count > 1 { AIPreview.pick = ["more": .morePlaces, "claude": .ai("claude"), "chatgpt": .ai("chatgpt"), "node": .program("claude", "node"), "place": .place("Anthropic"), "openai": .place("OpenAI"), "odd": .place("203.0.113.7"), "ports": .ports][parts[1]] }
        AIPreview.busy = true; var s = Snapshot(), odd: [AIOddity] = [], busy = AIBusy(), feed = AIMonitor.Feed.ok, claudeSeen = -60.0, model = true
        s.watchedSince = Date(timeIntervalSinceNow: -3700); s.upTo = Int(Date().timeIntervalSince1970)
        let quiet = self.ai("chatgpt", "ChatGPT", 27, cpu: 0.12, memory: 3.1, ["node": 4, "python": 1], helpers: 5), ollama = self.ai("ollama", "Ollama", 1, cpu: 0, memory: 5.1)
        let rest = [("Python packages", 1.0), ("Google", 3.0)].map { line("claude", "python", $0.0, out: $0.1, in: 3.5, at: 20...29) }
        func early(_ now: Bool) -> [Line] { [line("claude", nil, "Anthropic", out: 38, in: 9, at: 0...55, kb: now ? (310, 42) : (0, 0)), line("claude", "node", "npm registry", out: 1, in: 22, at: 0...9, kb: now ? (7, 420) : (0, 0)), line("claude", "git", "GitHub", out: 6, in: 2, at: 0...8, kb: now ? (46, 9) : (0, 0))] }
        let gpt = [line("chatgpt", nil, "OpenAI", out: 12, in: 19, at: 0...40), line("chatgpt", "python", "Amazon cloud", out: 3, in: 1, at: 4...20)]
        var totals = (24.0, 35.0, 9.8, 33.9)
        switch state {
        case "busy": s.engines = [self.ai("claude", "Claude", 43, cpu: 3.1, memory: 4.6, ["zsh": 5, "bash": 3, "python": 2, "node": 18, "git": 2], helpers: 4), quiet, ollama]; s.lines = early(true) + gpt + rest
        case "done": s.engines = [self.ai("claude", "Claude", 24, cpu: 0.1, memory: 3.7, ["zsh": 5, "bash": 3, "python": 1, "node": 6], helpers: 4), quiet, ollama]; s.lines = early(false) + gpt + rest; totals = (2, 13, 8.9, 33)
        case "later", "back":
            s.engines = [self.ai("claude", "Claude", 22, cpu: 0.05, memory: 3.6, ["node": 6, "zsh": 5, "bash": 3], helpers: 4), quiet, ollama]; totals = (1, 13, 8.8, 32.8)
            let then = now - 12; func at(_ o: Double, _ i: Double) -> [Int: Bytes] { [then: Bytes(rx: UInt64(i * 1e6), tx: UInt64(o * 1e6))] }
            s.lines = [line("claude", nil, "Anthropic", out: 21, in: 6, at: 0...55, extra: at(17, 3)), line("claude", "node", "npm registry", out: 0.6, in: 8, at: 10...19, extra: at(0.4, 14)), line("claude", "git", "GitHub", out: 3, in: 1.5, at: 10...18, extra: at(3, 0.5)), line("chatgpt", nil, "OpenAI", out: 12, in: 19, at: 0...40)] + rest + [line("chatgpt", "python", "Amazon cloud", out: 3, in: 1, at: 24...40)]
            s.lines[3].minutes[then] = nil
            if state == "back" { AIPreview.back = 12 }
        case "closed":
            s.engines = [self.ai("claude", "Claude", 0, cpu: 0, memory: 0), self.ai("chatgpt", "ChatGPT", 29, cpu: 0.9, memory: 3.3, ["node": 4, "python": 1], helpers: 5), ollama]; claudeSeen = -1500; totals = (7, 19, 5.4, 29.2)
            s.lines = [line("claude", nil, "Anthropic", out: 34, in: 9, at: 20...55), line("claude", "node", "npm registry", out: 1, in: 20, at: 21...30), line("claude", "git", "GitHub", out: 3, in: 1, at: 22...30), line("chatgpt", nil, "OpenAI", out: 14, in: 24, at: 0...40, kb: (64, 190)), line("chatgpt", "python", "Amazon cloud", out: 6, in: 1, at: 0...20, kb: (96, 5))] + rest
        case "none": s.engines = [("claude", "Claude"), ("chatgpt", "ChatGPT"), ("ollama", "Ollama")].map { self.ai($0.0, $0.1, 0, cpu: 0, memory: 0) }; s.lines = [line("claude", nil, "Anthropic", out: 7, in: 4, at: 24...29), line("claude", "node", "npm registry", out: 1, in: 7, at: 26...29), line("claude", "git", "GitHub", out: 1, in: 1, at: 26...28)]; claudeSeen = -3300; model = false; totals = (0, 9, 0, 21.4)
        case "odd":
            s.engines = [self.ai("claude", "Claude", 0, cpu: 0, memory: 0), self.ai("chatgpt", "ChatGPT", 27, cpu: 0.12, memory: 3.1, ["node": 4], helpers: 5), ollama]; claudeSeen = -1500
            s.lines = [line("chatgpt", nil, "OpenAI", out: 12, in: 19, at: 0...40), line("chatgpt", "python", "203.0.113.7", out: 240, in: 1, at: 14...19)] + rest + [line("claude", nil, "Anthropic", out: 34, in: 9, at: 20...55), line("claude", "node", "npm registry", out: 1, in: 20, at: 21...30), line("claude", "git", "GitHub", out: 3, in: 1, at: 22...30)]
            odd = [AIOddity(ai: "chatgpt", speaker: "Codex", via: "python", place: "203.0.113.7", sent: 240_000_000, minutes: 6, pid: 52340, path: "/opt/homebrew/bin/python", chain: ["codex", "zsh", "python"], started: Date(timeIntervalSinceNow: -1140), address: "203.0.113.7")]
        case "model": s.engines = [self.ai("claude", "Claude", 0, cpu: 0, memory: 0), self.ai("chatgpt", "ChatGPT", 27, cpu: 0.12, memory: 3.1, ["node": 4], helpers: 5), self.ai("ollama", "Ollama", 1, cpu: 1.8, memory: 5.1)]; s.lines = [gpt[0]] + rest; claudeSeen = -1500
        case "coming":
            s.engines = [self.ai("claude", "Claude", 0, cpu: 0, memory: 0), self.ai("chatgpt", "ChatGPT", 27, cpu: 0.12, memory: 3.1, ["node": 4, "python": 1], helpers: 5)]; s.lines = [gpt[0]] + rest; claudeSeen = -1500; model = false
            var i = Incoming(engine: "chatgpt", via: "python", port: 8000, from: "Google Chrome Helper", thisMac: true, connections: 2); i.minutes = [now: Bytes(rx: 3_600_000, tx: 200_000)]; i.seconds = AISample.seconds(60, 0); s.incoming = [i]; s.ports = [AIModel.OpenPort(engine: "chatgpt", program: "python", port: 8000, thisMacOnly: true)]
        case "blind": s.engines = [self.ai("claude", "Claude", 43, cpu: 1.6, memory: 4.6, ["zsh": 5, "bash": 3, "python": 2, "node": 18, "git": 2], helpers: 4), quiet]; ai.preview(snapshot: { var x = s; x.lines = early(true); return x }(), feed: .ok, records: nil); s.watchedSince = nil; feed = .failed(lastGood: Date(timeIntervalSinceNow: -700)); model = false
        default: break
        }
        s.engines += off.map { self.ai($0.0, $0.1, 0, cpu: 0, memory: 0) }; busy.take(s); if state == "back" { busy = AIBusy(past: [now - 12: ["claude"]]) }
        AIPreview.totals = .make(s.engines, cores: 14, cpuUsed: totals.1, memoryUsed: UInt64(totals.3 * gb), memoryTotal: UInt64(64 * gb))
        var record = AIRecord(); record.sessions = ["shop-app", "photo-site"].map { Session(folder: "/w/\($0)", model: "claude-opus-5-6", approval: "default", commands: 5, started: Date(timeIntervalSinceNow: -4000), last: Date()) }
        func seen(_ id: String, _ ago: Double) -> AISeen { AISeen(kind: .ai, ai: id, name: "", detail: "", first: .distantPast, last: Date(timeIntervalSinceNow: ago), allowed: false) }
        var a = Access(); a.limits = ["claude": [Limit(name: "week", usedPercent: 31, resets: Date(timeIntervalSinceNow: 3e5), asOf: Date())], "chatgpt": [Limit(name: "week", usedPercent: 12, resets: Date(timeIntervalSinceNow: 2e5), asOf: Date())]]
        ai.preview(snapshot: s, feed: feed, records: ["claude": record], access: a, seen: [seen("claude", claudeSeen), seen("gemini", -86400), seen("grok", -9 * 86400)] + (state == "none" ? [seen("chatgpt", -86400)] : []), oddities: odd, model: model ? ("llama", UInt64(4.9 * gb), Date(timeIntervalSinceNow: -840)) : nil, busy: busy)
        ai.readsRecords = true
    }
}
#endif
