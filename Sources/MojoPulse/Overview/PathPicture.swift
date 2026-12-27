import Foundation

/// The way from this Mac to the internet, ready to be drawn: five steps, what
/// each one shows, and the answer above them.
struct PathPicture: Equatable, Sendable {
    enum State: Equatable, Sendable { case ok, slow, out, wait, now }
    enum Tone: Equatable, Sendable { case ok, watch, bad, wait, now }
    struct Head: Equatable, Sendable { var icon: String, tone: Tone, title: String, text: String; var unit = "" }
    struct Node: Equatable, Sendable { var name: String, sub: String, value = "", caption = "", state = State.ok }
    struct Foot: Equatable, Sendable { enum Arrow: Equatable, Sendable { case down, up }; var text: String, arrow: Arrow? = nil }
    var head: Head, nodes: [Node], foot: [Foot] = [], quiet = false
    /// 0 to 1 while a test runs.
    var progress: Double?
    var spoken: String { nodes.dropFirst().map { "\($0.name)\($0.value.isEmpty ? "" : ", \($0.value) \($0.caption)")" }.joined(separator: ". ") }
}

/// What the five steps are called on this network.
struct PathNames: Equatable, Sendable {
    var mac = "This Mac", network = "Wi-Fi", wifi = true, linkSub = "", router: String?, provider: String?

    func nodes() -> [PathPicture.Node] {
        [.init(name: "This Mac", sub: mac), .init(name: wifi ? network : "Cable", sub: linkSub), .init(name: "Router", sub: router ?? ""), .init(name: "Provider", sub: provider ?? ""), .init(name: "Internet", sub: "Outside")]
    }
    static func link(_ l: AirLink) -> String { [l.band?.name, l.channel.map { "channel \($0)" }].compactMap { $0 }.joined(separator: ", ") }
}

enum PathText {
    static func ms(_ v: Double) -> String { "\(NetText.ms(v)) ms" }
    static func plus(_ v: Double) -> String { v < 0.5 ? "+0 ms" : "+\(Int(v.rounded())) ms" }
    /// "1,080 Mbps"
    static func link(_ mbps: Double) -> String { "\(Int(mbps.rounded()).formatted(.number.locale(Locale(identifier: "en_US")))) Mbps" }
    static func speed(_ v: Double?) -> String { SpeedReading.text(v) }
    /// The number without its unit when both share it: "655" next to "312 Mbps".
    static func bare(_ v: Double, beside other: Double?) -> String { let a = SpeedReading.speed(v), b = other.map { SpeedReading.speed($0).unit }; return a.unit == b ? a.value : "\(a.value) \(a.unit)" }
}

// MARK: - A finished test

/// What a finished test says, in words.
struct TestStory: Equatable, Sendable {
    let facts: TestFacts, found: Diagnosis
    /// The test before this one, when this one shows it was fixed.
    var before: TestFacts?
    init(_ f: TestFacts, before: TestFacts? = nil) { facts = f; found = NetDoctor.diagnose(f); self.before = before }

    /// The short version for a list.
    var label: String { Self.label(found, facts) }
    static func label(_ d: Diagnosis, _ f: TestFacts) -> String {
        switch d.problem {
        case .none: "Nothing slow"; case .wifi: "Wi-Fi was the limit"; case .weakSignal: "Weak Wi-Fi signal"; case .slowBand: "Slow Wi-Fi band"
        case .cable: "Slow cable"; case .router: f.block == .router ? "No router" : "Router was slow"; case .line: d.way == .up ? "Upload filled the line" : "Download filled the line"
        case .provider: "Provider was slow"; case .loss: "Data got lost"; case .offline: "No internet"; case .busyMac: "Other apps were busy"
        case .vpn: "VPN was slow"; case .dns: "Slow name lookups"; case .signIn: "Sign-in page"; case .blocked: "Test was blocked"
        }
    }

