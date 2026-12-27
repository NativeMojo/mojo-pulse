import SwiftUI

/// The parts Devices and Bluetooth share, from the design signed off on 2026-12-26.

/// A small round-cornered plate with a 3D device on it.
struct DeviceWell: View {
    let picture: String; var size: CGFloat = 34, warm = false
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
        ZStack {
            shape.fill(RadialGradient(colors: warm ? [PK.hex(0x4a3323), PK.hex(0x14100f)] : [PK.hex(0x14384a), PK.hex(0x08131d)], center: UnitPoint(x: 0.5, y: 0.4), startRadius: 0, endRadius: size * 0.72))
            if let i = DevicePictures.device(picture)[safe: 5] { i.resizable().interpolation(.high).frame(width: size * 0.94, height: size * 0.94) }
        }
        .frame(width: size, height: size).overlay(shape.strokeBorder(warm ? PK.hex(0xffb072).opacity(0.33) : PK.hex(0x75ffe4).opacity(0.2))).clipShape(shape).accessibilityHidden(true)
    }
}

/// One device, large, floating over rings of light.
struct DeviceHolo: View {
    let picture: String; var warm = true, side: CGFloat = 330, corner: CGFloat = 16
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var up = false
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous), light = warm ? PK.hex(0xffb072) : PK.hex(0x75ffe4)
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack {
                RadialGradient(stops: [.init(color: PK.hex(warm ? 0x4b3323 : 0x14384a), location: 0), .init(color: PK.hex(0x14202c), location: 0.44), .init(color: PK.hex(0x060e17), location: 0.78)], center: UnitPoint(x: 0.5, y: 0.46), startRadius: 0, endRadius: hypot(w, h) * 0.56)
                Canvas { c, s in
                    for r in [62.0, 92, 128, 168] { c.stroke(Path(ellipseIn: CGRect(x: s.width / 2 - r, y: s.height * 0.8 - r * 0.24, width: 2 * r, height: r * 0.48)), with: .color(light.opacity(max(0.05, 0.8 - r / 260))), lineWidth: r < 90 ? 1.6 : 1) }
                }
                if let i = DevicePictures.large(picture) { i.resizable().interpolation(.high).frame(width: side, height: side).position(x: w / 2, y: h * 0.45).offset(y: up ? -7 : 0) }
            }
        }
        .clipShape(shape).overlay(shape.strokeBorder(light.opacity(warm ? 0.27 : 0.2)))
        .onAppear { if !still, !PageDrawing.on { withAnimation(.easeInOut(duration: 2.5).repeatForever(autoreverses: true)) { up = true } } }
        .accessibilityHidden(true)
    }
}

/// The answer, on a live view: what is going on, in a sentence, and what to do.
struct AroundVerdict<Buttons: View>: View {
    let title: String, text: String; var warm = false, note = "", width: CGFloat = 372
    @ViewBuilder var buttons: Buttons
    init(_ title: String, _ text: String, warm: Bool = false, note: String = "", width: CGFloat = 372, @ViewBuilder buttons: () -> Buttons = { EmptyView() }) { self.title = title; self.text = text; self.warm = warm; self.note = note; self.width = width; self.buttons = buttons() }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.system(size: 25, weight: .semibold)).kerning(-0.6).lineSpacing(0).foregroundStyle(warm ? AIStage.amber : AIStage.ink).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: SecurityPicture.balanced(title, in: width, size: 25, weight: .semibold, kern: -0.6), alignment: .leading).accessibilityAddTraits(.isHeader)
            if !text.isEmpty { Text(text).font(.system(size: 13.5)).lineSpacing(2.5).foregroundStyle(AIStage.ink2).fixedSize(horizontal: false, vertical: true).padding(.top, 6) }
            if Buttons.self != EmptyView.self { PKFlow(insets: EdgeInsets(top: 13, leading: 0, bottom: 0, trailing: 0), spacing: 8) { buttons } }
            if !note.isEmpty { HStack(spacing: 7) { PKIcon("eye", size: 12); Text(note).font(.system(size: 12)) }.foregroundStyle(PK.hex(0x8ea2b7)).padding(.top, 12) }
        }
        .shadow(color: PK.hex(0x050c15).opacity(0.9), radius: 5)
        .frame(maxWidth: width, alignment: .leading)
    }
}

