import SwiftUI

/// One widget: a card, or a thin strip.
struct PinView: View {
    let kind: PinKind; @ObservedObject var look: PinLook; let top: TopModel, network: NetPinModel, acts: PinActs
    var size: (CGSize) -> Void = { _ in }

    var body: some View {
        Group {
            switch (kind, look.strip) {
            case (.processes, false): ProcessCard(top: top, over: look.over, acts: acts)
            case (.processes, true): ProcessStrip(top: top, over: look.over, acts: acts)
            case (.network, false): NetworkCard(net: network, over: look.over, acts: acts)
            case (.network, true): NetworkStrip(net: network, over: look.over, acts: acts)
            }
        }
        .fixedSize().onGeometryChange(for: CGSize.self) { $0.size } action: { size($0) }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain).accessibilityLabel("\(kind.title), pinned\(look.strip ? " as a strip" : "")")
        .accessibilityAction(named: "Unpin", acts.unpin).accessibilityAction(named: look.strip ? "Show as a card" : "Show as a strip", acts.turn).accessibilityAction(named: "Open in Pulse", acts.open)
    }
}

enum PinInk {
    static let edge = PK.pair(0x0c7e76, 0.27, 0x75ffe4, 0.27), wrong = PK.pair(0xd97a2b, 0.6, 0xffb574, 0.6), back = PK.pair(0xfbfdff, 0.95, 0x0c1520, 0.95), aqua = PK.pair(0x0c7e76, 0.086, 0x75ffe4, 0.086), warm = PK.pair(0xd97a2b, 0.086, 0xffb574, 0.086)
    static let free = PK.pair(0xd5e0e8, 0x1d2a39), amber = PK.pair(0xd97a2b, 0xffb574)
}
private extension View {
    func pinSurface(_ r: CGFloat, wrong: Bool) -> some View {
        let s = RoundedRectangle(cornerRadius: r, style: r == 16 ? .circular : .continuous)
        return background { s.fill(PinInk.back).overlay(s.fill(LinearGradient(colors: [wrong ? PinInk.warm : PinInk.aqua, .clear], startPoint: .topLeading, endPoint: UnitPoint(x: 0.7, y: 0.6)))) }
            .overlay(s.strokeBorder(wrong ? PinInk.wrong : PinInk.edge)).contentShape(s).foregroundStyle(PK.ink).font(.system(size: 12.5))
    }
}

// MARK: - The four buttons

private struct PinControls: View {
    let strip: Bool, acts: PinActs
    var body: some View {
        HStack(spacing: strip ? 5 : 6) {
            button("Unpin", acts.unpin) { sign("xmark") }
            button(strip ? "Show as a card" : "Show as a strip", acts.turn) { PinShape(card: strip).stroke(style: StrokeStyle(lineWidth: 1.2, lineJoin: .round)).frame(width: strip ? 8 : 10.5, height: strip ? 10.5 : 5) }
            button("Open in Pulse", acts.open) { sign("arrow.up.left.and.arrow.down.right") }
            button("Options", acts.options) { sign("ellipsis") }
        }
    }
    private func sign(_ n: String) -> some View { Image(systemName: n).font(.system(size: 10.5, weight: .medium)) }
    private func button<V: View>(_ t: String, _ act: @escaping () -> Void, @ViewBuilder _ v: () -> V) -> some View {
        Button(action: act) { v().frame(width: 26, height: 24).background(PK.btn, in: RoundedRectangle(cornerRadius: 7, style: .continuous)).contentShape(Rectangle()) }.buttonStyle(PinPress()).help(t).accessibilityLabel(t)
    }
}
private struct PinPress: ButtonStyle {
    @State private var over = false
    func makeBody(configuration c: Configuration) -> some View { c.label.brightness(over ? 0.06 : 0).opacity(c.isPressed ? 0.6 : 1).onHover { over = $0 } }
}
/// A card or a strip, as an icon.
private struct PinShape: Shape {
    let card: Bool
    func path(in r: CGRect) -> Path { var p = Path(r); if card { p.move(to: CGPoint(x: r.minX, y: r.minY + r.height * 0.32)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY + r.height * 0.32)) }; return p }
}

// MARK: - Cards

