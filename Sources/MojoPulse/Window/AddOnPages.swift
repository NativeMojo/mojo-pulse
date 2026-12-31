import AppKit
import SwiftUI

/// A sign on colored glass, for a kind of add-on.
struct AddOnFace: View {
    let glyph: AddOnGlyph; var size: CGFloat = 32
    init(_ glyph: AddOnGlyph, size: CGFloat = 32) { self.glyph = glyph; self.size = size }
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.24, style: .continuous), c = glyph.colors
        shape.fill(LinearGradient(colors: [PK.hex(c.0), PK.hex(c.1)], startPoint: UnitPoint(x: 0.35, y: 0), endPoint: UnitPoint(x: 0.65, y: 1)))
            .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.42), .white.opacity(0.12)], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.3))))
            .overlay(Image(systemName: glyph.icon).font(.system(size: size * 0.48, weight: .medium)).foregroundStyle(.white))
            .frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// App Check, Add-ons: code packages, editor extensions and AI tools. From the design signed off on 2026-12-30.
struct AddOnsPage: View {
    @ObservedObject var watch: AddOnWatch
    let tabs: PKBar<AppWhere.Tab>
    @EnvironmentObject private var router: PulseRouter

    var body: some View {
        let m = watch.memory, now = AppClock.now, title = PulsePage.appCheck.title
        Group {
            if let p = steps(m, now) { p } else if let id = router.apps.addOn {
                if let d = AddOnStory.make(id, m, looks: watch.looksForBad, now: now) { AddOnPage(id: id, story: d, watch: watch, back: { router.apps.addOn = nil }, open: open).id(id) } else {
                    PKPage("Add-on", "Not on this Mac", flush: true, back: PKBack("Add-ons") { router.apps.addOn = nil }) { PKEmpty("square.dashed", "This add-on is gone", "It is not on this Mac any more.").frame(maxHeight: .infinity) }
                }
            } else if m.since == nil {
                let p = watch.progress, n = p?.all ?? 0
                PKPage(title, "Your add-ons", tabs: tabs) {
                    AppNote(.box, tone: .say, pill: ("cube", p.map { "\($0.done) of \($0.all) project\(n == 1 ? "" : "s")" } ?? "One moment"), "Pulse is reading your add-ons", "This takes a few minutes, slowly, so your Mac stays fast. You can close this window.") { bar(Double(p?.done ?? 0) / Double(max(1, n)), p.map { "\($0.done) of \($0.all)" } ?? "") }
                }
            } else {
                let r = AddOnReading(m, looks: watch.looksForBad, now: now)
                if r.rows.isEmpty {
                    PKPage(title, "No add-ons", tabs: tabs) {
                        AppNote(.spark, tone: .ok, pill: ("checkmark", "Nothing here"), "You have no add-ons", "No code packages, editor extensions or AI tools are on this Mac. Pulse looks again each day.")
                        closed
                    }
                } else { AddOnList(watch: watch, reading: r, now: now, tabs: tabs, open: open) { closed } }
            }
        }
        .task { if !PageDrawing.sampled { watch.opened() } }
        .onChange(of: watch.progress != nil || m.since != nil, initial: true) { _, on in if on { tour(m) } }
    }
    private func open(_ id: String) { router.apps.addOn = id }

    /// The first time, the tour comes first, also while Pulse is still reading. Not when something needs a look.
    private func tour(_ m: AddOnMemory) {
        guard !PageDrawing.sampled, m.toured == nil, router.apps == AppWhere(tab: .addOns) else { return }
        let r = AddOnReading(m, looks: watch.looksForBad, now: AppClock.now); if m.since == nil || r.total > 0 && r.calm { router.apps.spot = .tour(0) }
    }

