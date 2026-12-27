import AppKit
import SwiftUI

/// The one line chart of Pulse: smooth, gliding while it is live, and readable
/// at any moment by pointing at it. Sizes are from the signed-off design
/// "Smooth charts" of 2026-12-26.

// MARK: - The line

/// A smooth line through its readings that never goes above or below them.
enum Curve {
    static func slopes(_ p: [CGPoint]) -> [CGFloat] {
        guard p.count > 1 else { return p.map { _ in 0 } }
        let d = zip(p, p.dropFirst()).map { a, b in b.x > a.x ? (b.y - a.y) / (b.x - a.x) : 0 }
        return [d[0]] + zip(d, d.dropFirst()).map { $0 * $1 <= 0 ? 0 : 2 * $0 * $1 / ($0 + $1) } + [d[d.count - 1]]
    }

    /// Evenly spaced readings as a soft line without corners. Jitter is taken out
    /// of live readings. `exact` stays close to each reading, for saved ones, so a
    /// short peak keeps its height. Never above or below what was read.
    static func silk(_ p: [CGPoint], exact: Bool) -> [CGPoint] {
        guard p.count > 2, let low = p.map(\.y).min(), let high = p.map(\.y).max() else { return p }
        let n = p.count, v = p.map(\.y)
        // Mirrored past the ends, so the line begins and ends at its own readings.
        func at(_ a: [CGFloat], _ i: Int) -> CGFloat { i < 0 ? 2 * a[0] - a[-i] : i >= n ? 2 * a[n - 1] - a[2 * (n - 1) - i] : a[i] }
        let c = exact ? v.indices.map { 2 * v[$0] - (at(v, $0 - 1) + 4 * v[$0] + at(v, $0 + 1)) / 6 } : v
        var out: [CGPoint] = []; out.reserveCapacity(n * 3)
        for i in 0..<(n - 1) {
            let a = at(c, i - 1), b = c[i], d = c[i + 1], e = at(c, i + 2)
            for k in 0..<3 {
                let t = CGFloat(k) / 3, u = 1 - t
                let y = (u * u * u * a + (3 * t * t * t - 6 * t * t + 4) * b + (3 * u * u * u - 6 * u * u + 4) * d + t * t * t * e) / 6
                out.append(CGPoint(x: p[i].x + (p[i + 1].x - p[i].x) * t, y: min(high, max(low, y))))
            }
        }
        return out + [p[n - 1]]
    }

    static func line(_ p: [CGPoint]) -> Path {
        var path = Path(); guard let first = p.first else { return path }
        let m = slopes(p); path.move(to: first)
        for i in 1..<max(1, p.count) {
            let a = p[i - 1], b = p[i], h = (b.x - a.x) / 3
            path.addCurve(to: b, control1: CGPoint(x: a.x + h, y: a.y + m[i - 1] * h), control2: CGPoint(x: b.x - h, y: b.y - m[i] * h))
        }
        return path
    }

    static func area(_ p: [CGPoint], to base: CGFloat) -> Path {
        guard let a = p.first, let b = p.last else { return Path() }
        var path = line(p); path.addLine(to: CGPoint(x: b.x, y: base)); path.addLine(to: CGPoint(x: a.x, y: base)); path.closeSubpath()
        return path
    }

    /// The height of the drawn line at `x`; nil outside it.
    static func value(_ p: [CGPoint], at x: CGFloat) -> CGFloat? {
        guard let first = p.first, let last = p.last, x >= first.x, x <= last.x else { return nil }
        guard let i = p.firstIndex(where: { $0.x >= x }), i > 0 else { return first.y }
        let a = p[i - 1], b = p[i], h = b.x - a.x; guard h > 0 else { return b.y }
        let m = slopes(Array(p[max(0, i - 2)...min(p.count - 1, i + 1)])), k = i == 1 ? 0 : 1, t = (x - a.x) / h, u = 1 - t
        return u * u * (1 + 2 * t) * a.y + t * t * (1 + 2 * u) * b.y + h * t * u * (u * m[k] - t * m[k + 1])
    }
}

/// One line of a chart: unbroken stretches of readings, x the time in seconds
/// and y the value. Between two stretches Pulse was not watching.
struct ChartLine {
    let runs: [[CGPoint]], color: Color
    var fill: Bool, below: Bool

