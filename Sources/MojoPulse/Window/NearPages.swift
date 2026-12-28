import AIModel
import AppKit
import SwiftUI

/// One device heard over Bluetooth: whose it is, how near it was, and a scan or a
/// search on the user's word. From the design signed off on 2026-12-27.
struct NearPage: View {
    let one: AirOne, stage: NearStory.Stage, now: Date, carried: Bool
    let act: (NearStory.Act) -> Void, back: () -> Void
    @State private var width: CGFloat = 860

    var body: some View {
        let d = NearStory.make(one, stage, now: now, carried: carried), wide = width > 700
        PKPage(d.title, d.subtitle, back: PKBack(PulsePage.bluetooth.title, back)) {
            if wide {
                HStack(alignment: .top, spacing: 16) { NearStage(story: d).frame(width: 330, height: d.note.isEmpty ? d.lines.count > 3 ? 356 : 340 : 372); about(d) }
            } else { NearStage(story: d, small: true).frame(height: 214); about(d) }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: wide ? 2 : 1), alignment: .leading, spacing: 16) {
                PKSection("How near it was", note: "A guess. Walls make things look further away.", beside: true) { PKCard { NearChart(signals: one.signals, now: now, warm: d.tone == .warm) } }
                PKSection("What you can do") {
                    PKCard {
                        ForEach(Array(d.tips.enumerated()), id: \.offset) { n, t in
                            PKRow(t.title, sub: t.text, last: n == d.tips.count - 1) { PKTile(t.icon, t.tone) } trail: { if let a = t.act { Button(wide ? t.label : "Open settings") { act(a) }.buttonStyle(.pk).accessibilityLabel(t.label) } }
                        }
                    }
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private func about(_ d: NearStory) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(d.question).font(.system(size: 21, weight: .semibold)).kerning(-0.4).foregroundStyle(d.tone == .warm ? PKTone.watch.ink : PK.ink).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                Text(d.text).font(.system(size: 13.5)).lineSpacing(2).foregroundStyle(PK.ink2).fixedSize(horizontal: false, vertical: true)
                if let p = d.progress {
                    GeometryReader { g in Capsule().fill(PK.btn); Capsule().fill(LinearGradient(colors: [PK.pair(0x1a9d92, 0x5df0d8), PK.pair(0x2f7fd0, 0x8abfff)], startPoint: .leading, endPoint: .trailing)).frame(width: max(4, g.size.width * p)) }.frame(height: 4).padding(.top, 9)
                        .accessibilityElement(children: .ignore).accessibilityLabel("Scanning").accessibilityValue("\(Int(p * 100))%")
                }
                if !d.buttons.isEmpty { PKFlow(insets: EdgeInsets(top: 8, leading: 0, bottom: 0, trailing: 0), spacing: 8) { ForEach(d.buttons, id: \.label) { b in if b.main { Button(b.label) { act(b.act) }.buttonStyle(.pkMain) } else { Button(b.label) { act(b.act) }.buttonStyle(.pk) } } } }
                if !d.note.isEmpty { HStack(spacing: 7) { PKIcon("eye", size: 12); Text(d.note).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true) }.foregroundStyle(PK.ink3).padding(.top, 6) }
            }
            PKSection(d.head) { PKCard { ForEach(Array(d.lines.enumerated()), id: \.offset) { n, l in SureLine(line: l, last: n == d.lines.count - 1) } } }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The device inside four rings, like the four bars of the list: the nearer it is,
/// the more of them are lit.
private struct NearStage: View {
    let story: NearStory; var small = false
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.isSeen) private var seen
    @State private var up = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous), warm = story.tone == .warm, light = story.tone.light, moves = !still && !PageDrawing.on
        GeometryReader { g in
            let w = g.size.width, h = g.size.height, k = small ? 0.41 : 0.44, at = CGPoint(x: w / 2, y: (h * k).rounded()), r = min(w * 0.47, at.y - 12), side: CGFloat = small ? 108 : story.picture.hasPrefix("tracker") ? 196 : story.picture.hasPrefix("buds") ? 186 : 176
            ZStack {
                RadialGradient(stops: [.init(color: PK.hex(warm ? 0x4b3323 : story.tone == .ok ? 0x14384a : 0x173150), location: 0), .init(color: PK.hex(0x0d1a26), location: 0.46), .init(color: PK.hex(0x060e17), location: 0.80)], center: UnitPoint(x: 0.5, y: k), startRadius: 0, endRadius: hypot(w, h) * 0.62)
                TimelineView(.animation(minimumInterval: 1 / PageDrawing.rate, paused: !moves || !seen || story.level == 0)) { t in
                    Canvas { c, s in
                        for q in [62.0, 96, 134] { c.stroke(Path(ellipseIn: CGRect(x: s.width / 2 - q, y: s.height * 0.86 - q * 0.2, width: 2 * q, height: q * 0.4)), with: .color(light.opacity(0.42 - q / 480)), lineWidth: 1) }
                        func ring(_ q: CGFloat) -> Path { Path(ellipseIn: CGRect(x: at.x - q, y: at.y - q, width: 2 * q, height: 2 * q)) }
                        let ink: GraphicsContext.Shading = story.tone == .ok ? .linearGradient(Gradient(colors: [PK.hex(0x5df0d8), PK.hex(0x8abfff), PK.hex(0xbf9ef9)]), startPoint: CGPoint(x: at.x - r, y: at.y - r), endPoint: CGPoint(x: at.x + r, y: at.y + r)) : .color(light)
                        for n in 0..<4 {
                            let q = r * (0.55 + 0.15 * Double(n))
                            if n < story.level {
                                c.stroke(ring(q), with: .color(light.opacity(0.10)), lineWidth: 7)
                                var b = c; b.opacity = 0.98 - 0.13 * Double(n); b.stroke(ring(q), with: ink, lineWidth: 2.3 - 0.25 * Double(n))
                            } else { c.stroke(ring(q), with: .color(light.opacity(0.42)), style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [2, 6])) }
                        }
                        if story.level > 0 {
                            let far = r * (0.55 + 0.15 * Double(story.level - 1)), time = moves ? t.date.timeIntervalSinceReferenceDate : 1.1
                            for d in [0.0, 1.8] { let p = ((time + d) / 3.6).truncatingRemainder(dividingBy: 1); c.stroke(ring(far * (0.5 + 0.52 * p)), with: .color(light.opacity(0.75 * (1 - p))), lineWidth: 1.5) }
                        }
                    }
                }
                if let i = DevicePictures.large(story.picture) { i.resizable().interpolation(.high).frame(width: side, height: side).opacity(story.level == 0 ? 0.55 : 1).position(at).offset(y: up ? -6 : 0) }
                HStack(spacing: 7) { PKIcon(story.pill.icon, size: 13); Text(story.pill.text).font(.system(size: 12.5, weight: .semibold)).lineLimit(1) }
                    .foregroundStyle(light).padding(.horizontal, 11).frame(height: 28).background(PK.hex(0x07131f).opacity(0.85), in: Capsule(style: .circular)).overlay(Capsule(style: .circular).strokeBorder(light.opacity(0.4))).shadow(color: light.opacity(0.35), radius: 9).fixedSize().position(x: w / 2, y: h - (small ? 24 : 28))
            }
        }
        .background(PK.hex(0x060e17)).clipShape(shape).overlay(shape.strokeBorder(light.opacity(0.24)))
        .floats($up, moves: moves)
        .accessibilityElement(children: .ignore).accessibilityLabel(story.pill.text)
    }
}

