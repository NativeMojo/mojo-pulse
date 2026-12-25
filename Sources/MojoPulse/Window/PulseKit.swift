import AppKit
import SwiftUI

/// The parts every screen in the Pulse window is made from. The values come
/// from the signed-off Halo design (2026-12-23), so change them only with a new
/// mockup. The menu bar menu uses them too. Screens use these pieces instead of styling things themselves.
enum PK {
    static func pair(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? ns(dark) : ns(light) })
    }
    static func hex(_ v: UInt32) -> Color { Color(nsColor: ns(v)) }
    private static func ns(_ v: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }

    static func pair(_ light: UInt32, _ la: CGFloat, _ dark: UInt32, _ da: CGFloat) -> Color {
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? ns(dark).withAlphaComponent(da) : ns(light).withAlphaComponent(la) })
    }

    // Surfaces
    static let bg = pair(0xf4f9fc, 0x080e17), card = pair(0xfcfeff, 0x101924), side = pair(0xf0f6f9, 0x0b111b)
    static let line = pair(0xd3e0e8, 0x243240), edge = pair(0x9fb6c4, 0x3a4c60), track = pair(0xd9e6ee, 0x223142), btn = pair(0xe3edf3, 0x1b2736)
    static let segOn = pair(0xfcfeff, 0x24344a), soft = pair(0xd5f0ed, 0x142f33)
    // Halo's light: a tint in a corner, a glow along an edge, two fields behind the page
    static let tint = pair(0x009e98, 0.07, 0x69f8df, 0.08), glow = pair(0x0c7e76, 0.25, 0x75ffe4, 0.3)
    static let sky = pair(0xa3edee, 0.44, 0x105968, 0.36), ice = pair(0xc3d9ff, 0.5, 0x252a65, 0.32), grid = pair(0x172f47, 0.14, 0xc3ddff, 0.15)
    // Text, strongest first
    static let ink = pair(0x101e31, 0xf1f6fd), ink2 = pair(0x3a5267, 0xbecbdb), ink3 = pair(0x506579, 0x98abc0)
    // Selection and series colors. `onSel` is text on top of `sel`.
    static let sel = pair(0x006d69, 0x82f6de), onSel = pair(0xffffff, 0x062320), blue = pair(0x006964, 0x83f5df), down = pair(0x2f7fd0, 0x74b6ff)
    static let up = pair(0x7752ad, 0xbf9ef9), teal = pair(0x008a89, 0x44efd5)
    // Meaning: amber = worth a look, red = serious, green = fine
    static let amber = pair(0xd07a35, 0xffbb83), amberInk = pair(0x8a4213, 0xffc899), amberBg = pair(0xfbeadd, 0x3a281c)
    static let red = pair(0xc23a50, 0xff8194), redInk = pair(0x9a2438, 0xffa3b1), redBg = pair(0xfbe3e7, 0x421f2b)
    static let green = pair(0x0a9384, 0x54e3c6), greenInk = pair(0x00615c, 0x83f5df), greenBg = pair(0xd9f1ee, 0x142f33)
    static let grayBg = pair(0xe3edf3, 0x1b2736)
    // The maps keep one night palette in light and dark
    static let sea = hex(0x07121c), land = hex(0x1d3a4a)
}

enum PKTone {
    case ok, watch, serious, neutral
    var fill: Color { switch self { case .ok: PK.green; case .watch: PK.amber; case .serious: PK.red; case .neutral: PK.ink3 } }
    var bg: Color { switch self { case .ok: PK.greenBg; case .watch: PK.amberBg; case .serious: PK.redBg; case .neutral: PK.grayBg } }
    var ink: Color { switch self { case .ok: PK.greenInk; case .watch: PK.amberInk; case .serious: PK.redInk; case .neutral: PK.ink2 } }
}

// MARK: - Icons

