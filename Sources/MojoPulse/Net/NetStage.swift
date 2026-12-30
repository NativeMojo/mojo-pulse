import AIModel
import AppKit
import SwiftUI

/// One moving dot, before it is drawn.
struct NetSpark { var at: CGPoint, r: CGFloat, tail: Int, tone: Int, light = 1.0 }

/// Draws light: many soft dots of one color in a few passes, so a busy network
/// costs little more to draw than a quiet one.
enum NetGlow {
    static let tones = [AIStage.up, AIStage.down, AIStage.amber, AIStage.edge]
    private static let rings: [(size: CGFloat, alpha: Double)] = [(1, 0.09), (0.72, 0.13), (0.46, 0.3), (0.27, 0.62)]
    /// One dot of each color, drawn once. Placing a picture costs far less than
    /// working out five circles for every dot, 24 times a second.
    @MainActor private static let pictures: [Image] = tones.map { tone in
        let side = 64.0, i = NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
            func circle(_ k: CGFloat, _ color: NSColor) { color.setFill(); NSBezierPath(ovalIn: NSRect(x: side / 2 * (1 - k), y: side / 2 * (1 - k), width: side * k, height: side * k)).fill() }
            for r in rings { circle(r.size, NSColor(tone).withAlphaComponent(r.alpha)) }
            circle(0.17, NSColor.white.withAlphaComponent(0.8)); return true
        }
        guard let whole = i.cgImage(forProposedRect: nil, context: nil, hints: [.ctm: AffineTransform(scale: 2)]) else { return Image(nsImage: i) }
        return Image(decorative: whole, scale: 1)
    }
    /// For small maps: a clear white middle with little glow, so a dot of a few points still reads as one.
    @MainActor private static let crisp: [Image] = tones.map { tone in
        let side = 48, color = NSColor(tone), stops: [(CGFloat, NSColor)] = [(0, .white), (0.2, .white), (0.36, color), (0.6, color.withAlphaComponent(0.28)), (1, color.withAlphaComponent(0))]
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let b = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let g = CGGradient(colorsSpace: space, colors: stops.map { ($0.1.usingColorSpace(.sRGB) ?? $0.1).cgColor } as CFArray, locations: stops.map(\.0)) else { return Image(systemName: "circle.fill") }
        let m = CGPoint(x: side / 2, y: side / 2); b.drawRadialGradient(g, startCenter: m, startRadius: 0, endCenter: m, endRadius: CGFloat(side) / 2, options: [])
        return b.makeImage().map { Image(decorative: $0, scale: 1) } ?? Image(systemName: "circle.fill")
    }
    @MainActor static func draw(_ c: inout GraphicsContext, _ all: [NetSpark], crisp: Bool = false) {
        // Ten steps of brightness for each color.
        var sets = Array(repeating: [NetSpark](), count: tones.count * 11)
        for s in all { sets[s.tone * 11 + max(0, min(10, Int(((1 - Double(s.tail) * 0.2) * s.light * 10).rounded())))].append(s) }
        for tone in tones.indices { let picture = c.resolve((crisp ? Self.crisp : pictures)[tone]); for step in 1...10 {
            let mine = sets[tone * 11 + step]; guard !mine.isEmpty else { continue }
            var g = c; g.opacity = Double(step) * (crisp ? 0.1 : 0.095)
            for s in mine { g.draw(picture, in: CGRect(x: s.at.x - s.r, y: s.at.y - s.r, width: 2 * s.r, height: 2 * s.r)) }
        } }
    }
    @MainActor static func dot(_ c: inout GraphicsContext, _ at: CGPoint, _ r: CGFloat, tone: Int) { draw(&c, [NetSpark(at: at, r: r, tail: 0, tone: tone)]) }
}

/// Made-up stars, the same ones every time.
enum NetStars {
    static let all: [(x: CGFloat, y: CGFloat, r: CGFloat, o: Double)] = {
        var x: UInt64 = 8; func r() -> CGFloat { x = x &* 6364136223846793005 &+ 1442695040888963407; return CGFloat(x >> 33) / CGFloat(UInt64(1) << 31) }
        return (0..<90).map { _ in (r(), 0.01 + r() * 0.98, [0.7, 0.7, 1, 1.3][Int(r() * 3.99)], 0.1 + Double(r()) * 0.3) }
    }()
    static func draw(_ c: inout GraphicsContext, _ b: CGRect, count: Int = 90) {
        for s in all.prefix(count) { c.fill(Path(ellipseIn: CGRect(x: b.minX + s.x * b.width - s.r, y: b.minY + s.y * b.height - s.r, width: 2 * s.r, height: 2 * s.r)), with: .color(.white.opacity(s.o))) }
    }
}

