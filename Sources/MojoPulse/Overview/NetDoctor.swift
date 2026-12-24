import Foundation

/// Decides what is slowing a connection down, from what a test measured at
/// every step on the way. All plain values in and out, so each rule can be
/// tested with a known problem.

/// How long an answer took from each step, in ms.
struct StepDelay: Codable, Equatable, Sendable { var router: Double?, provider: Double?, internet: Double? }

struct Loss: Codable, Equatable, Sendable {
    var lost = 0, sent = 0
    var percent: Double { sent > 0 ? Double(lost) / Double(sent) * 100 : 0 }
    /// A stray lost packet happens on every network, and more so while the line is full.
    var isReal: Bool { lost >= 4 && percent >= 2.5 }
}

/// Everything one test found out. Kept with the test, so an old result can be
/// judged again when the rules get better.
struct TestFacts: Codable, Equatable, Sendable {
    /// Why the test could not measure anything.
    enum Block: String, Codable, Sendable { case router, offline, signIn, servers }
    /// Moved almost no data: no speeds and no busy delays.
    var quick = false
    var wifi = true
    /// The link while the line was full. When idle, macOS shows a far lower speed.
    var link = AirLink(), bestRate: Double?
    var sharing: Int?, free: AirFree?, faster: WiFiBand?
    var cable: CableSpeed?
    var vpn = false, vpnName: String?
    var idle = StepDelay(), down = StepDelay(), up = StepDelay()
    var usualDelay: Double?
    var routerLoss: Loss?, internetLoss: Loss?
    var downMbps: Double?, upMbps: Double?, usualDown: Double?, usualUp: Double?, bestDown: Double?
    var resolver: String?, dnsMs: Double?
    /// What other apps on this Mac used meanwhile, in Mbps.
    var others: Double?, otherApp: String?
    var block: Block?
    var usedMB: Double?
}

enum NetProblem: String, Codable, Sendable, CaseIterable {
    case none, wifi, weakSignal, slowBand, cable, router, line, provider, loss, offline, busyMac, vpn, dns, signIn, blocked
    var isWiFi: Bool { self == .wifi || self == .weakSignal || self == .slowBand }
}

struct Diagnosis: Equatable, Sendable {
    enum Way: String, Codable, Sendable { case down, up }
    var problem = NetProblem.none
    /// Smaller things that play a part.
    var also: [NetProblem] = []
    /// Which direction has the longest delay when busy.
    var way = Way.down
    var all: [NetProblem] { problem == .none ? [] : [problem] + also }
}

extension TestFacts {
    /// What each step adds to the delay when the line is busy.
    struct Added: Equatable { var router: Double?, provider: Double?, internet: Double?
        var beyond: Double? { provider == nil && internet == nil ? nil : (provider ?? 0) + (internet ?? 0) }
        var total: Double? { router == nil && beyond == nil ? nil : (router ?? 0) + (beyond ?? 0) }
    }

    /// A step can't hold data up for longer than the whole way took. Many
    /// routers put answering a ping last when they are busy while the data
    /// itself passes without waiting, and that is not a slow router.
    ///
    /// The provider's own answer is not used for that: some answer pings ahead of
    /// the data, which would hide a wait on Wi-Fi that both the router and the
    /// internet show.
    func added(_ way: Diagnosis.Way) -> Added {
        let busy = way == .up ? up : down
        func over(_ a: Double?, _ b: Double?) -> Double? { a.flatMap { a in b.map { max(0, a - $0) } } }
        let whole = over(busy.internet, idle.internet), p = over(busy.provider, idle.provider), r = over(busy.router, idle.router)
        var atRouter = r.map { min($0, whole ?? p ?? $0) }
        // Data only waits where it is held back. Wi-Fi that could carry five times
        // as much is not that place, so the wait is further on.
        if wifi, whole != nil || p != nil, !isWeak, !isCrowded, !isBelowUsual, let moved = way == .up ? upMbps : downMbps, let rate = link.rate, moved < rate * 0.2 { atRouter = atRouter.map { min($0, 20) } }
        let atProvider = p.map { max(atRouter ?? 0, min($0, whole ?? $0)) }
        var out = Added(router: atRouter)
        if let atProvider { out.provider = atProvider - (atRouter ?? 0); out.internet = whole.map { max(0, $0 - atProvider) } } else if let whole { out.provider = whole - (atRouter ?? 0) }
        return out
    }
    var way: Diagnosis.Way { (added(.up).total ?? -1) > (added(.down).total ?? -1) ? .up : .down }
    var busy: Added { added(way) }
    /// The longest answer from the internet while the line was full.
    var busyDelay: Double? { [down.internet, up.internet].compactMap { $0 }.max() }

