import SwiftUI

/// The connection as one stream of light, from this Mac to the internet. It gets
/// narrow and amber where something is slow, and stops where nothing answers.
struct PathStage: View {
    let picture: PathPicture
    @State private var motion = PathMotion()

    var body: some View {
        StageBand(label: "Your connection", draw: { c, size, t in motion.draw(&c, picture, size, t) }) { width in
            StageHead(head: picture.head)
            let at = PathShape.across(width), step = at[1] - at[0], small = width < 800, room = min(190, step - (small ? 10 : 8))
            ForEach(0..<5, id: \.self) { i in
                let n = picture.nodes[i], tone = tone(n.state)
                VStack(spacing: 0) {
                    Text(verbatim: n.name).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(AIStage.ink).truncationMode(.middle)
                    Text(verbatim: n.sub.isEmpty ? " " : n.sub).font(.system(size: 11.5)).foregroundStyle(AIStage.ink2)
                }
                .lineLimit(1).frame(width: room, height: 44, alignment: .bottom).opacity(n.state == .wait ? 0.6 : 1).position(x: at[i], y: 110)
                if !n.value.isEmpty {
                    VStack(spacing: 0) {
                        Text(verbatim: n.value).font(.system(size: small ? 17 : 20, weight: .bold)).kerning(-0.3).monospacedDigit().foregroundStyle(tone).minimumScaleFactor(0.7)
                        Text(verbatim: n.caption.isEmpty ? " " : n.caption).font(.system(size: 11.5)).foregroundStyle(AIStage.ink2).minimumScaleFactor(0.85)
                    }
                    .lineLimit(1).frame(width: i == 4 ? min(room, 2 * (width - at[4]) - 16) : room).position(x: at[i], y: 326)
                }
            }
            end("laptopcomputer", StageTone.edge.color).position(x: at[0], y: PathShape.middle)
            end("globe", picture.nodes[4].state == .ok ? AIStage.up : tone(picture.nodes[4].state)).position(x: at[4], y: PathShape.middle)
            VStack(spacing: 0) {
                Spacer()
                if !picture.foot.isEmpty { foot.padding(.horizontal, 22).padding(.bottom, 13) }
                if let p = picture.progress { bar(p) }
            }
            .frame(maxWidth: .infinity)
        }
        .accessibilityValue(picture.spoken)
    }

    private func tone(_ s: PathPicture.State) -> Color { switch s { case .ok: AIStage.ink; case .slow: AIStage.amber; case .out: StageTone.red.color; case .wait: AIStage.ink2; case .now: AIStage.edge } }

    private func end(_ icon: String, _ c: Color) -> some View {
        let shape = RoundedRectangle(cornerRadius: 17, style: .continuous)
        return Image(systemName: icon).font(.system(size: 23, weight: .regular)).foregroundStyle(c).frame(width: 54, height: 54)
            .background { shape.fill(PK.hex(0x0b1c2a)); shape.fill(LinearGradient(stops: [.init(color: c.opacity(0.2), location: 0), .init(color: .clear, location: 0.7)], startPoint: .topLeading, endPoint: .bottomTrailing)) }
            .overlay(shape.strokeBorder(c.opacity(0.67), lineWidth: 1.5)).shadow(color: c.opacity(0.4), radius: 11).accessibilityHidden(true)
    }

    private var foot: some View {
        HStack(spacing: 26) {
            ForEach(picture.foot.indices, id: \.self) { i in
                let f = picture.foot[i]
                HStack(spacing: 5) { if let a = f.arrow { Text(a == .down ? "↓" : "↑").foregroundStyle(a == .down ? AIStage.down : AIStage.up) }; Text(f.text).foregroundStyle(AIStage.ink2) }
            }
        }
        .font(.system(size: 12.5)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity)
    }

    private func bar(_ p: Double) -> some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                AIStage.line.opacity(0.4)
                LinearGradient(colors: [AIStage.edge, AIStage.down], startPoint: .leading, endPoint: .trailing).frame(width: g.size.width * min(1, max(0, p))).shadow(color: AIStage.edge, radius: 7).animation(PageDrawing.on ? nil : .linear(duration: 0.35), value: p)
            }
        }
        .frame(height: 4).accessibilityElement().accessibilityLabel("Test").accessibilityValue("\(Int(p * 100)) percent done")
    }
}

