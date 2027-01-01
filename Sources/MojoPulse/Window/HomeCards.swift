import SwiftUI

/// The cards of the menu bar menu below the alerts: two live tiles, the gauges,
/// the network with its addresses, AI, and the way into the window. Sizes are
/// from the signed-off design of 2026-12-26.

// MARK: - Live tiles

struct HomeTileCard: View {
    let tile: HomeTile
    /// The past minute: download and upload, or processor and graphics.
    let first: [MetricSample], second: [MetricSample]
    let isSpeed: Bool, paused: Bool
    private var words: Color { tile.tone?.ink ?? PK.ink2 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                PKIcon(tile.icon, size: 12).foregroundStyle(PK.blue).frame(width: 15)
                Text(tile.name).font(.system(size: 12.5, weight: .semibold))
            }
            .frame(height: 16).padding(.top, 10)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if let v = tile.value {
                    if isSpeed { Self.arrow("arrow.down", 12.5, PK.down) }
                    Text(v).font(.system(size: 23, weight: .semibold).monospacedDigit()).tracking(-0.6).fixedSize()
                    Text(tile.unit).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(PK.ink2).fixedSize()
                    Spacer(minLength: 6)
                    // A long name does better without "mostly" than cut in half.
                    ViewThatFits(in: .horizontal) { Text(tile.note).fixedSize(); Text(tile.note.hasPrefix("mostly ") ? String(tile.note.dropFirst(7)) : tile.note) }.font(.system(size: 12)).foregroundStyle(words)
                } else {
                    Text(tile.word).font(.system(size: 17, weight: .semibold)).foregroundStyle(PK.ink2)
                }
            }
            .lineLimit(1).frame(height: 27).padding(.top, 5)
            HStack(spacing: 4) {
                if tile.value != nil, !tile.second.isEmpty {
                    if isSpeed { Self.arrow("arrow.up", 9.5, PK.up) } else { RoundedRectangle(cornerRadius: 2).fill(PK.teal).frame(width: 7, height: 7) }
                }
                Text(tile.second).monospacedDigit().fixedSize(horizontal: tile.value != nil, vertical: false)
                Spacer(minLength: 4)
                // Half a number is worse than none: "slow, 240 ms" becomes "slow".
                ViewThatFits(in: .horizontal) { Text(tile.side).fixedSize(); Text(tile.side.components(separatedBy: ", ")[0]).fixedSize(); Text(verbatim: "") }.monospacedDigit().foregroundStyle(words)
            }
            .font(.system(size: 12)).foregroundStyle(PK.ink2).lineLimit(1).frame(height: 16)
            Group {
                if tile.value == nil { Rectangle().fill(PK.line).frame(height: 1).frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 14) } else { HomeLiveChart(first: first, second: second, isSpeed: isSpeed, paused: paused).padding(.horizontal, -12) }
            }
            .frame(height: 46).padding(.top, 5)
        }
        .padding(.horizontal, 12).frame(maxWidth: .infinity, alignment: .leading)
    }

    private static func arrow(_ name: String, _ size: CGFloat, _ color: Color) -> some View { Image(systemName: name).font(.system(size: size, weight: .bold)).foregroundStyle(color).accessibilityHidden(true) }
}

/// Where the lines run at one moment. Readings come every two seconds; the
/// chart runs two of them behind, so it glides instead of jumping and no part
/// that can be seen changes when the next one arrives.
struct HomePlot {
    static let span: TimeInterval = 60, lag: TimeInterval = 4.4
    /// The time at the right edge.
    let end: Date

    /// 1 inside the chart, and on its way there or out in between, so the scale
    /// changes as smoothly as the line moves.
    private func weight(_ d: Date) -> Double {
        let age = end.timeIntervalSince(d)
        return age < 0 ? max(0, 1 + age / Self.lag) : age <= Self.span ? 1 : max(0, 1 - (age - Self.span) / Self.lag)
    }
    /// Takes the jitter out of single readings; a peak that lasts stays a peak.
    static func calm(_ s: [MetricSample]) -> [MetricSample] {
        s.indices.map { i in MetricSample(timestamp: s[i].timestamp, value: (s[max(0, i - 1)].value + 2 * s[i].value + s[min(s.count - 1, i + 1)].value) / 4) }
    }
    func top(_ samples: [MetricSample]) -> Double { samples.reduce(0) { max($0, $1.value * weight($1.timestamp)) } }

