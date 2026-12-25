import AIModel
import AppKit
import SwiftUI

/// Network activity: every app's use of the network, now and before.
struct NetPage: View {
    let s: PulseServices
    @EnvironmentObject private var router: PulseRouter
    var body: some View {
        Group {
            if let p = router.inspect { InspectorPage(s: s, start: p, network: true).id(p.pid) }
            else if let k = router.net.app { NetAppPage(s: s, net: s.net, app: k).id(k) }
            else if let n = router.net.place { NetPlacePage(s: s, net: s.net, name: n).id(n) }
            else { NetTabs(s: s, net: s.net) }
        }
        .onAppear { s.net.pageOpened() }.onDisappear { s.net.pageClosed() }
    }
}

/// Follows a click: to an app, a place, or the same thing in another view.
@MainActor struct NetOpener {
    let net: NetMonitor, router: PulseRouter
    func app(_ k: String) {
        // One app with a window has a page of its own. Tools with many copies
        // running, and parts of macOS, get one page for all of them together.
        if k.hasSuffix(".app"), let pid = net.running[k], let p = Self.process(pid, net.book.apps[k]) { router.open(.activity) { $0.inspect = p } } else {
            let name = net.book.name(k); router.open(.activity) { $0.net.app = k; $0.net.appName = name }
        }
    }
    static func process(_ pid: pid_t, _ a: NetApp?) -> ProcInfo? {
        let path = ProcessPath.resolveForDisplay(pid: Int(pid), fallback: a?.path ?? ""); guard !path.isEmpty else { return nil }
        return ProcInfo(pid: Int(pid), name: a?.name ?? (path as NSString).lastPathComponent, path: path, cpuPercent: 0, memoryBytes: 0)
    }
    func place(_ n: String) { router.open(.activity) { $0.net.place = n } }
    func map(app: String? = nil, place: String? = nil, moment: NetMoment? = nil) { router.open(.activity) { $0.net.tab = .map; $0.net.only = app; $0.net.spot = place; $0.net.moment = moment } }
    func live(_ m: NetMoment?) { router.open(.activity) { $0.net.tab = .live; $0.net.moment = m } }
    func go(_ g: NetGo) {
        switch g { case .app(let k): app(k); case .place(let n): place(n); case .mapApp(let k): map(app: k); case .mapPlace(let n): map(place: n); case .tab(let t): router.net.tab = t; case .quit: break }
    }
}

struct NetTabs: View {
    let s: PulseServices; @ObservedObject var net: NetMonitor
    @EnvironmentObject private var router: PulseRouter
    @State private var query = ""
    @State private var way: NetWay?
    @State private var width: CGFloat = 902

    var body: some View {
        switch router.net.tab {
        case .live: NetLivePage(net: net, pins: s.pins, tabs: tabs)
        case .map: NetMapPage(s: s, net: net, settings: s.settings, tabs: tabs)
        case .history: NetHistoryPage(s: s, net: net, tabs: tabs)
        case .apps: NetAppsPage(net: net, tabs: tabs)
        }
    }
    private var tabs: PKBar<NetTab> {
        PKBar("Network activity", [.init(id: .live, title: "Live", icon: "flow", sub: "Right now"), .init(id: .map, title: "Map", icon: "globe", sub: "Where it goes"), .init(id: .history, title: "History", icon: "clock", sub: "Any hour"), .init(id: .apps, title: "Apps", icon: "checkmark.square", sub: "Every app")],
              selection: Binding { router.net.tab } set: { router.net = NetWhere(tab: $0) })
    }
}

/// A pull-down in the row of controls.
struct NetPickMenu<T: Hashable>: View {
    let label: String, items: [(T, String)]; @Binding var selection: T
    init(_ label: String, _ items: [(T, String)], selection: Binding<T>) { self.label = label; self.items = items; _selection = selection }
    var body: some View {
        Menu { ForEach(items, id: \.0) { v, t in Button { selection = v } label: { if v == selection { Label(t, systemImage: "checkmark") } else { Text(t) } } } } label: {
            HStack(spacing: 8) { Text(items.first { $0.0 == selection }?.1 ?? label).font(.system(size: 13, weight: .semibold)).foregroundStyle(PK.ink).lineLimit(1).fixedSize(); PKIcon("chevron.down", size: 9.5).foregroundStyle(PK.blue) }
                .padding(.leading, 14).padding(.trailing, 12).frame(height: 34).background(PK.btn, in: Capsule(style: .circular)).overlay(Capsule(style: .circular).strokeBorder(PK.edge)).contentShape(Capsule(style: .circular))
        }
        .menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain).fixedSize().accessibilityLabel(label).accessibilityValue(items.first { $0.0 == selection }?.1 ?? "")
    }
}

