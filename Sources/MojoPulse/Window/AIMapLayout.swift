import AIModel
import AppKit
import SwiftUI

/// The night colors of the AI map. It looks the same in light and dark.
enum AIStage {
    static let mac = PK.hex(0x0b1a26), out = PK.hex(0x050c14), panel = PK.hex(0x13283a), pill = PK.hex(0x223150), chip = PK.hex(0x0f2131), line = PK.hex(0x28506a), bar = PK.hex(0x0c1424)
    static let ink = PK.hex(0xf1f6fd), ink2 = PK.hex(0xb3c6da), idle = PK.hex(0x6d7d9f), dot = PK.hex(0x5d7596), up = PK.hex(0xbf9ef9), down = PK.hex(0x74b6ff), amber = PK.hex(0xffbb83), edge = PK.hex(0x82f6de)
    /// The map as drawn. It is as tall as what it shows.
    static let size = CGSize(width: 912, height: 640), edgeX: CGFloat = 612
    static let cardX: CGFloat = 22, cardW: CGFloat = 190, pillX: CGFloat = 350, pillW: CGFloat = 140, placeX: CGFloat = 716, gutter: CGFloat = 598
}

/// Where everything on the map goes. Worked out from a snapshot by plain
/// functions, so the layout can be tested.
struct AIMapLayout: Equatable {
    struct Node: Equatable, Identifiable {
        enum Kind { case ai, program, chip, model, place, more, coming, ports }
        var id: AIPick, kind: Kind, name: String, note = "", frame: CGRect
        /// `idle`: an AI that is closed, a program that finished, a place nothing goes to now.
        var count = 0, online = 0, idle = false, warn = false
        /// How hard an AI works, 0 to 1. Nothing when it is quiet.
        var level = 0.0
        var y: CGFloat { frame.midY }
    }
    struct Lane: Equatable { var ai: String, frame: CGRect }
    struct Flow: Equatable, Identifiable {
        var id: String, ai: String, program: AIPick?, place: AIPick?, bytes = Bytes(), warn = false
        /// The newest seconds, for the dots.
        var seconds: [Int: Bytes] = [:]
        /// Bytes a second when the map stands still in the past.
        var then: Bytes?
        /// How high a line without a program passes the programs.
        var pass: CGFloat = 0
    }
    var size = AIStage.size, nodes: [Node] = [], lanes: [Lane] = [], flows: [Flow] = []
    /// The places behind "2 more places", busiest first.
    var folded: [String] = []
    var openPort: Int?
    /// Seconds before this one are complete.
    var upTo = 0

    static let maxPrograms = 8, maxPlaces = 8, maxChips = 18
    /// Minutes without any traffic before something leaves the map.
    static let quietAfter = 5
    /// Bytes in one second that are more than keeping a connection open.
    static let least: UInt64 = 2000

    func node(_ p: AIPick) -> Node? { nodes.first { $0.id == p } }
    /// What has to glide when it changes.
    struct Shape: Equatable { var height: CGFloat, frames: [AIPick: CGRect] }
    var shape: Shape { Shape(height: size.height, frames: Dictionary(nodes.map { ($0.id, $0.frame) }) { a, _ in a }) }

    /// It moved something in the minutes before this one, or in it.
    static func used(_ minutes: [Int: Bytes], _ m: Int) -> Bool { minutes.keys.contains { $0 <= m && $0 >= m - quietAfter } }
    /// The programs that are on the map now, by AI.
    static func online(_ s: Snapshot) -> [String: Set<String>] {
        let m = FlowWatcher.minute(s.taken); return Dictionary(grouping: s.lines.filter { used($0.minutes, m) }, by: \.engine).mapValues { Set($0.compactMap(\.via)) }
    }
    /// It moved more than a connection's upkeep in one of the newest seconds.
    static func moves(_ seconds: [Int: Bytes], upTo t: Int) -> Bool { seconds.contains { $0.key < t && $0.key >= t - AIBusy.span && max($0.value.rx, $0.value.tx) >= least } }

    private struct Chip { var id: AIPick, name: String, n: Int }