    init(runs: [[CGPoint]], _ color: Color, fill: Bool = true, below: Bool = false) { self.runs = runs; self.color = color; self.fill = fill; self.below = below }

    /// Saved readings, in even steps from `from` to `to`. An empty step is a gap.
    init(_ steps: [Double?], _ color: Color, from: Date, to: Date, fill: Bool = true, below: Bool = false) {
        let a = from.timeIntervalSinceReferenceDate, step = to.timeIntervalSince(from) / Double(max(1, steps.count - 1))
        var runs: [[CGPoint]] = [], run: [CGPoint] = []
        for (i, v) in steps.enumerated() {
            if let v { run.append(CGPoint(x: a + Double(i) * step, y: v)) } else if !run.isEmpty { runs.append(run); run = [] }
        }
        if !run.isEmpty { runs.append(run) }
        self.init(runs: runs.map { Curve.silk($0, exact: true) }, color, fill: fill, below: below)
    }

    /// Live readings. They are averaged over steps of the clock, not of the
    /// chart, so a part that has been drawn keeps its shape while it moves.
    init(live s: [MetricSample], _ color: Color, step: TimeInterval, join: TimeInterval, fill: Bool = true, below: Bool = false) {
        var runs: [[CGPoint]] = [], at = -1.0, sum = 0.0, n = 0.0
        func close() {
            guard n > 0 else { return }
            let p = CGPoint(x: (at + 0.5) * step, y: sum / n)
            // A clock that was set back starts a new stretch.
            guard let last = runs.last?.last, p.x > last.x, p.x - last.x <= join else { runs.append([p]); return }
            let steps = max(1, Int(((p.x - last.x) / step).rounded()))
            for i in 1...steps { let t = Double(i) / Double(steps); runs[runs.count - 1].append(CGPoint(x: last.x + (p.x - last.x) * t, y: last.y + (p.y - last.y) * t)) }
        }
        for r in s {
            let k = (r.timestamp.timeIntervalSinceReferenceDate / step).rounded(.down)
            if k != at { close(); (at, sum, n) = (k, 0, 0) }
            sum += r.value; n += 1
        }
        close()
        self.init(runs: runs.map { Curve.silk($0, exact: false) }, color, fill: fill, below: below)
    }

    /// A handful of readings, each drawn at its own time.
    init(readings s: [MetricSample], _ color: Color, join: TimeInterval) {
        var runs: [[CGPoint]] = []
        for r in s {
            let p = CGPoint(x: r.timestamp.timeIntervalSinceReferenceDate, y: r.value)
            if let last = runs.last?.last, p.x - last.x <= join { runs[runs.count - 1].append(p) } else { runs.append([p]) }
        }
        self.init(runs: runs.map { Curve.silk($0, exact: true) }, color)
    }

    /// What the line says at a moment. nil in a gap.
    func value(at d: Date) -> Double? {
        let x = d.timeIntervalSinceReferenceDate
        return runs.lazy.compactMap { Curve.value($0, at: x).map(Double.init) }.first
    }
    func highest(since d: Date) -> Double? { let x = d.timeIntervalSinceReferenceDate; return runs.joined().filter { $0.x >= x }.map { Double($0.y) }.max() }
    /// Enough to draw a line.
    var isDrawable: Bool { runs.contains { $0.count > 1 } }
}

// MARK: - The chart

/// Where someone points: that moment, and the right edge of a live chart that
/// stands still meanwhile.
struct ChartMoment: Equatable { var at: Date, end: Date }

struct ChartSpec {
    /// A tinted time: no internet, or slow.
    struct Band { let from: Date, to: Date, color: Color, name: String }
    /// A dashed line with a few words: "Your usual", "Hot from 80 °C".
    struct Guide { let value: Double, text: String; var leading = false, under = false }

    var lines: [ChartLine], span: TimeInterval
    /// The right edge. nil: live, a little behind the clock, so nothing that can
    /// be seen changes when the next reading comes.
    var end: Date?, lag: TimeInterval = 10
    var bottom = 0.0, top: Double
    /// Room above the top line.
    var room: CGFloat = 14
    /// Words under a line across the chart, by its share of the height.
    var scale: [(at: Double, text: String)] = [], inset: CGFloat = 12
    var fades = false, shade = 0.34
    var guide: Guide?, bands: [Band] = []
    /// From here on the line is yellow, then red.
    var heat: (warm: Double, hot: Double)?
    /// Said in a gap that is wide enough.
    var gap = ""
    /// A dot where the line ends, for a line that is still being measured.
    var tip = false

