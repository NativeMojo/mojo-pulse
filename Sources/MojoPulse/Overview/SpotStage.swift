import SwiftUI

/// A place where the signal was measured. Kept on this Mac only.
struct Spot: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name: String, at: Date, rssi: Int, network: String?
}

/// The places on this network, and the reading at this moment.
struct SpotReading: Equatable {
    var now: AirLink?, name = "Spot 1", saved: [Spot] = []
    /// While walking, the signal every second.
    var walk: [(at: Date, rssi: Int)] = []
    static func == (a: SpotReading, b: SpotReading) -> Bool { a.now == b.now && a.name == b.name && a.saved == b.saved && a.walk.count == b.walk.count }

    var best: Spot? { saved.max { $0.rssi < $1.rssi } }
    var advice: String {
        let how = "Stop in each place for a few seconds, then save it."
        guard let b = best else { return "\(how) Pulse then shows which one is best." }
        let here = now?.rssi.map { $0 > b.rssi + 2 } ?? false
        return "\(how) \(here ? "This is the best spot so far." : "“\(DiskText.short(b.name, 24))” is best so far.") Click a name to change it."
    }
    static func next(_ all: [Spot]) -> String { var n = all.count + 1; while all.contains(where: { $0.name == "Spot \(n)" }) { n += 1 }; return "Spot \(n)" }
}

/// Walking around with this Mac: waves come in from the router, and the dial and
/// the list say how each place compares.
struct SpotStage: View {
    @Binding var reading: SpotReading; let remove: (Spot) -> Void, rename: (Spot, String) -> Void

