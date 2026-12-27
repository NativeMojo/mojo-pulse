import Foundation

/// The last few answers from each step, while the page is open.
struct PathLive: Equatable, Sendable {
    struct Round: Equatable, Sendable { var at: Date, router: Double?, provider: Double?, internet: Double? }
    var rounds: [Round] = []
    private func middle(_ k: KeyPath<Round, Double?>) -> Double? { let v = rounds.suffix(8).compactMap { $0[keyPath: k] }.sorted(); return v.isEmpty ? nil : v[v.count / 2] }
    var router: Double? { middle(\.router) }
    var provider: Double? { middle(\.provider) }
    var internet: Double? { middle(\.internet) }
    /// Enough answers in a row to say something is slow, not just one.
    var isSettled: Bool { rounds.count >= 4 }
}

/// How the connection is doing right now, in words and as a picture.
struct NowStory: Equatable {
    var reading: NowInput
    let facts: TestFacts, found: Diagnosis
    struct NowInput: Equatable { var state: SentinelQualityState, trouble: SentinelFinding.Kind?, offline: Bool, hasLink: Bool }

    let picture: PathPicture, tries: [NetTry], note: String

    static func make(_ r: NetworkReading, live: PathLive = PathLive(), air: AirRead? = nil, cable: CableSpeed? = nil, names: PathNames, usualRouter: Double? = nil, hints: NetHints = NetHints(), now: Date = Date()) -> NowStory {
        var f = TestFacts(quick: true, wifi: r.onWiFi)
        f.link = air?.link ?? AirLink(rssi: r.signal); if f.link.rssi == nil { f.link.rssi = r.signal }
        if let air { f.sharing = air.link.channel.flatMap { c in air.link.band.map { Air.sharing(c, air.link.width ?? 20, $0, air.others) } }; f.free = Air.free(air); f.faster = air.faster }
        f.cable = cable; f.vpn = r.vpn == .web; f.usualDelay = r.usualMs
        let whole = live.internet ?? r.internetMs
        f.idle = StepDelay(router: live.router ?? r.routerMs, provider: live.provider, internet: whole)
        let router = f.idleRouter

        var n = names.nodes(), foot: [PathPicture.Foot] = [], d = Diagnosis(), quiet = false, tries: [NetTry] = [], note = "Best first"
        func put(_ i: Int, _ v: String?, _ c: String) { if let v { n[i].value = v; n[i].caption = c } }
        func head(_ icon: String, _ tone: PathPicture.Tone, _ title: String, _ text: String) -> PathPicture.Head { .init(icon: icon, tone: tone, title: title, text: text) }
        func done(_ h: PathPicture.Head) -> NowStory { NowStory(reading: .init(state: r.state, trouble: r.trouble?.kind, offline: r.offline, hasLink: r.hasLink), facts: f, found: d, picture: PathPicture(head: h, nodes: n, foot: foot, quiet: quiet), tries: tries, note: note) }
        let signal = f.link.rssi.map(Signal.word), a = r.answer(now: now), link = r.onWiFi ? "Wi-Fi" : "cable"
        if r.onWiFi { put(1, signal, "Signal") } else if let c = cable { put(1, PathText.link(Double(c.now)), "Cable speed") } else { put(1, "Connected", "") }

        guard r.hasLink else {
            n[1] = .init(name: "Network", sub: "None joined", value: "Not connected", caption: "", state: .out); for i in 2...4 { n[i].state = .wait }
            tries = [NetTry("Join a Wi-Fi network", "Pick one you know from the list.", .wifiSettings), NetTry("Or plug in a cable", "It works right away, without a password.")]
            return done(head("wifi.slash", .bad, a.title, a.text))
        }
        if r.offline {
            let span = r.offlineSince.map { now.timeIntervalSince($0) }, lasted = span.map { "For \($0 < 90 ? "1 minute" : $0 < 5400 ? "\(Int($0 / 60)) minutes" : NetText.span($0))" } ?? ""
            note = "Pulse keeps checking every 10 seconds"; f.block = .offline
            switch r.router {
            case .answers(let ms):
                put(2, PathText.ms(ms), "To your router"); n[3].value = "No answer"; n[3].caption = lasted; n[3].state = .out; n[4].value = "No answer"; n[4].state = .out
                d.problem = .offline; tries = NetDoctor.tries(d, f, hints)
                return done(head("wifi", .bad, a.title, "Your \(link) and router work. The connection stops at your provider."))
            case .silent:
                f.block = .router; d.problem = .router; tries = NetDoctor.tries(d, f, hints)
                n[2].value = "No answer"; n[2].caption = lasted; n[2].state = .out; n[3].state = .wait; n[4].state = .wait
                return done(head("wifi", .bad, a.title, "Your \(link) is connected, but your router does not answer."))
            case .unknown:
                n[2].value = "Checking"; n[2].state = .now; n[3].state = .wait; n[4].value = "No answer"; n[4].state = .out
                return done(head("wifi", .bad, a.title, a.text))
            }
        }

        // Numbers under each step.
        put(2, router.map(PathText.ms), "To your router"); put(3, f.idle.provider.map { PathText.ms(max($0, router ?? 0)) }, "To your provider"); put(4, whole.map(PathText.ms), "To the internet")
        let down = NetText.rateText(r.down), up = NetText.rateText(r.up)
        foot = (r.lossPct.map { [.init(text: "\(NetText.percent($0))% lost on the way")] } ?? []) + [.init(text: "\(down) down now", arrow: .down), .init(text: "\(up) up now", arrow: .up)]

        // What is slow, from the past half minute here or from Pulse's own watch.
        let fresh = live.isSettled, kind = r.state == .degraded ? r.trouble?.kind : nil
        let routerSlow = kind == .gateway || fresh && (router ?? 0) >= max(25, (usualRouter ?? 13) * 3)
        let beyond = f.idleBeyond ?? 0, usualBeyond = r.usualMs.map { max(0, $0 - (usualRouter ?? 0)) }
        let farSlow = !routerSlow && (kind == .latency || fresh && usualBeyond.map { beyond >= max($0 * 2.5, $0 + 50) } ?? false)
        let test = NetTry("Test to see what else plays a part", "Takes 30 seconds and moves up to 1 GB.", .test)

        if let c = cable, c.isSlow, !r.onWiFi {
            d.problem = .cable; n[1].state = .slow; tries = NetDoctor.tries(d, f, hints)
            return done(head("cable.connector", .watch, "Your network cable is holding you back", "It runs at \(PathText.link(Double(c.now))). This Mac can do \(TestStory.cable(c.can))."))
        }
        if routerSlow {
            d.problem = !r.onWiFi ? .router : f.faster != nil ? .slowBand : f.isWeak ? .weakSignal : .wifi
            n[r.onWiFi ? 1 : 2].state = .slow
            if r.onWiFi, let b = f.link.band { put(1, signal, "Signal, \(b.name)") }
            if let p = f.idle.provider { put(3, PathText.plus(max(0, p - (router ?? 0))), "Added by your provider") }
            let first = NetDoctor.tries(d, f, hints).filter { $0.act != nil }
            tries = Array(first.prefix(f.isCrowded ? 2 : 1)) + [test]
            let usual = usualRouter.map { ", usually \(NetText.ms($0))" } ?? ""
            return done(head(r.onWiFi ? "wifi" : "wifi.router", .watch, r.onWiFi ? "Your Wi-Fi is slowing you down" : "Your router is slow to answer", "Answers from your own router take \(PathText.ms(router ?? r.trouble?.to ?? 0))\(usual). Your provider is fine."))
        }
        if farSlow || kind == .loss || kind == .bloat {
            d.problem = kind == .loss ? .loss : kind == .bloat ? .line : r.vpn == .web ? .vpn : .provider; n[3].state = .slow
            let own = NetDoctor.tries(d, f, hints); tries = (kind == .bloat ? Array(own.dropFirst().prefix(1)) : Array(own.prefix(1))) + [test]
            if farSlow { return done(head(r.vpn == .web ? "shield" : "globe", .watch, r.vpn == .web ? "Your VPN is slowing you down" : "Your provider is slow right now", "Your \(link) and router are fine. The internet takes \(PathText.ms(whole ?? 0)) to answer\(r.usualMs.map { ", usually \(NetText.ms($0))" } ?? "").")) }
            return done(head(a.icon, .watch, a.title, a.text))
        }
        if kind == .dns { d.problem = .dns; tries = NetDoctor.tries(d, f, hints); return done(head("magnifyingglass", .watch, a.title, a.text)) }

        switch r.state {
        case .learning:
            quiet = true
            if router == nil { n[2].value = "Checking"; n[2].caption = ""; n[2].state = .now; n[3].state = .wait; n[4].state = .wait; for i in 3...4 { n[i].value = ""; n[i].caption = "" }; foot = [] }
            return done(head("clock", .wait, "Getting to know this network", "Pulse needs about 30 minutes to learn what is usual here. A test works right away."))
        case .paused, .off:
            guard whole != nil else { quiet = true; return done(head(a.icon, .wait, a.title, a.text)) }
            var steady = r; steady.state = .normal; steady.internetMs = whole
            return done(head("checkmark", .ok, "Working normally", "\(steady.answer(now: now).text) \(r.state == .off ? "Pulse only checks while this page is open, because “Watch for a slow network” is off in Settings." : "Between visits, checks are paused \(r.reason ?? "right now").")"))
        case .rough: tries = [test]; return done(head(a.icon, .watch, a.title, a.text))
        default:
            var steady = r; steady.internetMs = whole; return done(head("checkmark", .ok, a.title, steady.answer(now: now).text))
        }
    }
}