/// The left half when there is nothing to watch yet: why, and one button.
struct AroundHalt<Buttons: View>: View {
    struct Line: Equatable { let icon: String, text: String }
    let title: String, text: String; var lines: [Line] = [], note = ""
    @ViewBuilder var buttons: Buttons
    init(_ title: String, _ text: String, lines: [Line] = [], note: String = "", @ViewBuilder buttons: () -> Buttons = { EmptyView() }) { self.title = title; self.text = text; self.lines = lines; self.note = note; self.buttons = buttons() }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.system(size: 25, weight: .semibold)).kerning(-0.6).foregroundStyle(AIStage.ink).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            Text(text).font(.system(size: 13.5)).lineSpacing(2.5).foregroundStyle(AIStage.ink2).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
            if !lines.isEmpty {
                VStack(alignment: .leading, spacing: 13) {
                    ForEach(lines, id: \.text) { l in HStack(alignment: .firstTextBaseline, spacing: 11) { PKIcon(l.icon, size: 15).foregroundStyle(AIStage.edge).frame(width: 20); Text(l.text).font(.system(size: 13.5)).foregroundStyle(AIStage.ink).fixedSize(horizontal: false, vertical: true) } }
                }
                .padding(.top, 20)
            }
            if Buttons.self != EmptyView.self { HStack(spacing: 8) { buttons }.padding(.top, lines.isEmpty ? 16 : 24) }
            if !note.isEmpty { Text(note).font(.system(size: 12)).lineSpacing(1.5).foregroundStyle(PK.hex(0x8ea2b7)).fixedSize(horizontal: false, vertical: true).padding(.top, 14) }
        }
        .shadow(color: PK.hex(0x050c15).opacity(0.9), radius: 5)
        .frame(width: 318, alignment: .leading)
    }
}

/// The glass plate at the bottom of a live view.
struct AroundPlate: ViewModifier {
    var warm = false
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
        content.background((warm ? PK.hex(0x2a2119) : PK.hex(0x0b1a27)).opacity(warm ? 0.9 : 0.85), in: shape).overlay(shape.strokeBorder(warm ? PK.hex(0xffb072).opacity(0.33) : PK.hex(0x75ffe4).opacity(0.2)))
    }
}

/// Three facts side by side.
struct AroundFoot: View {
    struct Item: Equatable { let icon: String, title: String, text: String; var warm = false }
    let items: [Item]
    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { k, i in
                HStack(spacing: 11) {
                    PKIcon(i.icon, size: 16).foregroundStyle(i.warm ? AIStage.amber : AIStage.edge).frame(width: 20)
                    VStack(alignment: .leading, spacing: 0) { Text(i.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(AIStage.ink); Text(i.text).font(.system(size: 12)).foregroundStyle(AIStage.ink2) }.lineLimit(2).minimumScaleFactor(0.9)
                }
                .padding(.horizontal, 14).padding(.vertical, 11).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .overlay(alignment: .leading) { if k > 0 { PK.hex(0x75ffe4).opacity(0.13).frame(width: 1) } }
                .accessibilityElement(children: .combine)
            }
        }
        .fixedSize(horizontal: false, vertical: true).modifier(AroundPlate())
    }
}

/// One day of how many devices were here. Drag it to go back in time.
struct AroundDay: Equatable {
    /// One value for every ten minutes, oldest first. Nil while this Mac was asleep.
    var values: [Int?], end: Int
    /// When somebody new came, and whether that needs a look.
    var odd: Int?, isWarm = true
    var first: Int { end - values.count + 1 }
    func value(_ slot: Int) -> Int? { slot < first || slot > end ? nil : values[slot - first] }
    /// The nearest moment this Mac was awake.
    func near(_ slot: Int) -> Int? { values.indices.filter { values[$0] != nil }.min { abs($0 + first - slot) < abs($1 + first - slot) }.map { $0 + first } }
}

struct AroundStrip: View {
    let day: AroundDay; @Binding var moment: Int?
    @State private var width: CGFloat = 100
    private let high: CGFloat = 38

