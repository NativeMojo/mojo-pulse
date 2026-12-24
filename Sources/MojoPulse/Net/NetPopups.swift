import AIModel
import SwiftUI

/// The frame of every pop-up on the network pages.
struct NetPop<Content: View>: View {
    var width: CGFloat = 336, warn = false
    let label: String, close: () -> Void
    @ViewBuilder var content: () -> Content
    @Environment(\.aiPopupSpot) private var spot
    @Environment(\.colorScheme) private var look

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous), fill = PK.pair(0xfcfeff, 0x152231), edge = warn ? PK.amber : PK.edge
        VStack(alignment: .leading, spacing: 0, content: content)
            .frame(width: width, alignment: .leading)
            .background { LinearGradient(stops: [.init(color: warn ? PK.amber.opacity(0.11) : PK.tint, location: 0), .init(color: .clear, location: 0.36)], startPoint: .topLeading, endPoint: .bottomTrailing) }
            .background(fill).clipShape(shape).overlay(shape.strokeBorder(edge))
            .overlay(alignment: .topLeading) { if let spot, let a = spot.arrow { GeometryReader { g in AIPopupArrow(edge: edge, fill: fill).rotationEffect(.degrees(a == .right ? 90 : -90)).position(x: a == .left ? -3 : g.size.width + 3, y: spot.at) } } }
            .background(shape.fill(fill).shadow(color: .black.opacity(look == .dark ? 0.7 : 0.35), radius: 22, y: 16).shadow(color: PK.glow.opacity(0.45), radius: 10))
            .contentShape(shape).onTapGesture {}.foregroundStyle(PK.ink).font(.system(size: 13))
            .accessibilityElement(children: .contain).accessibilityLabel("Details of \(label)").accessibilityAddTraits(.isModal).accessibilityAction(.escape, close)
    }
}

/// The pieces a pop-up is made of.
struct NetPopHead<Lead: View>: View {
    let title: String, sub: String, close: () -> Void
    @ViewBuilder var lead: Lead
    var body: some View {
        HStack(spacing: 10) {
            lead
            VStack(alignment: .leading, spacing: 0) { Text(verbatim: title).font(.system(size: 15, weight: .semibold)).textSelection(.enabled); if !sub.isEmpty { Text(verbatim: sub).font(.system(size: 12)).foregroundStyle(PK.ink2) } }
                .lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
            Button(action: close) { PKIcon("xmark", size: 10.5).foregroundStyle(PK.ink3).frame(width: 26, height: 26).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel("Close")
        }
        .padding(EdgeInsets(top: 12, leading: 14, bottom: 8, trailing: 10))
    }
}
struct NetPopTiles: View {
    let items: [(value: Text, label: String)]
    init(_ i: [(Text, String)]) { items = i.map { (value: $0.0, label: $0.1) } }
    init(_ i: [(String, String)]) { items = i.map { (value: Text(verbatim: $0.0), label: $0.1) } }
    var body: some View {
        HStack(spacing: 6) {
            ForEach(items.indices, id: \.self) { i in
                VStack(alignment: .leading, spacing: 0) { items[i].value.font(.system(size: 15, weight: .semibold)).monospacedDigit().minimumScaleFactor(0.75); Text(items[i].label).font(.system(size: 11.5)).foregroundStyle(PK.ink2) }
                    .lineLimit(1).padding(.horizontal, 9).padding(.top, 6).padding(.bottom, 7).frame(maxWidth: .infinity, alignment: .leading)
                    .background(PK.btn, in: RoundedRectangle(cornerRadius: 10, style: .continuous)).accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, 14).padding(.top, 2).padding(.bottom, 4)
    }
}
struct NetPopCap: View {
    let title: String; var right = ""
    init(_ t: String, _ r: String = "") { title = t; right = r }
    var body: some View {
        HStack(spacing: 0) { Text(title.uppercased()).font(.system(size: 10.5, weight: .medium, design: .monospaced)).kerning(0.6).foregroundStyle(PK.ink3).accessibilityLabel(title).accessibilityAddTraits(.isHeader); Spacer(minLength: 0); Text(verbatim: right).font(.system(size: 12)).foregroundStyle(PK.ink3) }
            .padding(.horizontal, 14).padding(.top, 9).padding(.bottom, 2)
    }
}
struct NetPopText: View { let text: String; var warn = false
    init(_ t: String, warn: Bool = false) { text = t; self.warn = warn }
    var body: some View { Text(verbatim: text).font(.system(size: 12.5)).foregroundStyle(warn ? PK.amberInk : PK.ink2).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 14).padding(.top, 5).padding(.bottom, 5) }
}
struct NetPopRow: View {
    let title: String; var sub = "", value: Text?, app: NetApp?, mono = false
    /// The icon in front, not at the end.
    var leads = false, odd = false, action: (() -> Void)?
    var body: some View {
        if let action { Button(action: action) { row }.buttonStyle(PKRowButtonStyle()) } else { row }
    }
    private var row: some View {
        HStack(spacing: 10) {
            if leads, let app { NetIcon(app: app, name: app.name, size: 20, odd: odd) }
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: title).font(mono ? .system(size: 12, design: .monospaced) : .system(size: 12.5)).foregroundStyle(PK.ink).truncationMode(.middle)
                if !sub.isEmpty { Text(verbatim: sub).font(.system(size: 11.5)).foregroundStyle(PK.ink2) }
            }
            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            if let value { value.font(.system(size: 12.5)).foregroundStyle(PK.ink2).monospacedDigit().lineLimit(1).layoutPriority(1) }
            if !leads, let app { NetIcon(app: app, name: app.name, size: 20, odd: odd) }
        }
        .padding(.horizontal, 14).padding(.vertical, 4).accessibilityElement(children: .combine)
    }
}
/// The row of buttons at the bottom.
struct NetPopFoot<B: View>: View { @ViewBuilder var buttons: B; var body: some View { HStack(spacing: 7) { buttons }.padding(.horizontal, 14).padding(.top, 11).padding(.bottom, 13) } }
struct NetPopButton: View {
    let title: String, main: Bool, action: () -> Void
    init(_ t: String, main: Bool = false, action: @escaping () -> Void) { title = t; self.main = main; self.action = action }
    var body: some View { PKTool(title, "chevron.right", main ? .main : .plain, height: 30, action: action) }
}
struct NetGlobeTile: View { var icon = "globe", warn = false, known = true; var body: some View { PKTile(icon, warn ? .watch : known ? .ok : .neutral) } }

