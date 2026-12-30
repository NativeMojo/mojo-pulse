import AIModel
import SwiftUI

extension EnvironmentValues {
    /// Where a pop-up's arrow goes. nil draws none.
    @Entry var aiPopupSpot: AIPopupSpot?
}

/// The pop-up behind everything on the AI map, and behind a process.
struct AIPopup: View {
    let detail: AIDetail; var width: CGFloat = 340
    let close: () -> Void, act: (AIDetail.Act) -> Void
    @Environment(\.aiPopupSpot) private var spot
    @Environment(\.colorScheme) private var look

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous), fill = PK.pair(0xfcfeff, 0x152231), edge = detail.warn ? PK.amber : PK.edge
        VStack(alignment: .leading, spacing: 0) {
            head
            if !detail.tiles.isEmpty { tiles }
            ForEach(Array(detail.parts.enumerated()), id: \.offset) { _, p in part(p) }
            if !detail.buttons.isEmpty { buttons }
        }
        .frame(width: width, alignment: .leading)
        .background { LinearGradient(stops: [.init(color: detail.warn ? PK.amber.opacity(0.11) : PK.tint, location: 0), .init(color: .clear, location: 0.36)], startPoint: .topLeading, endPoint: .bottomTrailing) }
        .background(fill).clipShape(shape).overlay(shape.strokeBorder(edge))
        .overlay(alignment: .topLeading) { if let spot, let a = spot.arrow { GeometryReader { g in AIPopupArrow(edge: edge, fill: fill).rotationEffect(.degrees(a == .top ? 0 : a == .right ? 90 : a == .bottom ? 180 : -90)).position(at(a, spot.at, g.size)) } } }
        .background(shape.fill(fill).shadow(color: .black.opacity(look == .dark ? 0.7 : 0.35), radius: 22, y: 16).shadow(color: PK.glow.opacity(0.45), radius: 10))
        .contentShape(shape).onTapGesture {}
        .foregroundStyle(PK.ink).font(.system(size: 13))
        .accessibilityElement(children: .contain).accessibilityLabel("Details of \(detail.title)").accessibilityAddTraits(.isModal).accessibilityAction(.escape, close)
    }

    private func at(_ a: AIPopupSpot.Arrow, _ d: CGFloat, _ s: CGSize) -> CGPoint {
        switch a { case .top: CGPoint(x: d, y: -3); case .bottom: CGPoint(x: d, y: s.height + 3); case .left: CGPoint(x: -3, y: d); case .right: CGPoint(x: s.width + 3, y: d) }
    }

    private var head: some View {
        HStack(spacing: 10) {
            PKTile(detail.icon.rawValue, detail.warn ? .watch : .neutral)
            VStack(alignment: .leading, spacing: 0) {
                (Text(verbatim: detail.title).fontWeight(.semibold) + Text(verbatim: detail.soft.isEmpty ? "" : " \(detail.soft)").fontWeight(.medium).foregroundStyle(PK.ink2)).font(.system(size: 15)).minimumScaleFactor(0.85).textSelection(.enabled)
                Text(verbatim: detail.sub).font(.system(size: 12)).foregroundStyle(PK.ink2)
            }
            .lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
            Button(action: close) { PKIcon("xmark", size: 10.5).foregroundStyle(PK.ink3).frame(width: 26, height: 26).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel("Close")
        }
        .padding(EdgeInsets(top: 12, leading: 14, bottom: 8, trailing: 10))
    }

    private var tiles: some View {
        HStack(spacing: 6) {
            ForEach(Array(detail.tiles.enumerated()), id: \.offset) { _, t in
                VStack(alignment: .leading, spacing: 0) { Text(verbatim: t.value).font(.system(size: 15, weight: .semibold)).monospacedDigit().minimumScaleFactor(0.75); Text(t.label).font(.system(size: 11.5)).foregroundStyle(PK.ink2).minimumScaleFactor(0.85) }
                    .lineLimit(1).padding(.horizontal, detail.tiles.count < 4 ? 9 : 7).padding(.top, 6).padding(.bottom, 7).frame(maxWidth: .infinity, alignment: .leading)
                    .background(PK.btn, in: RoundedRectangle(cornerRadius: 10, style: .continuous)).accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, 14).padding(.top, 2).padding(.bottom, 4)
    }

    @ViewBuilder private func part(_ p: AIDetail.Part) -> some View {
        switch p {
        case .text(let t): Text(verbatim: t).font(.system(size: 12.5)).foregroundStyle(PK.ink2).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 14).padding(.top, 4).padding(.bottom, 5)
        case .heading(let t, let right):
            HStack(spacing: 0) { Text(t.uppercased()).font(.system(size: 10.5, weight: .medium, design: .monospaced)).kerning(0.6).foregroundStyle(PK.ink3).accessibilityLabel(t).accessibilityAddTraits(.isHeader); Spacer(minLength: 0); Text(right).font(.system(size: 12)).foregroundStyle(PK.ink3) }
                .padding(.horizontal, 14).padding(.top, 9).padding(.bottom, 2)
        case .row(let r):
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 0) {
                    (Text(verbatim: r.title) + Text(verbatim: r.soft.isEmpty ? "" : " \(r.soft)").foregroundStyle(PK.ink2)).font(r.mono ? .system(size: 12, design: .monospaced) : .system(size: 12.5)).foregroundStyle(PK.ink).truncationMode(.middle)
                    if !r.sub.isEmpty { Text(verbatim: r.sub).font(.system(size: 11.5)).foregroundStyle(PK.ink2).truncationMode(.tail) }
                }
                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                if !r.value.isEmpty { Text(verbatim: r.value).font(.system(size: 12.5)).foregroundStyle(PK.ink2).monospacedDigit().lineLimit(1).truncationMode(.middle).layoutPriority(1) }
            }
            .padding(.horizontal, 14).padding(.vertical, 4).accessibilityElement(children: .combine)
        }
    }

    private var buttons: some View {
        HStack(spacing: 7) {
            ForEach(Array(detail.buttons.enumerated()), id: \.offset) { i, b in
                if i == 0 { Button(b.label) { act(b.act) }.buttonStyle(.pkMain) } else { Button(b.label) { act(b.act) }.buttonStyle(.pk) }
            }
        }
        .padding(.horizontal, 14).padding(.top, 11).padding(.bottom, 13)
    }
}

