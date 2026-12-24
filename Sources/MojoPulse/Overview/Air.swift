import CoreWLAN
import Foundation

/// The radio side of a Wi-Fi connection: how strong, on which channel, and who
/// else is on it. Read from what macOS already knows, without asking the radio
/// to look around: that would take many seconds and disturb the connection.

enum WiFiBand: Int, Codable, Sendable, CaseIterable, Comparable {
    case two = 2, five = 5, six = 6
    var name: String { switch self { case .two: "2.4 GHz"; case .five: "5 GHz"; case .six: "6 GHz" } }
    static func < (a: WiFiBand, b: WiFiBand) -> Bool { a.rawValue < b.rawValue }
}

/// How strong the signal is, in words. One scale for every place that says it.
enum Signal {
    enum Level: Int, Comparable { case none, weak, fair, good, strong; static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue } }
    static func level(_ rssi: Int) -> Level { rssi >= -60 ? .strong : rssi >= -64 ? .good : rssi >= -67 ? .fair : rssi >= -76 ? .weak : .none }
    static func word(_ rssi: Int) -> String { switch level(rssi) { case .strong: "Strong"; case .good: "Good"; case .fair: "Fair"; case .weak: "Weak"; case .none: "Very weak" } }
    /// Below this, speed and calls start to suffer.
    static func isWeak(_ rssi: Int) -> Bool { level(rssi) <= .weak }
    /// 0 is unusable and 1 as good as it gets.
    static func share(_ rssi: Double) -> Double { min(1, max(0.02, (rssi + 90) / 46)) }
    static func noiseWord(_ noise: Int) -> String { noise <= -90 ? "Low" : noise <= -82 ? "Some" : "High" }
}

/// This Mac's own link, at one moment.
struct AirLink: Codable, Equatable, Sendable {
    var rssi: Int?, noise: Int?, rate: Double?, band: WiFiBand?, channel: Int?, width: Int?, kind: String?
}

/// A network somebody near you runs.
struct AirNet: Equatable, Sendable { var band: WiFiBand, channel: Int, width = 20, rssi: Int, name: String? }

struct AirChannel: Hashable, Codable, Sendable { var band: WiFiBand, number: Int }

/// A better channel for the router, and how many strong networks are on it.
struct AirFree: Codable, Equatable, Sendable { var channel: Int, others: Int }

struct AirRead: Equatable, Sendable {
    var link = AirLink(), name: String?
    /// Everyone else, without this network's own radios.
    var others: [AirNet] = []
    /// What this Mac can use in this country.
    var usable: Set<AirChannel> = []

    var bands: Set<WiFiBand> { Set(usable.map(\.band)) }
    /// A faster band this Mac could be on instead of 2.4 GHz.
    var faster: WiFiBand? { link.band == .two ? bands.contains(.five) ? .five : bands.contains(.six) ? .six : nil : nil }
}

/// Working out who shares the air. Plain functions, so it can be tested.
enum Air {
    /// Weaker than this, a network no longer makes this one wait.
    static let heard = -82
    static let crowd = 3

    /// The 20 MHz channels a network covers. 2.4 GHz channels overlap their
    /// neighbors, so there it is a range around the number.
    static func span(_ channel: Int, _ width: Int, _ band: WiFiBand) -> ClosedRange<Int> {
        if band == .two { return width >= 40 ? channel - 4 ... channel + 4 : channel - 2 ... channel + 2 }
        let first = band == .six ? 1 : channel >= 149 ? 149 : channel >= 100 ? 100 : 36, n = max(1, width / 20), i = max(0, (channel - first) / 4) / n * n
        return first + i * 4 ... first + (i + n - 1) * 4
    }

    static func sharing(_ channel: Int, _ width: Int, _ band: WiFiBand, _ all: [AirNet]) -> Int {
        let mine = span(channel, width, band)
        return all.filter { $0.band == band && $0.rssi >= heard && span($0.channel, $0.width, band).overlaps(mine) }.count
    }

    /// Everyone else. One router often sends out several names from the same
    /// spot: they take turns anyway, so they count once.
    static func others(_ seen: [AirNet], link: AirLink, name: String?) -> [AirNet] {
        var left = seen
        if let name { left.removeAll { $0.name == name } }
        // Without names, this network is the one on its channel that is as strong.
        if name == nil || !seen.contains(where: { $0.name == name }), let ch = link.channel, let r = link.rssi,
           let i = left.indices.filter({ left[$0].band == link.band && left[$0].channel == ch && abs(left[$0].rssi - r) <= 8 }).min(by: { abs(left[$0].rssi - r) < abs(left[$1].rssi - r) }) { left.remove(at: i) }
        var out: [AirNet] = []
        for n in left.sorted(by: { $0.rssi > $1.rssi }) where !out.contains(where: { $0.band == n.band && $0.channel == n.channel && $0.width == n.width && abs($0.rssi - n.rssi) <= 1 }) { out.append(n) }
        return out
    }

