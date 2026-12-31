import SwiftUI

/// The top of every page, from the design signed off on 2026-12-23: the way back
/// and everything you can use start on the left, and the top right stays empty.
struct PKPage<Tabs: View, Tools: View, Content: View>: View {
    let title: String, subtitle: String; var art: HaloArt?; var flush = false; var back: PKBack?
    let tabs: Tabs, tools: Tools, content: Content
    @EnvironmentObject private var router: PulseRouter

    init(_ title: String, _ subtitle: String, art: HaloArt? = nil, flush: Bool = false, back: PKBack? = nil, tabs: Tabs, @ViewBuilder tools: () -> Tools, @ViewBuilder content: () -> Content) {
        self.title = title; self.subtitle = subtitle; self.art = art; self.flush = flush; self.back = back; self.tabs = tabs; self.tools = tools(); self.content = content()
    }

    private var hasTabs: Bool { Tabs.self != EmptyView.self }

    var body: some View {
        // A page can go one step back inside itself first.
        let back = back ?? PKBack(router), above: CGFloat = back == nil ? 0 : 7
        VStack(spacing: 0) {
            if let back { PKBackRow(back: back) }
            if art == nil { header(small: false).padding(.horizontal, 22).padding(.top, back == nil ? 13 : above).padding(.bottom, 9) } else {
                // A narrow window gets smaller artwork, so the words keep their room.
                ViewThatFits(in: .horizontal) { header(small: false).frame(minWidth: 620); header(small: true) }
                    .padding(.leading, 14).padding(.trailing, 22).padding(.top, back == nil ? 15 : above).padding(.bottom, hasTabs ? 9 : 13)
            }
            if hasTabs { tabs.padding(.horizontal, 22).padding(.top, 2).padding(.bottom, 4) }
            PKFlow(insets: EdgeInsets(top: hasTabs ? 9 : 3, leading: 22, bottom: 6, trailing: 22)) { tools }.accessibilityElement(children: .contain).accessibilityLabel("Page controls")
            if flush { content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top) } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) { content }
                        .frame(maxWidth: .infinity, alignment: .topLeading).padding(.horizontal, 22).padding(.top, 10).padding(.bottom, 24)
                }
                .keepsScroll()
            }
        }
        .foregroundStyle(PK.ink).font(.system(size: 13))
    }

    private func header(small: Bool) -> some View {
        HStack(alignment: .center, spacing: 0) {
            if let art { HaloArtView(art: art, small: small).padding(.trailing, small ? 10 : 14) }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 20, weight: .semibold)).kerning(-0.4).foregroundStyle(PK.ink).lineLimit(1).accessibilityAddTraits(.isHeader)
                Text(subtitle).font(.system(size: 12.5)).foregroundStyle(PK.ink2).lineLimit(art == nil ? 1 : 2).truncationMode(.middle)
            }
            .layoutPriority(1)
            // The wave takes the room that is left, and gives way when there is little.
            GeometryReader { g in if g.size.width > 110 { HaloWave().padding(.leading, 16).padding(.trailing, 6) } }.frame(height: 46).frame(maxWidth: .infinity)
        }
    }
}
extension PKPage where Tabs == EmptyView {
    init(_ title: String, _ subtitle: String, art: HaloArt? = nil, flush: Bool = false, back: PKBack? = nil, @ViewBuilder tools: () -> Tools, @ViewBuilder content: () -> Content) {
        self.init(title, subtitle, art: art, flush: flush, back: back, tabs: EmptyView(), tools: tools, content: content)
    }
}
extension PKPage where Tabs == EmptyView, Tools == EmptyView {
    init(_ title: String, _ subtitle: String, art: HaloArt? = nil, flush: Bool = false, back: PKBack? = nil, @ViewBuilder content: () -> Content) {
        self.init(title, subtitle, art: art, flush: flush, back: back, tabs: EmptyView(), tools: { EmptyView() }, content: content)
    }
}
extension PKPage where Tools == EmptyView {
    init(_ title: String, _ subtitle: String, art: HaloArt? = nil, flush: Bool = false, back: PKBack? = nil, tabs: Tabs, @ViewBuilder content: () -> Content) {
        self.init(title, subtitle, art: art, flush: flush, back: back, tabs: tabs, tools: { EmptyView() }, content: content)
    }
}

// MARK: - Back

/// One step back: what is there, and how to get to it.
struct PKBack {
    let title: String, action: () -> Void
    init(_ title: String, _ action: @escaping () -> Void) { self.title = title; self.action = action }
    /// The page before this one, if there is one.
    @MainActor init?(_ router: PulseRouter) { guard let to = router.cameFrom else { return nil }; self.init(to.title) { router.back() } }
}