/// The past hour. The four words of the list are the scale; there is no number,
/// because it is a guess.
struct NearChart: View {
    let signals: [AirSignal], now: Date, warm: Bool
    private static let high: CGFloat = 148, left: CGFloat = 94, bands = ["Arm\u{2019}s reach", "Same room", "Further away", "Far"]

    /// From when to when, and the pieces without a long silence in between.
    static func pieces(_ all: [AirSignal]) -> [[AirSignal]] {
        var out: [[AirSignal]] = []
        for s in all { if let l = out.last?.last, s.at.timeIntervalSince(l.at) < 1500 { out[out.count - 1].append(s) } else { out.append([s]) } }
        return out
    }

    var body: some View {
        if signals.count < 2 {
            HStack(spacing: 12) { PKTile("waveform"); Text("Not enough yet. Pulse listens again in a moment.").foregroundStyle(PK.ink2).fixedSize(horizontal: false, vertical: true) }.padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
        } else {
            let from = signals[0].at, span = max(60, now.timeIntervalSince(from)), c = warm ? PKTone.watch.ink : PK.pair(0x1a9d92, 0x5df0d8), n = span < 240 ? 1 : 4
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) { ForEach(Self.bands, id: \.self) { Text($0).font(.system(size: 12)).foregroundStyle(PK.ink2).frame(height: Self.high / 4) } }.padding(.leading, 14).frame(width: Self.left, alignment: .leading)
                    Canvas { g, s in
                        for k in 1...3 { let y = s.height / 4 * CGFloat(k); g.fill(Path(CGRect(x: 0, y: y, width: s.width, height: 1)), with: .color(PK.line)) }
                        let w = s.width - 8
                        for p in Self.pieces(signals) {
                            var q = p.map { CGPoint(x: CGFloat($0.at.timeIntervalSince(from) / span) * w, y: s.height - 3 - CGFloat($0.near) * (s.height - 6)) }
                            if q.count == 1 { q.append(CGPoint(x: q[0].x + 4, y: q[0].y)) }
                            let l = Curve.silk(q, exact: false)
                            g.fill(Curve.area(l, to: s.height), with: .linearGradient(Gradient(colors: [c.opacity(0.34), c.opacity(0)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: s.height)))
                            g.stroke(Curve.line(l), with: .color(c), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        }
                        if let e = signals.last { let m = CGPoint(x: CGFloat(e.at.timeIntervalSince(from) / span) * w, y: s.height - 3 - CGFloat(e.near) * (s.height - 6)); g.fill(Path(ellipseIn: CGRect(x: m.x - 6.5, y: m.y - 6.5, width: 13, height: 13)), with: .color(c.opacity(0.28))); g.fill(Path(ellipseIn: CGRect(x: m.x - 3.2, y: m.y - 3.2, width: 6.4, height: 6.4)), with: .color(c)) }
                    }
                    .padding(.trailing, 6)
                }
                .frame(height: Self.high).padding(.top, 10)
                HStack(spacing: 0) { ForEach(0...n, id: \.self) { k in if k > 0 { Spacer(minLength: 0) }; Text(k == n ? "now" : NetText.clock(from.addingTimeInterval(span * Double(k) / Double(n)))) } }.font(.system(size: 12)).foregroundStyle(PK.ink3).lineLimit(1).padding(EdgeInsets(top: 7, leading: Self.left, bottom: 10, trailing: 14))
            }
            .accessibilityElement(children: .ignore).accessibilityLabel("How near it was").accessibilityValue(AirReading.words[min(3, Int((signals.last?.near ?? 0) * 4))])
        }
    }
}