    var head: PathPicture.Head {
        let f = facts, link = f.wifi ? "Wi-Fi" : "cable"
        func say(_ icon: String, _ tone: PathPicture.Tone, _ title: String, _ text: String) -> PathPicture.Head { .init(icon: icon, tone: tone, title: title, text: text) }
        let came = f.downMbps.map { "\(PathText.speed($0)) came through. " } ?? ""
        let reached = f.downMbps.flatMap { d in f.bestDown.flatMap { $0 > d * 1.25 ? "This network has reached \(PathText.bare($0, beside: d)) before. " : nil } } ?? ""
        let farFine = [f.added(.down), f.added(.up)].allSatisfy { ($0.beyond ?? 0) < NetDoctor.late } && !f.lossFar
        switch found.problem {
        case .none:
            if let b = before { return say("checkmark", .ok, "That helped. Nothing is slow now", Self.gain(from: b, to: f)) }
            if f.quick { return say("checkmark", .ok, "Nothing is slow right now", "\(f.idle.internet.map { "\(PathText.ms($0)) to the internet. " } ?? "")Run a full test to see how it holds up when busy.") }
            let near = f.usualDown.map { u in f.downMbps.map { $0 >= u * 1.15 ? ", more than usual" : $0 >= u * 0.85 ? ", close to your usual" : ", a little under your usual" } ?? "" } ?? ""
            return say("checkmark", .ok, "Nothing is slow", f.downMbps.map { "\(PathText.speed($0)) came through\(near). It stays quick when the line is busy." } ?? "Your \(link), router and provider are all keeping up.")
        case .wifi: return say("wifi", .watch, "Your Wi-Fi is the limit", came + reached + (farFine ? "Your router and provider kept up." : "Past your router it slows down a little too."))
        case .weakSignal: return say("wifi", .watch, "Your Wi-Fi signal is too weak here", "\(f.link.rssi.map { "\($0) dBm. " } ?? "")\(came)\(reached)\(farFine ? "Your provider kept up." : "")".trimmingCharacters(in: .whitespaces))
        case .slowBand: return say("wifi", .watch, "You are on the slow Wi-Fi band", "This Mac is on 2.4 GHz and could be on \((f.faster ?? .five).name). \(came)\(reached)".trimmingCharacters(in: .whitespaces))
        case .cable: return say("cable.connector", .watch, "Your network cable is holding you back", "It runs at \(PathText.link(Double(f.cable?.now ?? 100))). This Mac can do \(Self.cable(f.cable?.can ?? 1000)).")
        case .router:
            if f.block == .router { return say("wifi.router", .bad, "Your router does not answer", "This Mac is connected, but nothing comes back from the router.") }
            return say("wifi.router", .watch, "Your router is slow to answer", "It adds \(PathText.ms(f.busy.router ?? f.idleRouter ?? 0)) when the line is busy, even over a cable. Your provider kept up.")
        case .line:
            let up = found.way == .up, both = f.isBelowUsual || f.downMbps == nil || f.upMbps == nil ? "." : ", even though both speeds are fine."
            return say(up ? "arrow.up" : "arrow.down", .watch, "Your line clogs up when something is \(up ? "uploading" : "downloading")", "\(f.idle.internet.flatMap { a in f.busyDelay.map { "The delay goes from \(NetText.ms(a)) to \(PathText.ms($0)). " } } ?? "")Calls stutter and games lag\(both)")
        case .provider:
            if let i = f.idle.internet, (f.idleBeyond ?? 0) >= 100 || f.usualDelay.map({ i >= $0 * 2 }) ?? false { return say("globe", .watch, "Your provider is slow right now", "Your \(link) and router are fine. The internet takes \(PathText.ms(i)) to answer\(f.usualDelay.map { ", usually \(NetText.ms($0))" } ?? ", even when nothing is busy").") }
            return say("globe", .watch, "Your provider is slower than usual", "\(came)Your usual here is \(PathText.speed(f.usualDown)). Your \(link) and router kept up.")
        case .loss: return say("exclamationmark.triangle", .watch, "Data is getting lost after your router", "\(NetText.percent(f.internetLoss?.percent ?? 0))% did not arrive. Your \(link) and router are fine.")
        case .offline: return say("wifi", .bad, "No internet", "Your \(link) and router work. The connection stops at your provider.")
        case .busyMac: return say("square.stack.3d.up", .watch, "Other apps were using the line", "\(f.otherApp ?? "Something on this Mac") used \(PathText.speed(f.others)) during the test, so these numbers are lower than what you have.")
        case .vpn: return say("shield", .watch, "Your VPN is slowing you down", "\(f.idle.router.map { "Your router answers in \(PathText.ms($0)). " } ?? "")Everything after it goes through the VPN\(f.idle.internet.map { " and takes \(PathText.ms($0))" } ?? "").")
        case .dns: return say("magnifyingglass", .watch, "Looking up site names is slow", "Each new name takes \(PathText.ms(f.dnsMs ?? 0)) before anything loads. The connection itself is fine.")
        case .signIn: return say("globe", .watch, "This network wants you to sign in first", "It sent back a web page of its own instead of what Pulse asked for.")
        case .blocked: return say("exclamationmark.triangle", .watch, "The test could not reach its servers", "Your \(link) and router are fine, and the internet answers. Something is blocking the test.")
        }
    }