/// An SF Symbol, or one of the marks SF Symbols does not have: Bluetooth,
/// Pulse's own line, and "flow", one point fanning out to three.
struct PKIcon: View {
    let name: String
    var size: CGFloat = 14
    init(_ name: String, size: CGFloat = 14) { self.name = name; self.size = size }
    var body: some View {
        Group {
            if name == "bluetooth" {
                BluetoothMark().stroke(style: StrokeStyle(lineWidth: max(1.2, size / 10), lineCap: .round, lineJoin: .round))
                    .frame(width: size * 0.62, height: size)
            } else if name == "pulse" {
                PulseLine().stroke(style: StrokeStyle(lineWidth: max(1.2, size / 11), lineCap: .round, lineJoin: .round)).frame(width: size * 0.75, height: size * 0.5)
            } else if name == "flow" {
                FlowMark().stroke(style: StrokeStyle(lineWidth: max(1.2, size / 11), lineCap: .round, lineJoin: .round)).frame(width: size * 1.15, height: size)
            } else if name == "macs" {
                MacsMark().stroke(style: StrokeStyle(lineWidth: max(1.2, size / 11), lineCap: .round, lineJoin: .round)).frame(width: size * 1.19, height: size)
            } else {
                Image(systemName: name).font(.system(size: size, weight: .regular))
            }
        }
        .frame(width: size * 1.35, height: size * 1.2)
        .accessibilityHidden(true)
    }
}

private struct BluetoothMark: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path(); func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
        p.move(to: at(0, 0.25)); p.addLine(to: at(1, 0.75)); p.addLine(to: at(0.5, 1)); p.addLine(to: at(0.5, 0)); p.addLine(to: at(1, 0.25)); p.addLine(to: at(0, 0.75))
        return p
    }
}

private struct PulseLine: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.addLines([(0, 6), (4, 6), (6.5, 0), (11, 12), (13.5, 6), (18, 6)].map { CGPoint(x: r.minX + $0.0 / 18 * r.width, y: r.minY + $0.1 / 12 * r.height) })
        return p
    }
}

/// Pulse's own mark: its line in a thin Halo ring. It never takes a warning
/// color, so nobody reads it as a status.
struct PulseLogo: View {
    var size: CGFloat = 24
    var body: some View {
        let halo = LinearGradient(stops: [.init(color: Halo.Hue.aqua.color, location: 0), .init(color: Halo.Hue.ice.color, location: 0.55), .init(color: Halo.Hue.lilac.color, location: 1)], startPoint: .topLeading, endPoint: .bottomTrailing)
        ZStack {
            Circle().strokeBorder(style: StrokeStyle(lineWidth: size * 0.075)).padding(size * 0.02)
            PulseLine().stroke(style: StrokeStyle(lineWidth: size / 12, lineCap: .round, lineJoin: .round)).frame(width: size * 0.6, height: size * 0.4)
        }
        .foregroundStyle(halo).frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// Two Macs, for what this one learns from others.
private struct MacsMark: Shape {
    func path(in r: CGRect) -> Path {
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + (x - 2.5) / 19 * r.width, y: r.minY + (y - 4) / 16 * r.height) }
        let u = r.width / 19
        var p = Path()
        p.move(to: at(16, 8)); p.addArc(tangent1End: at(16, 4), tangent2End: at(10, 4), radius: 1.5 * u); p.addArc(tangent1End: at(2.5, 4), tangent2End: at(2.5, 9), radius: 1.5 * u)
        p.addArc(tangent1End: at(2.5, 14), tangent2End: at(8, 14), radius: 1.5 * u); p.addLine(to: at(9.8, 14))
        p.move(to: at(8, 14)); p.addLine(to: at(8, 17.6)); p.move(to: at(5.6, 17.6)); p.addLine(to: at(9.8, 17.6))
        p.addRoundedRect(in: CGRect(origin: at(12.6, 10.6), size: CGSize(width: 8.9 * u, height: 6.6 * r.height / 16)), cornerSize: CGSize(width: 1.3 * u, height: 1.3 * u))
        p.move(to: at(17, 17.2)); p.addLine(to: at(17, 20)); p.move(to: at(14.8, 20)); p.addLine(to: at(19.2, 20))
        return p
    }
}