/// Apps on the left, the ways out in the middle, and the places on the right.
struct NetStage<Popup: View, Over: View>: View {
    let flow: NetFlow; let book: NetBook; @Binding var picked: NetPick?; var moving = true
    /// How long a line that went quiet stays. Not at all when looking back at one minute.
    var hold = NetMotion.hold
    @ViewBuilder var popup: (NetPick) -> Popup
    @ViewBuilder var over: () -> Over
    @State private var popupSize = CGSize.zero
    @State private var motion = NetMotion()
    /// The last lines are still fading.
    @State private var ending = true
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.isSeen) private var seen
    private typealias S = AIStage
    private var stopped: Bool { still || PageDrawing.on }
    private struct Row: Equatable { let id: NetPick, y: CGFloat, half: CGFloat, on: Bool }

    var body: some View {
        let x = flow.across, lit = picked.map(flow.related), runs = !stopped && (moving || ending)
        let rows = (flow.apps + flow.places).map { Row(id: $0.id, y: $0.y, half: 0, on: $0.on) } + flow.gates.map { Row(id: $0.id, y: $0.y, half: $0.half, on: true) }
        ZStack(alignment: .topLeading) {
            HStack(spacing: 0) { S.mac; S.out }
            TimelineView(.animation(minimumInterval: 1 / PageDrawing.rate, paused: !runs || !seen)) { t in
                let time = stopped ? 7.3 : t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 100_000)
                Canvas { c, size in draw(&c, lit, time, runs: runs) }
            }
            .accessibilityHidden(true).contentShape(Rectangle()).onTapGesture { picked = nil }
            label("On your Mac").offset(x: x.left, y: 11); label("Outside").offset(x: x.right, y: 11)
            ZStack(alignment: .topLeading) {
                ForEach(flow.gates) { g in gate(g, lit) }
                ForEach(flow.apps) { n in card(n, lit, x).offset(x: x.left, y: n.y - 24) }
                ForEach(flow.places) { n in card(n, lit, x).offset(x: x.right, y: n.y - 24) }
            }
            .animation(stopped || !seen ? nil : NetMotion.curve, value: rows)
            over()
            if let p = picked, exists(p) { open(p, x) }
        }
        .frame(width: flow.size.width, height: flow.size.height, alignment: .topLeading)
        // Drawn for the width measured last, which must not stop the window getting smaller.
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
        .onExitCommand { picked = nil }
        .task(id: moving) { if moving { ending = true } else { try? await Task.sleep(for: .seconds(3)); if !Task.isCancelled { ending = false } } }
        .accessibilityElement(children: .contain).accessibilityLabel("Apps on this Mac and where they connect")
    }

    private func label(_ t: String) -> some View { Text(t).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(S.ink2).allowsHitTesting(false) }
    private func exists(_ p: NetPick) -> Bool { flow.apps.contains { $0.id == p } || flow.places.contains { $0.id == p } || flow.gates.contains { $0.id == p } }

    // MARK: Things to click

    private func shows(_ id: NetPick, on: Bool, _ lit: Set<NetPick>?) -> Double { lit.map { $0.contains(id) ? 1 : 0.28 } ?? (on ? 1 : 0.42) }

    private func card(_ n: NetFlow.Node, _ lit: Set<NetPick>?, _ x: NetFlow.Across) -> some View {
        let on = picked == n.id, shape = RoundedRectangle(cornerRadius: 13, style: .continuous), place = isPlace(n.id), narrow = flow.size.width < 800
        return Button { picked = on ? nil : n.id } label: {
            HStack(spacing: 9) {
                if place { PlaceLight(color: n.odd ? S.amber : S.edge) } else if case .app(let k) = n.id { NetIcon(app: book.apps[k], name: n.name, size: 28, odd: n.odd) } else { NetIcon(letters: "+\(flow.foldedApps.count)", size: 28) }
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: n.name).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(S.ink).truncationMode(place && n.name.contains(".") ? .middle : .tail)
                    Group { if place { Text(verbatim: n.sub).foregroundStyle(n.odd ? S.amber : S.ink2) } else { NetRateCount(bytes: n.bytes, short: narrow, moving: !stopped) } }.font(.system(size: 11.5)).foregroundStyle(S.ink2).minimumScaleFactor(0.85)
                }
                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 11).frame(width: x.card, height: 48)
            .background(n.odd ? PK.hex(0x3a281d) : place ? PK.hex(0x0d1e2e).opacity(0.8) : S.panel, in: shape).overlay(shape.strokeBorder(on ? S.edge : n.odd ? S.amber : S.line, lineWidth: on ? 1.5 : 1)).contentShape(shape)
        }
        .buttonStyle(.plain).opacity(shows(n.id, on: n.on, lit)).animation(.easeOut(duration: 0.18), value: picked)
        .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton).accessibilityLabel(place ? "\(n.name), \(n.sub)" : "\(n.name), \(NetFacts.rate(n.bytes.rx)) in, \(NetFacts.rate(n.bytes.tx)) out").accessibilityHint("Shows details").accessibilityAction { picked = on ? nil : n.id }
    }
    private func isPlace(_ p: NetPick) -> Bool { switch p { case .place, .morePlaces: true; default: false } }

    private func gate(_ g: NetFlow.Gate, _ lit: Set<NetPick>?) -> some View {
        let on = picked == g.id
        return Button { picked = on ? nil : g.id } label: {
            VStack(spacing: 0) { Text(verbatim: g.name).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(S.ink); Text(g.sub).font(.system(size: 11.5)).foregroundStyle(S.ink2) }
                .lineLimit(1).padding(.horizontal, 13).padding(.top, 4).padding(.bottom, 5)
                .background(S.mac.opacity(0.9), in: RoundedRectangle(cornerRadius: 15, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(on ? S.edge : S.line, lineWidth: on ? 1.5 : 1)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).fixedSize().opacity(shows(g.id, on: true, lit)).frame(width: 260, height: 40).position(x: flow.across.wall, y: g.y - g.half - 29)
        .accessibilityLabel("\(g.name), \(g.sub)").accessibilityHint("Shows details")
    }

    /// Beside what was clicked, and over the strip below when it is tall.
    private func open(_ p: NetPick, _ x: NetFlow.Across) -> some View {
        let y = (flow.apps + flow.places).first { $0.id == p }?.y ?? flow.gates.first { $0.id == p }?.y ?? 300, left = isPlace(p) ? x.right - 14 - popupSize.width : p.isWay ? x.wall + 44 : x.left + x.card + 14
        let top = max(8, min(y - 60, flow.size.height + 96 - popupSize.height)), at = min(max(20, y - top), max(20, popupSize.height - 24)), fits = left >= 6 && left + popupSize.width <= flow.size.width - 6
        let ox = min(max(6, left), max(6, flow.size.width - popupSize.width - 6))
        return popup(p).environment(\.aiPopupSpot, AIPopupSpot(origin: CGPoint(x: ox, y: top), arrow: fits ? (isPlace(p) ? .right : .left) : nil, at: at))
            .onGeometryChange(for: CGSize.self) { $0.size } action: { popupSize = $0 }.fixedSize().offset(x: ox, y: top).animation(stopped ? nil : NetMotion.curve, value: y).opacity(popupSize == .zero ? 0 : 1).id(p)
    }

    // MARK: Drawing

    private func draw(_ c: inout GraphicsContext, _ lit: Set<NetPick>?, _ t: Double, runs: Bool) {
        let wall = flow.across.wall, h = flow.size.height; if runs { motion.step(flow, at: t, hold: hold) }
        let (lines, rings, crowd) = runs ? (motion.lines(at: t), motion.rings(at: t), motion.crowd(at: t)) : NetMotion.still(flow, run: t)
        NetStars.draw(&c, CGRect(x: wall + 14, y: 0, width: flow.size.width - wall - 18, height: h), count: 60)
        // The wall between the Mac and everything else, open only at the ways out.
        var y: CGFloat = 0; for g in rings + [NetMotion.Ring(way: NetWay(kind: .local, name: ""), y: h, half: 0)] {
            if g.y - g.half > y { let p = Path { $0.move(to: CGPoint(x: wall, y: y)); $0.addLine(to: CGPoint(x: wall, y: g.y - g.half)) }; c.stroke(p, with: .color(S.edge.opacity(0.1)), lineWidth: 9); c.stroke(p, with: .color(S.edge.opacity(0.55)), lineWidth: 1.3) }; y = g.y + g.half
        }
        for g in rings { ring(&c, g, lit, t, front: false) }
        var light = c; light.blendMode = .plusLighter; var sparks: [NetSpark] = []
        for l in lines {
            let s = l.s, on = flow.contains(s, picked), k = (on ? 1 : 0.1) * l.light, out = l.out, back = l.back, gap = (out + back) / 4 + 1
            for (w, dy, dir, tone) in [(out, -gap * min(1, back), 1.0, s.odd ? 2 : 0), (back, gap * min(1, out), -1.0, 1)] as [(CGFloat, CGFloat, Double, Int)] where w > 0.05 {
                let whole = curve(s, dy), line = l.grown < 1 ? whole.trimmedPath(from: 0, to: l.grown) : whole, color = NetGlow.tones[tone]
                light.stroke(line, with: .color(color.opacity(0.13 * k)), style: StrokeStyle(lineWidth: w * 2.1, lineCap: .round)); light.stroke(line, with: .color(color.opacity(0.3 * k)), style: StrokeStyle(lineWidth: w, lineCap: .round)); light.stroke(line, with: .color(color.opacity(0.5 * k)), lineWidth: 0.8)
                guard on else { continue }
                for d in NetMotion.dots(l, wide: w, crowd: crowd) {
                    let wob = sin(Double(d.n) * 12.9 + Double(l.seed)) * w * 0.3
                    for e in 0..<5 { let u = d.at - Double(e) * 0.0075; if u < 0 { break }; let v = dir > 0 ? u : 1 - u; if v > l.grown { continue }; var p = at(s, v); p.y += dy + wob; sparks.append(NetSpark(at: p, r: (4.2 + w * 0.42) * (1 - CGFloat(e) * 0.15), tail: e, tone: tone, light: l.light * d.light)) }
                }
            }
        }
        NetGlow.draw(&light, sparks)
        for g in rings { ring(&c, g, lit, t, front: true) }
    }

    private func curve(_ s: NetFlow.Stream, _ dy: CGFloat) -> Path {
        let x = flow.across, a = x.left + x.card, b = x.wall, d = x.right, k = flow.size.width < 800 ? 0.55 : 1.0
        return Path { p in
            p.move(to: CGPoint(x: a, y: s.y1 + dy)); p.addCurve(to: CGPoint(x: b, y: s.gy + dy), control1: CGPoint(x: a + 120 * k, y: s.y1 + dy), control2: CGPoint(x: b - 130 * k, y: s.gy + dy))
            p.addCurve(to: CGPoint(x: d, y: s.y2 + dy), control1: CGPoint(x: b + 130 * k, y: s.gy + dy), control2: CGPoint(x: d - 120 * k, y: s.y2 + dy))
        }
    }
    /// A point along the line: 0 is the app, 1 the place.
    private func at(_ s: NetFlow.Stream, _ u: Double) -> CGPoint {
        let x = flow.across, a = x.left + x.card, b = x.wall, d = x.right, k = flow.size.width < 800 ? 0.55 : 1.0, first = u < 0.5, t = CGFloat(first ? u * 2 : u * 2 - 1), v = 1 - t
        func bez(_ p: CGFloat, _ q: CGFloat, _ r: CGFloat, _ s: CGFloat) -> CGFloat { v * v * v * p + 3 * v * v * t * q + 3 * v * t * t * r + t * t * t * s }
        return first ? CGPoint(x: bez(a, a + 120 * k, b - 130 * k, b), y: bez(s.y1, s.y1, s.gy, s.gy)) : CGPoint(x: bez(b, b + 130 * k, d - 120 * k, d), y: bez(s.gy, s.gy, s.y2, s.y2))
    }

    private func ring(_ c: inout GraphicsContext, _ g: NetMotion.Ring, _ lit: Set<NetPick>?, _ t: Double, front: Bool) {
        guard g.half > 1, g.light > 0 else { return }
        var c = c; c.opacity = g.light
        let on = lit?.contains(.way(g.way)) ?? true, wall = flow.across.wall, wide = g.half * 0.24 + 5
        func oval(_ d: CGFloat) -> CGRect { CGRect(x: wall - wide - d * 0.5, y: g.y - g.half - d, width: 2 * (wide + d * 0.5), height: 2 * (g.half + d)) }
        if !front { c.fill(Path(ellipseIn: oval(0)), with: .radialGradient(Gradient(colors: [S.edge.opacity(on ? 0.17 : 0.05), S.edge.opacity(0.02)]), center: CGPoint(x: wall, y: g.y), startRadius: 2, endRadius: g.half)) }
        for (i, (d, w, o)) in ([(0, 7, 0.13), (0, 2.2, 0.95), (5.5, 0.9, 0.5), (-4.5, 0.8, 0.4)] as [(CGFloat, CGFloat, Double)]).enumerated() {
            // Half behind the streams and half in front, so they go through it.
            let r = oval(d), half = Path { p in p.addArc(center: .zero, radius: 1, startAngle: .degrees(front ? -90 : 90), endAngle: .degrees(front ? 90 : 270), clockwise: false) }.applying(CGAffineTransform(translationX: r.midX, y: r.midY).scaledBy(x: r.width / 2, y: r.height / 2))
            c.stroke(half, with: .color(S.edge.opacity((on ? 1 : 0.28) * o * (front ? 1 : 0.6))), style: StrokeStyle(lineWidth: w, dash: i > 1 ? [9, 6] : [], dashPhase: t * (i == 2 ? 11 : -8)))
        }
    }
}
extension NetPick { var isWay: Bool { if case .way = self { true } else { false } } }

private struct PlaceLight: View {
    let color: Color
    var body: some View { Circle().fill(color).frame(width: 10, height: 10).background(Circle().fill(color.opacity(0.18)).frame(width: 18, height: 18)).shadow(color: color, radius: 6).frame(width: 14) }
}

/// "↓ 1.2 MB/s  ↑ 64 KB/s"
enum NetRate {
    static func both(_ b: Bytes, stage: Bool = true) -> Text { down(stage) + Text(verbatim: " \(NetFacts.rate(b.rx))\u{2002}") + up(stage) + Text(verbatim: " \(NetFacts.rate(b.tx))") }
    /// The bigger of the two, where there is no room for both.
    static func one(_ b: Bytes) -> Text { b.rx >= b.tx ? down(true) + Text(verbatim: " \(NetFacts.rate(b.rx))") : up(true) + Text(verbatim: " \(NetFacts.rate(b.tx))") }
    private static func down(_ s: Bool) -> Text { Text("↓").foregroundStyle(s ? AIStage.down : PK.down) }
    private static func up(_ s: Bool) -> Text { Text("↑").foregroundStyle(s ? AIStage.up : PK.up) }
}

/// The app's own icon, or a letter on its color for programs without one.
struct NetIcon: View {
    var app: NetApp?, letters: String, size: CGFloat = 26, odd = false
    init(app: NetApp?, name: String, size: CGFloat = 26, odd: Bool = false) { self.app = app; letters = Self.letters(name); self.size = size; self.odd = odd }
    init(letters: String, size: CGFloat = 26) { self.letters = letters; self.size = size }

    static let colors = [PK.hex(0x3d8fe6), PK.hex(0x17a98a), PK.hex(0xa47bf0), PK.hex(0x4c6fe0), PK.hex(0xd4688a)], other = PK.hex(0x6f8599)
    static func color(_ a: NetApp?) -> Color { a?.slot.flatMap { colors.indices.contains($0) ? colors[$0] : nil } ?? other }
    static func letters(_ n: String) -> String {
        let w = n.split(separator: " "); if n.hasPrefix("i"), let c = n.dropFirst().first, c.isUppercase { return "i\(c)" }
        return w.count == 2 && w[1].first?.isUppercase == true && n.count < 14 ? "\(w[0].prefix(1))\(w[1].prefix(1))" : String(n.prefix(1))
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
        Group {
            if let i = app.flatMap(NetIcons.icon) { Image(nsImage: i).resizable().interpolation(.high).frame(width: size, height: size) } else {
                Text(verbatim: letters).font(.system(size: size * 0.42, weight: .bold)).foregroundStyle(.white).frame(width: size, height: size)
                    .background(LinearGradient(colors: [odd ? PK.hex(0x6b4a35) : Self.color(app), (odd ? PK.hex(0x6b4a35) : Self.color(app)).opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing), in: shape)
                    .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.22)).frame(height: 1).padding(.horizontal, size * 0.2) }
            }
        }
        .overlay { if odd { shape.strokeBorder(AIStage.amber, lineWidth: 1.5).padding(-1) } }.accessibilityHidden(true)
    }
}

@MainActor enum NetIcons {
    private static var kept: [String: NSImage?] = [:]
    /// Parts of macOS that people know as an app.
    private static let apps = ["Time Machine", "App Store", "Weather", "Maps", "Find My", "Mail", "Messages", "FaceTime", "Photos"]
    static func icon(_ a: NetApp) -> NSImage? {
        if let k = kept[a.key] { return k }
        let known = a.key.hasPrefix("macos:") ? apps.first { a.name == $0 }.map { "/System/Applications/\($0).app" } ?? (a.name == "iCloud Photos" ? "/System/Applications/Photos.app" : a.name.hasPrefix("iMessage") ? "/System/Applications/Messages.app" : nil) : nil
        let file = known ?? NetFacts.file(a.path), i = file.hasSuffix(".app") && FileManager.default.fileExists(atPath: file) ? NSWorkspace.shared.icon(forFile: file) : nil
        kept[a.key] = i; return i
    }
}