    var isMirrored: Bool { lines.contains(where: \.below) }
    /// Up and down share one scale. This is how much higher the top must be than
    /// the highest upload, so that it fits below the line.
    static let mirror = 2.15

    func ink(_ i: Int, _ v: Double) -> Color { if i == 0, let heat { v >= heat.hot ? PK.red : v >= heat.warm ? PK.amber : lines[i].color } else { lines[i].color } }
}

/// Turns times and values into places on a chart of one size.
struct ChartPlan {
    let size: CGSize, end: Double, span: Double, bottom: Double, room: CGFloat, base: CGFloat, perUnit: CGFloat

    init(_ s: ChartSpec, _ size: CGSize, end: Date) {
        self.size = size; self.end = end.timeIntervalSinceReferenceDate; span = max(1, s.span); bottom = s.bottom; room = s.room
        base = s.isMirrored ? (size.height * 0.69).rounded() : size.height - 1
        perUnit = (base - s.room) / max(s.top - s.bottom, .leastNonzeroMagnitude)
    }
    func x(_ t: Double) -> CGFloat { size.width * (1 - (end - t) / span) }
    func x(_ d: Date) -> CGFloat { x(d.timeIntervalSinceReferenceDate) }
    func y(_ v: Double, below: Bool = false) -> CGFloat {
        below ? min(size.height - 2, base + max(0, v - bottom) * perUnit) : min(base, max(2, base - (v - bottom) * perUnit))
    }
    func date(_ x: CGFloat) -> Date { Date(timeIntervalSinceReferenceDate: end - span * (1 - min(1, max(0, x / max(1, size.width))))) }

    /// The part of a stretch that can be seen, one reading more on each side.
    func points(_ run: [CGPoint], below: Bool) -> [CGPoint] {
        guard let last = run.last, last.x >= end - span, let first = run.first, first.x <= end + span / 1000 else { return [] }
        let a = run.lastIndex { $0.x <= end - span } ?? 0, b = run.firstIndex { $0.x > end }.map { min(run.count - 1, $0 + 1) } ?? run.count - 1
        guard a <= b else { return [] }
        return run[a...b].map { CGPoint(x: x($0.x), y: y($0.y, below: below)) }
    }
}

struct SmoothChart: View, Animatable {
    private let given: ChartSpec
    /// The scale changes as smoothly as the line moves.
    private var top: Double
    nonisolated var animatableData: Double { get { top } set { top = newValue } }
    private var spec: ChartSpec { var s = given; s.top = top; return s }
    @Binding var pointed: ChartMoment?
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var seen = true

    init(_ spec: ChartSpec, pointed: Binding<ChartMoment?> = .constant(nil)) { given = spec; top = spec.top; _pointed = pointed }

    /// Quarter steps of a point look like steady motion. More pictures only cost power.
    /// Half a point each time is one dot on the screen. Slower in Low Power Mode.
    static func rate(_ width: CGFloat, over span: TimeInterval, lowPower: Bool = ProcessInfo.processInfo.isLowPowerModeEnabled) -> Double { PageDrawing.rate > 24 ? PageDrawing.rate : lowPower ? 4 : min(PageDrawing.rate, max(4, width / span * 2)) }

    private var newest: Date {
        let last: [Double] = spec.lines.compactMap { l in l.runs.last?.last.map { Double($0.x) } }
        return last.max().map { Date(timeIntervalSinceReferenceDate: $0) } ?? Date()
    }
    private var rests: Bool { still || PageDrawing.on }
    /// The right edge when nothing moves.
    private var edge: Date { pointed?.end ?? spec.end ?? newest }

    var body: some View {
        GeometryReader { g in layers(g.size).contentShape(Rectangle()).onContinuousHover { point($0, g.size) } }
    }

