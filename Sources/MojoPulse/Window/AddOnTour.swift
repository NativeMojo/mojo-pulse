import SwiftUI

// The tour of Add-ons, and the parts it shares with the guide. From the design signed off on 2026-12-31.

/// The buttons under a step: taller than the ones in a row.
struct StepButtonStyle: ButtonStyle {
    var main = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 13, weight: .medium)).lineLimit(1).fixedSize().foregroundStyle(main ? PK.onSel : PK.ink).padding(.horizontal, 17).frame(height: 34)
            .background { Capsule(style: .circular).fill(main ? PK.sel : PK.btn).shadow(color: main ? PK.glow : .clear, radius: 8, y: 2).overlay(Capsule(style: .circular).strokeBorder(main ? .clear : PK.line)) }
            .opacity(enabled ? (c.isPressed ? 0.7 : 1) : 0.45).contentShape(Rectangle())
    }
}
extension ButtonStyle where Self == StepButtonStyle {
    static var step: StepButtonStyle { StepButtonStyle() }
    static var stepMain: StepButtonStyle { StepButtonStyle(main: true) }
}

/// The steps, as wide as the tabs: a number, or a tick once it is done. In a small window only the one you are at has its name.
struct StepBar: View {
    let label: String, items: [(title: String, sub: String)], now: Int?, ticks: Set<Int>, go: (Int) -> Void
    @State private var width: CGFloat = 860

    var body: some View {
        HStack(spacing: 3) { ForEach(items.indices, id: \.self) { cell($0, width < 700) } }.padding(3).haloSurface(15)
            .accessibilityElement(children: .contain).accessibilityLabel(label).onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
    private func cell(_ n: Int, _ small: Bool) -> some View {
        let on = n == now, done = !on && ticks.contains(n), i = items[n], shape = RoundedRectangle(cornerRadius: 12, style: .continuous), named = !small || on || now == nil
        return Button { go(n) } label: {
            HStack(spacing: small ? 8 : 11) {
                ZStack {
                    if on { Circle().fill(PK.sel) } else if done { Circle().fill(PK.greenBg) } else { Circle().strokeBorder(PK.ink3, lineWidth: 1.5) }
                    if done { Image(systemName: "checkmark").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(PK.teal) } else { Text("\(n + 1)").font(.system(size: 12.5, weight: .bold)).foregroundStyle(on ? PK.onSel : PK.ink2) }
                }
                .frame(width: 24, height: 24)
                if named {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(i.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(PK.ink).minimumScaleFactor(0.8)
                        if !i.sub.isEmpty { Text(i.sub).font(.system(size: 12)).foregroundStyle(PK.ink2) }
                    }
                    .lineLimit(1)
                }
            }
            .padding(.horizontal, small ? named && !on ? 8 : 17 : 13).frame(maxWidth: named ? .infinity : 58, alignment: .leading).frame(height: 48)
            .background { if on { shape.fill(LinearGradient(colors: [PK.soft, PK.card], startPoint: .topLeading, endPoint: .bottomTrailing)).shadow(color: PK.blue.opacity(0.4), radius: 6).overlay(shape.strokeBorder(PK.blue, lineWidth: 1.5)) } }
            .contentShape(shape)
        }
        .buttonStyle(.plain).accessibilityElement(children: .ignore).accessibilityLabel("Step \(n + 1) of \(items.count), \(i.title)\(done ? ", done" : "")").accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton).accessibilityAction { go(n) }
    }
}

/// "Pulse never looks inside your keys", with an eye.
struct StepNote: View {
    let text: String; var size: CGFloat = 12.5; var color = PK.ink2
    var body: some View { HStack(alignment: .firstTextBaseline, spacing: 8) { PKIcon("eye", size: size).foregroundStyle(PK.ink3); Text(text).font(.system(size: size)).lineSpacing(1.5).foregroundStyle(color).fixedSize(horizontal: false, vertical: true) }.accessibilityElement(children: .combine) }
}

// MARK: - The page

struct AddOnTourPage: View {
    @ObservedObject var watch: AddOnWatch
    let step: Int
    @EnvironmentObject private var router: PulseRouter

