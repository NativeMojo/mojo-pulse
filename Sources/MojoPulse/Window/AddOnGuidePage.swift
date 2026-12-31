import AppKit
import SwiftUI

/// What happened, stop it, remove it, change the keys. Practice is the same page with a package that does not exist.
/// From the design signed off on 2026-12-31.
struct AddOnGuidePage: View {
    let step: Int
    @ObservedObject var watch: AddOnWatch
    @StateObject private var guide: AddOnGuide
    @EnvironmentObject private var router: PulseRouter
    @Environment(\.isSeen) private var seen
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var width: CGFloat = 860
    @State private var copied: String?
    @State private var openKey: String?

    init(id: String, step: Int, watch: AddOnWatch) { self.step = step; self.watch = watch; _guide = StateObject(wrappedValue: Self.made(AddOnGuide(id, watch))) }
    init(practice step: Int, watch: AddOnWatch) { self.step = step; self.watch = watch; _guide = StateObject(wrappedValue: Self.made(AddOnGuide(practice: AppClock.now))) }
    #if DEBUG
    /// Drawings set what a real Mac would find.
    static var prepare: ((AddOnGuide) -> Void)?
    private static func made(_ g: AddOnGuide) -> AddOnGuide { prepare?(g); return g }
    #else
    private static func made(_ g: AddOnGuide) -> AddOnGuide { g }
    #endif

    var body: some View {
        if let c = guide.item { page(c) } else { PKPage("Add-on", "Not on this Mac", flush: true, back: PKBack("Add-ons", leave)) { PKEmpty("square.dashed", "This add-on is gone", "It is not on this Mac any more.").frame(maxHeight: .infinity) } }
    }