private struct FlowMark: Shape {
    func path(in r: CGRect) -> Path {
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + (x - 2.5) / 19 * r.width, y: r.minY + (y - 3.8) / 16.4 * r.height) }
        let u = r.width / 19
        var p = Path()
        func ring(_ x: CGFloat, _ y: CGFloat, _ d: CGFloat) { let c = at(x, y); p.addEllipse(in: CGRect(x: c.x - d * u, y: c.y - d * u, width: 2 * d * u, height: 2 * d * u)) }
        ring(4.5, 12, 2); for y in [5.5, 12, 18.5] { ring(19.8, y, 1.7) }
        p.move(to: at(6.5, 12)); p.addLine(to: at(18, 12))
        for y in [5.5, 18.5] { p.move(to: at(10.5, 12)); p.addCurve(to: at(18, y), control1: at(14.5, 12), control2: at(14, y)) }
        return p
    }
}

struct PKDot: View {
    var color: Color; var size: CGFloat = 7
    init(_ color: Color, size: CGFloat = 7) { self.color = color; self.size = size }
    var body: some View { Circle().fill(color).frame(width: size, height: size).accessibilityHidden(true) }
}

/// The tinted square in front of an alert or event.
struct PKTile: View {
    let icon: String; var tone: PKTone = .neutral; var size: CGFloat = 30
    init(_ icon: String, _ tone: PKTone = .neutral, size: CGFloat = 30) { self.icon = icon; self.tone = tone; self.size = size }
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous).fill(tone.bg).frame(width: size, height: size)
            .overlay(PKIcon(icon, size: size * 0.48).foregroundStyle(tone.ink))
    }
}

struct PKPill: View {
    let text: String; var tone: PKTone = .neutral
    init(_ text: String, _ tone: PKTone = .neutral) { self.text = text; self.tone = tone }
    var body: some View {
        Text(text).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(tone.ink).lineLimit(1).fixedSize()
            .padding(.horizontal, 8).padding(.vertical, 2).background(tone.bg, in: Capsule(style: .circular))
    }
}

// MARK: - Buttons and controls

struct PKButtonStyle: ButtonStyle {
    enum Kind { case plain, main, link }
    var kind: Kind = .plain
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 12.5, weight: .medium)).lineLimit(1).fixedSize()
            .foregroundStyle(kind == .main ? PK.onSel : kind == .link ? PK.blue : PK.ink)
            .padding(.horizontal, kind == .link ? 4 : 13).frame(height: 28)
            .background { if kind != .link { Capsule(style: .circular).fill(kind == .main ? PK.sel : PK.btn).shadow(color: kind == .main ? PK.glow : .clear, radius: 8, y: 2).overlay(Capsule(style: .circular).strokeBorder(kind == .main ? .clear : PK.line)) } }
            .opacity(enabled ? (c.isPressed ? 0.7 : 1) : 0.45).contentShape(Rectangle())
    }
}
extension ButtonStyle where Self == PKButtonStyle {
    static var pk: PKButtonStyle { PKButtonStyle() }
    static var pkMain: PKButtonStyle { PKButtonStyle(kind: .main) }
    static var pkLink: PKButtonStyle { PKButtonStyle(kind: .link) }
}

/// A row or card that can be clicked: quiet highlight, no border.
struct PKRowButtonStyle: ButtonStyle {
    @State private var over = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.contentShape(Rectangle()).background(PK.ink.opacity(c.isPressed ? 0.08 : over ? 0.04 : 0)).onHover { over = $0 }
    }
}

