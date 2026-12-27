import SwiftUI

/// What is known about the network right now: is it working, how fast does it
/// answer, and what is it. The menu and the Network pages say everything from
/// one `NetworkReading`, so the words can be tested without a network.
struct NetworkReading {
    enum Router: Equatable {
        case unknown, silent, answers(Double)
        /// Asks the router itself. This stays inside the network.
        static func ask() async -> Router {
            guard let gateway = await GatewayFinder.defaultGateway()?.ip else { return .silent }
            let replies = await ICMPPinger.oneShot(host: gateway, count: 3, intervalMs: 250, timeoutMs: 1200).compactMap { $0 }.sorted()
            return replies.isEmpty ? .silent : .answers(replies[replies.count / 2])
        }
    }
    var name = "", onWiFi = true, hasLink = true
    var state = SentinelQualityState.learning, reason: String?
    var trouble: SentinelFinding?
    var offline = false, offlineSince: Date?
    var internetMs: Double?, routerMs: Double?, usualMs: Double?, lossPct: Double?
    var down = 0.0, up = 0.0
    var router = Router.unknown
    var verdict: SafetyVerdict?, vpn = VPNUse.none, vpnPlace: String?
    var security = "", signal: Int?
    var localAddress: String?, publicAddress: String?, checkingPublic = false, hostName: String?

    var subtitle: String {
        if !hasLink { return "Not connected" }
        if offline { return "Connected, no internet" }
        let safety = switch verdict { case .safe: "Safe"; case .caution: "Use caution"; case .risky: "At risk"; case nil: "Safety not checked yet" }
        return "\(safety), \(vpn.words)"
    }

    /// What the network looks like now. The page and the menu both start here.
    @MainActor static func live(wifi: WiFiCollector, info: NetworkInfo, sentinel: NetworkSentinel, system: SystemCollector, safety: NetworkSafetyModel) -> NetworkReading {
        let w = wifi.current, q = sentinel.quality, wired = !w.onWiFi && (w.cable || info.localIP != nil)
        var r = NetworkReading()
        r.onWiFi = !wired; r.hasLink = w.onWiFi || wired
        r.name = w.onWiFi ? w.ssid ?? "Wi-Fi" : wired ? "Ethernet" : "Network"
        r.state = q.state; r.reason = q.reason
        r.trouble = sentinel.current.findings.first { $0.kind != .rough } ?? sentinel.current.findings.first
        r.offline = q.state == .offline
        r.internetMs = q.rttMs; r.routerMs = q.gwMs; r.usualMs = q.baselineMs; r.lossPct = q.lossPct
        r.down = Double(system.current.netBytesInPerSec); r.up = Double(system.current.netBytesOutPerSec)
        r.verdict = safety.report?.verdict; r.vpn = w.vpn
        if let g = info.egress, g.looksLikeVPNExit { r.vpnPlace = g.city ?? g.countryName }
        r.security = securityWord(w.security); r.signal = w.rssi
        r.localAddress = info.localIP; r.publicAddress = info.publicIP; r.checkingPublic = info.isRefreshingPublic
        return r
    }

    // MARK: The answer

    struct Answer: Equatable { let tone: PKTone, icon: String, title: String, text: String }