    /// Points from left to right, reaching both edges when the readings do. The
    /// last value holds until the next one is here.
    func points(_ samples: [MetricSample], width: CGFloat, y: (Double) -> CGFloat) -> [CGPoint] {
        guard let from = samples.lastIndex(where: { end.timeIntervalSince($0.timestamp) >= Self.span }) ?? samples.indices.first else { return [] }
        var p = samples[from...].map { CGPoint(x: width * (1 - end.timeIntervalSince($0.timestamp) / Self.span), y: y($0.value)) }
        if let last = p.last, last.x < width { p.append(CGPoint(x: width, y: last.y)) }
        return p
    }
}

private struct HomeLiveChart: View {
    let first: [MetricSample], second: [MetricSample], isSpeed: Bool, paused: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / SmoothChart.rate(HomeMenu.width / 2, over: HomePlot.span), paused: paused)) { t in
            Canvas { c, size in
                guard let newest = [first.last, second.last].compactMap({ $0?.timestamp }).max() else { return }
                let plot = HomePlot(end: paused ? newest : t.date.addingTimeInterval(-HomePlot.lag))
                let a = HomePlot.calm(first), b = HomePlot.calm(second)
                isSpeed ? speed(&c, size, plot, a, b) : share(&c, size, plot, a, b)
            }
        }
        .mask(LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: UnitPoint(x: 0.22, y: 0.5)))
        .accessibilityElement().accessibilityLabel(isSpeed ? "Download above the line, upload below, past minute" : second.isEmpty ? "Processor use, past minute" : "Processor and graphics use, past minute")
    }

    /// Download above the line, upload below it, on one scale.
    private func speed(_ c: inout GraphicsContext, _ size: CGSize, _ plot: HomePlot, _ first: [MetricSample], _ second: [MetricSample]) {
        let zero: CGFloat = 31, over = zero - 4, under = size.height - zero - 3
        // At least 8 KB/s from line to edge, so silence looks like silence.
        let scale = max(plot.top(first) / over, plot.top(second) / under, 8192 / over)
        let down = plot.points(first, width: size.width) { zero - $0 / scale }, up = plot.points(second, width: size.width) { zero + $0 / scale }
        c.fill(Curve.area(down, to: zero), with: Self.shade(PK.down, from: 4, to: zero))
        c.fill(Curve.area(up, to: zero), with: .color(PK.up.opacity(0.16)))
        c.fill(Path(CGRect(x: 0, y: zero - 0.5, width: size.width, height: 1)), with: .color(PK.line))
        c.stroke(Curve.line(down), with: .color(PK.down), style: Self.pen(2)); c.stroke(Curve.line(up), with: .color(PK.up), style: Self.pen(1.6))
    }

    /// Both from zero up. A quiet Mac keeps a low line: the top is never under half.
    private func share(_ c: inout GraphicsContext, _ size: CGSize, _ plot: HomePlot, _ first: [MetricSample], _ second: [MetricSample]) {
        let top = min(100, max(50, plot.top(first) * 1.1, plot.top(second) * 1.1)), base = size.height - 1
        let y = { (v: Double) -> CGFloat in base - min(1, v / top) * (base - 4) }, main = plot.points(first, width: size.width, y: y)
        c.fill(Curve.area(main, to: size.height), with: Self.shade(PK.down, from: 4, to: size.height))
        c.stroke(Curve.line(main), with: .color(PK.down), style: Self.pen(2)); c.stroke(Curve.line(plot.points(second, width: size.width, y: y)), with: .color(PK.teal), style: Self.pen(1.6))
    }

    private static func pen(_ w: CGFloat) -> StrokeStyle { StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round) }
    private static func shade(_ c: Color, from: CGFloat, to: CGFloat) -> GraphicsContext.Shading { .linearGradient(Gradient(colors: [c.opacity(0.34), c.opacity(0)]), startPoint: CGPoint(x: 0, y: from), endPoint: CGPoint(x: 0, y: to)) }
}

// MARK: - Gauges

struct HomeGaugeCard: View {
    let gauges: [HomeGauge], extras: [HomeExtra]
    let open: (HomeGauge.Kind) -> Void, openPage: (PulsePage) -> Void

    var body: some View {
        PKCard {
            HStack(alignment: .top, spacing: 4) {
                ForEach(gauges) { g in
                    Button { open(g.kind) } label: { one(g) }.buttonStyle(HomeGaugeButton()).help(g.more).accessibilityLabel(g.spoken)
                }
            }
            .padding(EdgeInsets(top: 12, leading: 8, bottom: 11, trailing: 8))
            ForEach(extras) { e in
                Button { openPage(e.page) } label: { line(e) }.buttonStyle(PKRowButtonStyle())
                    .overlay(alignment: .top) { Rectangle().fill(PK.line).frame(height: 1) }
            }
        }
    }

    private static let calm = PK.pair(0x5b86ab, 0x7fa6c9), track = PK.pair(0xdbe5ec, 0x243240)

    private func one(_ g: HomeGauge) -> some View {
        let wrong = g.tone == .watch || g.tone == .serious
        let ring: Color = switch g.tone { case .watch: PK.amber; case .serious: PK.red; default: Self.calm }
        let ink: Color = wrong ? g.tone!.ink : g.tone == .neutral ? PK.ink2 : PK.ink
        return VStack(spacing: 0) {
            ZStack {
                Circle().stroke(Self.track, lineWidth: 4)
                if g.part > 0 { Circle().trim(from: 0, to: min(1, g.part)).stroke(ring, style: StrokeStyle(lineWidth: 4, lineCap: .round)).rotationEffect(.degrees(-90)).shadow(color: wrong ? ring.opacity(0.55) : .clear, radius: 5) }
                PKIcon(g.icon, size: g.kind == .battery ? 11 : 13).foregroundStyle(wrong ? ink : PK.ink2)
            }
            .frame(width: 36, height: 36).padding(4)
            .overlay(alignment: .topTrailing) {
                if g.charging { Image(systemName: "bolt.fill").font(.system(size: 9.5)).foregroundStyle(PK.ink).frame(width: 14, height: 14).background(PK.card, in: Circle()).offset(x: 2, y: -3) }
            }
            Text(g.value).font(.system(size: 13.5, weight: .bold).monospacedDigit()).foregroundStyle(ink).frame(height: 17).padding(.top, 5)
            Text(g.name).foregroundStyle(PK.ink2).frame(height: 15)
            if !g.note.isEmpty { Text(g.note).fontWeight(.semibold).foregroundStyle(ink).frame(height: 15) }
        }
        .font(.system(size: 12)).lineLimit(1).minimumScaleFactor(0.85).frame(maxWidth: .infinity).contentShape(Rectangle())
    }

    private func line(_ e: HomeExtra) -> some View {
        HStack(spacing: 7) {
            PKIcon(e.icon, size: e.icon == "pulse" ? 14 : 11.5).foregroundStyle(PK.ink2).frame(width: 15)
            // The name gives way first, never the levels.
            Text(e.name).fontWeight(.semibold).frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 13) { ForEach(e.parts.indices, id: \.self) { i in Text(e.parts[i].text).foregroundStyle(e.parts[i].tone == .neutral ? PK.ink2 : e.parts[i].tone.ink).fixedSize() } }.monospacedDigit()
        }
        .font(.system(size: 12)).lineLimit(1).padding(.horizontal, 14).frame(height: 31).contentShape(Rectangle())
    }
}

private struct HomeGaugeButton: ButtonStyle {
    @State private var over = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.background(PK.ink.opacity(c.isPressed ? 0.09 : over ? 0.05 : 0), in: RoundedRectangle(cornerRadius: 10, style: .continuous).inset(by: -4)).onHover { over = $0 }
    }
}

// MARK: - The network and its addresses

struct HomeNetCard: View {
    let net: HomeNet, open: () -> Void
    /// The address that was just copied; it says so for two seconds.
    @State private var copied: String?
    @State private var times = 0