struct PKSegmented<T: Hashable>: View {
    let items: [(T, String)]; @Binding var selection: T
    /// As tall as the other controls in the row under a page's title.
    var tool = false
    /// The chosen one in the page's own color, for the pages whose design has it so.
    var bright = false
    init(_ items: [(T, String)], selection: Binding<T>, tool: Bool = false, bright: Bool = false) { self.items = items; _selection = selection; self.tool = tool; self.bright = bright || tool }
    var body: some View {
        HStack(spacing: 0) {
            ForEach(items, id: \.0) { v, t in
                let on = v == selection
                Button { selection = v } label: {
                    Text(t).font(.system(size: 12.5, weight: on ? .semibold : .medium)).foregroundStyle(on ? bright ? PK.onSel : PK.ink : PK.ink2).lineLimit(1).fixedSize()
                        .padding(.horizontal, tool ? 14 : 11).frame(height: tool ? 30 : 26)
                        .background { if on { if bright { Capsule(style: .circular).fill(PK.sel).shadow(color: PK.glow, radius: tool ? 7 : 5) } else { HaloChosen() } } }.contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2).background(PK.btn, in: Capsule(style: .circular)).overlay(Capsule(style: .circular).strokeBorder(tool ? PK.edge : PK.line))
    }
}

struct PKSearch: View {
    let prompt: String; @Binding var text: String; var width: CGFloat = 220
    /// In the row under a page's title it looks like a field, not like a gap in the page.
    var tool = false
    init(_ prompt: String, text: Binding<String>, width: CGFloat = 220) { self.prompt = prompt; _text = text; self.width = width }
    init(tool prompt: String, text: Binding<String>) { self.init(prompt, text: text, width: 250); tool = true }
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: tool ? 10 : 8, style: .continuous)
        HStack(spacing: tool ? 8 : 6) {
            PKIcon("magnifyingglass", size: tool ? 13 : 12).foregroundStyle(PK.ink3)
            TextField(prompt, text: $text).textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(PK.ink)
            if !text.isEmpty {
                Button { text = "" } label: { PKIcon("xmark.circle.fill", size: 12).foregroundStyle(PK.ink3) }.buttonStyle(.plain).accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, tool ? 11 : 9).frame(width: width, height: tool ? 34 : 30)
        .background(tool ? PK.card : PK.btn, in: shape).overlay { if tool { shape.strokeBorder(PK.edge) } }
    }
}

struct PKSwitch: View {
    let label: String; @Binding var isOn: Bool
    var body: some View { Toggle(label, isOn: $isOn).toggleStyle(HaloSwitchStyle()).accessibilityLabel(label) }
}

/// A switch that lights up. Every "on" is the same color, whatever its group.
private struct HaloSwitchStyle: ToggleStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var still
    func makeBody(configuration c: Configuration) -> some View {
        Button { withAnimation(still ? nil : .snappy(duration: 0.18)) { c.isOn.toggle() } } label: {
            ZStack(alignment: c.isOn ? .trailing : .leading) {
                Capsule(style: .circular).fill(PK.pair(0x8497a6, 0x4a5a6c))
                Capsule(style: .circular).fill(LinearGradient(colors: [Halo.Hue.aqua.color, Halo.Hue.ice.color], startPoint: .leading, endPoint: .trailing)).opacity(c.isOn ? 1 : 0)
                Circle().fill(c.isOn ? PK.onSel : .white).frame(width: 18, height: 18).padding(2)
            }
            .frame(width: 38, height: 22).shadow(color: c.isOn ? PK.glow : .clear, radius: 6).contentShape(Capsule(style: .circular))
        }
        .buttonStyle(.plain).opacity(enabled ? 1 : 0.45)
        .accessibilityRepresentation { Toggle(isOn: c.$isOn) { c.label } }
    }
}

// MARK: - Page layout

struct PKSection<Content: View>: View {
    let title: String; var note: String
    /// Goes to the full list behind this section.
    var link: (() -> Void)?
    @ViewBuilder var content: Content
    init(_ title: String, note: String = "", link: (() -> Void)? = nil, @ViewBuilder content: () -> Content) { self.title = title; self.note = note; self.link = link; self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(title).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(PK.ink).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if let link, !note.isEmpty { Button(action: link) { Text(note).font(.system(size: 12.5, weight: .medium)).foregroundStyle(PK.blue).contentShape(Rectangle()) }.buttonStyle(.plain) }
                else if !note.isEmpty { Text(note).font(.system(size: 12)).foregroundStyle(PK.ink2) }
            }
            .padding(.horizontal, 2)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A raised panel. Rows go straight in; charts add `.padding`.
struct PKCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }.frame(maxWidth: .infinity, alignment: .leading).haloSurface()
    }
}