/// Top left, level with the window's own buttons, and it names where it goes.
struct PKBackRow: View {
    let back: PKBack
    @State private var over = false
    var body: some View {
        Button(action: back.action) {
            HStack(spacing: 7) {
                Image(systemName: "chevron.left").font(.system(size: 11.5, weight: .bold)).foregroundStyle(PK.blue).accessibilityHidden(true)
                Text(DiskText.short(back.title, 32)).font(.system(size: 13, weight: .semibold)).foregroundStyle(PK.ink).lineLimit(1).fixedSize()
            }
            .padding(.leading, 12).padding(.trailing, 15).frame(height: 30)
            .background {
                Capsule(style: .circular).fill(LinearGradient(stops: [.init(color: PK.soft, location: 0), .init(color: over ? PK.soft : PK.btn, location: 0.85)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .shadow(color: PK.glow, radius: 6).overlay(Capsule(style: .circular).strokeBorder(PK.glow))
            }
            .contentShape(Capsule(style: .circular))
        }
        .buttonStyle(.plain).onHover { over = $0 }.keyboardShortcut("[", modifiers: .command)
        .help("Back to \(back.title) (⌘[)").accessibilityLabel("Back to \(back.title)")
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 22).padding(.top, 16)
    }
}

// MARK: - Tabs

/// The wide bar under the title for a page with several views.
struct PKBar<T: Hashable>: View {
    /// `short` is for a window that has no room for the longer words. `sub` is what a screen reader says.
    struct Item { let id: T, title: String, icon: String; var sub = "", short = "" }
    let label: String, items: [Item]; @Binding var selection: T
    @State private var width: CGFloat = 860
    init(_ label: String, _ items: [Item], selection: Binding<T>) { self.label = label; self.items = items; _selection = selection }

    var body: some View {
        // Four with two lines each do not fit in the smallest window, so there the icons go.
        let tall = items.contains { !$0.sub.isEmpty }, bare = tall && items.count > 3 && width < 700
        HStack(spacing: 3) { ForEach(items, id: \.id) { cell($0, tall, bare) } }
            .padding(3).haloSurface(tall ? 15 : 14).accessibilityElement(children: .contain).accessibilityLabel(label)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private func cell(_ i: Item, _ tall: Bool, _ bare: Bool) -> some View {
        let on = i.id == selection, shape = RoundedRectangle(cornerRadius: tall ? 12 : 11, style: .continuous)
        return Button { selection = i.id } label: {
            HStack(spacing: tall ? 9 : 5) {
                if !bare { PKIcon(i.icon, size: tall ? 16 : 13).foregroundStyle(on ? PK.blue : PK.ink2) }
                VStack(alignment: .leading, spacing: 0) {
                    Text(i.title).font(.system(size: tall ? 14 : 13, weight: .semibold)).foregroundStyle(PK.ink).minimumScaleFactor(0.85)
                    if tall { Text(bare ? i.short.nonEmpty ?? i.sub : i.sub).font(.system(size: 11.5)).foregroundStyle(PK.ink2) }
                }
                .lineLimit(1)
            }
            .padding(.horizontal, tall ? 12 : 6).frame(maxWidth: .infinity, alignment: tall ? .leading : .center).frame(height: tall ? 48 : 36)
            .background {
                if on {
                    shape.fill(LinearGradient(colors: [PK.soft, PK.card], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .shadow(color: PK.blue.opacity(0.4), radius: 6).overlay(shape.strokeBorder(PK.blue, lineWidth: 1.5))
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain).accessibilityElement(children: .ignore).accessibilityLabel(i.sub.isEmpty ? i.title : "\(i.title), \(i.sub)")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton).accessibilityAction { selection = i.id }
    }
}

// MARK: - The row of controls

/// A button in the row under the title: a sign, a word, and an edge you can see.
struct PKTool: View {
    enum Kind { case plain, main, quit }
    let title: String, icon: String, kind: Kind, height: CGFloat, action: () -> Void
    init(_ title: String, _ icon: String, _ kind: Kind = .plain, height: CGFloat = 34, action: @escaping () -> Void) { self.title = title; self.icon = icon; self.kind = kind; self.height = height; self.action = action }
    var body: some View { Button(title, action: action).buttonStyle(Look(kind: kind, icon: icon, height: height)) }

    private struct Look: ButtonStyle {
        let kind: Kind, icon: String, height: CGFloat
        @Environment(\.isEnabled) private var enabled
        @State private var over = false
        func makeBody(configuration c: Configuration) -> some View {
            // Something that can't be quit any more has no reason to look like a warning.
            let quit = kind == .quit && enabled, main = kind == .main
            let word = main ? PK.onSel : quit ? PK.redInk : kind == .quit ? PK.ink3 : PK.ink
            HStack(spacing: 6) {
                PKIcon(icon, size: 13).foregroundStyle(kind == .plain ? PK.blue : word)
                c.label.font(.system(size: 13, weight: .semibold)).foregroundStyle(word).lineLimit(1).fixedSize()
            }
                .padding(.leading, 11).padding(.trailing, 15).frame(height: height)
                .background {
                    Capsule(style: .circular).fill(main ? PK.sel : quit ? PK.redBg : PK.btn).shadow(color: main ? PK.glow : .clear, radius: 9, y: 2)
                        .overlay(Capsule(style: .circular).fill(PK.ink.opacity(over && enabled ? 0.05 : 0)))
                        .overlay(Capsule(style: .circular).strokeBorder(main ? .clear : quit ? PK.red.opacity(0.4) : PK.edge))
                }
                .opacity(enabled ? (c.isPressed ? 0.7 : 1) : 0.55).contentShape(Capsule(style: .circular)).onHover { over = $0 }
        }
    }
}

/// Left to right, and onto a second line when there is no room. Empty takes no space.
struct PKFlow: Layout {
    var insets = EdgeInsets(), spacing: CGFloat = 10, lines: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return CGSize(width: proposal.width ?? 0, height: 0) }
        let r = rows(subviews, proposal.width ?? .infinity)
        return CGSize(width: proposal.width ?? r.map(\.width).max()! + insets.leading + insets.trailing, height: r.reduce(0) { $0 + $1.height } + lines * CGFloat(r.count - 1) + insets.top + insets.bottom)
    }

    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = b.minY + insets.top
        for r in rows(subviews, b.width) {
            var x = b.minX + insets.leading
            for i in r.items {
                let s = size(subviews[i], b.width)
                subviews[i].place(at: CGPoint(x: x, y: y + (r.height - s.height) / 2), proposal: ProposedViewSize(s)); x += s.width + spacing
            }
            y += r.height + lines
        }
    }

    private struct Row { var items: [Int] = [], width: CGFloat = 0, height: CGFloat = 0 }
    private func size(_ v: LayoutSubview, _ width: CGFloat) -> CGSize {
        let s = v.sizeThatFits(.unspecified), most = width - insets.leading - insets.trailing
        return s.width > most ? v.sizeThatFits(ProposedViewSize(width: most, height: nil)) : s
    }
    private func rows(_ v: Subviews, _ width: CGFloat) -> [Row] {
        let most = width - insets.leading - insets.trailing
        var out = [Row()]
        for i in v.indices {
            let s = size(v[i], width), wide = out.last!.items.isEmpty ? s.width : out.last!.width + spacing + s.width
            if wide > most, !out.last!.items.isEmpty { out.append(Row(items: [i], width: s.width, height: s.height)) }
            else { out[out.count - 1].items.append(i); out[out.count - 1].width = wide; out[out.count - 1].height = max(out.last!.height, s.height) }
        }
        return out
    }
}

// MARK: - Coming back to a page as it was

extension View {
    /// A choice made on this page, so it is still made when Back brings the user here.
    func kept<T: Hashable>(_ key: String, _ value: Binding<T>) -> some View { modifier(Kept(key: key, value: value)) }
    /// How far down the page was.
    func keepsScroll() -> some View { modifier(KeepsScroll()) }
}

private struct Kept<T: Hashable>: ViewModifier {
    let key: String; @Binding var value: T
    @EnvironmentObject private var router: PulseRouter
    func body(content: Content) -> some View {
        content
            .onAppear { if let v = router.kept[key]?.base as? T { if v != value { value = v } } else { router.kept[key] = AnyHashable(value) } }
            .onChange(of: value) { _, v in router.kept[key] = AnyHashable(v) }
    }
}

private struct KeepsScroll: ViewModifier {
    private struct Spot: Equatable { var y: CGFloat, room: CGFloat }
    @EnvironmentObject private var router: PulseRouter
    @State private var position = ScrollPosition()
    @State private var target: CGFloat?
    @State private var room: CGFloat = 0

    func body(content: Content) -> some View {
        content.scrollPosition($position)
            .onScrollGeometryChange(for: Spot.self) { Spot(y: $0.contentOffset.y + $0.contentInsets.top, room: $0.contentSize.height - $0.containerSize.height) } action: { _, g in
                if room != g.room { room = g.room }
                if target != nil { settle() } else { router.scroll = g.y }
            }
            .onAppear { target = router.returnTo; router.returnTo = nil; settle() }
            // A page that came back shorter stays where it is.
            .task { try? await Task.sleep(for: .seconds(3)); target = nil }
    }

    /// Waits until the page has read enough to be that long again.
    private func settle() { if let t = target, room >= t { target = nil; position.scrollTo(y: t); router.scroll = t } }
}