// MARK: - Find it

/// Hot or cold: walk around with this Mac, and the ring fills up on the way.
struct FindPage: View {
    let one: AirOne, read: () -> Double?, hold: (Bool) -> Void, back: () -> Void
    @StateObject private var finder = AirFinder()
    @State private var width: CGFloat = 860

    /// A picture with an example leaves the radio alone.
    private var isDrawn: Bool {
        #if DEBUG
        if NetSamples.airHunt != nil { return true }
        #endif
        return PageDrawing.on
    }
    private var hunt: AirHunt {
        #if DEBUG
        if let h = NetSamples.airHunt { return h }
        #endif
        return finder.hunt
    }

    var body: some View {
        let h = hunt, t = AirHuntText.make(h, one, now: Date()), wide = width > 700, who = one.named ? one.name : one.along != nil || one.lost ? "the tracker" : "the device"
        PKPage("Find \(who)", "Pulse listens for its signal, many times a second", flush: true, back: PKBack(one.name, back)) {
            OverviewBody { stage(h, t, wide) } content: {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: wide ? 3 : 1), alignment: .leading, spacing: wide ? 12 : 8) {
                    tip("eye", "Turn around slowly", "Your own body blocks the signal. Try both ways.")
                    if one.kind == .buds { tip("airpods.pro", "Take them out of the case", "In a closed case they send nothing.") } else if one.kind == .tracker { tip("magnifyingglass", "Look close to you", "Bag, coat pockets, laptop sleeve, and under the car seat.") } else { tip("magnifyingglass", "Look behind things", "Metal and thick walls weaken the signal.") }
                    tip("clock", "Be patient", "The signal jumps. Look at where it goes over a few seconds.")
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onAppear { if !isDrawn { finder.start(read, hold: hold) } }
        .onDisappear { if !isDrawn { finder.stop(); hold(false) } }
    }

    private func stage(_ h: AirHunt, _ t: AirHuntText, _ wide: Bool) -> some View {
        GeometryReader { g in
            let w = g.size.width, at = CGPoint(x: wide ? w * 0.685 : w / 2, y: wide ? 250 : 318), r: CGFloat = wide ? 156 : 112, lost = h.trend == .lost, side: CGFloat = wide ? 170 : 138
            ZStack(alignment: .topLeading) {
                HeatGauge(value: lost ? 0 : h.value, before: lost ? nil : h.before, at: at, radius: r, moves: !lost).animation(PageDrawing.on ? nil : .easeOut(duration: 0.5), value: h.value)
                if let i = DevicePictures.large(one.kind == .mac ? "mac2" : one.along != nil || one.said?.flag != nil ? DeviceKind.picture(one.kind, flagged: true) : one.kind.rawValue) { i.resizable().interpolation(.high).frame(width: side, height: side).opacity(lost ? 0.35 : 1).position(x: at.x, y: at.y - 4).accessibilityHidden(true) }
                Text(t.word).font(.system(size: 17, weight: .semibold)).kerning(-0.3).foregroundStyle(AIStage.ink).position(x: at.x, y: at.y + r * 0.62 + 11)
                Text("Cold").font(.system(size: 12)).foregroundStyle(AIStage.ink2).position(x: at.x - r - 4, y: at.y + r * 0.8 + 24)
                Text("Hot").font(.system(size: 12)).foregroundStyle(AIStage.ink2).position(x: at.x + r + 4, y: at.y + r * 0.8 + 24)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 10) {
                        Image(systemName: t.icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(t.good ? PK.hex(0x83f6e0) : PK.hex(0x8abfff)).frame(width: 34, height: 34).background(PK.hex(t.good ? 0x14403f : 0x16304a), in: Circle()).overlay(Circle().strokeBorder((t.good ? PK.hex(0x5df0d8) : PK.hex(0x8abfff)).opacity(0.4))).accessibilityHidden(true)
                        Text(t.title).font(.system(size: 25, weight: .semibold)).kerning(-0.6).foregroundStyle(t.good ? PK.hex(0x83f6e0) : AIStage.ink).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                    }
                    Text(t.text).font(.system(size: 13.5)).lineSpacing(2.5).foregroundStyle(AIStage.ink2).fixedSize(horizontal: false, vertical: true).padding(.top, 9)
                    HStack(spacing: 8) {
                        if lost { Button("Keep listening") { finder.hunt.again(now: Date()) }.buttonStyle(.pkMain) } else { Button("I found it", action: back).buttonStyle(.pkMain) }
                        Button("Stop", action: back).buttonStyle(.pk)
                    }
                    .padding(.top, 14)
                }
                .frame(width: wide ? min(316, w * 0.36) : max(200, w - 44), alignment: .leading).padding(.leading, 22).padding(.top, wide ? 34 : 20)
                VStack { Spacer(minLength: 0); trace(h) }.padding(.horizontal, 22).padding(.bottom, 16)
            }
        }
        .frame(height: wide ? 556 : 580).background(AIStage.out).clipped().environment(\.colorScheme, .dark)
        .overlay(alignment: .top) { AIStage.line.frame(height: 1) }.overlay(alignment: .bottom) { AIStage.line.frame(height: 1) }
    }