/// Lays columns side by side, or stacked when the window is narrow.
struct PKColumns<Content: View>: View {
    var minWidth: CGFloat = 300
    @ViewBuilder var content: Content
    var body: some View { LazyVGrid(columns: [GridItem(.adaptive(minimum: minWidth), spacing: 18, alignment: .top)], alignment: .leading, spacing: 18) { content } }
}

/// One line in a card: leading mark, title and optional second line, value.
struct PKRow<Lead: View, Trail: View>: View {
    let title: String; var sub: String; var last: Bool
    @ViewBuilder var lead: Lead
    @ViewBuilder var trail: Trail
    init(_ title: String, sub: String = "", last: Bool = false, @ViewBuilder lead: () -> Lead, @ViewBuilder trail: () -> Trail) {
        self.title = title; self.sub = sub; self.last = last; self.lead = lead(); self.trail = trail()
    }
    var body: some View {
        HStack(spacing: 10) {
            lead
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13, weight: sub.isEmpty ? .regular : .semibold)).foregroundStyle(PK.ink).lineLimit(2)
                if !sub.isEmpty { Text(sub).font(.system(size: 12)).foregroundStyle(PK.ink2).lineLimit(3).fixedSize(horizontal: false, vertical: true) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) { trail }.font(.system(size: 13)).foregroundStyle(PK.ink2).monospacedDigit()
        }
        .padding(.horizontal, 14).padding(.vertical, sub.isEmpty ? 7 : 9.5).frame(minHeight: 38)
        .overlay(alignment: .bottom) { if !last { Rectangle().fill(PK.line).frame(height: 1) } }
    }
}
extension PKRow where Lead == EmptyView, Trail == Text {
    init(_ title: String, _ value: String, sub: String = "", last: Bool = false) { self.init(title, sub: sub, last: last, lead: { EmptyView() }, trail: { Text(value) }) }
}
extension PKRow where Lead == EmptyView {
    init(_ title: String, sub: String = "", last: Bool = false, @ViewBuilder trail: () -> Trail) { self.init(title, sub: sub, last: last, lead: { EmptyView() }, trail: trail) }
}
extension PKRow where Trail == Text {
    init(_ title: String, _ value: String, sub: String = "", last: Bool = false, @ViewBuilder lead: () -> Lead) { self.init(title, sub: sub, last: last, lead: lead, trail: { Text(value) }) }
}

