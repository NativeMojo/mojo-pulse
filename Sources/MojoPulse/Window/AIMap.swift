import AIModel
import AppKit
import SwiftUI

/// The night colors of the AI map. It looks the same in light and dark.
enum AIStage {
    static let mac = PK.hex(0x0b1a26), out = PK.hex(0x050c14), panel = PK.hex(0x13283a), pill = PK.hex(0x223150), chip = PK.hex(0x0f2131), line = PK.hex(0x28506a), bar = PK.hex(0x0c1424)
    static let ink = PK.hex(0xf1f6fd), ink2 = PK.hex(0xb3c6da), idle = PK.hex(0x6d7d9f), dot = PK.hex(0x5d7596), up = PK.hex(0xbf9ef9), down = PK.hex(0x74b6ff), amber = PK.hex(0xffbb83), edge = PK.hex(0x82f6de)
    /// The map as drawn. It gets taller when there is more to show.
    static let size = CGSize(width: 912, height: 640), edgeX: CGFloat = 612
    static let cardX: CGFloat = 22, cardW: CGFloat = 190, pillX: CGFloat = 350, pillW: CGFloat = 140, placeX: CGFloat = 716, chipsW: CGFloat = 200
}

/// Where everything on the map goes. Worked out from a snapshot by plain
/// functions, so the layout can be tested.
struct AIMapLayout: Equatable {
    struct Node: Equatable, Identifiable {
        enum Kind { case ai, program, chip, model, place, more, coming, ports }
        var id: AIPick, kind: Kind, name: String, note = "", frame: CGRect
        var count = 0, online = 0, idle = false, warn = false
        var y: CGFloat { frame.midY }
    }
    struct Lane: Equatable { var ai: String, frame: CGRect }
    struct Flow: Equatable, Identifiable {
        var id: String, ai: String, program: AIPick?, place: AIPick?, bytes = Bytes(), minutes: Set<Int> = [], warn = false
        /// How high a line without a program passes the programs.
        var pass: CGFloat = 0
    }
    var size = AIStage.size, nodes: [Node] = [], lanes: [Lane] = [], flows: [Flow] = []
    /// The places behind "2 more places", busiest first.
    var folded: [String] = []
    var openPort: Int?

    static let maxPrograms = 8, maxPlaces = 8, maxChips = 18, quietAfter = 10

    func node(_ p: AIPick) -> Node? { nodes.first { $0.id == p } }