    /// While Pulse reads for the first time, what it read so far.
    private var memory: AddOnMemory { guard watch.memory.since == nil, var so = watch.progress?.so else { return watch.memory }; so.list = watch.memory.list; return so }

    var body: some View {
        let m = memory, r = AddOnReading(m, looks: watch.looksForBad, now: AppClock.now)
        PKPage("How this works", "With what is on this Mac. About a minute.", flush: true, tabs: StepBar(label: "The four steps", items: AddOnTourText.steps.map { ($0.0, $0.1) }, now: step, ticks: Set(0..<step), go: go).padding(.bottom, 9)) {
            GeometryReader { g in
                let big = g.size.width > 700, t = AddOnTourText.make(step, r, m, looks: watch.looksForBad, ai: watch.watchesAI, small: !big)
                Group { if big { wide(t, r, g.size) } else { small(t, r, g.size) } }.id(step)
            }
            .background(PK.hex(0x050c15)).clipped().overlay(alignment: .top) { AIStage.line.frame(height: 1) }.environment(\.colorScheme, .dark)
        }
        .onAppear { watch.toured() }
    }
    private func go(_ n: Int) { router.apps.spot = .tour(max(0, min(3, n))) }
    private func leave() { router.apps = AppWhere(tab: .addOns) }

    private func wide(_ t: AddOnTourText, _ r: AddOnReading, _ size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            if step == 3 {
                let w = min(510, size.width - 392)
                ScrollView { AddOnColors(small: w < 440) { router.apps.spot = .practice(0) }.frame(width: w).padding(.top, 30).padding(.bottom, 20) }.scrollBounceBehavior(.basedOnSize).frame(width: w).offset(x: 366 + max(0, size.width - 902) / 2)
            } else { AddOnTourPicture(step: step, reading: r, room: size, beside: true) }
            VStack(alignment: .leading, spacing: 12) {
                ScrollView { words(t, 336).padding(.top, 26) }.scrollBounceBehavior(.basedOnSize).frame(width: 336)
                foot
            }
            .padding(.leading, 26).padding(.bottom, 28)
        }
    }
    private func small(_ t: AddOnTourText, _ r: AddOnReading, _ size: CGSize) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    words(t, min(490, size.width - 44)).padding(.top, 22)
                    if step == 3 { AddOnColors(small: true) { router.apps.spot = .practice(0) } } else { GeometryReader { AddOnTourPicture(step: step, reading: r, room: $0.size, beside: false) }.frame(minHeight: 270, maxHeight: .infinity).padding(.horizontal, -22) }
                }
                .padding(.horizontal, 22).frame(minHeight: size.height - 68, alignment: .top)
            }
            .scrollBounceBehavior(.basedOnSize)
            foot.padding(.horizontal, 22)
        }
        .padding(.bottom, 22)
    }

    private var foot: some View {
        HStack(spacing: 9) {
            if step < 3 { Button("Next") { go(step + 1) }.buttonStyle(.stepMain).keyboardShortcut(.defaultAction) } else { Button("See my add-ons", action: leave).buttonStyle(.stepMain).keyboardShortcut(.defaultAction) }
            if step == 0 { Button("Skip", action: leave).buttonStyle(.step) } else { Button("Back") { go(step - 1) }.buttonStyle(.step) }
        }
    }

    private func words(_ t: AddOnTourText, _ w: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(t.title).font(.system(size: 27, weight: .semibold)).kerning(-0.7).foregroundStyle(AIStage.ink).monospacedDigit().contentTransition(.numericText()).fixedSize(horizontal: false, vertical: true)
                // Every digit is as wide as a zero here, so the numbers can count up in their place.
                .frame(maxWidth: SecurityPicture.balanced(t.title.replacing("1", with: "0"), in: w - 12, size: 27, weight: .semibold, kern: -0.7), alignment: .leading).accessibilityAddTraits(.isHeader)
            Text(t.text).font(.system(size: 14)).lineSpacing(3).foregroundStyle(AIStage.ink2).fixedSize(horizontal: false, vertical: true).padding(.top, 9)
            VStack(alignment: .leading, spacing: 14) { ForEach(Array(t.points.enumerated()), id: \.offset) { point($0.element) } }.padding(.top, 20)
            if step == 0, watch.memory.since == nil { reading.padding(.top, 20) }
            if !t.note.isEmpty { StepNote(text: t.note, size: 12, color: PK.ink3).padding(.top, 18) }
        }
        .frame(width: w, alignment: .leading)
    }
    private func point(_ p: AddOnTourText.Point) -> some View {
        let c: Color = switch p.tint { case .aqua: PK.hex(0x5df0d8); case .ice: PK.hex(0x8abfff); case .lilac: PK.hex(0xc7a3ff); case .gray: PK.hex(0x98abc0); case .red: PK.hex(0xff8a9b) }, shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return HStack(alignment: .top, spacing: 12) {
            shape.fill(c.opacity(0.13)).overlay(shape.strokeBorder(c.opacity(0.33))).frame(width: 30, height: 30)
                .overlay { if p.number > 0 { Text("\(p.number)").font(.system(size: 13.5, weight: .bold)).foregroundStyle(c) } else { PKIcon(p.icon, size: 14.5).foregroundStyle(c) } }.accessibilityHidden(p.number == 0)
            VStack(alignment: .leading, spacing: 3) {
                Text(p.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(AIStage.ink).monospacedDigit().contentTransition(.numericText())
                Text(p.text).font(.system(size: 12.5)).lineSpacing(2).foregroundStyle(AIStage.ink2)
                if p.retry { Button("Try again") { watch.tryAgain() }.buttonStyle(.pkMain).disabled(watch.fetching).padding(.top, 7) }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: p.retry ? .contain : .combine)
    }
    /// The first time: the numbers count up while the tour runs.
    private var reading: some View {
        let p = watch.progress, n = p?.all ?? 0, part = Double(p?.done ?? 0) / Double(max(1, n)), word = p.map { "\($0.done) of \($0.all) project\(n == 1 ? "" : "s")" } ?? "One moment"
        return VStack(alignment: .leading, spacing: 3) {
            Text("You do not have to wait").font(.system(size: 14, weight: .semibold)).foregroundStyle(AIStage.ink)
            Text("The numbers count up while Pulse is still reading.").font(.system(size: 12.5)).foregroundStyle(AIStage.ink2).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 11) {
                GeometryReader { g in Capsule().fill(PK.btn).overlay(alignment: .leading) { Capsule().fill(LinearGradient(colors: [PK.hex(0x5df0d8), PK.hex(0x8abfff)], startPoint: .leading, endPoint: .trailing)).frame(width: max(6, g.size.width * min(1, part))).shadow(color: PK.glow, radius: 6) } }.frame(width: 170, height: 6)
                Text(word).font(.system(size: 12)).foregroundStyle(AIStage.ink2).monospacedDigit().lineLimit(1).fixedSize()
            }
            .padding(.top, 7).accessibilityElement(children: .ignore).accessibilityLabel("Projects read").accessibilityValue(word)
        }
    }
}

