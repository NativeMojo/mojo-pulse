import AIModel
import CoreGraphics
import Foundation

/// Something on the network view that can be clicked.
enum NetPick: Hashable, Sendable { case app(String), place(String), way(NetWay), moreApps, morePlaces }

/// Keeps every app and place in its row while others come and go.
final class NetOrder {
    private var apps: [String] = [], places: [String] = []
    func rows(_ keys: [String], places p: Bool) -> [String] {
        let new = keys.filter { !(p ? places : apps).contains($0) }
        if p { places += new; if places.count > 400 { places = places.filter(keys.contains) } } else { apps += new; if apps.count > 400 { apps = apps.filter(keys.contains) } }
        let at = Dictionary(uniqueKeysWithValues: (p ? places : apps).enumerated().map { ($1, $0) }); return keys.sorted { at[$0]! < at[$1]! }
    }
}

/// Where everything in the Live view goes. Plain functions, so it can be tested.
struct NetFlow: Equatable {
    struct Node: Equatable, Identifiable { var id: NetPick, name: String, sub = "", bytes = Bytes(), y: CGFloat = 0, on = true, odd = false }
    struct Gate: Equatable, Identifiable { var way: NetWay, sub: String, y: CGFloat = 0, half: CGFloat = 30; var id: NetPick { .way(way) }; var name: String { way.name } }
    /// One app reaching one place through one way out. Bytes a second.
    struct Stream: Equatable { var app: NetPick, way: NetWay, place: NetPick, bytes = Bytes(), y1: CGFloat = 0, gy: CGFloat = 0, y2: CGFloat = 0, odd = false }
    var apps: [Node] = [], places: [Node] = [], gates: [Gate] = [], streams: [Stream] = []
    /// Behind "9 more apps" and "12 more places", busiest first.
    var foldedApps: [String] = [], foldedPlaces: [String] = []
    var size = NetFlow.full

    static let full = CGSize(width: 912, height: 628), rows = 9, mostStreams = 44
    /// Across: the cards on the left, the wall, and the cards on the right.
    struct Across: Equatable { var left: CGFloat, card: CGFloat, wall: CGFloat, right: CGFloat }
    static func across(_ w: CGFloat) -> Across { w < 800 ? Across(left: 14 / 642 * w, card: 174 / 642 * w, wall: w / 2, right: 454 / 642 * w) : Across(left: 20 / 912 * w, card: 192 / 912 * w, wall: w / 2, right: 700 / 912 * w) }
    var across: Across { Self.across(size.width) }

    /// `now`: bytes a second. `around`: everything in the time around it, which
    /// decides who has a row, so rows stay put while things start and stop.
    /// `busy`: who counts as talking right now.
    /// Nothing is talking. The ways out are still there.
    static func idle(_ ways: Set<NetWay>, width: CGFloat = 912) -> NetFlow {
        var f = NetFlow(); f.size.width = width
        let out = ways.filter { $0.kind == .direct }.sorted { ($0.name == "Ethernet" ? 1 : 0, $0.name) < ($1.name == "Ethernet" ? 1 : 0, $1.name) }
        let all = Array(ways.filter { $0.kind == .vpn }.sorted { $0.name < $1.name }.prefix(1)) + out.prefix(1) + [NetWay(kind: .local, name: "Local network")]
        f.gates = all.map { w in Gate(way: w, sub: w.kind == .direct ? "Connected" : "Not in use", y: w.kind == .vpn ? 121 : w.kind == .direct ? 332 : 572, half: w.kind == .vpn ? 46 : w.kind == .direct ? 92 : 30) }; return f
    }