/// The colored strip that gives the answer for a page.
struct PKBanner<Actions: View>: View {
    let tone: PKTone, icon: String, title: String, text: String
    @ViewBuilder var actions: Actions
    init(_ tone: PKTone, _ icon: String, _ title: String, _ text: String, @ViewBuilder actions: () -> Actions) { self.tone = tone; self.icon = icon; self.title = title; self.text = text; self.actions = actions() }
    var body: some View {
        HStack(spacing: 12) {
            PKIcon(icon, size: 18).foregroundStyle(tone.ink)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(PK.ink)
                if !text.isEmpty { Text(text).font(.system(size: 12.5)).foregroundStyle(PK.ink2).fixedSize(horizontal: false, vertical: true) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            actions
        }
        .padding(.horizontal, 16).padding(.vertical, 15).background(tone.bg, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
extension PKBanner where Actions == EmptyView {
    init(_ tone: PKTone, _ icon: String, _ title: String, _ text: String) { self.init(tone, icon, title, text, actions: { EmptyView() }) }
}

struct PKStat: Identifiable { let value: String, unit: String, label: String; var id: String { label }
    init(_ value: String, _ unit: String = "", _ label: String) { self.value = value; self.unit = unit; self.label = label } }
/// The big numbers at the top of a page.
struct PKStats: View {
    let items: [PKStat]
    init(_ items: [PKStat]) { self.items = items }
    var body: some View {
        HStack(alignment: .top, spacing: 36) {
            ForEach(items) { s in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(s.value).font(.system(size: 24, weight: .bold)).monospacedDigit()
                        if !s.unit.isEmpty { Text(s.unit).font(.system(size: 13, weight: .medium)).foregroundStyle(PK.ink2) }
                    }
                    Text(s.label).font(.system(size: 12)).foregroundStyle(PK.ink2)
                }
                .lineLimit(1).fixedSize().accessibilityElement(children: .combine)
            }
        }
    }
}

/// A page with nothing to list: Halo's ring, turning when Pulse is `working`.
struct PKEmpty<Actions: View>: View {
    let icon: String, title: String, text: String; var working: Bool
    @ViewBuilder var actions: Actions
    init(_ icon: String, _ title: String, _ text: String, working: Bool = false, @ViewBuilder actions: () -> Actions) { self.icon = icon; self.title = title; self.text = text; self.working = working; self.actions = actions() }
    var body: some View {
        VStack(spacing: 8) {
            HaloRing(270, turning: working) { PKIcon(icon, size: 31) }
            Text(title).font(.system(size: 21, weight: .semibold)).kerning(-0.4).foregroundStyle(PK.ink).multilineTextAlignment(.center)
            Text(text).font(.system(size: 13)).foregroundStyle(PK.ink2).multilineTextAlignment(.center).frame(maxWidth: 400)
            actions.padding(.top, 8)
        }
        .padding(EdgeInsets(top: 8, leading: 24, bottom: 24, trailing: 24)).frame(maxWidth: .infinity, minHeight: 460)
    }
}
extension PKEmpty where Actions == EmptyView { init(_ icon: String, _ title: String, _ text: String, working: Bool = false) { self.init(icon, title, text, working: working, actions: { EmptyView() }) } }

/// A thin bar showing how much of something is used. Turns amber when high.
struct PKMeter: View {
    let fraction: Double; var warnAt = 0.8; var color: Color = PK.blue; var height: CGFloat = 5
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) { Capsule(style: .circular).fill(PK.track); Capsule(style: .circular).fill(fraction >= warnAt ? PK.amber : color).frame(width: max(0, min(1, fraction)) * g.size.width) }
        }
        .frame(height: height).accessibilityElement().accessibilityValue("\(Int(fraction * 100)) percent")
    }
}

// MARK: - Table

/// Column shares add up to 100, as in the design.
struct PKColumn { let title: String, share: CGFloat; var align: Alignment = .leading
    init(_ title: String, _ share: CGFloat, _ align: Alignment = .leading) { self.title = title; self.share = share; self.align = align } }

/// A header and rows. Give each row its cells in column order with `PKCells`.
struct PKTable<Rows: View>: View {
    let columns: [PKColumn]; @ViewBuilder var rows: Rows
    init(_ columns: [PKColumn], @ViewBuilder rows: () -> Rows) { self.columns = columns; self.rows = rows() }
    var body: some View {
        PKCard {
            PKCells(columns) { ForEach(columns.indices, id: \.self) { Text(columns[$0].title).font(.system(size: 12, weight: .semibold)).foregroundStyle(PK.ink2) } }
            rows
        }
    }
}
struct PKCells<Content: View>: View {
    let columns: [PKColumn]; var last: Bool; @ViewBuilder var content: Content
    init(_ columns: [PKColumn], last: Bool = false, @ViewBuilder content: () -> Content) { self.columns = columns; self.last = last; self.content = content() }
    var body: some View {
        PKShares(columns: columns) { content }.font(.system(size: 13)).monospacedDigit().padding(.vertical, 9.5)
            .overlay(alignment: .bottom) { if !last { Rectangle().fill(PK.line).frame(height: 1) } }
    }
}
private struct PKShares: Layout {
    let columns: [PKColumn]
    private func widths(_ w: CGFloat) -> [CGFloat] { let t = columns.reduce(0) { $0 + $1.share }; return columns.map { max(0, w * $0.share / t - 24) } }
    func sizeThatFits(proposal p: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = p.width ?? 620, ws = widths(w)
        return CGSize(width: w, height: zip(subviews, ws).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }.max() ?? 0)
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = b.minX + 12
        for (i, w) in widths(b.width).enumerated() where i < subviews.count {
            let s = subviews[i].sizeThatFits(ProposedViewSize(width: w, height: nil)), right = columns[i].align == .trailing
            subviews[i].place(at: CGPoint(x: right ? x + w - min(s.width, w) : x, y: b.midY - s.height / 2), proposal: ProposedViewSize(width: w, height: s.height)); x += w + 24
        }
    }
}