    private func layers(_ size: CGSize) -> some View {
        ZStack {
            Canvas { c, size in under(&c, ChartPlan(spec, size, end: edge)) }
            moving(size.width).mask { shape }
            Canvas { c, size in over(&c, ChartPlan(spec, size, end: edge)) }
            if spec.tip { tipView(ChartPlan(spec, size, end: edge)) }
        }
    }

    @ViewBuilder private func moving(_ width: CGFloat) -> some View {
        if spec.end != nil || rests || pointed != nil { Canvas { c, size in lines(&c, ChartPlan(spec, size, end: edge)) } } else {
            TimelineView(.animation(minimumInterval: 1 / Self.rate(width, over: spec.span), paused: !seen)) { t in
                Canvas { c, size in lines(&c, ChartPlan(spec, size, end: t.date.addingTimeInterval(-spec.lag))) }
            }
            .background { SeenReader(seen: $seen) }
        }
    }

    /// A live line comes out of nothing on the left.
    @ViewBuilder private var shape: some View {
        if spec.fades { LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: UnitPoint(x: 0.14, y: 0.5)) } else { Rectangle() }
    }

    private func point(_ p: HoverPhase, _ size: CGSize) {
        guard case .active(let at) = p else { pointed = nil; return }
        let end = spec.end ?? pointed?.end ?? (rests ? newest : Date().addingTimeInterval(-spec.lag))
        pointed = ChartMoment(at: ChartPlan(spec, size, end: end).date(at.x), end: end)
    }

    // MARK: Drawing

    private func under(_ c: inout GraphicsContext, _ p: ChartPlan) {
        for b in spec.bands {
            let a = p.x(b.from), z = max(a + 4, p.x(b.to)); guard z > 0, a < p.size.width else { continue }
            c.fill(Path(roundedRect: CGRect(x: a, y: 0, width: z - a, height: p.size.height), cornerRadius: 5), with: .color(b.color.opacity(0.17)))
        }
        for s in spec.scale where s.at > 0 { level(&c, p, y: p.base - s.at * (p.base - p.room), PK.line.opacity(0.8)) }
        if spec.isMirrored { level(&c, p, y: p.base, PK.ink3.opacity(0.55)) }
    }
    private func level(_ c: inout GraphicsContext, _ p: ChartPlan, y: CGFloat, _ color: Color, dash: [CGFloat] = []) {
        c.stroke(Path { $0.move(to: CGPoint(x: 0, y: y)); $0.addLine(to: CGPoint(x: p.size.width, y: y)) }, with: .color(color), style: StrokeStyle(lineWidth: 1, dash: dash))
    }

    private func lines(_ c: inout GraphicsContext, _ p: ChartPlan) {
        c.clip(to: Path(CGRect(origin: .zero, size: p.size)))
        for (i, l) in spec.lines.enumerated() {
            var before: CGPoint?
            for (k, run) in l.runs.enumerated() {
                var at = p.points(run, below: l.below); guard let first = at.first, var last = at.last else { continue }
                // The newest reading holds until the next one is here.
                if spec.end == nil, k == l.runs.count - 1, last.x < p.size.width { last = CGPoint(x: p.size.width, y: last.y); at.append(last) }
                if let before { join(&c, p, before, first) }
                before = last
                guard at.count > 1 else { continue }
                if l.fill { c.fill(Curve.area(at, to: p.base), with: shade(l, p)) }
                c.stroke(Curve.line(at), with: pen(i, p), style: StrokeStyle(lineWidth: i == 0 ? 2 : 1.8, lineCap: .round, lineJoin: .round))
            }
        }
    }

    /// Pulse was not watching here: dots from one side to the other.
    private func join(_ c: inout GraphicsContext, _ p: ChartPlan, _ a: CGPoint, _ b: CGPoint) {
        c.stroke(Path { $0.move(to: a); $0.addLine(to: b) }, with: .color(PK.ink3), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, dash: [0.5, 5.5]))
        let left = max(0, a.x), right = min(p.size.width, b.x)
        guard !spec.gap.isEmpty, right - left > 80 else { return }
        let y = max(a.y, b.y) + 13
        c.draw(Text(spec.gap).font(.system(size: 11.5)).foregroundStyle(PK.ink3), at: CGPoint(x: (left + right) / 2, y: y < p.size.height - 8 ? y : min(a.y, b.y) - 13))
    }

    private func shade(_ l: ChartLine, _ p: ChartPlan) -> GraphicsContext.Shading {
        let up = !l.below
        return .linearGradient(Gradient(colors: up ? [l.color.opacity(spec.shade), l.color.opacity(0)] : [l.color.opacity(0.05), l.color.opacity(0.22)]), startPoint: CGPoint(x: 0, y: up ? p.room : p.base), endPoint: CGPoint(x: 0, y: up ? p.base : p.size.height))
    }

    private func pen(_ i: Int, _ p: ChartPlan) -> GraphicsContext.Shading {
        guard i == 0, let heat = spec.heat else { return .color(spec.lines[i].color) }
        let h = p.size.height, warm = h - p.y(heat.warm), hot = h - p.y(heat.hot), own = spec.lines[i].color
        let stops: [(CGFloat, Color)] = [(warm - 4, own), (warm + 4, PK.amber), (max(warm + 4, hot - 3), PK.amber), (max(warm + 4, hot + 3), PK.red)]
        return .linearGradient(Gradient(stops: stops.map { .init(color: $0.1, location: min(1, max(0, $0.0 / h))) }), startPoint: CGPoint(x: 0, y: h), endPoint: .zero)
    }

    private func over(_ c: inout GraphicsContext, _ p: ChartPlan) {
        func words(_ t: String, _ color: Color, _ x: CGFloat, _ y: CGFloat, _ a: UnitPoint) { c.draw(Text(t).font(.system(size: 11.5)).foregroundStyle(color), at: CGPoint(x: x, y: y), anchor: a) }
        for s in spec.scale where !s.text.isEmpty { words(s.text, PK.ink3, spec.inset, s.at > 0 ? p.base - s.at * (p.base - p.room) + 10 : p.size.height - 14, .leading) }
        if let g = spec.guide {
            let y = p.y(g.value); level(&c, p, y: y, PK.ink2.opacity(0.8), dash: [3, 5])
            words(g.text, PK.ink2, g.leading ? 12 : p.size.width - 12, g.under ? y + 12 : y - 11, g.leading ? .leading : .trailing)
        }
        guard let m = pointed else { return }
        let x = p.x(m.at)
        c.stroke(Path { $0.move(to: CGPoint(x: x, y: 0)); $0.addLine(to: CGPoint(x: x, y: p.size.height)) }, with: .color(PK.ink2), lineWidth: 1)
        for (i, l) in spec.lines.enumerated() {
            guard let v = l.value(at: m.at) else { continue }
            let dot = Path(ellipseIn: CGRect(x: x - 4.5, y: p.y(v, below: l.below) - 4.5, width: 9, height: 9))
            c.fill(dot, with: .color(spec.ink(i, v))); c.stroke(dot, with: .color(PK.card), lineWidth: 2)
        }
    }

    @ViewBuilder private func tipView(_ p: ChartPlan) -> some View {
        if let l = spec.lines.first, let last = l.runs.last?.last { ChartTip(color: l.color, still: rests).position(x: p.x(last.x), y: p.y(last.y, below: l.below)) }
    }
}