/// Where the five steps sit, and the outline of the stream between them.
struct PathShape {
    static let middle: CGFloat = 222
    static func across(_ width: CGFloat) -> [CGFloat] { let inset = width >= 902 ? 92 + (width - 902) * 0.1 : max(52, 60 + (width - 642) * 32 / 260); return (0..<5).map { inset + (width - 2 * inset) * CGFloat($0) / 4 } }
    /// How wide the stream is at a step, and how narrow it gets there.
    static func half(_ s: PathPicture.State) -> Double { switch s { case .ok, .now: 46; case .slow: 13; case .out: 34; case .wait: 40 } }
}

/// Keeps the outline between frames, so a step that slows down narrows in front
/// of the user's eyes instead of jumping.
@MainActor final class PathMotion {
    private var half: [Double] = [], slow: [Double] = [], last = 0.0

    private func settle(_ p: PathPicture, _ t: Double) {
        let h = p.nodes[1...3].map { PathShape.half($0.state) }, s = p.nodes[1...3].map { $0.state == .slow ? 1.0 : 0 }
        if half.count != 3 || PageDrawing.on || abs(t - last) > 2 { half = h; slow = s } else { let k = 1 - exp(-max(0, t - last) * 4); for i in 0..<3 { half[i] += (h[i] - half[i]) * k; slow[i] += (s[i] - slow[i]) * k } }
        last = t
    }

    func draw(_ c: inout GraphicsContext, _ p: PathPicture, _ size: CGSize, _ t: Double) {
        settle(p, t)
        let small = size.width < 800, scale = small ? 0.8 : 1, cy = Double(PathShape.middle), at = PathShape.across(size.width).map(Double.init), states = p.nodes[1...3].map(\.state)
        // The stream starts and ends at the edges of the two outer tiles.
        let xs = [at[0] + 26, at[1], at[2], at[3], at[4] - 26], hs = [9] + half.map { $0 * scale } + [9], x0 = xs[0], x1 = xs[4]
        let cut = states.firstIndex(of: .out), end = cut.map { xs[$0 + 1] } ?? x1, lit = states.firstIndex(of: .wait).map { xs[$0 + 1] } ?? x1, stop = min(end, lit) + 2
        func near(_ x: Double) -> Double { (0..<3).reduce(0) { max($0, slow[$1] * (1 - min(1, abs(x - xs[$1 + 1]) / 92))) } }
        func height(_ x: Double) -> Double { var i = 0; while i < 3, x > xs[i + 1] { i += 1 }; return hs[i] + (hs[i + 1] - hs[i]) * smooth((x - xs[i]) / (xs[i + 1] - xs[i])) }
        func tone(_ x: Double) -> StageTone {
            let u = (x - x0) / (x1 - x0), base = u < 0.5 ? StageTone.edge.mixed(.down, u * 2) : StageTone.down.mixed(.up, u * 2 - 1); return base.mixed(.amber, smooth(near(x) * 1.25))
        }
        let strands = 24
        func y(_ j: Int, _ x: Double, _ h: Double, _ k: Double) -> Double { let o = Double(j) / Double(strands - 1) * 2 - 1, d = Double(j); return cy + o * h * 0.84 + sin(x * 0.019 + d * 0.83 + t * 0.75) * h * 0.12 + sin(x * 0.047 - d * 1.7 + t * 1.3) * (h * 0.05 + k * 2.2) }

        NetStars.draw(&c, CGRect(origin: .zero, size: size), count: 70)
        for i in 0..<3 { ring(&c, xs[i + 1], cy, states[i], scale, t, front: false) }

        var light = c; light.blendMode = .plusLighter
        // The strands. One color runs along all of them, so each is a single stroke.
        let columns = Int(((x1 - x0) / 11).rounded(.up)), points = (0...columns).map { x0 + (x1 - x0) * Double($0) / Double(columns) }, outline = points.map { (x: $0, h: height($0), k: near($0)) }
        let shade = GraphicsContext.Shading.linearGradient(Gradient(stops: outline.map { .init(color: tone($0.x).color, location: ($0.x - x0) / (x1 - x0)) }), startPoint: CGPoint(x: x0, y: 0), endPoint: CGPoint(x: x1, y: 0))
        for main in [true, false] {
            var on = Path(), off = Path()
            for j in 0..<strands where (j % 5 == 0) == main {
                var started = false, after = false
                for p in outline {
                    let at = CGPoint(x: p.x, y: y(j, p.x, p.h, p.k))
                    if p.x <= stop { started ? on.addLine(to: at) : on.move(to: at); started = true } else if j % 4 == 0 { after ? off.addLine(to: at) : off.move(to: at); after = true }
                }
            }
            light.stroke(on, with: shade, style: StrokeStyle(lineWidth: main ? 1.7 : 1, lineCap: .round, lineJoin: .round)); _ = main
            if !off.isEmpty { c.stroke(off, with: .color(AIStage.ink2.opacity(0.14)), style: StrokeStyle(lineWidth: 1, dash: [11, 11])) }
            if main { light.opacity = 0.32 }
        }
        light.opacity = 1

        // The dots. They queue in front of a narrow part.
        let steps = 240, reach = end - x0; var clock = [0.0]; clock.reserveCapacity(steps + 1)
        for i in 1...steps { clock.append(clock[i - 1] + 1 + 5.5 * pow(near(x0 + reach * Double(i) / Double(steps)), 1.5)) }
        func place(_ u: Double) -> Double { let w = u * clock[steps]; var a = 0, b = steps; while b - a > 1 { let m = (a + b) / 2; if clock[m] <= w { a = m } else { b = m } }; return x0 + reach * (Double(a) + (w - clock[a]) / max(0.0001, clock[b] - clock[a])) / Double(steps) }
        // A stream that stops early has fewer of them, so they don't pile up.
        var sparks: [NetSpark] = []; let part = reach / (x1 - x0), many = Int(Double(p.quiet ? 26 : 74) * min(1, part * 1.35)), gap = 0.006 / max(0.2, min(1, part * 1.35))
        for i in 0..<many {
            let out = i % 3 == 0, d = Double(i), u = (d * 0.618034 + t * 0.062 * (1 + Double(i % 4) * 0.12)).truncatingRemainder(dividingBy: 1), j = (i * 7) % strands, fade = min(1, u / 0.04, (1 - u) / 0.04)
            for e in 0..<5 {
                let v = u - Double(e) * gap; if v < 0 { break }
                let x = place(out || cut != nil ? v : 1 - v); if x > lit { continue }
                let k = near(x), r = (7.4 + Double(i % 3) * 1.5) * (1 - Double(e) * 0.15)
                sparks.append(NetSpark(at: CGPoint(x: x, y: y(j, x, height(x), k)), r: r, tail: e, tone: k > 0.45 ? 2 : out ? 0 : 1, light: fade))
            }
        }
        NetGlow.draw(&light, sparks)
        for i in 0..<3 { ring(&c, xs[i + 1], cy, states[i], scale, t, front: true) }
    }

