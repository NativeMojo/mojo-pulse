import AIModel
import AppKit
import SwiftUI

/// "What is it?": unplug things one by one, and see the gadget go away. From the
/// design signed off on 2026-12-27.
struct HuntPage: View {
    let item: DevicesReading.Item, allowed: Bool
    let device: () -> LANDevice?, look: () -> Void, allow: () -> Void, save: (String, DeviceKind, LANDevice?) -> Void, flag: () -> Void, go: (AroundWhere.Part) -> Void
    @StateObject private var model = GadgetHunt()
    /// Who it was before it went away: the list of neighbors forgets it.
    @State private var met: LANDevice?
    @State private var kind = DeviceKind.plug
    @State private var name = ""
    @State private var width: CGFloat = 860

    private var hunt: Hunt {
        #if DEBUG
        if let h = NetSamples.hunt { return h }
        #endif
        return model.hunt
    }
    private static let kinds: [(DeviceKind, String)] = [(.plug, "Smart plug"), (.lamp, "Lamp"), (.camera, "Camera"), (.speaker, "Speaker"), (.unknown, "Something else")]
    private var called: String { name.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty ?? (kind == .unknown ? "" : Self.kinds.first { $0.0 == kind }?.1 ?? "") }

    var body: some View {
        let h = hunt, t = HuntText.make(h, name: item.name, flagged: item.device.flag != nil), wide = width > 700
        PKPage("What is it?", "Unplug things one by one. Pulse watches this one gadget.", flush: true, back: PKBack(item.name) { leave(.page) }) {
            OverviewBody { stage(h, t, wide) } content: {
                if t.asksWhat { what(wide) } else if [.asks, .here, .slow, .waits].contains(h.step) || { if case .brief = h.step { true } else { false } }() {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: wide ? 3 : 1), alignment: .leading, spacing: wide ? 12 : 8) {
                        tip("powerplug", "Things people forget", "Air cleaners, scales, garage doors, sprinklers, chargers with an app.")
                        if h.listens { tip("clock", "Give it five minutes", "Pulse only hears it now and then.") } else { tip("clock", "Give it ten seconds", "Pulse knocks every 2 seconds, and waits for five misses.") }
                        tip("battery.75percent", "Not everything has a plug", "Take the battery out of sensors and buttons.")
                    }
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onAppear {
            #if DEBUG
            if NetSamples.hunt != nil { name = "Coffee corner plug"; return }
            #endif
            if allowed, !model.isRunning { start() }
        }
        .onDisappear { model.stop() }
    }

    private func start() { met = device(); model.start(ip: { device()?.ip }, look: look) }
    private func leave(_ p: AroundWhere.Part) { model.stop(); go(p) }
    private func act(_ a: HuntText.Act) {
        switch a {
        case .start: allow(); start()
        case .cancel, .stop, .done: leave(.page)
        case .goOn: model.hunt.goOn()
        case .nothing: model.hunt.step = .mystery
        case .away: leave(.away)
        case .flag: flag(); leave(.page)
        case .settings: SystemPane.open(AroundText.localNetworkURL)
        }
    }

    // MARK: The gadget, and its heartbeat

    private func stage(_ h: Hunt, _ t: HuntText, _ wide: Bool) -> some View {
        let low = t.asksWhat, high: CGFloat = wide ? low ? 476 : 536 : 560
        return GeometryReader { g in
            let w = g.size.width, r: CGFloat = wide ? low ? 158 : 176 : 112, at = CGPoint(x: wide ? w * 0.71 : w / 2, y: wide ? low ? 186 : 206 : 318)
            let light = t.good ? PK.hex(0x5df0d8) : PK.hex(0x8abfff), side: CGFloat = wide ? 226 : 150
            ZStack(alignment: .topLeading) {
                Radar(at: at, radius: r, light: light, good: t.good, moves: !t.good && !t.faded)
                if let i = DevicePictures.large(t.good && !t.asksWhat && h.step == .sure ? item.picture : DeviceKind.picture(item.device.isRiddle ? item.device.kind : h.step == .sure ? item.device.kind : .gadget, warm: false, plain: false)) { i.resizable().interpolation(.high).frame(width: side, height: side).opacity(t.faded ? 0.3 : 1).position(x: at.x, y: at.y - 6).accessibilityHidden(true) }
                if t.good, t.faded { CheckDot(size: 62, dark: true).shadow(color: PK.hex(0x5df0d8).opacity(0.66), radius: 22).position(x: at.x, y: at.y - 6) }
                pill(t, light).position(x: at.x, y: at.y + r * 0.86 + (wide ? 22 : 18))
                VStack(alignment: .leading, spacing: 0) {
                    Text(t.title).font(.system(size: 25, weight: .semibold)).kerning(-0.6).foregroundStyle(t.good ? PK.hex(0x5df0d8) : AIStage.ink).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                    Text(t.text).font(.system(size: 13.5)).lineSpacing(2.5).foregroundStyle(AIStage.ink2).fixedSize(horizontal: false, vertical: true).padding(.top, 9)
                    PKFlow(insets: EdgeInsets(top: 14, leading: 0, bottom: 0, trailing: 0), spacing: 8) {
                        ForEach(t.buttons, id: \.label) { b in if b.main { Button(b.label) { act(b.act) }.buttonStyle(.pkMain) } else { Button(b.label) { act(b.act) }.buttonStyle(.pk) } }
                    }
                }
                .frame(width: wide ? min(340, w * 0.38) : max(200, w - 44), alignment: .leading).padding(.leading, 22).padding(.top, wide ? 38 : 18)
                if !t.trace.isEmpty {
                    VStack { Spacer(minLength: 0); trace(h, t, wide) }.padding(.horizontal, 22).padding(.bottom, 16)
                }
            }
        }
        .frame(height: t.trace.isEmpty ? high - 80 : high).background(AIStage.out).clipped().environment(\.colorScheme, .dark)
        .overlay(alignment: .top) { AIStage.line.frame(height: 1) }.overlay(alignment: .bottom) { AIStage.line.frame(height: 1) }
    }

    private func pill(_ t: HuntText, _ light: Color) -> some View {
        HStack(spacing: 7) { PKIcon(t.pill.icon, size: 13); Text(t.pill.text).font(.system(size: 12.5, weight: .semibold)).lineLimit(1).monospacedDigit() }
            .foregroundStyle(light).padding(.horizontal, 11).frame(height: 28)
            .background(PK.hex(0x07131f).opacity(0.85), in: Capsule(style: .circular)).overlay(Capsule(style: .circular).strokeBorder(light.opacity(0.4))).shadow(color: light.opacity(0.35), radius: 9).fixedSize().accessibilityElement(children: .combine)
    }

    private func trace(_ h: Hunt, _ t: HuntText, _ wide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack { Text(t.trace).fontWeight(.semibold).foregroundStyle(AIStage.ink); Spacer(); Text("The past minute").foregroundStyle(AIStage.ink2) }.font(.system(size: 12))
            HeartTrace(hunt: h, count: wide ? 30 : 20).frame(height: 54)
        }
        .padding(EdgeInsets(top: 9, leading: 14, bottom: 8, trailing: 14)).modifier(AroundPlate()).accessibilityElement(children: .ignore).accessibilityLabel(t.trace)
    }