    func answer(now: Date = Date()) -> Answer {
        if !hasLink { return Answer(tone: .serious, icon: "wifi.slash", title: "Not connected", text: "Join a Wi-Fi network or plug in a cable.") }
        if offline {
            let title = offlineSince.map { "No internet since \(Calendar.current.isDate($0, inSameDayAs: now) ? NetText.clock($0) : NetText.when($0, now: now, alwaysTime: true).lowercasedDay)" } ?? "No internet"
            let text = switch router {
            case .answers: "Your router answers. The problem is likely your provider. Restarting the router may help."
            case .silent: "Your router does not answer. Restarting it may help."
            case .unknown: "Checking whether your router answers."
            }
            return Answer(tone: .serious, icon: "wifi", title: title, text: text)
        }
        let ping = internetMs.map { "\(NetText.ms($0)) ms to the internet" }
        switch state {
        case .normal: return Answer(tone: .ok, icon: "checkmark", title: "Working normally", text: pace.map { "\($0)." } ?? "The internet answers.")
        case .degraded: return Answer(tone: .watch, icon: "exclamationmark.triangle", title: troubleTitle, text: troubleText)
        case .rough: return Answer(tone: .watch, icon: "exclamationmark.triangle", title: "This network is always slow", text: (ping.map { "\($0). " } ?? "") + "It is not getting worse.")
        case .learning: return Answer(tone: .neutral, icon: "clock", title: "Learning what is usual here", text: (ping.map { "\($0). " } ?? "") + "A new network takes about 30 min.")
        case .paused: return Answer(tone: .neutral, icon: "pause", title: "Checks are paused", text: "Pulse does not check \(reason ?? "right now"). Checks start again on their own.")
        case .off: return Answer(tone: .neutral, icon: "minus.circle", title: "Checks are off", text: "Turn on “Watch for a slow network” in Settings to see how this connection is doing.")
        case .offline: return Answer(tone: .serious, icon: "wifi", title: "No internet", text: "Checking whether your router answers.")
        }
    }

    /// "18 ms to the internet, a little faster than your usual 21 ms"
    private var pace: String? {
        guard let now = internetMs else { return nil }
        let start = "\(NetText.ms(now)) ms to the internet"
        guard let usual = usualMs else { return start }
        let gap = now - usual, near = abs(gap) <= max(5, usual * 0.25)
        if abs(gap.rounded()) < 1 { return "\(start), the same as usual" }
        return "\(start), \(near ? "a little " : "")\(gap < 0 ? "faster" : "slower") than your usual \(NetText.ms(usual)) ms"
    }

    private var troubleTitle: String {
        switch trouble?.kind {
        case .loss: "Some data is getting lost"
        case .bloat: "Slow while the line is busy"
        case .gateway: "Your router is slow to answer"
        case .dns: "Looking up site names is slow"
        case .latency, .rough, nil: "Slower than usual"
        }
    }
    private var troubleText: String {
        guard let t = trouble else { return pace.map { "\($0)." } ?? "" }
        switch t.kind {
        case .loss: return "\(NetText.percent(t.to)) % of test packets did not come back."
        case .bloat: return "Response time goes from \(NetText.ms(t.from)) to \(NetText.ms(t.to)) ms when this Mac is sending or receiving."
        case .gateway: return "\(NetText.ms(t.to)) ms to your router. Your usual is \(NetText.ms(t.from)) ms."
        case .dns: return "\(NetText.ms(t.to)) ms for each new site name. Your usual is \(NetText.ms(t.from)) ms."
        case .latency, .rough: return "\(NetText.ms(t.to)) ms to the internet. Your usual is \(NetText.ms(t.from)) ms."
        }
    }

    // MARK: Numbers and rows

    var stats: [PKStat] {
        func ms(_ v: Double?, _ label: String) -> PKStat { v.map { PKStat(NetText.ms($0), "ms", label) } ?? PKStat("–", "", label) }
        let d = NetText.rate(down), u = NetText.rate(up)
        return [ms(internetMs, "To the internet"), ms(routerMs, "To your router"),
                lossPct.map { PKStat(NetText.percent($0), "%", "Lost packets") } ?? PKStat("–", "", "Lost packets"),
                PKStat(d.value, d.unit, "Down now"), PKStat(u.value, u.unit, "Up now")]
    }

    static func signalWord(_ rssi: Int) -> String { Signal.word(rssi) }

    private var vpnLine: String {
        switch vpn {
        case .none: "Off"
        case .some: "On, for some traffic. Web pages go straight out"
        case .web: vpnPlace.map { "On, web pages come out in \($0)" } ?? "On, for web pages too"
        }
    }

    /// Security first; it is the row that opens Network Safety.
    var details: [(String, String)] {
        var rows = [("Security", onWiFi ? security : "Wired"), ("VPN", vpnLine)]
        if onWiFi { rows.append(("Signal", signal.map(Self.signalWord) ?? "Unknown")) }
        rows.append(("Local address", localAddress ?? "Unknown"))
        rows.append(("Public address", publicAddress ?? (checkingPublic ? "Checking" : "Unknown")))
        rows.append(("Name others see", hostName ?? "Unknown"))
        return rows
    }