/// A small corner that sits on the pop-up's edge and points at what was clicked.
struct AIPopupArrow: View {
    let edge: Color, fill: Color
    var body: some View {
        Canvas { c, s in
            var p = Path(); p.move(to: CGPoint(x: 0, y: s.height)); p.addLine(to: CGPoint(x: s.width / 2, y: 0)); p.addLine(to: CGPoint(x: s.width, y: s.height))
            c.fill(p, with: .color(fill)); c.stroke(p, with: .color(edge), lineWidth: 1)
        }
        .frame(width: 17, height: 9).accessibilityHidden(true)
    }
}

/// CPU and memory used by every AI together, above the map.
struct AITotalsStrip: View {
    let engines: [AIState]
    @ObservedObject var system: SystemCollector
    var body: some View {
        let c = system.current, t = AITotals.make(engines, cores: ProcessInfo.processInfo.activeProcessorCount, cpuUsed: system.hasRates ? c.cpuPercent : nil, memoryUsed: c.memoryUsedBytes, memoryTotal: c.memoryTotalBytes)
        #if DEBUG
        AITotalsView(totals: AIPreview.totals ?? t)
        #else
        AITotalsView(totals: t)
        #endif
    }
}
struct AITotalsView: View {
    let totals: AITotals
    var body: some View { HStack(spacing: 12) { meter("CPU used by AI", totals.cpu); meter("Memory used by AI", totals.memory) }.padding(EdgeInsets(top: 12, leading: 22, bottom: 14, trailing: 22)) }

    private func meter(_ title: String, _ m: AITotals.Meter) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(title).fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.85).frame(maxWidth: .infinity, alignment: .leading)
                Text(m.value).font(.system(size: 17, weight: .bold)).monospacedDigit().foregroundStyle(m.high ? PK.amberInk : PK.ink)
                if !m.of.isEmpty { Text(m.of).font(.system(size: 12.5, weight: .medium)).foregroundStyle(PK.ink2) }
            }
            .lineLimit(1)
            GeometryReader { g in
                HStack(spacing: 2) {
                    if m.ai > 0 { Rectangle().fill(m.high ? PK.amber : PK.blue).frame(width: max(2, m.ai * g.size.width)) }
                    if m.others > 0 { Rectangle().fill(PK.ink3.opacity(0.55)).frame(width: max(1, m.others * g.size.width - 2)) }
                    Spacer(minLength: 0)
                }
            }
            .frame(height: 7).background(PK.track).clipShape(RoundedRectangle(cornerRadius: 4)).padding(.top, 7).padding(.bottom, 6)
            Text(m.note).font(.system(size: 12)).foregroundStyle(PK.ink2).lineLimit(1).minimumScaleFactor(0.85)
        }
        .padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 11).frame(maxWidth: .infinity).haloSurface(14)
        .accessibilityElement(children: .ignore).accessibilityLabel("\(title), \(m.value) \(m.of). \(m.note)")
    }
}