    var body: some View {
        let n = day.values.count, most = day.values.compactMap { $0 }.max() ?? 1, top = Double(most) * 1.12, at: Int = moment ?? day.end
        func x(_ slot: Int) -> CGFloat { CGFloat(slot - day.first) / CGFloat(max(1, n - 1)) * width }
        func y(_ v: Int) -> CGFloat { high - CGFloat(Double(v) / top) * (high - 6) }
        return VStack(spacing: 0) {
            HStack { Text("Devices here, last 24 hours").fontWeight(.semibold).foregroundStyle(AIStage.ink); Spacer(); Text("Drag to go back in time").foregroundStyle(AIStage.ink2) }.font(.system(size: 12)).padding(.bottom, 9)
            Canvas { c, _ in draw(&c, x: x, y: y) }
            .frame(height: high)
            .overlay(alignment: .topLeading) {
                ZStack { AIStage.ink.frame(width: 1.5, height: high + 10); Circle().fill(AIStage.ink).frame(width: 15, height: 15); Circle().fill(PK.hex(0x0b2a2e)).frame(width: 6, height: 6) }.frame(width: 15).offset(x: x(at) - 7.5, y: -6)
            }
            .contentShape(Rectangle().inset(by: -8))
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in go(day.first + Int((v.location.x / max(1, width) * CGFloat(n - 1)).rounded())) })
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            HStack(spacing: 0) { ForEach(Array(ticks.enumerated()), id: \.offset) { i, t in if i > 0 { Spacer(minLength: 0) }; Text(t) } }.font(.system(size: 12)).foregroundStyle(PK.hex(0x8ea2b7)).padding(.top, 6)
        }
        .padding(EdgeInsets(top: 9, leading: 14, bottom: 8, trailing: 14)).modifier(AroundPlate())
        .accessibilityElement(children: .ignore).accessibilityLabel("Time").accessibilityValue(moment.map { NetText.when(AroundMemory.date($0), alwaysTime: true) } ?? "Now").accessibilityAdjustableAction { d in go(at + (d == .increment ? 3 : -3)) }
    }

    private func draw(_ c: inout GraphicsContext, x: (Int) -> CGFloat, y: (Int) -> CGFloat) {
        let colors = Gradient(stops: [.init(color: PK.hex(0x5df0d8), location: 0), .init(color: PK.hex(0x8abfff), location: 0.55), .init(color: PK.hex(0xbf9ef9), location: 1)])
        let under = GraphicsContext.Shading.linearGradient(Gradient(colors: [PK.hex(0x5df0d8).opacity(0.34), PK.hex(0x5df0d8).opacity(0)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: high))
        for r in runs() {
            var p = r.map { CGPoint(x: x($0.0), y: y($0.1)) }; if p.count == 1 { p.append(CGPoint(x: p[0].x + 2, y: p[0].y)) }
            let soft = Curve.silk(p, exact: true)
            c.fill(Curve.area(soft, to: high), with: under)
            c.stroke(Curve.line(soft), with: .linearGradient(colors, startPoint: .zero, endPoint: CGPoint(x: width, y: 0)), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
        guard let o = day.odd, o >= day.first else { return }
        let p = CGPoint(x: x(o), y: y(day.value(o) ?? 0)), a = PK.hex(day.isWarm ? 0xffb072 : 0x8abfff); var l = Path(); l.move(to: p); l.addLine(to: CGPoint(x: p.x, y: high)); c.stroke(l, with: .color(a), lineWidth: 1.5)
        for (r, k) in [(8.0, 0.28), (4.0, 1.0)] { c.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)), with: .color(a.opacity(k))) }
    }

    private func go(_ slot: Int) { let s = day.near(min(day.end, max(day.first, slot))); moment = s == nil || s! >= day.end - 1 ? nil : s }
    /// The parts this Mac was awake for.
    private func runs() -> [[(Int, Int)]] {
        var out: [[(Int, Int)]] = []
        for (i, v) in day.values.enumerated() { guard let v else { continue }; if let l = out.last?.last, l.0 == day.first + i - 1 { out[out.count - 1].append((day.first + i, v)) } else { out.append([(day.first + i, v)]) } }
        return out
    }
    private var ticks: [String] {
        let short = width < 620
        return (0..<4).map { i in
            let d = AroundMemory.date(day.first + (day.values.count - 1) * i / 4), h = d.formatted(.dateTime.hour()); return i == 0 && !short && !Calendar.current.isDateInToday(d) ? "\(h) yesterday" : h
        } + ["now"]
    }
}

/// A fact about a device.
struct AroundFact: View {
    let label: String, value: String; var note = "", last = false
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label).foregroundStyle(PK.ink2).frame(width: 92, alignment: .leading)
            VStack(alignment: .leading, spacing: 0) { Text(value).fontWeight(.semibold).textSelection(.enabled); if !note.isEmpty { Text(note).font(.system(size: 12)).foregroundStyle(PK.ink2).fixedSize(horizontal: false, vertical: true) } }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 13)).padding(.horizontal, 14).padding(.vertical, 8)
        .overlay(alignment: .bottom) { if !last { PK.line.frame(height: 1) } }.accessibilityElement(children: .combine)
    }
}

/// Something a device did, on a line through time.
struct AroundStep: View {
    let time: String, title: String, text: String; var warm = false, first = false, last = false
    var body: some View {
        let c = warm ? PK.amber : PK.hex(0x5df0d8)
        HStack(alignment: .top, spacing: 12) {
            Text(time).font(.system(size: 12.5)).monospacedDigit().foregroundStyle(PK.ink2).frame(width: 66, alignment: .leading).padding(.top, 10)
            VStack(spacing: 0) { (first ? Color.clear : PK.line).frame(width: 2, height: 14); Circle().fill(c).frame(width: 10, height: 10).shadow(color: c, radius: 6); (last ? Color.clear : PK.line).frame(width: 2).frame(maxHeight: .infinity) }.frame(width: 12)
            VStack(alignment: .leading, spacing: 0) { Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(warm ? PKTone.watch.ink : PK.ink); if !text.isEmpty { Text(text).font(.system(size: 12)).foregroundStyle(PK.ink2).fixedSize(horizontal: false, vertical: true) } }
                .padding(.top, 10).padding(.bottom, 9).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14).fixedSize(horizontal: false, vertical: true).accessibilityElement(children: .combine)
    }
}

extension Array { subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil } }
