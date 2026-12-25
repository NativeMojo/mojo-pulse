import SwiftUI

/// What kept the Mac busy, hour by hour, for seven days.
struct EarlierPage: View {
    let s: PulseServices; @ObservedObject var top: TopModel; let tabs: PKBar<ProcessView>
    @EnvironmentObject private var router: PulseRouter
    @State private var what = TopHours.What.cpu
    @State private var span = TopHours.Span.today
    @State private var rows: [AppHour]?
    @State private var hours = TopHours()
    @State private var colors: [String: Int] = [:]
    @State private var now = Date()

    var body: some View {
        let pick = hours.bars.firstIndex { $0.at == router.top.hour && $0.seconds > 0 } ?? hours.busiest
        PKPage("Processes", TopWords.subtitle(top.facts, failed: top.failed), tabs: tabs) {
            PKSegmented([(TopHours.What.cpu, "CPU"), (.memory, "Memory")], selection: $what, tool: true).accessibilityElement(children: .contain).accessibilityLabel("What to show")
            PKSegmented([(TopHours.Span.today, "Today"), (.yesterday, "Yesterday"), (.week, "7 days")], selection: $span, tool: true).accessibilityElement(children: .contain).accessibilityLabel("Which days")
        } content: {
            if rows == nil { EarlierBones() } else if let pick {
                chart(pick); card(hours.bars[pick])
                Text("Kept on this Mac for 7 days.\(filling ? " It starts filling the day you get this version." : "")").font(.system(size: 12)).foregroundStyle(PK.ink2)
            } else {
                PKEmpty("clock", "Nothing here yet", span == .yesterday ? "Pulse keeps this on your Mac for 7 days, from the day you got this version. Look again tomorrow." : "Pulse has just started keeping this. The first hour shows up in a few minutes.").fillsPKPage()
            }
        }
        .kept("earlier.what", $what).kept("earlier.span", $span)
        .task { while !Task.isCancelled { await read(); try? await Task.sleep(for: .seconds(60)) } }
        .onChange(of: what) { count() }.onChange(of: span) { count() }.onChange(of: router.top.hour) { count() }
    }

    private var filling: Bool { hours.since.map { now.timeIntervalSince($0) < Double(TopHistory.days - 1) * 86400 } ?? true }

    private func read() async {
        #if DEBUG
        if let f = TopSamples.hours { rows = f.rows; now = f.now; count(); return }
        #endif
        rows = await s.topHistory.read(); now = Date(); count()
    }
    private func count() {
        guard let rows else { return }
        let h = TopHours.make(rows, what, span, now: now), at = h.bars.first { $0.at == router.top.hour && $0.seconds > 0 }?.at ?? h.busiest.map { h.bars[$0].at }
        // The four in the chart and the ones listed below it.
        let ids = (h.apps.map(\.id) + (at.map { TopHours.lines(rows, at: $0, what) } ?? []).compactMap { $0.app?.id }).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        colors = top.colors(for: ids); hours = h
    }
    private func color(_ id: String?) -> Color { id.map { TopPalette.color(colors[$0]) } ?? PK.hex(0x8296a8) }

    private func chart(_ pick: Int) -> some View {
        let all = hours.apps.map { ($0.name, color($0.id)) } + [("Other apps", color(nil))]
        return VStack(alignment: .leading, spacing: 9) {
            PKSection(what == .cpu ? "Cores in use, hour by hour" : "Memory in use, hour by hour", note: hours.busiest.map { "\(what == .cpu ? "Busiest" : "Fullest"): \(short(hours.bars[$0].at))" } ?? "") {
                PKCard { EarlierChart(hours: hours, colors: all.map(\.1), pick: pick, now: now) { router.top.hour = $0 }.padding(EdgeInsets(top: 14, leading: 16, bottom: 12, trailing: 16)) }
            }
            PKFlow(spacing: 18, lines: 6) { ForEach(all.indices, id: \.self) { i in HStack(spacing: 7) { RoundedRectangle(cornerRadius: 3).fill(all[i].1).frame(width: 9, height: 9); Text(verbatim: all[i].0).lineLimit(1) } } }
                .font(.system(size: 12.5)).foregroundStyle(PK.ink2).padding(.horizontal, 2).accessibilityHidden(true)
        }
    }
    private func short(_ d: Date) -> String { span == .week ? "\(d.formatted(.dateTime.weekday(.wide))), \(TopHours.clock(d, .current))" : TopHours.clock(d, .current) }

