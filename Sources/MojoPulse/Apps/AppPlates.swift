import AppKit
import SwiftUI

/// The icon of an app. One that is gone gets its first letter.
struct AppFace: View {
    let path: String, name: String; var size: CGFloat = 32
    private static let glass: [(UInt32, UInt32)] = [(0x7fb0ff, 0x6b57e8), (0xffcf6b, 0xf0883c), (0x66e0c2, 0x1f8f9a), (0x8fa6b8, 0x4a6076), (0xf0a383, 0xc4654a), (0xc89af0, 0x7a4bb5), (0x7fe5a0, 0x259e5c), (0x8abaff, 0x3b74e6), (0xf59ab4, 0xc4507a)]
    var body: some View {
        Group {
            if !path.isEmpty, FileManager.default.fileExists(atPath: path) {
                // Icons come with an empty edge around them.
                Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().interpolation(.high).frame(width: size * 1.21, height: size * 1.21)
            } else {
                let c = Self.glass[name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xffff } % Self.glass.count], shape = RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                shape.fill(LinearGradient(colors: [PK.hex(c.0), PK.hex(c.1)], startPoint: .topLeading, endPoint: .bottomTrailing)).frame(width: size, height: size)
                    .overlay(shape.strokeBorder(.white.opacity(0.2))).overlay(Text(name.prefix(1).uppercased()).font(.system(size: size * 0.5, weight: .bold)).foregroundStyle(.white).shadow(color: .black.opacity(0.25), radius: 1, y: 1))
            }
        }
        .frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// A sign on a colored tile.
struct AppTile: View {
    let icon: String, tone: AroundTone; var size: CGFloat = 30
    var body: some View { RoundedRectangle(cornerRadius: size * 0.29, style: .continuous).fill(tone.back).frame(width: size, height: size).overlay(PKIcon(icon, size: size * 0.47).foregroundStyle(tone.ink)) }
}

/// The app taken apart: one glass plate for who made it, one for what it can do, one for its files.
/// What is new stands on its plate and glows. From the design signed off on 2026-12-28.
struct AppPlates: View {
    enum Size { case tall, wide, mini }
    let path: String, name: String, tone: AroundTone, plates: [AppStory.Plate], pill: (icon: String, text: String)
    var size = Size.tall
    /// An add-on has a sign on glass instead of an icon.
    var glyph: AddOnGlyph?
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var up = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous), light = tone.light, moves = !still && !PageDrawing.on
        let side: CGFloat = [.tall: 128, .wide: 96, .mini: 66][size]!, ys: [CGFloat] = [.tall: [168, 236, 304], .wide: [86, 132, 178], .mini: [77, 104, 131]][size]!, iconY: CGFloat = [.tall: 72, .wide: 34, .mini: 32][size]!, face: CGFloat = [.tall: 64, .wide: 40, .mini: 38][size]!
        GeometryReader { g in
            let w = g.size.width, h = g.size.height, cx: CGFloat = size == .tall ? 118 : size == .wide ? 150 : w / 2, edge = cx + side * 0.866, gap: CGFloat = size == .wide ? 26 : 16
            ZStack(alignment: .topLeading) {
                RadialGradient(stops: [.init(color: Self.back(tone), location: 0), .init(color: PK.hex(0x0d1a26), location: 0.46), .init(color: PK.hex(0x060e17), location: 0.82)], center: UnitPoint(x: cx / max(1, w), y: 0.52), startRadius: 0, endRadius: hypot(max(cx, w - cx), h * 0.52))
                Canvas { c, _ in
                    var beam = Path(); beam.move(to: CGPoint(x: cx - 9, y: iconY + 20)); beam.addLine(to: CGPoint(x: cx - side * 0.62, y: ys[2])); beam.addLine(to: CGPoint(x: cx + side * 0.62, y: ys[2])); beam.addLine(to: CGPoint(x: cx + 9, y: iconY + 20)); beam.closeSubpath()
                    c.fill(beam, with: .linearGradient(Gradient(colors: [light.opacity(0.19), light.opacity(0)]), startPoint: CGPoint(x: cx, y: iconY + 20), endPoint: CGPoint(x: cx, y: ys[2])))
                    for k in [2, 1, 0] where plates.indices.contains(k) {
                        Self.plate(&c, plates[k], CGPoint(x: cx, y: ys[k]), side, seed: UInt64(7 + k * 3))
                        if size != .mini {
                            var l = Path(); l.move(to: CGPoint(x: edge + 1, y: ys[k])); l.addLine(to: CGPoint(x: edge + gap, y: ys[k])); c.stroke(l, with: .color(plates[k].tone.light.opacity(0.7)))
                            c.fill(Path(ellipseIn: CGRect(x: edge - 1.5, y: ys[k] - 2.5, width: 5, height: 5)), with: .color(plates[k].tone.light))
                        }
                    }
                }
                if size != .mini {
                    ForEach(Array(plates.enumerated()), id: \.offset) { k, p in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(p.name).font(.system(size: 12)).foregroundStyle(AIStage.ink2)
                            Text(p.word).font(.system(size: 13, weight: .bold)).foregroundStyle(p.tone == .ok ? AIStage.ink : p.tone.light).lineLimit(2).minimumScaleFactor(0.85)
                        }
                        .frame(width: max(40, w - edge - gap - 7), alignment: .leading).offset(x: edge + gap + 6, y: ys[k] - 17)
                    }
                }
                Group { if let glyph { AddOnFace(glyph, size: face) } else { AppFace(path: path, name: name, size: face) } }.shadow(color: light.opacity(0.75), radius: 13).position(x: cx, y: iconY).offset(y: up ? -4 : 0)
                mark.position(x: size == .wide ? cx : w / 2, y: h - (size == .wide ? 24 : size == .mini ? 26 : 28))
            }
        }
        .background(PK.hex(0x060e17)).clipShape(shape).overlay(shape.strokeBorder(light.opacity(tone == .ok ? 0.2 : 0.33)))
        .floats($up, moves: moves)
        .accessibilityElement(children: .ignore).accessibilityLabel("\(name), \(pill.text). \(plates.map { "\($0.name): \($0.word)" }.joined(separator: ", "))")
    }

    private var mark: some View {
        HStack(spacing: 7) { PKIcon(pill.icon, size: 13); Text(pill.text).font(.system(size: size == .mini ? 12 : 12.5, weight: .semibold)).lineLimit(1).monospacedDigit() }
            .foregroundStyle(tone.light).padding(.horizontal, size == .mini ? 9 : 11).frame(height: size == .mini ? 25 : 28)
            .background(PK.hex(0x07131f).opacity(0.88), in: Capsule(style: .circular)).overlay(Capsule(style: .circular).strokeBorder(tone.light.opacity(0.45))).shadow(color: tone.light.opacity(0.35), radius: 9).fixedSize()
    }
    private static func back(_ t: AroundTone) -> Color { switch t { case .ok: PK.hex(0x14384a); case .say, .none: PK.hex(0x173150); case .warm: PK.hex(0x4b3323); case .bad: PK.hex(0x4c2029) } }
    private static func glass(_ t: AroundTone) -> Color { switch t { case .ok: PK.hex(0x123b40); case .say, .none: PK.hex(0x17324f); case .warm: PK.hex(0x46301f); case .bad: PK.hex(0x4c2029) } }

    /// The same small squares every time.
    private struct Dice { var s: UInt64; mutating func roll() -> Double { s &+= 0x9e3779b97f4a7c15; var z = s; z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9; z = (z ^ (z >> 27)) &* 0x94d049bb133111eb; return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53) } }

    /// One plate. The tour of Add-ons draws with it too.
    static func plate(_ c: inout GraphicsContext, _ p: AppStory.Plate, _ at: CGPoint, _ s: CGFloat, seed: UInt64) {
        let k: CGFloat = 0.40, light = p.tone.light, h = s / 2, box = CGRect(x: -h, y: -h, width: s, height: s), flat = CGAffineTransform(a: 0.866, b: k, c: -0.866, d: k, tx: at.x, ty: at.y)
        let glass = Path(roundedRect: box, cornerRadius: s * 0.13).applying(flat), under = glass.applying(.init(translationX: 0, y: s * 0.055))
        c.fill(under, with: .color(PK.hex(0x050c14))); c.stroke(under, with: .color(light.opacity(0.28)))
        c.fill(glass, with: .linearGradient(Gradient(colors: [Self.glass(p.tone).opacity(0.95), PK.hex(0x0a1724).opacity(0.92)]), startPoint: CGPoint(x: at.x, y: at.y - s * 0.4), endPoint: CGPoint(x: at.x, y: at.y + s * 0.4)))
        c.stroke(glass, with: .color(light.opacity(p.tone == .ok ? 0.62 : 0.95)), lineWidth: 1.4)
        if !p.sign.isEmpty {
            // The maker's seal, flat on the glass.
            var m = c; m.concatenate(flat); m.rotate(by: .degrees(-45)); let z = s * 0.45
            var i = m.resolve(Image(systemName: p.sign)); i.shading = .color(light); let r = i.size, f = z / max(r.width, r.height)
            m.draw(i, in: CGRect(x: -r.width * f / 2, y: -r.height * f / 2, width: r.width * f, height: r.height * f)); return
        }
        let n = 6, q = s / (CGFloat(n) + 1.2), seats = [[(3, 2)], [(1, 4), (4, 1)], [(1, 4), (4, 1), (3, 3)], [(1, 4), (4, 1), (1, 1), (4, 4)]], news = p.news > 0 ? seats[min(p.news, 4) - 1] : []
        var dice = Dice(s: seed), blocks: [CGPoint] = []
        for a in 0..<n { for b in 0..<n {
            let x = (CGFloat(a) - 2.5) * q, y = (CGFloat(b) - 2.5) * q
            if news.contains(where: { $0 == (a, b) }) { blocks.append(CGPoint(x: x, y: y)); _ = dice.roll(); continue }
            let on = dice.roll() < 0.74, o = 0.10 + 0.34 * dice.roll(); guard on else { continue }
            c.fill(Path(roundedRect: CGRect(x: x - q * 0.36, y: y - q * 0.36, width: q * 0.72, height: q * 0.72), cornerRadius: q * 0.16).applying(flat), with: .color((p.tone == .bad ? light : p.tone == .none ? PK.hex(0x8abfff) : PK.hex(0x5df0d8)).opacity(o)))
        } }
        for b in blocks {
            let X = at.x + 0.866 * (b.x - b.y), Y = at.y + k * (b.x + b.y), up = s * 0.17, w = q * 0.72
            func side(_ d: CGFloat) -> Path { var f = Path(); f.move(to: CGPoint(x: X + d * 0.866 * w, y: Y - up)); f.addLine(to: CGPoint(x: X, y: Y - up + k * w)); f.addLine(to: CGPoint(x: X, y: Y + k * w)); f.addLine(to: CGPoint(x: X + d * 0.866 * w, y: Y)); f.closeSubpath(); return f }
            c.fill(Path(CGRect(x: X - w * 0.72, y: Y - up * 2.5, width: w * 1.44, height: up * 2.5)), with: .linearGradient(Gradient(colors: [light.opacity(0), light.opacity(0.55)]), startPoint: CGPoint(x: X, y: Y - up * 2.5), endPoint: CGPoint(x: X, y: Y)))
            c.fill(side(-1), with: .color(Self.mix(p.tone, 0.62))); c.fill(side(1), with: .color(Self.mix(p.tone, 0.38)))
            var top = Path(); top.move(to: CGPoint(x: X, y: Y - up - k * w)); top.addLine(to: CGPoint(x: X + 0.866 * w, y: Y - up)); top.addLine(to: CGPoint(x: X, y: Y - up + k * w)); top.addLine(to: CGPoint(x: X - 0.866 * w, y: Y - up)); top.closeSubpath()
            c.fill(top, with: .color(light))
        }
    }
    /// The sides of a block, in the shade.
    private static func mix(_ t: AroundTone, _ o: Double) -> Color { t.light.opacity(o) }
}

