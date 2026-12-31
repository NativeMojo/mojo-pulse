import AppKit
import SwiftUI

/// One question about an AI tool that changed, help to answer it, and how to turn it off. From the design signed off on 2026-12-31.
struct AddOnAskPage: View {
    let add: AddOn, change: AddOnChange, spot: AppWhere.Spot?
    @ObservedObject var watch: AddOnWatch
    @EnvironmentObject private var router: PulseRouter
    @Environment(\.isSeen) private var seen
    @State private var width: CGFloat = 860
    @State private var ages: [String: AddOnAge] = [:]
    @State private var copied: String?
    #if DEBUG
    /// Drawings say how old the made-up addresses are.
    static var ages: [String: AddOnAge]?
    #endif

    var body: some View {
        let q = AddOnAsk.make(add, change, watch.memory, now: AppClock.now)
        Group { switch spot { case .decide: decide(q); case .off: off(q); default: ask(q) } }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
    private func to(_ s: AppWhere.Spot?) { router.apps.spot = s }
    private func leave() { router.apps = AppWhere(tab: .addOns) }
    private func fine() { watch.fine(add.id, change.key, true); leave() }

    private func words(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 25, weight: .semibold)).kerning(-0.6).foregroundStyle(PK.ink).accessibilityAddTraits(.isHeader)
            Text(text).font(.system(size: 14)).lineSpacing(3).foregroundStyle(PK.ink2)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: The question