// MARK: - A test that is running

struct TestRun: Equatable, Sendable {
    enum Stage: Int, Comparable, Sendable { case link, path, idle, download, upload; static func < (a: Stage, b: Stage) -> Bool { a.rawValue < b.rawValue } }
    var stage = Stage.link, quick = false, wifi = true, progress = 0.0, secondsLeft = 0
    var link = AirLink(), sharing: Int?, cable: CableSpeed?
    /// Medians of the past seconds.
    var now = StepDelay(), idle: Double?, dnsMs: Double?
    var down: Double?, up: Double?, usualDown: Double?
    /// Mbps over the current step.
    var line: [Double?] = []

    func picture(_ names: PathNames) -> PathPicture {
        var n = names.nodes(), h: PathPicture.Head
        let left = secondsLeft > 1 ? "About \(secondsLeft) seconds left." : "Almost done.", loaded = stage >= .download
        func put(_ i: Int, _ v: String?, _ c: String) { if let v { n[i].value = v; n[i].caption = c } }
        func big(_ v: Double?, _ way: String, _ icon: String) -> PathPicture.Head {
            let t = v.map { SpeedReading.speed($0) }
            return .init(icon: icon, tone: .now, title: t?.value ?? "–", text: "Filling the line to see where it gets stuck. \(left)", unit: "\(t?.unit ?? "Mbps") \(way)")
        }
        switch stage {
        case .link, .path: h = .init(icon: "gauge.with.needle", tone: .now, title: "Finding the way out", text: "Reading your \(wifi ? "Wi-Fi" : "cable") and every step to the internet. \(left)")
        case .idle: h = .init(icon: "pulse", tone: .now, title: "Measuring the delay", text: "How quickly each step answers while nothing is busy. \(left)")
        case .download: h = big(down, "down", "arrow.down")
        case .upload: h = big(up, "up", "arrow.up")
        }
        if wifi { loaded && link.rate != nil ? put(1, PathText.link(link.rate!), "Wi-Fi link now") : put(1, link.rssi.map(Signal.word), "Signal") } else { put(1, cable.map { PathText.link(Double($0.now)) }, "Cable speed") }
        let busy = loaded ? ", busy" : ""
        put(2, now.router.map(PathText.ms), "To your router\(busy)"); put(3, now.provider.map(PathText.ms), "To your provider\(busy)"); put(4, now.internet.map(PathText.ms), "To the internet\(busy)")
        switch stage {
        case .link: n[1].state = .now; for i in 2...4 { n[i].state = .wait }
        case .path: n[2].state = .now; for i in 3...4 { n[i].state = .wait }
        case .idle, .download, .upload: n[3].state = .now
        }
        return PathPicture(head: h, nodes: n, quiet: !loaded, progress: progress)
    }

