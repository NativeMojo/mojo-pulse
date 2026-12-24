import AIModel
import AppKit
import SwiftUI

// MARK: - Pieces

/// The numbers at the top of an app's or a place's page.
struct NetTiles: View {
    let items: [NetTile]; var rate: Text?, width: CGFloat = 858
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: width < 640 && items.count > 3 ? 2 : items.count), spacing: 12) {
            ForEach(items) { t in
                VStack(alignment: .leading, spacing: 0) {
                    Text(t.label).font(.system(size: 12)).foregroundStyle(PK.ink2).frame(height: 18)
                    Group { if t.value.isEmpty, let rate { rate.font(.system(size: 16, weight: .bold)).kerning(-0.4) } else { Text(verbatim: t.value).font(.system(size: 19, weight: .bold)).kerning(-0.3) } }.monospacedDigit().minimumScaleFactor(0.7).frame(height: 26)
                    if items.contains(where: { !$0.sub.isEmpty }) { Text(verbatim: t.sub.isEmpty ? " " : t.sub).font(.system(size: 12)).foregroundStyle(t.warn ? PK.amberInk : PK.ink2).frame(height: 17) }
                }
                .lineLimit(1).padding(EdgeInsets(top: 12, leading: 15, bottom: 13, trailing: 15)).frame(maxWidth: .infinity, alignment: .leading).haloSurface().accessibilityElement(children: .combine)
            }
        }
    }
}

/// In above the line and out below it, on the same scale.
struct NetUseChart: View {
    let bars: NetUseBars; var label = ""
    /// Room on the right for the words on the lines.
    private var gutter: CGFloat { max(84, ([bars.top / 2, bars.top].map { ("\(NetFacts.round($0)) \(bars.unit)" as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11.5)]).width }.max() ?? 0) + 8) }
    var body: some View {
        let top = bars.top, k = 118 / top, empty = bars.ins.allSatisfy { $0 == 0 } && bars.outs.allSatisfy { $0 == 0 }
        let up = max(Double(bars.ins.max() ?? 0) * k, Double(bars.usual?.rx ?? 0) * k, 22) + 8, dn = max(Double(bars.outs.max() ?? 0) * k, Double(bars.usual?.tx ?? 0) * k, 10) + 8
        Canvas { c, s in
            let gutter = gutter, W = s.width, w = (W - gutter) / CGFloat(max(1, bars.ins.count)), bar = min(w - 2, 24), mid = CGFloat(up)
            if let u = bars.usual { c.fill(Path(CGRect(x: 0, y: mid - Double(u.rx) * k, width: W, height: Double(u.total) * k)), with: .color(PK.blue.opacity(0.1))) }
            let inside = (bars.ins.max() ?? 0) >= (bars.outs.max() ?? 0)
            if !empty { for v in [top / 2, top] where v * k <= (inside ? up : dn) {
                let y = inside ? mid - v * k : mid + v * k; c.fill(Path(CGRect(x: 0, y: y - 0.5, width: W, height: 1)), with: .color(PK.line))
                c.draw(Text(verbatim: "\(NetFacts.round(v)) \(bars.unit)").font(.system(size: 11.5)).foregroundStyle(PK.ink3), at: CGPoint(x: W, y: y - 2), anchor: .bottomTrailing)
            } }
            for i in bars.ins.indices {
                let x = CGFloat(i) * w + (w - bar) / 2, a = CGFloat(Double(bars.ins[i]) * k), b = CGFloat(Double(bars.outs[i]) * k)
                func box(_ y: CGFloat, _ h: CGFloat, _ color: Color) { c.fill(Path(roundedRect: CGRect(x: x, y: y, width: bar, height: h), cornerRadius: min(4, bar / 3, h / 2)), with: .color(color)) }
                if a > 0 { let h = max(a, 1.5); box(mid - 1 - h, h, PK.down) }; if b > 0 { box(mid + 1, max(b, 1.5), bars.odd.contains(i) ? PK.amber : PK.up) }
            }
            c.fill(Path(CGRect(x: 0, y: mid - 0.5, width: W, height: 1)), with: .color(PK.edge))
            if empty { c.draw(Text("Nothing in this time").font(.system(size: 12.5)).foregroundStyle(PK.ink2), at: CGPoint(x: (W - gutter) / 2, y: mid - 14)) }
            for t in bars.ticks {
                let words = c.resolve(Text(verbatim: t.text).font(.system(size: 11.5)).foregroundStyle(PK.ink3)), half = words.measure(in: CGSize(width: 200, height: 20)).width / 2
                c.draw(words, at: CGPoint(x: max(half, min(W - gutter - half, (CGFloat(t.at) + 0.5) * w)), y: s.height - 1), anchor: .bottom)
            }
        }
        .frame(height: up + dn + 22).accessibilityElement().accessibilityLabel(label).accessibilityValue("\(NetFacts.size(bars.ins.reduce(0, +))) in, \(NetFacts.size(bars.outs.reduce(0, +))) out")
    }
}