    /// A gate the stream runs through. The far half is drawn first, the near half last.
    private func ring(_ c: inout GraphicsContext, _ x: Double, _ cy: Double, _ s: PathPicture.State, _ scale: Double, _ t: Double, front: Bool) {
        let tone = (s == .slow ? StageTone.amber : s == .out ? .red : .edge).color, dim = s == .wait ? 0.32 : 1, r = (s == .slow ? 38.0 : 60) * scale, w = r * 0.27 + 4, beat = s == .now ? 1 + 0.05 * sin(t * 5) : 1
        if !front {
            // A round light squeezed to the shape of the gate.
            var g = c; g.opacity = dim; g.translateBy(x: x, y: cy); g.scaleBy(x: w * 2.1 / (r * 1.25), y: 1)
            g.fill(Path(ellipseIn: CGRect(x: -r * 1.25, y: -r * 1.25, width: r * 2.5, height: r * 2.5)), with: .radialGradient(Gradient(colors: [tone.opacity(s == .ok || s == .wait ? 0.17 : 0.3), tone.opacity(0)]), center: .zero, startRadius: 2, endRadius: r * 1.25))
        }
        let lines: [(d: Double, w: Double, o: Double)] = [(0, 8, 0.14), (0, 2.4, 0.95), (7, 1, 0.5), (-6, 0.8, 0.4)]
        for (i, l) in lines.enumerated() {
            let a = (w + l.d * 0.5) * beat, b = (r + l.d) * beat
            let p = Path { p in for n in 0...24 { let v = (front ? -Double.pi / 2 : Double.pi / 2) + Double.pi * Double(n) / 24, q = CGPoint(x: x + cos(v) * a, y: cy + sin(v) * b); n == 0 ? p.move(to: q) : p.addLine(to: q) } }
            c.stroke(p, with: .color(tone.opacity(dim * l.o * (front ? 1 : 0.55))), style: StrokeStyle(lineWidth: l.w, lineCap: .round, dash: i > 1 ? [10, 7] : [], dashPhase: t * (i == 2 ? 13 : -9) * (s == .now ? 4 : 1)))
        }
    }
}
