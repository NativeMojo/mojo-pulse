import AIModel
import SwiftUI

/// A stretch of time to look at on the map.
enum NetMapRange: Hashable, CaseIterable { case now, today, week, month
    var title: String { switch self { case .now: "Now"; case .today: "Today"; case .week: "7 days"; case .month: "30 days" } }
    /// "4.8 GB today"
    var after: String { switch self { case .now: "now"; case .today: "today"; case .week: "in 7 days"; case .month: "in 30 days" } }
    func start(_ now: Date) -> Date { switch self { case .now, .today: Calendar.current.startOfDay(for: now); case .week: now.addingTimeInterval(-7 * 86400); case .month: now.addingTimeInterval(-30 * 86400) } }
}

/// Where everything goes, on a globe or a flat map.
struct NetMapPage: View {
    let s: PulseServices; @ObservedObject var net: NetMonitor; @ObservedObject var settings: Settings; let tabs: PKBar<NetTab>
    @EnvironmentObject private var router: PulseRouter
    @State private var flat = false
    @State private var range = NetMapRange.today
    @State private var app: String?
    @State private var picked: String?
    @State private var saved: [NetUse]?
    @State private var failed = false
    @State private var camera = NetCamera()
    @State private var width: CGFloat = 902
    @State private var opened = false

    private struct Ask: Equatable { var range: NetMapRange, moment: NetMoment?, version: Int, app: String? }
    private var moment: NetMoment? { router.net.moment }
    private var isNow: Bool { range == .now && moment == nil }

    var body: some View {
        let uses = isNow ? (net.live?.now(nil) ?? []).filter { app == nil || $0.app == app } : saved ?? [], strange = Set(net.book.events.filter(\.needsLook).map(\.remote)), spots = NetSpot.all(uses, net.book, odd: strange), off = !settings.geoLookupEnabled && spots.allSatisfy { $0.lat == nil }
        let shown = off ? [] : spots, waiting = !isNow && saved == nil && !failed, wide = width > 800, height: CGFloat = flat ? NetFlat.height : 644
        PKPage("Network activity", subtitle(spots, off: off), flush: true, tabs: tabs) {
            PKSegmented([(false, "Globe"), (true, "Flat")], selection: $flat, tool: true)
            if let m = moment { PKTool(NetText.when(m.from, now: net.now, alwaysTime: true), "xmark") { router.net.moment = nil } } else { PKSegmented(NetMapRange.allCases.map { ($0, $0.title) }, selection: $range, tool: true) }
            NetPickMenu("Apps", [(String?.none, "All apps")] + apps.map { (Optional($0), net.book.name($0)) }, selection: $app)
        } content: {
            ScrollView {
                VStack(spacing: 0) {
                    if case .failed = net.lookups, !off { trouble.padding(.horizontal, 22).padding(.vertical, 14) }
                    ZStack(alignment: .topLeading) {
                        EllipticalGradient(stops: [.init(color: NetSky.sea, location: 0), .init(color: AIStage.out, location: 0.7)], center: UnitPoint(x: 0.34, y: 0.5), startRadiusFraction: 0, endRadiusFraction: 0.78)
                        if flat { NetFlat(spots: shown, home: net.home, camera: camera, says: says, picked: $picked, busy: !isNow) } else {
                            NetGlobe(spots: shown, home: net.home, camera: camera, center: wide ? CGPoint(x: 300 / 902 * width, y: 322) : CGPoint(x: 184 / 642 * width, y: 322), radius: wide ? 246 : 168, edge: shown.isEmpty ? nil : width - 282, says: says, picked: $picked, turns: true, busy: !isNow)
                        }
                        if off { NetOver(icon: "globe", title: "See where your traffic goes", text: "Pulse can ask MojoVerify where a public address is and who runs it. Only the address is sent. Until then, Live and History show addresses instead of names.") { PKTool("Turn on place lookups", "chevron.right", .main) { settings.geoLookupEnabled = true } }.offset(y: -4) }
                        else {
                            Text(flat ? "Brighter means more traffic." : "Drag to turn it. Click a place.").font(.system(size: 12.5)).foregroundStyle(AIStage.ink2).padding(.leading, 20).padding(.top, 14).allowsHitTesting(false)
                            if picked == nil { key.frame(maxHeight: .infinity, alignment: .bottom).padding(.leading, 20).padding(.bottom, 14).allowsHitTesting(false) }
                            if !flat, !shown.isEmpty { NetPlaceList(spots: shown, period: moment == nil ? range.title : "Then", isNow: isNow, picked: $picked).frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 20).padding(.top, 20) }
                            if shown.isEmpty, !waiting { NetOver(icon: failed ? "icloud.slash" : "checkmark", title: failed ? "Pulse can’t read this history" : "Nothing went out", text: failed ? "The saved history could not be opened." : app.map { "\(net.book.name($0)) used no places \(isNow ? "right now" : range == .today ? "today" : "in this time")." } ?? "No app used a place on the internet \(isNow ? "right now" : range == .today ? "today" : "in this time").", warn: failed) { EmptyView() } }
                            if let p = shown.first(where: { $0.id == picked }) { NetSpotPop(spot: p, net: net, period: moment == nil ? range : nil, isNow: isNow, close: { picked = nil }).environment(\.colorScheme, .dark).fixedSize().frame(maxHeight: .infinity, alignment: .bottom).padding(.leading, 20).padding(.bottom, 18).id(p.id) }
                        }
                    }
                    .frame(height: height).clipped().overlay(alignment: .top) { AIStage.line.frame(height: 1) }.overlay(alignment: .bottom) { AIStage.line.frame(height: 1) }
                    .accessibilityElement(children: .contain).accessibilityLabel("Where this Mac’s traffic goes")
                    if !off, !shown.isEmpty { table(shown).padding(.horizontal, 22).padding(.top, 18).padding(.bottom, 24) }
                }
            }
            .keepsScroll()
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        }
        .kept("net.flat", $flat).kept("net.range", $range).kept("net.app", $app).kept("net.spot", $picked)
        .onExitCommand { picked = nil }
        .onAppear { if !opened { opened = true; if let k = router.net.only { app = k; router.net.only = nil } } }
        .task(id: Ask(range: range, moment: moment, version: net.version, app: app)) {
            guard !isNow, let k = net.keeper else { return }
            let now = net.now, from = moment?.from ?? range.start(now), to = moment?.to ?? now, a = app, u = await k.ask { try $0.uses(from: from, to: to, app: a, now: now) }
            guard !Task.isCancelled else { return }; saved = u; failed = u == nil
        }
        .onChange(of: spots.map(\.id), initial: true) { _, all in
            // Opened from a place's name: find the spot it is in.
            if let n = router.net.spot, !all.isEmpty { router.net.spot = nil; picked = spots.first { $0.id == n || $0.names.contains(n) }?.id }
        }
    }

    private func says(_ s: NetSpot) -> String { isNow ? "\(NetFacts.rate(s.bytes.total)) now" : "\(NetFacts.amount(s.bytes.total)) \(moment == nil ? range.after : "then")" }
    private var apps: [String] { net.book.days.mapValues { $0.reduce(UInt64(0)) { $0 + $1.total } }.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map(\.key).filter { net.book.apps[$0] != nil } }

    private func subtitle(_ all: [NetSpot], off: Bool) -> String {
        if off { return "Places are unknown while lookups are off" }; if case .failed = net.lookups { return "Showing places Pulse already knew" }
        if !isNow, saved == nil { return failed ? "This history could not be read" : "Reading history" }
        let n = all.filter { $0.id != NetSpot.unknown }.count, c = Set(all.flatMap(\.remotes).compactMap { net.book.place($0).code }).count, odd = all.filter(\.odd).count, bad = all.filter(\.flagged).count, when = isNow ? "right now" : moment != nil ? "then" : range.after
        return n == 0 ? "No places \(when)" : "\(NetText.count(n, "place", "places")) in \(NetText.count(c, "country", "countries")) \(when)." + (bad > 0 ? " \(bad) of them \(bad == 1 ? "has" : "have") been reported." : odd > 0 ? " \(odd) of them \(odd == 1 ? "is" : "are") new and unknown." : "")
    }

    private var trouble: some View {
        let last = net.lastWorked.map { " Last worked \(NetFacts.at($0, now: net.now))." } ?? ""
        return PKBanner(.watch, "icloud.slash", "New places can’t be looked up right now", "Places Pulse already knew are shown." + (net.waiting > 0 ? " \(NetText.count(net.waiting, "new address is", "new addresses are")) waiting." : "") + last) { PKTool("Try again", "chevron.right") { Task { await net.retryLookups() } } }
    }
    private var key: some View {
        HStack(spacing: 16) { ForEach([("Mostly in", AIStage.down), ("Mostly out", AIStage.up), ("Unusual", AIStage.amber)], id: \.0) { t, c in HStack(spacing: 6) { Capsule().fill(c).frame(width: 14, height: 3).shadow(color: c, radius: 4); Text(t) } } }.font(.system(size: 12)).foregroundStyle(AIStage.ink2)
    }

    private func table(_ all: [NetSpot]) -> some View {
        let roomy = width >= 700, cols = roomy ? [PKColumn("Place", 20), PKColumn("Who is there", 28), PKColumn("In", 9, .trailing), PKColumn("Out", 9, .trailing), PKColumn("First seen", 17), PKColumn("Reputation", 17)] : [PKColumn("Place", 24), PKColumn("Who is there", 26), PKColumn("In", 12.5, .trailing), PKColumn("Out", 12.5, .trailing), PKColumn("Reputation", 25)]
        func n(_ v: UInt64) -> String { isNow ? NetFacts.rate(v) : NetFacts.amount(v) }
        return PKSection("By place", note: "Only public addresses are looked up") {
            PKTable(cols) {
                ForEach(all) { s in
                    Button { NetOpener(net: net, router: router).place(s.names.count == 1 ? s.names[0] : s.title) } label: {
                        PKCells(cols, last: s.id == all.last?.id) {
                            Text(verbatim: s.title); Text(verbatim: s.names.prefix(4).joined(separator: ", ") + (s.names.count > 4 ? " and \(s.names.count - 4) more" : "")).lineLimit(2)
                            Text(n(s.bytes.rx)).foregroundStyle(PK.ink2); Text(n(s.bytes.tx)).foregroundStyle(PK.ink2); if roomy { Text(NetFacts.since(s.first, now: net.now)).foregroundStyle(PK.ink2) }; NetFacts.repute(s)
                        }
                        .foregroundStyle(PK.ink)
                    }
                    .buttonStyle(PKRowButtonStyle()).accessibilityElement(children: .combine)
                }
            }
        }
    }
}
extension NetFacts {
    @MainActor static func repute(_ s: NetSpot) -> PKPill { s.flagged ? PKPill("Reported", .serious) : s.odd ? PKPill("Review", .watch) : s.checked ? PKPill("Nothing flagged", .ok) : PKPill("Not checked", .neutral) }
}