// MARK: - Live

struct NetLivePage: View {
    @ObservedObject var net: NetMonitor; let pins: PinCenter, tabs: PKBar<NetTab>
    @EnvironmentObject private var router: PulseRouter
    @State private var query = ""
    @State private var way: NetWay?
    @State private var picked: NetPick?
    /// A minute of the past hour. nil is now.
    @State private var minute: Int?
    @State private var held: [NetUse]?
    @State private var width: CGFloat = 902
    @State private var order = NetOrder()
    @State private var quitting: String?

    private enum Look { case looking, blind(Date?), quiet, normal }

    var body: some View {
        let live = net.live ?? NetLive(), m = router.net.moment, now = filtered(m != nil ? held ?? [] : live.now(minute)), around = filtered(m != nil ? held ?? [] : live.past(60)), busy = m != nil ? now : filtered(minute.map { live.now($0) } ?? live.past(2))
        let odd = Set(busy.map(\.app).filter { net.odd(app: $0) != nil }), oddPlaces = Set(odd.compactMap { net.odd(app: $0).map { net.book.place($0.remote).name } }), look = look(busy, m), flow = NetFlow.make(now: now, around: around, busy: busy, book: net.book, odd: odd, oddPlaces: oddPlaces, order: order, width: width)
        PKPage("Network activity", subtitle(busy, odd, look), flush: true, tabs: tabs) {
            PKSearch(tool: "App, place or address", text: $query)
            NetPickMenu("Ways out", [(NetWay?.none, "All ways out")] + ways(live).map { (Optional($0), $0.name) }, selection: $way)
            PinButton(kind: .network, pins: pins, height: 34)
        } content: {
            ScrollView {
                VStack(spacing: 0) {
                    NetStage(flow: shown(flow, look), book: net.book, picked: $picked, moving: !busy.isEmpty, hold: minute == nil && m == nil ? NetMotion.hold : 0) { p in
                        NetLivePop(pick: p, net: net, flow: flow, now: now, around: around, isNow: minute == nil && m == nil, close: { picked = nil }) { g in if case .quit(let k) = g { quitting = k } else { picked = nil; NetOpener(net: net, router: router).go(g) } }
                    } over: { over(look) }
                    .zIndex(1)
                    switch look { case .normal: NetStrip(live: live, minute: $minute, moment: m, odd: odd, now: net.now) { router.net.moment = nil; held = nil }; default: EmptyView() }
                    if case .normal = look { NetWorth(net: net, odd: odd).padding(.horizontal, 22).padding(.top, 16).padding(.bottom, 24) }
                }
            }
            .keepsScroll()
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        }
        .kept("net.query", $query).kept("net.way", $way).kept("net.minute", $minute).kept("net.picked", $picked)
        .task(id: m) { guard let m, let k = net.keeper else { held = nil; return }; let t = net.now, secs = UInt64(max(1, m.to.timeIntervalSince(m.from))); held = await k.ask { try $0.uses(from: m.from, to: m.to, now: t).map { var u = $0; u.bytes = Bytes(rx: u.bytes.rx / secs, tx: u.bytes.tx / secs); return u } } ?? [] }
        .confirmationDialog("Quit \(quitting.map(net.book.name) ?? "")?", isPresented: Binding { quitting != nil } set: { if !$0 { quitting = nil } }) {
            Button("Quit", role: .destructive) { if let k = quitting, let pid = net.running[k] { NetQuit.end(pid) }; quitting = nil; picked = nil }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Unsaved changes in it may be lost.") }
    }

    private func look(_ busy: [NetUse], _ m: NetMoment?) -> Look {
        if m != nil { return .normal }
        switch net.feed { case .starting: return .looking; case .failed(let at): return .blind(at); case .ok: break }
        guard let l = net.live else { return .looking }
        if l.minutes.allSatisfy(\.isEmpty), net.now.timeIntervalSince(l.started) < 6 { return .looking }
        return busy.isEmpty && minute == nil && query.isEmpty && way == nil ? .quiet : .normal
    }
    private func shown(_ f: NetFlow, _ l: Look) -> NetFlow {
        switch l { case .normal: return f; case .quiet: return NetFlow.idle(Set((net.live ?? NetLive()).ways.values), width: f.size.width); default: return NetFlow(size: f.size) }
    }

    private func filtered(_ u: [NetUse]) -> [NetUse] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return u.filter { (way == nil || $0.way == way) && (q.isEmpty || NetFacts.matches(q, $0, net.book)) }
    }
    private func ways(_ l: NetLive) -> [NetWay] { Array(Set(l.past(60).map(\.way))).sorted { ($0.kind.rawValue, $0.name) < ($1.kind.rawValue, $1.name) } }

