import AppKit
import SwiftUI

/// The first thing someone sees of Pulse: what it is, what to turn on, and
/// where to find it later. The design was signed off on 2026-12-26; change it
/// only with a new mockup. Every button starts on the left.
struct WelcomeView: View {
    static let size = CGSize(width: 860, height: 540)

    let s: PulseServices
    @ObservedObject var model: WelcomeModel
    /// Closes the window, and "Look around" opens the Pulse window.
    let close: () -> Void, look: () -> Void

    private var head: WelcomeText.Head { WelcomeText.head(model.page, isNew: model.isNew, isHeld: !model.held.isEmpty) }

    var body: some View {
        Group {
            if case .explain(let t) = model.page { explain(t) } else {
                HStack(spacing: 0) {
                    WelcomeSide(head: WelcomeText.side(model.page, isNew: model.isNew, held: model.held))
                    main
                }
            }
        }
        .font(.system(size: 13)).foregroundStyle(PK.ink)
        .frame(width: Self.size.width, height: Self.size.height).background(HaloField()).ignoresSafeArea()
        // While something outside Pulse has to answer, it looks every second.
        .task(id: model.page) {
            await model.refresh()
            while model.page == .asking || model.page == .result, !Task.isCancelled { try? await Task.sleep(for: .seconds(1)); await model.refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await model.refresh() } }
    }