    /// `minute`: the map as it was then. nil is now.
    static func make(_ s: Snapshot, oddities: [AIOddity] = [], busy: AIBusy = AIBusy(), model: String? = nil, modelMemory: String = "", allowed: Set<Int> = [], lastOnline: [String: Set<String>] = [:], minute: Int? = nil, width: CGFloat = AIStage.size.width) -> AIMapLayout {
        var m = AIMapLayout(); m.upTo = s.upTo
        let k = width / AIStage.size.width, small = width < 700, blind = s.watchedSince == nil, at = minute ?? FlowWatcher.minute(s.taken)
        // Something unusual stays, also when it is over.
        func odd(_ l: Line) -> AIOddity? { oddities.first { $0.ai == l.engine && $0.via == l.via && $0.place == l.place.name } }
        func here(_ l: Line) -> Bool { used(l.minutes, at) || odd(l) != nil }
        func amount(_ l: Line) -> Bytes { minute.map { l.minutes[$0] ?? Bytes() } ?? l.total }
        func text(_ b: Bytes) -> String { minute != nil && b.total == 0 ? "Nothing" : small ? AIFacts.arrows(b) : AIFacts.amounts(b) }

        // Places in use, busiest first. The rest wait behind one mark.
        let byPlace = Dictionary(grouping: s.lines, by: \.place.name)
        let order = byPlace.map { n, l in (n: n, odd: l.contains { odd($0) != nil }, sum: l.reduce(UInt64(0)) { $0 + $1.total.total }, on: l.contains(where: here)) }.sorted { ($0.odd ? 1 : 0, $0.sum, $1.n) > ($1.odd ? 1 : 0, $1.sum, $0.n) }
        let up = Set(order.filter(\.on).prefix(maxPlaces).map(\.n)), rest = order.filter { !up.contains($0.n) }; m.folded = rest.map(\.n)
        func place(_ n: String) -> AIPick { up.contains(n) ? .place(n) : .morePlaces }

        // Who connects to an AI's program right now.
        let coming = s.incoming.first { !$0.thisMac || used($0.minutes, at) }

        // Every AI that is open or was on the network a moment ago gets a lane, always in the same order.
        let rank = Dictionary(uniqueKeysWithValues: Engine.all.enumerated().map { ($1.id, $0) })
        let engines = s.engines.sorted { (rank[$0.id] ?? 99, $0.name) < (rank[$1.id] ?? 99, $1.name) }, open = engines.filter { e in e.running || s.lines.contains { $0.engine == e.id && here($0) } }, resting = engines.filter { e in !open.contains { $0.id == e.id } }
        var y: CGFloat = 32
        for e in open {
            let lines = s.lines(of: e.id).filter(here)
            // Programs that are online or were a moment ago. When connections cannot
            // be read, those that were at the last good reading, or the biggest.
            var weight: [String: UInt64] = [:]; for l in lines { if let v = l.via { weight[v, default: 0] += odd(l) != nil ? Self.first : l.total.total + 1 } }
            if let c = coming, c.engine == e.id, let v = c.via, e.programs[v] != nil { weight[v, default: 0] += Self.first }
            if blind { let was = lastOnline.isEmpty ? nil : lastOnline[e.id] ?? []; for (p, n) in e.programs.filter({ was?.contains($0.key) != false }).sorted(by: { ($0.value, $1.key) > ($1.value, $0.key) }).prefix(was == nil ? 4 : .max) { weight[p] = UInt64(n) } }
            let top = weight.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map(\.key), fits = top.count <= maxPrograms, pills = (fits ? top : Array(top.prefix(maxPrograms - 1))).sorted(), over = fits ? [] : Array(top.dropFirst(maxPrograms - 1))
            func pill(_ v: String) -> AIPick? { pills.contains(v) ? .program(e.id, v) : over.contains(v) ? .rest(e.id) : nil }

            // One line for each AI, program and place.
            var flows: [String: Flow] = [:]
            for l in lines {
                let via = l.via.flatMap(pill), to = place(l.place.name), key = "\(e.id)|\(via.map { "\($0)" } ?? "")|\(to)", b = amount(l)
                var f = flows[key] ?? Flow(id: key, ai: e.id, program: via, place: to)
                f.bytes.add(b); f.warn = f.warn || odd(l) != nil
                if minute != nil { f.then = Bytes(rx: f.bytes.rx / 60, tx: f.bytes.tx / 60) } else { for (t, x) in l.seconds { f.seconds[t, default: Bytes()].add(x) } }
                flows[key] = f
            }
            let mine = flows.values.sorted { ($0.bytes.total, $1.id) > ($1.bytes.total, $0.id) }, direct = mine.count { $0.program == nil }, local = e.running && e.id == "ollama" && model != nil
            let n = pills.count + (over.isEmpty ? 0 : 1) + (local ? 1 : 0), first = n > 0 ? 20 : max(20, 35 - CGFloat(max(0, direct - 1)) * 7)

            // Chips: programs that stayed on this Mac.
            var chips = e.programs.filter { weight[$0.key] == nil }.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map { Chip(id: .program(e.id, $0.key), name: $0.key, n: $0.value) }
            let helpers = e.list.filter(\.helper).count; if helpers > 0 { chips.append(Chip(id: .helpers(e.id), name: AIProcessList.helpers, n: helpers)) }
            let most = small ? 2 : maxChips
            if chips.count > most { let left = chips[(most - 1)...].reduce(0) { $0 + $1.n }; chips = Array(chips.prefix(most - 1)) + [Chip(id: .others(e.id), name: "\(left) more", n: 0)] }
            // They fill the lane when no line needs the room beside them.
            let left = AIStage.cardX * k, room = (n > 0 || CGFloat(direct) * 14 + first > 68 ? 212 : 550) * k; var cx: CGFloat = 0, cy = y + 68
            for c in chips {
                let w = min(room, ceil(wide(c.name, 12) + (c.n > 0 ? wide(" \(c.n)", 12, .semibold) : 0)) + 18)
                if cx > 0, cx + w > room { cx = 0; cy += 28 }
                m.nodes.append(Node(id: c.id, kind: .chip, name: c.name, frame: CGRect(x: left + cx, y: cy, width: w, height: 23), count: c.n)); cx += w + 5
            }
            var low = max(y + 70, chips.isEmpty ? 0 : cy + 33)
            if direct > 0 { low = max(low, y + first + CGFloat(direct - 1) * 14 + 20) }

            let works = minute.map { busy.was(e.id, s.lines(of: e.id), in: $0) } ?? busy.contains(e.id), count = "\(e.processes) \(e.processes == 1 ? "process" : "processes")"
            let note = minute != nil && (e.running || works) ? works ? "Was busy" : "Was quiet" : !e.running ? "Not running" : small ? works ? "Busy" : "Quiet" : "\(works ? "Busy" : "Quiet") · \(count)"
            m.nodes.append(Node(id: .ai(e.id), kind: .ai, name: e.name, note: note, frame: CGRect(x: left, y: y + 10, width: AIStage.cardW * k, height: 50), count: e.processes, idle: !e.running && !works, warn: false, level: works ? minute == nil ? busy.level[e.id] ?? 0 : 0.8 : 0))

            var py = y + (direct > 0 ? first + CGFloat(direct - 1) * 14 + 16 : 15)
            func box() -> CGRect { defer { py += 46 }; return CGRect(x: AIStage.pillX * k, y: py, width: AIStage.pillW * k, height: 40) }
            for p in pills.map(Optional.some) + (over.isEmpty ? [] : [nil]) {
                let mine = lines.filter { l in l.via.map { p == nil ? over.contains($0) : $0 == p } ?? false }, running = p.map { e.programs[$0] ?? 0 } ?? over.reduce(0) { $0 + (e.programs[$1] ?? 0) }
                let online = Set(mine.flatMap(\.contacts).filter { $0.open > 0 }.compactMap(\.process)).count, port = mine.isEmpty && p != nil && coming?.engine == e.id && coming?.via == p ? coming?.port : nil
                m.nodes.append(Node(id: p.map { .program(e.id, $0) } ?? .rest(e.id), kind: .program, name: p ?? "\(over.count) more", note: port.map { "port \($0)" } ?? (running == 0 ? "finished" : "\(running) running"), frame: box(), count: running, online: min(running, online), idle: running == 0, warn: mine.contains { odd($0) != nil }))
            }
            if local, let model {
                m.nodes.append(Node(id: .model, kind: .model, name: small ? model : "\(model) model", note: modelMemory.isEmpty ? "" : small ? modelMemory : "\(modelMemory) memory", frame: box(), level: works ? 1 : 0))
                m.flows.append(Flow(id: "model", ai: e.id, program: .model, place: nil))
            }
            if n > 0 { low = max(low, py + 4) }
            m.lanes.append(Lane(ai: e.id, frame: CGRect(x: 12 * k, y: y, width: 572 * k, height: low - y)))
            // Lines without a program pass above the programs. Which one goes where is known once the places are.
            var i = 0; m.flows += mine.map { var f = $0; if f.program == nil { f.pass = y + first + CGFloat(i) * 14; i += 1 }; return f }
            y = low + 10
        }
        let across = small ? 1 : 3, wide = (small ? 292 : 184) * k, tall: CGFloat = small ? 40 : 42
        for (i, e) in resting.enumerated() { m.nodes.append(Node(id: .ai(e.id), kind: .ai, name: e.name, note: "Not running", frame: CGRect(x: AIStage.cardX * k + CGFloat(i % across) * (wide + 6), y: y + CGFloat(i / across) * tall, width: wide, height: 34), idle: true)) }
        if !resting.isEmpty { y += CGFloat((resting.count + across - 1) / across) * tall + 4 }

        // Another program that uses an AI's program is named below everything
        // here. Its line runs down the side, clear of the lanes.
        if let c = coming {
            let who = AIFacts.peer(c.from), open = s.ports.contains { $0.port == c.port && !$0.thisMacOnly }, all = s.incoming.filter { $0.engine == c.engine && $0.via == c.via && (open ? $0.port == c.port : $0.thisMac == c.thisMac) }, same = Set(all.map { AIFacts.peer($0.from) })
            m.nodes.append(Node(id: .coming, kind: .coming, name: same.count > 1 ? "\(who) and \(same.count - 1) more" : "\(who), coming in", note: open ? "\(same.count > 1 ? "coming in " : "")to port \(c.port)" : c.thisMac ? "from this Mac only" : "from your network", frame: CGRect(x: AIStage.gutter * k - 216, y: y + 2, width: 214, height: 34), warn: !c.thisMac))
            var f = Flow(id: "coming", ai: c.engine, program: c.via.flatMap { v in m.nodes.first { $0.id == .program(c.engine, v) && $0.kind == .program }?.id }, place: nil, warn: !c.thisMac)
            for x in all { if let minute { f.bytes.add(x.minutes[minute] ?? Bytes()) } else { for (t, b) in x.seconds { f.seconds[t, default: Bytes()].add(b) } } }
            if minute != nil { f.then = Bytes(rx: f.bytes.rx / 60, tx: f.bytes.tx / 60) }
            m.flows.append(f); y += 44
        }

        // Places sit beside what uses them, so lines cross less.
        let want = up.map { n -> (String, CGFloat) in
            let from = m.flows.filter { $0.place == .place(n) }.map { f in f.program.flatMap { p in m.nodes.first { $0.id == p }?.y } ?? f.pass }; return (n, from.reduce(0, +) / CGFloat(max(1, from.count)))
        }
        var last: CGFloat?
        func spot(_ y: CGFloat) -> CGRect { CGRect(x: AIStage.placeX * k - 7, y: y - 19, width: width - AIStage.placeX * k + 1, height: 38) }
        for (n, py) in spread(want, gap: 56, low: 52, high: .infinity) {
            let mine = byPlace[n] ?? [], strange = mine.compactMap(odd), b = mine.reduce(Bytes()) { $0 + amount($1) }, sent = AIFacts.amount(max(b.tx, strange.map(\.sent).max() ?? 0))
            let quiet = minute != nil ? b.total == 0 : !moves(sum(mine), upTo: s.upTo)
            m.nodes.append(Node(id: .place(n), kind: .place, name: n, note: strange.isEmpty ? text(b) : small ? "\(sent), new" : "\(sent) out, new address", frame: spot(py), idle: quiet, warn: !strange.isEmpty)); last = max(last ?? 0, py)
        }
        if !rest.isEmpty {
            let b = rest.flatMap { byPlace[$0.n]! }.reduce(Bytes()) { $0 + amount($1) }, quiet = rest.allSatisfy { !$0.on }, room = y + 2 - 62, py = last.map { $0 + min(88, max(56, room - $0)) } ?? 52
            m.nodes.append(Node(id: .morePlaces, kind: .more, name: "\(rest.count) \(last == nil ? "" : "more ")\(rest.count == 1 ? "place" : "places")", note: quiet && minute == nil ? "Not in use now" : text(b), frame: spot(py), idle: quiet)); last = py
        }
        m.size = CGSize(width: width, height: max(176, y + 2, (last ?? 0) + 70))
        for l in m.lanes {
            let mine = m.flows.indices.filter { m.flows[$0].ai == l.ai && m.flows[$0].program == nil && m.flows[$0].place != nil }, ys = mine.map { m.flows[$0].pass }.sorted()
            for (i, y) in zip(mine.sorted { a, b in (m.flows[a].place.flatMap(m.node)?.y ?? 0, m.flows[a].id) < (m.flows[b].place.flatMap(m.node)?.y ?? 0, m.flows[b].id) }, ys) { m.flows[i].pass = y }
        }

        let port = s.ports.filter { !$0.thisMacOnly }.min { (allowed.contains($0.port) ? 1 : 0, $0.port) < (allowed.contains($1.port) ? 1 : 0, $1.port) }; m.openPort = port?.port
        if !blind { m.nodes.append(Node(id: .ports, kind: .ports, name: port.map { "Port \($0.port) is open" } ?? (small ? "Closed to outside" : "Closed to the outside"), frame: CGRect(x: AIStage.placeX * k - 7, y: m.size.height - 34, width: width - AIStage.placeX * k + 1, height: 24), warn: port.map { !allowed.contains($0.port) } ?? false)) }
        return m
    }