    /// The parts that go step by step: the tour, the guide for a bad one, and one question about a changed AI tool.
    private func steps(_ m: AddOnMemory, _ now: Date) -> AnyView? {
        let id = router.apps.addOn, spot = router.apps.spot, key = String(id?.drop { $0 != ":" }.dropFirst() ?? "")
        if case .practice(let n) = spot { return AnyView(AddOnGuidePage(practice: n, watch: watch).id("practice")) }
        if case .tour(let n) = spot { return m.since != nil && AddOnReading(m, looks: watch.looksForBad, now: now).total == 0 ? nil : AnyView(AddOnTourPage(watch: watch, step: n)) }
        guard let id else { return nil }
        if id.hasPrefix("bad:"), let c = m.cases[key], c.hasGuide { return AnyView(AddOnGuidePage(id: key, step: { if case .fix(let n) = spot { n } else { c.opensAt } }(), watch: watch).id(id)) }
        if id.hasPrefix("add:"), let a = m.addOns[key] {
            if case .open(let c) = m.state(a, now: now) { return AnyView(AddOnAskPage(add: a, change: c, spot: spot, watch: watch).id(id)) }
            if spot == .off, let c = a.changes.last { return AnyView(AddOnAskPage(add: a, change: c, spot: spot, watch: watch).id(id)) }
        }
        return nil
    }

    private func bar(_ part: Double, _ value: String) -> some View {
        GeometryReader { g in
            Capsule().fill(PK.btn).overlay(alignment: .leading) { Capsule().fill(LinearGradient(colors: [PK.hex(0x5df0d8), PK.hex(0x8abfff)], startPoint: .leading, endPoint: .trailing)).frame(width: max(6, g.size.width * min(1, part))).shadow(color: PK.glow, radius: 6) }
        }
        .frame(width: 260, height: 6).accessibilityElement().accessibilityLabel("Projects read").accessibilityValue(value)
    }

    /// Folders macOS keeps closed. Projects in there are not checked.
    @ViewBuilder private var closed: some View {
        let c = watch.memory.closed
        if !c.isEmpty {
            AppNote(.box, tone: .say, pill: ("eye", "\(c.count) folder\(c.count == 1 ? "" : "s") not read"), sign: "questionmark.circle", c.count == 1 ? "One folder is closed to Pulse" : "Two folders are closed to Pulse", "macOS protects \(AlertWords.list(c)). Projects in there are not checked until you allow it.") {
                Button("Open System Settings") { if let u = FolderAccess.settings { NSWorkspace.shared.open(u) } }.buttonStyle(.pkMain)
            }
        }
    }
}

// MARK: - All of them

private struct AddOnList<Foot: View>: View {
    @ObservedObject var watch: AddOnWatch
    let reading: AddOnReading, now: Date, tabs: PKBar<AppWhere.Tab>, open: (String) -> Void
    @ViewBuilder let foot: Foot
    @EnvironmentObject private var router: PulseRouter
    @State private var query = ""
    @State private var show = AddOnReading.Show.all
    @State private var width: CGFloat = 860

    var body: some View {
        let wide = width > 700, r = reading, weights: [CGFloat] = wide ? [1.3, 0.8, 1.15, 0.5] : [1.3, 0.8, 1.15]
        PKPage(PulsePage.appCheck.title, r.subtitle, flush: true, tabs: tabs) {
            OverviewBody {
                ZStack(alignment: .topLeading) {
                    AddOnCity(towers: r.towers, counts: [.editor: r.editor, .ai: r.ai, .brew: r.brew, .code: r.code], wide: wide)
                    verdict.padding(.leading, 22).padding(.trailing, 16).padding(.top, 20)
                }
                .frame(height: wide ? 372 : 420).background(PK.hex(0x050c15)).clipped().environment(\.colorScheme, .dark).overlay(alignment: .top) { AIStage.line.frame(height: 1) }
            } content: {
                VStack(alignment: .leading, spacing: 12) {
                    AddOnLiveStrip(items: AddOnLive.make(r, watch.memory, looks: watch.looksForBad, ai: watch.watchesAI, checked: watch.checkedAt, now: now), wide: wide).padding(.top, -2).padding(.bottom, 2)
                    if let l = late { l }
                    PKFlow(spacing: 10) { PKSearch(tool: "Name", text: $query, width: wide ? 170 : 120); PKSegmented(filters(wide), selection: $show, tool: true) }
                    table(weights, wide)
                    Text("\u{201C}Not on the list\u{201D} does not mean safe. It means nobody has reported it yet.").font(.system(size: 12)).lineSpacing(1.5).foregroundStyle(PK.ink2).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 2)
                    foot
                }
            }
        }
        .kept("addons.find", $query).kept("addons.show", $show)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    @ViewBuilder private var verdict: some View {
        let v = reading.verdict, w: CGFloat = width > 700 ? 330 : 480
        if v.button.isEmpty { AroundVerdict(v.title, v.text, warm: v.tone == .warm, bad: v.tone == .bad, width: w) } else {
            AroundVerdict(v.title, v.text, warm: v.tone == .warm, bad: v.tone == .bad, width: w) {
                if v.tour { Button(v.button) { router.apps.spot = .tour(0) }.buttonStyle(.pk) } else {
                    Button(v.button) { if let id = v.open { open(id) } else if v.settings { router.open(.settings) } else if v.retry { watch.tryAgain() } }.buttonStyle(.pkMain).disabled(v.retry && watch.fetching)
                }
            }
        }
    }