    /// Lost between this Mac and the router, bounded by what was lost on the whole way.
    var lossNear: Bool { guard let r = routerLoss, r.isReal else { return false }; return internetLoss.map { $0.percent >= 2.5 } ?? true }
    var lossFar: Bool { internetLoss?.isReal == true && !lossNear }
    /// How long the way from the router onwards takes when nothing is busy.
    var idleBeyond: Double? { idle.internet.map { max(0, $0 - min(idle.router ?? 0, $0)) } }
    var idleRouter: Double? { idle.router.map { min($0, idle.internet ?? $0) } }
    var isCrowded: Bool { (sharing ?? 0) >= Air.crowd }
    var isWeak: Bool { link.rssi.map(Signal.isWeak) ?? false }
    /// The speed is close to what this Wi-Fi link can carry.
    var isLinkFull: Bool { guard wifi, let d = downMbps, let r = link.rate else { return false }; return d >= r * 0.45 }
    /// Slow past the router with nothing using the line.
    var isIdleSlow: Bool { (idleBeyond ?? 0) >= 100 || usualDelay.map { u in (idle.internet ?? 0) >= max(u * 2, u + 40) } ?? false }
    var isBelowUsual: Bool { guard let d = downMbps, let u = usualDown, u > 1 else { return false }; return d < u * 0.7 }
}

enum NetDoctor {
    /// More delay than this is noticed in calls and games.
    static let late = 40.0, bad = 150.0
    static let slowNames = 120.0

    static func diagnose(_ f: TestFacts) -> Diagnosis {
        let way = f.way
        switch f.block {
        case .offline: return Diagnosis(problem: .offline)
        case .router: return Diagnosis(problem: .router)
        case .signIn: return Diagnosis(problem: .signIn)
        case .servers: return Diagnosis(problem: .blocked, also: f.vpn ? [.vpn] : [])
        case nil: break
        }
        let ways = [f.added(.down), f.added(.up)], near = ways.compactMap(\.router).max() ?? 0, far = ways.compactMap(\.beyond).max() ?? 0
        let nearSlow = near >= late || f.lossNear || (f.idleRouter ?? 0) >= 30, lineFull = far >= late
        let below = f.isBelowUsual, idleSlow = f.isIdleSlow
        var found: [NetProblem] = []

        if let o = f.others, o >= 5 {
            let share = o / max(1, o + (f.downMbps ?? 0))
            if share >= 0.3 || share >= 0.15 && (below || nearSlow || lineFull) { found.append(.busyMac) }
        }
        if let c = f.cable, c.isSlow, !f.wifi, f.downMbps.map({ $0 >= 70 }) ?? true { found.append(.cable) }

        var first: NetProblem?
        if f.wifi {
            let held = f.isLinkFull && (below || f.faster != nil || f.isWeak)
            let short = below && !lineFull && (f.isWeak || f.isCrowded || f.link.rate.map { r in f.bestRate.map { r < $0 * 0.6 } ?? false } ?? false)
            if nearSlow || held || short || f.quick && f.isWeak { first = f.faster != nil ? .slowBand : f.isWeak ? .weakSignal : .wifi }
        } else if nearSlow { first = .router }

        var later: [NetProblem] = []
        if f.vpn, !nearSlow, idleSlow || f.lossFar || below && first == nil && !lineFull { later.append(.vpn) }
        if f.lossFar { later.append(.loss) } else if idleSlow, !nearSlow { later.append(.provider) }
        if lineFull { later.append(.line) }
        if let d = f.downMbps, let u = f.usualDown, d < u * 0.5, first == nil, !lineFull, !later.contains(.provider), !later.contains(.loss) { later.append(.provider) }
        // When both halves hold data up, the one that holds it longer comes first.
        if let first { if lineFull, far > near, !f.lossNear { found += later + [first] } else { found += [first] + later } } else { found += later }
        if let ms = f.dnsMs, ms > slowNames { found.append(.dns) }
        return Diagnosis(problem: found.first ?? .none, also: Array(found.dropFirst()), way: way)
    }