    static func make(now: [NetUse], around: [NetUse], busy: [NetUse], book: NetBook, odd: Set<String> = [], oddPlaces: Set<String> = [], order: NetOrder, width: CGFloat = 912) -> NetFlow {
        var f = NetFlow(); f.size.width = width
        func place(_ u: NetUse) -> String { book.place(u.remote).name }
        struct Sum { var bytes = Bytes(), ways: [NetWay.Kind: UInt64] = [:], busy = false }
        var apps: [String: Sum] = [:], places: [String: Sum] = [:]
        for u in around { apps[u.app, default: Sum()].bytes.add(u.bytes); apps[u.app]!.ways[u.way.kind, default: 0] += u.bytes.total + 1; let p = place(u); places[p, default: Sum()].bytes.add(u.bytes); places[p]!.ways[u.way.kind, default: 0] += u.bytes.total + 1 }
        for u in busy { apps[u.app]?.busy = true; places[place(u)]?.busy = true }

        // Busy ones come first when there is not room for all.
        func choose(_ all: [String: Sum], places p: Bool) -> (top: [String], more: [String], low: [String]) {
            let strange = p ? oddPlaces : odd
            func ranked(_ x: [String: Sum]) -> [String] { x.sorted { a, b in let ao = strange.contains(a.key), bo = strange.contains(b.key); return ao != bo ? ao : a.value.busy != b.value.busy ? a.value.busy : a.value.bytes.total != b.value.bytes.total ? a.value.bytes.total > b.value.bytes.total : a.key < b.key }.map(\.key) }
            let low = ranked(all.filter { $0.value.ways.keys.allSatisfy { $0 == .local } }), top = ranked(all.filter { !$0.value.ways.keys.allSatisfy { $0 == .local } })
            let lowRoom = min(low.count, top.count <= rows - 3 ? max(1, min(3, rows - 1 - top.count)) : 1); var room = rows - lowRoom
            let folds = top.count > room || low.count > lowRoom; if folds { room -= 1 }
            let shown = Array(top.prefix(room)), lows = Array(low.prefix(lowRoom)), sorted = order.rows(shown, places: p)
            func first(_ k: String) -> Bool { let w = all[k]!.ways; return (w[.vpn] ?? 0) > (p ? 0 : w[.direct] ?? 0) }
            return (sorted.filter(first) + sorted.filter { !first($0) }, Array(top.dropFirst(room)) + low.dropFirst(lowRoom), order.rows(lows, places: p))
        }
        let a = choose(apps, places: false), p = choose(places, places: true); f.foldedApps = a.more; f.foldedPlaces = p.more
        let moreApps = Set(a.more), morePlaces = Set(p.more)
        func appPick(_ k: String) -> NetPick { moreApps.contains(k) ? .moreApps : .app(k) }
        func placePick(_ k: String) -> NetPick { morePlaces.contains(k) ? .morePlaces : .place(k) }

        var rate: [NetPick: Bytes] = [:], going: Set<NetPick> = []
        for u in now { rate[appPick(u.app), default: Bytes()].add(u.bytes); rate[placePick(place(u)), default: Bytes()].add(u.bytes) }
        for u in busy { going.insert(appPick(u.app)); going.insert(placePick(place(u))) }
        f.apps = a.top.map { Node(id: .app($0), name: book.name($0)) } + (a.more.isEmpty ? [] : [Node(id: .moreApps, name: "\(a.more.count) more \(a.more.count == 1 ? "app" : "apps")")]) + a.low.map { Node(id: .app($0), name: book.name($0)) }
        func whereIs(_ k: String) -> String { let ip = around.filter { place($0) == k }.max { $0.bytes.total < $1.bytes.total }?.remote ?? k, q = book.place(ip); let w = NetFacts.whereIs(q); return !q.local && q.name == ip && q.sure == .unknown && q.checked ? "New, nothing known" : w.isEmpty ? (ip.isEmpty ? "macOS does not say which" : q.name == ip ? "Place unknown" : "") : w }
        f.places = p.top.map { Node(id: .place($0), name: $0, sub: whereIs($0)) } + (p.more.isEmpty ? [] : [Node(id: .morePlaces, name: "\(p.more.count) more \(p.more.count == 1 ? "place" : "places")", sub: "Small amounts")]) + p.low.map { Node(id: .place($0), name: $0, sub: whereIs($0)) }
        for i in f.apps.indices { let id = f.apps[i].id; f.apps[i].bytes = rate[id] ?? Bytes(); f.apps[i].on = going.contains(id); if case .app(let k) = id { f.apps[i].odd = odd.contains(k) } }
        for i in f.places.indices { let id = f.places[i].id; f.places[i].bytes = rate[id] ?? Bytes(); f.places[i].on = going.contains(id); if case .place(let k) = id { f.places[i].odd = oddPlaces.contains(k) } }
        setRows(&f.apps, low: a.low.count); setRows(&f.places, low: p.low.count)

        // The lines, and the ways out they pass through.
        struct Key: Hashable { let a: NetPick, w: NetWay, p: NetPick }
        var lines: [Key: Bytes] = [:]; for u in busy { lines[Key(a: appPick(u.app), w: u.way, p: placePick(place(u)))] = Bytes() }
        for u in now where u.bytes.total > 0 { lines[Key(a: appPick(u.app), w: u.way, p: placePick(place(u))), default: Bytes()].add(u.bytes) }
        let ay = Dictionary(uniqueKeysWithValues: f.apps.map { ($0.id, $0.y) }), py = Dictionary(uniqueKeysWithValues: f.places.map { ($0.id, $0.y) })
        func isOdd(_ k: Key) -> Bool { if case .app(let a) = k.a, odd.contains(a) { return true }; return false }
        f.streams = lines.sorted { ($1.value.total, "\($0.key)") < ($0.value.total, "\($1.key)") }.prefix(mostStreams).compactMap { k, b in ay[k.a].flatMap { y1 in py[k.p].map { Stream(app: k.a, way: k.w, place: k.p, bytes: b, y1: y1, y2: $0, odd: isOdd(k)) } } }
        let ways = Set(around.map(\.way)).sorted { ($0.kind.rawValue, $0.name) < ($1.kind.rawValue, $1.name) }
        f.gates = ways.map { w in
            let n = Set(busy.filter { $0.way == w }.map(\.app)).count, mine = f.streams.filter { $0.way == w }, rows = mine.isEmpty ? around.filter { $0.way == w }.compactMap { ay[appPick($0.app)] } : mine.map { ($0.y1 + $0.y2) / 2 }
            return Gate(way: w, sub: w.kind == .local ? "Never leaves this network" : n == 0 ? "Not in use" : NetText.count(n, "app", "apps"), y: rows.isEmpty ? full.height / 2 : rows.reduce(0, +) / CGFloat(rows.count), half: min(92, 22 + 9 * CGFloat(max(1, mine.count))))
        }
        space(&f.gates); f.spread(); return f
    }