    /// The newest list did not come for a day or more.
    private var late: AnyView? {
        guard watch.listFailed, watch.looksForBad, let l = watch.memory.list, now.timeIntervalSince(l.made) > 86400 else { return nil }
        return AnyView(AppNote(.box, tone: .say, pill: ("list.bullet", "List from \(AlertWords.day(l.made, now: now))"), sign: "questionmark.circle", "Pulse could not get today\u{2019}s list", "It uses the one from \(AddOnText.long(l.made)) and tries again each hour.") { Button("Try again") { watch.tryAgain() }.buttonStyle(.pkMain).disabled(watch.fetching) })
    }

    private func filters(_ wide: Bool) -> [(AddOnReading.Show, String)] {
        let all: [(AddOnReading.Show, String, Int)] = [(.all, "All", -1), (.ai, "AI tools", reading.ai), (.code, "Code", reading.code), (.editor, "Editor", reading.editor), (.brew, "Homebrew", reading.brew)]
        return all.filter { $0.2 != 0 || show == $0.0 }.map { x in (x.0, wide && x.2 >= 0 ? "\(x.1) \(x.2.formatted())" : x.1) }
    }

    @ViewBuilder private func table(_ weights: [CGFloat], _ wide: Bool) -> some View {
        let rows = reading.list(show, query, inside: watch.memory)
        if rows.isEmpty {
            let q = query.trimmingCharacters(in: .whitespaces), short = q.count > 24 ? q.prefix(22) + "\u{2026}" : q[...]
            AppNote(.box, tone: .say, pill: ("magnifyingglass", "0 of \(reading.total.formatted())"), sign: "questionmark.circle", q.isEmpty ? "Nothing to show" : "Nothing is called \u{201C}\(short)\u{201D}", q.isEmpty ? "There is nothing of this kind on this Mac." : "Look for a package, a tool or a project.") { Button("Show all") { query = ""; show = .all }.buttonStyle(.pk) }
        } else {
            PKCard {
                ListColumns(weights: weights) {
                    Text("Add-on").fontWeight(.semibold).foregroundStyle(PK.ink).padding(.leading, 4).frame(maxWidth: .infinity, alignment: .leading)
                    head("Used by"); head("Comes from"); if wide { head("Changed") }
                    Color.clear.frame(height: 1)
                }
                .modifier(ListHeading())
                LazyVStack(spacing: 0) { ForEach(rows) { r in Button { open(r.id) } label: { line(r, weights, wide, last: r.id == rows.last?.id) }.buttonStyle(PKRowButtonStyle()).accessibilityHint("Opens details") } }
            }
        }
    }
    private func head(_ t: String) -> some View { Text(t).foregroundStyle(PK.ink2).frame(maxWidth: .infinity, alignment: .leading) }

