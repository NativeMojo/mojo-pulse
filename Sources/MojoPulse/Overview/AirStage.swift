import SwiftUI

/// Everyone who shares the air near this Mac, as domes of light on their channels.
struct AirPicture: Equatable {
    struct Dome: Equatable { enum Kind: Equatable { case other, mine, crowded, free }; var x: Double, width: Double, height: Double, kind = Kind.other, label = "" }
    struct Band: Equatable { let band: WiFiBand, note: String, from: Double, width: Double, ticks: [(Int, Double)]
        static func == (a: Band, b: Band) -> Bool { a.band == b.band && a.ticks.map(\.0) == b.ticks.map(\.0) } }
    var head: PathPicture.Head, bands: [Band] = [], domes: [Dome] = []

    static let width = 902.0, base = 338.0

    static func bands(highest six: Int) -> [Band] {
        [Band(band: .two, note: "Far reach, slow, crowded", from: 22, width: 196, ticks: [(1, 40), (6, 118), (11, 196)]),
         Band(band: .five, note: "Fast", from: 246, width: 366, ticks: [(36, 274), (52, 332), (100, 410), (149, 520), (161, 570)]),
         Band(band: .six, note: "Fastest, short reach", from: 640, width: 240, ticks: six <= 109 ? [(5, 664), (37, 736), (69, 808), (101, 864)] : [(5, 650), (69, 716), (133, 782), (197, 848)])]
    }
    /// Where a channel number sits. Between two marked ones it is worked out.
    static func x(_ channel: Double, _ b: Band) -> Double {
        let t = b.ticks.map { (Double($0.0), $0.1) }; var i = 0; while i < t.count - 2, channel > t[i + 1].0 { i += 1 }
        return min(b.from + b.width, max(b.from, t[i].1 + (channel - t[i].0) * (t[i + 1].1 - t[i].1) / (t[i + 1].0 - t[i].0)))
    }

    /// How wide a network of this width is drawn.
    private static func wide(_ band: WiFiBand, _ width: Int) -> Double {
        switch band {
        case .two: width >= 40 ? 120 : 76
        case .five: width >= 160 ? 170 : width >= 80 ? 104 : width >= 40 ? 80 : 56
        case .six: width >= 160 ? 150 : width >= 80 ? 96 : width >= 40 ? 60 : 40
        }
    }

    static func make(_ a: AirRead, head: PathPicture.Head, name: String?) -> AirPicture {
        let top = max(a.others.filter { $0.band == .six }.map(\.channel).max() ?? 0, a.link.band == .six ? a.link.channel ?? 0 : 0), bands = bands(highest: top)
        func dome(_ band: WiFiBand, _ channel: Int, _ width: Int, _ height: Double, _ kind: Dome.Kind, _ label: String = "") -> Dome {
            let b = bands.first { $0.band == band }!, s = Air.span(channel, width, band), w = wide(band, width)
            let mid = x(Double(s.lowerBound + s.upperBound) / 2, b)
            // A dome near the end of a band leans in, so it does not look like part of the next one.
            let edge: Double = band == .two ? 18 : w / 2 + 4, low = b.from + edge, high = b.from + b.width - edge
            return Dome(x: min(max(mid, low), high), width: w, height: height, kind: kind, label: label)
        }
        func height(_ rssi: Int) -> Double { 24 + Signal.share(Double(rssi)) * 176 }
        var out = a.others.sorted { $0.rssi > $1.rssi }.prefix(44).map { dome($0.band, $0.channel, $0.width, height($0.rssi) * 0.82, .other) }
        if let band = a.link.band, let ch = a.link.channel {
            let w = a.link.width ?? 20, n = Air.sharing(ch, w, band, a.others)
            out.append(dome(band, ch, w, a.link.rssi.map(height) ?? 120, n >= Air.crowd ? .crowded : .mine, "\(name.map { DiskText.short($0, 26) } ?? "You"), channel \(ch)"))
            if let f = Air.free(a) { out.append(dome(band, f.channel, band == .two ? 20 : min(w, 80), 120, .free, f.others == 0 ? "Free, channel \(f.channel)" : "Quieter, channel \(f.channel)")) }
        }
        return AirPicture(head: head, bands: bands, domes: out)
    }
}

