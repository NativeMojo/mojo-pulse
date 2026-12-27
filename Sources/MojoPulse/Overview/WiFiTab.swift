import SwiftUI

/// What the radio says, in words.
struct AirStory: Equatable {
    let head: PathPicture.Head, tries: [NetTry]

    static func make(_ a: AirRead, tested: Bool = false) -> AirStory {
        let l = a.link, ch = l.channel ?? 0, width = l.width ?? 20, band = l.band ?? .five, n = Air.sharing(ch, width, band, a.others), free = Air.free(a)
        func head(_ i: String, _ t: PathPicture.Tone, _ title: String, _ text: String) -> PathPicture.Head { .init(icon: i, tone: t, title: title, text: text) }
        let others = "\(n) other \(n == 1 ? "network uses" : "networks use") channel \(ch) too"
        let better = free.map { $0.others == 0 ? "Channel \($0.channel) is free." : "Channel \($0.channel) has only \($0.others)." } ?? ""
        var tries: [NetTry] = []
        let move = free.map { NetTry("Set your router’s \(band.name) channel to \($0.channel)", "It is on the router’s page under Wi-Fi or Wireless. “Automatic” often works too.", .routerPage) }
        if let f = a.faster { tries.append(NetTry("Join the \(f.name) version of your network", "This Mac can use it. Some routers give it a name of its own.", .wifiSettings)); tries.append(NetTry("Not in the list? Turn on \(f.name) in your router", "It is on the router’s page under Wi-Fi or Wireless.", .routerPage)) }
        if l.rssi.map(Signal.isWeak) ?? false { tries.append(NetTry("Move closer to the router, or bring it out into the open", "One wall less can make a big difference.", .spot)) }
        if n >= Air.crowd, let move { tries.append(move) }
        if band == .five, a.bands.contains(.six), n >= Air.crowd {
            let six = a.others.filter { $0.band == .six }.count
            tries.append(NetTry("Turn on 6 GHz if your router has it", "This Mac can use it, and \(six == 0 ? "nobody near you does" : "only \(six) \(six == 1 ? "network near you does" : "networks near you do")").", nil))
        }
        let h: PathPicture.Head = if let f = a.faster { head("wifi", .watch, "You are on the slow Wi-Fi band", "2.4 GHz reaches far but is slow and crowded. This Mac can use \(f.name) too.") }
            else if l.rssi.map(Signal.isWeak) ?? false { head("wifi", .watch, "Your signal is weak here", "\(l.rssi ?? 0) dBm. Pages load slower and calls may stutter.") }
            else if n >= Air.crowd { head("chart.bar", .watch, "Your channel is crowded", "\(others), so you all take turns. \(better)".trimmingCharacters(in: .whitespaces)) }
            else if n == 0 { head("checkmark", .ok, "You have this channel to yourself", "Nobody near you uses channel \(ch).") }
            else { head("checkmark", .ok, "Your channel is quiet", "Only \(n) other \(n == 1 ? "network uses" : "networks use") channel \(ch). That is few enough not to notice.") }
        return AirStory(head: h, tries: tries)
    }

    static func rows(_ l: AirLink) -> [(String, String)] {
        [("Signal", l.rssi.map { "\(Signal.word($0)), \($0) dBm" }), ("Background noise", l.noise.map { "\(Signal.noiseWord($0)), \($0) dBm" }), ("Band and channel", l.band.map { b in "\(b.name)\(l.channel.map { ", \($0)" } ?? "")" }),
         ("Channel width", l.width.map { "\($0) MHz" }), ("Kind", l.kind), ("Link now", l.rate.map(PathText.link))].map { ($0.0, $0.1 ?? "Unknown") }
    }

    /// "Weakest at 2:20 PM, for 4 minutes."
    /// A share of full strength in words, for a pointed moment.
    static func strength(_ share: Double) -> String { "\(Int(share.rounded()))% strong" }
    static func weakest(_ s: [MetricSample]) -> String {
        guard let low = s.min(by: { $0.value < $1.value }), let high = s.map(\.value).max() else { return "" }
        guard high - low.value >= 8, let i = s.firstIndex(where: { $0.timestamp == low.timestamp }) else { return "Steady the whole time" }
        var a = i, b = i; while a > 0, s[a - 1].value <= low.value + 5 { a -= 1 }; while b < s.count - 1, s[b + 1].value <= low.value + 5 { b += 1 }
        return "Weakest at \(NetText.clock(low.timestamp)), for \(NetText.count(b - a + 1, "minute", "minutes"))"
    }
}

struct WiFiTab: View {
    let k: OverviewKit
    @ObservedObject var watch: PathWatch
    @ObservedObject var location: LocationAuthorizer
    @State private var past: [MetricSample] = []

    private var air: AirRead? {
        #if DEBUG
        if let n = NetSamples.now { return n.air }
        #endif
        return watch.air
    }
    private var hour: [MetricSample] {
        #if DEBUG
        if let h = NetSamples.signalHour { return h }
        #endif
        return past
    }
    private var nameless: Bool {
        #if DEBUG
        if let n = NetSamples.nameless { return n }
        #endif
        return !location.isAuthorized
    }

    var body: some View {
        let r = k.reading
        PKPage(r.name, r.subtitle, flush: true, tabs: k.tabs) {
            if r.onWiFi, r.hasLink { PKTool("Find a better spot", "wifi", .main) { k.act(.spot) } }
            PKTool("Open Wi-Fi settings", "gearshape") { k.act(.wifiSettings) }
        } content: {
            if r.onWiFi, r.hasLink {
                if let a = air { shown(a) } else { PKEmpty("wifi", "Reading your Wi-Fi", "This takes a second.", working: true).padding(22) }
            } else { PKEmpty(r.hasLink ? "cable.connector" : "wifi.slash", r.hasLink ? "This Mac is on a cable" : "Not on Wi-Fi", r.hasLink ? "Join a Wi-Fi network to see its signal and who shares its channel." : "Join a network to see its signal and who shares its channel.").padding(22) }
        }
        .task { while !Task.isCancelled { await load(); try? await Task.sleep(for: .seconds(30)) } }
    }

