import AIModel
import SwiftUI

/// The lists on "On your network" and "Near you": one line for each device.
/// From the design signed off on 2026-12-27.

/// Columns that share the width by weight, so the heading and the lines agree.
private struct ListColumns: Layout {
    let weights: [CGFloat]; var gap: CGFloat = 12, tail: CGFloat = 22
    private func widths(_ all: CGFloat) -> [CGFloat] { let free = max(0, all - tail - gap * CGFloat(weights.count)), sum = weights.reduce(0, +); return weights.map { free * $0 / sum } + [tail] }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 600, cells = widths(w); return CGSize(width: w, height: zip(subviews, cells).map { $0.sizeThatFits(.init(width: $1, height: nil)).height }.max() ?? 0)
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = b.minX; for (v, w) in zip(subviews, widths(b.width)) { v.place(at: CGPoint(x: x, y: b.midY), anchor: .leading, proposal: .init(width: w, height: nil)); x += w + gap }
    }
}

/// The heading of a column. A click sorts by it.
private struct ListHead<T: Hashable>: View {
    let title: String, id: T; @Binding var by: T; var first = false
    var body: some View {
        let on = by == id
        Button { by = id } label: { Text(on ? "\(title) \u{2193}" : title).fontWeight(on ? .semibold : .regular).foregroundStyle(on ? PK.ink : PK.ink2).lineLimit(1).padding(.leading, first ? 4 : 0).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }
            .buttonStyle(.plain).accessibilityLabel("Sort by \(title.lowercased())").accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct ListName: View {
    let picture: String, name: String, sub: String; var tone = AroundTone.none, plain = false
    var body: some View {
        HStack(spacing: 10) {
            DeviceWell(picture: picture, size: 34, warm: tone == .warm)
            VStack(alignment: .leading, spacing: 0) { Text(name).font(.system(size: 13, weight: .semibold)).foregroundStyle(PK.ink); Text(sub).font(.system(size: 12)).foregroundStyle(tone == .none || plain ? PK.ink2 : tone.ink) }.lineLimit(1).truncationMode(.middle)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Whose it is: a check mark, or an open circle.
private struct ListWhose: View {
    let title: String, why: String?, ok: Bool; var ask = true
    var body: some View {
        HStack(spacing: 9) {
            if ok { CheckDot() } else { Circle().strokeBorder(ask ? AroundTone.say.ink : PK.ink3, style: StrokeStyle(lineWidth: 1.5, dash: [2.6, 2.2])).frame(width: 17, height: 17) }
            VStack(alignment: .leading, spacing: 0) { Text(title).font(.system(size: 13, weight: ok ? .semibold : .medium)).foregroundStyle(PK.ink); if let why { Text(why).font(.system(size: 12)).foregroundStyle(PK.ink2) } }.lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ListFlag: View {
    let text: String
    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "flag").font(.system(size: 14)).foregroundStyle(PKTone.watch.ink).frame(width: 17).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) { Text("Flagged").font(.system(size: 13, weight: .semibold)).foregroundStyle(PKTone.watch.ink); Text(text).font(.system(size: 12)).foregroundStyle(PK.ink2) }.lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ListCell: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View { Text(text).font(.system(size: 13)).monospacedDigit().foregroundStyle(PK.ink).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading) }
}

private struct ListLine: ViewModifier {
    var tone = AroundTone.none, last = false
    func body(content: Content) -> some View {
        content.padding(.leading, 10).padding(.trailing, 14).padding(.vertical, 7).frame(minHeight: 48)
            .background { if tone != .none { LinearGradient(colors: [tone.back, .clear], startPoint: .leading, endPoint: UnitPoint(x: 0.75, y: 0.5)) } }
            .overlay(alignment: .bottom) { if !last { PK.line.frame(height: 1) } }.contentShape(Rectangle())
    }
}
private struct ListHeading: ViewModifier { func body(content: Content) -> some View { content.font(.system(size: 12)).padding(.leading, 10).padding(.trailing, 14).frame(height: 32).overlay(alignment: .bottom) { PK.line.frame(height: 1) } } }
private var chevron: some View { Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(PK.ink3).frame(maxWidth: .infinity, alignment: .trailing).accessibilityHidden(true) }

// MARK: - On your network

struct DevicesList<Menu: View>: View {
    let reading: DevicesReading, tabs: PKBar<AroundWhere.Devices>, open: (String) -> Void
    @ViewBuilder let menu: (String) -> Menu
    @State private var query = ""
    @State private var show = DevicesReading.Whose.all
    @State private var by = DevicesReading.Column.device
    @State private var width: CGFloat = 860

    var body: some View {
        let r = reading, all = r.here(nil).count, rows = r.list(show, query, by: by), wide = width > 700
        if r.state == .shared {
            PKPage(PulsePage.devices.title, r.subtitle(nil), tabs: tabs) { DeviceNote("list.bullet", "No list here", "Pulse keeps no list here", "You share this Wi-Fi with strangers. A device shows up only when it does something to this Mac.") }
        } else {
            PKPage(PulsePage.devices.title, r.subtitle(nil), tabs: tabs) {
                PKSearch(tool: "Name or address", text: $query, width: wide ? 210 : 170)
                PKSegmented(filters(r, all), selection: $show, tool: true)
            } content: {
                VStack(alignment: .leading, spacing: 10) {
                    if rows.isEmpty { empty(all) } else {
                        let weights: [CGFloat] = [1.5, 1.05, 0.65] + (wide ? [0.8, 0.85] : [])
                        PKCard {
                            ListColumns(weights: weights) {
                                ListHead(title: "Device", id: .device, by: $by, first: true); ListHead(title: "Whose it is", id: .whose, by: $by); ListHead(title: "Maker", id: .maker, by: $by)
                                if wide { ListHead(title: "First seen", id: .first, by: $by); ListHead(title: "Address", id: .address, by: $by) }
                                Color.clear.frame(height: 1)
                            }
                            .modifier(ListHeading())
                            ForEach(rows) { i in
                                Button { open(i.id) } label: { line(i, weights, wide, last: i.id == rows.last?.id) }.buttonStyle(PKRowButtonStyle()).accessibilityHint("Opens details").contextMenu { menu(i.id) }
                            }
                        }
                        Text("Right click a device to flag it. Flagged devices stay at the top.").font(.system(size: 12)).foregroundStyle(PK.ink2).padding(.horizontal, 2)
                    }
                }
            }
            .kept("devices.find", $query).kept("devices.whose", $show).kept("devices.by", $by)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        }
    }

    /// Guests have a filter of their own once there is one.
    private func filters(_ r: DevicesReading, _ all: Int) -> [(DevicesReading.Whose, String)] {
        let guests = r.list(.guests).count, flagged = r.list(.flagged).count, new = r.list(.new).count
        return [(.all, "All \(all)")] + (flagged > 0 || show == .flagged ? [(.flagged, "Flagged \(flagged)")] : []) + (new > 0 || flagged == 0 || show == .new ? [(.new, "New \(new)")] : []) + [ (.yours, "Yours \(r.list(.yours).count)")] + (guests > 0 || show == .guests ? [(.guests, "Guests \(guests)")] : []) + [(.open, "Not said yet \(r.list(.open).count)")]
    }

    private func line(_ i: DevicesReading.Item, _ weights: [CGFloat], _ wide: Bool, last: Bool) -> some View {
        let d = i.device, flagged = i.mark == .flagged, tone: AroundTone = i.warm || flagged ? .warm : i.mark == .new ? .say : .none, whose = AroundText.whose(d)
        return ListColumns(weights: weights) {
            ListName(picture: i.picture, name: i.name, sub: i.look ?? (flagged ? i.news.first.flatMap { DeviceStory.news($0, now: reading.now) } ?? "It opened nothing so far" : AroundText.what(d)), tone: tone, plain: flagged && !i.warm)
            if let f = d.flag { ListFlag(text: "By you, \(Calendar.current.isDate(f.at, inSameDayAs: reading.now) ? "today" : AlertWords.day(f.at, now: reading.now))") } else { ListWhose(title: whose ?? "Not said yet", why: DevicesReading.why(d), ok: whose != nil) }
            ListCell(d.hidden ? "Hidden" : d.maker ?? "Unknown")
            if wide { ListCell(Calendar.current.isDate(d.first, inSameDayAs: reading.now) ? "Today, \(NetText.clock(d.first))" : AlertWords.day(d.first, now: reading.now)); ListCell(d.ip) }
            chevron
        }
        .modifier(ListLine(tone: tone, last: last)).accessibilityElement(children: .combine)
    }

    @ViewBuilder private func empty(_ all: Int) -> some View {
        let q = query.trimmingCharacters(in: .whitespaces)
        DeviceNote("magnifyingglass", "0 of \(all)", q.isEmpty ? "Nothing to show" : "Nothing is called \u{201C}\(q.count > 24 ? q.prefix(22) + "\u{2026}" : q)\u{201D}", q.isEmpty ? "No device fits this choice." : "Look for a name, a maker or an address.") { Button("Show all \(all)") { query = ""; show = .all }.buttonStyle(.pk) }
    }
}

// MARK: - Near you

struct AirList<Menu: View>: View {
    let reading: AirReading, tabs: PKBar<AroundWhere.Air>, open: (AirReading.Line) -> Void
    @ViewBuilder let menu: (String) -> Menu
    @State private var query = ""
    @State private var show = AirReading.Whose.all
    @State private var by = AirReading.Column.device
    @State private var everyone = false
    @State private var width: CGFloat = 860

    var body: some View {
        let r = reading, wide = width > 700, rows = r.list(show, query, by: by, everyone: everyone), rest = r.passing(show, query), total = r.yours + r.othersCount
        PKPage(PulsePage.bluetooth.title, r.nearSubtitle, tabs: tabs) {
            PKSearch(tool: "Name", text: $query, width: wide ? 210 : 170)
            PKSegmented([(.all, "All \(total)"), (.yours, "Yours \(r.yours)"), (.others, "Not yours \(r.othersCount)")], selection: $show, tool: true)
        } content: {
            VStack(alignment: .leading, spacing: 10) {
                if rows.isEmpty, rest == 0 { empty(total) } else {
                    let weights: [CGFloat] = [1.4, 1.1, 1.0] + (wide ? [0.8] : [])
                    PKCard {
                        ListColumns(weights: weights) {
                            ListHead(title: "Device", id: .device, by: $by, first: true); ListHead(title: "Whose it is", id: .whose, by: $by); ListHead(title: "How near", id: .near, by: $by)
                            if wide { ListHead(title: "Heard", id: .heard, by: $by) }
                            Color.clear.frame(height: 1)
                        }
                        .modifier(ListHeading())
                        ForEach(rows) { l in
                            Button { open(l) } label: { line(l, weights, wide, last: rest == 0 && l.id == rows.last?.id) }.buttonStyle(PKRowButtonStyle()).accessibilityHint("Opens details").contextMenu { menu(l.goal) }
                        }
                        if rest > 0 { others(rest) }
                    }
                    Text("How near is a guess from the signal strength. Walls make things look further away.").font(.system(size: 12)).foregroundStyle(PK.ink2).padding(.horizontal, 2)
                }
            }
        }
        .kept("air.find", $query).kept("air.whose", $show).kept("air.by", $by).kept("air.everyone", $everyone)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private func line(_ l: AirReading.Line, _ weights: [CGFloat], _ wide: Bool, last: Bool) -> some View {
        ListColumns(weights: weights) {
            ListName(picture: l.picture, name: l.name, sub: l.sub, tone: l.warm || l.flagged != nil ? .warm : .none, plain: !l.warm)
            if let f = l.flagged { ListFlag(text: "By you, \(Calendar.current.isDate(f, inSameDayAs: reading.now) ? "today" : AlertWords.day(f, now: reading.now))") } else { ListWhose(title: l.title, why: wide ? l.why : l.short, ok: l.ok, ask: l.ask) }
            HStack(spacing: 9) { NearBars(level: l.level, warm: l.warm); Text(AirReading.words[l.level - 1]).font(.system(size: 13)).foregroundStyle(PK.ink).lineLimit(1) }.frame(maxWidth: .infinity, alignment: .leading)
            if wide { ListCell(l.heard) }
            chevron
        }
        .modifier(ListLine(tone: l.warm || l.flagged != nil ? .warm : .none, last: last)).accessibilityElement(children: .combine)
    }

    private func others(_ n: Int) -> some View {
        HStack(spacing: 12) {
            PKTile("dot.radiowaves.left.and.right", size: 34)
            VStack(alignment: .leading, spacing: 0) {
                Text(n == 1 ? "1 other is just passing by" : "\(n) others are just passing by").font(.system(size: 13, weight: .semibold)).foregroundStyle(PK.ink)
                Text("Phones, watches and headphones without a name. Pulse forgets them when they leave.").font(.system(size: 12)).foregroundStyle(PK.ink2).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(everyone ? "Hide them" : "Show them") { everyone.toggle() }.buttonStyle(.pk)
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
    }

    @ViewBuilder private func empty(_ all: Int) -> some View {
        let q = query.trimmingCharacters(in: .whitespaces)
        if all == 0 { DeviceNote("dot.radiowaves.left.and.right", "Listening", "Nothing is near you", "No device sent a signal in the last minute.") } else {
            DeviceNote("magnifyingglass", "0 of \(all)", q.isEmpty ? "Nothing to show" : "Nothing is called \u{201C}\(q.count > 24 ? q.prefix(22) + "\u{2026}" : q)\u{201D}", q.isEmpty ? "No device fits this choice." : "Look for another name. Most devices that pass by have none.") { Button("Show all \(all)") { query = ""; show = .all }.buttonStyle(.pk) }
        }
    }
}

private struct NearBars: View {
    let level: Int, warm: Bool
    var body: some View { HStack(alignment: .bottom, spacing: 2.5) { ForEach(0..<4, id: \.self) { k in RoundedRectangle(cornerRadius: 1.5).fill(k < level ? warm ? PKTone.watch.ink : PK.pair(0x00958c, 0x5df0d8) : PK.line).frame(width: 4, height: 5 + CGFloat(k) * 3.3) } }.frame(height: 15, alignment: .bottom).accessibilityHidden(true) }
}