    static func cable(_ mbps: Int) -> String { mbps >= 1000 ? "\(NetDoctor.plain(Double(mbps) / 1000)) Gbps" : "\(mbps) Mbps" }

    /// "Twice as fast as the test before, and close to the best this network has done."
    static func gain(from a: TestFacts, to b: TestFacts) -> String {
        var out: [String] = []
        if let x = a.downMbps, let y = b.downMbps, x > 0 {
            let k = y / x
            if k >= 1.15 { out.append(k >= 2.75 ? "\(Int(k.rounded())) times as fast as the test before" : k >= 1.8 ? "Twice as fast as the test before" : "\(Int(((k - 1) * 100).rounded()))% faster than the test before") }
        }
        if out.isEmpty, let x = a.busyDelay, let y = b.busyDelay, y < x { out.append("The delay when busy went from \(NetText.ms(x)) to \(PathText.ms(y))") }
        if let best = b.bestDown, let y = b.downMbps, y >= best * 0.9 { out.append(y > best ? "the best this network has done" : "close to the best this network has done") }
        return out.isEmpty ? "What was slow before is gone." : out.joined(separator: ", and ") + "."
    }

    // MARK: The picture

    func picture(_ names: PathNames) -> PathPicture {
        let f = facts, p = found.problem, b = f.busy
        var n = names.nodes()
        func put(_ i: Int, _ v: String?, _ c: String, _ s: PathPicture.State? = nil) { if let v { n[i].value = v; n[i].caption = c }; if let s { n[i].state = s } }
        let signal = f.link.rssi.map(Signal.word)
        if f.wifi {
            if !f.quick, let r = f.link.rate, f.block == nil, p != .line { let was = f.bestRate.flatMap { $0 > r * 1.25 ? ", was \(PathText.link($0).replacingOccurrences(of: " Mbps", with: ""))" : nil } ?? ""; put(1, PathText.link(r), "Wi-Fi link" + was) } else { put(1, signal, "Signal") }
        } else if let c = f.cable { put(1, PathText.link(Double(c.now)), "Cable speed") }

        if f.block != nil || f.quick {
            let router = f.idleRouter, beyond = f.idle.provider ?? f.idle.internet
            put(2, router.map(PathText.ms), "To your router"); put(3, beyond.map(PathText.ms), "To your provider"); put(4, f.idle.internet.map(PathText.ms), "To the internet")
        } else if f.isIdleSlow, p == .vpn || p == .provider {
            put(2, f.idleRouter.map(PathText.ms), "To your router"); put(3, (p == .vpn ? f.idle.internet : f.idle.provider ?? f.idle.internet).map(PathText.ms), p == .vpn ? "Through the VPN" : "To your provider"); put(4, f.busyDelay.map(PathText.ms), "To the internet, busy")
        } else {
            put(2, b.router.map(PathText.plus), "Added when busy"); put(3, b.provider.map(PathText.plus), "Added when busy")
            if p == .line { put(4, f.busyDelay.map(PathText.ms), "To the internet, busy") } else if p == .none { put(4, b.total.map(PathText.plus), "Added in all") } else { put(4, b.internet.map(PathText.plus) ?? f.busyDelay.map(PathText.ms), b.internet == nil ? "To the internet, busy" : "Added when busy") }
        }
        switch p {
        case .wifi, .weakSignal, .slowBand, .cable: n[1].state = .slow
        case .router: if f.block == .router { put(2, "No answer", "", .out); put(3, "", "", .out); n[3].state = .wait; n[4].state = .wait; n[4].value = "" } else { n[2].state = .slow }
        case .line, .provider, .loss, .vpn: n[3].state = .slow
        case .offline: put(3, "No answer", "", .out); put(4, "No answer", "", .out)
        case .blocked: put(4, "Blocked", "Test servers", .slow)
        case .signIn: put(2, "Sign-in page", "In the way", .out); n[3].state = .wait; n[4].state = .wait; n[3].value = ""; n[4].value = ""; n[3].caption = ""; n[4].caption = ""
        case .none, .dns, .busyMac: break
        }
        return PathPicture(head: head, nodes: n, foot: foot)
    }