// MARK: - Charts

/// A line with a soft fill, the page's standard chart. `nil` values leave a gap.
struct PKChart: View {
    struct Series { let values: [Double?]; let color: Color; var fill = true; var flip = false
        init(_ values: [Double?], _ color: Color, fill: Bool = true, flip: Bool = false) { self.values = values; self.color = color; self.fill = fill; self.flip = flip } }
    let series: [Series]; let top: Double; var topLabel = ""; var ticks: [String] = ["5 min ago", "now"]; var height: CGFloat = 110; var dashed: Double?
    /// Where zero sits, from the bottom: 0 for normal charts, 0.4 for a mirrored one.
    var zero: CGFloat = 0
    var body: some View {
        PKCard {
            VStack(alignment: .leading, spacing: 4) {
                if !topLabel.isEmpty { Text(topLabel).font(.system(size: 11.5)).foregroundStyle(PK.ink3) }
                Canvas { g, size in
                    let base = size.height * (1 - zero)
                    for s in series {
                        let n = max(1, s.values.count - 1), room = s.flip ? size.height - base : base - 2
                        var run: [CGPoint] = []
                        func draw() {
                            guard run.count > 1 else { run = []; return }
                            var p = Path(); p.addLines(run); g.stroke(p, with: .color(s.color), style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
                            if s.fill { p.addLine(to: CGPoint(x: run.last!.x, y: base)); p.addLine(to: CGPoint(x: run[0].x, y: base)); p.closeSubpath(); g.fill(p, with: .color(s.color.opacity(0.14))) }
                            run = []
                        }
                        for (i, v) in s.values.enumerated() {
                            guard let v else { draw(); continue }
                            let h = CGFloat(min(1, max(0, v / max(top, .leastNonzeroMagnitude)))) * room
                            run.append(CGPoint(x: size.width * CGFloat(i) / CGFloat(n), y: s.flip ? base + h : base - h))
                        }
                        draw()
                    }
                    if zero > 0 { g.stroke(Path { $0.move(to: CGPoint(x: 0, y: base)); $0.addLine(to: CGPoint(x: size.width, y: base)) }, with: .color(PK.ink3), lineWidth: 1) }
                    if let dashed { let y = base - CGFloat(min(1, dashed / max(top, .leastNonzeroMagnitude))) * (base - 2); g.stroke(Path { $0.move(to: CGPoint(x: 0, y: y)); $0.addLine(to: CGPoint(x: size.width, y: y)) }, with: .color(PK.ink3), style: StrokeStyle(lineWidth: 1, dash: [4, 4])) }
                }
                .frame(height: height)
                Rectangle().fill(PK.line).frame(height: 1)
                HStack { ForEach(ticks.indices, id: \.self) { i in if i > 0 { Spacer(minLength: 0) }; Text(ticks[i]) } }.font(.system(size: 11.5)).foregroundStyle(PK.ink3)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(topLabel.isEmpty ? "Chart" : "Chart, top \(topLabel)")
    }
}
struct PKLegend: View {
    let items: [(Color, String)]
    init(_ items: [(Color, String)]) { self.items = items }
    var body: some View { HStack(spacing: 16) { ForEach(items.indices, id: \.self) { i in HStack(spacing: 6) { RoundedRectangle(cornerRadius: 2).fill(items[i].0).frame(width: 9, height: 9); Text(items[i].1) } } }.font(.system(size: 12)).foregroundStyle(PK.ink2) }
}