// MARK: - The pictures

/// One of the pictures of steps 1 to 3. They are drawn for a page 902 wide, and moved and sized to the room there is.
private struct AddOnTourPicture: View {
    let step: Int, reading: AddOnReading, room: CGSize, beside: Bool
    private static let page = CGSize(width: 902, height: 663)

    var body: some View {
        // What matters in each picture, and how large it may get.
        let box = [CGRect(x: 354, y: 140, width: 516, height: 340), CGRect(x: 392, y: 50, width: 512, height: 572), CGRect(x: 372, y: 28, width: 480, height: 562)][step]
        let left: CGFloat = beside ? 366 : 12, w = room.width - left - (beside ? 10 : 12), most = beside ? 1.2 : 0.8, s = max(0.3, min(most, w / (beside ? 526 : box.width), (room.height - (beside ? 24 : 6)) / box.height))
        let x = beside ? box.midX + (room.width - Self.page.width) / 2 : left + w / 2, y = beside ? box.midY + (room.height - Self.page.height) / 2 : room.height / 2
        // Words keep their size when the picture gets smaller.
        let words = min(1.6, max(1, 1 / s))
        let top = max(y, box.height * s / 2 + (beside ? 12 : 2))
        Group {
            switch step {
            case 0: AddOnCity(towers: reading.towers, counts: [:], wide: true, names: beside ? .plain : .none, center: CGPoint(x: 612, y: 312), unit: 24)
            case 1: AddOnMoves(words: words)
            default: AddOnScan(towers: reading.towers, words: words)
            }
        }
        .frame(width: Self.page.width, height: Self.page.height).scaleEffect(s, anchor: .topLeading).frame(width: 1, height: 1, alignment: .topLeading)
        .offset(x: x - box.midX * s, y: top - box.midY * s)
    }
}