    var body: some View {
        StageBand(label: "Signal where you are", glow: StageTone(0x0d2a3a).color, center: UnitPoint(x: 0.26, y: 0.55), draw: { c, size, t in Self.draw(&c, reading.now?.rssi, size, t) }) { width in
            let cx = Self.center(width).x, left = width * 0.52, r = reading.now?.rssi
            VStack(spacing: 0) {
                Text(r.map(Signal.word) ?? "No signal").font(.system(size: 30, weight: .bold)).kerning(-0.6).foregroundStyle(AIStage.ink).minimumScaleFactor(0.6)
                Text([r.map { "\($0) dBm" }, reading.now?.band?.name].compactMap { $0 }.joined(separator: ", ")).font(.system(size: 12.5)).monospacedDigit().foregroundStyle(AIStage.ink2)
            }
            .lineLimit(1).frame(width: 156).position(x: cx, y: 214).accessibilityElement(children: .combine)
            VStack(alignment: .leading, spacing: 0) {
                Text("Walk around with this Mac").font(.system(size: 21, weight: .semibold)).kerning(-0.4).foregroundStyle(AIStage.ink).lineLimit(1).minimumScaleFactor(0.8).accessibilityAddTraits(.isHeader)
                Text(reading.advice).font(.system(size: 13)).foregroundStyle(AIStage.ink2).fixedSize(horizontal: false, vertical: true).padding(.top, 2).padding(.bottom, 14)
                ScrollView {
                    VStack(spacing: 0) {
                        SpotRow(name: $reading.name, rssi: r, here: true, remove: nil)
                        ForEach(reading.saved.sorted { $0.at > $1.at }) { s in SpotRow(name: Binding { s.name } set: { rename(s, $0) }, rssi: s.rssi, here: false) { remove(s) } }
                    }
                    .padding(6)
                }
                .scrollBounceBehavior(.basedOnSize)
                .background(PK.hex(0x0a1b28).opacity(0.85), in: RoundedRectangle(cornerRadius: 18, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(AIStage.line))
                .fixedSize(horizontal: false, vertical: reading.saved.count < 5)
                Spacer(minLength: 0)
            }
            .padding(.top, 20).padding(.bottom, 16).frame(width: max(200, width - left - 22), height: StageBand<EmptyView>.height, alignment: .topLeading).offset(x: left)
        }
    }

    static func center(_ width: CGFloat) -> CGPoint { CGPoint(x: width * 0.262, y: 222) }

    private static func draw(_ c: inout GraphicsContext, _ rssi: Int?, _ size: CGSize, _ t: Double) {
        let at = center(size.width), cx = Double(at.x), cy = Double(at.y), v = rssi.map { Signal.share(Double($0)) } ?? 0
        NetStars.draw(&c, CGRect(origin: .zero, size: size), count: 70)
        var light = c; light.blendMode = .plusLighter
        for i in 0..<7 {
            let d = Double(i), u = (d / 7 + t * 0.07).truncatingRemainder(dividingBy: 1), r = 74 + u * 136
            let p = Path { p in for a in 0...72 { let w = Double(a) / 72 * 2 * Double.pi, q = r + sin(w * 5 + t * 1.2 + d) * 3.4 * u + sin(w * 3 - t + d * 2) * 3 * u, s = CGPoint(x: cx + cos(w) * q, y: cy + sin(w) * q); a == 0 ? p.move(to: s) : p.addLine(to: s) } }
            light.stroke(p, with: .color(StageTone.edge.mixed(.up, u).color.opacity((1 - u) * 0.5 * (0.35 + 0.65 * v))), lineWidth: 2.2 * (1 - u) + 0.6)
        }
        func arc(_ to: Double) -> Path { Path { $0.addArc(center: at, radius: 92, startAngle: .radians(.pi * 0.75), endAngle: .radians(.pi * (0.75 + 1.5 * to)), clockwise: false) } }
        light.stroke(arc(1), with: .color(AIStage.line.opacity(0.9)), style: StrokeStyle(lineWidth: 9, lineCap: .round))
        guard rssi != nil else { return }
        let shade = GraphicsContext.Shading.linearGradient(Gradient(colors: [AIStage.up, AIStage.down, AIStage.edge]), startPoint: CGPoint(x: cx - 92, y: 0), endPoint: CGPoint(x: cx + 92, y: 0))
        var soft = c; soft.opacity = 0.16; soft.stroke(arc(v), with: shade, style: StrokeStyle(lineWidth: 22, lineCap: .round)); c.stroke(arc(v), with: shade, style: StrokeStyle(lineWidth: 9, lineCap: .round))
        let e = Double.pi * (0.75 + 1.5 * v); NetGlow.dot(&light, CGPoint(x: cx + cos(e) * 92, y: cy + sin(e) * 92), 20, tone: 3)
    }
}

private struct SpotRow: View {
    @Binding var name: String; let rssi: Int?, here: Bool, remove: (() -> Void)?
    @State private var over = false
    private var tone: Color { guard let rssi else { return AIStage.ink2 }; return switch Signal.level(rssi) { case .strong, .good, .fair: AIStage.edge; case .weak: AIStage.amber; case .none: StageTone.red.color } }
    var body: some View {
        VStack(spacing: 7) {
            HStack(spacing: 8) {
                TextField("Name", text: $name).textFieldStyle(.plain).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(AIStage.ink).accessibilityLabel(here ? "Name of this spot" : "Name")
                if over, let remove { Button(action: remove) { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(AIStage.ink2).frame(width: 18, height: 18).contentShape(Rectangle()) }.buttonStyle(.plain).help("Remove this spot").accessibilityLabel("Remove \(name)") }
                Text(rssi.map(Signal.word) ?? "No signal").font(.system(size: 13.5, weight: .semibold)).foregroundStyle(tone).lineLimit(1).fixedSize()
            }
            .frame(height: 18)
            GeometryReader { g in ZStack(alignment: .leading) { Capsule(style: .circular).fill(PK.hex(0x1d3b50)); Capsule(style: .circular).fill(tone).frame(width: g.size.width * (rssi.map { Signal.share(Double($0)) } ?? 0)) } }.frame(height: 5).accessibilityHidden(true)
        }
        .padding(.horizontal, 13).padding(.top, 9).padding(.bottom, 11).background(here ? PK.hex(0x1b3a4c) : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).onHover { over = $0 }
    }
}