private struct CardShell<Content: View>: View {
    let title: String, over: Bool, wrong: Bool, acts: PinActs
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) { if over { PinControls(strip: false, acts: acts) } else { PulseLogo(size: 17); Text(title).font(.system(size: 13, weight: .semibold)).accessibilityAddTraits(.isHeader) } }.frame(height: 26)
            content
        }
        .padding(EdgeInsets(top: 9, leading: 12, bottom: 10, trailing: 12)).frame(width: 282, alignment: .leading).pinSurface(18, wrong: wrong)
    }
}

private struct PinTrouble: View {
    let title: String, text: String, button: String, act: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 13)).frame(width: 16, height: 16).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: title).fontWeight(.semibold).lineLimit(2); Text(verbatim: text).font(.system(size: 12)).lineLimit(2)
                Button(action: act) { Text(button).font(.system(size: 12, weight: .semibold)).foregroundStyle(PK.amberBg).padding(.horizontal, 11).frame(height: 24).background(PK.amberInk, in: Capsule(style: .circular)) }.buttonStyle(PinPress()).padding(.top, 6)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(PK.amberInk).padding(.horizontal, 10).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
        .background(PK.amberBg, in: RoundedRectangle(cornerRadius: 11, style: .continuous)).padding(.top, 6).padding(.bottom, 4)
    }
}

/// Five apps with two numbers each.
private struct PinTable: View {
    struct Row: Identifiable { let id: String, name: String, color: Color, a: String, b: String; var wrong = false }
    let heads: (String, String), widths: (CGFloat, CGFloat), rows: [Row], open: (String) -> Void
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("App").foregroundStyle(PK.ink3).frame(maxWidth: .infinity, alignment: .leading)
                Text(heads.0).fontWeight(.semibold).frame(width: widths.0, alignment: .trailing); Text(heads.1).foregroundStyle(PK.ink3).frame(width: widths.1, alignment: .trailing)
            }
            .font(.system(size: 11.5)).padding(.top, 5).frame(height: 19 + 5).overlay(alignment: .top) { PK.line.frame(height: 1) }.padding(.top, 5).accessibilityHidden(true)
            ForEach(rows) { r in
                Button { open(r.id) } label: {
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 3).fill(r.color).frame(width: 9, height: 9)
                        Text(verbatim: r.name).fontWeight(.medium).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                        Text(r.a).fontWeight(.semibold).frame(width: widths.0, alignment: .trailing)
                        Text(r.b).fontWeight(r.wrong ? .semibold : .medium).foregroundStyle(r.wrong ? PK.amberInk : PK.ink2).frame(width: widths.1, alignment: .trailing)
                    }
                    .foregroundStyle(r.wrong ? PK.amberInk : PK.ink).monospacedDigit().lineLimit(1).minimumScaleFactor(0.85).frame(height: 25).contentShape(Rectangle())
                }
                .buttonStyle(PinRowLook()).accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton).accessibilityLabel("\(r.name): \(heads.0) \(r.a), \(heads.1) \(r.b)").accessibilityHint("Opens it in Pulse").accessibilityAction { open(r.id) }
            }
            // Its height does not change while someone works next to it.
            if rows.count < 5 { Color.clear.frame(height: CGFloat(5 - rows.count) * 25) }
        }
    }
}
private struct PinRowLook: ButtonStyle {
    @State private var over = false
    func makeBody(configuration c: Configuration) -> some View { c.label.background { RoundedRectangle(cornerRadius: 7, style: .continuous).fill(PK.ink.opacity(c.isPressed ? 0.1 : over ? 0.06 : 0)).padding(.horizontal, -5) }.onHover { over = $0 } }
}

private struct PinBones: View {
    let failed: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            bone(180, 16); ForEach([237, 217, 232, 196, 227], id: \.self) { bone($0, 9) }
        }
        .padding(.top, 14).padding(.bottom, 8).overlay { if failed { Text("macOS does not answer. Pulse keeps trying.").foregroundStyle(PK.ink2).multilineTextAlignment(.center).padding(8).background(PinInk.back, in: RoundedRectangle(cornerRadius: 8)) } }
        .accessibilityElement(children: .ignore).accessibilityLabel(failed ? "macOS does not answer. Pulse keeps trying." : "Reading")
    }
    private func bone(_ w: CGFloat, _ h: CGFloat) -> some View { RoundedRectangle(cornerRadius: 5).fill(PK.blue.opacity(0.14)).frame(width: w, height: h) }
}