    private func line(_ r: AddOnReading.Row, _ weights: [CGFloat], _ wide: Bool, last: Bool) -> some View {
        let day = r.at.map { AppText.day($0, now: now) } ?? "Not yet"
        return ListColumns(weights: weights) {
            HStack(spacing: 11) {
                if let g = r.glyph { AddOnFace(g) } else { AppFace(path: r.path, name: r.name) }
                VStack(alignment: .leading, spacing: 0) { Text(r.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(PK.ink); Text(r.sub).font(.system(size: 12)).foregroundStyle(r.isOpen ? r.tone.ink : PK.ink2) }.lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(r.used).font(.system(size: 13)).foregroundStyle(PK.ink).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 9) {
                PKIcon(r.icon, size: 14).foregroundStyle(r.fromTone == .bad ? r.fromTone.ink : PK.ink2).frame(width: 17)
                VStack(alignment: .leading, spacing: 0) { Text(r.from).font(.system(size: 13, weight: r.fromTone == .bad ? .semibold : .medium)).foregroundStyle(r.fromTone == .bad ? r.fromTone.ink : PK.ink); if !r.fromSub.isEmpty { Text(r.fromSub).font(.system(size: 12)).foregroundStyle(PK.ink2) } }.lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if wide { Text(day).font(.system(size: 13)).foregroundStyle(day == "Today" ? PK.ink : PK.ink2).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading) }
            listChevron
        }
        .modifier(ListLine(tone: r.isOpen ? r.tone : .none, last: last)).accessibilityElement(children: .ignore)
        .accessibilityLabel([r.name, r.sub, "used by \(r.used)", "comes from \(r.from), \(r.fromSub)", "changed \(day)"].joined(separator: ", "))
    }
}

// MARK: - The city

/// Four glass plates, one for each kind. Each tower is a project, an extension or a tool. A bad one stands tall and glows.
struct AddOnCity: View {
    let towers: [AddOnReading.Show: [AddOnReading.Tower]], counts: [AddOnReading.Show: Int], wide: Bool
    /// The tour shows it larger, with plain names or none.
    enum Names { case counts, plain, none }
    var names = Names.counts, center: CGPoint?, unit: Double?
    private struct Plate { let show: AddOnReading.Show, name: String, x: Double, y: Double, color: UInt32, side: Int, low: Double, high: Double }
    private static let plates = [Plate(show: .editor, name: "Editor extensions", x: -6.2, y: -6.2, color: 0x8abfff, side: 4, low: 0.35, high: 1.1), Plate(show: .ai, name: "AI tools", x: 0.4, y: -6.2, color: 0xc7a3ff, side: 5, low: 0.6, high: 2.2),
                                 Plate(show: .brew, name: "Homebrew", x: -6.2, y: 0.4, color: 0x8296a9, side: 7, low: 0.18, high: 0.18), Plate(show: .code, name: "Code packages", x: 0.4, y: 0.4, color: 0x5df0d8, side: 6, low: 0.5, high: 3.1)]
    private static let k = 0.42, size = 5.8

    var body: some View {
        GeometryReader { g in
            let u = unit ?? (wide ? 20.5 : 15.5), c = center ?? CGPoint(x: wide ? g.size.width * 572 / 902 : g.size.width / 2, y: wide ? 196 : 268)
            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in draw(&ctx, c, u) }
                if names == .counts { ForEach(Self.plates, id: \.name) { p in label(p, c, u, g.size) } }
                if names == .plain { ForEach(Self.plates, id: \.name) { p in plain(p, c, u) } }
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("All add-ons on this Mac: " + Self.plates.map { "\((counts[$0.show] ?? 0).formatted()) \($0.name)" }.joined(separator: ", "))
    }

    private static func at(_ c: CGPoint, _ u: Double, _ x: Double, _ y: Double, _ z: Double = 0) -> CGPoint { CGPoint(x: c.x + (x - y) * 0.866 * u, y: c.y + (x + y) * k * u - z * u) }
    /// Fixed places, so nothing jumps when a project comes or goes. A bad one stands near the front.
    private static func seats(_ p: Plate, _ all: [AddOnReading.Tower]) -> [(a: Int, b: Int, t: AddOnReading.Tower)] {
        var free = (0..<p.side * p.side).map { ($0 / p.side, $0 % p.side) }
        if p.show != .brew { var s: UInt64 = 11; free = free.map { x in s = s &* 6364136223846793005 &+ 1442695040888963407; return (x, s >> 33) }.sorted { $0.1 < $1.1 }.map(\.0) }
        let good = [(3, 2), (2, 3), (4, 3), (3, 4), (1, 3), (3, 1)].filter { $0.0 < p.side && $0.1 < p.side }; var used: [(Int, Int)] = []
        return all.enumerated().compactMap { n, t in
            if t.tone != .none, let g = good.first(where: { g in !used.contains { $0 == g } }) { used.append(g); return (g.0, g.1, t) }
            guard let i = free.firstIndex(where: { f in !used.contains { $0 == f } }) else { return nil }; let f = free.remove(at: i); used.append(f); return (f.0, f.1, t)
        }
    }

