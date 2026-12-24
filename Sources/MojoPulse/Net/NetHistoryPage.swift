import AIModel
import SwiftUI

/// Any hour of the past month: how much, by which app, and what stood out.
struct NetHistoryPage: View {
    let s: PulseServices; @ObservedObject var net: NetMonitor; let tabs: PKBar<NetTab>
    @EnvironmentObject private var router: PulseRouter
    @State private var length = NetSpan.Length.day
    @State private var side = NetHistory.Side.both
    @State private var reach = NetHistory.Reach.internet
    @State private var held: Int?
    @State private var cells: (span: NetSpan, all: [NetCell], ghost: [Bytes])?
    @State private var failed = false
    @State private var width: CGFloat = 902
    @State private var clearing = false

    private struct Ask: Equatable { var length: NetSpan.Length, version: Int }

    var body: some View {
        let h = cells.map { c in NetHistory.make(c.all, span: c.span, book: net.book, side: side, reach: reach, ghost: c.ghost.map(side.of)) }, ago = length == .day ? 1.0 : length == .week ? 7 : 30, note = length == .day ? "Past 24 hours" : length == .week ? "Past 7 days" : "Past 30 days"
        let events = NetFacts.stoodOut(net.book, now: net.now, days: ago)
        PKPage("Network activity", subtitle(h, note, events.count), flush: true, tabs: tabs) {
            PKSegmented([(NetSpan.Length.day, "24 hours"), (.week, "7 days"), (.month, "30 days")], selection: $length, tool: true)
            PKSegmented([(NetHistory.Side.both, "In and out"), (.down, "In"), (.up, "Out")], selection: $side, tool: true)
            NetPickMenu("What to count", [(NetHistory.Reach.internet, "Internet only"), (.all, "Everything"), (.local, "Local network only")], selection: $reach)
        } content: {
            ScrollView {
                VStack(spacing: 0) {
                    if net.broken { PKBanner(.watch, "exclamationmark.triangle", "New history can’t be saved", "Pulse could not write to the disk. What was saved before is still here.") { EmptyView() }.padding(.horizontal, 22).padding(.vertical, 14) }
                    if let h, h.total > 0 || !h.ghost.isEmpty { NetHistoryStage(h: h, net: net, width: width, held: $held) } else { empty }
                    VStack(alignment: .leading, spacing: 18) {
                        if !events.isEmpty || net.now.timeIntervalSince(net.book.since ?? net.now) > NetRules.learning { NetWorth(net: net, title: "What stood out", days: ago, note: note) }
                        keep
                    }
                    .padding(.horizontal, 22).padding(.top, 16).padding(.bottom, 24)
                }
            }
            .keepsScroll()
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        }
        .kept("net.length", $length).kept("net.side", $side).kept("net.reach", $reach).kept("net.held", $held)
        .onExitCommand { held = nil }.onChange(of: length) { held = nil }
        .task(id: Ask(length: length, version: net.version)) {
            guard let k = net.keeper else { failed = true; return }
            let span = NetSpan.make(length, now: net.now), all = await k.ask { try $0.series(span) }; guard !Task.isCancelled else { return }
            failed = all == nil; if let all { cells = (span, all, ghost(span)) }
        }
        .confirmationDialog("Clear all network history?", isPresented: $clearing) {
            Button("Clear history", role: .destructive) { net.clear() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Which servers each app used, and when, is removed from this Mac. This can’t be undone.") }
    }

    /// What the whole Mac used before Pulse kept it per app.
    private func ghost(_ span: NetSpan) -> [Bytes] {
        guard let since = net.book.since, since > span.starts[0], let last = span.index(of: since), last > 0 else { return [] }
        var out = Array(repeating: Bytes(), count: last); let m = s.metricHistory, old = net.now.timeIntervalSince(span.starts[0])
        for (key, path) in [(MetricHistoryStore.Key.netIn, \Bytes.rx), (MetricHistoryStore.Key.netOut, \Bytes.tx)] as [(String, WritableKeyPath<Bytes, UInt64>)] {
            for r in m.rollups(key, window: old, bucket: 600, now: net.now) { if let i = span.index(of: r.ts), i < last { out[i][keyPath: path] += UInt64(max(0, r.avg) * 600) } }
        }
        return out.allSatisfy { $0.total == 0 } ? [] : out
    }

    private func subtitle(_ h: NetHistory?, _ note: String, _ n: Int) -> String {
        if failed { return "This history could not be read" }; guard let h else { return "Reading history" }
        if h.from > 0, let since = net.book.since { return "App history started \(NetFacts.at(since, now: net.now))" }
        return "\(NetFacts.amount(h.total)) in the \(note.lowercasedFirst)." + (n > 0 ? " \(NetText.count(n, "thing", "things")) stood out." : "")
    }

    private var empty: some View {
        ZStack {
            LinearGradient(colors: [AIStage.mac, AIStage.out], startPoint: .top, endPoint: .bottom)
            if failed { NetOver(icon: "icloud.slash", title: "Pulse can’t read this history", text: "The saved history could not be opened.", warn: true) { EmptyView() } }
            else if cells != nil { NetOver(icon: "clock", title: "Nothing here yet", text: reach == .local ? "No app used the local network in this time." : "This fills in as apps use the internet.") { EmptyView() } }
        }
        .frame(height: 420).overlay(alignment: .top) { AIStage.line.frame(height: 1) }.overlay(alignment: .bottom) { AIStage.line.frame(height: 1) }
    }

    private var keep: some View {
        PKCard {
            PKFlow(spacing: 12, lines: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Kept on this Mac only").font(.system(size: 13, weight: .semibold)).foregroundStyle(PK.ink)
                    Text("Which servers each app used, when, and how much. Never what was sent. \(net.book.size < 1_000_000 ? "Less than 1 MB" : NetFacts.size(UInt64(net.book.size))) so far.").font(.system(size: 12.5)).foregroundStyle(PK.ink2).fixedSize(horizontal: false, vertical: true)
                }
                .frame(width: max(200, width - 44 - 32 - (width > 800 ? 290 : 150)), alignment: .leading)
                NetPickMenu("How long to keep it", NetMonitor.keepChoices.map { ($0, "Keep \($0) days") }, selection: $net.keepDays)
                PKTool("Clear history", "chevron.right") { clearing = true }
            }
            .padding(.horizontal, 16).padding(.vertical, 13)
        }
    }
}
extension NetFacts {
    /// "today at 3:12 AM", "yesterday at 9:40 PM", "on 12 Dec"
    static func at(_ d: Date, now: Date) -> String {
        let c = Calendar.current; if c.isDate(d, inSameDayAs: now) { return "today at \(NetText.clock(d))" }
        if let y = c.date(byAdding: .day, value: -1, to: now), c.isDate(d, inSameDayAs: y) { return "yesterday at \(NetText.clock(d))" }
        return "on \(NetFacts.day(d))"
    }
}

/// The chart, a row for each app, and the line that follows the pointer.
struct NetHistoryStage: View {
    let h: NetHistory; @ObservedObject var net: NetMonitor; let width: CGFloat; @Binding var held: Int?
    @EnvironmentObject private var router: PulseRouter
    @State private var over: Int?
    @State private var tip = CGSize(width: 256, height: 150)
    private typealias S = AIStage
    private static let base: CGFloat = 204, tall: CGFloat = 170, rows: CGFloat = 276, row: CGFloat = 38