private struct ChartTip: View {
    let color: Color, still: Bool
    @State private var wide = false
    var body: some View {
        ZStack {
            Circle().fill(color.opacity(wide ? 0.12 : 0.3)).frame(width: 10, height: 10).scaleEffect(wide ? 1.4 : 1)
            Circle().fill(color).frame(width: 5.6, height: 5.6)
        }
        .onAppear { if !still { withAnimation(.easeInOut(duration: 1.2).repeatForever()) { wide = true } } }
        .accessibilityHidden(true)
    }
}

/// Whether any of the window can be seen. A chart nobody sees does not move.
private struct SeenReader: NSViewRepresentable {
    @Binding var seen: Bool
    func makeNSView(context: Context) -> Reader { let v = Reader(); v.tell = { [$seen] s in if $seen.wrappedValue != s { $seen.wrappedValue = s } }; return v }
    func updateNSView(_ v: Reader, context: Context) {}

    final class Reader: NSView {
        var tell: (Bool) -> Void = { _ in }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            guard let window else { return }
            NotificationCenter.default.addObserver(self, selector: #selector(look), name: NSWindow.didChangeOcclusionStateNotification, object: window)
            DispatchQueue.main.async { [weak self] in self?.look() }
        }
        @objc private func look() { guard let window else { return }; tell(window.occlusionState.contains(.visible)) }
    }
}

