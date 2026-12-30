import AIModel
import AppKit
import SwiftUI

/// Where a pop-up opens: beside what was clicked, and always in view.
struct AIPopupSpot: Equatable {
    enum Arrow: Equatable { case top, bottom, left, right }
    var origin: CGPoint, arrow: Arrow?, at: CGFloat = 0

    /// The room for it. A map with little on it is short, and then a tall
    /// pop-up reaches over what is below.
    static func room(_ map: CGSize, _ popup: CGSize) -> CGSize { CGSize(width: map.width, height: max(map.height, popup.height + 16)) }

    static func make(_ n: AIMapLayout.Node, _ size: CGSize, in map: CGSize, k: CGFloat) -> AIPopupSpot {
        let stage = room(map, size), f = n.frame, edge: CGFloat = 8, gap: CGFloat = 11, maxX = max(edge, stage.width - size.width - edge)
        func x(_ v: CGFloat) -> CGFloat { min(max(edge, v), maxX) }
        func y(_ v: CGFloat) -> CGFloat { max(edge, min(v, stage.height - size.height - edge)) }
        func beside(_ left: CGFloat, _ arrow: Arrow?) -> AIPopupSpot {
            let o = CGPoint(x: x(left), y: y(f.midY - 46)), at = f.midY - o.y
            return AIPopupSpot(origin: o, arrow: o.x == left && at > 18 && at < size.height - 18 ? arrow : nil, at: at)
        }
        switch n.kind {
        case .ai: return beside(f.maxX + 14, .left)
        // Chips are small and many, so theirs opens beside the whole group.
        case .chip: return beside(max(f.maxX, (AIStage.cardX + AIStage.cardW) * k) + 14, nil)
        default: break
        }
        let place = n.kind == .place || n.kind == .more || n.kind == .ports, dot = place ? f.minX + 7 : f.midX, o = x(place ? stage.width - size.width - edge : f.midX - size.width / 2), at = dot - o
        if f.maxY + gap + size.height <= stage.height - edge { return AIPopupSpot(origin: CGPoint(x: o, y: f.maxY + gap), arrow: .top, at: at) }
        if f.minY - gap - size.height >= edge { return AIPopupSpot(origin: CGPoint(x: o, y: f.minY - gap - size.height), arrow: .bottom, at: at) }
        return place ? beside(f.minX - 14 - size.width, .right) : beside(f.maxX + 14, .left)
    }
}

/// Follows a height frame by frame, so everything below moves along.
private struct AITall: ViewModifier, Animatable {
    let width: CGFloat; nonisolated var height: CGFloat
    nonisolated var animatableData: CGFloat { get { height } set { height = newValue } }
    func body(content: Content) -> some View { content.frame(width: width, height: height, alignment: .topLeading) }
}