    private func subtitle(_ busy: [NetUse], _ odd: Set<String>, _ l: Look) -> String {
        switch l {
        case .looking: return "Finding out who is talking"
        case .blind: return "Connections are unknown right now"
        case .quiet: return "No app is using the internet right now"
        case .normal: break
        }
        if minute == nil, router.net.moment == nil, let k = odd.sorted().first { return "\(net.book.name(k)) is sending a lot to a new server" }
        let a = Set(busy.map(\.app)).count, p = Set(busy.map { net.book.place($0.remote).name }).count, then = minute != nil || router.net.moment != nil, look = net.book.events.filter { $0.needsLook && net.now.timeIntervalSince($0.at) < 86400 }
        return "\(NetText.count(a, "app", "apps")) \(then ? a == 1 ? "was" : "were" : a == 1 ? "is" : "are") talking to \(NetText.count(p, "place", "places"))." + (look.isEmpty ? "" : " \(NetText.count(look.count, "thing", "things")) to review\(look.allSatisfy { NetFacts.lastNight($0.at, now: net.now) } ? " from last night" : "").")
    }

    @ViewBuilder private func over(_ l: Look) -> some View {
        switch l {
        case .normal: EmptyView()
        case .looking: bones; NetOver(icon: "flow", title: "Finding out who is talking", text: "This takes a few seconds.") { EmptyView() }
        case .quiet: NetOver(icon: "checkmark", title: "All quiet", text: "No app is using the internet. The moment one does, it shows up here.") { PKTool("See the past 24 hours", "chevron.right") { router.net = NetWhere(tab: .history) } }
        case .blind(let at): bones; NetOver(icon: "icloud.slash", title: "Pulse can’t read connections right now", text: "This does not mean nothing is happening." + (at.map { " Last read at \(NetText.clock($0)). History has a gap from then on." } ?? ""), warn: true) { PKTool("Try again", "chevron.right", .main) { net.tryAgain() } }
        }
    }
    private var bones: some View {
        let x = NetFlow.across(width)
        return ForEach(0..<9, id: \.self) { i in let y = 72 + CGFloat(i) * 56 + (i == 8 ? 20 : 0), o = max(0.2, 1 - Double(i) * 0.1); ForEach([x.left, x.right], id: \.self) { RoundedRectangle(cornerRadius: 13).fill(AIStage.panel).frame(width: x.card, height: 48).opacity(o).offset(x: $0, y: y) } }.accessibilityHidden(true)
    }
}

enum NetQuit { @MainActor static func end(_ pid: pid_t) { if NSRunningApplication(processIdentifier: pid)?.terminate() != true { kill(pid, SIGTERM) } } }