    private func card(_ bar: TopHours.Bar) -> some View {
        let lines = TopHours.lines(rows ?? [], at: bar.at, what), part = TopHours.part(bar.seconds, bar.at, now: now)
        return PKCard {
            VStack(alignment: .leading, spacing: 0) {
                Text(TopHours.title(bar.at, now: now)).font(.system(size: 15, weight: .semibold)).foregroundStyle(PK.ink).accessibilityAddTraits(.isHeader)
                Text(verbatim: TopHours.story(lines, total: bar.total, what, cores: ProcessInfo.processInfo.activeProcessorCount, memory: s.system.current.memoryTotalBytes)).font(.system(size: 12.5)).foregroundStyle(PK.ink2)
                if let part { Text(part).font(.system(size: 12.5)).foregroundStyle(PK.ink3).padding(.top, 2) }
            }
            .fixedSize(horizontal: false, vertical: true).padding(EdgeInsets(top: 12, leading: 16, bottom: 11, trailing: 16))
            ForEach(lines) { l in
                HStack(spacing: 11) {
                    if let a = l.app { TopIcon(id: a.id, name: a.name, path: a.path, color: color(a.id)) } else { PKDot(color(nil), size: 9).frame(width: 24) }
                    Text(verbatim: l.app?.name ?? "Other apps").fontWeight(.semibold).foregroundStyle(PK.ink).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                    Text(l.text).foregroundStyle(PK.ink2)
                    Text(TopHours.value(l.value, what)).fontWeight(.semibold).monospacedDigit().foregroundStyle(PK.ink).frame(width: 84, alignment: .trailing)
                }
                .font(.system(size: 13)).padding(.horizontal, 16).padding(.vertical, 3).frame(minHeight: 44).overlay(alignment: .top) { PK.line.frame(height: 1) }.accessibilityElement(children: .combine)
            }
        }
    }
}

/// Bars per hour, one color per app. Click one, or drag along them.
private struct EarlierChart: View {
    let hours: TopHours, colors: [Color], pick: Int, now: Date, choose: (Date) -> Void
    @State private var over: Int?
    private static let high: CGFloat = 170, left: CGFloat = 34

