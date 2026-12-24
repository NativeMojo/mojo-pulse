import Foundation
import SwiftUI

/// Small helpers shared by the six Network pages: words for dates, spans and
/// speeds, and the work of turning samples into evenly spaced chart points.

/// True while pages are being drawn to files (`--render`). Drawing must never
/// ask an outside service, scan, or read a key, whatever the settings say.
enum PageDrawing {
    #if DEBUG
    static let on = CommandLine.arguments.contains("--render") && !CommandLine.arguments.contains("moving")
    /// Pictures a second in the moving scenes. Films want all of them.
    static let rate = CommandLine.arguments.contains("--film") ? 60.0 : 24
    #else
    static let on = false
    static let rate = 24.0
    #endif
}

enum NetText {
    /// "9:20 AM"
    static func clock(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }

    /// "16 Dec", or "16 Dec 2025" when it was another year.
    static func date(_ d: Date, now: Date = Date()) -> String {
        let f = DateFormatter()
        f.dateFormat = Calendar.current.isDate(d, equalTo: now, toGranularity: .year) ? "d MMM" : "d MMM yyyy"
        return f.string(from: d)
    }

    /// "Today, 9:20 AM", "Yesterday", "16 Dec"; the time is added to all when asked.
    static func when(_ d: Date, now: Date = Date(), alwaysTime: Bool = false) -> String {
        switch dayGap(d, now) {
        case 0: return "Today, \(clock(d))"
        case 1: return alwaysTime ? "Yesterday, \(clock(d))" : "Yesterday"
        default: return alwaysTime ? "\(date(d, now: now)), \(clock(d))" : date(d, now: now)
        }
    }

    /// "today", "yesterday", "on 16 Dec".
    static func day(_ d: Date, now: Date = Date()) -> String { switch dayGap(d, now) { case 0: "today"; case 1: "yesterday"; default: "on \(date(d, now: now))" } }
    /// The same inside a sentence: "today at 9:40 AM", "yesterday at 9:12 AM", "on 16 Dec".
    static func inSentence(_ d: Date, now: Date = Date()) -> String {
        switch dayGap(d, now) {
        case 0: return "today at \(clock(d))"
        case 1: return "yesterday at \(clock(d))"
        default: return "on \(date(d, now: now))"
        }
    }

    private static func dayGap(_ d: Date, _ now: Date) -> Int {
        let c = Calendar.current
        return c.dateComponents([.day], from: c.startOfDay(for: d), to: c.startOfDay(for: now)).day ?? 0
    }

    /// "10 sec", "28 min", "3 hr", "2 days".
    static func span(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded()))
        if s < 60 { return "\(s) sec" }
        if s < 3600 { return "\(Int((Double(s) / 60).rounded(.down))) min" }
        if s < 86_400 {
            let h = s / 3600, m = s % 3600 / 60
            return m == 0 ? "\(h) hr" : "\(h) hr \(m) min"
        }
        let d = s / 86_400
        return d == 1 ? "1 day" : "\(d) days"
    }

    /// Bytes a second as a number and its unit.
    static func rate(_ bytesPerSec: Double) -> (value: String, unit: String) {
        let kb = max(0, bytesPerSec) / 1024
        if kb < 1000 { return (String(format: "%.0f", kb), "KB/s") }
        if kb < 1000 * 1024 { return (String(format: "%.1f", kb / 1024), "MB/s") }
        return (String(format: "%.1f", kb / 1_048_576), "GB/s")
    }
    static func rateText(_ v: Double) -> String { let r = rate(v); return "\(r.value) \(r.unit)" }

    static func ms(_ v: Double) -> String { v > 0 && v < 1 ? "<1" : "\(Int(v.rounded()))" }
    static func percent(_ v: Double) -> String { v < 0.05 ? "0" : v < 9.95 ? String(format: "%.1f", v).replacingOccurrences(of: ".0", with: "") : "\(Int(v.rounded()))" }
    static func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }

    /// "United States, Ireland" or "United States, Ireland and 3 more".
    static func list(_ names: [String], limit: Int = 3) -> String {
        names.count <= limit ? names.joined(separator: ", ") : "\(names.prefix(limit - 1).joined(separator: ", ")) and \(names.count - limit + 1) more"
    }
}

enum NetSlots {
    /// Averages samples into `count` even slots from `from` to `to`, then joins
    /// neighbors no further apart than `join` seconds. Longer silences stay empty.
    static func make(_ samples: [MetricSample], from: Date, to: Date, count: Int, join: TimeInterval) -> [Double?] {
        let span = to.timeIntervalSince(from)
        guard span > 0, count > 1 else { return [] }
        var sums = [Double](repeating: 0, count: count), hits = [Int](repeating: 0, count: count)
        for s in samples {
            let i = Int((s.timestamp.timeIntervalSince(from) / span * Double(count - 1)).rounded())
            if i >= 0, i < count { sums[i] += s.value; hits[i] += 1 }
        }
        var out: [Double?] = zip(sums, hits).map { $1 > 0 ? $0 / Double($1) : nil }
        let reach = max(1, Int((join / span * Double(count - 1)).rounded(.up)))
        var last: Int?
        for i in 0..<count where hits[i] > 0 {
            if let l = last, i - l > 1, i - l <= reach, let a = out[l], let b = out[i] {
                for k in l + 1..<i { out[k] = a + (b - a) * Double(k - l) / Double(i - l) }
            }
            last = i
        }
        return out
    }

    /// A round number a little above the highest point, for the top of a chart.
    static func top(_ highest: Double, atLeast floor: Double) -> Double {
        let want = max(highest * 1.1, floor)
        let step = pow(10, (log10(want)).rounded(.down))
        for m in [1, 1.5, 2, 3, 4, 5, 6, 8, 10] where m * step >= want - 0.0001 { return m * step }
        return want
    }

    /// A round span of time that leaves room to see what came before `outage`.
    static func window(outage: TimeInterval) -> (seconds: TimeInterval, label: String) {
        let steps: [(TimeInterval, String)] = [(300, "5 min ago"), (900, "15 min ago"), (1800, "30 min ago"), (3600, "1 hour ago"), (7200, "2 hours ago"), (6 * 3600, "6 hours ago"), (86_400, "1 day ago"), (7 * 86_400, "7 days ago")]
        return steps.first { $0.0 >= outage * 1.5 } ?? steps[steps.count - 1]
    }
}