/// A message in the middle of a dark view.
struct NetOver<B: View>: View {
    let icon: String, title: String, text: String; var warn = false
    @ViewBuilder var buttons: B
    var body: some View {
        let c = warn ? AIStage.amber : AIStage.edge
        VStack(spacing: 0) {
            PKIcon(icon, size: 21).foregroundStyle(c).frame(width: 44, height: 44).background(warn ? PK.hex(0x3a281d) : PK.hex(0x123b43), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            Text(title).font(.system(size: 18, weight: .semibold)).padding(.top, 10).accessibilityAddTraits(.isHeader)
            Text(text).font(.system(size: 13)).lineSpacing(2).foregroundStyle(AIStage.ink2).padding(.top, 5).fixedSize(horizontal: false, vertical: true)
            if B.self != EmptyView.self { HStack(spacing: 8) { buttons }.padding(.top, 15).environment(\.colorScheme, .dark) }
        }
        .multilineTextAlignment(.center).foregroundStyle(AIStage.ink).padding(EdgeInsets(top: 22, leading: 24, bottom: 24, trailing: 24)).frame(width: 400)
        .background(PK.hex(0x0b1d2b), in: RoundedRectangle(cornerRadius: 20, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(c))
        .compositingGroup().shadow(color: .black.opacity(0.6), radius: 28, y: 18).shadow(color: c.opacity(0.25), radius: 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity).offset(y: -24)
    }
}

/// The past hour by minute. Drag along it to see any minute again.
struct NetStrip: View {
    let live: NetLive; @Binding var minute: Int?; let moment: NetMoment?; var odd: Set<String> = []; let now: Date; let back: () -> Void
    private typealias S = AIStage

    var body: some View {
        let t = minute ?? 59
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(moment.map { NetText.when($0.from, now: now, alwaysTime: true) } ?? (minute == nil ? "Live" : NetText.count(59 - t, "min ago", "min ago"))).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(PK.hex(0x062321)).padding(.horizontal, 11).frame(height: 24).background(S.edge, in: Capsule())
                if moment != nil || minute != nil { Button { minute = nil; back() } label: { Text("Back to live").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(S.edge).contentShape(Rectangle()) }.buttonStyle(.plain) }
                Text(moment == nil ? "Drag to replay the past hour. Older hours are in History." : "From History. The bars are the past hour.").font(.system(size: 12.5)).foregroundStyle(S.ink2).lineLimit(1)
                Spacer(minLength: 0)
                (Text("↓").foregroundStyle(S.down) + Text(" In \u{2002} ") + Text("↑").foregroundStyle(S.up) + Text(" Out")).font(.system(size: 12.5)).foregroundStyle(S.ink2).fixedSize()
            }
            .padding(.bottom, 7)
            GeometryReader { g in
                let w = g.size.width / 60
                Canvas { c, s in bars(&c, s) }
                    .overlay(alignment: .topLeading) { if moment == nil { RoundedRectangle(cornerRadius: 1).fill(S.edge).frame(width: 2, height: 64).shadow(color: S.edge, radius: 6).offset(x: (CGFloat(t) + 0.5) * w - 1, y: -3) } }
                    .contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0).onChanged { v in let i = max(0, min(59, Int(v.location.x / w))); if moment != nil { back() }; let n = i == 59 ? nil : i; if n != minute { minute = n } })
            }
            .frame(height: 58)
            .accessibilityElement().accessibilityLabel("Minute of the past hour").accessibilityValue(minute == nil ? "Now" : "\(59 - t) minutes ago")
            .accessibilityAdjustableAction { d in let n = max(0, min(59, t + (d == .increment ? 1 : -1))); minute = n == 59 ? nil : n }
            HStack { Text("1 hour ago"); Spacer(); Text("30 min ago"); Spacer(); Text("Now") }.font(.system(size: 11.5)).foregroundStyle(S.ink3).padding(.top, 5)
        }
        .padding(EdgeInsets(top: 10, leading: 22, bottom: 14, trailing: 22)).background(S.mac).overlay(alignment: .top) { S.line.frame(height: 1) }
    }

    private func bars(_ c: inout GraphicsContext, _ s: CGSize) {
        let all = live.minutes.map { m in m.reduce(into: (rx: UInt64(0), tx: UInt64(0), odd: false)) { r, x in if live.way(x.key).kind != .local { r.rx += x.value.rx; r.tx += x.value.tx; if odd.contains(x.key.app), x.value.tx > 5_000_000 { r.odd = true } } } }
        let top = max(1, Double(all.map { max($0.rx, $0.tx) }.max() ?? 1)), w = s.width / 60
        c.fill(Path(CGRect(x: 0, y: 34.5, width: s.width, height: 1)), with: .color(S.line))
        for (i, m) in all.enumerated() {
            let a = CGFloat(sqrt(Double(m.rx) / top)) * 30, b = CGFloat(sqrt(Double(m.tx) / top)) * 20, x = CGFloat(i) * w + 1
            if a > 0.4 { c.fill(Path(roundedRect: CGRect(x: x, y: 34 - a, width: w - 2, height: a), cornerRadius: min(2, a / 2)), with: .color(S.down.opacity(0.85))) }
            if b > 0.4 { c.fill(Path(roundedRect: CGRect(x: x, y: 36, width: w - 2, height: b), cornerRadius: min(2, b / 2)), with: .color((m.odd ? S.amber : S.up).opacity(0.85))) }
        }
    }
}
extension AIStage { static let ink3 = PK.hex(0x8fa6bd) }

// MARK: - What stood out