    var body: some View {
        GeometryReader { g in
            let step = (g.size.width - Self.left) / CGFloat(max(1, hours.bars.count))
            Canvas { c, size in draw(&c, size, step) }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { if let i = at($0.location.x, step) { choose(hours.bars[i].at) } })
                .onContinuousHover { p in switch p { case .active(let l): over = at(l.x, step); case .ended: over = nil } }
        }
        .frame(height: 206)
        .accessibilityElement().accessibilityLabel(hours.what == .cpu ? "Cores in use per hour, by app" : "Memory in use per hour, by app").accessibilityValue("\(TopHours.title(hours.bars[pick].at, now: now)): \(TopHours.value(hours.bars[pick].total, hours.what))")
        .accessibilityAdjustableAction { d in
            let some = hours.bars.indices.filter { hours.bars[$0].seconds > 0 }, next = d == .increment ? some.first { $0 > pick } : some.last { $0 < pick }
            if let next { choose(hours.bars[next].at) }
        }
    }
    private func at(_ x: CGFloat, _ step: CGFloat) -> Int? { let i = Int((x - Self.left) / step); return x >= Self.left && hours.bars.indices.contains(i) && hours.bars[i].seconds > 0 ? i : nil }

    private func draw(_ c: inout GraphicsContext, _ size: CGSize, _ step: CGFloat) {
        let h = Self.high, wide = hours.span != .week, zero: CGFloat = 8 + h, fine = Font.system(size: 11.5)
        func y(_ v: Double) -> CGFloat { zero - CGFloat(v / hours.top) * h }
        func x(_ i: Int) -> CGFloat { Self.left + CGFloat(i) * step }
        // The chosen hour, behind its bar.
        let box = Path(roundedRect: CGRect(x: x(pick) + (wide ? 0.5 : -2), y: 2, width: max(step - (wide ? 1 : 0), 7), height: h + 8), cornerRadius: wide ? 7 : 3)
        c.fill(box, with: .color(PK.blue.opacity(0.12))); c.stroke(box, with: .color(PK.blue.opacity(0.7)), lineWidth: 1)
        for t in hours.ticks {
            c.stroke(Path { $0.move(to: CGPoint(x: Self.left - 2, y: y(t))); $0.addLine(to: CGPoint(x: size.width, y: y(t))) }, with: .color(PK.line), lineWidth: 1)
            let v = hours.what == .cpu ? t : t / 1_073_741_824
            c.draw(Text(v == v.rounded() ? "\(Int(v))\(hours.what == .memory && t == hours.ticks.last ? " GB" : "")" : String(format: "%.1f", v)).font(fine).foregroundStyle(PK.ink3), at: CGPoint(x: 0, y: y(t)), anchor: .leading)
        }
        let gap: CGFloat = wide ? max(4, step * 0.3) : 1.3
        for (i, b) in hours.bars.enumerated() where b.seconds > 0 {
            var top = zero; let on = i == pick || i == over
            // The biggest app on top, everything else at the bottom.
            for (k, v) in b.parts.enumerated().reversed() {
                let tall = CGFloat(v / hours.top) * h; guard tall >= 0.8 else { continue }
                top -= tall
                let r = CGRect(x: x(i) + gap / 2, y: top, width: step - gap, height: max(1, wide && tall > 3 ? tall - 1.5 : tall))
                c.fill(Path(roundedRect: r, cornerRadius: wide ? min(2.5, r.height / 2) : 0), with: .color(colors[k].opacity(on ? 1 : 0.72)))
            }
        }
        for (i, t, strong) in labels(step) { c.draw(Text(t).font(.system(size: 11.5, weight: strong ? .semibold : .regular)).foregroundStyle(strong ? PK.ink : PK.ink2), at: CGPoint(x: min(max(x(i) + (wide ? step / 2 : 0), Self.left + 14), size.width - 16), y: zero + 16), anchor: wide ? .center : .leading) }
    }

    /// Every fourth hour and the chosen one, or the days.
    private func labels(_ step: CGFloat) -> [(Int, String, Bool)] {
        let c = Calendar.current
        if hours.span == .week { return hours.bars.enumerated().filter { c.component(.hour, from: $1.at) == 0 }.map { ($0, c.isDate($1.at, inSameDayAs: now) ? "Today" : $1.at.formatted(.dateTime.weekday(.abbreviated)), c.isDate($1.at, inSameDayAs: hours.bars[pick].at)) } }
        let near = Int((52 / step).rounded(.up))
        return hours.bars.enumerated().filter { $0 != pick && c.component(.hour, from: $1.at) % 4 == 0 && abs($0 - pick) >= near }.map { ($0, TopHours.clock($1.at, c), false) } + [(pick, TopHours.clock(hours.bars[pick].at, c), true)]
    }
}

private struct EarlierBones: View {
    var body: some View {
        PKCard { HStack(alignment: .bottom, spacing: 8) { ForEach(0..<24, id: \.self) { i in RoundedRectangle(cornerRadius: 3).fill(PK.track).frame(height: 30 + CGFloat(i * 37 % 90)) } }.frame(height: 170, alignment: .bottom).padding(16) }
            .accessibilityElement(children: .ignore).accessibilityLabel("Reading the past week")
    }
}