    // MARK: Below

    private func tip(_ icon: String, _ title: String, _ text: String) -> some View {
        PKCard {
            HStack(alignment: .top, spacing: 12) {
                PKTile(icon)
                VStack(alignment: .leading, spacing: 0) { Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(PK.ink); Text(text).font(.system(size: 12)).foregroundStyle(PK.ink2) }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
        }
    }

    private func what(_ wide: Bool) -> some View {
        PKSection("What did you unplug?") {
            PKCard {
                VStack(alignment: .leading, spacing: 13) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: wide ? 5 : 3), spacing: 8) {
                        ForEach(Self.kinds, id: \.1) { k, word in
                            let on = k == kind, shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
                            Button { kind = k } label: {
                                VStack(spacing: 6) { DeviceWell(picture: k.rawValue, size: 46); Text(word).font(.system(size: 12.5, weight: on ? .semibold : .medium)).foregroundStyle(PK.ink).lineLimit(1) }
                                    .padding(.top, 10).padding(.bottom, 9).frame(maxWidth: .infinity).background(on ? PKTone.ok.bg : PK.btn, in: shape).overlay(shape.strokeBorder(on ? PKTone.ok.ink : PK.line, lineWidth: on ? 1.5 : 1)).contentShape(shape)
                            }
                            .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                    HStack(spacing: 10) {
                        Text("Its name").font(.system(size: 13)).foregroundStyle(PK.ink2)
                        TextField("Its name", text: $name, prompt: Text(kind == .unknown ? "Such as Garage door" : "Such as Coffee corner")).textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(PK.ink).padding(.horizontal, 11).frame(height: 30).frame(maxWidth: 300)
                            .background(PK.pair(0xffffff, 0x070d14), in: RoundedRectangle(cornerRadius: 10, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(PK.line)).onSubmit(keep)
                        Button("Save it", action: keep).buttonStyle(.pkMain).disabled(called.isEmpty)
                        Spacer(minLength: 0)
                    }
                }
                .padding(.horizontal, 14).padding(.top, 13).padding(.bottom, 14)
            }
        }
    }
    private func keep() { let n = String(called.prefix(60)); guard !n.isEmpty else { return }; save(n, kind, device() ?? met); model.hunt.save(); if model.hunt.step == .sure { model.stop() } }
}

/// Rings that go out from the gadget while Pulse asks it. Dotted once it is gone.
private struct Radar: View {
    let at: CGPoint, radius: CGFloat, light: Color, good: Bool, moves: Bool
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.isSeen) private var seen
    var body: some View {
        let paused = still || PageDrawing.on || !moves
        TimelineView(.animation(minimumInterval: 1 / PageDrawing.rate, paused: paused || !seen)) { t in
            Canvas { c, _ in
                func ring(_ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: at.x - r, y: at.y - r, width: 2 * r, height: 2 * r)) }
                c.fill(ring(radius * 1.5), with: .radialGradient(Gradient(colors: [PK.hex(good ? 0x1b5a5f : 0x1c3f66).opacity(0.95), PK.hex(0x0b1a27).opacity(0)]), center: at, startRadius: 0, endRadius: radius * 1.5))
                for (k, f) in [0.62, 0.82, 1.0].enumerated() { c.stroke(ring(radius * f), with: .color(light.opacity(moves ? 0.62 - 0.17 * Double(k) : 0.45)), style: moves ? StrokeStyle(lineWidth: 1.7) : StrokeStyle(lineWidth: 1.1, lineCap: .round, dash: [2, 7])) }
                if moves {
                    let time = paused ? 0.9 : t.date.timeIntervalSinceReferenceDate
                    for d in [0.0, 1.2, 2.4] { let p = ((time + d) / 3.6).truncatingRemainder(dividingBy: 1); c.stroke(ring(radius * (0.5 + 0.62 * p)), with: .color(light.opacity(0.55 * (1 - p))), lineWidth: 1.7) }
                }
                for q in [56.0, 88, 124] { c.stroke(Path(ellipseIn: CGRect(x: at.x - q, y: at.y + radius * 0.86 - q * 0.2, width: 2 * q, height: q * 0.4)), with: .color(light.opacity(0.5 - q / 320)), lineWidth: 1) }
            }
        }
        .accessibilityHidden(true)
    }
}