// MARK: - Around the chart

struct ChartMark: Equatable { let at: Double, text: String
    /// Evenly from the left edge to the right edge.
    static func even(_ words: [String]) -> [ChartMark] { words.enumerated().map { ChartMark(at: Double($0) / Double(max(1, words.count - 1)), text: $1) } }

    /// The marks of the spans Performance and Network share.
    static func past(_ span: TimeInterval, now: Date = Date()) -> [ChartMark] {
        switch span {
        case ...300: return even(["5 min ago", "4 min", "3 min", "2 min", "1 min", "now"])
        case ...7200: return even((0..<4).map { NetText.clock(now.addingTimeInterval(-span * Double(4 - $0) / 4)) } + ["now"])
        default:
            // A day's name stands where that day begins.
            let c = Calendar.current, from = now.addingTimeInterval(-span)
            let days = (0..<8).compactMap { c.date(byAdding: .day, value: -$0, to: c.startOfDay(for: now)) }.reversed().filter { $0 >= from }
            return days.map { ChartMark(at: $0.timeIntervalSince(from) / span, text: $0.formatted(.dateTime.weekday(.wide))) }.filter { $0.at < 0.89 } + [ChartMark(at: 1, text: "now")]
        }
    }
}

/// The times under a chart, each centered on its own moment.
struct ChartAxis: View {
    let marks: [ChartMark]
    /// A highlighted moment. Marks close to it step aside.
    var pointed: (at: Double, text: String)?
    var inset: CGFloat = 12
    @State private var width: CGFloat = 600

    var body: some View {
        Places(at: marks.map(\.at) + (pointed.map { [$0.at] } ?? []), inset: inset) {
            ForEach(marks.indices, id: \.self) { i in Text(marks[i].text).foregroundStyle(PK.ink3).opacity(pointed.map { abs($0.at - marks[i].at) * width < 74 } ?? false ? 0 : 1) }
            if let pointed { Text(pointed.text).font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(PK.onSel).padding(.horizontal, 10).padding(.vertical, 2).background(PK.sel, in: Capsule(style: .circular)).padding(.vertical, -3) }
        }
        .font(.system(size: 11.5)).lineLimit(1).frame(height: 15).onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }.accessibilityHidden(true)
    }

    private struct Places: Layout {
        let at: [Double], inset: CGFloat
        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { CGSize(width: proposal.width ?? 300, height: subviews.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0) }
        func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            for (i, v) in subviews.enumerated() where i < at.count {
                let w = v.sizeThatFits(.unspecified).width, x = min(b.width - inset - w, max(inset, b.width * at[i] - w / 2))
                v.place(at: CGPoint(x: b.minX + x, y: b.midY), anchor: .leading, proposal: .unspecified)
            }
        }
    }
}

enum ChartWords {
    /// "3:12:40 PM" on a chart of minutes, "3:12 PM" on one of hours, "Wed, 3 PM" on a week.
    static func moment(_ d: Date, span: TimeInterval, now: Date = Date()) -> String {
        if span <= 900 { return d.formatted(date: .omitted, time: .standard) }
        if span <= 2 * 86_400 { return Calendar.current.isDate(d, inSameDayAs: now) ? NetText.clock(d) : NetText.when(d, now: now, alwaysTime: true) }
        if span <= 8 * 86_400 { return "\(d.formatted(.dateTime.weekday(.abbreviated))), \(d.formatted(.dateTime.hour()))" }
        return "\(NetText.date(d, now: now)), \(d.formatted(.dateTime.hour()))"
    }
    /// Beside the values of a moment: "Slow, 12:33 PM", "No readings, 2:40 AM".
    static func note(_ d: Date, span: TimeInterval, band: String?, isRead: Bool, now: Date = Date()) -> String { [band ?? (isRead ? nil : "No readings"), moment(d, span: span, now: now)].compactMap { $0 }.joined(separator: ", ") }
    /// "at 3:12 PM", but "Wed, 3 PM".
    static func at(_ d: Date, span: TimeInterval, now: Date = Date()) -> String { let t = moment(d, span: span, now: now); return t.first?.isNumber == true ? "at \(t)" : t }
}