    private func draw(_ ctx: inout GraphicsContext, _ c: CGPoint, _ u: Double) {
        func quad(_ p: [(Double, Double, Double)]) -> Path { var f = Path(); f.addLines(p.map { Self.at(c, u, $0.0, $0.1, $0.2) }); f.closeSubpath(); return f }
        let glow = PK.hex(0x5df0d8); var g = ctx; g.translateBy(x: c.x, y: c.y); g.scaleBy(x: 1, y: 6.0 / 11)
        g.fill(Path(ellipseIn: CGRect(x: -11 * u, y: -11 * u, width: 22 * u, height: 22 * u)), with: .radialGradient(Gradient(colors: [glow.opacity(0.2), glow.opacity(0)]), center: .zero, startRadius: 0, endRadius: 11 * u))
        for p in Self.plates {
            let col = PK.hex(p.color), s = Self.size, x0 = p.x, y0 = p.y
            let under = quad([(x0, y0, -0.28), (x0 + s, y0, -0.28), (x0 + s, y0 + s, -0.28), (x0, y0 + s, -0.28)]), top = quad([(x0, y0, 0), (x0 + s, y0, 0), (x0 + s, y0 + s, 0), (x0, y0 + s, 0)])
            ctx.fill(under, with: .color(PK.hex(0x050c14))); ctx.stroke(under, with: .color(col.opacity(0.25))); ctx.fill(top, with: .color(PK.hex(0x0c1b29).opacity(0.96))); ctx.stroke(top, with: .color(col.opacity(0.6)), lineWidth: 1.2)
            let q = s / (Double(p.side) + 0.45), w = q * 0.66
            for t in Self.seats(p, towers[p.show] ?? []).sorted(by: { ($0.a + $0.b, $0.a) < ($1.a + $1.b, $1.a) }) {
                let hot = t.t.tone == .bad || t.t.tone == .warm, x = x0 + q * (Double(t.a) + 0.36), y = y0 + q * (Double(t.b) + 0.36), h = hot ? p.show == .code ? 4.4 : 3.1 : p.low + (p.high - p.low) * t.t.size
                let f = hot ? t.t.tone.light : col, o = hot ? 1 : p.show == .brew ? 0.3 : 0.62 + 0.3 * Double((t.a * 7 + t.b * 13) % 10) / 10
                if hot {
                    let a = Self.at(c, u, x + w / 2, y + w / 2, h), z = u * 1.5
                    ctx.fill(Path(CGRect(x: a.x - z / 2, y: a.y - u * 3.6, width: z, height: u * 3.6)), with: .linearGradient(Gradient(colors: [f.opacity(0), f.opacity(0.6)]), startPoint: CGPoint(x: a.x, y: a.y - u * 3.6), endPoint: a))
                }
                ctx.fill(quad([(x, y + w, 0), (x + w, y + w, 0), (x + w, y + w, h), (x, y + w, h)]), with: .color(f.opacity(o * 0.62))); ctx.fill(quad([(x + w, y, 0), (x + w, y + w, 0), (x + w, y + w, h), (x + w, y, h)]), with: .color(f.opacity(o * 0.36)))
                ctx.fill(quad([(x, y, h), (x + w, y, h), (x + w, y + w, h), (x, y + w, h)]), with: .color(f.opacity(o)))
                // Floors.
                if h > 0.9 { var z = 0.45; while z < h - 0.2 { var l = Path(); l.addLines([Self.at(c, u, x, y + w, z), Self.at(c, u, x + w, y + w, z), Self.at(c, u, x + w, y, z)]); ctx.stroke(l, with: .color(PK.hex(0x07131f).opacity(0.55))); z += 0.45 } }
            }
            // The line to its name.
            guard names == .counts else { continue }
            let e = Self.corner(p), a = Self.at(c, u, e.x, e.y); var l = Path(); l.move(to: CGPoint(x: a.x + e.dx * 5, y: a.y + e.dy * 4)); l.addLine(to: CGPoint(x: a.x + e.dx * 16, y: a.y + e.dy * 16)); if e.dx != 0, !wide { l.addLine(to: CGPoint(x: a.x + e.dx * 16, y: a.y + 38)) }
            ctx.stroke(l, with: .color(col.opacity(0.8)))
        }
    }
    /// The outer corner of a plate, and which way its name lies.
    private static func corner(_ p: Plate) -> (x: Double, y: Double, dx: Double, dy: Double) { switch p.show { case .editor: (-6.2, -6.2, 0, -1); case .ai: (6.2, -6.2, 1, 0); case .brew: (-6.2, 6.2, -1, 0); default: (6.2, 6.2, 0, 1) } }