/// Step 2: a stranger changes a package, your project installs it, and it looks for your keys.
private struct AddOnMoves: View {
    var words: CGFloat = 1
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.isSeen) private var seen
    private static let red = PK.hex(0xff7f8d), aqua = PK.hex(0x5df0d8), warm = PK.hex(0xffb574)
    private static let maker = CGPoint(x: 548, y: 142), project = CGPoint(x: 738, y: 340), keys = CGPoint(x: 548, y: 532)
    private static let ways: [Path] = {
        let (a, b, c, d, e, f) = (maker.x, maker.y, project.x, project.y, keys.x, keys.y); var p = Path(), q = Path()
        p.move(to: CGPoint(x: a + 154, y: b + 4)); p.addCurve(to: CGPoint(x: c + 2, y: d - 92), control1: CGPoint(x: a + 226, y: b + 6), control2: CGPoint(x: c + 6, y: d - 176))
        q.move(to: CGPoint(x: c + 2, y: d + 78)); q.addCurve(to: CGPoint(x: e + 156, y: f + 2), control1: CGPoint(x: c + 4, y: d + 150), control2: CGPoint(x: e + 236, y: f - 2)); return [p, q]
    }()

    var body: some View {
        ZStack(alignment: .topLeading) {
            Canvas { c, _ in
                let s: CGFloat = 176, (a, b, x, d, e, f) = (Self.maker.x, Self.maker.y, Self.project.x, Self.project.y, Self.keys.x, Self.keys.y), A = Self.aqua, R = Self.red
                for (at, tone, seed) in [(Self.maker, AroundTone.ok, 3), (Self.project, .ok, 9), (Self.keys, .warm, 5)] { AppPlates.plate(&c, .init(name: "", tone: tone, word: ""), at, s, seed: UInt64(seed)) }
                for w in Self.ways { c.stroke(w, with: .color(R.opacity(0.35)), lineWidth: 2) }
                for (X, Y, all) in [(a, b - 34, [A, A]), (a - 52, b - 6, [A, A, A]), (a + 56, b - 4, [A, A]), (a + 2, b + 24, [A, A, R]), (x, d - 34, [A, A, A]), (x - 54, d - 4, [A, A]), (x + 56, d - 2, [A, A]), (x, d + 26, [A, A, R]), (e + 84, f - 2, [R])] {
                    for (k, col) in all.enumerated() { let y = Y - CGFloat(k) * 19; if col == R { Self.glow(&c, X, y - 8.5, 44, col) }; Self.cube(&c, X, y, 17, col) }
                }
                for (X, Y) in [(e - 14, f - 30), (e - 66, f + 2), (e + 4, f + 32)] {
                    Self.glow(&c, X, Y - 6, 38, Self.warm); Self.cube(&c, X, Y, 15, Self.warm)
                    var i = c.resolve(Image(systemName: "key.horizontal")); i.shading = .color(Self.warm); let k = 24 / i.size.width; c.draw(i, in: CGRect(x: X - 12, y: Y - 42 - i.size.height * k / 2, width: 24, height: i.size.height * k))
                }
            }
            MovingDots(paths: Self.ways, color: Self.red, size: 4, stopped: still || PageDrawing.on || !seen)
            tag(1, "The maker", "One bad line in it").scaleEffect(words, anchor: .topLeading).offset(x: 694, y: 66)
            tag(2, "Your project", "The bad part is in it now").scaleEffect(words, anchor: .topTrailing).offset(x: 396, y: 330)
            tag(3, "Your keys", "What it is after").scaleEffect(words, anchor: .topLeading).offset(x: 716, y: 556)
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("A package is changed by a stranger, your project installs it, and it looks for your keys")
    }
    private func tag(_ n: Int, _ a: String, _ b: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Circle().fill(PK.hex(0xff9aa6)).frame(width: 24, height: 24).overlay(Text("\(n)").font(.system(size: 12.5, weight: .bold)).foregroundStyle(PK.hex(0x2a0d13)))
            VStack(alignment: .leading, spacing: 0) { Text(a).fontWeight(.semibold).foregroundStyle(AIStage.ink); Text(b).foregroundStyle(AIStage.ink2) }.font(.system(size: 13)).lineLimit(1).fixedSize()
        }
        .shadow(color: PK.hex(0x050c15), radius: 4)
    }
    private static func cube(_ c: inout GraphicsContext, _ X: CGFloat, _ Y: CGFloat, _ up: CGFloat, _ col: Color) {
        let w: CGFloat = 17, k: CGFloat = 0.4
        for (d, o) in [(-1.0, 0.62), (1, 0.38)] { var f = Path(); f.addLines([CGPoint(x: X + d * 0.866 * w, y: Y - up), CGPoint(x: X, y: Y - up + k * w), CGPoint(x: X, y: Y + k * w), CGPoint(x: X + d * 0.866 * w, y: Y)]); f.closeSubpath(); c.fill(f, with: .color(col.opacity(o))) }
        var top = Path(); top.addLines([CGPoint(x: X, y: Y - up - k * w), CGPoint(x: X + 0.866 * w, y: Y - up), CGPoint(x: X, y: Y - up + k * w), CGPoint(x: X - 0.866 * w, y: Y - up)]); top.closeSubpath(); c.fill(top, with: .color(col))
    }
    private static func glow(_ c: inout GraphicsContext, _ X: CGFloat, _ Y: CGFloat, _ r: CGFloat, _ col: Color) {
        var g = c; g.translateBy(x: X, y: Y); g.scaleBy(x: 1, y: 0.6)
        g.fill(Path(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r)), with: .radialGradient(Gradient(colors: [col.opacity(0.5), col.opacity(0)]), center: .zero, startRadius: 0, endRadius: r))
    }
}