    /// The best channel to move the router to, or nil when no other is clearly
    /// better. Channels a router has to share with radar come last: many can't use them.
    static func free(_ a: AirRead) -> AirFree? {
        guard let band = a.link.band, let channel = a.link.channel else { return nil }
        let width = a.link.width ?? 20, now = sharing(channel, width, band, a.others), mine = span(channel, width, band)
        guard now > 0 else { return nil }
        func count(_ c: Int) -> Int { sharing(c, band == .two ? 20 : min(width, 80), band, a.others) }
        func best(_ list: [Int]) -> AirFree? {
            list.filter { a.usable.contains(AirChannel(band: band, number: $0)) && !mine.contains($0) }.map { AirFree(channel: $0, others: count($0)) }.min { $0.others < $1.others }
        }
        let easy = switch band { case .two: best([1, 6, 11]); case .five: best([36, 149]); case .six: best(Array(stride(from: 5, through: 229, by: 16))) }
        let radar = band == .five ? best([52, 100, 116, 132]) : nil
        let pick = [easy, radar].compactMap { $0 }.first { $0.others == 0 } ?? [easy, radar].compactMap { $0 }.min { $0.others < $1.others }
        return pick.flatMap { $0.others == 0 || $0.others * 2 <= now && now - $0.others >= 2 ? $0 : nil }
    }
}

/// Reads the radio. Every call is quick, but the list of networks nearby takes
/// a few hundredths of a second, so ask for it away from the main thread.
enum AirReader {
    static func link() -> AirLink? { CWWiFiClient.shared().interface().flatMap(link) }

    static func link(_ i: CWInterface) -> AirLink? {
        guard i.rssiValue() != 0 else { return nil }
        let c = i.wlanChannel(), rate = i.transmitRate(), noise = i.noiseMeasurement()
        return AirLink(rssi: i.rssiValue(), noise: noise == 0 ? nil : noise, rate: rate > 0 ? rate : nil, band: c.flatMap { band($0.channelBand) }, channel: c?.channelNumber, width: c.map { width($0.channelWidth) }, kind: kind(i.activePHYMode()))
    }

    static func read() async -> AirRead? { await Task.detached(priority: .userInitiated) { now() }.value }

    static func now() -> AirRead? {
        guard let i = CWWiFiClient.shared().interface(), let l = link(i) else { return nil }
        let name = i.ssid().flatMap { $0.isEmpty ? nil : $0 }
        let seen = (i.cachedScanResults() ?? []).compactMap { n -> AirNet? in
            guard let c = n.wlanChannel, let b = band(c.channelBand), n.rssiValue != 0 else { return nil }
            return AirNet(band: b, channel: c.channelNumber, width: width(c.channelWidth), rssi: n.rssiValue, name: n.ssid.flatMap { $0.isEmpty ? nil : $0 })
        }
        let usable = Set((i.supportedWLANChannels() ?? []).compactMap { c in band(c.channelBand).map { AirChannel(band: $0, number: c.channelNumber) } })
        return AirRead(link: l, name: name, others: Air.others(seen, link: l, name: name), usable: usable)
    }

    private static func band(_ b: CWChannelBand) -> WiFiBand? { switch b { case .band2GHz: .two; case .band5GHz: .five; case .band6GHz: .six; default: nil } }
    private static func width(_ w: CWChannelWidth) -> Int { switch w { case .width40MHz: 40; case .width80MHz: 80; case .width160MHz: 160; default: 20 } }
    private static func kind(_ m: CWPHYMode) -> String? {
        switch m { case .mode11be: "Wi-Fi 7"; case .mode11ax: "Wi-Fi 6"; case .mode11ac: "Wi-Fi 5"; case .mode11n: "Wi-Fi 4"; case .mode11a, .mode11b, .mode11g: "An early Wi-Fi"; default: nil }
    }
}

/// How fast the plugged-in cable runs, and how fast this Mac could.
struct CableSpeed: Codable, Equatable, Sendable {
    var now: Int, can: Int
    /// 100 Mbps on a Mac that can do more is nearly always the cable itself.
    var isSlow: Bool { now <= 100 && can >= 1000 }

    static func read(_ interface: String) -> CableSpeed? { Shell.run("/sbin/ifconfig", ["-m", interface], timeout: 3).flatMap(parse) }
    static func parse(_ text: String) -> CableSpeed? {
        func speed(_ s: Substring) -> Int? {
            guard let r = s.range(of: #"\d+(\.\d+)?G?base"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
            let t = s[r].dropLast(4); return t.last == "G" || t.last == "g" ? Double(t.dropLast()).map { Int($0 * 1000) } : Int(t)
        }
        var now: Int?, can: [Int] = []
        for line in text.split(separator: "\n") {
            let l = line.drop { $0 == " " || $0 == "\t" }
            // "media: autoselect (1000baseT <full-duplex>)", then one "media 100baseTX" for each it supports.
            if l.hasPrefix("media:") { now = l.split(separator: "(").dropFirst().first.flatMap(speed) ?? speed(l) } else if l.hasPrefix("media "), let v = speed(l) { can.append(v) }
        }
        return now.map { CableSpeed(now: $0, can: max($0, can.max() ?? $0)) }
    }
}
