import Foundation

/// Which network this Mac moved to, and when. "" is no network at all.
struct NetLogEntry: Equatable, Sendable { let at: Date, network: String }

/// Writes down how strong the signal is, once a minute, and every change of
/// network, so an old chart can be read for one network at a time.
@MainActor final class NetJournal {
    private let database: Database
    private var network: String?, minute = 0, sum = 0.0, count = 0
    init(database: Database) { self.database = database }

    func note(_ w: WiFiSnapshot, wired: Bool, at now: Date = Date()) {
        let name = w.onWiFi ? w.ssid ?? "wifi" : w.cable || wired || network == "ethernet" ? "ethernet" : ""
        if name != network { network = name; try? database.insertNetLog(name, at: now) }
        let m = Int(now.timeIntervalSince1970 / 60) * 60
        if m != minute { if count > 0 { try? database.insertMetricRollup(metric: "wifi.rssi", ts: Date(timeIntervalSince1970: Double(minute)), min: sum / Double(count), avg: sum / Double(count), max: sum / Double(count)) }; minute = m; sum = 0; count = 0 }
        if let r = w.rssi, w.onWiFi { sum += Double(r); count += 1 }
    }
}

struct NetLog: Equatable, Sendable {
    var entries: [NetLogEntry] = []
    func network(at t: Date) -> String? { entries.last { $0.at <= t }?.network }
    var since: Date? { entries.first?.at }
    func covers(_ from: Date) -> Bool { since.map { $0 <= from } ?? false }
    /// The parts of a list that belong to one network. With nil, all of them.
    func only<T>(_ network: String?, _ all: [T], at: (T) -> Date) -> [T] {
        guard let network else { return all }; var i = -1
        return all.sorted { at($0) < at($1) }.filter { let t = at($0); while i + 1 < entries.count, entries[i + 1].at <= t { i += 1 }; return i >= 0 && entries[i].network == network }
    }
}

/// Something that went wrong, with its cause in plain words.
struct NetTrouble: Equatable, Identifiable, Sendable {
    enum Kind: Equatable, Sendable { case outage(router: Bool?), slow, wifi(weak: Bool), router, line(up: Bool), provider }
    let start: Date, end: Date?, kind: Kind
    var from = 0.0, to = 0.0
    var app: String?, bytes: UInt64?
    var id: Double { start.timeIntervalSince1970 }
    var isOutage: Bool { if case .outage = kind { true } else { false } }
    func length(_ now: Date) -> TimeInterval { (end ?? now).timeIntervalSince(start) }

    func title(now: Date) -> String {
        let t = NetText.span(length(now)), so = end == nil ? " so far" : ""
        return switch kind {
        case .outage: "No internet for \(t)\(so)"; case .slow: "Slow connection for \(t)\(so)"; case .wifi: "Wi-Fi was slow for \(t)"; case .router: "Your router was slow for \(t)"
        case .line: "Your line was full for \(t)"; case .provider: "The internet was slow for \(t)"
        }
    }
    var text: String {
        let went = to > 0 ? "The delay went from \(NetText.ms(from)) to \(PathText.ms(to))." : ""
        switch kind {
        case .outage(let r): return r.map { $0 ? "Your router kept answering, so it was your provider." : "Your router did not answer either, so it was the router or your own network." } ?? ""
        case .slow: return "The internet answered, but slowly."
        case .wifi(let weak): return (weak ? "The signal was weak. " : "The signal was fine, so the channel was busy or the router was. ") + "The delay was between this Mac and your router."
        case .router: return "\(went) It was your router, even over a cable."
        case .line(let up): return (app.map { "\($0) was \(up ? "sending" : "receiving")\(bytes.map { " \(NetFacts.size($0))" } ?? " the most"). " } ?? "This Mac was \(up ? "sending" : "receiving") a lot. ") + went
        case .provider: return "\(went) It was past your router, and this Mac was not using much."
        }
    }
}