    /// Only the name, in the color of its plate, under or above it.
    private func plain(_ p: Plate, _ c: CGPoint, _ u: Double) -> some View {
        let e = Self.corner(p), a = Self.at(c, u, e.x, e.y), k = u / 24, x = c.x + (e.dx * 204) * k, y = e.dy < 0 ? a.y - 41 * k : e.dy > 0 ? a.y + 19 * k : c.y + 62 * k
        return Text(p.show == .ai ? "AI tools and skills" : p.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(p.show == .brew ? PK.hex(0xa9bac9) : PK.hex(p.color)).lineLimit(1).fixedSize().shadow(color: PK.hex(0x050c15), radius: 4).position(x: x, y: y + 8.5)
    }

    private func label(_ p: Plate, _ c: CGPoint, _ u: Double, _ size: CGSize) -> some View {
        let e = Self.corner(p), a = Self.at(c, u, e.x, e.y), low = e.dx != 0 && !wide
        // Beside its corner, or under it at the edge of a small window.
        let side: HorizontalAlignment = low ? e.dx < 0 ? .leading : .trailing : e.dx == 0 ? .center : e.dx > 0 ? .leading : .trailing, x = low ? e.dx < 0 ? 22 : size.width - 22 : a.x + e.dx * 22, y = low ? a.y + 44 : a.y + e.dy * 19, w: CGFloat = 200
        return VStack(alignment: side, spacing: 0) {
            Text("\(Text((counts[p.show] ?? 0).formatted()).fontWeight(.bold).foregroundStyle(AIStage.ink)) \(counts[p.show] == 1 && p.name.hasSuffix("s") ? String(p.name.dropLast()) : p.name)").font(.system(size: 12.5)).foregroundStyle(AIStage.ink2)
            if p.show == .brew, counts[.brew] ?? 0 > 0 { Text("No list covers these yet").font(.system(size: 12)).foregroundStyle(PK.hex(0x8ea2b7)) }
        }
        .lineLimit(1).fixedSize().frame(width: w, height: 40, alignment: Alignment(horizontal: side, vertical: low ? .top : e.dy < 0 ? .bottom : e.dy > 0 ? .top : .center))
        .offset(x: side == .leading ? x : side == .trailing ? x - w : x - w / 2, y: low || e.dy > 0 ? y : e.dy < 0 ? y - 40 : y - 20)
    }
}

// MARK: - One of them

struct AddOnPage: View {
    let id: String, story: AddOnStory
    @ObservedObject var watch: AddOnWatch
    let back: () -> Void, open: (String) -> Void
    @State private var copied: AddOnStory.Act?
    @State private var asksHow = false
    @State private var width: CGFloat = 860

    var body: some View {
        let d = story, wide = width > 700
        PKPage(d.title, d.subtitle, back: PKBack("Add-ons", back)) {
            if wide { HStack(alignment: .top, spacing: 16) { picture(.tall).frame(width: 330, height: 396); about } } else { picture(.wide).frame(height: 240); about }
            if let s = d.says { AddOnSays(says: s, tone: d.tone) }
            let left = !d.steps.isEmpty || !d.why.isEmpty, right = !d.keys.isEmpty || !d.tips.isEmpty
            if left || right {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: wide && left && right ? 2 : 1), alignment: .leading, spacing: 16) {
                    if !d.steps.isEmpty { PKSection(d.tone == .ok ? "What you can do" : "Do this now") { PKCard { ForEach(Array(d.steps.enumerated()), id: \.offset) { n, s in step(n, s, last: n == d.steps.count - 1) } } } }
                    if !d.keys.isEmpty { PKSection("Keys it could have read", note: "Pulse never looks inside", beside: true) { PKCard { ForEach(d.keys) { k in key(k, last: k.id == d.keys.last?.id) } } } }
                    if !d.why.isEmpty { PKSection(d.means) { tips(d.why) } }
                    if !d.tips.isEmpty { PKSection("What you can do") { tips(d.tips) } }
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private func picture(_ s: AppPlates.Size) -> AppPlates { AppPlates(path: story.path, name: story.title, tone: story.tone, plates: story.plates, pill: story.pill, size: s, glyph: story.glyph) }

    private var about: some View {
        let d = story
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(d.question).font(.system(size: 21, weight: .semibold)).kerning(-0.4).foregroundStyle(d.tone == .warm || d.tone == .bad ? d.tone.ink : PK.ink).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                Text(d.text).font(.system(size: 13.5)).lineSpacing(2).foregroundStyle(PK.ink2).fixedSize(horizontal: false, vertical: true)
                if !d.buttons.isEmpty {
                    PKFlow(insets: EdgeInsets(top: 8, leading: 0, bottom: 0, trailing: 0), spacing: 8) {
                        ForEach(d.buttons, id: \.label) { b in
                            Button(copied == b.act ? "Copied" : b.label) { act(b.act) }.buttonStyle(AlertButtonStyle(look: b.main ? .main : .plain)).popover(isPresented: b.act == .how ? $asksHow : .constant(false), arrowEdge: .bottom) { how }
                        }
                    }
                }
            }
            PKSection(d.head) { PKCard { ForEach(Array(d.lines.enumerated()), id: \.offset) { n, l in SureLine(line: l, last: n == d.lines.count - 1) } } }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// How to turn it off, in a few steps.
    private var how: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("How to turn it off").font(.system(size: 14, weight: .semibold)).foregroundStyle(PK.ink).accessibilityAddTraits(.isHeader)
            ForEach(Array(story.how.enumerated()), id: \.offset) { n, t in
                HStack(alignment: .firstTextBaseline, spacing: 9) { Text("\(n + 1)").font(.system(size: 13, weight: .bold)).foregroundStyle(PK.blue).frame(width: 12); Text(t).font(.system(size: 13)).lineSpacing(1.5).foregroundStyle(PK.ink).fixedSize(horizontal: false, vertical: true) }.accessibilityElement(children: .combine)
            }
        }
        .padding(16).frame(width: 320, alignment: .leading)
    }