    private func shown(_ a: AirRead) -> some View {
        let story = AirStory.make(a), rows = AirStory.rows(a.link)
        return OverviewBody { AirStage(picture: AirPicture.make(a, head: story.head, name: nameless ? nil : k.reading.name)) } content: {
            if nameless {
                PKCard {
                    HStack(spacing: 13) {
                        PKTile("shield", .ok, size: 38)
                        VStack(alignment: .leading, spacing: 0) { Text("See if a stronger one of your own is close by").fontWeight(.semibold).foregroundStyle(PK.ink); Text("macOS only tells Pulse the names of networks when Location is allowed. Everything else here works without it.").font(.system(size: 12.5)).foregroundStyle(PK.ink2) }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                        PKTool("Allow Location", "shield", .main, height: 30) { location.requestOrOpenSettings() }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 13)
                }
            }
            if !story.tries.isEmpty { TryList(story.tries) { k.act($0) } }
            PKColumns {
                PKSection("Your Wi-Fi") { PKCard { ForEach(rows.indices, id: \.self) { i in PKRow(rows[i].0, rows[i].1, last: i == rows.count - 1) } } }
                let h = hour, now = h.last.map { max($0.timestamp, Date().addingTimeInterval(-180)) } ?? Date(), from = now.addingTimeInterval(-3600)
                PKSection("Signal, past hour", note: h.count > 4 ? AirStory.weakest(h) : "", beside: true) {
                    let v = NetSlots.make(h.map { MetricSample(timestamp: $0.timestamp, value: Signal.share($0.value) * 100) }, from: from, to: now, count: 61, join: 200)
                    ChartCard(spec: ChartSpec(lines: [ChartLine(v, PK.teal, from: from, to: now)], span: 3600, end: now, top: 100, scale: [(1, "Strong"), (0, "Weak")]), name: "Wi-Fi signal, past hour",
                              marks: ChartMark.even(["1 hour ago", "now"]), empty: h.count < 2 ? "Fills in while Pulse runs." : "", say: AirStory.strength)
                }
            }
        }
    }

    private func load() async {
        guard let db = k.s.database, !PageDrawing.on else { return }
        past = await Task.detached { ((try? db.fetchMetricRollups(metric: "wifi.rssi", since: Date().addingTimeInterval(-3600))) ?? []).map { MetricSample(timestamp: $0.ts, value: $0.avg) } }.value
    }
}

// MARK: - A better spot

struct SpotTab: View {
    let k: OverviewKit
    @State private var reading = SpotReading()
    private static let key = "overview.spots"

    var body: some View {
        PKPage(k.reading.name, "Moves almost no data", flush: true, tabs: k.tabs) {
            PKTool("Save this spot", "checkmark", .main, action: save).disabled(reading.now?.rssi == nil)
            PKTool("Done", "checkmark") { k.router.overview = OverviewWhere(tab: .wifi) }
        } content: {
            OverviewBody { SpotStage(reading: $reading, remove: { s in keep { $0.removeAll { $0.id == s.id } } }, rename: { s, n in keep { a in if let i = a.firstIndex(where: { $0.id == s.id }) { a[i].name = n } } }) } content: {
                let w = reading.walk, from = w.first?.at ?? Date(), span = max(60, w.last.map { $0.at.timeIntervalSince(from) } ?? 0)
                PKSection("Signal while you walk", note: "A dip is a wall, a floor or a fridge", beside: true) {
                    let to = from.addingTimeInterval(span), line = ChartLine(readings: w.map { MetricSample(timestamp: $0.at, value: Signal.share(Double($0.rssi)) * 100) }, PK.teal, join: 15)
                    ChartCard(spec: ChartSpec(lines: [line], span: span, end: to, top: 100, scale: [(1, "Strong"), (0, "Weak")]), name: "Wi-Fi signal while you walk",
                              marks: ChartMark.even([span >= 90 ? "\(Int((span / 60).rounded())) min ago" : "1 min", "now"]), say: AirStory.strength)
                }
            }
        }
        .task {
            #if DEBUG
            if let s = NetSamples.spots { reading = s; return }
            #endif
            guard !PageDrawing.on else { return }
            reading.saved = Self.load().filter { $0.network == k.reading.name }; reading.name = SpotReading.next(reading.saved)
            while !Task.isCancelled {
                let l = AirReader.link(); if l != reading.now { reading.now = l }
                if let r = l?.rssi { reading.walk = (reading.walk + [(Date(), r)]).suffix(900) }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// The middle of the last few seconds: one reading can be off by a lot.
    private func save() {
        let last = reading.walk.suffix(5).map(\.rssi).sorted(); guard let r = last.isEmpty ? reading.now?.rssi : last[last.count / 2] else { return }
        let name = reading.name.trimmingCharacters(in: .whitespaces)
        keep { $0.append(Spot(name: name.isEmpty ? SpotReading.next($0) : name, at: Date(), rssi: r, network: k.reading.name)) }
        reading.name = SpotReading.next(reading.saved)
    }
    private func keep(_ change: (inout [Spot]) -> Void) {
        change(&reading.saved); let others = Self.load().filter { $0.network != k.reading.name }
        UserDefaults.standard.set(try? JSONEncoder().encode((others + reading.saved).suffix(60)), forKey: Self.key)
    }
    private static func load() -> [Spot] { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([Spot].self, from: $0) } ?? [] }
}