    private func page(_ c: BadCase) -> some View {
        let now = AppClock.now, t = AddOnStepText.make(step, c, programs: guide.programs, refused: guide.refused, now: now), wide = width > 700
        return PKPage(c.name, AddOnStepText.subtitle(c), back: PKBack("Add-ons", leave), tabs: VStack(spacing: 12) { if guide.isPractice { practice }; StepBar(label: "Steps", items: AddOnStepText.steps.map { ($0, "") }, now: step < 4 ? step : nil, ticks: ticks(c), go: go) }) {
            let look = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 24)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
            look {
                AppPlates(path: c.kind == .app ? c.places.first?.path ?? "" : "", name: c.name, tone: t.look, plates: t.plates, pill: t.pill, size: wide ? .tall : .wide, glyph: AddOnGlyph(c.kind)).frame(width: wide ? 330 : nil, height: wide ? step == 3 ? 476 : 440 : 240)
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(t.title).font(.system(size: 25, weight: .semibold)).kerning(-0.6).foregroundStyle(t.tone == .bad ? PK.redInk : PK.ink).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                        Text(t.text).font(.system(size: 14)).lineSpacing(3).foregroundStyle(PK.ink2).fixedSize(horizontal: false, vertical: true)
                    }
                    switch step { case 0: happened(c, now); case 1: stop(c, now); case 2: remove(c, now); case 3: keys(c, now); default: done(c, now) }
                    if !t.note.isEmpty { StepNote(text: t.note) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onAppear { guide.reached(step); go(step) }.onChange(of: step) { _, n in guide.reached(n); copied = nil }
        .onChange(of: seen, initial: true) { _, s in guide.isSlow = !s }
        .task(id: step) {
            switch step { case 1: if await guide.untilStopped(), !Task.isCancelled { try? await Task.sleep(for: .seconds(0.8)); if !Task.isCancelled { go(2) } }; case 2: await guide.untilGone(); default: await guide.look() }
        }
    }

    /// Only what is really done gets a tick.
    private func ticks(_ c: BadCase) -> Set<Int> { var t: Set<Int> = []; if step > 0 { t.insert(0) }; if c.gone != nil || c.stopped != nil || guide.programs?.isEmpty == true { t.insert(1) }; if c.gone != nil { t.insert(2) }; if c.left.isEmpty, step > 2 { t.insert(3) }; return t }
    private func go(_ n: Int) { router.apps.spot = guide.isPractice ? .practice(n) : .fix(n) }
    private func leave() { router.apps = AppWhere(tab: .addOns) }

    private var practice: some View {
        HStack(spacing: 10) {
            PKIcon("play", size: 13).foregroundStyle(AroundTone.say.ink)
            Text("\(Text("This is practice.").fontWeight(.semibold).foregroundStyle(PK.ink)) tint-shelf is pretend, and nothing on this Mac changes.").foregroundStyle(PK.ink2).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            Button("End practice") { router.apps = AppWhere(addOn: nil, .tour(3)) }.buttonStyle(.pk)
        }
        .font(.system(size: 13)).padding(.horizontal, 14).padding(.vertical, 9).background(AroundTone.say.back, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    }

    // MARK: 1. What happened

    @ViewBuilder private func happened(_ c: BadCase, _ now: Date) -> some View {
        let d = AddOnStory.make("bad:\(c.id)", guide.memory, looks: true, now: now)
        if let d { PKCard { ForEach(Array(d.lines.enumerated()), id: \.offset) { n, l in SureLine(line: l, last: n == d.lines.count - 1) } } }
        PKFlow(spacing: 9) {
            Button(c.gone == nil ? "Fix it now" : "Next") { go(1) }.buttonStyle(.stepMain)
            if guide.isPractice || c.entry.url != nil { Button(word("Read the report")) { if guide.isPractice { guide.pretend("Read the report") } else if let u = c.entry.url { NSWorkspace.shared.open(u) } }.buttonStyle(.step) }
            if let d, !d.letter.isEmpty { Button(copied == "steps" ? "Copied" : word("Copy all steps")) { if guide.isPractice { guide.pretend("Copy all steps") } else { copy(d.letter, "steps") } }.buttonStyle(.step) }
        }
    }
    /// In practice, a button that would leave Pulse says why it does not.
    private func word(_ label: String) -> String { guide.told == label ? "Not in practice" : label }
    private func copy(_ t: String, _ id: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(t, forType: .string); copied = id }

    // MARK: 2. Stop it

    @ViewBuilder private func stop(_ c: BadCase, _ now: Date) -> some View {
        let all = guide.programs ?? []
        PKCard {
            ForEach(all) { p in
                if guide.isStuck(p, now: now) {
                    StepRow(title: "\(p.name) is still open", text: "It may be asking you to save. Quitting it anyway loses what is not saved.", warm: true) { AppFace(path: p.face, name: p.name, size: 34) } more: {
                        PKFlow(spacing: 8) { if !p.window.isEmpty { Button("Show \(AddOnPrograms.title(p.window))") { AddOnPrograms.show(p) }.buttonStyle(.pkMain) }; Button("Quit anyway") { guide.quit(p, hard: true) }.buttonStyle(AlertButtonStyle(look: .danger)) }
                    }
                } else {
                    StepRow(title: p.name, text: AddOnStepText.uses(p, c, now: now)) { AppFace(path: p.face, name: p.name, size: 34) } trail: {
                        Button(guide.asked[p.id] != nil ? "Asked" : p.app.isEmpty && p.kind == .runs ? "Stop" : "Quit") { guide.quit(p) }.buttonStyle(.pk).disabled(guide.asked[p.id] != nil).accessibilityLabel("Quit \(p.name)")
                    }
                }
            }
            HStack(spacing: 10) {
                if guide.programs == nil || !all.isEmpty { Spin(stopped: still || PageDrawing.on || !seen) } else { Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(PK.teal).frame(width: 16) }
                Text(guide.programs == nil ? "Pulse is looking." : all.isEmpty ? AddOnStepText.nothing(c) : AddOnStepText.watching(all.count)).font(.system(size: 13)).foregroundStyle(PK.ink2).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 15).padding(.vertical, 11).accessibilityElement(children: .combine)
        }
        PKFlow(spacing: 9) {
            if all.isEmpty, guide.programs != nil { Button("Next") { go(2) }.buttonStyle(.stepMain) } else {
                if !all.isEmpty { Button(AddOnStepText.quitAll(all.count)) { guide.quitAll() }.buttonStyle(.stepMain).disabled(all.allSatisfy { guide.asked[$0.id] != nil }) }
                Button("Go on without this") { go(2) }.buttonStyle(.step)
            }
        }
    }

    // MARK: 3. Remove it

    @ViewBuilder private func remove(_ c: BadCase, _ now: Date) -> some View {
        let parts = AddOnStepText.remove(c, guide.memory, refused: guide.refused, stillHere: guide.stillHere, canPutBack: guide.canPutBack, now: now), ready = parts.allSatisfy { $0.state == .done }
        PKCard {
            ForEach(Array(parts.enumerated()), id: \.element.id) { n, p in
                let again = parts.first?.id == "again", letter = p.id == "again" ? "!" : ["A", "B", "C", "D"][n - (again ? 1 : 0)]
                StepRow(title: p.title, text: p.text, on: p.state == .now, warm: p.state == .warm, bad: p.state == .bad, last: n == parts.count - 1) { StepMark(text: letter, state: p.state) } more: {
                    if let l = p.line { code(l) }
                    if !p.buttons.isEmpty { PKFlow(spacing: 8) { ForEach(p.buttons, id: \.label) { b in Button(guide.moving && b.act == .trash ? "Moving it" : copied == b.label ? "Copied" : word(b.label)) { act(b.act, b.label) }.buttonStyle(PKButtonStyle(kind: b.main ? .main : .plain)).disabled(guide.moving) } } }
                }
            }
        }
        PKFlow(spacing: 9) {
            if ready { Button("Next") { go(3) }.buttonStyle(.stepMain) } else {
                Button("Next") { Task { if await guide.isGone() { go(3) } } }.buttonStyle(.step)
                Button("Go on without this") { go(3) }.buttonStyle(.step)
            }
        }
    }
    private func act(_ a: AddOnStepText.Do, _ label: String) {
        switch a {
        case .trash: guide.trash()
        case .putBack: guide.putBack()
        case _ where guide.isPractice: guide.pretend(label)
        case .finder(let all): show(all)
        case .copy(let t): copy(t, label)
        case .open(let p): NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: p), configuration: .init())
        }
    }
    private func show(_ all: [String]) { let real = all.filter { Folder.exists($0) }; if !real.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(real.map { URL(fileURLWithPath: $0) }) } }
    /// Something to paste in the Terminal.
    private func code(_ line: String) -> some View {
        HStack(spacing: 10) {
            Text(line).font(.system(size: 13, design: .monospaced)).foregroundStyle(PK.ink).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            Button(copied == line ? "Copied" : word("Copy")) { if guide.isPractice { guide.pretend("Copy"); guide.pretendInstall() } else { copy(line, line) } }.buttonStyle(.pk)
        }
        .padding(EdgeInsets(top: 7, leading: 14, bottom: 7, trailing: 8)).background(PK.pair(0xeaf2f6, 0x060c14), in: RoundedRectangle(cornerRadius: 12, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(PK.line))
    }

    // MARK: 4. The keys

    @ViewBuilder private func keys(_ c: BadCase, _ now: Date) -> some View {
        let all = AddOnStory.make("bad:\(c.id)", guide.memory, looks: true, now: now)?.keys ?? [], next = openKey.flatMap { k in all.first { $0.id == k && !$0.done } } ?? all.first { !$0.done }
        if !all.isEmpty {
            PKCard {
                ForEach(Array(all.enumerated()), id: \.element.id) { n, k in
                    let on = k.id == next?.id
                    StepRow(title: k.title, text: k.text, on: on, last: n == all.count - 1) { StepMark(text: "\(n + 1)", state: k.done ? .done : on ? .now : .next) } trail: {
                        if k.done { Button("Changed") { guide.changed(k.id, false) }.buttonStyle(.plain).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(PK.blue).help("Click to take this back").accessibilityLabel("\(k.title) changed").accessibilityHint("Takes it back") } else if !on { Button("Show") { openKey = k.id }.buttonStyle(.pk).accessibilityLabel("Show \(k.title)") }
                    } more: {
                        if on {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(Array(AddOnStepText.how(c.keys.first { $0.id == k.id } ?? RiskKey(id: k.id, path: "")).enumerated()), id: \.offset) { i, s in HStack(alignment: .firstTextBaseline, spacing: 9) { Text("\(i + 1)").fontWeight(.semibold).foregroundStyle(AroundTone.say.ink).frame(width: 14, alignment: .leading); Text(s).foregroundStyle(PK.ink).fixedSize(horizontal: false, vertical: true) }.accessibilityElement(children: .combine) }
                            }
                            .font(.system(size: 13)).padding(.bottom, 1)
                            let label = AddOnStepText.open(k)
                            PKFlow(spacing: 8) {
                                Button(word(label)) { if guide.isPractice { guide.pretend(label) } else if case .web(let u) = k.act { NSWorkspace.shared.open(u) } else if case .finder(let f) = k.act { show(f) } }.buttonStyle(.pkMain)
                                Button("I changed it") { openKey = nil; guide.changed(k.id, true) }.buttonStyle(.pk)
                            }
                        }
                    }
                }
            }
        }
        PKFlow(spacing: 9) { Button("Finish") { go(4) }.buttonStyle(StepButtonStyle(main: c.left.isEmpty)); if !c.left.isEmpty { Button("Later", action: leave).buttonStyle(.step) } }
    }

    // MARK: Done

    @ViewBuilder private func done(_ c: BadCase, _ now: Date) -> some View {
        let all = AddOnStepText.done(c, guide.memory, now: now), here = c.gone == nil, accounts = AddOnStepText.accounts(c)
        if !all.isEmpty { PKCard { ForEach(Array(all.enumerated()), id: \.offset) { n, d in StepRow(title: d.title, text: d.text, last: n == all.count - 1) { StepMark(text: "", state: d.isDone ? .done : .next) } } } }
        if !here, c.left.isEmpty {
            PKCard {
                StepRow(title: "Pulse keeps watching\(c.places.count == 1 && c.places[0].isProject ? " this project" : "")", text: "If \(AddOnStepText.short(c)) comes back, you hear it at once.", last: accounts == nil) { AppTile(icon: "eye", tone: .say, size: 32) }
                if let a = accounts { StepRow(title: "Look at your accounts this week", text: a.text, last: true) { AppTile(icon: "person", tone: .say, size: 32) } trail: { Button(word(a.label)) { if guide.isPractice { guide.pretend(a.label) } else { NSWorkspace.shared.open(a.url) } }.buttonStyle(.pk) } }
            }
        }
        PKFlow(spacing: 9) {
            if here { Button("Remove it") { go(2) }.buttonStyle(.stepMain); Button("Later", action: leave).buttonStyle(.step) } else if !c.left.isEmpty { Button("Go on") { go(3) }.buttonStyle(.stepMain); Button("Later", action: leave).buttonStyle(.step) } else { Button("Back to my add-ons", action: leave).buttonStyle(.stepMain) }
        }
    }
}