/// The things out of the ordinary, newest first, each with a way in.
struct NetWorth: View {
    @ObservedObject var net: NetMonitor; var title = "Worth a look", days = 1.0, note = "Past 24 hours", odd: Set<String> = []
    @EnvironmentObject private var router: PulseRouter
    var body: some View {
        let all = NetFacts.stoodOut(net.book, now: net.now, days: days)
        PKSection(title, note: note) {
            PKCard {
                if all.isEmpty { PKRow("Nothing stood out", sub: "Pulse points out large amounts sent to unknown servers, much more traffic than usual, and new places.", last: true) { EmptyView() } }
                ForEach(all) { e in
                    let l = NetFacts.line(e, net.book, now: net.now, days: days, active: odd.contains(e.app)), a = net.book.apps[e.app]
                    Button { NetOpener(net: net, router: router).app(e.app) } label: {
                        HStack(spacing: 11) {
                            NetIcon(app: a, name: net.book.name(e.app), size: 28, odd: e.needsLook)
                            VStack(alignment: .leading, spacing: 1) { Text(verbatim: l.title).fontWeight(.semibold); Text(verbatim: l.sub).font(.system(size: 12)).foregroundStyle(PK.ink2) }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                            Text(l.when).font(.system(size: 12.5)).foregroundStyle(PK.ink2); PKPill(l.tag, l.tone); PKIcon("chevron.right", size: 10).foregroundStyle(PK.ink3)
                        }
                        .foregroundStyle(PK.ink).padding(.horizontal, 14).padding(.vertical, 9)
                        .overlay(alignment: .bottom) { if e.id != all.last?.id { PK.line.frame(height: 1) } }
                    }
                    .buttonStyle(PKRowButtonStyle()).accessibilityElement(children: .combine)
                }
            }
        }
    }
}
extension NetFacts {
    static func stoodOut(_ b: NetBook, now: Date, days: Double, most: Int = 8) -> [NetEvent] {
        Array(b.events.filter { now.timeIntervalSince($0.at) < days * 86400 }.sorted { a, b in a.needsLook != b.needsLook ? a.needsLook : days < 2 && a.kind != b.kind ? a.kind.rawValue < b.kind.rawValue : a.at > b.at }.prefix(most))
    }
    /// "Dec 12", in the order the Mac's region uses.
    static func day(_ d: Date) -> String { d.formatted(.dateTime.day().month(.abbreviated)) }
    /// Between the evening before and this morning.
    static func lastNight(_ d: Date, now: Date) -> Bool { let day = Calendar.current.startOfDay(for: now); return d > day.addingTimeInterval(-3 * 3600) && d < day.addingTimeInterval(6 * 3600) && now > day.addingTimeInterval(6 * 3600) }
    static func line(_ e: NetEvent, _ b: NetBook, now: Date, days: Double = 1, active: Bool = false) -> (title: String, sub: String, when: String, tag: String, tone: PKTone) {
        let app = b.name(e.app), p = b.place(e.remote), city = p.city.map { " in \($0)" } ?? "", when = active ? "Now" : days > 1 && Calendar.current.isDate(e.at, inSameDayAs: now) ? "Today" : now.timeIntervalSince(e.at) < 86400 ? NetText.clock(e.at) : day(e.at)
        let known = e.done ? ("Not a problem", PKTone.ok) : ("Known place", PKTone.ok), what = p.name == e.remote ? e.remote : p.name
        switch e.kind {
        case .newServer:
            let tag = e.needsLook ? ("Review", PKTone.watch) : e.done ? known : ("New place", .neutral)
            return active && e.needsLook ? ("\(app) is sending a lot to a new server", "\(size(e.bytes)) so far, to \(what)\(city). No other app here has used it.", when, tag.0, tag.1) : ("\(app) sent \(size(e.bytes)) to a new server", "\(what)\(city). No other app here has used it.", when, tag.0, tag.1)
        case .moreThanUsual:
            let tag = e.needsLook ? ("Review", PKTone.watch) : known
            return ("\(app) sent \(Int(e.times.rounded())) times its usual amount", "\(size(e.bytes)) to \(e.place), in \(e.minutes < 90 ? NetText.count(e.minutes, "minute", "minutes") : AIFacts.span(Double(e.minutes) * 60))", when, tag.0, tag.1)
        case .newPlace: let w = whereIs(p); return ("\(app) used \(e.place) for the first time", [p.host, w.isEmpty ? nil : w].compactMap { $0 }.first ?? e.remote, when, "New place", .neutral)
        }
    }
    static func matches(_ q: String, _ u: NetUse, _ b: NetBook) -> Bool {
        let p = b.place(u.remote); return [b.name(u.app), p.name, p.city, p.country, p.org, p.host, u.remote].contains { $0?.localizedCaseInsensitiveContains(q) == true }
    }
}