    private func trace(_ h: AirHunt) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack { Text("The past 30 seconds").fontWeight(.semibold).foregroundStyle(AIStage.ink); Spacer(); Text("Higher is closer").foregroundStyle(AIStage.ink2) }.font(.system(size: 12))
            Canvas { c, s in
                guard let end = h.at else { return }
                // One point for every second, so the jumps of the signal do not become noise.
                let p = stride(from: AirHunt.kept, through: 0, by: -1).compactMap { a in h.mean(a - 0.5, a + 1, now: end).map { CGPoint(x: (1 - a / AirHunt.kept) * (s.width - 6), y: s.height - 3 - $0 * (s.height - 6)) } }
                guard p.count > 1 else { return }
                let l = Curve.silk(p, exact: false), ice = PK.hex(0x8abfff), aqua = PK.hex(0x5df0d8)
                c.fill(Curve.area(l, to: s.height), with: .linearGradient(Gradient(colors: [aqua.opacity(0.34), aqua.opacity(0)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: s.height)))
                c.stroke(Curve.line(l), with: .linearGradient(Gradient(colors: [ice, aqua]), startPoint: CGPoint(x: l[0].x, y: 0), endPoint: CGPoint(x: s.width, y: 0)), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                let e = l[l.count - 1]; c.fill(Path(ellipseIn: CGRect(x: e.x - 7, y: e.y - 7, width: 14, height: 14)), with: .color(aqua.opacity(0.3))); c.fill(Path(ellipseIn: CGRect(x: e.x - 3.5, y: e.y - 3.5, width: 7, height: 7)), with: .color(aqua))
            }
            .frame(height: 58)
        }
        .padding(EdgeInsets(top: 9, leading: 14, bottom: 10, trailing: 14)).modifier(AroundPlate()).accessibilityElement(children: .ignore).accessibilityLabel("The signal in the past 30 seconds")
    }