    private var wide: Bool { width > 800 }
    private var x0: CGFloat { wide ? 204 : 178 }
    private var x1: CGFloat { width - 18 }
    private var height: CGFloat { Self.rows + Self.row * CGFloat(h.lanes.count) + 34 }
    private func x(_ i: Double) -> CGFloat { x0 + (x1 - x0) * i / Double(h.span.count) }

    var body: some View {
        let i = held ?? over, ticks = h.ticks(wide: wide)
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [S.mac, S.out], startPoint: .top, endPoint: .bottom)
            Canvas { c, _ in draw(&c, ticks) }.accessibilityElement().accessibilityLabel("Network use over time, by app").accessibilityValue(h.lanes.map { "\($0.name) \(NetFacts.amount($0.total))" }.joined(separator: ", "))
            Text(h.span.length == .month ? "Every day" : h.span.length == .week ? "Every hour" : "Every 10 minutes").font(.system(size: 12.5)).foregroundStyle(S.ink2).offset(x: 20, y: 13)
            ForEach(Array(h.lanes.enumerated()), id: \.element.id) { j, l in label(l).offset(x: 12, y: Self.rows + CGFloat(j) * Self.row + 3) }
            if h.from > 0 { started }
            Color.clear.frame(width: x1 - x0, height: height - 48).contentShape(Rectangle())
                .onContinuousHover { p in if case .active(let at) = p { over = step(at.x) } else { over = nil } }
                .gesture(SpatialTapGesture().onEnded { v in let n = step(v.location.x); held = held == nil ? n : nil; over = n })
                .offset(x: x0, y: 14).accessibilityHidden(true)
            if let i, i < h.span.count {
                Capsule().fill(S.edge).frame(width: 2, height: height - 48).shadow(color: S.edge, radius: 7).offset(x: x(Double(i) + 0.5) - 1, y: 14).allowsHitTesting(false)
                NetMomentBox(h: h, at: i, net: net, held: held != nil) { m in moment(i, m) }
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { tip = $0 }
                    .offset(x: x(Double(i)) + 16 + 256 > width - 8 ? max(8, x(Double(i)) - 270) : x(Double(i)) + 16, y: 26).allowsHitTesting(held != nil)
            }
        }
        .frame(width: width, height: height, alignment: .topLeading).clipped()
        // Drawn for the width measured last, which must not stop the window getting smaller.
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
        .overlay(alignment: .top) { S.line.frame(height: 1) }.overlay(alignment: .bottom) { S.line.frame(height: 1) }
    }

    private func step(_ px: CGFloat) -> Int { max(0, min(h.span.count - 1, Int(px / (x1 - x0) * CGFloat(h.span.count)))) }
    private func moment(_ i: Int, _ live: Bool) {
        let m = NetMoment(from: h.span.start(i), to: min(h.span.finish(i), max(net.now, h.span.start(i).addingTimeInterval(60)))), go = NetOpener(net: net, router: router)
        if live { go.live(m) } else { go.map(moment: m) }
    }

    private func label(_ l: NetHistory.Lane) -> some View {
        Button { if let k = l.key { NetOpener(net: net, router: router).app(k) } else { router.open(.activity) { $0.net.tab = .apps } } } label: {
            HStack(spacing: 8) {
                if let k = l.key { NetIcon(app: net.book.apps[k], name: l.name, size: 20, odd: l.odd) } else { NetIcon(letters: "+\(l.apps)", size: 20) }
                VStack(alignment: .leading, spacing: 0) { Text(verbatim: l.name).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(S.ink); Text(NetFacts.amount(l.total)).font(.system(size: 11.5)).foregroundStyle(S.ink2) }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 8).frame(width: x0 - 24, height: 32).background(l.odd ? PK.hex(0x3a281d) : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityElement(children: .combine)
    }

    /// Says why the left side is empty or gray.
    @ViewBuilder private var started: some View {
        let room = x(Double(h.from)) - x0 - 28
        if room > 250, let since = net.book.since {
            VStack(alignment: .leading, spacing: 0) {
                Text("App history started \(NetFacts.at(since, now: net.now))").font(.system(size: 13, weight: .semibold)).foregroundStyle(S.ink)
                Text((h.ghost.isEmpty ? "" : "Before that, Pulse only saved totals for the whole Mac, shown in gray. ") + "This fills in as you use your Mac.").font(.system(size: 12.5)).foregroundStyle(S.ink2).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true).padding(.top, 1)
            }
            .padding(.horizontal, 15).padding(.vertical, 13).frame(width: min(440, room), alignment: .leading)
            .background(PK.hex(0x0b1d2b).opacity(0.96), in: RoundedRectangle(cornerRadius: 14, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(S.edge))
            .offset(x: x0 + 14, y: Self.rows + max(0, (Self.row * CGFloat(h.lanes.count) - 80) / 2) - 24)
        }
    }

    // MARK: Drawing

    private func color(_ l: NetHistory.Lane) -> Color { l.odd ? S.amber : l.slot.map { NetIcon.colors[$0] } ?? NetIcon.other }

    private func draw(_ c: inout GraphicsContext, _ ticks: [(at: Double, text: String)]) {
        let g = h.grid, n = h.span.count, y0 = Self.base, small = Font.system(size: 11.5); func y(_ v: Double) -> CGFloat { y0 - v / g.top * Self.tall }
        func text(_ t: String, _ p: CGPoint, _ a: UnitPoint, _ col: Color) { c.draw(Text(t).font(small).foregroundStyle(col), at: p, anchor: a) }
        for (k, r) in h.nights().enumerated() { let a = x(r.lowerBound), b = x(r.upperBound); c.fill(Path(CGRect(x: a, y: 16, width: b - a, height: height - 50)), with: .color(PK.hex(0x04090f).opacity(0.5))); if k == 0, b - a > 60 { text("Night", CGPoint(x: a + 9, y: 27), .leading, S.ink3) } }
        for v in g.lines { c.fill(Path(CGRect(x: x0, y: y(v), width: x1 - x0, height: 1)), with: .color(S.line.opacity(0.6))); text(NetFacts.round(v), CGPoint(x: x0 - 10, y: y(v)), .trailing, S.ink3) }
        if !h.ghost.isEmpty {
            let v = NetHistory.smooth(h.ghost.map { Double($0) } + [Double(h.ghost.last ?? 0)], from: 0); area(&c, Array(repeating: 0, count: v.count), v, 0, y, .white.opacity(0.16), line: false)
        }
        // Stacked, in and out together.
        var under = Array(repeating: 0.0, count: n); let bars = h.span.length == .month, w = (x1 - x0) / CGFloat(n)
        for l in h.stack {
            let v = l.values.map { Double($0) }, up = zip(under, bars ? v : NetHistory.smooth(v, from: h.from)).map(+)
            if bars { for i in 0..<n where v[i] / g.top * Self.tall > 1 { c.fill(Path(roundedRect: CGRect(x: x(Double(i)) + 2, y: y(up[i]) + 0.8, width: w - 4, height: max(0.8, v[i] / g.top * Self.tall - 1.6)), cornerRadius: 2), with: .color(color(l))) } }
            else { area(&c, under, up, h.from, y, color(l).opacity(0.82), line: true) }
            under = up
        }
        c.fill(Path(CGRect(x: x0, y: y0, width: x1 - x0, height: 1)), with: .color(S.line))
        for t in ticks { let end = t.at >= Double(n) - 0.6; text(t.text, CGPoint(x: end ? x1 - 1 : x(t.at), y: y0 + 14), end ? .trailing : .center, S.ink2); text(t.text, CGPoint(x: end ? x1 - 1 : x(t.at), y: height - 16), end ? .trailing : .center, S.ink3) }
        text("Stood out", CGPoint(x: x0 - 10, y: 246), .trailing, S.ink3)
        for m in h.marks {
            let p = CGPoint(x: x(m.at), y: 246), col = m.odd ? S.amber : S.edge
            c.stroke(Path { $0.move(to: CGPoint(x: p.x, y: 240)); $0.addLine(to: CGPoint(x: p.x, y: height - 34)) }, with: .color(col.opacity(m.odd ? 0.6 : 0.22)), style: StrokeStyle(lineWidth: 1, dash: [2, 4]))
            c.fill(Path(ellipseIn: CGRect(x: p.x - 9, y: p.y - 9, width: 18, height: 18)), with: .color(col.opacity(0.18))); c.fill(Path(ellipseIn: CGRect(x: p.x - 4.5, y: p.y - 4.5, width: 9, height: 9)), with: .color(col))
        }
        // A row for each app. Brighter is more, for that app.
        let per = wide ? h.perCell : h.span.length == .day ? 3 : h.span.length == .week ? 3 : 1, cells = n / per, cw = (x1 - x0) / CGFloat(cells), corner: CGFloat = cw > 8 ? 3 : 2
        for (j, l) in h.lanes.enumerated() {
            let v = (0..<cells).map { k in l.values[(k * per)..<((k + 1) * per)].reduce(0, +) }, top = Double(max(1, v.max() ?? 1)), yy = Self.rows + CGFloat(j) * Self.row + 7; var none = Path()
            for k in 0..<cells {
                let r = Path(roundedRect: CGRect(x: x0 + CGFloat(k) * cw + 0.8, y: yy, width: cw - 1.6, height: 24), cornerRadius: corner)
                if v[k] < 100_000 { none.addPath(r) } else { c.fill(r, with: .color(color(l).opacity(0.22 + 0.78 * sqrt(Double(v[k]) / top)))) }
            }
            c.fill(none, with: .color(.white.opacity(0.045)))
        }
    }

    private func area(_ c: inout GraphicsContext, _ low: [Double], _ up: [Double], _ from: Int, _ y: (Double) -> CGFloat, _ col: Color, line: Bool) {
        guard up.count - from > 1 else { return }
        func px(_ i: Int) -> CGFloat { x(Double(i) + 0.5) }
        let p = Path { p in
            p.move(to: CGPoint(x: px(from), y: y(up[from])))
            for i in (from + 1)..<up.count { let m = (px(i - 1) + px(i)) / 2; p.addCurve(to: CGPoint(x: px(i), y: y(up[i])), control1: CGPoint(x: m, y: y(up[i - 1])), control2: CGPoint(x: m, y: y(up[i]))) }
            p.addLine(to: CGPoint(x: px(up.count - 1), y: y(low[up.count - 1])))
            for i in (from..<(up.count - 1)).reversed() { let m = (px(i + 1) + px(i)) / 2; p.addCurve(to: CGPoint(x: px(i), y: y(low[i])), control1: CGPoint(x: m, y: y(low[i + 1])), control2: CGPoint(x: m, y: y(low[i]))) }
            p.closeSubpath()
        }
        c.fill(p, with: .color(col)); if line { c.stroke(p, with: .color(S.mac), lineWidth: 1.2) }
    }
}
extension NetFacts {
    /// "100 MB", "2 GB", "1.5 GB"
    static func round(_ v: Double) -> String { func n(_ x: Double) -> String { x == x.rounded() ? "\(Int(x))" : String(format: "%.1f", x) }; return v >= 1e9 ? "\(n(v / 1e9)) GB" : v >= 1e6 ? "\(n(v / 1e6)) MB" : "\(n(v / 1e3)) KB" }
}

/// Who used the network at one moment.
struct NetMomentBox: View {
    let h: NetHistory, at: Int, net: NetMonitor, held: Bool; let show: (_ live: Bool) -> Void
    private typealias S = AIStage
    var body: some View {
        let all = h.at(at), old = at < h.from, sum = old ? (at < h.ghost.count ? h.ghost[at] : 0) : h.totals[at], odd = all.contains { $0.lane.odd }
        VStack(alignment: .leading, spacing: 0) {
            Text(h.title(at)).font(.system(size: 12)).foregroundStyle(S.ink2)
            Text(NetFacts.amount(sum)).font(.system(size: 19, weight: .bold)).padding(.bottom, 4)
            if old { Text("For the whole Mac").font(.system(size: 12.5)).foregroundStyle(S.ink2) }
            ForEach(all.prefix(5), id: \.lane.id) { a in
                HStack(spacing: 8) {
                    if let k = a.lane.key { NetIcon(app: net.book.apps[k], name: a.lane.name, size: 18, odd: a.lane.odd) } else { NetIcon(letters: "+\(a.lane.apps)", size: 18) }
                    Text(verbatim: a.lane.name).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading); Text(NetFacts.amount(a.bytes)).foregroundStyle(S.ink2).monospacedDigit()
                }
                .font(.system(size: 12.5)).padding(.vertical, 3)
            }
            if held, !old { HStack(spacing: 7) { NetPopButton("Show in Live", main: true) { show(true) }; NetPopButton("On map") { show(false) } }.padding(.top, 9) }
            else if !old { Text("Click to hold this moment").font(.system(size: 11.5)).foregroundStyle(S.ink3).padding(.top, 6) }
        }
        .foregroundStyle(S.ink).padding(EdgeInsets(top: 11, leading: 13, bottom: 12, trailing: 13)).frame(width: 256, alignment: .leading)
        .background(PK.hex(0x0b1d2b).opacity(0.96), in: RoundedRectangle(cornerRadius: 14, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(odd ? S.amber : S.edge)).compositingGroup().shadow(color: .black.opacity(0.7), radius: 18, y: 14)
        .environment(\.colorScheme, .dark)
    }
}

// MARK: - Apps

/// Every app that used the internet, now and before.
struct NetAppsPage: View {
    @ObservedObject var net: NetMonitor; let tabs: PKBar<NetTab>
    @EnvironmentObject private var router: PulseRouter
    enum Which: Hashable { case all, running, new }
    enum Order: Hashable { case today, month, name, newest }
    @State private var query = ""
    @State private var which = Which.all
    @State private var order = Order.today
    @State private var all = false
    @State private var width: CGFloat = 902

    struct Row: Identifiable { var app: NetApp, now: Bytes?, today: Bytes, month: Bytes, days: [UInt64], places: Int, tag: (String, PKTone)?; var id: String { app.key } }

    var body: some View {
        let every = Self.rows(net), some = shown(every), few = all || !query.isEmpty ? some : Array(some.prefix(8)), using = every.filter { ($0.now?.total ?? 0) > 0 || net.running[$0.id] != nil && $0.now != nil }.count
        PKPage("Network activity", net.book.since == nil && every.isEmpty ? "Reading history" : "\(NetText.count(every.count, "app", "apps")) used the internet in the past 30 days. \(using) \(using == 1 ? "is" : "are") using it now.", flush: true, tabs: tabs) {
            PKSearch(tool: "App, place or address", text: $query)
            PKSegmented([(Which.all, "Everything"), (.running, "Running now"), (.new, "Something new")], selection: $which, tool: true)
            NetPickMenu("Order", [(Order.today, "Most data today"), (.month, "Most data in 30 days"), (.name, "By name"), (.newest, "Newest first")], selection: $order)
        } content: {
            ScrollView {
                VStack(spacing: 18) {
                    if some.isEmpty { PKEmpty("magnifyingglass", every.isEmpty ? "No apps yet" : "No apps match", every.isEmpty ? "The moment an app uses the internet, it shows up here." : "Try another name, or show everything.") { EmptyView() }.frame(minHeight: 260) } else { table(few) }
                    if few.count < some.count { PKTool("Show \(some.count - few.count) more", "chevron.right") { all = true } }
                }
                .padding(.horizontal, 22).padding(.top, 16).padding(.bottom, 24)
            }
            .keepsScroll().onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        }
        .kept("net.apps.query", $query).kept("net.apps.which", $which).kept("net.apps.order", $order).kept("net.apps.all", $all)
    }

    static func rows(_ net: NetMonitor) -> [Row] {
        let b = net.book, live = net.live, now = live?.now(nil) ?? [], busy = Set((live?.past(2) ?? []).filter { $0.way.kind != .local }.map(\.app)); var rate: [String: Bytes] = [:]
        for u in now where u.way.kind != .local { rate[u.app, default: Bytes()].add(u.bytes) }
        return Set(b.days.filter { $0.value.contains { $0.total > 0 } }.keys).union(busy).compactMap { k in
            guard let a = b.apps[k] else { return nil }; let d = b.days[k] ?? [], e = b.events.filter { $0.app == k && net.now.timeIntervalSince($0.at) < 86400 }.min { ($0.needsLook ? 0 : 1, $0.kind.rawValue) < ($1.needsLook ? 0 : 1, $1.kind.rawValue) }
            let tag: (String, PKTone)? = e.map { $0.needsLook ? ("Review", .watch) : $0.done ? ("Not a problem", .ok) : $0.kind == .moreThanUsual ? ("More than usual", .neutral) : ("New place", .neutral) }
            return Row(app: a, now: busy.contains(k) || rate[k] != nil ? rate[k] ?? Bytes() : net.running[k] != nil ? Bytes() : nil, today: d.last ?? Bytes(), month: d.reduce(Bytes(), +), days: d.map(\.total), places: b.used[k]?.count ?? 0, tag: tag)
        }
    }
    private func shown(_ r: [Row]) -> [Row] {
        let q = query.trimmingCharacters(in: .whitespaces), week = net.now.addingTimeInterval(-7 * 86400), old = (net.book.since ?? net.now) < week
        let names = q.isEmpty ? [] : Set(net.book.places.filter { ip, p in [ip, p.name, p.city, p.country, p.org, p.host].contains { $0?.localizedCaseInsensitiveContains(q) == true } }.map(\.value.name))
        return r.filter { x in
            (q.isEmpty || x.app.name.localizedCaseInsensitiveContains(q) || net.book.used[x.id]?.isDisjoint(with: names) == false)
                && (which == .all || which == .running && x.now != nil || which == .new && (net.book.events.contains { $0.app == x.id && $0.at > week } || old && x.app.first > week))
        }.sorted { a, b in
            if a.tag?.1 == .watch || b.tag?.1 == .watch, (a.tag?.1 == .watch) != (b.tag?.1 == .watch), order != .name { return a.tag?.1 == .watch }
            switch order { case .today: return (a.today.total, a.month.total, b.app.name) > (b.today.total, b.month.total, a.app.name); case .month: return (a.month.total, b.app.name) > (b.month.total, a.app.name); case .name: return a.app.name.localizedStandardCompare(b.app.name) == .orderedAscending; case .newest: return a.app.first > b.app.first }
        }
    }

    private func table(_ rows: [Row]) -> some View {
        let wide = width > 800, cols = [PKColumn("App", wide ? 23.5 : 29.5), PKColumn("Right now", wide ? 20.5 : 17), PKColumn("Today", wide ? 9.5 : 12, .trailing), PKColumn("Past 30 days", wide ? 22.5 : 15), PKColumn("Places", wide ? 8 : 10.5, .trailing), PKColumn("", wide ? 18.5 : 16, .trailing)]
        return PKTable(cols) {
            ForEach(rows) { r in
                let odd = r.tag?.1 == .watch
                Button { NetOpener(net: net, router: router).app(r.id) } label: {
                    PKCells(cols, last: r.id == rows.last?.id) {
                        HStack(spacing: 11) { NetIcon(app: r.app, name: r.app.name, size: 28, odd: odd); VStack(alignment: .leading, spacing: 1) { Text(verbatim: r.app.name).fontWeight(.semibold); Text(r.app.maker == .unsigned ? "Not signed" : NetFacts.maker(r.app, short: true)).font(.system(size: 12)).foregroundStyle(PK.ink2) }.lineLimit(1) }
                        Group { if let n = r.now { wide ? NetRate.both(n, stage: false) : NetRate.one(n) } else { Text("Not running").foregroundStyle(PK.ink3) } }.lineLimit(1)
                        Text(NetFacts.amount(r.today.total)).foregroundStyle(PK.ink2).lineLimit(1)
                        HStack(spacing: 10) { if wide { NetBars(values: r.days.isEmpty ? Array(repeating: 0, count: 30) : r.days, color: odd ? PK.amber : r.app.slot == nil ? PK.ink3 : NetIcon.color(r.app), height: 24, gap: 1.4, label: "Past 30 days").frame(width: 106) }; Text(NetFacts.amount(r.month.total)).foregroundStyle(PK.ink2).lineLimit(1).fixedSize() }
                        Text("\(r.places)").foregroundStyle(PK.ink2)
                        HStack(spacing: 8) { if let t = r.tag, wide || odd { PKPill(t.0, t.1) }; PKIcon("chevron.right", size: 10).foregroundStyle(PK.ink3) }
                    }
                    .foregroundStyle(PK.ink)
                }
                .buttonStyle(PKRowButtonStyle()).accessibilityElement(children: .combine)
            }
        }
    }
}