/// Dots that go along a line. They stand still when nobody can see them.
struct MovingDots: View {
    let paths: [Path], color: Color, size: CGFloat, stopped: Bool
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / PageDrawing.rate, paused: stopped)) { t in
            let phase = stopped ? 0 : -t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.3) / 1.3 * 30
            Canvas { c, _ in for p in paths { c.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: size, lineCap: .round, dash: [0.1, 29.9], dashPhase: phase)) } }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Step 3: the list comes in, and the light goes over everything on this Mac.
private struct AddOnScan: View {
    let towers: [AddOnReading.Show: [AddOnReading.Tower]]; var words: CGFloat = 1
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var down = false

    var body: some View {
        let cx = 612.0, cy = 392.0, u = 21.0, q = 6.6, aqua = PK.hex(0x5df0d8), ice = PK.hex(0x8abfff), lx = 612.0, ly = 34.0, moves = !still && !PageDrawing.on
        ZStack(alignment: .topLeading) {
            AddOnCity(towers: towers, counts: [:], wide: true, names: .none, center: CGPoint(x: cx, y: cy), unit: u)
            Canvas { c, _ in
                let at = { (x: Double, y: Double) in CGPoint(x: cx + (x - y) * 0.866 * u, y: cy + (x + y) * 0.42 * u - 3.4 * u) }; var p = Path(); p.addLines([at(-q, -q), at(q, -q), at(q, q), at(-q, q)]); p.closeSubpath()
                let b = p.boundingRect
                c.fill(p, with: .linearGradient(Gradient(stops: [.init(color: aqua.opacity(0.1), location: 0), .init(color: aqua.opacity(0.26), location: 0.5), .init(color: aqua.opacity(0.1), location: 1)]), startPoint: CGPoint(x: b.minX, y: 0), endPoint: CGPoint(x: b.maxX, y: 0))); c.stroke(p, with: .color(aqua), lineWidth: 1.6)
            }
            .offset(y: moves ? down ? 40 : -34 : 0)
            Canvas { c, _ in
                var beam = Path(); beam.addLines([CGPoint(x: lx - 62, y: ly + 104), CGPoint(x: lx - 150, y: cy - 30), CGPoint(x: lx + 150, y: cy - 30), CGPoint(x: lx + 62, y: ly + 104)]); beam.closeSubpath()
                c.fill(beam, with: .linearGradient(Gradient(colors: [aqua.opacity(0.225), aqua.opacity(0)]), startPoint: CGPoint(x: lx, y: ly + 104), endPoint: CGPoint(x: lx, y: cy - 30)))
                let sheet = Path(roundedRect: CGRect(x: lx - 66, y: ly, width: 132, height: 108), cornerRadius: 13, style: .continuous); c.fill(sheet, with: .color(PK.hex(0x0b1c29))); c.stroke(sheet, with: .color(aqua), lineWidth: 1.5)
                for (n, w) in [64.0, 46, 72, 52, 60].enumerated() {
                    let y = ly + 20 + Double(n) * 17; c.fill(Path(ellipseIn: CGRect(x: lx - 51.4, y: y - 3.4, width: 6.8, height: 6.8)), with: .color(PK.hex(0xff7f8d)))
                    var l = Path(); l.move(to: CGPoint(x: lx - 36, y: y)); l.addLine(to: CGPoint(x: lx - 36 + w, y: y)); c.stroke(l, with: .color(PK.hex(0xbecbdb).opacity(0.75)), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                }
                var a = Path(); a.move(to: CGPoint(x: lx + 214, y: ly + 54)); a.addLine(to: CGPoint(x: lx + 80, y: ly + 54)); a.move(to: CGPoint(x: lx + 90, y: ly + 47)); a.addLine(to: CGPoint(x: lx + 81, y: ly + 54)); a.addLine(to: CGPoint(x: lx + 90, y: ly + 61))
                c.stroke(a, with: .color(ice), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
            }
            VStack(alignment: .leading, spacing: 0) { Text("The list comes in").fontWeight(.semibold).foregroundStyle(AIStage.ink); Text("A few times a day").foregroundStyle(AIStage.ink2) }.font(.system(size: 13)).lineLimit(1).fixedSize().scaleEffect(words, anchor: .topLeading).offset(x: 700, y: 98)
            HStack(spacing: 7) { PKIcon("checkmark.shield", size: 13); Text("What you have stays on this Mac").font(.system(size: 12.5, weight: .semibold)).lineLimit(1) }.foregroundStyle(AroundTone.ok.light).padding(.horizontal, 11).frame(height: 28)
                .background(PK.hex(0x07131f).opacity(0.88), in: Capsule(style: .circular)).overlay(Capsule(style: .circular).strokeBorder(AroundTone.ok.light.opacity(0.45))).fixedSize().scaleEffect(words).position(x: 612, y: 570)
        }
        .endless(.easeInOut(duration: 3).repeatForever(autoreverses: true), $down, moves: moves)
        .accessibilityElement(children: .ignore).accessibilityLabel("The list comes in a few times a day. Pulse compares it with your add-ons on this Mac.")
    }
}

/// Step 4: the three colors of the dot, and the practice.
private struct AddOnColors: View {
    let small: Bool, practice: () -> Void
    private struct One { let glyph: AddOnGlyph, name: String, tone: AroundTone, pill: (icon: String, text: String), plates: [AppStory.Plate], dot: UInt32, title: String, text: String }
    private static func plate(_ t: AroundTone, _ sign: String = "", _ news: Int = 0) -> AppStory.Plate { .init(name: "", tone: t, word: "", sign: sign, news: news) }
    private static let all = [One(glyph: .spark, name: "Mail Helper", tone: .ok, pill: ("checkmark", "All is well"), plates: [plate(.ok, "checkmark.seal"), plate(.ok), plate(.ok)], dot: 0x54e3c6, title: "Green", text: "You can forget about Pulse."),
                              One(glyph: .spark, name: "Mail Helper", tone: .warm, pill: ("eye", "Have a look"), plates: [plate(.ok, "checkmark.seal"), plate(.warm, "", 1), plate(.ok)], dot: 0xf7c948, title: "Yellow", text: "An AI tool changed. Pulse asks you one question."),
                              One(glyph: .box, name: "tint-shelf", tone: .bad, pill: ("nosign", "Act now"), plates: [plate(.bad, "nosign"), plate(.ok), plate(.warm, "", 2)], dot: 0xff6f80, title: "Red", text: "A known bad one is here. Pulse goes through it with you, step by step.")]

    var body: some View {
        VStack(spacing: 0) {
            bar
            HStack(alignment: .top, spacing: 15) {
                ForEach(Self.all, id: \.title) { o in
                    VStack(alignment: .leading, spacing: 0) {
                        AppPlates(path: "", name: o.name, tone: o.tone, plates: o.plates, pill: o.pill, size: .mini, glyph: o.glyph).frame(height: 202).accessibilityHidden(true)
                        HStack(spacing: 8) { PKDot(PK.hex(o.dot), size: 11).shadow(color: PK.hex(o.dot), radius: 6); Text(o.title).font(.system(size: 16, weight: .semibold)).foregroundStyle(AIStage.ink) }.padding(.top, 14)
                        Text(o.text).font(.system(size: 13)).lineSpacing(2).foregroundStyle(AIStage.ink2).fixedSize(horizontal: false, vertical: true).padding(.top, 5)
                    }
                    .frame(maxWidth: 160).frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
                }
            }
            .padding(.top, small ? 14 : 22)
            HStack(spacing: 14) {
                AppTile(icon: "play", tone: .say, size: 40)
                VStack(alignment: .leading, spacing: 1) { Text("Try the red one once").font(.system(size: 14.5, weight: .semibold)).foregroundStyle(PK.ink); Text("With a package that is not real.").font(.system(size: 12.5)).foregroundStyle(PK.ink2) }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                Button(small ? "Practice" : "Start the practice", action: practice).buttonStyle(.step).accessibilityLabel("Start the practice")
            }
            .padding(.horizontal, 18).padding(.vertical, 17).haloSurface(16).padding(.top, small ? 16 : 30)
        }
    }
    /// A piece of the menu bar, with the dot in it.
    private var bar: some View {
        HStack(spacing: 13) {
            Text("Your menu bar").foregroundStyle(PK.hex(0xc6d3e4)).frame(maxWidth: .infinity, alignment: .leading)
            RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.white.opacity(0.14)).overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(PK.hex(0x54e3c6), lineWidth: 1.5)).frame(width: 28, height: 22).overlay(PKDot(PK.hex(0x54e3c6), size: 11).shadow(color: PK.hex(0x54e3c6).opacity(0.6), radius: 4))
            Image(systemName: "wifi").font(.system(size: 13)); Text("9:41 AM").monospacedDigit()
        }
        .font(.system(size: 12.5)).foregroundStyle(PK.hex(0xf1f6fd)).padding(.horizontal, 13).frame(height: 32)
        .background(LinearGradient(colors: [PK.hex(0x1d3350), PK.hex(0x2b2550)], startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 10, style: .continuous)).accessibilityHidden(true)
    }
}