    var body: some View {
        PKCard {
            Button(action: open) {
                HStack(spacing: 10) {
                    PKTile(net.icon, net.tone, size: 30)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(net.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).frame(minHeight: 17)
                        Text(net.text).font(.system(size: 12)).foregroundStyle(net.tone == .watch || net.tone == .serious ? net.tone.ink : PK.ink2).lineLimit(2).frame(minHeight: 16)
                    }
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    HomeChevron(size: 8.5).frame(width: 11)
                }
                .padding(EdgeInsets(top: 10, leading: 12, bottom: 9, trailing: 12)).contentShape(Rectangle())
            }
            .buttonStyle(PKRowButtonStyle()).accessibilityLabel("Network. \(net.name). \(net.text)")
            HStack(spacing: 8) { address(net.inside); address(net.outside) }.padding(EdgeInsets(top: 0, leading: 12, bottom: 12, trailing: 12))
        }
        .task(id: times) { guard copied != nil else { return }; try? await Task.sleep(for: .seconds(2)); if !Task.isCancelled { copied = nil } }
        #if DEBUG
        .onAppear { copied = HomeSamples.copied }
        #endif
    }

    @ViewBuilder private func address(_ a: HomeAddress) -> some View {
        if let v = a.value {
            let done = copied == v
            Button {
                AlertMenu.copy(v); copied = v; times += 1
                AccessibilityNotification.Announcement("Copied").post()
            } label: {
                HStack(spacing: 6) {
                    words(done ? "Copied" : a.label, v, strong: true, done: done)
                    PKIcon(done ? "checkmark" : "square.on.square", size: 11.5).foregroundStyle(PK.blue)
                }
            }
            .buttonStyle(HomeAddressButton(done: done)).help("Copy \(v)").accessibilityLabel(done ? "Copied \(v)" : "\(a.label), \(v)").accessibilityHint("Copies it")
        } else {
            words(a.label, a.word, strong: false, done: false).padding(EdgeInsets(top: 6, leading: 10, bottom: 7, trailing: 10))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(PK.line)).accessibilityElement(children: .combine)
        }
    }

    private func words(_ label: String, _ text: String, strong: Bool, done: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(.system(size: 12, weight: done ? .semibold : .regular)).foregroundStyle(done ? PK.blue : PK.ink2).minimumScaleFactor(0.85).frame(height: 15)
            Text(text).font(.system(size: 13, weight: strong ? .semibold : .regular).monospacedDigit()).foregroundStyle(strong ? PK.ink : PK.ink2).frame(height: 18)
        }
        .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct HomeAddressButton: ButtonStyle {
    let done: Bool
    @State private var over = false
    func makeBody(configuration c: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        c.label.padding(EdgeInsets(top: 6, leading: 10, bottom: 7, trailing: 8)).background(done ? PK.greenBg : PK.btn, in: shape)
            .overlay(shape.strokeBorder(done || over ? PK.sel : PK.line)).opacity(c.isPressed ? 0.7 : 1).contentShape(shape).onHover { over = $0 }
    }
}

// MARK: - AI

/// What AI is doing now, and the plan closest to running out.
struct HomeAICard: View {
    let strip: HomeStrip, plan: HomePlanLine?, seen: Bool, open: () -> Void

    var body: some View {
        PKCard {
            Button(action: open) {
                VStack(spacing: 0) {
                    if !strip.folded { HomeAIMap(strip: strip, seen: seen) }
                    HStack(spacing: strip.folded ? 10 : 8) {
                        if strip.folded { PKTile("pulse", .neutral, size: 30) }
                        VStack(alignment: .leading, spacing: 0) {
                            Text(strip.title).font(.system(size: 13, weight: .semibold)).frame(height: 17)
                            Text(strip.text).font(.system(size: 12)).foregroundStyle(strip.odd ? PK.amberInk : PK.ink2).frame(height: 16)
                        }
                        .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        HomeChevron(size: 8.5).frame(width: 11)
                    }
                    .padding(.horizontal, 12).padding(.vertical, strip.folded ? 10 : 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PKRowButtonStyle()).accessibilityLabel("AI activity. \(strip.title). \(strip.text)")
            if let plan {
                Button(action: open) { line(plan) }.buttonStyle(PKRowButtonStyle()).accessibilityLabel("\(plan.name), \(plan.text)")
                    .overlay(alignment: .top) { Rectangle().fill(PK.line).frame(height: 1) }
            }
        }
    }

    private func line(_ p: HomePlanLine) -> some View {
        HStack(spacing: 9) {
            Text(p.name).fontWeight(.semibold).fixedSize()
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(PK.track)
                    if p.used > 0 { Capsule().fill(p.tone == .serious ? PK.red : p.tone == .watch ? PK.amber : PK.up).frame(width: max(5, g.size.width * CGFloat(min(100, p.used)) / 100)) }
                }
            }
            .frame(minWidth: 30).frame(height: 5)
            Text(p.text).monospacedDigit().foregroundStyle(p.tone?.ink ?? PK.ink2).fixedSize()
            HomeChevron(size: 8.5).frame(width: 11)
        }
        .font(.system(size: 12)).lineLimit(1).padding(.horizontal, 12).frame(height: 33).contentShape(Rectangle())
    }
}