    /// What to type into a router's Smart Queue, or nil when this test can't
    /// know: something else was using the line, or Wi-Fi was slower than it.
    static func queue(_ f: TestFacts) -> (down: Double, up: Double)? {
        guard let d = f.downMbps, let u = f.upMbps, !diagnose(f).all.contains(.busyMac), !f.vpn || !diagnose(f).all.contains(.vpn),
              max(f.added(.down).router ?? 0, f.added(.up).router ?? 0) < 20, !f.lossNear, f.cable?.isSlow != true else { return nil }
        func round(_ v: Double) -> Double { let t = v * 0.9, s = t < 10 ? 0.5 : t < 100 ? 5 : t < 1000 ? 10 : 50; return max(0.5, (t / s).rounded(.down) * s) }
        return (round(d), round(u))
    }

    /// Whether this test shows that what was wrong in the one before is gone.
    static func helped(_ now: TestFacts, before: TestFacts, apart: TimeInterval) -> Bool {
        guard apart < 86_400, !now.quick, !before.quick, now.downMbps != nil else { return false }
        let was = diagnose(before).problem
        guard was != .none, was != .busyMac, diagnose(now).problem == .none else { return false }
        guard let a = before.downMbps, let b = now.downMbps else { return true }
        return b >= a * 1.15 || (now.busyDelay ?? .infinity) <= (before.busyDelay ?? 0) * 0.7
    }
}

// MARK: - What to try

/// Something the user can do about it, and the button that starts it.
struct NetTry: Equatable, Sendable {
    enum Act: Equatable, Sendable { case spot, test, again, channels, sending, copy, routerPage, signIn, wifiSettings }
    var title: String, text: String, act: Act?
    init(_ title: String, _ text: String, _ act: Act? = nil) { self.title = title; self.text = text; self.act = act }
}

/// What is known about this Mac and network beyond the test itself.
struct NetHints: Equatable, Sendable {
    /// The app that sent the most today.
    var sender: String?, sent: UInt64 = 0
    /// The signal earlier today, when it was better.
    var wasStrong: String?
    var tested = false
}

extension NetDoctor {
    static func tries(_ d: Diagnosis, _ f: TestFacts, _ h: NetHints = NetHints()) -> [NetTry] {
        var out = own(d.problem, d, f, h)
        // The first thing to do about anything else that plays a part.
        // With a VPN on, what comes after the router can't be told apart until it is off.
        for p in d.also where !(d.all.contains(.vpn) && (p == .provider || p == .loss)) { if out.count < 4, let t = own(p, d, f, h).first, !out.contains(where: { $0.title == t.title }) { out.append(t) } }
        return Array(out.prefix(4))
    }