private struct ProcessCard: View {
    @ObservedObject var top: TopModel; let over: Bool, acts: PinActs
    var body: some View {
        let f = top.facts
        CardShell(title: PinKind.processes.title, over: over, wrong: f?.stuck != nil, acts: acts) {
            if let f {
                if let s = f.stuck { PinTrouble(title: "\(s.name) seems stuck", text: "One core busy for \(AlertWords.span(f.at.timeIntervalSince(s.since)))", button: "Show it") { acts.app(s.app) } } else {
                    HStack(spacing: 8) {
                        big(f.cpuRing, f, "\(Int((f.share * 100).rounded()))%", "CPU")
                        big(f.memoryRing, f, f.mac.total > 0 ? TopWords.whole(f.mac.used) : "Unknown", f.mac.total > 0 ? "of \(TopWords.whole(f.mac.total))" : "Memory")
                    }
                    .padding(.top, 5).padding(.bottom, 1)
                }
                PinTable(heads: ("CPU", "Memory"), widths: (44, 58), rows: f.busiest.map { r in .init(id: r.id, name: r.app.name, color: r.stuck ? PinInk.amber : TopPalette.color(r.slot), a: Fmt.cpu(r.app.cpu), b: TopWords.size(r.app.memory), wrong: r.stuck) }, open: acts.app)
            } else { PinBones(failed: top.failed) }
        }
    }
    private func big(_ ring: [TopFacts.Slice], _ f: TopFacts, _ a: String, _ b: String) -> some View {
        HStack(spacing: 9) {
            PinRing(slices: ring.map { s in (s.from, s.to, color(s.kind, f)) }).frame(width: 42, height: 42)
            VStack(alignment: .leading, spacing: 0) { Text(a).font(.system(size: 17, weight: .bold)).kerning(-0.4).monospacedDigit().frame(height: 20); Text(b).font(.system(size: 11.5)).foregroundStyle(PK.ink2).frame(height: 14) }.lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .ignore).accessibilityLabel("\(b == "CPU" ? "CPU" : "Memory") \(a)\(b == "CPU" ? "" : " \(b)")")
    }
    private func color(_ k: TopFacts.Slice.Kind, _ f: TopFacts) -> Color {
        switch k { case .free: PinInk.free; case .other: TopPalette.other; case .app(let id): f.rows.first { $0.id == id }.map { $0.stuck ? PinInk.amber : TopPalette.color($0.slot) } ?? TopPalette.other }
    }
}

/// The big ring, very small.
private struct PinRing: View {
    let slices: [(from: Double, to: Double, color: Color)]
    var body: some View {
        Canvas { c, size in
            let r = 16.5 * size.width / 42, w = 7 * size.width / 42, mid = CGPoint(x: size.width / 2, y: size.height / 2), gap = 1.1 / (2 * .pi * r)
            for s in slices where s.to - s.from > 0.002 {
                let cut = min(gap / 2, (s.to - s.from) / 4)
                c.stroke(Path { $0.addArc(center: mid, radius: r, startAngle: .degrees(-90 + 360 * (s.from + cut)), endAngle: .degrees(-90 + 360 * (s.to - cut)), clockwise: false) }, with: .color(s.color), lineWidth: w)
            }
        }
        .accessibilityHidden(true)
    }
}