/// The list beside the globe. The bars show how much, on a scale where small ones can still be seen.
struct NetPlaceList: View {
    let spots: [NetSpot], period: String; var isNow = false; @Binding var picked: String?
    private typealias S = AIStage
    var body: some View {
        let top = max(1, log2(1 + Double(spots.first?.bytes.total ?? 1) / (isNow ? 1e3 : 1e6))), most = 8
        VStack(spacing: 0) {
            HStack { Text("PLACES"); Spacer(); Text(period.uppercased()) }.font(.system(size: 10.5, weight: .medium, design: .monospaced)).kerning(0.7).foregroundStyle(S.ink3).padding(.horizontal, 12).padding(.bottom, 6)
            ForEach(shown(most)) { s in
                let on = picked == s.id, c = NetGlow.tones[s.tone], strange = s.odd || s.flagged
                Button { picked = on ? nil : s.id } label: {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 8) { Text(verbatim: s.title).fontWeight(.semibold).frame(maxWidth: .infinity, alignment: .leading); Text(isNow ? NetFacts.rate(s.bytes.total) : NetFacts.amount(s.bytes.total)).foregroundStyle(S.ink2).monospacedDigit() }.font(.system(size: 13))
                        Text(verbatim: s.names.prefix(4).joined(separator: ", ") + (s.flagged ? ", reported" : s.odd ? ", nothing known" : "")).font(.system(size: 11.5)).foregroundStyle(strange ? S.amber : S.ink2)
                        GeometryReader { g in Capsule().fill(.white.opacity(0.07)).overlay(alignment: .leading) { Capsule().fill(c).frame(width: max(6, g.size.width * min(1, log2(1 + Double(s.bytes.total) / (isNow ? 1e3 : 1e6)) / top))).shadow(color: c.opacity(0.8), radius: 4) } }.frame(height: 3).padding(.top, 4)
                    }
                    .lineLimit(1).foregroundStyle(S.ink).padding(EdgeInsets(top: 7, leading: 12, bottom: 8, trailing: 12)).background(on ? PK.hex(0x1b3a4c) : .clear, in: RoundedRectangle(cornerRadius: 11, style: .continuous)).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityAddTraits(on ? .isSelected : [])
            }
            if spots.count > most { Text("And \(spots.count - most) more, in the list below").font(.system(size: 11.5)).foregroundStyle(S.ink3).padding(.top, 4).padding(.bottom, 5) }
        }
        .padding(EdgeInsets(top: 10, leading: 8, bottom: 8, trailing: 8)).frame(width: 262)
        .background(PK.hex(0x0a1b28).opacity(0.85), in: RoundedRectangle(cornerRadius: 18, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(S.line)).compositingGroup().shadow(color: .black.opacity(0.7), radius: 20, y: 14)
    }
    /// An unusual place is always in the list, however little it got.
    private func shown(_ most: Int) -> [NetSpot] { let top = Array(spots.prefix(most)), rest = spots.dropFirst(most).filter { $0.odd || $0.flagged }; return rest.isEmpty ? top : Array(top.prefix(max(0, most - rest.count)) + rest.prefix(most)) }
}