    enum Mark: Equatable { case yes, no, unknown }
    struct Step: Equatable { let title: String, value: String, mark: Mark }
    var steps: [Step] {
        let link = onWiFi ? "Wi-Fi" : "Ethernet"
        guard hasLink else { return [Step(title: "This Mac to Wi-Fi", value: "Not connected", mark: .no), Step(title: "Wi-Fi to router", value: "Not checked", mark: .unknown), Step(title: "Router to internet", value: "Not checked", mark: .unknown)] }
        let first = Step(title: "This Mac to \(link)", value: onWiFi ? signal.map { "\(Self.signalWord($0)) signal" } ?? "Connected" : "Connected", mark: .yes)
        let second = switch router {
        case .answers(let ms): Step(title: "\(link) to router", value: "\(NetText.ms(ms)) ms", mark: .yes)
        case .silent: Step(title: "\(link) to router", value: "No answer", mark: .no)
        case .unknown: Step(title: "\(link) to router", value: "Checking", mark: .unknown)
        }
        return [first, second, Step(title: "Router to internet", value: "No answer", mark: .no)]
    }

    static func securityWord(_ w: WiFiSecurity) -> String {
        switch w { case .none: "Open, no password"; case .wep: "WEP"; case .wpa: "WPA"; case .wpa2: "WPA2"; case .wpa3: "WPA3"; case .enterprise: "Enterprise"; case .unknown: "Unknown" }
    }
}

private extension String {
    var lowercasedDay: String { hasPrefix("Yesterday") ? "y" + dropFirst() : self }
}

// MARK: - Chart data

enum NetMetric: String, CaseIterable { case response = "Response", loss = "Loss", dns = "DNS", traffic = "Traffic"
    var title: String { switch self { case .response: "Response time"; case .loss: "Lost packets"; case .dns: "Time to look up a site name"; case .traffic: "Traffic" } }
    var keys: [String] { switch self { case .response: ["net.rtt.inet", "net.rtt.gw"]; case .loss: ["net.loss.inet"]; case .dns: ["net.dns"]; case .traffic: ["netIn", "netOut"] } }
}
enum NetRange: String, CaseIterable { case live = "5 min", hours = "2 hours", days = "7 days"
    var seconds: TimeInterval { switch self { case .live: 300; case .hours: 7200; case .days: 7 * 86_400 } }
    var start: String { "\(rawValue) ago" }
    /// Points across the chart, and the longest silence still drawn as a line.
    var points: Int { switch self { case .live: 61; case .hours: 121; case .days: 169 } }
    var join: TimeInterval { switch self { case .live: 95; case .hours: 200; case .days: 3 * 3600 } }
}

struct NetPlot: Equatable {
    var first: [Double?] = [], second: [Double?] = [], top = 80.0, topLabel = "", start = "5 min ago"
    var from = Date().addingTimeInterval(-300), to = Date()
    /// The readings themselves while the chart is live, so that it can glide.
    var live: [[MetricSample]]?
    /// Where the outage begins, as a share of the width.
    var bandFrom: Double?
    var isEmpty: Bool { (first + second).compactMap { $0 }.count < 2 }