    private func ask(_ q: AddOnAsk) -> some View {
        let wide = width > 700
        return PKPage(add.name, q.subtitle, back: PKBack("Add-ons", leave)) {
            words(q.title, q.text)
            if let a = q.before, let b = q.now { AddOnRoad(name: add.name, glyph: AddOnGlyph(add.kind), before: a, now: b, since: q.since).frame(height: 236) } else if let s = AddOnStory.make("add:\(add.id)", watch.memory, now: AppClock.now)?.says { AddOnSays(says: s, tone: .warm) }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: wide ? 3 : 1), spacing: 14) {
                ForEach(q.choices, id: \.title) { c in
                    VStack(alignment: .leading, spacing: 10) {
                        AppTile(icon: c.icon, tone: c.tone, size: 38)
                        VStack(alignment: .leading, spacing: 3) { Text(c.title).font(.system(size: 16, weight: .semibold)).foregroundStyle(PK.ink); Text(c.text).font(.system(size: 13)).lineSpacing(2).foregroundStyle(PK.ink2) }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, minHeight: wide ? 60 : nil, alignment: .topLeading)
                        Button(c.label) { switch c.act { case .yes: fine(); case .help: to(.decide); case .off: to(.off) } }.buttonStyle(StepButtonStyle(main: c.act == .help)).accessibilityHint(c.text)
                    }
                    .padding(16).haloSurface(16)
                }
            }
        }
    }

    // MARK: Help to decide

    /// The addresses Pulse asks about, and only these.
    private var hosts: [String] { (change.kind == .address ? [change.to, change.from] : change.kind == .skill ? [change.hosts.first] : []).compactMap(AddOnClue.owned) }
    private func age(_ h: String?) -> AddOnAge? { AddOnClue.owned(h).flatMap { ages[$0] } }

    private func decide(_ q: AddOnAsk) -> some View {
        let new = change.kind == .skill ? change.hosts.first : change.to, clues = AddOnClue.make(add, change, new: age(new), old: age(change.from)), stake = AddOnClue.stake(add, q.names)
        return PKPage(add.name, q.subtitle, back: PKBack(add.name) { to(nil) }) {
            words("Three things that help you decide", "If you still are not sure after this, turn it off. You can turn it on again at any time.")
            PKCard {
                ForEach(Array(clues.enumerated()), id: \.offset) { n, c in
                    HStack(spacing: 14) {
                        AppTile(icon: c.icon, tone: c.tone, size: 38)
                        VStack(alignment: .leading, spacing: 2) { Text(c.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(PK.ink); Text(c.text).font(.system(size: 13)).lineSpacing(2).foregroundStyle(PK.ink2) }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                        if c.waits { Spin(stopped: PageDrawing.on || !seen) } else if let u = c.url { Button(c.label) { NSWorkspace.shared.open(u) }.buttonStyle(.pk) } else if !c.word.isEmpty {
                            Text(c.word).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(c.wordTone.ink).lineLimit(1).fixedSize().padding(.horizontal, 11).frame(height: 24).background(c.wordTone.back, in: Capsule(style: .circular))
                        }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 15).overlay(alignment: .bottom) { if n < clues.count - 1 { Rectangle().fill(PK.line).frame(height: 1) } }.accessibilityElement(children: c.url == nil ? .combine : .contain)
                }
            }
            PKSection("What is at stake") { PKCard { ForEach(Array(stake.enumerated()), id: \.offset) { n, s in StepRow(title: s.title, text: s.text, last: n == stake.count - 1) { AppTile(icon: s.icon, tone: .say, size: 32) } } } }
            PKFlow(spacing: 9) { Button("Turn it off") { to(.off) }.buttonStyle(.stepMain); Button("It is fine", action: fine).buttonStyle(.step); Button("Back") { to(nil) }.buttonStyle(.step) }
            if !hosts.isEmpty { StepNote(text: "To learn \(hosts.count == 1 ? "the age of an address, Pulse asks MojoVerify about that address only" : "how old the two addresses are, Pulse asks MojoVerify about these two only"), and only after you press \u{201C}Help me decide\u{201D}.") }
        }
        .task {
            #if DEBUG
            if PageDrawing.sampled { ages = Self.ages ?? [:]; return }
            #endif
            for h in hosts where ages[h] == nil {
                ages[h] = .asking; var a = AddOnAge.unknown
                if let d = DomainLookupModel.normalize(h), case .success(let r) = await DomainLookupClient.shared.lookup(d), let born = r.createdAt { a = .days(max(0, Int(Date().timeIntervalSince(born) / 86400))) }
                ages[h] = a
            }
        }
    }

    // MARK: Turn it off

    private func off(_ q: AddOnAsk) -> some View {
        let all = AddOnOff.make(add, watch.memory), done = all.allSatisfy(\.isOff)
        return PKPage(add.name, q.subtitle, back: PKBack(add.name) { to(nil) }) {
            words(done ? "It is off" : "Turn it off", done ? "Now you have time to find out what happened. You can turn it on again at any time." : "You can find out later what happened. Pulse cannot do this for you.")
            ForEach(all) { o in
                AppNote(AddOnGlyph(add.kind), tone: o.isOff ? .ok : .warm, pill: o.isOff ? ("checkmark", "Off") : ("power", "Still on"), sign: o.isOff ? "checkmark" : "power", o.title, o.text) {
                    VStack(alignment: .leading, spacing: 10) {
                        if let l = o.line {
                            HStack(spacing: 10) { Text(l).font(.system(size: 13, design: .monospaced)).foregroundStyle(PK.ink).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading); Button(copied == o.id ? "Copied" : "Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(l, forType: .string); copied = o.id }.buttonStyle(.pk) }
                                .padding(EdgeInsets(top: 7, leading: 14, bottom: 7, trailing: 8)).background(PK.pair(0xeaf2f6, 0x060c14), in: RoundedRectangle(cornerRadius: 12, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(PK.line))
                        }
                        PKFlow(spacing: 8) {
                            if !o.app.isEmpty { Button("Open \(o.ai)") { NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: o.app), configuration: .init()) }.buttonStyle(.pkMain) }
                            if let s = o.show { Button("Show in Finder") { if Folder.exists(s) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: s)]) } }.buttonStyle(PKButtonStyle(kind: o.app.isEmpty ? .main : .plain)) }
                        }
                    }
                }
            }
            PKFlow(spacing: 9) { Button("Back to my add-ons", action: leave).buttonStyle(StepButtonStyle(main: done)) }
        }
        .task {
            // Reads the settings again whenever one of the files changes.
            #if DEBUG
            if PageDrawing.sampled { return }
            #endif
            let files = watch.memory.addOns.values.filter { $0.id == add.id || $0.twin == add.twin }.flatMap { a in [a.path, "\(NSHomeDirectory())/Library/Application Support/Claude/Claude Extensions Settings/\(Folder.name(a.path)).json", "\(NSHomeDirectory())/.claude/settings.json", Folder.parent(a.path)] }
            var last = files.map(Folder.changed)
            while !Task.isCancelled { try? await Task.sleep(for: .seconds(seen ? 2 : 8)); let now = files.map(Folder.changed); if now != last { last = now; await watch.recheck() } }
        }
    }
}

// MARK: - The picture

