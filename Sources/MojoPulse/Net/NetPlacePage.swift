import AIModel
import AppKit
import SwiftUI

/// One place on the internet: who used it, when, and what is known about it.
struct NetPlacePage: View {
    let s: PulseServices; @ObservedObject var net: NetMonitor; let name: String
    @EnvironmentObject private var router: PulseRouter
    @State private var uses: [NetUse]?
    @State private var vpn = false
    @State private var checking = false
    @State private var all = false
    @State private var width: CGFloat = 858
    @State private var camera = NetCamera()

    var body: some View {
        let b = net.book, now = net.now, mine = uses ?? [], ips = Set(NetAppFacts.addresses(name, b)), places = ips.sorted().map(b.place), one = ips.count == 1
        let apps = NetAppFacts.partners(mine) { $0.app }, by = NetAppFacts.partners(mine) { $0.remote }, main = b.place(by.first?.id ?? ips.sorted().first ?? name), first = apps.compactMap(\.first).min() ?? net.firstSeen(name)
        let local = !places.isEmpty && places.allSatisfy(\.local), many = name == b.place("").name, answer = many ? NetAppFacts.manyAddresses : NetAppFacts.answer(place: name, places.isEmpty ? [main] : places, lookups: net.lookups), strange = answer.tone.isWarning
        let live = Set((net.live?.now() ?? []).filter { ips.contains($0.remote) }.map(\.app)), order = by.map(\.id) + ips.subtracting(by.map(\.id)).sorted()
        PKPage(name, NetSpot.title(main) == name ? NetText.count(Set(places.map(\.name)).count, "company there", "companies there") : NetFacts.whereIs(main)) {
            if !local, !many { PKTool(checking ? "Checking" : "Check again", "arrow.clockwise") { again(Array(order.prefix(4))) }.disabled(checking || net.lookups == .off) }
            if !many { PKTool(one ? "Copy address" : "Copy addresses", "chevron.right") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(order.joined(separator: "\n"), forType: .string) } }
            if places.contains(where: \.fine) { PKTool("Point it out again", "chevron.right") { net.fine(order, false) } } else if strange { PKTool("Not a problem", "chevron.right") { net.fine(order) } }
        } content: {
            PKBanner(answer.tone, answer.icon, answer.title, answer.text)
            if uses != nil {
                NetTiles(items: NetAppFacts.placeTiles(apps, b, first: first, warn: strange, now: now), width: width)
                if !local, net.home != nil, case let spots = NetSpot.all(mine, b, odd: strange ? ips : []).filter({ $0.lat != nil }), !spots.isEmpty { globe(spots, now) }
                who(apps, live, strange, now)
            }
            about(main, places, by, order, one: one, many: many)
        }
        .onGeometryChange(for: CGFloat.self) { max(300, $0.size.width - 44) } action: { width = $0 }
        .task(id: "\(name)\(net.version)\(ips.count)") {
            let now = net.now
            guard let r = await net.keeper?.ask({ s in try s.uses(from: NetSpan.days(30, now: now)[0], to: now, now: now).filter { ips.contains($0.remote) } }) else { uses = uses ?? []; return }
            uses = r; if let at = r.compactMap(\.first).min() { vpn = await net.keeper?.ask { try $0.usedVPN(around: at) } ?? false }
        }
    }
    private func again(_ ips: [String]) { checking = true; Task { for ip in ips { await net.retryLookups(ip) }; checking = false } }

    /// The top of the globe, with the way there from here.
    private func globe(_ spots: [NetSpot], _ now: Date) -> some View {
        let home = net.home!, s = spots[0], far = (s.lon! - home.lon + 540).truncatingRemainder(dividingBy: 360) - 180
        return ZStack {
            EllipticalGradient(stops: [.init(color: NetSky.sea, location: 0), .init(color: AIStage.out, location: 0.7)], center: UnitPoint(x: 0.5, y: 1.1), startRadiusFraction: 0, endRadiusFraction: 0.78)
            NetGlobe(spots: spots, home: home, camera: camera, center: CGPoint(x: width / 2, y: 300), radius: 235, says: { x in "\(NetFacts.amount(x.bytes.total)) \(x.first.map { Calendar.current.isDate($0, inSameDayAs: now) } == true ? "today" : "in 30 days")" }, picked: .constant(nil), turns: false)
        }
        .frame(height: 250).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(PK.line))
        .onAppear { camera.lon = home.lon + far / 2; camera.lat = max(-70, min(8, min(home.lat, s.lat!) - 33)) }
        .accessibilityElement().accessibilityLabel("Globe with the way from this Mac to \(s.title)")
    }

    @ViewBuilder private func who(_ apps: [NetPartner], _ live: Set<String>, _ strange: Bool, _ now: Date) -> some View {
        let wide = width >= 700, cols = [PKColumn("App", 30), PKColumn("When", 26), PKColumn("In", wide ? 11 : 13, .trailing), PKColumn("Out", wide ? 11 : 13, .trailing)] + (wide ? [PKColumn("Way out", 22)] : [])
        if !apps.isEmpty {
            PKSection("Who used it") {
                PKTable(cols) {
                    ForEach(apps) { p in
                        let a = net.book.apps[p.id], n = net.book.name(p.id)
                        NetLink { NetOpener(net: net, router: router).app(p.id) } row: {
                            PKCells(cols, last: p.id == apps.last?.id) {
                                HStack(spacing: 9) { NetIcon(app: a, name: n, size: 24, odd: strange && net.odd(app: p.id) != nil); Text(verbatim: n).fontWeight(.medium).lineLimit(1) }
                                Text(NetAppFacts.when(p, now: now, live: live.contains(p.id))).lineLimit(1); Text(NetFacts.amount(p.bytes.rx)).foregroundStyle(PK.ink2); Text(NetFacts.amount(p.bytes.tx)).foregroundStyle(PK.ink2)
                                if wide { Text(verbatim: NetAppFacts.wayOut(p.ways, vpn: vpn && strange)).foregroundStyle(PK.ink2).lineLimit(1) }
                            }
                            .foregroundStyle(PK.ink)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func about(_ p: NetPlace, _ places: [NetPlace], _ by: [NetPartner], _ order: [String], one: Bool, many: Bool) -> some View {
        let ports = Set((uses ?? []).map(\.port)), checked = places.contains(where: \.checked), bad = places.contains { $0.flagged }
        if !many {
            PKSection(one ? "About this address" : "About this place") {
                PKCard {
                    PKRow("Where", NetSpot.title(p) == name ? name : NetFacts.whereIs(p).isEmpty ? "Not known" : NetFacts.whereIs(p))
                    if p.local { PKRow("Name", p.name == order.first ? "None" : p.name) } else {
                        PKRow("Run by", NetSpot.title(p) == name ? list(Set(places.map(\.name)).sorted()) : NetAppFacts.runBy(p))
                        PKRow("Name", list(Set(places.compactMap(\.host)).sorted(), none: "None"))
                        PKRow("Reported by others", bad ? "Yes, for attacks or abuse" : checked ? "No" : "Not checked")
                    }
                    PKRow("Port", NetAppFacts.port(ports), last: true)
                }
            }
        }
        if order.count > 1 {
            let most = 5, shown = all ? order : Array(order.prefix(most)), more = order.count - most, sums = Dictionary(uniqueKeysWithValues: by.map { ($0.id, $0.bytes) }), cols = [PKColumn("Address", 28), PKColumn("Name", 28), PKColumn("Where", 22), PKColumn("In", 11, .trailing), PKColumn("Out", 11, .trailing)]
            PKSection("Addresses", note: more > 0 ? all ? "Show fewer" : "\(more) more" : "", link: more > 0 ? { all.toggle() } : nil) {
                PKTable(cols) {
                    ForEach(shown, id: \.self) { ip in
                        let q = net.book.place(ip), u = sums[ip] ?? Bytes()
                        PKCells(cols, last: ip == shown.last) {
                            Text(verbatim: ip).font(.system(size: 12.5, design: .monospaced)).lineLimit(1).truncationMode(.middle).textSelection(.enabled); Text(verbatim: q.host ?? (q.name == ip ? "None" : q.name)).foregroundStyle(PK.ink2).lineLimit(1)
                            Text(verbatim: NetFacts.whereIs(q)).foregroundStyle(PK.ink2).lineLimit(1); Text(NetFacts.amount(u.rx)).foregroundStyle(PK.ink2); Text(NetFacts.amount(u.tx)).foregroundStyle(PK.ink2)
                        }
                    }
                }
            }
        }
    }
    private func list(_ all: [String], none: String = "Not known") -> String { all.isEmpty ? none : all.prefix(3).joined(separator: ", ") + (all.count > 3 ? ", and \(all.count - 3) more" : "") }
}
extension PKTone { var isWarning: Bool { switch self { case .watch, .serious: true; default: false } } }
extension NetAppFacts { static let manyAddresses = Answer(tone: .neutral, icon: "globe", title: "macOS does not say where this went", text: "It is mostly calls and games, which reach many addresses at once, and connections too short to see.") }