/// One spike for every answer. The line goes on dotted once there are none.
struct HeartTrace: View {
    let hunt: Hunt, count: Int
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.isSeen) private var seen
    var body: some View {
        let paused = still || PageDrawing.sampled || ![.here, .slow, .gone, .waits].contains(hunt.step)
        TimelineView(.animation(minimumInterval: 1 / PageDrawing.rate, paused: paused || !seen)) { t in
            Canvas { c, s in draw(&c, s, paused ? hunt.beats.last?.at ?? Date() : t.date) }
        }
        .clipped()
    }

    private func draw(_ c: inout GraphicsContext, _ s: CGSize, _ now: Date) {
        let step = s.width / CGFloat(count), base = s.height * 0.66, end = s.width - 5, aqua = PK.hex(0x5df0d8), ice = PK.hex(0x8abfff), gray = PK.hex(0x98abc0)
        // Two seconds behind, so a new answer comes in from the right.
        func x(_ d: Date) -> CGFloat { end - CGFloat(now.timeIntervalSince(d) / Hunt.every) * step }
        let gone = [.gone, .waits].contains(hunt.step) && !hunt.isBack, stop = gone ? hunt.seen.map { x($0) + step * 0.4 } ?? 0 : end
        var p = Path(); p.move(to: CGPoint(x: 0, y: base))
        for (k, b) in hunt.beats.enumerated() where b.ok {
            let m = x(b.at), a = s.height * (0.56 + 0.07 * Double((k * 7 + Int(b.at.timeIntervalSince1970)) % 10) / 10); if m < -step { continue }
            p.addLine(to: CGPoint(x: m - step * 0.27, y: base)); p.addQuadCurve(to: CGPoint(x: m - step * 0.15, y: base), control: CGPoint(x: m - step * 0.21, y: base - s.height * 0.1))
            p.addLine(to: CGPoint(x: m - step * 0.07, y: base + s.height * 0.07)); p.addLine(to: CGPoint(x: m, y: base - a)); p.addLine(to: CGPoint(x: m + step * 0.08, y: base + s.height * 0.24)); p.addLine(to: CGPoint(x: m + step * 0.15, y: base))
        }
        p.addLine(to: CGPoint(x: max(stop, 0), y: base))
        let color = GraphicsContext.Shading.linearGradient(Gradient(stops: [.init(color: ice.opacity(0.15), location: 0), .init(color: ice, location: 0.5), .init(color: aqua, location: 1)]), startPoint: .zero, endPoint: CGPoint(x: max(1, stop), y: 0))
        var soft = c; soft.opacity = 0.13; soft.stroke(p, with: color, style: StrokeStyle(lineWidth: 7, lineJoin: .round)); c.stroke(p, with: color, style: StrokeStyle(lineWidth: 1.9, lineCap: .round, lineJoin: .round))
        if gone {
            var d = Path(); d.move(to: CGPoint(x: max(0, stop), y: base)); d.addLine(to: CGPoint(x: end, y: base)); c.stroke(d, with: .color(gray), style: StrokeStyle(lineWidth: 1.9, lineCap: .round, dash: [1, 7]))
            if stop > 0 { var l = Path(); l.move(to: CGPoint(x: stop, y: -4)); l.addLine(to: CGPoint(x: stop, y: s.height)); c.stroke(l, with: .color(aqua.opacity(0.8)), lineWidth: 1.4) }
        } else { c.fill(Path(ellipseIn: CGRect(x: end - 7, y: base - 7, width: 14, height: 14)), with: .color(aqua.opacity(0.3))) }
        c.fill(Path(ellipseIn: CGRect(x: end - 3.5, y: base - 3.5, width: 7, height: 7)), with: .color(gone ? gray : aqua))
    }
}