    private var main: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(head.title).font(.system(size: 18, weight: .semibold)).kerning(-0.3).accessibilityAddTraits(.isHeader)
                Text(head.text).foregroundStyle(PK.ink2).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.bottom, 15).padding(.horizontal, 2)
            // Everything fits. Larger text can make it scroll, and the buttons stay.
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    switch model.page {
                    case .disk: disk
                    case .choose: choose
                    case .asking: asking
                    case .result, .explain: result
                    }
                }
                .padding(.horizontal, 2).padding(.bottom, 10)
            }
            .scrollBounceBehavior(.basedOnSize).scrollClipDisabled().frame(maxHeight: .infinity, alignment: .top)
            // The glow of a card may reach out to the sides, but nothing goes under the buttons.
            .mask { VStack(spacing: 0) { Rectangle(); LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 10) }.padding([.horizontal, .top], -20) }
            HStack(spacing: 9) { buttons }.padding(.horizontal, 2)
        }
        .padding(EdgeInsets(top: 26, leading: 20, bottom: 22, trailing: 22)).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: Buttons

    @ViewBuilder private var buttons: some View {
        switch model.page {
        case .disk:
            Button(model.moving ? "Moving" : "Move to Applications") { Task { await model.move(AppPlace.move) } }.buttonStyle(.welcomeMain).keyboardShortcut(.defaultAction).disabled(model.moving)
            Button("Not now", action: close).buttonStyle(.welcome).keyboardShortcut(.cancelAction).disabled(model.moving)
            note("Pulse then asks again next time.")
        case .choose:
            Button(model.isNew ? "Start Pulse" : "Turn on") { Task { await model.start() } }.buttonStyle(.welcomeMain).keyboardShortcut(.defaultAction).disabled(!model.isNew && model.chosen.isEmpty)
            Button("Not now", action: close).buttonStyle(.welcome).keyboardShortcut(.cancelAction)
            note(model.isNew ? "All of this is in Settings too." : "Pulse does not ask again. All of this is in Settings.")
        case .asking:
            Button("Skip this") { model.skip() }.buttonStyle(.welcome).keyboardShortcut(.cancelAction)
            note("Pulse then shows alerts only in its menu.")
        case .result, .explain:
            Button("Done", action: close).buttonStyle(.welcomeMain).keyboardShortcut(.defaultAction)
            Button("Look around", action: look).buttonStyle(.welcome)
        }
    }
    private func note(_ t: String) -> some View { Text(t).font(.system(size: 12)).foregroundStyle(PK.ink2).padding(.leading, 14) }

    // MARK: Pieces

    private func section(_ title: String, _ note: String = "", @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            (Text(title).fontWeight(.semibold) + Text(note.isEmpty ? "" : " " + note).foregroundStyle(PK.ink2)).padding(.horizontal, 2).accessibilityAddTraits(.isHeader)
            content()
        }
    }
    private func row(_ r: WelcomeText.Row, _ hue: Halo.Hue, last: Bool, @ViewBuilder trail: () -> some View) -> some View {
        PKRow(r.title, sub: r.sub, last: last, lead: { WelcomeTile(icon: r.icon, hue: hue) }, trail: trail)
    }
    private func hue(_ t: WelcomeThing) -> Halo.Hue { t.sends ? .ice : .aqua }

    // MARK: Choosing

    @ViewBuilder private var choose: some View {
        let easy = model.offered.filter { !$0.sends }, sends = model.offered.filter(\.sends)
        if !easy.isEmpty { section("Useful for almost everyone") { switches(easy) } }
        if !sends.isEmpty { section("Only if you like.", "These send something to MojoVerify, our own service.") { switches(sends) } }
        let on = WelcomeThing.allCases.filter { !model.offered.contains($0) }
        if !on.isEmpty {
            section("Already on") {
                HStack(spacing: 8) {
                    ForEach(on) { t in
                        HStack(spacing: 5) { PKIcon("checkmark", size: 10.5).foregroundStyle(PK.blue); Text(WelcomeText.chip(t)).font(.system(size: 12.5, weight: .semibold)).lineLimit(1).fixedSize() }
                            .padding(.leading, 8).padding(.trailing, 12).frame(height: 28).background(PK.greenBg, in: Capsule(style: .circular)).accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
    private func switches(_ all: [WelcomeThing]) -> some View {
        PKCard {
            ForEach(all) { t in
                let r = WelcomeText.offer(t)
                row(r, hue(t), last: t == all.last) { PKSwitch(label: r.title, isOn: Binding { model.chosen.contains(t) } set: { _ in model.flip(t) }).accessibilityHint(r.sub) }
            }
        }
    }

    // MARK: What leaves this Mac

    private func explain(_ t: WelcomeThing) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // Beside the window's own buttons.
            PKBackRow(back: PKBack("Welcome") { model.answer(false) }).padding(.leading, 78)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(ShareTile.back).frame(width: 34, height: 34).overlay(PKIcon(WelcomeText.offer(t).icon, size: 16).foregroundStyle(Halo.Hue.ice.color))
                    Text(head.title).font(.system(size: 20, weight: .semibold)).kerning(-0.4).accessibilityAddTraits(.isHeader)
                }
                Text(head.text).foregroundStyle(PK.ink2).lineSpacing(2).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 690, alignment: .leading).padding(.top, 9).padding(.bottom, 14)
                HStack(alignment: .top, spacing: 22) {
                    VStack(spacing: 11) { ShareEdge(words: t == .macs ? .macs : .places); if t == .macs { ShareSafe() } }.frame(width: 572)
                    VStack(alignment: .leading, spacing: 7) {
                        Text("Good to know").fontWeight(.semibold).accessibilityAddTraits(.isHeader)
                        ForEach(WelcomeText.know(t), id: \.self) { SharePoint($0, size: 12.5) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Spacer(minLength: 8)
                HStack(spacing: 9) {
                    Button("Turn on") { model.answer(true) }.buttonStyle(.welcomeMain)
                    Button("Leave it off") { model.answer(false) }.buttonStyle(.welcome).keyboardShortcut(.cancelAction)
                }
            }
            .padding(EdgeInsets(top: 14, leading: 24, bottom: 22, trailing: 24))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: Waiting for macOS

    @ViewBuilder private var asking: some View {
        let done = model.done.filter { $0 != .notices }, tight = done.count > 3
        PKCard {
            VStack(alignment: .leading, spacing: 9) {
                Text("Look at the top right of your screen").font(.system(size: 13.5, weight: .semibold)).padding(.bottom, 2).accessibilityAddTraits(.isHeader)
                step(1, Text("Point at the message from macOS."))
                step(2, Text("Choose \(Text("Options").bold()), then \(Text("Allow").bold())."))
            }
            .padding(.horizontal, 16).padding(.vertical, tight ? 12 : 16)
            Rectangle().fill(PK.line).frame(height: 1).padding(.horizontal, 16)
            HStack(spacing: 9) { WelcomeSpinner(); Text("Waiting for your answer").foregroundStyle(PK.ink2) }.padding(.horizontal, 16).padding(.top, tight ? 9 : 12).padding(.bottom, tight ? 11 : 15)
        }
        if !done.isEmpty { section("Already done") { PKCard { ForEach(done) { t in row(WelcomeText.done(t, asking: true), hue(t), last: t == done.last) { WelcomeOn() } } } } }
    }
    private func step(_ n: Int, _ text: Text) -> some View {
        HStack(spacing: 11) {
            Text("\(n)").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Halo.Hue.ice.color).frame(width: 24, height: 24).background(ShareTile.back, in: Circle())
            text
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Done

    @ViewBuilder private var result: some View {
        let held = model.held, done = model.done
        WelcomeCheck(s: s, isFirst: model.isNew)
        if !held.isEmpty {
            section("Not on yet") {
                PKCard {
                    ForEach(held) { t in
                        let r = WelcomeText.held(t, model.state)
                        PKRow(r.title, sub: r.sub, last: t == held.last, lead: { PKTile(r.icon, .watch) }) {
                            if t == .login { Button("Open Login Items") { if let url = IncidentTemplates.loginItemsURL { NSWorkspace.shared.open(url) } }.buttonStyle(.pk) }
                            if t == .notices { Button("Open settings") { NotificationManager.openNotificationSettings() }.buttonStyle(.pk) }
                        }
                    }
                }
            }
        }
        if !done.isEmpty { section("Set up") { PKCard { ForEach(done) { t in row(WelcomeText.done(t), hue(t), last: t == done.last) { WelcomeOn() } } } } }
        if held.isEmpty, let left = WelcomeText.left(model.left) {
            (Text("Left off:").fontWeight(.semibold) + Text(" " + left).foregroundStyle(PK.ink2)).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 2)
        }
    }

    // MARK: From the downloaded disk

    @ViewBuilder private var disk: some View {
        PKCard {
            HStack(spacing: 34) {
                labelled("Mojo Pulse") {
                    let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
                    shape.fill(LinearGradient(colors: [PK.hex(0x12303a), PK.hex(0x0a121c)], startPoint: .topLeading, endPoint: .bottomTrailing)).strokeBorder(PK.hex(0x75ffe4).opacity(0.3))
                        .frame(width: 60, height: 60).overlay(HaloMark(size: 40, night: true)).shadow(color: .black.opacity(0.35), radius: 9, y: 6)
                }
                Image(systemName: "arrow.right").font(.system(size: 24, weight: .medium)).foregroundStyle(Halo.Hue.aqua.color).padding(.bottom, 24)
                labelled("Applications") { WelcomeFolder().frame(width: 66, height: 60) }
            }
            .frame(maxWidth: .infinity).padding(EdgeInsets(top: 24, leading: 16, bottom: 18, trailing: 16))
            .accessibilityElement(children: .ignore).accessibilityLabel("Mojo Pulse goes into Applications")
        }
        section("If it stays where it is") {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(WelcomeText.stays, id: \.self) { t in HStack(spacing: 8) { PKIcon("xmark", size: 11).foregroundStyle(PK.amberInk); Text(t) } }
            }
        }
        Text("Pulse closes, moves itself and opens again. Then you choose the rest.").foregroundStyle(PK.ink2).padding(.horizontal, 2)
    }
    private func labelled(_ name: String, @ViewBuilder _ picture: () -> some View) -> some View {
        VStack(spacing: 8) { picture(); Text(name).font(.system(size: 12.5, weight: .semibold)) }
    }
}

// MARK: - The left side

/// Who is talking, and where Pulse lives once this window is gone.
private struct WelcomeSide: View {
    let head: WelcomeText.Head
    @Environment(\.colorScheme) private var look
    private var dark: Bool { look == .dark }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 12)   // the window's own buttons
            ZStack {
                HaloWave().frame(height: 84).padding(.horizontal, -11)
                HaloRing(176) { HaloMark(size: 74) }
            }
            .frame(height: 176).frame(maxWidth: .infinity).accessibilityHidden(true)
            Text(head.title).font(.system(size: 21, weight: .semibold)).kerning(-0.5).fixedSize(horizontal: false, vertical: true).padding(.top, 4).padding(.bottom, 6).accessibilityAddTraits(.isHeader)
            Text(head.text).foregroundStyle(PK.ink2).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            menuBar
        }
        .padding(EdgeInsets(top: 14, leading: 18, bottom: 18, trailing: 18)).frame(width: 292).frame(maxHeight: .infinity).haloSurface(20, fill: PK.side)
        .padding([.vertical, .leading], 10)
    }

    private var menuBar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Look for the dot in your menu bar").fontWeight(.semibold).padding(.bottom, 7).accessibilityAddTraits(.isHeader)
            HStack(spacing: 11) {
                mark(0x4db866).frame(width: 25, height: 20).background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).inset(by: -0.75).stroke(PK.hex(0x4db866), lineWidth: 1.5))
                Image(systemName: "wifi").font(.system(size: 12, weight: .medium)); Image(systemName: "battery.75percent").font(.system(size: 14)); Text("9:41 AM").font(.system(size: 12)).monospacedDigit()
            }
            .foregroundStyle(PK.hex(0xf1f6fd)).padding(.horizontal, 11).frame(maxWidth: .infinity, alignment: .trailing).frame(height: 28)
            .background(LinearGradient(colors: [PK.hex(0x1d3350), PK.hex(0x2b2550)], startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 8, style: .continuous)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) { line(0x4db866, "Green:", "all is well"); line(dark ? 0xf7c948 : 0xd99a00, "Yellow:", "have a look when you can"); line(dark ? 0xff6f80 : 0xe0334a, "Red:", "this needs you now"); line(0x4db866, "Ring:", "web pages go through a VPN", ring: true) }.padding(.top, 10)
        }
    }
    /// The same shapes as in the menu bar.
    private func mark(_ c: UInt32, ring: Bool = false) -> some View {
        ZStack { if ring { Circle().stroke(PK.hex(c), lineWidth: 1.5).frame(width: 13, height: 13) }; Circle().fill(PK.hex(c)).frame(width: ring ? 6 : 8.6, height: ring ? 6 : 8.6) }.frame(width: 15, height: 15)
    }
    private func line(_ c: UInt32, _ name: String, _ text: String, ring: Bool = false) -> some View {
        HStack(spacing: 9) { mark(c, ring: ring); Text(name).fontWeight(.semibold) + Text(" " + text).foregroundStyle(PK.ink2) }.font(.system(size: 12.5)).accessibilityElement(children: .combine)
    }
}