private struct NetworkCard: View {
    @ObservedObject var net: NetPinModel; let over: Bool, acts: PinActs
    var body: some View {
        let f = net.facts
        CardShell(title: PinKind.network.title, over: over, wrong: f?.trouble != nil, acts: acts) {
            if let f {
                switch f.trouble {
                case .offline(let since, let link): PinTrouble(title: "No internet", text: "\(since.map { "Since \(NetText.clock($0)). " } ?? "")\(link)", button: "Find the cause", act: acts.test)
                case .odd(let app, let name, let rate, let place): PinTrouble(title: "\(name) sends to a new place", text: "\(NetFacts.rate(rate)) to \(place)", button: "Show it") { acts.app(app) }
                case nil:
                    HStack(spacing: 8) { big("↓", PK.down, f.down, "Down"); big("↑", PK.up, f.up, "Up") }.padding(.top, 5).padding(.bottom, 1)
                    PinChart(past: net.past).frame(width: 258, height: 34).padding(.top, 5)
                }
                if !f.stopped { PinTable(heads: ("Down", "Up"), widths: (62, 62), rows: f.rows.map { r in .init(id: r.id, name: r.name, color: r.odd ? PinInk.amber : TopPalette.color(r.slot), a: NetFacts.rate(r.down), b: NetFacts.rate(r.up), wrong: r.odd) }, open: acts.app) }
            } else { PinBones(failed: net.failed) }
        }
    }
    private func big(_ arrow: String, _ c: Color, _ v: UInt64, _ t: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            (Text(arrow).foregroundStyle(c) + Text(" \(NetFacts.rate(v))")).font(.system(size: 17, weight: .bold)).kerning(-0.4).monospacedDigit().frame(height: 20)
            Text(t).font(.system(size: 11.5)).foregroundStyle(PK.ink2).frame(height: 14)
        }
        .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .ignore).accessibilityLabel("\(t) \(NetFacts.rate(v))")
    }
}

/// Down and up over the past minute, the newest on the right.
private struct PinChart: View {
    let past: [NetPinModel.Moment]
    var body: some View {
        Canvas { c, size in
            guard let end = past.last?.at, past.count > 1 else { return }
            let most = max(20_000, past.map { max($0.down, $0.up) }.max() ?? 0)
            func line(_ v: (NetPinModel.Moment) -> Double) -> Path {
                Path { p in for (i, m) in past.enumerated() { let at = CGPoint(x: size.width * (1 - end.timeIntervalSince(m.at) / 60), y: size.height - 1 - (size.height - 3) * v(m) / most); if i == 0 { p.move(to: at) } else { p.addLine(to: at) } } }
            }
            let down = line(\.down), first = size.width * (1 - end.timeIntervalSince(past[0].at) / 60)
            var area = down; area.addLine(to: CGPoint(x: size.width, y: size.height)); area.addLine(to: CGPoint(x: first, y: size.height)); area.closeSubpath()
            c.fill(area, with: .color(PK.down.opacity(0.16)))
            for (p, color) in [(down, PK.down), (line(\.up), PK.up)] { c.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round)) }
        }
        .clipped().accessibilityElement().accessibilityLabel("Down and up, past minute")
    }
}

// MARK: - Strips

private struct StripShell<Content: View>: View {
    let over: Bool, wrong: Bool, acts: PinActs
    @ViewBuilder var content: Content
    var body: some View {
        HStack(spacing: 11) { if over { PinControls(strip: true, acts: acts) } else { PulseLogo(size: 17) }; content }
            .lineLimit(1).monospacedDigit().fixedSize().padding(.leading, over ? 5 : 10).padding(.trailing, 14).frame(height: 32).pinSurface(16, wrong: wrong)
    }
}
private struct StripApp: View {
    let id: String, name: String, color: Color, text: String, wrong: Bool, open: (String) -> Void
    var body: some View {
        Rectangle().fill(PK.line).frame(width: 1, height: 14)
        Button { open(id) } label: {
            HStack(spacing: 7) { RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 9, height: 9); Text(verbatim: Self.short(name)).fontWeight(.semibold); Text(text) }.foregroundStyle(wrong ? PK.amberInk : PK.ink).contentShape(Rectangle())
        }
        .buttonStyle(PinPress()).accessibilityLabel("\(name) \(text)").accessibilityHint("Opens it in Pulse")
    }
    static func short(_ n: String) -> String { n.count <= 22 ? n : "\(n.prefix(12))…\(n.suffix(8))" }
}

private struct ProcessStrip: View {
    @ObservedObject var top: TopModel; let over: Bool, acts: PinActs
    var body: some View {
        let f = top.facts, row = f?.stuck.flatMap { s in f?.rows.first { $0.id == s.app } } ?? f?.busiest.first
        StripShell(over: over, wrong: f?.stuck != nil, acts: acts) {
            if let f {
                Text("CPU ").foregroundStyle(PK.ink2) + Text("\(Int((f.share * 100).rounded()))%").fontWeight(.semibold)
                if f.mac.total > 0 { let u = TopWords.whole(f.mac.used), t = TopWords.whole(f.mac.total); Text(u.hasSuffix(" GB") && t.hasSuffix(" GB") ? String(u.dropLast(3)) : u).fontWeight(.semibold) + Text(" of \(t)").foregroundStyle(PK.ink2) }
                if let row { StripApp(id: row.id, name: row.app.name, color: row.stuck ? PinInk.amber : TopPalette.color(row.slot), text: row.stuck ? "stuck" : Fmt.cpu(row.app.cpu), wrong: row.stuck, open: acts.app) }
            } else { Text(top.failed ? "Not read" : "Reading").foregroundStyle(PK.ink2) }
        }
    }
}

