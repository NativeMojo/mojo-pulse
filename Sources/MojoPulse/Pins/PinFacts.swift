import AIModel
import CoreGraphics
import Foundation

/// The two things that can be pinned to the screen.
enum PinKind: String, CaseIterable, Codable, Sendable {
    case processes, network
    var title: String { self == .processes ? "Top processes" : "Top network" }
}

/// How one is pinned, kept from one start to the next.
struct PinState: Codable, Equatable, Sendable {
    var on = false, strip = false, seeThrough = false, overFullScreen = true
    var spot: PinSpot?
}

/// A place on a screen, counted from the nearest corner, so it is still right
/// when the screen has another size and when the widget grows.
struct PinSpot: Codable, Equatable, Sendable {
    var screen = "", right = true, bottom = false, x = 24.0, y = 24.0
    static let gap: CGFloat = 4

    /// `free` is the part of the screen without the menu bar and the Dock.
    init(screen: String = "", right: Bool = true, bottom: Bool = false, x: Double = 24, y: Double = 24) { self.screen = screen; self.right = right; self.bottom = bottom; self.x = x; self.y = y }
    init(_ f: CGRect, on free: CGRect, screen: String) {
        self.screen = screen; right = f.midX > free.midX; bottom = f.midY < free.midY
        x = right ? free.maxX - f.maxX : f.minX - free.minX; y = bottom ? f.minY - free.minY : free.maxY - f.maxY
    }
    /// Never past an edge.
    func frame(_ size: CGSize, on free: CGRect) -> CGRect {
        let left = right ? free.maxX - x - size.width : free.minX + x, low = bottom ? free.minY + y : free.maxY - y - size.height
        return CGRect(x: max(free.minX + Self.gap, min(left, free.maxX - size.width - Self.gap)), y: max(free.minY + Self.gap, min(low, free.maxY - size.height - Self.gap)), width: size.width, height: size.height)
    }
}

/// Who uses the network most, ready to draw.
struct NetPinFacts: Equatable, Sendable {
    struct Row: Equatable, Sendable, Identifiable { var id: String, name: String, slot: Int?, down: UInt64, up: UInt64, odd = false; var total: UInt64 { down + up } }
    enum Trouble: Equatable, Sendable {
        /// Something Pulse warns about already: a lot sent to a server nobody knows.
        case odd(app: String, name: String, rate: UInt64, place: String)
        case offline(since: Date?, link: String)
    }
    var rows: [Row] = [], down: UInt64 = 0, up: UInt64 = 0, trouble: Trouble?
    var stopped: Bool { if case .offline = trouble { true } else { false } }

    /// The busiest five. One that is shown keeps its row until another is clearly
    /// busier. `recent` fills up the list when little is going on.
    static func make(now: [NetUse], recent: [NetUse], before: [String], name: (String) -> String, odd: (String) -> NetEvent?, place: (String) -> NetPlace, offline: Trouble?) -> NetPinFacts {
        var by: [String: Row] = [:]
        func add(_ all: [NetUse], count: Bool) {
            for u in all where u.way.kind != .local && !place(u.remote).local {
                var r = by[u.app] ?? Row(id: u.app, name: name(u.app), slot: nil, down: 0, up: 0)
                if count { r.down += u.bytes.rx; r.up += u.bytes.tx }; by[u.app] = r
            }
        }
        add(now, count: true)
        var f = NetPinFacts(down: by.values.reduce(0) { $0 + $1.down }, up: by.values.reduce(0) { $0 + $1.up })
        add(recent, count: false)
        // Only an app that is still sending. An old warning is on the Alerts page.
        let wrong = by.values.filter { $0.up > 0 }.sorted { ($0.up, $1.id) > ($1.up, $0.id) }.first { odd($0.id) != nil }
        if let w = wrong, let e = odd(w.id) {
            by[w.id]?.odd = true
            let rate = now.filter { $0.app == w.id && $0.remote == e.remote }.reduce(UInt64(0)) { $0 + $1.bytes.tx }, p = place(e.remote)
            f.trouble = .odd(app: w.id, name: w.name, rate: rate > 0 ? rate : w.up, place: [p.city, p.country].compactMap { $0 }.joined(separator: ", ").ifEmpty(e.remote))
        }
        if let offline { f.trouble = offline }
        func score(_ r: Row) -> Double { Double(r.total) * (before.contains(r.id) ? 1.15 : 1) + (before.contains(r.id) ? 2000 : 0) + (r.odd ? 1e15 : 0) }
        let five = by.values.map { ($0, score($0)) }.sorted { ($0.1, $1.0.id) > ($1.1, $0.0.id) }.prefix(5).map(\.0)
        var list = before.compactMap { id in five.first { $0.id == id } }
        for r in five where !list.contains(where: { $0.id == r.id }) { list.insert(r, at: list.firstIndex { $0.total < r.total } ?? list.count) }
        for _ in list.indices { for i in list.indices.dropLast() where Double(list[i + 1].total) > Double(list[i].total) * 1.15 + 3000 { list.swapAt(i, i + 1) } }
        if let i = list.firstIndex(where: \.odd), i > 0 { list.insert(list.remove(at: i), at: 0) }
        f.rows = list; return f
    }
}
extension String { fileprivate func ifEmpty(_ o: String) -> String { isEmpty ? o : self } }