// MARK: - Small parts

/// The answer of the check that ran while the window was open.
private struct WelcomeCheck: View {
    let s: PulseServices, isFirst: Bool
    @ObservedObject private var engine: DetectorEngine
    @ObservedObject private var security: SecurityCollector
    @ObservedObject private var safety: NetworkSafetyModel
    @ObservedObject private var system: SystemCollector
    @StateObject private var ports = OpenPortsModel()
    @State private var updates = SecurityUpdates.checking

    init(s: PulseServices, isFirst: Bool) { self.s = s; self.isFirst = isFirst; engine = s.engine; security = s.security; safety = s.networkSafety; system = s.system }

    private var reading: HomeReading {
        #if DEBUG
        if let fake = HomeSamples.reading { return fake }
        #endif
        return .look(s, ports: ports, updates: updates, allowed: engine.allowedForGood())
    }

    var body: some View {
        let h = WelcomeText.check(reading, isFirst: isFirst)
        PKCard {
            HStack(spacing: 13) {
                HomeDisc(tone: h.tone)
                VStack(alignment: .leading, spacing: 1) {
                    Text(h.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(PK.ink)
                    Text(h.text).foregroundStyle(PK.ink2).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 15).padding(.vertical, 13).accessibilityElement(children: .combine)
        }
        .task {
            safety.refreshIfStale(); ports.refresh()
            updates = await .read()
        }
    }
}

private struct WelcomeTile: View {
    let icon: String, hue: Halo.Hue
    @Environment(\.colorScheme) private var look
    var body: some View {
        RoundedRectangle(cornerRadius: 9, style: .continuous).fill(hue.color.opacity(look == .dark ? 0.15 : 0.11)).strokeBorder(hue.color.opacity(0.3)).frame(width: 30, height: 30)
            .overlay(PKIcon(icon, size: 14).foregroundStyle(hue.color))
    }
}

private struct WelcomeOn: View {
    var body: some View { HStack(spacing: 4) { PKIcon("checkmark", size: 11); Text("On").fontWeight(.semibold) }.foregroundStyle(PK.blue) }
}

/// Pulse's line in Halo's colors, without a ring of its own. `night` is for a
/// dark tile, which stays dark in light mode too.
struct HaloMark: View {
    let size: CGFloat; var night = false
    var body: some View {
        let colors = night ? [PK.hex(0x5df0d8), PK.hex(0x8abfff), PK.hex(0xbf9ef9)] : [Halo.Hue.aqua.color, Halo.Hue.ice.color, Halo.Hue.lilac.color]
        PulseLine().stroke(LinearGradient(stops: [.init(color: colors[0], location: 0), .init(color: colors[1], location: 0.55), .init(color: colors[2], location: 1)], startPoint: .topLeading, endPoint: .bottomTrailing),
                           style: StrokeStyle(lineWidth: size / 12, lineCap: .round, lineJoin: .round))
            .frame(width: size * 0.6, height: size * 0.4).frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// Goes round while Pulse waits for someone.
private struct WelcomeSpinner: View {
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        ZStack {
            Circle().stroke(PK.ink3.opacity(0.35), lineWidth: 1.8)
            if still || PageDrawing.on { arc } else {
                TimelineView(.animation) { t in arc.rotationEffect(.degrees(t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.1) / 1.1 * 360)) }
            }
        }
        .frame(width: 13, height: 13).accessibilityHidden(true)
    }
    private var arc: some View { Circle().trim(from: 0, to: 0.25).stroke(Halo.Hue.aqua.color, style: StrokeStyle(lineWidth: 1.8, lineCap: .round)).rotationEffect(.degrees(-90)) }
}

/// The Applications folder.
private struct WelcomeFolder: View {
    var body: some View {
        Canvas { c, _ in
            let ice = Halo.Hue.ice.color
            var f = Path()
            f.move(to: CGPoint(x: 4, y: 12)); f.addArc(tangent1End: CGPoint(x: 4, y: 6), tangent2End: CGPoint(x: 24, y: 6), radius: 6); f.addLine(to: CGPoint(x: 24, y: 6)); f.addLine(to: CGPoint(x: 30, y: 13))
            f.addArc(tangent1End: CGPoint(x: 62, y: 13), tangent2End: CGPoint(x: 62, y: 54), radius: 6); f.addArc(tangent1End: CGPoint(x: 62, y: 54), tangent2End: CGPoint(x: 4, y: 54), radius: 6)
            f.addArc(tangent1End: CGPoint(x: 4, y: 54), tangent2End: CGPoint(x: 4, y: 12), radius: 6); f.closeSubpath()
            c.fill(f, with: .color(ice.opacity(0.28))); c.stroke(f, with: .color(ice), lineWidth: 1.6)
            var a = Path(); a.addLines([CGPoint(x: 24, y: 41), CGPoint(x: 33, y: 23), CGPoint(x: 42, y: 41)]); a.move(to: CGPoint(x: 27, y: 35)); a.addLine(to: CGPoint(x: 39, y: 35))
            c.stroke(a, with: .color(ice), style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
        }
    }
}

/// Taller than the buttons in the pages: here they are what the window is for.
struct WelcomeButtonStyle: ButtonStyle {
    var main = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 13, weight: main ? .semibold : .medium)).lineLimit(1).fixedSize().foregroundStyle(main ? PK.onSel : PK.ink).padding(.horizontal, 18).frame(height: 34)
            .background { Capsule(style: .circular).fill(main ? PK.sel : PK.btn).shadow(color: main ? PK.glow : .clear, radius: 9, y: 2).overlay(Capsule(style: .circular).strokeBorder(main ? .clear : PK.line)) }
            .opacity(enabled ? (c.isPressed ? 0.7 : 1) : 0.45).contentShape(Capsule(style: .circular))
    }
}
extension ButtonStyle where Self == WelcomeButtonStyle {
    static var welcome: WelcomeButtonStyle { WelcomeButtonStyle() }
    static var welcomeMain: WelcomeButtonStyle { WelcomeButtonStyle(main: true) }
}