/// Small bars: one for each hour of the past day, or each day of the past month.
struct NetBars: View {
    let values: [UInt64]; var color: Color = PK.down, height: CGFloat = 46, gap: CGFloat = 1.6, label = "Use over the past 24 hours"
    var body: some View {
        Canvas { c, s in
            let top = max(1, values.max() ?? 1), w = s.width / CGFloat(max(1, values.count)); var p = Path()
            for (i, v) in values.enumerated() { let h = max(1.5, CGFloat(Double(v) / Double(top)) * (s.height - 2)); p.addRoundedRect(in: CGRect(x: CGFloat(i) * w + gap / 2, y: s.height - h, width: max(1, w - gap), height: h), cornerSize: CGSize(width: min(1.5, h / 2), height: min(1.5, h / 2))) }
            c.fill(p, with: .color(color))
        }
        .frame(height: height).accessibilityElement(children: .ignore).accessibilityLabel("\(label), \(NetFacts.size(values.reduce(0, +))) in all")
    }
}

/// An app's past 24 hours, read when it is shown.
struct NetDayBars: View {
    let net: NetMonitor, app: String; var warn = false
    @State private var hours: [UInt64] = Array(repeating: 0, count: 24)
    var body: some View {
        NetBars(values: hours, color: warn ? PK.amber : PK.down).padding(.horizontal, 14).padding(.top, 2).padding(.bottom, 4)
            .task(id: "\(app)\(net.version)") {
                let k = app, now = net.now; guard let c = await net.keeper?.ask({ try $0.series(.make(.day, now: now), app: k) }) else { return }
                var h = Array(repeating: UInt64(0), count: 24); for x in c { h[min(23, x.at / 6)] += x.bytes.total }; hours = h
            }
    }
}

// MARK: - Live

/// What opens when something in Live is clicked.
struct NetLivePop: View {
    let pick: NetPick, net: NetMonitor, flow: NetFlow, now: [NetUse], around: [NetUse]; var isNow = true
    let close: () -> Void, go: (NetGo) -> Void

    var body: some View {
        switch pick {
        case .app(let k): app(k)
        case .place(let n): place(n)
        case .way(let w): way(w)
        case .moreApps: moreApps
        case .morePlaces: morePlaces
        }
    }
    private var when: String { isNow ? "Right now" : "Each second then" }
    private func value(_ b: Bytes) -> Text { NetRate.both(b, stage: false) }
    private func sum(_ u: [NetUse]) -> Bytes { NetFacts.total(u) }

