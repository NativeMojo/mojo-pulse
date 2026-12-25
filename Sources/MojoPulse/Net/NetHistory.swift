import AIModel
import Foundation

/// Everything the History view draws, worked out once from the saved numbers.
struct NetHistory: Equatable {
    enum Side: Hashable { case both, down, up; func of(_ b: Bytes) -> UInt64 { switch self { case .both: b.total; case .down: b.rx; case .up: b.tx } } }
    enum Reach: Hashable { case internet, all, local; func has(_ k: NetWay.Kind) -> Bool { switch self { case .internet: k != .local; case .all: true; case .local: k == .local } } }
    /// One app, or every app that has no row of its own. That one has no key.
    struct Lane: Equatable, Identifiable {
        var key: String?, name: String
        var values: [UInt64], total: UInt64, slot: Int?, odd = false, apps = 1
        var id: String { key ?? "more" }
    }
    struct Mark: Equatable { var at: Double, odd: Bool }

    var span: NetSpan, lanes: [Lane] = [], totals: [UInt64] = [], total: UInt64 = 0, marks: [Mark] = []
    /// Before this step Pulse did not keep history per app.
    var from = 0
    /// The whole Mac's traffic from before that, from the older charts.
    var ghost: [UInt64] = []

    /// Colored apps keep their order, so nothing moves when the time changes.
    static func make(_ cells: [NetCell], span: NetSpan, book: NetBook, side: Side = .both, reach: Reach = .internet, ghost: [UInt64] = [], most: Int = 8) -> NetHistory {
        var h = NetHistory(span: span), by: [String: [UInt64]] = [:]
        for c in cells where reach.has(c.kind) { by[c.app, default: Array(repeating: 0, count: span.count)][c.at] += side.of(c.bytes) }
        let sums = by.mapValues { $0.reduce(0, +) }.filter { $0.value > 0 }, events = book.events.filter { $0.at >= span.starts[0] && $0.at < span.finish(span.count - 1) }
        let odd = Set(events.filter(\.needsLook).map(\.app)).filter { sums[$0] != nil }
        func lane(_ k: String) -> Lane { Lane(key: k, name: book.name(k), values: by[k]!, total: sums[k]!, slot: odd.contains(k) ? nil : book.apps[k]?.slot, odd: odd.contains(k)) }
        let busy = sums.keys.sorted { (sums[$1]!, $0) < (sums[$0]!, $1) }
        var rows = busy.filter(odd.contains).prefix(3).map(lane)
        rows += busy.filter { !odd.contains($0) && book.apps[$0]?.slot != nil }.map(lane).sorted { $0.slot! < $1.slot! }
        let rest = busy.filter { k in !rows.contains { $0.key == k } }, room = max(0, most - rows.count)
        rows += rest.prefix(rest.count == room + 1 ? room + 1 : room).map(lane)
        let more = rest.dropFirst(rest.count == room + 1 ? room + 1 : room)
        if !more.isEmpty {
            var v = Array(repeating: UInt64(0), count: span.count); for k in more { for i in v.indices { v[i] += by[k]![i] } }
            rows.append(Lane(key: nil, name: "\(more.count) more apps", values: v, total: v.reduce(0, +), slot: nil, apps: more.count))
        }
        h.lanes = rows; h.totals = (0..<span.count).map { i in rows.reduce(0) { $0 + $1.values[i] } }; h.total = h.totals.reduce(0, +)
        h.marks = events.map { e in let i = span.index(of: e.at) ?? 0; return Mark(at: span.length == .month ? Double(i) + 0.5 : Double(i) + min(1, e.at.timeIntervalSince(span.start(i)) / span.step), odd: e.needsLook) }.sorted { !$0.odd && $1.odd }
        if let s = book.since, s > span.starts[0] { h.from = span.index(of: s) ?? span.count - 1; h.ghost = reach == .local || h.from == 0 ? [] : Array(ghost.prefix(h.from)) }
        return h
    }