    static func make(_ s: Snapshot, oddities: [AIOddity] = [], model: String? = nil, modelNote: String = "", allowed: Set<Int> = [], lastOnline: [String: Set<String>] = [:], width: CGFloat = AIStage.size.width) -> AIMapLayout {
        var m = AIMapLayout(); let k = width / AIStage.size.width, now = FlowWatcher.minute(s.taken), blind = s.watchedSince == nil
        func odd(_ l: Line) -> Bool { oddities.contains { $0.ai == l.engine && $0.via == l.via && $0.place == l.place.name } }

        // Places in use, busiest first. The rest wait behind one mark.
        let byPlace = Dictionary(grouping: s.lines, by: \.place.name)
        let order = byPlace.map { n, l in (n: n, odd: l.contains(where: odd), sum: l.reduce(UInt64(0)) { $0 + $1.total.total }, on: l.contains { $0.open > 0 || ($0.minutes.keys.max() ?? 0) >= now - quietAfter }) }.sorted { ($0.odd ? 1 : 0, $0.sum, $1.n) > ($1.odd ? 1 : 0, $1.sum, $0.n) }
        var shown = Array(order.filter { $0.on || $0.odd }.prefix(maxPlaces)); if shown.count < 3 { shown += order.filter { !$0.on && !$0.odd }.prefix(3 - shown.count) }
        let up = Set(shown.map(\.n)), rest = order.filter { !up.contains($0.n) }; m.folded = rest.map(\.n)
        func place(_ n: String) -> AIPick { up.contains(n) ? .place(n) : .morePlaces }

        // Every AI with something to show gets a lane, always in the same order.
        let rank = Dictionary(uniqueKeysWithValues: Engine.all.enumerated().map { ($1.id, $0) })
        let engines = s.engines.sorted { (rank[$0.id] ?? 99, $0.name) < (rank[$1.id] ?? 99, $1.name) }, busy = engines.filter { e in e.running || s.lines.contains { $0.engine == e.id } }, resting = engines.filter { e in !busy.contains { $0.id == e.id } }
        var y: CGFloat = 36
        for e in busy {
            let lines = s.lines(of: e.id), direct = lines.contains { $0.via == nil }
            // Programs that went online. A finished one stays while a place it used is shown.
            // When connections cannot be read, those that were online last, or the biggest.
            var weight: [String: UInt64] = [:]; for l in lines { if let v = l.via, e.programs[v] != nil || up.contains(l.place.name) { weight[v, default: 0] += odd(l) ? .max / 4 : l.total.total + 1 } }
            if blind { let was = lastOnline.isEmpty ? nil : lastOnline[e.id] ?? []; for (p, n) in e.programs.filter({ was?.contains($0.key) != false }).sorted(by: { ($0.value, $1.key) > ($1.value, $0.key) }).prefix(was == nil ? 4 : .max) { weight[p] = UInt64(n) } }
            let top = weight.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map(\.key), fits = top.count <= maxPrograms, pills = (fits ? top : Array(top.prefix(maxPrograms - 1))).sorted(), over = fits ? [] : Array(top.dropFirst(maxPrograms - 1))
            func pill(_ v: String) -> AIPick? { pills.contains(v) ? .program(e.id, v) : over.contains(v) ? .rest(e.id) : nil }

            // Chips: programs that stayed on this Mac.
            var chips = e.programs.filter { weight[$0.key] == nil }.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map { (id: AIPick.program(e.id, $0.key), name: $0.key, n: $0.value) }
            if chips.count > maxChips { let left = chips.count - maxChips + 1; chips = Array(chips.prefix(maxChips - 1)) + [(id: .rest(e.id), name: "\(left) more", n: 1)] }
            let small = e.list.filter(\.helper).count; if small > 0 { chips.append((id: .helpers(e.id), name: AIProcessList.helpers, n: small)) }
            let top0 = y + 10, room = AIStage.chipsW * k; var cx: CGFloat = 0, cy = top0 + 57, placed: [Node] = []
            for c in chips {
                let w = min(room, ceil(text(c.name, 12) + (c.n > 1 ? text(" \(c.n)", 12, .semibold) : 0)) + 18)
                if cx > 0, cx + w > room { cx = 0; cy += 28 }
                placed.append(Node(id: c.id, kind: .chip, name: c.name, frame: CGRect(x: AIStage.cardX * k + cx, y: cy, width: w, height: 23), count: c.n)); cx += w + 5
            }
            let left = (placed.last.map { $0.frame.maxY } ?? top0 + 50) + 8 - y

            let local = e.running && e.id == "ollama" && model != nil, n = pills.count + (over.isEmpty ? 0 : 1) + (local ? 1 : 0), first: CGFloat = direct && n > 0 ? 76 : 35
            let middle = n == 0 ? 0 : first + CGFloat(n - 1) * 44 + 26, height = max(70, left, middle), start = y + first + (n == 0 ? 0 : min(22, (height - middle) / 2))
            m.lanes.append(Lane(ai: e.id, frame: CGRect(x: 12 * k, y: y, width: 572 * k, height: height)))
            m.nodes.append(Node(id: .ai(e.id), kind: .ai, name: e.name, note: e.running ? "\(e.processes) \(e.processes == 1 ? "process" : "processes")" : "Not running", frame: CGRect(x: AIStage.cardX * k, y: top0, width: AIStage.cardW * k, height: 50), idle: !e.running, warn: oddities.contains { $0.ai == e.id }))
            m.nodes += placed
            for (i, p) in (pills.map(Optional.some) + (over.isEmpty ? [] : [nil])).enumerated() {
                let mine = lines.filter { l in l.via.map { p == nil ? over.contains($0) : $0 == p } ?? false }, frame = CGRect(x: AIStage.pillX * k, y: start + CGFloat(i) * 44 - 20, width: AIStage.pillW * k, height: 40)
                let running = p.map { e.programs[$0] ?? 0 } ?? over.reduce(0) { $0 + (e.programs[$1] ?? 0) }, online = Set(mine.flatMap(\.contacts).filter { $0.open > 0 }.compactMap(\.process)).count
                m.nodes.append(Node(id: p.map { .program(e.id, $0) } ?? .rest(e.id), kind: .program, name: p ?? "\(over.count) more", note: running == 0 ? "finished" : "", frame: frame, count: running, online: min(running, online), idle: running == 0, warn: mine.contains(where: odd)))
            }
            if local, let model {
                m.nodes.append(Node(id: .model, kind: .model, name: "\(model) model", note: modelNote, frame: CGRect(x: AIStage.pillX * k, y: start + CGFloat(n - 1) * 44 - 20, width: AIStage.pillW * k, height: 40)))
                m.flows.append(Flow(id: "model", ai: e.id, program: .model, place: nil))
            }
            var flows: [String: Flow] = [:]
            for l in lines {
                let via = l.via.flatMap(pill), to = place(l.place.name), key = "\(e.id)|\(via.map { "\($0)" } ?? "")|\(to)"
                var f = flows[key] ?? Flow(id: key, ai: e.id, program: via, place: to)
                f.bytes.add(l.total); f.minutes.formUnion(l.minutes.keys); f.warn = f.warn || odd(l); flows[key] = f
            }
            m.flows += flows.values.sorted { ($0.bytes.total, $1.id) > ($1.bytes.total, $0.id) }
            y += height + 12
        }
        for e in resting { m.nodes.append(Node(id: .ai(e.id), kind: .ai, name: e.name, note: "Not running", frame: CGRect(x: AIStage.cardX * k, y: y, width: AIStage.cardW * k, height: 34), idle: true)); y += 40 }

        // Places sit beside what uses them, so lines cross less.
        let tail: CGFloat = m.folded.isEmpty ? 70 : 186
        // What comes in is named in the corner, clear of the lanes.
        let corner = s.incoming.isEmpty ? 0 : (m.lanes.last?.frame.maxY ?? 0) + 46
        m.size = CGSize(width: width, height: max(AIStage.size.height, y + (resting.isEmpty ? 0 : 2), corner, 64 + CGFloat(max(0, up.count - 1)) * 46 + tail))
        var want: [(String, CGFloat)] = []
        for n in up {
            let mine = m.flows.filter { $0.place == .place(n) }, w = mine.map { sqrt(CGFloat($0.bytes.total) + 1) }, t = w.reduce(0, +)
            want.append((n, zip(mine, w).reduce(CGFloat(0)) { sum, x in
                let lane = m.lanes.first { $0.ai == x.0.ai }?.frame, at = x.0.program.flatMap { p in m.nodes.first { $0.id == p }?.y } ?? lane.map { l in m.nodes.contains { $0.kind == .program && l.contains($0.frame) } ? l.minY + 28 : l.minY + 35 } ?? 300
                return sum + at * x.1 } / max(t, 1)))
        }
        for (n, py) in spread(want, gap: 48, low: 64, high: m.size.height - tail) {
            let b = m.flows.filter { $0.place == .place(n) }.reduce(Bytes()) { $0 + $1.bytes }, warn = m.flows.contains { $0.place == .place(n) && $0.warn }
            m.nodes.append(Node(id: .place(n), kind: .place, name: n, note: warn ? "\(AIFacts.amount(b.tx)) out, new address" : AIFacts.amounts(b), frame: CGRect(x: AIStage.placeX * k - 7, y: py - 19, width: width - AIStage.placeX * k - 1, height: 38), warn: warn))
        }
        if !m.folded.isEmpty {
            let last = m.nodes.filter { $0.kind == .place }.map(\.y).max() ?? 64, quiet = rest.allSatisfy { !$0.on }, b = rest.flatMap { byPlace[$0.n]! }.reduce(Bytes()) { $0 + $1.total }
            m.nodes.append(Node(id: .morePlaces, kind: .more, name: "\(rest.count) more \(rest.count == 1 ? "place" : "places")", note: quiet ? "Not in use now" : AIFacts.amounts(b), frame: CGRect(x: AIStage.placeX * k - 7, y: min(m.size.height - 132, last + 55) - 19, width: width - AIStage.placeX * k - 1, height: 38), idle: quiet))
        }
        // Lines without a program pass above the programs of their lane, side by side.
        for l in m.lanes {
            let first = m.nodes.filter { ($0.kind == .program || $0.kind == .model) && l.frame.contains($0.frame) }.map(\.frame.minY).min(), mine = m.flows.indices.filter { m.flows[$0].ai == l.ai && m.flows[$0].program == nil }
            guard !mine.isEmpty else { continue }
            func to(_ i: Int) -> CGFloat { m.flows[i].place.flatMap { m.node($0)?.y } ?? 300 }
            for (key, p) in spread(mine.map { ("\($0)", to($0)) }, gap: 9, low: l.frame.minY + 10, high: first.map { $0 - 10 } ?? l.frame.maxY - 10) { m.flows[Int(key)!].pass = p }
        }

        if let c = s.incoming.first {
            let who = AIFacts.peer(c.from), wide = s.ports.contains { $0.port == c.port && !$0.thisMacOnly }, same = Set(s.incoming.filter { $0.engine == c.engine && $0.via == c.via && (wide ? $0.port == c.port : $0.thisMac == c.thisMac) }.map { AIFacts.peer($0.from) })
            m.nodes.append(Node(id: .coming, kind: .coming, name: same.count > 1 ? "\(who) and \(same.count - 1) more" : "\(who), coming in", note: wide ? "\(same.count > 1 ? "coming in " : "")to port \(c.port)" : c.thisMac ? "from this Mac only" : "from your network", frame: CGRect(x: AIStage.edgeX * k - 142, y: m.size.height - 41, width: 136, height: 31), warn: !c.thisMac))
            let via = c.via.flatMap { v in m.nodes.first { $0.id == .program(c.engine, v) }?.id }
            m.flows.append(Flow(id: "coming", ai: c.engine, program: via, place: nil, warn: !c.thisMac))
        }
        let open = s.ports.filter { !$0.thisMacOnly }.min { (allowed.contains($0.port) ? 1 : 0, $0.port) < (allowed.contains($1.port) ? 1 : 0, $1.port) }; m.openPort = open?.port
        if !blind { m.nodes.append(Node(id: .ports, kind: .ports, name: open.map { "Port \($0.port) is open" } ?? "Closed to the outside", frame: CGRect(x: AIStage.placeX * k - 7, y: m.size.height - 35, width: width - AIStage.placeX * k - 1, height: 26), warn: open.map { !allowed.contains($0.port) } ?? false)) }
        return m
    }