/// The map: this Mac on the left, everything outside on the right.
struct AIMapView<Popup: View>: View {
    enum Mode { case normal, looking, blind }
    let map: AIMapLayout; var mode = Mode.normal
    /// The minute being shown: nil is now.
    var minute: Int?
    /// How much of the hour has been watched: "past hour".
    var hour = "past hour"
    @Binding var picked: AIPick?
    /// How far a tall pop-up reaches below the map.
    var below: Binding<CGFloat> = .constant(0)
    @ViewBuilder var popup: (AIPick) -> Popup
    @State private var popupSize = CGSize.zero
    @State private var motion = AIMotion()
    /// Something is still on its way: the last dots, or a card to its new place.
    @State private var ending = true
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.isSeen) private var seen
    private typealias S = AIStage

    private var k: CGFloat { map.size.width / S.size.width }
    private var small: Bool { map.size.width < 700 }
    /// One picture, for those who asked for less motion and for drawings of a page.
    private var stopped: Bool { still || PageDrawing.on }
    private var works: Bool { minute == nil && mode != .looking && (map.nodes.contains { $0.level > 0 } || map.flows.contains { AIMapLayout.moves($0.seconds, upTo: map.upTo) }) }
    private struct Move: Equatable { var works: Bool, shape: AIMapLayout.Shape, minute: Int? }

    var body: some View {
        let lit = picked.map(map.related), shape = map.shape, runs = !stopped && (works || ending)
        ZStack(alignment: .topLeading) {
            TimelineView(.animation(minimumInterval: 1 / PageDrawing.rate, paused: !runs || !seen || mode == .looking)) { _ in
                Canvas { c, size in draw(&c, size, lit?.flows, lit?.nodes, time: PageDrawing.on ? Double(map.upTo) + AIMotion.lag - 0.1 : Date().timeIntervalSince1970) }
            }
            .accessibilityHidden(true).contentShape(Rectangle()).onTapGesture { picked = nil }
            label(minute.map { "On your Mac, \(ago($0))" } ?? "On your Mac").offset(x: 22 * k, y: 9)
            label(mode != .normal ? "Outside" : minute == nil ? "Outside, \(hour)" : "Outside, that minute").offset(x: (S.edgeX + 15) * k, y: 9)
            if mode == .looking { looking } else {
                ZStack(alignment: .topLeading) { ForEach(map.nodes) { n in button(n, lit?.nodes).offset(x: n.frame.minX, y: n.frame.minY).transition(.opacity) } }
                    .animation(stopped || !seen ? nil : AIMotion.curve, value: shape)
                if mode == .blind {
                    VStack(alignment: .leading, spacing: 1) { Text("Not known right now").fontWeight(.semibold).foregroundStyle(S.amber); Text("Pulse tries again in 1 minute.").foregroundStyle(S.ink2) }
                        .font(.system(size: 13)).fixedSize(horizontal: false, vertical: true).frame(width: (S.size.width - S.edgeX - 15) * k - 14, alignment: .leading).offset(x: (S.edgeX + 15) * k, y: 44).accessibilityElement(children: .combine)
                }
            }
        }
        .modifier(AITall(width: map.size.width, height: map.size.height)).animation(stopped || !seen ? nil : AIMotion.curve, value: shape)
        .background(S.mac)
        // Over the map, not in it, so a tall one does not stretch the map.
        .overlay(alignment: .topLeading) { if mode != .looking, let p = picked, let n = map.node(p) { open(p, n) } }
        .onExitCommand { picked = nil }
        .task(id: Move(works: works, shape: shape, minute: minute)) { ending = true; guard !works else { return }; try? await Task.sleep(for: .seconds(AIMotion.lag + 6)); if !Task.isCancelled { ending = false } }
        .onChange(of: over, initial: true) { _, o in below.wrappedValue = o }
        .accessibilityElement(children: .contain).accessibilityLabel("Map of AI tools and where they connect")
    }

    private func ago(_ m: Int) -> String { let n = max(0, FlowWatcher.minute(Date()) - m); return "\(n) \(n == 1 ? "minute" : "minutes") ago" }
    private func label(_ t: String) -> some View { Text(t).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(S.ink2).lineLimit(1).allowsHitTesting(false) }

    @ViewBuilder private var looking: some View {
        ForEach(0..<5) { i in RoundedRectangle(cornerRadius: 12).fill(S.panel).opacity(1 - Double(i) * 0.17).frame(width: S.cardW * k, height: 50).offset(x: S.cardX * k, y: [46, 188, 330, 436, 542][i]) }
        VStack(alignment: .leading, spacing: 3) { Text("Looking for AI tools").font(.system(size: 15, weight: .semibold)).foregroundStyle(S.ink); Text("Apps, command lines and local models").font(.system(size: 12.5)).foregroundStyle(S.ink2) }.offset(x: min((S.pillX - 60) * k, S.edgeX * k - 236), y: 250)
    }

    private var over: CGFloat { guard mode != .looking, let p = picked, let n = map.node(p), popupSize != .zero else { return 0 }; return max(0, AIPopupSpot.make(n, popupSize, in: map.size, k: k).origin.y + popupSize.height + 16 - map.size.height) }
    private func open(_ p: AIPick, _ n: AIMapLayout.Node) -> some View {
        let spot = AIPopupSpot.make(n, popupSize, in: map.size, k: k)
        return popup(p).environment(\.aiPopupSpot, spot).onGeometryChange(for: CGSize.self) { $0.size } action: { popupSize = $0 }
            .fixedSize().offset(x: spot.origin.x, y: spot.origin.y).opacity(popupSize == .zero ? 0 : 1).id(p)
    }

    // MARK: Things to click

    private func shows(_ id: AIPick, _ lit: Set<AIPick>?) -> Double { lit.map { $0.contains(id) ? 1 : 0.3 } ?? 1 }

    private func button(_ n: AIMapLayout.Node, _ lit: Set<AIPick>?) -> some View {
        let on = picked == n.id
        return Button { picked = on ? nil : n.id } label: { face(n, on).frame(width: n.frame.width, height: n.frame.height).contentShape(Rectangle()) }
            .buttonStyle(.plain).opacity(shows(n.id, lit))
            .accessibilityElement(children: .ignore).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton).accessibilityLabel(spoken(n)).accessibilityHint("Shows details")
            .accessibilityAction { picked = on ? nil : n.id }
    }
    private func spoken(_ n: AIMapLayout.Node) -> String {
        switch n.kind {
        case .chip: n.id == .others(n.id.ai ?? "") ? n.name : "\(n.name), \(n.count) running, not online"
        case .program: n.count == 0 ? "\(n.name), finished" : "\(n.name), \(n.note), \(n.online) online now"
        default: n.note.isEmpty ? n.name : "\(n.name), \(n.note.replacingOccurrences(of: "↑ ", with: "sent ").replacingOccurrences(of: "↓ ", with: "received "))"
        }
    }

    @ViewBuilder private func face(_ n: AIMapLayout.Node, _ on: Bool) -> some View {
        switch n.kind {
        case .ai:
            let row = n.frame.height <= 40
            HStack(spacing: row ? 8 : small ? 6 : 10) {
                Color.clear.frame(width: 23, height: 24)   // the level bars are drawn with the lines
                if row {
                    Text(n.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(S.ink2).minimumScaleFactor(0.75).frame(maxWidth: .infinity, alignment: .leading)
                    Text(n.note).font(.system(size: 12)).foregroundStyle(S.ink2).fixedSize()
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(n.name).font(.system(size: 14, weight: .semibold)).foregroundStyle(n.idle ? S.ink2 : S.ink).minimumScaleFactor(0.7)
                        Text(n.note).font(.system(size: 12)).monospacedDigit().foregroundStyle(n.level > 0 ? S.edge : S.ink2).minimumScaleFactor(0.75)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .lineLimit(1).padding(.leading, small && !row ? 9 : 11).padding(.trailing, small && !row ? 6 : 9)
        case .program, .model:
            VStack(spacing: 0) {
                Text(n.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(n.warn ? PK.hex(0xffd9b8) : n.idle ? S.ink2 : S.ink).truncationMode(.middle)
                if !n.note.isEmpty { Text(verbatim: n.note).font(.system(size: 12)).monospacedDigit().foregroundStyle(n.warn ? S.amber : S.ink2).minimumScaleFactor(0.8) }
            }
            .lineLimit(1).padding(.horizontal, 8).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(n.warn ? PK.hex(0x46301f) : n.idle ? PK.hex(0x16233a) : S.pill, in: Capsule(style: .circular)).overlay(Capsule(style: .circular).strokeBorder(on ? S.edge : n.warn ? S.amber : S.line, lineWidth: n.warn || on ? 1.5 : 1))
        case .chip:
            HStack(spacing: 3) { Text(n.name).foregroundStyle(S.ink).truncationMode(.middle); if n.count > 0 { Text("\(n.count)").fontWeight(.semibold).foregroundStyle(S.ink).layoutPriority(1) } }.font(.system(size: 12)).lineLimit(1)
                .padding(.horizontal, 7).frame(maxWidth: .infinity, maxHeight: .infinity).background(S.chip, in: Capsule(style: .circular)).overlay(Capsule(style: .circular).strokeBorder(on ? S.edge : S.line))
        case .place, .more:
            let more = n.kind == .more, ring = n.warn ? S.amber : more ? S.ink2 : n.idle ? S.dot : S.ink
            HStack(spacing: small ? 7 : 11) {
                Circle().strokeBorder(ring, style: more ? StrokeStyle(lineWidth: 2, dash: [4, 3.2]) : StrokeStyle(lineWidth: 3)).background(Circle().fill(S.out)).frame(width: 14, height: 14)
                    .background { if on { Circle().fill(S.edge.opacity(0.27)).padding(-4) } }.animation(stopped ? nil : AIMotion.curve, value: n.idle)
                VStack(alignment: .leading, spacing: 0) {
                    Text(n.name).font(.system(size: small ? 13 : 13.5, weight: .semibold)).foregroundStyle(n.warn ? S.amber : n.idle && !more ? PK.hex(0xd3deea) : S.ink).truncationMode(.middle)
                    Text(n.note).font(.system(size: 12)).monospacedDigit().foregroundStyle(n.warn ? S.amber : S.ink2)
                }
                .lineLimit(1).minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .coming:
            VStack(alignment: .trailing, spacing: 0) { Text(n.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(n.warn ? S.amber : S.ink); Text(n.note).font(.system(size: 12)).foregroundStyle(S.ink2) }.lineLimit(1).minimumScaleFactor(0.8)
                .padding(.trailing, 12).frame(maxWidth: .infinity, alignment: .trailing)
        case .ports:
            HStack(spacing: small ? 6 : 9) { PKIcon(n.warn ? "exclamationmark.triangle.fill" : "shield", size: 13).foregroundStyle(n.warn ? S.amber : S.edge).frame(width: 14); Text(verbatim: n.name).fontWeight(n.warn ? .semibold : .regular).foregroundStyle(n.warn ? S.amber : S.ink2) }
                .font(.system(size: 12.5)).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Drawing

    private func draw(_ c: inout GraphicsContext, _ size: CGSize, _ lit: Set<String>?, _ nodes: Set<AIPick>?, time t: Double) {
        let edge = S.edgeX * k
        c.fill(Path(CGRect(x: edge, y: 0, width: size.width - edge, height: size.height)), with: .color(S.out))
        // The sky keeps its place when the map gets taller.
        for (x, y, r, o) in AIStars.all where y * 900 < size.height - 6 { c.fill(Path(ellipseIn: CGRect(x: edge + x * (size.width - edge) - r, y: y * 900 - r, width: 2 * r, height: 2 * r)), with: .color(.white.opacity(o))) }
        if mode != .looking {
            motion.step(map, at: t, k: k, jump: stopped)
            for (ai, b) in motion.lanes(at: t) {
                var g = c; g.opacity = b.light * shows(.ai(ai), nodes); let p = Path(roundedRect: b.frame.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 14)
                g.fill(p, with: .color(.white.opacity(0.03))); g.stroke(p, with: .color(PK.hex(0x75ffe4).opacity(0.12)), lineWidth: 1)
            }
        }
        if mode == .normal { lines(&c, lit, t) }
        var e = Path(); e.move(to: CGPoint(x: edge, y: 0)); e.addLine(to: CGPoint(x: edge, y: size.height))
        c.stroke(e, with: .color(S.edge.opacity(0.13)), lineWidth: 9); c.stroke(e, with: .color(S.edge.opacity(0.9)), lineWidth: 1.6)
        if mode != .looking { for (id, card) in motion.cards(at: t) { self.card(c, id, card, nodes, t) } }
    }

    private func card(_ c: GraphicsContext, _ id: AIPick, _ a: AIMotion.Card, _ nodes: Set<AIPick>?, _ t: Double) {
        guard let n = map.node(id) else { return }
        var g = c; g.opacity = a.box.light * shows(id, nodes); let f = a.box.frame, on = picked == id
        func shape(_ d: CGFloat) -> Path { Path(roundedRect: f.insetBy(dx: d, dy: d), cornerRadius: 12 - d) }
        // A soft light around the one that works.
        if a.busy > 0.01 { for (d, o) in [(-9.0, 0.03), (-6, 0.045), (-3, 0.07)] { g.fill(shape(d), with: .color(S.edge.opacity(o * a.busy))) } }
        g.fill(shape(0), with: .color(n.idle ? PK.hex(0x102030) : S.panel)); if a.busy > 0.01 { g.fill(shape(0), with: .color(PK.hex(0x16323f).opacity(a.busy))) }
        g.stroke(shape(0.5), with: .color(on ? S.edge : S.line.opacity(n.idle ? 0.6 : 1)), lineWidth: on ? 1.5 : 1); if a.busy > 0.01, !on { g.stroke(shape(0.75), with: .color(S.edge.opacity(0.6 * a.busy)), lineWidth: 1.5) }
        // The bars follow how hard it works, and lie flat when it does not.
        let moves = !stopped && minute == nil, clock = moves ? t.truncatingRemainder(dividingBy: 100_000) * 3.2 : 4.4, x = f.minX + (small && f.height > 40 ? 9 : 11)
        for b in 0..<5 {
            let at = clock + Double(b) * 0.37, i = Int(at), u = Double(NetGlide.ease(at - Double(i))), p = AIMotion.chance(b + 3 + a.n * 11, i), q = AIMotion.chance(b + 3 + a.n * 11, i + 1), h = 3 + CGFloat(a.level * 17 * (0.18 + 0.82 * (p + (q - p) * u)))
            g.fill(Path(roundedRect: CGRect(x: x + CGFloat(b) * 5, y: f.midY - h / 2, width: 3, height: h), cornerRadius: 1.5), with: .color(S.idle)); if a.busy > 0.01 { g.fill(Path(roundedRect: CGRect(x: x + CGFloat(b) * 5, y: f.midY - h / 2, width: 3, height: h), cornerRadius: 1.5), with: .color(S.edge.opacity(a.busy))) }
        }
    }

    private func lines(_ c: inout GraphicsContext, _ lit: Set<String>?, _ t: Double) {
        var sparks: [NetSpark] = []
        for l in motion.lines(at: t, k: k) {
            let show = l.light * (lit.map { $0.contains(l.f.id) ? 1 : 0.15 } ?? 1); guard show > 0.01 else { continue }
            let model = l.f.id == "model", one = l.f.id == "coming"
            for (out, way) in model ? [(false, l.back)] : one ? [(false, l.back.width >= l.out.width ? l.back : l.out)] : [(true, l.out), (false, l.back)] {
                guard let points = path(l, dy: model || one ? 0 : out ? -4 : 4, t) else { continue }
                let color = model ? S.edge : l.f.warn && (out || one) ? S.amber : out ? S.up : S.down
                var p = Path(); p.addLines(points); c.stroke(p, with: .color(color.opacity(show * (0.2 + (model ? 0.6 : 0.2) * way.lit))), style: StrokeStyle(lineWidth: way.width, lineCap: .round, lineJoin: .round))
                guard !still, l.f.then == nil else { continue }
                for (out, dots) in one ? [(true, l.out.dots), (false, l.back.dots)] : [(out, way.dots)] where !dots.isEmpty {
                    let tone = l.f.warn && (out || one) ? 2 : out ? 0 : 1, from = one ? !out : !out, walk = AIWalk(points)
                    for d in dots { if let at = walk.at(from ? walk.length - d.at : d.at) { sparks.append(NetSpark(at: at, r: d.size * 1.35, tail: 0, tone: tone, light: show * Double(min(1, d.at / 26, (walk.length - d.at) / 26)))) } }
                }
            }
        }
        NetGlow.draw(&c, sparks)
    }

    /// The points of a line, from the AI to the place. The one for a program
    /// that comes in runs from what it uses, along the side, down to its name.
    private func path(_ l: AIMotion.Line, dy: CGFloat, _ t: Double) -> [CGPoint]? {
        guard let a = motion.spot(.ai(l.f.ai), at: t)?.frame else { return nil }
        let via = l.f.program.flatMap { motion.spot($0, at: t) }?.frame; var p: [CGPoint] = []
        func curve(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) { let m = (x0 + x1) / 2; for i in 0...20 { let u = CGFloat(i) / 20, v = 1 - u; p.append(CGPoint(x: v * v * v * x0 + 3 * v * v * u * m + 3 * v * u * u * m + u * u * u * x1, y: v * v * v * y0 + 3 * v * v * u * y0 + 3 * v * u * u * y1 + u * u * u * y1)) } }
        if l.f.id == "coming" {
            guard let end = motion.spot(.coming, at: t)?.frame else { return nil }
            let b = via ?? a, y = b.midY + 11, g = S.gutter * k, r: CGFloat = 14; p.append(CGPoint(x: b.maxX - 4, y: y))
            for i in 0...10 { let u = CGFloat(i) / 10, v = 1 - u; p.append(CGPoint(x: v * v * v * (g - r) + 3 * v * v * u * (g - r / 2) + 3 * v * u * u * g + u * u * u * g, y: v * v * v * y + 3 * v * v * u * y + 3 * v * u * u * (y + r / 2) + u * u * u * (y + r))) }
            p.append(CGPoint(x: g, y: end.minY + 2)); return p
        }
        if l.f.id == "model" { guard let via else { return nil }; curve(a.maxX, a.midY, via.minX, via.midY); return p }
        guard let place = l.f.place.flatMap({ motion.spot($0, at: t) })?.frame else { return nil }
        let middle = (via?.midY ?? l.pass) + dy; curve(a.maxX, a.midY + dy, S.pillX * k, middle); curve((S.pillX + S.pillW) * k, middle, place.minX + 7, place.midY + dy); return p
    }
}

/// Finds the point a given way along a line.
struct AIWalk {
    let points: [CGPoint], sums: [CGFloat]
    var length: CGFloat { sums.last ?? 0 }
    init(_ p: [CGPoint]) { points = p; var s: [CGFloat] = [0]; for i in p.indices.dropFirst() { s.append(s[i - 1] + hypot(p[i].x - p[i - 1].x, p[i].y - p[i - 1].y)) }; sums = p.isEmpty ? [] : s }
    /// nil past either end.
    func at(_ d: CGFloat) -> CGPoint? {
        guard d >= 0, d <= length, points.count > 1 else { return nil }
        let i = max(1, sums.firstIndex { $0 >= d } ?? points.count - 1), u = (d - sums[i - 1]) / max(0.001, sums[i] - sums[i - 1]), a = points[i - 1], b = points[i]
        return CGPoint(x: a.x + (b.x - a.x) * u, y: a.y + (b.y - a.y) * u)
    }
}

private enum AIStars {
    /// Shares of the outside, so they fill a map of any size.
    static let all: [(CGFloat, CGFloat, CGFloat, Double)] = {
        var x: UInt64 = 4; func r() -> CGFloat { x = x &* 6364136223846793005 &+ 1442695040888963407; return CGFloat(x >> 33) / CGFloat(UInt64(1) << 31) }
        return (0..<72).map { _ in (0.05 + r() * 0.93, 0.02 + r() * 0.96, [0.7, 0.7, 1, 1.3][Int(r() * 3.99)], 0.12 + Double(r()) * 0.3) }
    }()
}

/// The past hour as bars. Drag it to see the map as it was.
struct AIRewindBar: View {
    let lines: [Line]; @Binding var minute: Int?; var hour = "Past hour"
    private typealias S = AIStage
    var body: some View {
        let now = FlowWatcher.minute(Date()), first = now - 59
        let per = (0..<60).map { i in lines.reduce(Bytes()) { $0 + ($1.minutes[first + i] ?? Bytes()) } }
        // A single burst would flatten the rest, so bars grow with the square root.
        let top = sqrt(Double(per.map(\.total).max() ?? 0)), shown = minute.map { per[max(0, min(59, $0 - first))] } ?? lines.reduce(Bytes()) { $0 + $1.total }
        HStack(spacing: 18) {
            Text(minute.map { "\(max(0, now - $0)) min ago" } ?? "Live").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(S.ink).frame(width: 80, alignment: .leading)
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
            VStack(alignment: .trailing, spacing: 1) {
                Text(minute == nil ? hour : "That minute").font(.system(size: 12)).foregroundStyle(S.ink2)
                HStack(spacing: 9) { amount("↑", S.up, shown.tx); amount("↓", S.down, shown.rx) }.font(.system(size: 12.5)).monospacedDigit().foregroundStyle(S.ink)
            }
            .fixedSize().accessibilityElement(children: .ignore).accessibilityLabel("\(minute == nil ? hour : "That minute"): \(AIFacts.amount(shown.tx)) out, \(AIFacts.amount(shown.rx)) in")
        }
        .padding(.horizontal, 22).frame(height: 56).background(S.bar)
    }
    private func amount(_ arrow: String, _ color: Color, _ b: UInt64) -> some View { Text("\(Text(arrow).foregroundStyle(color).bold()) \(b == 0 ? "0 MB" : AIFacts.amount(b))") }
}