/// The updates of two weeks on one flowing line, each app standing where its update came.
struct AppRiver: View {
    let spots: (Double) -> [AppNews.Spot], open: (String) -> Void
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height, x0 = 34.0, span = max(1, w - 68), all = spots(span)
            let y = { (t: Double) in Double(h) - 62 + sin(t * 60 * 0.42) * 5 + sin(t * 60 * 0.17 + 1) * 4 }
            ZStack(alignment: .topLeading) {
                Canvas { c, _ in
                    let flow = GraphicsContext.Shading.linearGradient(Gradient(stops: [.init(color: PK.hex(0x5df0d8).opacity(0.1), location: 0), .init(color: PK.hex(0x5df0d8), location: 0.25), .init(color: PK.hex(0x8abfff), location: 0.7), .init(color: PK.hex(0xbf9ef9), location: 1)]), startPoint: CGPoint(x: x0, y: 0), endPoint: CGPoint(x: x0 + span, y: 0))
                    for (off, wide, o) in [(-9.0, 1.0, 0.22), (-4, 1, 0.35), (0, 9, 0.10), (0, 2.2, 1), (5, 1, 0.35), (10, 1, 0.2)] {
                        var p = Path(); for k in 0...120 { let t = Double(k) / 120, at = CGPoint(x: x0 + span * t, y: y(t) + off * sin((x0 + span * t) / w * 7 + 1)); if k == 0 { p.move(to: at) } else { p.addLine(to: at) } }
                        c.opacity = o; c.stroke(p, with: flow, style: StrokeStyle(lineWidth: wide, lineCap: .round, lineJoin: .round))
                    }
                    c.opacity = 1
                    for s in all {
                        let at = CGPoint(x: x0 + span * s.x, y: y(s.x)), light = s.tone.light
                        if let up = s.up {
                            var l = Path(); let top = CGPoint(x: at.x + s.aside, y: at.y - up); l.move(to: CGPoint(x: top.x, y: top.y + 18)); l.addLine(to: at); c.stroke(l, with: .linearGradient(Gradient(colors: [light.opacity(0.15), light]), startPoint: CGPoint(x: top.x, y: top.y + 18), endPoint: at), lineWidth: 1.5)
                            if s.tone != .ok { c.stroke(Path(ellipseIn: CGRect(x: top.x - 25, y: top.y - 25, width: 50, height: 50)), with: .color(light), style: StrokeStyle(lineWidth: 1.5, dash: [3, 5])) }
                        }
                        c.fill(Path(ellipseIn: CGRect(x: at.x - 9, y: at.y - 9, width: 18, height: 18)), with: .color(light.opacity(0.22))); c.fill(Path(ellipseIn: CGRect(x: at.x - 4, y: at.y - 4, width: 8, height: 8)), with: .color(light))
                    }
                }
                .accessibilityHidden(true)
                ForEach(all.filter { $0.up != nil }) { s in
                    Button { open(s.app) } label: { AppFace(path: s.path, name: s.name, size: 34).shadow(color: s.tone.light.opacity(0.6), radius: 9).contentShape(Rectangle()) }
                        .buttonStyle(.plain).help(s.about).accessibilityLabel(s.about).position(x: x0 + span * s.x + s.aside, y: y(s.x) - (s.up ?? 0))
                }
                HStack { Text("2 weeks ago"); Spacer(); Text("Last week"); Spacer(); Text("today") }.font(.system(size: 12)).foregroundStyle(PK.hex(0x8ea2b7)).padding(.horizontal, x0).frame(width: w).offset(y: h - 29)
            }
        }
    }
}