    var foot: [PathPicture.Foot] {
        guard facts.block == nil, !facts.quick else { return [] }
        var out: [PathPicture.Foot] = []
        if let d = facts.downMbps { out.append(.init(text: "\(PathText.speed(d)) down")) }
        if let u = facts.upMbps { out.append(.init(text: "\(PathText.speed(u)) up")) }
        if let l = facts.internetLoss { out.append(.init(text: "\(NetText.percent(l.percent))% lost")) }
        if let m = facts.usedMB, m >= 1 { out.append(.init(text: "Used \(NetFacts.size(UInt64(m * 1e6)))")) }
        return out
    }
}

// MARK: - What was checked

struct TestCheck: Equatable, Identifiable, Sendable {
    enum Mark: Equatable, Sendable { case ok, watch, bad, wait }
    let id: String, icon: String, title: String, text: String, value: String, word: String, mark: Mark
    /// The numbers behind it, shown when it is clicked.
    var numbers: [Pair] = []
    struct Pair: Equatable, Sendable { let name: String, value: String; init(_ n: String, _ v: String) { name = n; value = v } }
}

extension TestStory {
    var checks: [TestCheck] {
        let f = facts
        guard f.block != .offline, f.block != .router else { return [] }
        var out: [TestCheck] = []
        typealias P = TestCheck.Pair
        if f.wifi {
            if let r = f.link.rssi {
                let l = Signal.level(r)
                var n = [P("Signal", "\(r) dBm, \(Signal.word(r).lowercased())")]
                if let v = f.link.noise { n.append(P("Background noise", "\(v) dBm, \(Signal.noiseWord(v).lowercased())")); n.append(P("Signal above the noise", "\(r - v) dB")) }
                if let v = f.link.rate { n.append(P("Wi-Fi link", PathText.link(v))) }
                if let v = f.bestRate { n.append(P("Best link here", PathText.link(v))) }
                if let v = f.link.width { n.append(P("Channel width", "\(v) MHz")) }
                out.append(TestCheck(id: "signal", icon: "wifi", title: "Wi-Fi signal", text: "\(r) dBm, measured during the \(f.quick ? "check" : "test")", value: Signal.word(r), word: l >= .good ? "Good" : l == .fair ? "Could be better" : "Slows you down", mark: l >= .good ? .ok : l == .none ? .bad : .watch, numbers: n))
            }
            if let s = f.sharing, let c = f.link.channel {
                var n = [P("Your channel", "\(c)\(f.link.band.map { ", \($0.name)" } ?? "")"), P("Strong networks on it", "\(s)")]
                if let free = f.free { n.append(P(free.others == 0 ? "Free channel" : "Quieter channel", free.others == 0 ? "\(free.channel)" : "\(free.channel), \(NetText.count(free.others, "network", "networks"))")) }
                let hurts = found.all.contains(where: \.isWiFi)
                out.append(TestCheck(id: "air", icon: "chart.bar", title: "Nearby networks", text: s == 0 ? "Nobody else on channel \(c)" : "\(s) \(s == 1 ? "other" : "others") on channel \(c)", value: f.isCrowded ? "Crowded" : "Quiet", word: f.isCrowded ? hurts ? "Slows you down" : "Could be better" : "Good", mark: f.isCrowded ? .watch : .ok, numbers: n))
            }
        } else if let c = f.cable {
            out.append(TestCheck(id: "cable", icon: "cable.connector", title: "Network cable", text: c.isSlow ? "This Mac can do \(Self.cable(c.can))" : "As fast as it should be", value: PathText.link(Double(c.now)), word: c.isSlow ? "Slows you down" : "Good", mark: c.isSlow ? .watch : .ok, numbers: [P("Cable speed", PathText.link(Double(c.now))), P("This Mac can do", Self.cable(c.can))]))
        }
        if !f.quick {
            if f.block == nil { out.append(speed("down", "Download", "gauge.with.needle", f.downMbps, f.usualDown)); out.append(speed("up", "Upload", "arrow.up", f.upMbps, f.usualUp)) }
            if let d = f.busyDelay {
                let a = max(0, d - (f.idle.internet ?? 0)), fine = a < NetDoctor.late, bad = a >= NetDoctor.bad
                func way(_ d: Diagnosis.Way, _ w: String) -> [P] {
                    let s = d == .up ? f.up : f.down, x = f.added(d); return [s.internet.map { P("To the internet, \(w)", PathText.ms($0)) }, x.router.map { P("Added before your router, \(w)", PathText.ms($0)) }, x.beyond.map { P("Added after your router, \(w)", PathText.ms($0)) }].compactMap { $0 }
                }
                out.append(TestCheck(id: "delay", icon: "pulse", title: "Delay when busy", text: [f.idle.internet.map { "\(PathText.ms($0)) when idle" }, fine ? "Fine for calls and games" : bad ? nil : "Fine for video, not for games"].compactMap { $0 }.joined(separator: ". "), value: PathText.ms(d), word: fine ? "Good" : bad ? "Too slow for calls" : "Uneven", mark: fine ? .ok : bad ? .bad : .watch, numbers: (f.idle.internet.map { [P("To the internet, idle", PathText.ms($0))] } ?? []) + way(.down, "downloading") + way(.up, "uploading")))
            }
        } else if let i = f.idle.internet {
            let slow = found.all.contains(.provider) || found.all.contains(.vpn), late = i >= 100 || slow
            out.append(TestCheck(id: "idle", icon: "pulse", title: "Delay", text: f.usualDelay.map { "Your usual here is \(PathText.ms($0))" } ?? "When nothing is busy", value: PathText.ms(i), word: late ? "Slow" : "Good", mark: late ? .watch : .ok, numbers: [f.idleRouter.map { P("To your router", PathText.ms($0)) }, f.idle.provider.map { P("To your provider", PathText.ms($0)) }, P("To the internet", PathText.ms(i))].compactMap { $0 }))
        }
        if let l = f.internetLoss, l.sent > 0 {
            let where_ = l.lost == 0 ? "Nothing lost on the way" : f.lossNear ? "Between this Mac and your router" : l.isReal ? "Past your router" : (f.routerLoss?.lost ?? 0) == 0 && f.routerLoss != nil ? "A little, past your router" : "A little, which is normal"
            out.append(TestCheck(id: "loss", icon: "exclamationmark.triangle", title: "Lost data", text: where_, value: "\(NetText.percent(l.percent))%", word: l.lost == 0 ? "Good" : l.isReal ? l.percent >= 8 ? "Too much" : "Slows you down" : "Fine", mark: l.isReal ? l.percent >= 8 ? .bad : .watch : .ok, numbers: [P("On the whole way", "\(l.lost) of \(l.sent) lost")] + (f.routerLoss.map { [P("To your router", "\($0.lost) of \($0.sent) lost")] } ?? [])))
        }
        if let ms = f.dnsMs {
            let slow = ms > NetDoctor.slowNames
            out.append(TestCheck(id: "names", icon: "magnifyingglass", title: "Looking up site names", text: f.resolver.map { GatewayFinder.isPrivate($0) ? "Your router answers these" : "\($0) answers these" } ?? "DNS", value: PathText.ms(ms), word: slow ? ms >= 300 ? "Too slow" : "Slow" : "Good", mark: slow ? ms >= 300 ? .bad : .watch : .ok, numbers: [P("For each new name", PathText.ms(ms))] + (f.resolver.map { [P("Answered by", $0)] } ?? [])))
        }
        if !f.quick, f.block == nil, let o = f.others {
            let busy = found.all.contains(.busyMac)
            out.append(TestCheck(id: "apps", icon: "flow", title: "Other apps on this Mac", text: o < 0.5 ? "They used almost nothing during the test" : "\(busy ? f.otherApp ?? "They" : "They") used \(PathText.speed(o)) during the test", value: busy ? "Busy" : "Quiet", word: busy ? "Test again" : "Good", mark: busy ? .watch : .ok, numbers: [P("Used in all", PathText.speed(o))] + (f.otherApp.map { [P("Most by", $0)] } ?? [])))
        }
        return out
    }