    /// What is stacked in the chart, from the bottom: everything gray together,
    /// then the colored apps, then anything unusual.
    var stack: [Lane] {
        let gray = lanes.filter { $0.slot == nil && !$0.odd }; var out: [Lane] = []
        if !gray.isEmpty { out.append(Lane(key: nil, name: "", values: (0..<span.count).map { i in gray.reduce(0) { $0 + $1.values[i] } }, total: gray.reduce(0) { $0 + $1.total }, slot: nil)) }
        return out + lanes.filter { $0.slot != nil }.sorted { $0.slot! > $1.slot! } + lanes.filter(\.odd)
    }

    /// Round numbers up the side: "100 MB", "200 MB". At most four.
    var grid: (top: Double, lines: [Double]) {
        let most = Double(max(totals.max() ?? 0, ghost.max() ?? 0)); guard most > 0 else { return (1_000_000, []) }
        var step = pow(10, floor(log10(most))); for k in [0.2, 0.5, 1, 2] where most / (step * k) <= 4.2 { step *= k; break }
        return (max(most * 1.03, step), stride(from: step, through: most, by: step).map { $0 })
    }

    /// Times along the bottom, in steps from the left. The last one is now.
    func ticks(wide: Bool, calendar c: Calendar = .current) -> [(at: Double, text: String)] {
        let n = span.count; var out: [(Double, String)] = []
        switch span.length {
        case .hour, .day:
            for i in 0..<n { let d = span.start(i), h = c.component(.hour, from: d); if c.component(.minute, from: d) == 0, h % (wide ? 3 : 6) == 0, i > 2, i < n - 9 { out.append((Double(i), Self.hour(d))) } }
            return out + [(Double(n), "Now")]
        case .week:
            for i in 0..<n where c.component(.hour, from: span.start(i)) == 0 && i > 2 && i < n - 12 { out.append((Double(i), span.start(i).formatted(.dateTime.weekday(.abbreviated)))) }
            return out + [(Double(n), "Now")]
        case .month:
            for i in stride(from: n - 1 - 7, through: 0, by: -7).reversed() where wide || (n - 1 - i) % 14 == 0 { out.append((Double(i) + 0.5, NetFacts.day(span.start(i)))) }
            return out + [(Double(n) - 0.5, "Today")]
        }
    }
    static func hour(_ d: Date) -> String { d.formatted(.dateTime.hour()) }

    /// From eleven to seven, when a Mac that is busy is worth a second look.
    func nights(calendar c: Calendar = .current) -> [ClosedRange<Double>] {
        guard span.length == .day else { return [] }; var out: [ClosedRange<Double>] = [], from: Int?
        for i in 0..<span.count { let h = c.component(.hour, from: span.start(i)), night = h >= 23 || h < 7; if night, from == nil { from = i }; if !night, let f = from { out.append(Double(f)...Double(i)); from = nil } }
        if let f = from { out.append(Double(f)...Double(span.count)) }; return out
    }

    /// "3:10 AM to 3:20 AM", "Tue, 3 PM to 4 PM", "Friday, Dec 5"
    func title(_ i: Int) -> String {
        let a = span.start(i), b = span.finish(i)
        switch span.length {
        case .hour, .day: return "\(NetText.clock(a)) to \(NetText.clock(b))"
        case .week: return "\(a.formatted(.dateTime.weekday(.abbreviated))), \(Self.hour(a)) to \(Self.hour(b))"
        case .month: return i == span.count - 1 ? "Today" : "\(a.formatted(.dateTime.weekday(.wide))), \(NetFacts.day(a))"
        }
    }
    /// Who used it at that moment, most first.
    func at(_ i: Int) -> [(lane: Lane, bytes: UInt64)] { lanes.map { ($0, $0.values[i]) }.filter { $0.1 >= 1000 }.sorted { $0.1 > $1.1 } }
    /// Steps drawn as one block in an app's row.
    var perCell: Int { span.length == .day ? 2 : span.length == .week ? 2 : 1 }

    static func smooth(_ v: [Double], from: Int) -> [Double] { v.indices.map { i in i < from ? 0 : (v[max(from, i - 1)] + 2 * v[i] + v[min(v.count - 1, i + 1)]) / 4 } }
}