    private static func own(_ p: NetProblem, _ d: Diagnosis, _ f: TestFacts, _ h: NetHints) -> [NetTry] {
        let wait = NetTry("Unplug the router and modem, wait 30 seconds, plug them back in", "This often fixes it. It takes about 3 minutes to come back.")
        let cable = NetTry("Use a cable for big downloads", "A cable is not affected by neighbors or walls.")
        let closer = NetTry("Move closer, or raise the router off the floor", (f.link.rssi.map { "Your signal is \(Signal.word($0).lowercased()) here. " } ?? "") + "One wall less can make a big difference.", .spot)
        let call = NetTry("Call your provider with the report", "It has the speeds and delays they will ask for.", .copy)
        switch p {
        case .none: return []
        case .wifi:
            var t: [NetTry] = []
            if let c = channel(f) { t.append(c) }
            if f.link.rssi.map({ Signal.level($0) < .strong }) ?? true { t.append(closer) }
            if let w = f.link.width, w < 80, f.link.band != .two, !f.isCrowded { t.append(NetTry("Let your router use a wider channel", "It uses \(w) MHz now. 80 MHz carries about \(w == 40 ? "twice" : "four times") as much.", .routerPage)) }
            if t.isEmpty { t.append(NetTry("Restart the router", "Your signal is strong and your channel is quiet, so the router itself may be struggling.")) }
            return t + [cable]
        case .weakSignal:
            return [NetTry("Move closer to the router, or bring it out into the open", h.wasStrong.map { "The signal is weak where you are now. It was strong \($0)." } ?? "The signal is weak where you are now. One wall less can make a big difference.", .spot)]
                + (channel(f).map { [$0] } ?? []) + [NetTry("Add a second access point or a mesh router", "If this is where you usually sit, one close by fixes it for good."), cable]
        case .slowBand:
            let b = (f.faster ?? .five).name
            return [NetTry("Join the \(b) version of your network", "This Mac is on 2.4 GHz, which is slower and more crowded. Some routers give \(b) a name of its own.", .wifiSettings),
                    NetTry("Not in the list? Turn on \(b) in your router", "It is on the router’s page under Wi-Fi or Wireless.", .routerPage),
                    NetTry("Move closer to the router", "A Mac falls back to 2.4 GHz where \(b) is too weak.", .spot)]
        case .cable:
            return [NetTry("Push both ends of the cable in until they click", "A loose plug is the most common cause."), NetTry("Try another cable", "One bent wire is enough to drop a cable to 100 Mbps. Look for “Cat 5e” or higher printed on it."), NetTry("Try another port on the router", "")]
        case .router:
            if f.block == .router { return [NetTry("Restart the router", "Pull its plug, wait 30 seconds, and plug it back in."), NetTry("Join another network", "Your phone’s hotspot works until the router is back.", .wifiSettings)] }
            return [NetTry("Restart the router", "It takes long to answer even over a cable. A restart often clears that."), NetTry("Look for an update for your router", "It is on the router’s page, often under System or Administration.", .routerPage)]
        case .line:
            let up = d.way == .up, q = queue(f)
            let how = q.map { "Set it to \(plain($0.down)) Mbps down and \(plain($0.up)) up, about 90% of what was measured. This usually fixes it for good." } ?? "Test again when nothing else is running to get the numbers to type in."
            let who = h.sender.flatMap { n in up && h.sent >= 100_000_000 ? "\(n) sent the most from this Mac today, \(NetFacts.size(h.sent))." : nil } ?? "They fill the line, and everything else has to wait behind them."
            return [NetTry("Turn on “Smart Queue” in your router", "It may be called SQM or QoS. \(how)", .routerPage), NetTry("Pause big \(up ? "uploads" : "downloads") during calls", who, .sending), NetTry("No such setting? Ask your provider for a router that has it", "The copied report has the numbers they need.", .copy)]
        case .provider: return [wait, NetTry("Test again at a quieter time", "If it is only slow in the evening, your provider has too many people on one line.", .again), call]
        case .loss: return [wait, NetTry("Check the cable between the modem and the wall", "A loose or old one loses data."), call]
        case .offline:
            return [wait, NetTry("Look for an outage with your provider", "Use your phone with Wi-Fi off. If neighbors are out too, all you can do is wait."), NetTry("Use your phone’s hotspot until then", "Pulse tells you the moment the internet is back.", .wifiSettings)]
        case .busyMac:
            return [NetTry(f.otherApp.map { "Let \($0) finish, or pause it" } ?? "Let other apps finish what they are moving", "It used \(speed(f.others)) while the test ran.", .sending), NetTry("Then test again", "Only then do the numbers show what your connection can do.", .again)]
        case .vpn:
            let n = f.vpnName ?? "Your VPN"
            if f.block == .servers { return [NetTry("Turn off the VPN and test again", "\(n) is on. Some of them block speed tests.", .again)] }
            return [NetTry("Turn off the VPN and test once without it", "\(n) is on, and everything after your router goes through it.", .again), NetTry("Pick another server in your VPN’s app", "One closer to you is usually faster.")]
        case .dns:
            let who = f.resolver.map { GatewayFinder.isPrivate($0) ? "Your router answers these now." : "\($0) answers these now." } ?? ""
            return [NetTry("Use 1.1.1.1 or 9.9.9.9 to look up names", "\(who) On this Mac: System Settings, Network, your connection, Details, DNS.".trimmingCharacters(in: .whitespaces)), NetTry("Or change it in the router, for every device at home", "It is on the router’s page under Internet or DNS.", .routerPage)]
        case .signIn: return [NetTry("Open the sign-in page", "This network blocks everything until you sign in or accept its terms.", .signIn), NetTry("Then test again", "", .again)]
        case .blocked:
            var t = f.vpn ? own(.vpn, d, f, h) : []
            t.append(NetTry("On hotel or cafe Wi-Fi, open the sign-in page", "Some networks block everything until you accept their terms.", .signIn))
            if !f.vpn { t.append(NetTry("On a work or school network, ask who runs it", "Speed tests are often blocked there.")) }
            return t
        }
    }

    private static func channel(_ f: TestFacts) -> NetTry? {
        guard f.isCrowded, let from = f.link.channel, let to = f.free, let n = f.sharing else { return nil }
        return NetTry("Change your router’s channel from \(from) to \(to.channel)", "\(n) nearby networks share channel \(from) with you. \(to.others == 0 ? "Nobody near you uses \(to.channel)." : "\(to.channel) has \(to.others).")", .channels)
    }
    static func plain(_ v: Double) -> String { v < 10 && v != v.rounded() ? String(format: "%.1f", v) : "\(Int(v.rounded()))" }
    static func speed(_ v: Double?) -> String { SpeedReading.text(v) }
}