    private func speed(_ id: String, _ title: String, _ icon: String, _ v: Double?, _ usual: Double?) -> TestCheck {
        var n = [TestCheck.Pair("This test", PathText.speed(v))]
        if let usual { n.append(.init("Usual on this network", PathText.speed(usual))) }
        if id == "down", let b = facts.bestDown { n.append(.init("Best on this network", PathText.speed(b))) }
        guard let v else { return TestCheck(id: id, icon: icon, title: title, text: "No data got through", value: "Not measured", word: "Failed", mark: .watch, numbers: n) }
        guard let u = usual, u > 0 else { return TestCheck(id: id, icon: icon, title: title, text: "Nothing to compare with yet", value: PathText.speed(v), word: "Measured", mark: .ok, numbers: n) }
        let k = v / u, text = k < 0.4 ? "Far below your usual \(PathText.speed(u)) on this network" : k < 0.6 ? "Half of your usual \(PathText.speed(u)) on this network" : k < 0.85 ? "Your usual on this network is \(PathText.speed(u))" : k < 0.97 ? "Close to your usual on this network" : k <= 1.06 ? "The same as usual" : "More than usual on this network"
        return TestCheck(id: id, icon: icon, title: title, text: text, value: PathText.speed(v), word: k < 0.7 ? "Below usual" : k > 1.15 ? "Above usual" : "As usual", mark: k < 0.7 ? .watch : .ok, numbers: n)
    }