    private static func text(_ s: String, _ size: CGFloat, _ w: NSFont.Weight = .regular) -> CGFloat { (s as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: w)]).width }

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
        case .program(let id, _), .helpers(let id), .rest(let id): on.insert(.ai(id)); flows.filter { $0.program == pick }.forEach(add)
        case .place, .morePlaces: flows.filter { $0.place == pick }.forEach(add)
        case .model: flows.filter { $0.id == "model" }.forEach(add)
        case .coming, .ports: flows.filter { $0.id == "coming" }.forEach(add)
        }
        return (on, lines)
    }
}

/// Where a pop-up opens: beside what was clicked, and always inside the map.
struct AIPopupSpot: Equatable {
    enum Arrow: Equatable { case top, bottom, left, right }
    var origin: CGPoint, arrow: Arrow?, at: CGFloat = 0

    static func make(_ n: AIMapLayout.Node, _ size: CGSize, in stage: CGSize, k: CGFloat) -> AIPopupSpot {
        let f = n.frame, edge: CGFloat = 8, gap: CGFloat = 11, maxX = max(edge, stage.width - size.width - edge)
        func x(_ v: CGFloat) -> CGFloat { min(max(edge, v), maxX) }
        func y(_ v: CGFloat) -> CGFloat { max(edge, min(v, stage.height - size.height - edge)) }
        func beside(_ left: CGFloat, _ arrow: Arrow?) -> AIPopupSpot {
            let o = CGPoint(x: x(left), y: y(f.midY - 46)), at = f.midY - o.y
            return AIPopupSpot(origin: o, arrow: o.x == left && at > 18 && at < size.height - 18 ? arrow : nil, at: at)
        }
        switch n.kind {
        case .ai: return beside(f.maxX + 14, .left)
        // Chips are small and many, so theirs opens beside the whole group.
        case .chip: return beside((AIStage.cardX + AIStage.cardW) * k + 14, nil)
        default: break
        }
        let place = n.kind == .place || n.kind == .more || n.kind == .ports, dot = place ? f.minX + 7 : f.midX, o = x(place ? stage.width - size.width - edge : f.midX - size.width / 2), at = dot - o
        if f.maxY + gap + size.height <= stage.height - edge { return AIPopupSpot(origin: CGPoint(x: o, y: f.maxY + gap), arrow: .top, at: at) }
        if f.minY - gap - size.height >= edge { return AIPopupSpot(origin: CGPoint(x: o, y: f.minY - gap - size.height), arrow: .bottom, at: at) }
        return place ? beside(f.minX - 14 - size.width, .right) : beside(f.maxX + 14, .left)
    }
}