// MARK: - Keeping it away

/// What only the router can do, step by step.
struct AwayPage: View {
    let item: DevicesReading.Item, maker: String?, back: () -> Void
    @State private var copied: String?
    @State private var width: CGFloat = 860

    var body: some View {
        let wide = width > 700, noun = AroundText.noun(item.device), app = maker.map { "Yours is made by \($0)." } ?? "The one you set up your Wi-Fi with."
        PKPage("Put it on its own", "Two ways to keep it away from your other devices", back: PKBack(item.name, back)) {
            Text("Pulse cannot do this for you, because only your router decides who may talk to whom. You need the app of your router.").font(.system(size: 13.5)).lineSpacing(2.5).foregroundStyle(PK.ink2).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 660, alignment: .leading)
            grid(wide) {
                way("number", .ok, "On its own", "It stays online, but cannot reach your other devices.", best: true, [("Open the app of your router", app), ("Look for a network for gadgets", "It may be called guest network, IoT network or device isolation."), ("Move the \(noun) there", "Find it in the list by its number below.")])
                way("nosign", .neutral, "Blocked", "It is off your Wi-Fi, until you change your mind.", best: false, [("Open the app of your router", app), ("Find the \(noun), and block or pause it", "Find it in the list by its number below."), ("See what stops working at home", "Then you know what it was.")])
            }
            grid(wide) {
                PKSection("How to find it in the list") {
                    PKCard { number(item.device.ip, "Its address right now", last: false); number(item.id, item.device.hidden ? "The number it uses on this network. Your router shows the same one." : "Its fixed number. Your router shows the same one.", last: true) }
                }
                PKSection("And then") {
                    PKCard {
                        PKRow("It disappears from this page", sub: "Then it worked. Pulse cannot see it any more.") { PKTile("checkmark", .ok) } trail: { EmptyView() }
                        PKRow("Is nobody missing it?", sub: "Change your Wi-Fi password, and it stays out.", last: true) { PKTile("wifi") } trail: { EmptyView() }
                    }
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private func grid(_ wide: Bool, @ViewBuilder _ c: () -> some View) -> some View { LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: wide ? 2 : 1), alignment: .leading, spacing: 16, content: c) }

    private func way(_ icon: String, _ tone: PKTone, _ title: String, _ text: String, best: Bool, _ steps: [(String, String)]) -> some View {
        PKCard {
            HStack(spacing: 12) {
                PKTile(icon, tone, size: 36)
                VStack(alignment: .leading, spacing: 0) { Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(PK.ink).accessibilityAddTraits(.isHeader); Text(text).font(.system(size: 12.5)).foregroundStyle(PK.ink2) }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                if best { PKPill("Best first step", .ok) }
            }
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 12).overlay(alignment: .bottom) { PK.line.frame(height: 1) }
            VStack(alignment: .leading, spacing: 18) {
                ForEach(Array(steps.enumerated()), id: \.offset) { n, s in
                    HStack(alignment: .top, spacing: 12) {
                        Text("\(n + 1)").font(.system(size: 13, weight: .bold)).foregroundStyle(PK.onSel).frame(width: 26, height: 26).background(PK.sel, in: Circle())
                        VStack(alignment: .leading, spacing: 0) { Text(s.0).font(.system(size: 13, weight: .semibold)).foregroundStyle(PK.ink); Text(s.1).font(.system(size: 12)).foregroundStyle(PK.ink2) }.fixedSize(horizontal: false, vertical: true).padding(.top, 3).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 15)
        }
    }

    private func number(_ value: String, _ text: String, last: Bool) -> some View {
        PKRow(value, sub: text, last: last) { PKTile("number") } trail: {
            Button(copied == value ? "Copied" : "Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(value, forType: .string); copied = value }.buttonStyle(.pk).accessibilityLabel("Copy \(value)")
        }
    }
}