    private func app(_ k: String) -> some View {
        let a = net.book.apps[k], mine = now.filter { $0.app == k }, all = around.filter { $0.app == k }, name = net.book.name(k), odd = net.odd(app: k)
        let days = net.book.days[k] ?? [], today = days.last ?? Bytes(), month = days.reduce(Bytes(), +), places = net.book.used[k]?.count ?? 0
        let by = Dictionary(grouping: all) { net.book.place($0.remote).name }.map { n, u in (name: n, ip: u.max { $0.bytes.total < $1.bytes.total }!.remote, rate: sum(mine.filter { net.book.place($0.remote).name == n }), sum: sum(u)) }.sorted { ($1.rate.total, $1.sum.total, $0.name) < ($0.rate.total, $0.sum.total, $1.name) }
        return NetPop(warn: odd != nil, label: name, close: close) {
            NetPopHead(title: name, sub: a.map { NetFacts.maker($0) } ?? "", close: close) { NetIcon(app: a, name: name, size: 32, odd: odd != nil) }
            NetPopTiles([(value(sum(mine)), when)])
            if let odd {
                NetPopTiles([(NetFacts.amount(today.tx), "Sent today"), (NetFacts.amount(today.rx), "Received"), ("\(places)", places == 1 ? "Place" : "Places")])
                NetPopText("Never used this server before \(Calendar.current.isDate(odd.at, inSameDayAs: net.now) ? "today" : "yesterday"). No other app on this Mac uses it.")
            } else {
                NetPopTiles([(NetFacts.amount(today.total), "Today"), (NetFacts.amount(month.total), "Past 30 days"), ("\(places)", places == 1 ? "Place" : "Places")])
                NetPopCap("Past 24 hours", "now"); NetDayBars(net: net, app: k)
            }
            NetPopCap("Talking to")
            ForEach(by.prefix(odd == nil ? 4 : 2), id: \.name) { p in
                let q = net.book.place(p.ip), w = NetFacts.whereIs(q)
                if q.name == p.ip { NetPopRow(title: p.name, sub: NetFacts.isKnown(q) || !q.checked ? "" : "Nothing known about it", value: odd == nil ? value(p.rate) : Text(q.city ?? ""), mono: true) { go(.place(p.name)) } } else { NetPopRow(title: p.name, sub: w, value: value(p.rate)) { go(.place(p.name)) } }
            }
            if by.count > 4 { NetPopText("And \(by.count - 4) more.") }
            if odd == nil, let t = Self.way(all, vpn: flow.gates.contains { $0.way.kind == .vpn }) { NetPopText(t) }
            NetPopFoot {
                NetPopButton("See everything", main: true) { go(.app(k)) }
                if odd != nil, net.running[k] != nil { PKTool("Quit it", "power", .quit, height: 30) { go(.quit(k)) } } else if all.contains(where: { $0.way.kind != .local }) { NetPopButton("Show on map") { go(.mapApp(k)) } }
            }
        }
    }
    /// "Goes out on Home Wi-Fi, not the VPN"
    static func way(_ u: [NetUse], vpn: Bool = false) -> String? {
        let w = Set(u.map(\.way)); guard !w.isEmpty else { return nil }
        let v = w.first { $0.kind == .vpn }, d = w.first { $0.kind == .direct }
        if let v, let d { return "Uses \(v.name) and \(d.name)" }
        if let v { return "Goes out through \(v.name)" }
        if let d { return "Goes out on \(d.name)\(vpn ? ", not the VPN" : "")" }
        return "Stays on your local network"
    }

    private func place(_ n: String) -> some View {
        let mine = now.filter { net.book.place($0.remote).name == n }, all = around.filter { net.book.place($0.remote).name == n }, ips = Array(Set(all.map(\.remote))).filter { !$0.isEmpty }.sorted { a, b in all.filter { $0.remote == a }.reduce(0) { $0 + $1.bytes.total } > all.filter { $0.remote == b }.reduce(0) { $0 + $1.bytes.total } }
        let q = net.book.place(ips.first ?? n), apps = Array(Set(all.map(\.app))).sorted { a, b in (sum(mine.filter { $0.app == a }).total, b) > (sum(mine.filter { $0.app == b }).total, a) }, home = q.local, bad = q.flagged && !q.fine, warn = !NetFacts.isKnown(q) && q.checked
        return NetPop(warn: bad, label: n, close: close) {
            NetPopHead(title: n, sub: NetFacts.whereIs(q), close: close) { NetGlobeTile(icon: home ? "laptopcomputer.and.iphone" : "globe", warn: bad, known: NetFacts.isKnown(q)) }
            NetPopTiles([(value(sum(mine)), when)])
            NetPopTiles([(net.firstSeen(n).map { NetFacts.span($0, now: net.now) } ?? "Now", "First seen"), ("\(apps.count)", apps.count == 1 ? "App" : "Apps"), (home ? "Local" : bad ? "Reported" : q.checked ? warn ? "Unknown" : "None" : "Unknown", home ? "Network" : "Flags")])
            NetPopCap("Used by")
            ForEach(apps.prefix(4), id: \.self) { k in NetPopRow(title: net.book.name(k), value: value(sum(mine.filter { $0.app == k })), app: net.book.apps[k] ?? NetApp(key: k, name: net.book.name(k))) { go(.app(k)) } }
            if apps.count > 4 { NetPopText("And \(apps.count - 4) more.") }
            if !ips.isEmpty { NetPopCap(ips.count == 1 ? "Address" : "Addresses"); ForEach(ips.prefix(3), id: \.self) { ip in NetPopRow(title: ip, sub: net.book.place(ip).host ?? "", mono: true) }; if ips.count > 3 { NetPopText("And \(ips.count - 3) more.") } }
            NetPopFoot { NetPopButton("See everything", main: true) { go(.place(n)) }; if !home, q.lat != nil { NetPopButton("Show on map") { go(.mapPlace(n)) } } }
        }
    }