    static func make(_ metric: NetMetric, _ a: [MetricSample], _ b: [MetricSample], from: Date, to: Date, points: Int, join: TimeInterval, start: String, usual: Double?, outage: Date? = nil) -> NetPlot {
        var p = NetPlot(first: NetSlots.make(a, from: from, to: to, count: points, join: join), second: NetSlots.make(b, from: from, to: to, count: points, join: join), start: start, from: from, to: to)
        // Upload is drawn below the line, on the same scale.
        let second = (p.second.compactMap { $0 }.max() ?? 0) * (metric == .traffic ? ChartSpec.mirror : 1)
        let high = max(p.first.compactMap { $0 }.max() ?? 0, second, metric == .response ? usual ?? 0 : 0)
        switch metric {
        case .response: p.top = NetSlots.top(high, atLeast: 80); p.topLabel = "\(NetText.ms(p.top)) ms"
        case .dns: p.top = NetSlots.top(high, atLeast: 80); p.topLabel = "\(NetText.ms(p.top)) ms"
        case .loss: p.top = min(100, NetSlots.top(high, atLeast: 10)); p.topLabel = "\(NetText.percent(p.top))%"
        case .traffic: p.top = NetSlots.top(high / 1024, atLeast: 100) * 1024; p.topLabel = NetText.rateText(p.top)
        }
        if let outage { p.bandFrom = min(1, max(0, outage.timeIntervalSince(from) / to.timeIntervalSince(from))) }
        return p
    }
}

struct NetDrops {
    var items: [Outage] = [], total: TimeInterval = 0, known = false
    static func make(_ outages: [Outage], now: Date) -> NetDrops {
        let since = now.addingTimeInterval(-7 * 86_400), recent = outages.filter { ($0.end ?? now) >= since }
        return NetDrops(items: recent, total: ConnectivityAnalysis.summary(recent, since: since, now: now).totalDowntime, known: true)
    }
}

// MARK: - Chart

extension NetMetric {
    /// Beside the title, so the chart needs no explaining.
    func note(usual: Double?) -> String { switch self { case .response: usual.map { "Usually \(NetText.ms($0)) ms" } ?? ""; case .traffic: "Down above the line, up below"; case .loss, .dns: "" } }
    func say(_ v: Double) -> String { switch self { case .response, .dns: "\(NetText.ms(v)) ms"; case .loss: "\(NetText.percent(v))%"; case .traffic: NetText.rateText(v) } }
    var legend: [(Color, String)] {
        switch self {
        case .response: [(PK.down, "Internet"), (PK.teal, "Router")]
        case .loss: [(PK.down, "Internet")]
        case .dns: [(PK.down, "Name server")]
        case .traffic: [(PK.down, "Down"), (PK.up, "Up")]
        }
    }
}

extension NetPlot {
    /// The lines of any network page, drawn the same way everywhere.
    func spec(_ metric: NetMetric, usual: Double?, bands: [ChartSpec.Band] = []) -> ChartSpec {
        func line(_ i: Int) -> ChartLine {
            let color = metric.legend[i].0, fill = i == 0 || metric == .traffic, below = i == 1 && metric == .traffic
            if let live, i < live.count { return ChartLine(live: live[i], color, step: 4, join: metric == .traffic ? 20 : 95, fill: fill, below: below) }
            return ChartLine(i == 0 ? first : second, color, from: from, to: to, fill: fill, below: below)
        }
        return ChartSpec(lines: metric.legend.indices.map(line), span: to.timeIntervalSince(from), end: live == nil ? to : nil, lag: 12, top: top, scale: [(1, topLabel)],
                         fades: live != nil, shade: metric == .traffic ? 0.34 : 0.22, guide: isEmpty ? nil : usual.map { .init(value: $0, text: "Your usual") }, bands: bands)
    }
}

/// The chart with its legend. An outage is a tinted band from its start to now.
struct NetPlotView: View {
    let plot: NetPlot, metric: NetMetric, usual: Double?
    /// Checks are paused or off, so waiting will not fill the chart.
    var stopped = false
    var body: some View {
        let span = plot.to.timeIntervalSince(plot.from), bands = plot.bandFrom.map { [ChartSpec.Band(from: plot.from.addingTimeInterval($0 * span), to: plot.to, color: PK.red, name: "No internet")] } ?? []
        ChartCard(spec: plot.spec(metric, usual: usual, bands: bands), name: metric.title, marks: plot.bandFrom == nil ? ChartMark.past(span, now: plot.to) : ChartMark.even([plot.start, "now"]),
                  empty: plot.isEmpty ? stopped && metric != .traffic ? "No checks in this time." : "Not enough checks yet. This fills in within a few minutes." : "", say: metric.say)
        PKLegend(metric.legend).padding(.top, 1)
    }
}