    struct Step: Equatable, Identifiable, Sendable { enum Mark: Equatable, Sendable { case ok, watch, now, wait }; let id: String, title: String, text: String, mark: Mark }
    var steps: [Step] {
        var out: [Step] = []
        func add(_ id: String, _ t: String, _ at: Stage, _ done: String?, busy: String = "Measuring", watch: Bool = false) {
            out.append(Step(id: id, title: t, text: stage > at ? done ?? "No answer" : stage == at ? busy : "Next", mark: stage > at ? watch || done == nil ? .watch : .ok : stage == at ? .now : .wait))
        }
        if wifi {
            let w = [link.rssi.map(Signal.word), link.band?.name, link.rate.flatMap { stage >= .download ? "link at \(PathText.link($0))" : nil }].compactMap { $0 }.joined(separator: ", ")
            add("link", "Your Wi-Fi", .link, w.isEmpty ? nil : w, busy: "Reading", watch: link.rssi.map(Signal.isWeak) ?? false)
            if let s = sharing { add("air", "Nearby networks", .link, s == 0 ? "Nobody else on your channel" : "\(s) \(s == 1 ? "other" : "others") on your channel", busy: "Reading", watch: s >= Air.crowd) }
        } else { add("link", "Your cable", .link, cable.map { PathText.link(Double($0.now)) } ?? "Connected", busy: "Reading", watch: cable?.isSlow ?? false) }
        add("idle", "Delay when idle", .idle, idle.map(PathText.ms))
        add("names", "Looking up site names", .idle, dnsMs.map(PathText.ms), watch: (dnsMs ?? 0) > NetDoctor.slowNames)
        guard !quick else { return fixed(out) }
        add("down", "Download", .download, down.map { PathText.speed($0) }, busy: down.map { "\(PathText.speed($0)) so far" } ?? "Starting")
        add("up", "Upload", .upload, up.map { PathText.speed($0) }, busy: up.map { "\(PathText.speed($0)) so far" } ?? "Starting")
        out.append(Step(id: "busy", title: "Delay when busy", text: "Measured along the way", mark: .wait))
        return fixed(out)
    }
    /// Only the next step says so; the ones after it wait without a word.
    private func fixed(_ s: [Step]) -> [Step] {
        var seen = false
        return s.map { x in guard x.mark == .wait, x.text == "Next" else { return x }; defer { seen = true }; return seen ? Step(id: x.id, title: x.title, text: "", mark: .wait) : x }
    }
}