    private static func sum(_ lines: [Line]) -> [Int: Bytes] { lines.reduce(into: [:]) { o, l in for (t, b) in l.seconds { o[t, default: Bytes()].add(b) } } }
    private static func wide(_ s: String, _ size: CGFloat, _ w: NSFont.Weight = .regular) -> CGFloat { (s as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: w)]).width }

    /// Weighs more than any amount of traffic, and still adds up safely when a
    /// program has thousands of unusual places at once.
    private static let first: UInt64 = 1 << 50

    /// Keeps items near where they want to be, at least `gap` apart.
    static func spread(_ items: [(String, CGFloat)], gap: CGFloat, low: CGFloat, high: CGFloat) -> [(String, CGFloat)] {
        var out = items.sorted { ($0.1, $0.0) < ($1.1, $1.0) }; guard !out.isEmpty else { return [] }
        let g = min(gap, max(0, high - low) / CGFloat(max(1, out.count - 1)))
        out[0].1 = max(low, out[0].1); for i in 1..<max(1, out.count) { out[i].1 = max(out[i].1, out[i - 1].1 + g) }
        out[out.count - 1].1 = max(low, min(high, out[out.count - 1].1)); for i in stride(from: out.count - 2, through: 0, by: -1) { out[i].1 = min(out[i].1, out[i + 1].1 - g) }
        return out
    }

    // MARK: What belongs together

    /// What stays lit when something is picked.
    func related(_ pick: AIPick) -> (nodes: Set<AIPick>, flows: Set<String>) {
        var on: Set<AIPick> = [pick], lines: Set<String> = []
        func add(_ f: Flow) { lines.insert(f.id); on.insert(.ai(f.ai)); if let p = f.program { on.insert(p) }; if let p = f.place { on.insert(p) }; if f.id == "coming" { on.insert(.coming) } }
        switch pick {
        case .ai(let id):
            if let lane = lanes.first(where: { $0.ai == id }) { for n in nodes where lane.frame.contains(n.frame) { on.insert(n.id) } }
            flows.filter { $0.ai == id }.forEach(add)
        case .program(let id, _), .helpers(let id), .rest(let id), .others(let id): on.insert(.ai(id)); flows.filter { $0.program == pick }.forEach(add)
        case .place, .morePlaces: flows.filter { $0.place == pick }.forEach(add)
        case .model: flows.filter { $0.id == "model" }.forEach(add)
        case .coming, .ports: flows.filter { $0.id == "coming" }.forEach(add)
        }
        return (on, lines)
    }
}