/// Where the tool went before, and where it goes now.
private struct AddOnRoad: View {
    let name: String, glyph: AddOnGlyph, before: String, now: String, since: String
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.isSeen) private var seen
    @State private var up = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous), warm = AroundTone.warm.light
        GeometryReader { g in
            let w = g.size.width, h = g.size.height, big = w > 700, x0: CGFloat = big ? 150 : 74, x1 = big ? w - 250 : w - 238, y = h / 2 - 6, y1: CGFloat = 62, y2 = h - 74, lead = min(big ? 170 : 90, max(40, (x1 - x0) * 0.3))
            let way = { (from: CGFloat, to: CGFloat) in var p = Path(); p.move(to: CGPoint(x: x0 + 40, y: from)); p.addCurve(to: CGPoint(x: x1 - 60, y: to), control1: CGPoint(x: x0 + lead, y: from), control2: CGPoint(x: x1 - lead - 20, y: to)); return p }
            ZStack(alignment: .topLeading) {
                RadialGradient(stops: [.init(color: PK.hex(0x46301f), location: 0), .init(color: PK.hex(0x0d1a26), location: 0.4), .init(color: PK.hex(0x060e17), location: 0.82)], center: UnitPoint(x: 0.7, y: 0.7), startRadius: 0, endRadius: hypot(w * 0.7, h * 0.7))
                Canvas { c, _ in
                    AppPlates.plate(&c, .init(name: "", tone: .ok, word: ""), CGPoint(x: x0, y: y + 18), big ? 104 : 84, seed: 4)
                    var pale = c; pale.opacity = 0.75; AppPlates.plate(&pale, .init(name: "", tone: .ok, word: ""), CGPoint(x: x1, y: y1 + 8), 64, seed: 6)
                    AppPlates.plate(&c, .init(name: "", tone: .warm, word: "", news: 1), CGPoint(x: x1, y: y2 + 8), 64, seed: 8)
                    c.stroke(way(y, y1), with: .color(PK.hex(0x6f8298).opacity(0.7)), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [3, 7])); c.stroke(way(y + 8, y2), with: .color(warm.opacity(0.4)), lineWidth: 3)
                }
                MovingDots(paths: [way(y + 8, y2)], color: warm, size: 5, stopped: still || PageDrawing.on || !seen)
                AddOnFace(glyph, size: 52).shadow(color: PK.hex(0xc7a3ff).opacity(0.5), radius: 12).position(x: x0, y: y - 20).offset(y: up ? -4 : 0)
                Text(name).font(.system(size: 13, weight: .semibold)).foregroundStyle(AIStage.ink).lineLimit(1).frame(width: min(180, x0 * 2 - 8)).position(x: x0, y: h - 37)
                far(before, "Before", PK.hex(0x98abc0), AIStage.ink2, w - x1 - (big ? 66 : 60) - 8).offset(x: x1 + (big ? 66 : 60), y: y1 - 17)
                far(now, since, warm, AIStage.ink, w - x1 - (big ? 66 : 60) - 8).offset(x: x1 + (big ? 66 : 60), y: y2 - 17)
            }
        }
        .background(PK.hex(0x060e17)).clipShape(shape).overlay(shape.strokeBorder(warm.opacity(0.27))).floats($up, moves: !still && !PageDrawing.on)
        .accessibilityElement(children: .ignore).accessibilityLabel("\(name). Before: \(before). \(since): \(now)")
    }
    private func far(_ t: String, _ head: String, _ c: Color, _ ink: Color, _ room: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) { Text(head).font(.system(size: 12)).foregroundStyle(c); Text(t).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(ink).truncationMode(.middle).minimumScaleFactor(0.8) }.lineLimit(1).frame(width: max(60, room), alignment: .leading)
    }
}

/// The words a skill gives to the AI. They are only shown: nothing in them is carried out or opened.
struct AddOnSays: View {
    let says: (ai: String, before: String?, new: [String], more: Int), tone: AroundTone
    var body: some View {
        let s = says, lines = (s.before.map { [(false, $0)] } ?? []) + s.new.map { (true, $0) } + (s.more > 0 ? [(false, "")] : []), hot: AroundTone = tone == .warm ? .warm : .say
        PKSection("What it tells \(s.ai)", note: "From the file \u{201C}SKILL.md\u{201D} on this Mac", beside: true) {
            PKCard {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            if !l.0, l.1.isEmpty { Text("And \(AddOnText.full(s.more, "more new line", "more new lines")).").font(.system(size: 12)).foregroundStyle(PK.ink2).padding(.leading, 58) } else {
                                Text(l.0 ? "New" : "Before").font(.system(size: 12, weight: .semibold)).foregroundStyle(l.0 ? hot.ink : PK.ink3).frame(width: 46, alignment: .leading)
                                Text(l.1).font(.system(size: 12.5, design: .monospaced)).foregroundStyle(l.0 ? PK.ink : PK.ink2).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.horizontal, 14).padding(.vertical, 6).frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                        .background { if l.0 { LinearGradient(colors: [hot.back, .clear], startPoint: .leading, endPoint: UnitPoint(x: 0.85, y: 0.5)) } }.accessibilityElement(children: .combine)
                    }
                }
                .padding(.vertical, 7)
            }
        }
    }
}