// MARK: - Parts

/// One line of a step, with room for what to do under it.
struct StepRow<Lead: View, Trail: View, More: View>: View {
    let title: String, text: String; var on = false, warm = false, bad = false, last = false
    @ViewBuilder var lead: Lead; @ViewBuilder var trail: Trail; @ViewBuilder var more: More
    init(title: String, text: String, on: Bool = false, warm: Bool = false, bad: Bool = false, last: Bool = false, @ViewBuilder lead: () -> Lead, @ViewBuilder trail: () -> Trail = { EmptyView() }, @ViewBuilder more: () -> More = { EmptyView() }) {
        self.title = title; self.text = text; self.on = on; self.warm = warm; self.bad = bad; self.last = last; self.lead = lead(); self.trail = trail(); self.more = more()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                lead.frame(minWidth: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(bad ? PK.redInk : warm ? PK.amberInk : PK.ink)
                    if !text.isEmpty { Text(text).font(.system(size: 12.5)).lineSpacing(1.5).foregroundStyle(PK.ink2) }
                }
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                trail
            }
            // Each part has its own distance, so none is left when there is nothing.
            if More.self != EmptyView.self { VStack(alignment: .leading, spacing: 0) { Group { more }.padding(.top, 10) }.padding(.leading, 44) }
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background { if on || warm || bad { LinearGradient(colors: [(bad ? AroundTone.bad : warm ? .warm : .say).back, .clear], startPoint: .leading, endPoint: UnitPoint(x: 0.9, y: 0.5)) } }
        .overlay(alignment: .bottom) { if !last { Rectangle().fill(PK.line).frame(height: 1) } }
    }
}