/// The map of the AI page in small, with the same rules: a dot is data, a still
/// line is only a connection, and flat bars mean the AI tool is quiet.
private struct HomeAIMap: View {
    let strip: HomeStrip, seen: Bool
    @State private var motion = AIMotion(.home)
    /// The last dots are still on their way, or a name is.
    @State private var ending = true
    @Environment(\.accessibilityReduceMotion) private var still
    private typealias S = AIStage

    /// One picture, for those who asked for less motion and for drawings of the menu.
    private var stopped: Bool { still || PageDrawing.on }
    private struct Move: Equatable { var works: Bool, seen: Bool, names: [String] }

    var body: some View {
        let works = strip.moves, map = strip.map, ys = HomeStrip.heights(strip.rows.count), names = strip.rows.map(\.ai)
        ZStack(alignment: .topLeading) {
            TimelineView(.animation(minimumInterval: 1 / PageDrawing.rate, paused: stopped || !seen || !(works || ending))) { _ in
                Canvas { c, _ in draw(&c, map, PageDrawing.on ? Double(map.upTo) + AIMotion.lag - 0.1 : Date().timeIntervalSince1970) }
            }
            ZStack(alignment: .topLeading) {
                ForEach(Array(zip(strip.rows, ys)), id: \.0.id) { r, y in row(r).offset(y: y - 8).transition(.opacity) }
            }
            .animation(stopped || !seen ? nil : AIMotion.curve, value: names)
            if strip.blind { Text("Not known\nright now").font(.system(size: 12)).foregroundStyle(S.ink2).lineSpacing(1.5).offset(x: 208, y: 18) }
        }
        .frame(width: HomeStrip.size.width, height: HomeStrip.size.height, alignment: .topLeading).background(S.mac).clipped()
        .task(id: Move(works: works, seen: seen, names: names)) { ending = true; guard !works else { return }; try? await Task.sleep(for: .seconds(AIMotion.lag + 3)); if !Task.isCancelled { ending = false } }
    }