/// Finds slow times in a month of readings. Plain functions, so they can be tested.
enum NetPast {
    struct Rows: Sendable { var internet: [MetricRollupRow] = [], router: [MetricRollupRow] = [], signal: [MetricRollupRow] = [], down: [MetricRollupRow] = [], up: [MetricRollupRow] = [], answered: [MetricRollupRow] = [] }

    static func isSlow(_ ms: Double, usual: Double) -> Bool { ms > max(usual * 2, usual + 30) }

    /// At least five minutes of answers that took far longer than usual, and why.
    /// `line` is the most this network has moved, in bytes a second.
    static func slowTimes(_ r: Rows, usual: Double, usualRouter: Double?, line: (down: Double?, up: Double?), wired: (Date) -> Bool) -> [NetTrouble] {
        // Older readings hold ten minutes each.
        func covers(_ i: Int) -> TimeInterval { let t = Int(r.internet[i].ts.timeIntervalSince1970); return t % 600 == 0 && (i + 1 >= r.internet.count || r.internet[i + 1].ts.timeIntervalSince(r.internet[i].ts) >= 600) && (i == 0 || r.internet[i].ts.timeIntervalSince(r.internet[i - 1].ts) >= 600) ? 600 : 60 }
        var runs: [(from: Date, to: Date, slow: [Double])] = []
        for i in r.internet.indices where isSlow(r.internet[i].avg, usual: usual) {
            let a = r.internet[i], end = a.ts.addingTimeInterval(covers(i))
            if let l = runs.last, a.ts.timeIntervalSince(l.to) <= 180 { runs[runs.count - 1].to = end; runs[runs.count - 1].slow.append(a.avg) } else { runs.append((a.ts, end, [a.avg])) }
        }
        return runs.filter { $0.to.timeIntervalSince($0.from) >= 300 }.map { run in
            func mean(_ rows: [MetricRollupRow]) -> Double? { let v = rows.filter { $0.ts >= run.from && $0.ts < run.to }.map(\.avg); return v.isEmpty ? nil : v.reduce(0, +) / Double(v.count) }
            func middle(_ v: [Double]) -> Double { v.sorted()[v.count / 2] }
            let near = mean(r.router), up = mean(r.up) ?? 0, down = mean(r.down) ?? 0, to = middle(run.slow)
            // Half of what the line can do is enough to make others wait on most connections.
            let fullUp = up >= max(250_000, (line.up ?? 2_500_000) * 0.4), fullDown = down >= max(1_000_000, (line.down ?? 12_000_000) * 0.4)
            let kind: NetTrouble.Kind = if let near, near - (usualRouter ?? 5) >= max(20, (to - usual) * 0.5) { wired(run.from) ? .router : .wifi(weak: mean(r.signal).map { Signal.isWeak(Int($0.rounded())) } ?? false) } else if fullUp || fullDown { .line(up: fullUp) } else { .provider }
            return NetTrouble(start: run.from, end: run.to, kind: kind, from: usual, to: to)
        }
    }

    /// Outages, with what the router did meanwhile.
    static func outages(_ all: [Outage], _ r: Rows, now: Date) -> [NetTrouble] {
        all.map { o in
            let end = o.end ?? now, v = r.answered.filter { $0.ts >= o.start.addingTimeInterval(-60) && $0.ts < end }.map(\.avg)
            return NetTrouble(start: o.start, end: o.end, kind: o.offline ? .outage(router: v.isEmpty ? nil : v.reduce(0, +) / Double(v.count) >= 0.5) : .slow)
        }
    }

    /// Everything that happened, newest first. Something found twice is told once.
    static func all(_ slow: [NetTrouble], _ out: [NetTrouble], now: Date) -> [NetTrouble] {
        let real = out.filter { o in o.isOutage || !slow.contains { $0.start < (o.end ?? now) && ($0.end ?? now) > o.start } }
        return (slow + real).sorted { $0.start > $1.start }
    }
}