/// A chart in its card, with the times below it. Pointing at it says what the
/// lines were at that moment.
struct ChartCard: View {
    let spec: ChartSpec, name: String
    var height: CGFloat = 150
    let marks: [ChartMark]
    /// Said instead of a line.
    var empty = ""
    /// Other words for a moment than the time of day.
    var when: ((Date) -> String)?
    /// The words for a value of one line.
    let say: (Double) -> String
    @State private var pointed: ChartMoment?

    var body: some View {
        PKCard {
            VStack(spacing: 0) {
                SmoothChart(spec, pointed: $pointed).animation(.smooth(duration: 0.6), value: spec.top).frame(height: height)
                    .overlay(alignment: .topLeading) { if let pointed, empty.isEmpty { GeometryReader { g in ChartTag(x: ChartPlan(spec, g.size, end: pointed.end).x(pointed.at), room: g.size.width) { tag(pointed) } }.allowsHitTesting(false) } }
                    .overlay { if !empty.isEmpty { Text(empty).font(.system(size: 12.5)).foregroundStyle(PK.ink2).padding(.horizontal, 60).multilineTextAlignment(.center) } }
                PK.line.frame(height: 1)
                ChartAxis(marks: marks).padding(.top, 7).padding(.bottom, 9)
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(name).accessibilityValue(spoken)
        #if DEBUG
        .task(id: spec.end) { pointed = PreviewFakes.moment(spec.span, end: spec.end ?? Date()) ?? pointed }
        #endif
    }

    @ViewBuilder private func tag(_ m: ChartMoment) -> some View {
        let v = spec.lines.enumerated().compactMap { i, l in l.value(at: m.at).map { (i, $0) } }
        ForEach(v, id: \.0) { i, x in
            HStack(spacing: 6) { if v.count > 1 { RoundedRectangle(cornerRadius: 2.5).fill(spec.lines[i].color).frame(width: 9, height: 9) }; Text(say(x)).fontWeight(.semibold) }
        }
        Text(when?(m.at) ?? ChartWords.note(m.at, span: spec.span, band: spec.bands.first { $0.from <= m.at && m.at <= $0.to }?.name, isRead: !v.isEmpty)).foregroundStyle(PK.ink2)
    }

    private var spoken: String {
        guard empty.isEmpty else { return empty }
        return spec.lines.compactMap { $0.runs.last?.last.map { say($0.y) } }.first.map { "Last reading \($0)" } ?? ""
    }
}

/// The past minute in a tile or a pinned widget: no words, only the line.
struct LiveStrip: View {
    let first: [MetricSample]
    /// Upload, drawn below the line.
    var second: [MetricSample]?
    let color: Color
    /// The lowest top, so that silence looks like silence.
    let least: Double
    var body: some View {
        let since = Date().addingTimeInterval(-65), a = ChartLine(live: first, color, step: 2, join: 12), b = second.map { ChartLine(live: $0, PK.up, step: 2, join: 12, below: true) }
        let top = max((a.highest(since: since) ?? 0) * (b == nil ? 1.4 : 1.1), (b?.highest(since: since) ?? 0) * ChartSpec.mirror, least)
        SmoothChart(ChartSpec(lines: [a] + (b.map { [$0] } ?? []), span: 60, lag: 5, top: top, room: 5, fades: true)).allowsHitTesting(false).animation(.smooth(duration: 0.6), value: top)
    }
}

/// The small label beside the pointer. It changes sides in the right half and
/// never leaves the chart.
private struct ChartTag<Content: View>: View {
    let x: CGFloat, room: CGFloat
    @ViewBuilder var content: Content
    @State private var width: CGFloat = 0
    var body: some View {
        HStack(spacing: 10) { content }
            .font(.system(size: 12)).monospacedDigit().foregroundStyle(PK.ink).lineLimit(1).fixedSize().padding(.horizontal, 10).padding(.vertical, 4)
            .background(PK.pair(0xfcfeff, 0x1b2736).opacity(0.95), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(PK.line)).shadow(color: .black.opacity(0.25), radius: 8, y: 4)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .offset(x: min(room - width - 6, max(6, x > room / 2 ? x - 9 - width : x + 9)), y: 10).opacity(width > 0 ? 1 : 0)
    }
}