    private func step(_ n: Int, _ s: AddOnStory.Step, last: Bool) -> some View {
        let tone: AroundTone = story.tone == .bad ? .bad : story.tone == .warm ? .warm : .say
        return PKRow(s.title, sub: s.text, last: last) { Circle().fill(tone.back).frame(width: 30, height: 30).overlay(Text("\(n + 1)").font(.system(size: 14, weight: .bold)).foregroundStyle(tone.ink)) } trail: { if let a = s.act { Button(s.label) { act(a) }.buttonStyle(.pk) } }
    }

    private func key(_ k: AddOnStory.Key, last: Bool) -> some View {
        PKRow(k.title, sub: k.text, last: last) {
            Button { watch.changed(String(id.dropFirst(4)), k.id, !k.done) } label: {
                ZStack { if k.done { Circle().fill(PK.sel); Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(PK.onSel) } else { Circle().strokeBorder(PK.ink3, lineWidth: 1.5) } }.frame(width: 22, height: 22).frame(width: 30, height: 30).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel("\(k.title) changed").accessibilityAddTraits(k.done ? .isSelected : [])
        } trail: { Button(k.label) { act(k.act) }.buttonStyle(.pk).accessibilityLabel("\(k.label), \(k.title)") }
    }

    private func tips(_ all: [AddOnStory.Tip]) -> some View {
        PKCard {
            ForEach(Array(all.enumerated()), id: \.offset) { n, t in
                PKRow(t.title, sub: t.text, last: n == all.count - 1) { AppTile(icon: t.icon, tone: t.tone) } trail: {
                    if let a = t.act, !t.label.isEmpty { Button(copied == a ? "Copied" : t.label) { act(a) }.buttonStyle(.pk).popover(isPresented: a == .how ? $asksHow : .constant(false), arrowEdge: .bottom) { how } }
                }
            }
        }
    }

    private func act(_ a: AddOnStory.Act) {
        let key = String(id.drop { $0 != ":" }.dropFirst())
        switch a {
        case .finder(let paths): let real = paths.filter { !$0.isEmpty && FileManager.default.fileExists(atPath: $0) }; if !real.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(real.map { URL(fileURLWithPath: $0) }) }
        case .web(let u): if u.scheme == "https" { NSWorkspace.shared.open(u) }
        case .copy(let t): NSPasteboard.general.clearContents(); NSPasteboard.general.setString(t, forType: .string); copied = a
        case .fine(let what): watch.fine(key, what, true)
        case .undo(let what): watch.fine(key, what, false)
        case .how: asksHow = true
        case .done: watch.done(key)
        case .again(let c): watch.done(c, false)
        case .changed: story.keys.forEach { watch.changed(key, $0.id, true) }
        case .open(let other): open(other)
        }
    }
}