/// What opens when a place on the map is clicked.
struct NetSpotPop: View {
    let spot: NetSpot, net: NetMonitor, period: NetMapRange?, isNow: Bool, close: () -> Void
    @EnvironmentObject private var router: PulseRouter
    var body: some View {
        let go = NetOpener(net: net, router: router), after = period?.after ?? "then", one = spot.names.count == 1
        func n(_ v: UInt64) -> String { isNow ? NetFacts.rate(v) : NetFacts.amount(v) }
        return NetPop(width: 320, warn: spot.odd || spot.flagged, label: spot.title, close: close) {
            NetPopHead(title: spot.title, sub: spot.names.prefix(4).joined(separator: ", "), close: close) { NetGlobeTile(warn: spot.odd || spot.flagged) }
            NetPopTiles([(n(spot.bytes.rx), "In \(after)"), (n(spot.bytes.tx), "Out \(after)"), ("\(spot.remotes.count)", spot.remotes.count == 1 ? "Address" : "Addresses")])
            if spot.flagged { NetPopText("An address here has been reported for attacks or abuse.", warn: true) }
            else if spot.odd { NetPopText("\(spot.first.map { "First used \(NetFacts.at($0, now: net.now)). " } ?? "")Pulse and MojoVerify know nothing about this address.", warn: true) }
            NetPopCap("Used by")
            ForEach(spot.apps.prefix(4), id: \.key) { a in NetPopRow(title: net.book.name(a.key), value: Text(n(a.bytes.total)), app: net.book.apps[a.key] ?? NetApp(key: a.key, name: net.book.name(a.key)), leads: true, odd: net.odd(app: a.key) != nil) { go.app(a.key) } }
            if spot.apps.count > 4 { NetPopText("And \(spot.apps.count - 4) more.") }
            if let f = spot.first { NetPopCap("First seen", NetFacts.since(f, now: net.now)) }
            NetPopFoot { NetPopButton("See everything", main: true) { go.place(one ? spot.names[0] : spot.title) }; NetPopButton("Show in Live") { go.live(nil); router.kept["net.query"] = AnyHashable(one ? spot.names[0] : spot.short) } }
        }
    }
}
