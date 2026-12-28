import SwiftUI

/// Colors that can be mixed while drawing. The same ones as the other dark views.
struct StageTone: Equatable {
    var r: Double, g: Double, b: Double
    init(_ v: UInt32) { r = Double(v >> 16 & 255) / 255; g = Double(v >> 8 & 255) / 255; b = Double(v & 255) / 255 }
    private init(r: Double, g: Double, b: Double) { self.r = r; self.g = g; self.b = b }
    func mixed(_ o: StageTone, _ t: Double) -> StageTone { let k = min(1, max(0, t)); return StageTone(r: r + (o.r - r) * k, g: g + (o.g - g) * k, b: b + (o.b - b) * k) }
    var color: Color { Color(.sRGB, red: r, green: g, blue: b) }
    static let edge = StageTone(0x82f6de), down = StageTone(0x74b6ff), up = StageTone(0xbf9ef9), amber = StageTone(0xffbb83), red = StageTone(0xff8194), line = StageTone(0x28506b), ink2 = StageTone(0xb3c6da)
}

func smooth(_ t: Double) -> Double { t <= 0 ? 0 : t >= 1 ? 1 : t * t * (3 - 2 * t) }

/// The icon, the answer and one line about it, at the top left of a dark view.
struct StageHead: View {
    let head: PathPicture.Head
    private var tone: Color { switch head.tone { case .ok, .now: AIStage.edge; case .watch: AIStage.amber; case .bad: StageTone.red.color; case .wait: AIStage.ink2 } }
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        HStack(alignment: .top, spacing: 13) {
            PKIcon(head.icon, size: 18).fontWeight(.semibold).foregroundStyle(tone).frame(width: 40, height: 40)
                .background(tone.opacity(0.12), in: shape).overlay(shape.strokeBorder(tone.opacity(0.4))).shadow(color: tone.opacity(0.35), radius: 9)
            VStack(alignment: .leading, spacing: 1) {
                (Text(head.title).font(.system(size: 21, weight: .semibold)) + Text(head.unit.isEmpty ? "" : " \(head.unit)").font(.system(size: 15, weight: .semibold))).kerning(-0.4).monospacedDigit().foregroundStyle(AIStage.ink).lineLimit(1).minimumScaleFactor(0.8).accessibilityAddTraits(.isHeader)
                Text(head.text).font(.system(size: 13)).foregroundStyle(AIStage.ink2).lineLimit(2).frame(maxWidth: 620, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 22).padding(.top, 16).accessibilityElement(children: .combine)
    }
}

/// The dark band a stage is drawn on, edge to edge, with its light and its frame.
struct StageBand<Content: View>: View {
    static var height: CGFloat { 404 }
    let label: String; var glow = StageTone(0x0c2434).color, center = UnitPoint(x: 0.3, y: 0.55), moving = true, rate = PageDrawing.rate
    /// Draws one frame: context, size and time.
    let draw: (inout GraphicsContext, CGSize, Double) -> Void
    @ViewBuilder var content: (CGFloat) -> Content
    @State private var width: CGFloat = 902
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.isSeen) private var seen
    private var stopped: Bool { still || PageDrawing.on || !moving }

    var body: some View {
        ZStack(alignment: .topLeading) {
            AIStage.out
            GeometryReader { g in RadialGradient(colors: [glow, AIStage.out], center: center, startRadius: 0, endRadius: g.size.width * 0.52) }
            TimelineView(.animation(minimumInterval: 1 / rate, paused: stopped || !seen)) { t in
                let time = stopped ? 7.3 : t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 100_000)
                Canvas { c, size in draw(&c, size, time) }
            }
            .accessibilityHidden(true)
            content(width)
        }
        .frame(height: Self.height).frame(maxWidth: .infinity).clipped()
        .overlay(alignment: .top) { AIStage.line.frame(height: 1) }.overlay(alignment: .bottom) { AIStage.line.frame(height: 1) }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .accessibilityElement(children: .contain).accessibilityLabel(label)
    }
}