/// The letter or number of a step, or a tick.
struct StepMark: View {
    let text: String, state: AddOnStepText.Part.State
    var body: some View {
        ZStack {
            switch state {
            case .done: Circle().fill(PK.greenBg); Image(systemName: "checkmark").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(PK.teal)
            case .now: Circle().fill(PK.sel).shadow(color: PK.glow, radius: 6); Text(text).foregroundStyle(PK.onSel)
            case .next: Circle().strokeBorder(PK.ink3, lineWidth: 1.5); Text(text).foregroundStyle(PK.ink2)
            case .bad: Circle().fill(PK.redBg); Text(text).foregroundStyle(PK.redInk)
            case .warm: Circle().fill(PK.amberBg); Text(text).foregroundStyle(PK.amberInk)
            }
        }
        .font(.system(size: 14, weight: .bold)).frame(width: 32, height: 32).accessibilityHidden(true)
    }
}

/// Turns while Pulse waits for something.
struct Spin: View {
    let stopped: Bool; var size: CGFloat = 16
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / PageDrawing.rate, paused: stopped)) { t in
            Circle().strokeBorder(PK.ink3.opacity(0.35), lineWidth: 1.8).overlay(Circle().inset(by: 0.9).trim(from: 0, to: 0.25).stroke(PK.teal, style: StrokeStyle(lineWidth: 1.8, lineCap: .round)).rotationEffect(.degrees(stopped ? -90 : t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.1) / 1.1 * 360)))
        }
        .frame(width: size, height: size).accessibilityHidden(true)
    }
}