    private static func setRows(_ n: inout [Node], low: Int) {
        guard !n.isEmpty else { return }
        let split = low > 0 && low < n.count, gap: CGFloat = split ? 20 : 0, step = n.count < 2 ? 0 : min(62, (476 - gap) / CGFloat(n.count - 1)), top = 96 + (476 - gap - step * CGFloat(n.count - 1)) / 2
        for i in n.indices { n[i].y = (top + step * CGFloat(i) + (split && i >= n.count - low ? gap : 0)).rounded() }
    }

    /// Every ring needs room for its name above it.
    static let label: CGFloat = 54
    static func space(_ g: inout [Gate]) {
        guard !g.isEmpty else { return }
        let room = full.height - 12 - (label + 8) * CGFloat(g.count), want = g.reduce(0) { $0 + $1.half * 2 }
        if want > room { for i in g.indices { g[i].half = max(16, g[i].half * room / want) } }
        var from: CGFloat = 6; for i in g.indices { g[i].y = max(g[i].y, from + label + g[i].half); from = g[i].y + g[i].half + 8 }
        var to = full.height - 6; for i in g.indices.reversed() { g[i].y = min(g[i].y, to - g[i].half); to = g[i].y - g[i].half - label - 8 }
        for i in g.indices { g[i].y = g[i].y.rounded() }
    }

    /// Lines that share a card or a ring sit beside each other, not on top.
    private mutating func spread() {
        // Never in the order of how busy they are: they would swap at every reading.
        for g in gates {
            let m = streams.indices.filter { streams[$0].way == g.way }.sorted { let a = streams[$0], b = streams[$1]; return (a.y1 + a.y2, a.y1) < (b.y1 + b.y2, b.y1) }, span = (g.half - 6.5) * 1.55
            for (i, s) in m.enumerated() { streams[s].gy = g.y + (m.count > 1 ? (CGFloat(i) - CGFloat(m.count - 1) / 2) * min(26, span / CGFloat(m.count - 1)) : 0) }
        }
        func fan(_ path: WritableKeyPath<Stream, CGFloat>) {
            for (y, m) in Dictionary(grouping: streams.indices, by: { streams[$0][keyPath: path] }) where m.count > 1 {
                let gap: CGFloat = m.count == 2 ? 18 : min(13, 38 / CGFloat(m.count - 1))
                for (i, s) in m.sorted(by: { (streams[$0].gy, streams[$0].way.name) < (streams[$1].gy, streams[$1].way.name) }).enumerated() { streams[s][keyPath: path] = y + (CGFloat(i) - CGFloat(m.count - 1) / 2) * gap }
            }
        }
        fan(\.y1); fan(\.y2)
    }

    /// Everything that belongs with what was clicked.
    func related(_ p: NetPick) -> Set<NetPick> {
        var out: Set<NetPick> = [p]
        for s in streams where s.app == p || s.place == p || .way(s.way) == p { out.formUnion([s.app, s.place, .way(s.way)]) }
        return out
    }
    func contains(_ s: Stream, _ p: NetPick?) -> Bool { guard let p else { return true }; return s.app == p || s.place == p || .way(s.way) == p }
    static func lane(_ v: UInt64) -> CGFloat { v > 0 ? min(13, 1.1 + log2(1 + CGFloat(v) / 3000) * 1.12) : 0 }
}