private struct NetworkStrip: View {
    @ObservedObject var net: NetPinModel; let over: Bool, acts: PinActs
    var body: some View {
        let f = net.facts
        StripShell(over: over, wrong: f?.trouble != nil, acts: acts) {
            if let f {
                if f.stopped {
                    Button(action: acts.test) { HStack(spacing: 7) { RoundedRectangle(cornerRadius: 3).fill(PinInk.amber).frame(width: 9, height: 9); Text("No internet").fontWeight(.semibold) }.foregroundStyle(PK.amberInk).contentShape(Rectangle()) }.buttonStyle(PinPress()).accessibilityHint("Finds the cause")
                } else {
                    (Text("↓").foregroundStyle(PK.down) + Text(" \(NetFacts.rate(f.down))")).fontWeight(.semibold); (Text("↑").foregroundStyle(PK.up) + Text(" \(NetFacts.rate(f.up))")).fontWeight(.semibold)
                    if let r = f.rows.first, r.total > 0 { StripApp(id: r.id, name: r.name, color: r.odd ? PinInk.amber : TopPalette.color(r.slot), text: r.odd ? "new place" : NetFacts.rate(r.total), wrong: r.odd, open: acts.app) }
                }
            } else { Text(net.failed ? "Not read" : "Reading").foregroundStyle(PK.ink2) }
        }
    }
}

// MARK: - Pin to screen

/// In the row of controls of a page. Pressed while it is pinned.
struct PinButton: View {
    let kind: PinKind; @ObservedObject var pins: PinCenter; var height: CGFloat = 32
    var body: some View { let on = pins.isOn(kind); Button { pins.turn(kind) } label: { Text(on ? "Pinned" : "Pin to screen") }.buttonStyle(PinToggleLook(on: on, height: height)).help(on ? "Takes it off the screen" : "\(kind.title) stays in front of your other windows").accessibilityAddTraits(on ? .isSelected : []) }
}
/// In the menu, below Vitals.
struct PinMenuRow: View {
    @ObservedObject var pins: PinCenter
    /// Closes the menu, which would cover the new widget.
    var close: () -> Void = {}
    var body: some View {
        HStack(spacing: 8) {
            Text("Pin to screen").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(PK.ink2).padding(.trailing, 4)
            ForEach(PinKind.allCases, id: \.self) { k in
                let on = pins.isOn(k), name = k == .processes ? "Processes" : "Network"
                Button { press(k) } label: { Text(name) }.buttonStyle(PinToggleLook(on: on, height: 26, small: true)).accessibilityLabel("Pin \(name) to the screen").accessibilityAddTraits(on ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 2)
    }
    func press(_ k: PinKind) { pins.turn(k); if pins.isOn(k) { close() } }
}
private struct PinToggleLook: ButtonStyle {
    let on: Bool, height: CGFloat; var small = false
    @State private var over = false
    func makeBody(configuration c: Configuration) -> some View {
        let s = Capsule(style: .circular)
        HStack(spacing: small ? 5 : 7) { PKIcon(on ? "pin.fill" : "pin", size: small ? 10.5 : 13).foregroundStyle(PK.blue); c.label.font(.system(size: small ? 12 : 13, weight: .semibold)).foregroundStyle(on ? PK.blue : PK.ink).lineLimit(1).fixedSize() }
            .padding(.leading, small ? 7 : 11).padding(.trailing, small ? 12 : 15).frame(height: height)
            .background { s.fill(on ? PK.greenBg : PK.btn).overlay(s.fill(PK.ink.opacity(over ? 0.05 : 0))).overlay(s.strokeBorder(on ? PK.pair(0x0c7e76, 0.47, 0x75ffe4, 0.47) : small ? PK.line : PK.edge)) }
            .opacity(c.isPressed ? 0.7 : 1).contentShape(s).onHover { over = $0 }
    }
}