    private func row(_ r: HomeStrip.Row) -> some View {
        let moves = AIMapLayout.moves(r.seconds, upTo: strip.upTo)
        return ZStack(alignment: .topLeading) {
            Text(r.name).foregroundStyle(r.level > 0 ? S.ink : S.ink2).frame(width: HomeStrip.start - 38, height: 16, alignment: .leading).offset(x: 33.5)
            if let place = r.place {
                Circle().strokeBorder(r.odd ? S.amber : moves ? S.ink : S.dot, lineWidth: 2).background(Circle().fill(S.out)).frame(width: 8, height: 8).offset(x: HomeStrip.end, y: 4)
                Text(place).foregroundStyle(r.odd ? S.amber : moves ? S.ink : S.ink2).frame(width: HomeStrip.size.width - HomeStrip.end - 16, height: 16, alignment: .leading).offset(x: HomeStrip.end + 13)
            } else if r.level > 0, !strip.blind {
                Text("On this Mac").fontWeight(.regular).foregroundStyle(S.ink2).frame(width: HomeStrip.edge - HomeStrip.start - 4, height: 16, alignment: .leading).offset(x: HomeStrip.start)
            }
        }
        .font(.system(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
        .frame(width: HomeStrip.size.width, height: 16, alignment: .topLeading)
    }

    private func draw(_ c: inout GraphicsContext, _ map: AIMapLayout, _ t: Double) {
        let h = HomeStrip.size.height, edge = HomeStrip.edge
        c.fill(Path(CGRect(x: edge, y: 0, width: HomeStrip.size.width - edge, height: h)), with: .color(S.out))
        motion.step(map, at: t, k: 1, jump: stopped || !seen)
        var sparks: [NetSpark] = []
        for l in motion.lines(at: t, k: 1) {
            guard let y = motion.spot(.ai(l.f.ai), at: t)?.frame.midY, l.light > 0.01 else { continue }
            for (out, way) in [(true, l.out), (false, l.back)] {
                let at = y + (out ? -3 : 3), warn = out && l.f.warn, length = HomeStrip.end - HomeStrip.start
                var p = Path(); p.move(to: CGPoint(x: HomeStrip.start, y: at)); p.addLine(to: CGPoint(x: HomeStrip.end, y: at))
                c.stroke(p, with: .color((warn ? S.amber : out ? S.up : S.down).opacity(l.light * (warn ? 0.8 : 0.3 + 0.12 * way.lit))), style: StrokeStyle(lineWidth: way.width, lineCap: .round))
                guard !still else { continue }
                for d in way.dots where d.at >= 0 && d.at <= length {
                    sparks.append(NetSpark(at: CGPoint(x: out ? HomeStrip.start + d.at : HomeStrip.end - d.at, y: at), r: d.size * 1.3, tail: 0, tone: warn ? 2 : out ? 0 : 1, light: l.light * Double(min(1, d.at / 12, (length - d.at) / 12))))
                }
            }
        }
        NetGlow.draw(&c, sparks, crisp: true)
        var e = Path(); e.move(to: CGPoint(x: edge, y: 0)); e.addLine(to: CGPoint(x: edge, y: h))
        c.stroke(e, with: .color(S.edge.opacity(0.13)), lineWidth: 7); c.stroke(e, with: .color(S.edge.opacity(0.9)), lineWidth: 1.4)
        // The bars follow how hard it works, and lie flat when it does not.
        let clock = stopped || !seen ? 4.4 : t.truncatingRemainder(dividingBy: 100_000) * 3.2
        for (_, a) in motion.cards(at: t) {
            for b in 0..<4 {
                let at = clock + Double(b) * 0.37, i = Int(at), u = Double(NetGlide.ease(at - Double(i))), p = AIMotion.chance(b + 3 + a.n * 11, i), q = AIMotion.chance(b + 3 + a.n * 11, i + 1)
                let tall = 2.5 + CGFloat(a.level * 10.5 * (0.2 + 0.8 * (p + (q - p) * u))), bar = Path(roundedRect: CGRect(x: a.box.frame.minX + CGFloat(b) * 4, y: a.box.frame.midY - tall / 2, width: 2.5, height: tall), cornerRadius: 1.25)
                c.fill(bar, with: .color(S.idle.opacity(a.box.light))); if a.busy > 0.01 { c.fill(bar, with: .color(S.edge.opacity(a.box.light * a.busy))) }
            }
        }
    }
}

// MARK: - The way into the window

/// All add-ons in one line: how many there are, and whether one of them needs a look.
struct HomeAddOnRow: View {
    let line: HomeAddOnLine, open: () -> Void
    var body: some View {
        let tint = line.tone.map { $0 == .serious ? PK.redInk : $0.ink }
        Button(action: open) {
            HStack(spacing: 8) {
                PKIcon("cube", size: 13.5).foregroundStyle(tint ?? (line.isLookedUp ? PK.blue : PK.ink2)).frame(width: 16)
                Text(line.name).font(.system(size: 12.5, weight: .semibold)).frame(maxWidth: .infinity, alignment: .leading)
                Text(line.text).font(.system(size: 12, weight: tint == nil ? .regular : .semibold)).foregroundStyle(tint ?? PK.ink2).layoutPriority(1)
                HomeChevron(size: 8.5).frame(width: 11)
            }
            .lineLimit(1).padding(.horizontal, 12).frame(height: 36)
        }
        .buttonStyle(HomeCardButton(radius: 14)).accessibilityLabel("\(line.name). \(line.text)")
    }
}

struct HomePlaces: View {
    let places: [HomeReading.Place], open: (PulsePage) -> Void
    var body: some View {
        HStack(spacing: 8) {
            ForEach(places, id: \.name) { p in
                let tint = p.tone.map { $0 == .serious ? PK.redInk : $0.ink }
                Button { open(p.page) } label: {
                    VStack(spacing: 1) {
                        PKIcon(p.icon, size: 13).foregroundStyle(tint ?? PK.blue).frame(height: 17)
                        Text(p.name).font(.system(size: 12.5, weight: .semibold)).frame(height: 16).padding(.top, 3)
                        Text(p.text).font(.system(size: 12)).foregroundStyle(tint ?? PK.ink2).minimumScaleFactor(0.85).frame(height: 15)
                    }
                    .lineLimit(1).padding(.horizontal, 6).padding(.vertical, 9).frame(maxWidth: .infinity)
                }
                .buttonStyle(HomeCardButton(radius: 14)).accessibilityLabel("\(p.name). \(p.text)")
            }
        }
    }
}

/// A whole card that can be clicked.
struct HomeCardButton: ButtonStyle {
    var radius: CGFloat = 16
    @State private var over = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.overlay(PK.ink.opacity(c.isPressed ? 0.08 : over ? 0.04 : 0).allowsHitTesting(false)).haloSurface(radius)
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous)).onHover { over = $0 }
    }
}