/// The map: this Mac on the left, everything outside on the right.
struct AIMapView<Popup: View>: View {
    enum Mode { case normal, looking, blind }
    let map: AIMapLayout; var mode = Mode.normal
    /// The minute being shown: nil is now.
    var minute: Int?
    @Binding var picked: AIPick?
    @ViewBuilder var popup: (AIPick) -> Popup
    @State private var popupSize = CGSize.zero
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.isSeen) private var seen
    private typealias S = AIStage

    private var k: CGFloat { map.size.width / S.size.width }

    var body: some View {
        let lit = picked.map(map.related)
        ZStack(alignment: .topLeading) {
            TimelineView(.animation(minimumInterval: 1 / PageDrawing.rate, paused: still || !seen || mode == .looking)) { t in
                let time = t.date.timeIntervalSinceReferenceDate
                Canvas { c, size in draw(&c, size, lit?.flows, lit?.nodes, time: still ? 0 : time) }
            }
            .accessibilityHidden(true).contentShape(Rectangle()).onTapGesture { picked = nil }
            label("On your Mac").offset(x: 22 * k, y: 11)
            label("Outside").offset(x: (S.edgeX + 15) * k, y: 11)
            if mode == .looking { looking } else {
                ForEach(map.nodes) { n in button(n, lit?.nodes).offset(x: n.frame.minX, y: n.frame.minY) }
                if mode == .blind { Text("Not known right now.\nPulse will try again in 1 minute.").font(.system(size: 13)).lineSpacing(3).foregroundStyle(S.ink2).frame(width: (S.size.width - S.edgeX - 54) * k, alignment: .leading).offset(x: (S.edgeX + 34) * k, y: 220) }
                if let p = picked, let n = map.node(p) { open(p, n) }
            }
        }
        .frame(width: map.size.width, height: map.size.height, alignment: .topLeading).background(S.mac).clipped()
        .onExitCommand { picked = nil }
        .accessibilityElement(children: .contain).accessibilityLabel("Map of AI tools and where they connect")
    }

    private func label(_ t: String) -> some View { Text(t).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(S.ink2).allowsHitTesting(false) }

    @ViewBuilder private var looking: some View {
        ForEach(0..<5) { i in RoundedRectangle(cornerRadius: 12).fill(S.panel).opacity(1 - Double(i) * 0.17).frame(width: S.cardW * k, height: 50).offset(x: S.cardX * k, y: [46, 188, 330, 436, 542][i]) }
        VStack(alignment: .leading, spacing: 3) { Text("Looking for AI tools").font(.system(size: 15, weight: .semibold)).foregroundStyle(S.ink); Text("Apps, command lines and local models").font(.system(size: 12.5)).foregroundStyle(S.ink2) }.offset(x: min((S.pillX - 60) * k, S.edgeX * k - 236), y: 250)
    }

    private func open(_ p: AIPick, _ n: AIMapLayout.Node) -> some View {
        let spot = AIPopupSpot.make(n, popupSize, in: map.size, k: k)
        return popup(p).environment(\.aiPopupSpot, spot).onGeometryChange(for: CGSize.self) { $0.size } action: { popupSize = $0 }
            .fixedSize().offset(x: spot.origin.x, y: spot.origin.y).opacity(popupSize == .zero ? 0 : 1).id(p)
    }

    // MARK: Things to click

    private var warned: Bool { map.flows.contains { $0.warn && $0.id != "coming" } && picked == nil && minute == nil }
    private func shows(_ n: AIMapLayout.Node, _ lit: Set<AIPick>?) -> Double { if let lit { return lit.contains(n.id) ? 1 : 0.3 }; return warned && !n.warn ? 0.4 : 1 }

    private func button(_ n: AIMapLayout.Node, _ lit: Set<AIPick>?) -> some View {
        let on = picked == n.id
        return Button { picked = on ? nil : n.id } label: { face(n, on).frame(width: n.frame.width, height: n.frame.height).contentShape(Rectangle()) }
            .buttonStyle(.plain).opacity(shows(n, lit) * (n.kind == .ai && n.idle ? 0.75 : 1))
            .accessibilityElement(children: .ignore).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton).accessibilityLabel(spoken(n)).accessibilityHint("Shows details")
            .accessibilityAction { picked = on ? nil : n.id }
    }
    private func spoken(_ n: AIMapLayout.Node) -> String {
        switch n.kind {
        case .chip: "\(n.name), \(n.count) running, not online"
        case .program: n.count == 0 ? "\(n.name), finished" : "\(n.name), \(n.count) running, \(n.online) online now"
        default: n.note.isEmpty ? n.name : "\(n.name), \(n.note)"
        }
    }

    @ViewBuilder private func face(_ n: AIMapLayout.Node, _ on: Bool) -> some View {
        switch n.kind {
        case .ai:
            HStack(spacing: 9) {
                Color.clear.frame(width: 24, height: 24)   // the level bars are drawn with the lines
                VStack(alignment: .leading, spacing: 0) { Text(n.name).font(.system(size: 14, weight: .semibold)).foregroundStyle(S.ink).minimumScaleFactor(0.7); if n.frame.height > 40 { Text(n.note).font(.system(size: 12)).foregroundStyle(S.ink2).minimumScaleFactor(0.8) } }.frame(maxWidth: .infinity, alignment: .leading)
                if n.frame.height <= 40, n.frame.width > 150 { Text(n.note).font(.system(size: 12)).foregroundStyle(S.ink2).fixedSize() }
            }
            .lineLimit(1).padding(.leading, 11).padding(.trailing, 9)
        case .program:
            VStack(spacing: 3) {
                HStack(spacing: 4) { Text(n.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(S.ink).truncationMode(.middle); Text(n.count == 0 ? n.note : "\(n.count)").font(.system(size: 12)).monospacedDigit().foregroundStyle(S.ink2).layoutPriority(1) }.lineLimit(1)
                if n.count > 0 { AIDots(count: n.count, online: mode == .blind ? 0 : n.online, room: n.frame.width - 16) }
            }
            .padding(.horizontal, 8).frame(maxWidth: .infinity, maxHeight: .infinity).background(S.pill, in: Capsule(style: .circular)).overlay(Capsule(style: .circular).strokeBorder(on ? S.edge : n.warn ? S.amber : S.line))
        case .model:
            VStack(spacing: 0) { Text(n.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(S.ink); Text(n.note).font(.system(size: 11.5)).foregroundStyle(S.ink2) }.lineLimit(1).minimumScaleFactor(0.75).truncationMode(.middle)
                .padding(.horizontal, 8).frame(maxWidth: .infinity, maxHeight: .infinity).background(S.pill, in: Capsule(style: .circular)).overlay(Capsule(style: .circular).strokeBorder(on ? S.edge : S.line))
        case .chip:
            HStack(spacing: 3) { Text(n.name).foregroundStyle(S.ink2).truncationMode(.middle); if n.count > 1 { Text("\(n.count)").fontWeight(.semibold).foregroundStyle(S.ink).layoutPriority(1) } }.font(.system(size: 12)).lineLimit(1)
                .padding(.horizontal, 7).frame(maxWidth: .infinity, maxHeight: .infinity).background(S.chip, in: Capsule(style: .circular)).overlay(Capsule(style: .circular).strokeBorder(on ? S.edge : S.line))
        case .place, .more:
            let color = n.warn ? S.amber : n.idle ? S.ink2 : S.ink
            HStack(spacing: 10) {
                Circle().strokeBorder(color, style: n.kind == .more ? StrokeStyle(lineWidth: 2, dash: [4, 3.2]) : StrokeStyle(lineWidth: 3)).background(Circle().fill(S.out)).frame(width: 14, height: 14)
                    .background { if on { Circle().fill(S.edge.opacity(0.27)).padding(-4) } }
                VStack(alignment: .leading, spacing: 0) { Text(n.name).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(color).truncationMode(.middle); Text(n.note).font(.system(size: 12)).foregroundStyle(S.ink2) }.lineLimit(1).minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .coming:
            VStack(spacing: 0) { Text(n.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(n.warn ? S.amber : S.ink); Text(n.note).font(.system(size: 12)).foregroundStyle(S.ink2) }.lineLimit(1).minimumScaleFactor(0.8)
        case .ports:
            HStack(spacing: 7) { PKIcon(n.warn ? "exclamationmark.triangle.fill" : "shield", size: 13).foregroundStyle(n.warn ? S.amber : S.edge); Text(verbatim: n.name).fontWeight(n.warn ? .semibold : .regular).foregroundStyle(n.warn ? S.amber : S.ink2) }
                .font(.system(size: 12.5)).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Lines

    /// Moving at the minute shown. "Now" allows a few minutes, since work comes in bursts.
    private func on(_ f: AIMapLayout.Flow) -> Bool {
        if f.program == .model || f.id == "coming" { return minute == nil }
        guard let minute else { let n = FlowWatcher.minute(Date()); return f.minutes.contains { $0 >= n - 3 } }
        return f.minutes.contains(minute)
    }
    private func shows(_ f: AIMapLayout.Flow, _ lit: Set<String>?) -> Double {
        // Nothing moves to the places folded together, so their lines only show in the past.
        let idle = f.place == .morePlaces ? 0 : 0.12
        if let lit, !lit.contains(f.id) { return min(0.06, on(f) ? 1 : idle) }
        if warned { return f.warn ? 1 : min(0.22, on(f) ? 1 : idle) }
        return on(f) ? 1 : lit != nil ? max(0.3, idle) : idle
    }

    private static var stars: [(CGFloat, CGFloat, CGFloat, Double)] { AIStars.all }

    private func draw(_ c: inout GraphicsContext, _ size: CGSize, _ lit: Set<String>?, _ nodes: Set<AIPick>?, time: Double) {
        let edge = S.edgeX * k
        c.fill(Path(CGRect(x: edge, y: 0, width: size.width - edge, height: size.height)), with: .color(S.out))
        for (x, y, r, o) in Self.stars { c.fill(Path(ellipseIn: CGRect(x: edge + x * (size.width - edge) - r, y: y * size.height - r, width: 2 * r, height: 2 * r)), with: .color(.white.opacity(o))) }
        if mode != .looking {
            for l in map.lanes {
                var g = c; g.opacity = nodes.map { $0.contains(.ai(l.ai)) ? 1 : 0.3 } ?? (warned && map.node(.ai(l.ai))?.warn != true ? 0.4 : 1); let p = Path(roundedRect: l.frame.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 16)
                g.fill(p, with: .color(.white.opacity(0.03))); g.stroke(p, with: .color(S.line.opacity(0.53)), lineWidth: 1)
            }
        }
        if mode == .normal { for f in map.flows { var g = c; g.opacity = shows(f, lit); if g.opacity > 0 { line(&g, f, time) } } }
        var e = Path(); e.move(to: CGPoint(x: edge, y: 0)); e.addLine(to: CGPoint(x: edge, y: size.height))
        c.stroke(e, with: .color(S.edge.opacity(0.13)), lineWidth: 9); c.stroke(e, with: .color(S.edge.opacity(0.9)), lineWidth: 1.6)
        guard mode != .looking else { return }
        for (i, n) in map.nodes.filter({ $0.kind == .ai }).enumerated() {
            var g = c; g.opacity = shows(n, nodes) * (n.idle ? 0.75 : 1); let card = Path(roundedRect: n.frame.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 12)
            g.fill(card, with: .color(S.panel)); g.stroke(card, with: .color(picked == n.id ? S.edge : n.warn ? S.amber : S.line), lineWidth: 1)
            for b in 0..<5 {
                let full = CGFloat(8 + (i * 7 + b * 5) % 13), h = n.idle ? 3 : full * (0.725 + 0.275 * CGFloat(cos((time + Double(b) * 0.37) / 1.3 * 2 * .pi)))
                g.fill(Path(roundedRect: CGRect(x: n.frame.minX + 11 + CGFloat(b) * 5, y: n.y - h / 2, width: 3, height: h), cornerRadius: 1.5), with: .color(n.idle ? S.idle : S.edge))
            }
        }
    }

    private func width(_ b: UInt64) -> CGFloat { min(9, 1.4 + sqrt(CGFloat(b) / 1e6) * 0.72) }
    private func curve(_ p: inout Path, to b: CGPoint) { let a = p.currentPoint!, m = (a.x + b.x) / 2; p.addCurve(to: b, control1: CGPoint(x: m, y: a.y), control2: CGPoint(x: m, y: b.y)) }
    private func beads(_ gap: CGFloat, _ dir: Double, _ time: Double, _ w: CGFloat) -> StrokeStyle { StrokeStyle(lineWidth: w, lineCap: .round, dash: [0.1, gap], dashPhase: CGFloat(dir * (time * 26).truncatingRemainder(dividingBy: 3_409.32))) }

    private func line(_ g: inout GraphicsContext, _ f: AIMapLayout.Flow, _ time: Double) {
        guard let from = map.node(.ai(f.ai))?.frame else { return }
        let via = f.program.flatMap(map.node)?.frame, to = f.place.flatMap(map.node)?.y, moves = on(f)
        if f.id == "coming" {
            let end = via.map { CGPoint(x: $0.maxX, y: $0.midY + 12) } ?? CGPoint(x: from.maxX, y: from.midY + 14), start = CGPoint(x: S.edgeX * k - 66, y: map.size.height - 43), color = f.warn ? S.amber : S.down
            var p = Path(); p.move(to: start); p.addCurve(to: end, control1: CGPoint(x: start.x, y: start.y - (start.y - end.y) * 0.5), control2: CGPoint(x: end.x + 52, y: end.y))
            g.stroke(p, with: .color(color.opacity(0.3)), lineWidth: 2); if moves { g.stroke(p, with: .color(color), style: beads(34, -1, time, 2.4)) }
            return
        }
        func path(_ dy: CGFloat) -> Path {
            var p = Path(); p.move(to: CGPoint(x: from.maxX, y: from.midY + dy))
            if let via { curve(&p, to: CGPoint(x: via.minX, y: via.midY + dy)); if let to { p.addLine(to: CGPoint(x: via.maxX, y: via.midY + dy)); curve(&p, to: CGPoint(x: S.placeX * k, y: to + dy)) } }
            else if let to { curve(&p, to: CGPoint(x: S.pillX * k, y: f.pass + dy)); p.addLine(to: CGPoint(x: (S.pillX + S.pillW) * k, y: f.pass + dy)); curve(&p, to: CGPoint(x: S.placeX * k, y: to + dy)) }
            return p
        }
        if f.program == .model { let p = path(0); g.stroke(p, with: .color(S.edge.opacity(0.3)), lineWidth: 3); if moves { g.stroke(p, with: .color(S.edge), style: beads(22, -1, time, 2.4)) }; return }
        for (dy, b, color, dir) in [(CGFloat(-4), f.bytes.tx, f.warn ? S.amber : S.up, -1.0), (4, f.bytes.rx, S.down, 1.0)] {
            let w = width(b), p = path(dy)
            g.stroke(p, with: .color(color.opacity(0.3)), lineWidth: w)
            if moves { g.stroke(p, with: .color(color), style: beads(b > 30_000_000 ? 22 : 34, dir, time, max(2.2, w * 0.62))) }
        }
    }
}

private enum AIStars {
    /// Shares of the outside, so they fill a map of any size.
    static let all: [(CGFloat, CGFloat, CGFloat, Double)] = {
        var x: UInt64 = 4; func r() -> CGFloat { x = x &* 6364136223846793005 &+ 1442695040888963407; return CGFloat(x >> 33) / CGFloat(UInt64(1) << 31) }
        return (0..<52).map { _ in (0.05 + r() * 0.93, 0.02 + r() * 0.96, [0.7, 0.7, 1, 1.3][Int(r() * 3.99)], 0.12 + Double(r()) * 0.3) }
    }()
}

/// One dot for each process, bright when it is online.
struct AIDots: View {
    let count: Int, online: Int; var room: CGFloat = 124
    var body: some View {
        let cols = max(8, Int(min(130, room) / 4.5)), most = cols * 2, n = min(count, most), lit = count <= most ? online : Int((Double(online) / Double(count) * Double(n)).rounded(.up)), rows = (n + cols - 1) / cols, wide = min(n, cols)
        Canvas { c, _ in
            for i in 0..<n {
                let row = i / cols, inRow = row == rows - 1 ? n - row * cols : cols, x = CGFloat(wide - inRow) * 2.25 + CGFloat(i % cols) * 4.5
                c.fill(Path(ellipseIn: CGRect(x: x, y: CGFloat(row) * 5, width: 3, height: 3)), with: .color(i < lit ? AIStage.edge : AIStage.dot))
            }
        }
        .frame(width: CGFloat(wide) * 4.5 - 1.5, height: CGFloat(rows) * 5 - 2).accessibilityHidden(true)
    }
}

/// The past hour as bars. Drag it to see the map as it was.
struct AIRewindBar: View {
    let lines: [Line]; @Binding var minute: Int?
    private typealias S = AIStage
    var body: some View {
        let now = FlowWatcher.minute(Date()), first = now - 59
        let per = (0..<60).map { i in lines.reduce(Bytes()) { $0 + ($1.minutes[first + i] ?? Bytes()) } }
        // A single burst would flatten the rest, so bars grow with the square root.
        let top = sqrt(Double(per.map(\.total).max() ?? 0)), shown = minute.map { per[max(0, min(59, $0 - first))] } ?? lines.reduce(Bytes()) { $0 + $1.total }
        HStack(spacing: 16) {
            Text(minute.map { "\(max(0, now - $0)) min ago" } ?? "Live").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(S.ink).frame(width: 104, alignment: .leading)
            GeometryReader { g in
                let step = g.size.width / 60
                ZStack(alignment: .topLeading) {
                    Canvas { c, size in for (i, b) in per.enumerated() where b.total > 0 { let h = max(3, 30 * sqrt(Double(b.total)) / max(top, 1)); c.fill(Path(roundedRect: CGRect(x: CGFloat(i) * step + 1, y: 32 - h, width: max(1, step - 3), height: h), cornerRadius: 1.5), with: .color(S.up.opacity(0.55))) } }
                    RoundedRectangle(cornerRadius: 2).fill(S.edge).frame(width: 3, height: 38).offset(x: (CGFloat((minute ?? now) - first) + 0.5) * step, y: -2)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in let i = max(0, min(59, Int(v.location.x / step))); minute = i >= 59 ? nil : first + i })
            }
            .frame(height: 34)
            .accessibilityElement().accessibilityLabel("Rewind the past hour").accessibilityValue(minute.map { "\(now - $0) minutes ago" } ?? "Live")
            .accessibilityAdjustableAction { d in let m = (minute ?? now) + (d == .increment ? 1 : -1); minute = m >= now ? nil : max(first, m) }
            HStack(spacing: 14) {
                Text("\(Text("↑").foregroundStyle(S.up).bold()) \((shown.tx == 0 ? "0 MB" : AIFacts.amount(shown.tx))) out"); Text("\(Text("↓").foregroundStyle(S.down).bold()) \((shown.rx == 0 ? "0 MB" : AIFacts.amount(shown.rx))) in")
            }
            .font(.system(size: 12.5)).monospacedDigit().foregroundStyle(S.ink2).fixedSize()
        }
        .padding(.horizontal, 22).padding(.top, 10).padding(.bottom, 12).background(S.bar)
    }
}