/// A row in a table that leads somewhere.
struct NetLink<R: View>: View { let action: () -> Void; @ViewBuilder var row: R
    var body: some View { Button(action: action) { row }.buttonStyle(PKRowButtonStyle()).accessibilityElement(children: .combine) } }

// MARK: - An app's network use

/// Everything one app did on the network, now and before. It is the Network tab
/// of a running program, and the page of one that is not running.
struct NetAppUse: View {
    let s: PulseServices; @ObservedObject var net: NetMonitor; let app: String
    /// One part of an app: only its own connections. History is the whole app's.
    var part: Set<pid_t>?, waits = ""
    @EnvironmentObject private var router: PulseRouter
    @State private var data: NetAppHistory?
    @State private var file: NetAppFile?
    @State private var range: NetSpan.Length?
    @State private var allPlaces = false
    @State private var allOpen = false
    @State private var width: CGFloat = 858

    private var known: NetApp? { net.book.apps[app] }
    private var go: NetOpener { NetOpener(net: net, router: router) }
    static func event(_ net: NetMonitor, _ app: String) -> NetEvent? { let mine = net.book.events.filter { $0.app == app }; return mine.first(where: \.needsLook) ?? mine.first { net.now.timeIntervalSince($0.at) < 86400 } }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let part { onePart(part) } else if let data { whole(data) } else { Color.clear.frame(height: 400) }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .kept("net.app.range", $range)
        .task(id: "\(app)\(net.version)") { await read() }
        .task(id: app) { let p = known?.path ?? ""; file = await net.file(p) }
        .onAppear { net.pageOpened() }.onDisappear { net.pageClosed() }
    }
    private func read() async {
        let k = app, now = net.now, at = Self.event(net, app)?.at
        let r = await net.keeper?.ask { s in NetAppHistory(hours: try s.hours(app: k, now: now), uses: try s.uses(from: NetSpan.days(30, now: now)[0], to: now, app: k, now: now), vpn: try at.map { try s.usedVPN(around: $0) } ?? false) }
        data = r ?? data ?? NetAppHistory()
    }

    @ViewBuilder private func whole(_ d: NetAppHistory) -> some View {
        let e = Self.event(net, app), on = net.running[app] != nil, now = net.now, answer = NetAppFacts.answer(known, d, net.book, now: now, event: e), live = (net.live?.now() ?? []).filter { $0.app == app }, open = connections(nil)
        PKBanner(answer.tone, answer.icon, answer.title, answer.text) { if answer.check, let p = known?.path, p.hasPrefix("/") { PKTool("Check this app", "chevron.right", .main) { check(p) } } }
        NetTiles(items: NetAppFacts.tiles(known, d, net.book, now: now, running: on, open: open.count, event: e), rate: NetRate.both(NetFacts.total(live), stage: false), width: width)
        usage(d, e, now)
        if let e, e.needsLook, case let steps = NetAppFacts.story(known, d, event: e, running: on, now: now), !steps.isEmpty { story(steps, now) }
        places(d, answer.check, Set(live.map(\.remote)), now)
        if on { openTable(open, now) } else { about }
        if !waits.isEmpty { Text(waits).font(.system(size: 12)).foregroundStyle(PK.ink2).padding(.horizontal, 2) }
    }

    private func check(_ path: String) { router.open(.appCheck) { $0.checkURL = URL(fileURLWithPath: NetFacts.file(path)) } }

    // MARK: Use over time

    private func usage(_ d: NetAppHistory, _ e: NetEvent?, _ now: Date) -> some View {
        let young = (net.book.since ?? now).timeIntervalSince(now) > -2 * 86400, r = range ?? (e?.needsLook == true && now.timeIntervalSince(e!.at) < 86400 || young ? .day : .month)
        let minutes: [Bytes] = r != .hour ? [] : (net.live?.minutes ?? []).map { m in m.reduce(into: Bytes()) { if $1.key.app == app, d.localOnly || net.live?.way($1.key).kind != .local { $0.add($1.value) } } }
        let bars = NetUseBars.make(r, d.counted, minutes: minutes, app: known?.first, since: net.book.since, event: e, now: now)
        return PKSection("Use over time") {
            PKCard { VStack(alignment: .leading, spacing: 0) {
                PKFlow(spacing: 16, lines: 8) {
                    PKSegmented([(NetSpan.Length.hour, "Past hour"), (.day, "24 hours"), (.week, "7 days"), (.month, "30 days")], selection: Binding { r } set: { range = $0 }, tool: true)
                    HStack(spacing: 14) { key(PK.down, "In"); key(bars.odd.isEmpty ? PK.up : PK.amber, "Out"); if bars.usual != nil { key(PK.blue.opacity(0.2), bars.note) } else if !bars.note.isEmpty { Text(bars.note) } }.font(.system(size: 12)).foregroundStyle(PK.ink2)
                }
                .padding(.bottom, 14)
                NetUseChart(bars: bars, label: "Data in and out \(bars.unit)")
            }.padding(EdgeInsets(top: 13, leading: 16, bottom: 11, trailing: 16)) }
        }
    }
    private func key(_ c: Color, _ t: String) -> some View { HStack(spacing: 6) { RoundedRectangle(cornerRadius: 3).fill(c).frame(width: 9, height: 9); Text(t).lineLimit(1).fixedSize() } }

    private func story(_ steps: [NetAppFacts.Step], _ now: Date) -> some View {
        PKSection("What it did") {
            PKCard {
                ForEach(steps) { x in
                    HStack(alignment: .top, spacing: 14) {
                        Text(NetAppFacts.time(x.at, now: now)).foregroundStyle(PK.ink2).monospacedDigit().frame(width: 66, alignment: .leading)
                        Circle().fill(x.odd ? PK.amber : PK.edge).frame(width: 9, height: 9).padding(.top, 4)
                        VStack(alignment: .leading, spacing: 1) { Text(x.title).fontWeight(.semibold); Text(verbatim: x.sub).font(.system(size: 12.5)).foregroundStyle(PK.ink2).fixedSize(horizontal: false, vertical: true) }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 11).overlay(alignment: .bottom) { if x.id != steps.last?.id { PK.line.frame(height: 1) } }.accessibilityElement(children: .combine)
                }
            }
        }
    }

    // MARK: Places

    @ViewBuilder private func places(_ d: NetAppHistory, _ check: Bool, _ live: Set<String>, _ now: Date) -> some View {
        let all = NetAppFacts.partners(d.uses) { net.book.place($0.remote).name }, most = 5, shown = allPlaces ? all : Array(all.prefix(most)), more = all.count - most, wide = width >= 700
        let old = max(known?.first ?? .distantPast, net.book.since ?? .distantPast) < now.addingTimeInterval(-7 * 86400)
        let cols = check && wide ? [PKColumn("Place", 22), PKColumn("Where", 22), PKColumn("In", 10, .trailing), PKColumn("Out", 10, .trailing), PKColumn("First seen", 18), PKColumn("Reputation", 18)]
            : check ? [PKColumn("Place", 24), PKColumn("In", 13, .trailing), PKColumn("Out", 14, .trailing), PKColumn("First seen", 24), PKColumn("Reputation", 25)]
            : wide ? [PKColumn("Place", 19), PKColumn("Where", 20), PKColumn("In", 10, .trailing), PKColumn("Out", 10, .trailing), PKColumn("First seen", 15), PKColumn("Last seen", 13), PKColumn("Way out", 13)]
            : [PKColumn("Place", 27), PKColumn("In", 14, .trailing), PKColumn("Out", 14, .trailing), PKColumn("First seen", 22), PKColumn("Last seen", 23)]
        if !all.isEmpty {
            PKSection("Places", note: more > 0 ? allPlaces ? "Show fewer" : "Past 30 days. \(more) more" : "Past 30 days", link: more > 0 ? { allPlaces.toggle() } : nil) {
                PKTable(cols) {
                    ForEach(shown) { p in
                        let q = net.book.place(p.remote), ip = p.id == p.remote, new = old && p.first.map { now.timeIntervalSince($0) < 7 * 86400 } == true
                        NetLink { go.place(p.id) } row: {
                            PKCells(cols, last: p.id == shown.last?.id) {
                                HStack(spacing: 6) { Text(verbatim: p.id).font(ip ? .system(size: 12.5, design: .monospaced) : .system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle); if new, !check { PKPill("New", .neutral) } }
                                if wide { Text(verbatim: NetFacts.whereIs(q)).lineLimit(1) }
                                Text(NetFacts.amount(p.bytes.rx)).foregroundStyle(PK.ink2); Text(NetFacts.amount(p.bytes.tx)).foregroundStyle(PK.ink2); Text(NetFacts.since(p.first, now: now)).foregroundStyle(PK.ink2).lineLimit(1)
                                if check { NetAppFacts.repute(q) } else { Text(NetAppFacts.seen(p.last, now: now, live: !live.isDisjoint(with: p.remotes))).foregroundStyle(PK.ink2).lineLimit(1); if wide { Text(verbatim: NetAppFacts.wayOut(p.ways)).foregroundStyle(PK.ink2).lineLimit(1) } }
                            }
                            .foregroundStyle(PK.ink)
                        }
                    }
                }
            }
        }
    }

    // MARK: Open connections

    private func connections(_ part: Set<pid_t>?) -> [OpenConnection] {
        (net.live?.open ?? []).filter { $0.key.app == app && part?.contains($0.pid) != false }.sorted { ($1.bytes.total, $0.opened) < ($0.bytes.total, $1.opened) }
    }
    private func openTable(_ all: [OpenConnection], _ now: Date) -> some View {
        let most = part == nil ? 3 : 12, shown = allOpen ? all : Array(all.prefix(most)), more = all.count - most, wide = width >= 700
        let cols = [PKColumn("Address", 24), PKColumn("Who", 20)] + (wide ? [PKColumn("Kind", 17)] : []) + [PKColumn("Open for", 13), PKColumn("In", 13, .trailing), PKColumn("Out", 13, .trailing)]
        return PKSection("Open connections", note: more > 0 ? allOpen ? "Show fewer" : "\(more) more" : "", link: more > 0 ? { allOpen.toggle() } : nil) {
            if all.isEmpty { PKCard { PKRow("None right now", last: true) { EmptyView() } } } else {
                PKTable(cols) {
                    ForEach(Array(shown.enumerated()), id: \.offset) { i, o in
                        let p = net.book.place(o.key.remote), named = p.name != o.key.remote
                        NetLink { go.place(p.name) } row: {
                            PKCells(cols, last: i == shown.count - 1) {
                                Text(verbatim: o.key.remote.isEmpty ? "Many" : o.key.remote).font(.system(size: 12.5, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                                Text(verbatim: named ? [p.name, p.host].compactMap { $0 }.joined(separator: ", ") : "Not known").foregroundStyle(named ? PK.ink : PK.ink2).lineLimit(1)
                                if wide { Text(NetFacts.port(o.key.port)).foregroundStyle(PK.ink2).lineLimit(1) }
                                Text(NetText.span(max(0, now.timeIntervalSince(o.opened)))).foregroundStyle(PK.ink2).lineLimit(1); Text(NetFacts.amount(o.bytes.rx)).foregroundStyle(PK.ink2); Text(NetFacts.amount(o.bytes.tx)).foregroundStyle(PK.ink2)
                            }
                            .foregroundStyle(PK.ink)
                        }
                    }
                }
            }
        }
    }

    // MARK: Around it

    private var about: some View { NetAbout(app: known, file: file) }

    @ViewBuilder private func onePart(_ pids: Set<pid_t>) -> some View {
        let name = net.book.name(app), all = connections(pids)
        PKBanner(.neutral, "info.circle", "One part of \(name)", "These are this part's own connections. Pulse keeps history for \(name) as a whole.") { PKTool("See all of it", "chevron.right") { go.app(app) } }
        openTable(all, net.now)
    }
}
extension NetAppFacts {
    @MainActor static func repute(_ p: NetPlace) -> PKPill { p.flagged && !p.fine ? PKPill("Reported", .serious) : NetFacts.isKnown(p) ? PKPill("Nothing flagged", .ok) : p.checked ? PKPill("Nothing known", .watch) : PKPill("Not checked", .neutral) }
    static func madeBy(_ a: NetApp?) -> String {
        switch a?.maker { case .macOS: "Apple. It is part of macOS"; case .apple: "Apple"; case .store: "From the App Store"; case .company(let c): c; case .unsigned: "Not known. It is not signed"; case .unnamed: "Not known. It has no maker's name"; case .unknown: "Not known"; case .unchecked, nil: "Not checked yet" }
    }
}

/// Who made an app, where it is, and whether it starts by itself.
struct NetAbout: View {
    let app: NetApp?, file: NetAppFile?
    var body: some View {
        let disk = app?.path.hasPrefix("/") == true, by = app?.startedBy
        PKSection("About this app") {
            PKCard {
                PKRow("Made by", NetAppFacts.madeBy(app))
                if let by { PKRow("Started by", by) }
                PKRow("Starts by itself", file?.starts ?? (app?.maker == .macOS ? "macOS starts it when needed" : "No sign of it"), last: !disk)
                if disk {
                    PKRow("Added to this Mac", file?.added.map { NetText.when($0, alwaysTime: true) } ?? (file?.exists == false ? "It is no longer there" : "Not known"))
                    PKRow("Where it is", last: true) { Text(verbatim: NetAppFile.folder(app!.path)).font(.system(size: 12.5, design: .monospaced)).lineLimit(1).truncationMode(.middle).textSelection(.enabled) }
                }
            }
        }
    }
}

// MARK: - The page of an app that is not one running program

struct NetAppPage: View {
    enum Tab: Hashable { case overview, network, more }
    let s: PulseServices; @ObservedObject var net: NetMonitor; let app: String
    @EnvironmentObject private var router: PulseRouter
    @State private var tab = Tab.network
    @State private var file: NetAppFile?

    var body: some View {
        let a = net.book.apps[app], name = a?.name ?? router.net.appName ?? net.book.name(app), on = net.running[app] != nil, e = NetAppUse.event(net, app), disk = a?.path.hasPrefix("/") == true && file?.exists != false
        PKPage(name, [a.map { NetFacts.maker($0) }, on ? nil : "Not running now"].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: ". "),
               tabs: PKBar(name, [.init(id: Tab.overview, title: "Overview", icon: "pulse"), .init(id: .network, title: "Network", icon: "globe"), .init(id: .more, title: "More", icon: "gearshape")], selection: $tab)) {
            if let e, e.needsLook { PKTool("Look up \(e.remote)", "chevron.right") { router.open(.lookup) { $0.lookUp = e.remote } } } else if net.book.used[app]?.isEmpty == false { PKTool("Show on map", "chevron.right") { NetOpener(net: net, router: router).map(app: app) } }
            if disk { PKTool("Show in Finder", "chevron.right") { reveal(a!.path) } }
        } content: {
            switch tab {
            case .network: NetAppUse(s: s, net: net, app: app)
            case .overview:
                let days = net.book.days[app] ?? []
                NetTiles(items: [NetTile(label: "First used the network", value: a.map { NetText.when($0.first, now: net.now) } ?? "Not yet"), NetTile(label: "Last used it", value: on ? "Now" : a.map { NetText.when($0.last, now: net.now) } ?? "Not yet"), NetTile(label: "Past 30 days", value: NetFacts.amount(days.reduce(0) { $0 + $1.total }))])
                NetAbout(app: a, file: file)
            case .more:
                PKSection("More about it") {
                    PKCard {
                        PKRow("Full report", sub: "Signing, approval, and what it asked to access.") { Button("Open in App Check") { router.open(.appCheck) { $0.checkURL = URL(fileURLWithPath: NetFacts.file(a?.path ?? "")) } }.buttonStyle(.pk).disabled(!disk) }
                        PKRow("Not sure what it is?", sub: "Searches Google for its name.", last: true) { Button("Search the web") { WebLookup.search("\(name) mac app process") }.buttonStyle(.pk) }
                    }
                }
            }
        }
        .kept("view", $tab).task(id: a?.path) { file = await net.file(a?.path ?? "") }
    }
    private func reveal(_ path: String) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: NetFacts.file(path))]) }
}