struct AirStage: View {
    let picture: AirPicture
    var body: some View {
        StageBand(label: "Networks near you", glow: StageTone(0x0d2839).color, center: UnitPoint(x: 0.42, y: 0.9), rate: 15, draw: { c, size, t in Self.draw(&c, picture, size, t) }) { width in
            let k = width / AirPicture.width
            StageHead(head: picture.head)
            ForEach(picture.bands, id: \.band) { b in
                HStack(spacing: 8) { Text(b.band.name).fontWeight(.semibold).foregroundStyle(AIStage.ink); if width > 820 { Text(b.note).foregroundStyle(AIStage.ink2) } }.font(.system(size: 12)).fixedSize().offset(x: b.from * k, y: 372)
                ForEach(b.ticks, id: \.0) { c, x in Text(verbatim: "\(c)").font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundStyle(AIStage.ink2).fixedSize().position(x: x * k, y: 352) }
            }
            ForEach(tags(k, width), id: \.text) { t in
                Text(verbatim: t.text).font(.system(size: 12, weight: .semibold)).foregroundStyle(AIStage.ink).lineLimit(1).fixedSize().padding(.horizontal, 11).frame(height: 23)
                    .background(AIStage.mac.opacity(0.9), in: Capsule(style: .circular)).overlay(Capsule(style: .circular).strokeBorder(t.tone)).position(x: t.x, y: t.y)
            }
        }
        .accessibilityValue(picture.domes.filter { !$0.label.isEmpty }.map(\.label).joined(separator: ". "))
    }

    /// The names above the domes, moved apart when they would touch.
    private func tags(_ k: Double, _ width: Double) -> [(text: String, x: Double, y: Double, tone: Color)] {
        var out: [(text: String, x: Double, y: Double, tone: Color)] = []
        for d in picture.domes where !d.label.isEmpty {
            let half = Double(d.label.count) * 3.5 + 14, x = min(max(d.x * k, half + 6), width - half - 6)
            var y = AirPicture.base - d.height - 29
            if let o = out.first, abs(o.x - x) < half + Double(o.text.count) * 3.5 + 20, abs(o.y - y) < 28 { y = o.y > y ? o.y - 28 : o.y + 28 }
            out.append((d.label, x, y, d.kind == .crowded ? AIStage.amber : d.kind == .mine ? AIStage.edge : AIStage.line))
        }
        return out
    }

    private static func draw(_ c: inout GraphicsContext, _ p: AirPicture, _ size: CGSize, _ t: Double) {
        let k = size.width / AirPicture.width, base = AirPicture.base
        for b in p.bands {
            c.stroke(Path { $0.move(to: CGPoint(x: b.from * k, y: base)); $0.addLine(to: CGPoint(x: (b.from + b.width) * k, y: base)) }, with: .color(AIStage.line.opacity(0.5)))
            c.stroke(Path { q in for (_, x) in b.ticks { q.move(to: CGPoint(x: x * k, y: base)); q.addLine(to: CGPoint(x: x * k, y: 84)) } }, with: .color(AIStage.line.opacity(0.16)))
        }
        var light = c; light.blendMode = .plusLighter
        for (i, d) in p.domes.enumerated() {
            let tone = switch d.kind { case .crowded: AIStage.amber; case .mine, .free: AIStage.edge; case .other: i % 2 == 0 ? AIStage.up : AIStage.down }
            let h = d.height * (1 + 0.018 * sin(t * 1.4 + Double(i) * 2)), x = d.x * k, w = d.width * k
            func dome(_ s: Double) -> Path { Path { $0.move(to: CGPoint(x: x - w / 2, y: base)); $0.addCurve(to: CGPoint(x: x + w / 2, y: base), control1: CGPoint(x: x - w * 0.36, y: base - h * s * 1.32), control2: CGPoint(x: x + w * 0.36, y: base - h * s * 1.32)) } }
            if d.kind == .free { light.stroke(dome(1), with: .color(tone.opacity(0.85)), style: StrokeStyle(lineWidth: 1.6, dash: [6, 6], dashPhase: -t * 9)); continue }
            let mine = d.kind != .other
            light.fill(dome(1), with: .linearGradient(Gradient(colors: [tone.opacity(mine ? 0.4 : 0.19), tone.opacity(0.02)]), startPoint: CGPoint(x: 0, y: base - h), endPoint: CGPoint(x: 0, y: base)))
            if mine { light.stroke(dome(1), with: .color(tone.opacity(0.14)), lineWidth: 9); light.stroke(dome(1), with: .color(tone.opacity(0.95)), lineWidth: 2.4); for s in [0.78, 0.56, 0.34] { light.stroke(dome(s), with: .color(tone.opacity(0.3)), lineWidth: 1) } } else { light.stroke(dome(1), with: .color(tone.opacity(0.5)), lineWidth: 1.2) }
        }
    }
}