    private func tip(_ icon: String, _ title: String, _ text: String) -> some View {
        PKCard {
            HStack(alignment: .top, spacing: 12) {
                PKTile(icon)
                VStack(alignment: .leading, spacing: 0) { Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(PK.ink); Text(text).font(.system(size: 12)).foregroundStyle(PK.ink2) }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
        }
    }
}

/// 65 marks from cold to hot. The big dot is now, the small one a few seconds ago.
private struct HeatGauge: View, Animatable {
    var value: Double, before: Double?, at: CGPoint, radius: CGFloat, moves: Bool
    nonisolated var animatableData: Double { get { value } set { value = newValue } }
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.isSeen) private var seen

    var body: some View {
        let v = min(1, max(0, value)), paused = still || PageDrawing.on || !moves, ice = PK.hex(0x8abfff), aqua = PK.hex(0x5df0d8)
        TimelineView(.animation(minimumInterval: 1 / PageDrawing.rate, paused: paused || !seen)) { t in
            Canvas { c, _ in
                func ring(_ q: CGFloat) -> Path { Path(ellipseIn: CGRect(x: at.x - q, y: at.y - q, width: 2 * q, height: 2 * q)) }
                func spot(_ a: Double, _ q: CGFloat) -> CGPoint { let r = (-130 + 260 * a) * .pi / 180; return CGPoint(x: at.x + sin(r) * q, y: at.y - cos(r) * q) }
                c.fill(ring(radius + 118), with: .radialGradient(Gradient(colors: [PK.hex(moves ? 0x1b5a5f : 0x1c3f66).opacity(0.9), PK.hex(0x0b1a27).opacity(0)]), center: at, startRadius: 0, endRadius: radius + 118))
                if moves { let time = paused ? 0.9 : t.date.timeIntervalSinceReferenceDate; for d in [0.0, 1.2, 2.4] { let p = ((time + d) / 3.6).truncatingRemainder(dividingBy: 1); c.stroke(ring((radius - 14) * (0.5 + 0.52 * p)), with: .color(aqua.opacity(0.7 * (1 - p))), lineWidth: 1.5) } }
                for k in 0..<65 {
                    let a = Double(k) / 64, lit = a <= v && v > 0, long: CGFloat = lit ? 22 : 14, col = lit ? Color(red: (138 - 45 * a) / 255, green: (191 + 49 * a) / 255, blue: (255 - 39 * a) / 255) : PK.hex(0x5b7187)
                    var p = Path(); p.move(to: spot(a, radius)); p.addLine(to: spot(a, radius + long))
                    if lit { c.stroke(p, with: .color(col.opacity(0.1)), style: StrokeStyle(lineWidth: 11, lineCap: .round)) }
                    c.stroke(p, with: .color(col.opacity(lit ? 1 : 0.55)), style: StrokeStyle(lineWidth: lit ? 4 : 2.4, lineCap: .round))
                }
                guard moves, v > 0 else { return }
                if let before { let q = spot(min(1, max(0, before)), radius + 40); c.fill(Path(ellipseIn: CGRect(x: q.x - 4, y: q.y - 4, width: 8, height: 8)), with: .color(ice.opacity(0.8))) }
                let q = spot(v, radius + 42); c.fill(Path(ellipseIn: CGRect(x: q.x - 14, y: q.y - 14, width: 28, height: 28)), with: .color(aqua.opacity(0.25))); c.fill(Path(ellipseIn: CGRect(x: q.x - 7, y: q.y - 7, width: 14, height: 14)), with: .color(PK.hex(0x83f6e0)))
            }
        }
        .accessibilityElement().accessibilityLabel("How near it is").accessibilityValue("\(Int(v * 100))%")
    }
}