// MARK: - The live strip

/// The same three things as in the tour, as they are right now.
struct AddOnLiveStrip: View {
    let items: [AddOnLive], wide: Bool
    var body: some View {
        let cells = ForEach(Array(items.enumerated()), id: \.offset) { n, i in
            HStack(spacing: 12) {
                AppTile(icon: i.icon, tone: i.tone, size: 34)
                VStack(alignment: .leading, spacing: 0) {
                    Text(i.head).font(.system(size: 12)).foregroundStyle(PK.ink2); Text(i.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(PK.ink).monospacedDigit().minimumScaleFactor(0.85); Text(i.text).font(.system(size: 12)).foregroundStyle(i.mark == .bad || i.mark == .warm ? i.mark.ink : PK.ink2).monospacedDigit()
                }
                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                if i.mark != .none { Image(systemName: i.mark == .ok ? "checkmark" : "exclamationmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(i.mark == .ok ? PK.teal : i.mark.ink).accessibilityHidden(true) }
            }
            .padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: .infinity)
            .overlay(alignment: wide ? .leading : .top) { if n > 0 { Rectangle().fill(PK.line).frame(width: wide ? 1 : nil, height: wide ? nil : 1) } }.accessibilityElement(children: .combine)
        }
        Group { if wide { HStack(spacing: 0) { cells } } else { VStack(spacing: 0) { cells } } }.haloSurface(16)
    }
}