    private func way(_ w: NetWay) -> some View {
        let mine = now.filter { $0.way == w }, all = around.filter { $0.way == w }, apps = Array(Set(all.map(\.app))).sorted { a, b in (sum(mine.filter { $0.app == a }).total, sum(all.filter { $0.app == a }).total, b) > (sum(mine.filter { $0.app == b }).total, sum(all.filter { $0.app == b }).total, a) }
        let vpn = flow.gates.first { $0.way.kind == .vpn }?.way.name
        let text = switch w.kind { case .vpn: "These apps use the VPN. Your internet provider sees only the VPN."; case .direct: vpn.map { "These apps go straight out and skip \($0). That is normal for a VPN that only carries some traffic, such as work." } ?? "These apps go straight out to the internet. No VPN is on."; case .local: "Traffic between this Mac and other devices on the same network." }
        return NetPop(label: w.name, close: close) {
            NetPopHead(title: w.name, sub: flow.gates.first { $0.way == w }?.sub ?? "", close: close) { PKTile(w.kind == .vpn ? "shield" : w.kind == .direct ? "wifi" : "laptopcomputer.and.iphone", .ok) }
            NetPopTiles([(value(sum(mine)), when)]); NetPopText(text); NetPopCap("Apps")
            ForEach(apps.prefix(8), id: \.self) { k in NetPopRow(title: net.book.name(k), value: value(sum(mine.filter { $0.app == k })), app: net.book.apps[k] ?? NetApp(key: k, name: net.book.name(k))) { go(.app(k)) } }
            if apps.count > 8 { NetPopText("And \(apps.count - 8) more.") }
            Color.clear.frame(width: 1, height: 10)
        }
    }

    private var moreApps: some View {
        NetPop(label: "More apps", close: close) {
            NetPopHead(title: "\(flow.foldedApps.count) more \(flow.foldedApps.count == 1 ? "app" : "apps")", sub: "In the past hour", close: close) { PKTile("checkmark.square") }
            ForEach(flow.foldedApps.prefix(7), id: \.self) { k in NetPopRow(title: net.book.name(k), value: value(sum(now.filter { $0.app == k })), app: net.book.apps[k] ?? NetApp(key: k, name: net.book.name(k))) { go(.app(k)) } }
            if flow.foldedApps.count > 7 { NetPopText("And \(flow.foldedApps.count - 7) more.") }
            NetPopFoot { NetPopButton("See all apps", main: true) { go(.tab(.apps)) } }
        }
    }
    private var morePlaces: some View {
        NetPop(label: "More places", close: close) {
            NetPopHead(title: "\(flow.foldedPlaces.count) more \(flow.foldedPlaces.count == 1 ? "place" : "places")", sub: "In the past hour", close: close) { NetGlobeTile() }
            ForEach(flow.foldedPlaces.prefix(6), id: \.self) { n in let u = now.filter { net.book.place($0.remote).name == n }, ip = around.first { net.book.place($0.remote).name == n }?.remote ?? n; NetPopRow(title: n, sub: NetFacts.whereIs(net.book.place(ip)), value: Text(NetFacts.rate(sum(u).total))) { go(.place(n)) } }
            if flow.foldedPlaces.count > 6 { NetPopText("And \(flow.foldedPlaces.count - 6) more.") }
            NetPopFoot { NetPopButton("See all places", main: true) { go(.tab(.map)) } }
        }
    }
}

/// Somewhere a pop-up leads.
enum NetGo { case app(String), place(String), mapApp(String), mapPlace(String), quit(String), tab(NetTab) }