    // MARK: Before and after

    struct Change: Equatable { let title: String, before: String, after: String, unit: String }
    var changes: [Change] {
        guard let b = before else { return [] }
        var out: [Change] = []
        if let x = b.downMbps, let y = facts.downMbps { out.append(Change(title: "Download", before: PathText.bare(x, beside: y), after: SpeedReading.speed(y).value, unit: SpeedReading.speed(y).unit)) }
        if let x = b.busyDelay, let y = facts.busyDelay { out.append(Change(title: "Delay when busy", before: NetText.ms(x), after: NetText.ms(y), unit: "ms")) }
        if let x = b.sharing, let y = facts.sharing, x != y { out.append(Change(title: "Networks on your channel", before: "\(x)", after: "\(y)", unit: y == 1 ? "other" : "others")) }
        return out
    }
    /// What Pulse can see was different. It never guesses.
    var moved: String {
        guard let b = before else { return "" }
        if b.wifi != facts.wifi { return facts.wifi ? "You moved from a cable to Wi-Fi" : "You moved from Wi-Fi to a cable" }
        if let x = b.link.band, let y = facts.link.band, x != y { return "You moved from \(x.name) to \(y.name)" }
        if let x = b.link.channel, let y = facts.link.channel, x != y { return "You moved from channel \(x) to \(y)" }
        if b.vpn != facts.vpn { return facts.vpn ? "The VPN is on now" : "The VPN is off now" }
        if let x = b.link.rssi, let y = facts.link.rssi, y - x >= 6 { return "Your signal went from \(x) to \(y) dBm" }
        return ""
    }
}

// MARK: - For the provider

enum ProviderReport {
    /// Numbers a provider's support asks for. No names or addresses: they know whose line it is.
    static func text(_ story: TestStory, at: Date, provider: String?) -> String {
        let f = story.facts
        var l = ["Network test, \(at.formatted(date: .long, time: .shortened))"]
        if let provider { l.append("Provider: \(provider)") }
        l.append("Connected by: \(f.wifi ? "Wi-Fi\(f.link.band.map { ", \($0.name)" } ?? "")\(f.link.rssi.map { ", signal \($0) dBm" } ?? "")" : "cable\(f.cable.map { ", \(PathText.link(Double($0.now)))" } ?? "")")")
        if f.vpn { l.append("VPN: on, everything goes through it") }; l.append("")
        l.append("What it found: \(story.head.title)"); l.append("")
        if !f.quick {
            l.append("Download: \(PathText.speed(f.downMbps))\(f.usualDown.map { " (usual \(PathText.speed($0)))" } ?? "")"); l.append("Upload: \(PathText.speed(f.upMbps))\(f.usualUp.map { " (usual \(PathText.speed($0)))" } ?? "")"); l.append("")
        }
        func line(_ name: String, _ s: StepDelay) { let v = [s.router.map { "router \(PathText.ms($0))" }, s.provider.map { "first provider hop \(PathText.ms($0))" }, s.internet.map { "internet \(PathText.ms($0))" }].compactMap { $0 }; if !v.isEmpty { l.append("Response, \(name): \(v.joined(separator: ", "))") } }
        line("idle", f.idle); line("while downloading", f.down); line("while uploading", f.up)
        if let x = f.internetLoss { l.append("Lost on the way to the internet: \(x.lost) of \(x.sent) packets (\(NetText.percent(x.percent))%)") }
        if let x = f.routerLoss { l.append("Lost on the way to the router: \(x.lost) of \(x.sent) packets") }
        if let x = f.dnsMs { l.append("Name lookups: \(PathText.ms(x))") }
        l.append(""); l.append("Measured by Mojo Pulse on a Mac.")
        return l.joined(separator: "\n")
    }
}
