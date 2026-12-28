import AIModel
import AppKit
import SwiftUI

/// One device: whose it is, how sure Pulse is, and a scan on the user's word.
/// From the design signed off on 2026-12-27.
struct DevicePage: View {
    let item: DevicesReading.Item, reading: DevicesReading, stage: DeviceStory.Stage
    let act: (DeviceStory.Act) -> Void, back: () -> Void
    /// Turns one of the four things on or off that Pulse tells about a flagged device.
    var rule: (DeviceStory.Rule, Bool) -> Void = { _, _ in }
    @State private var copied = false
    @State private var width: CGFloat = 860

    var body: some View {
        let d = DeviceStory.make(item, reading, stage), wide = width > 700
        PKPage(d.title, d.subtitle, back: PKBack(PulsePage.devices.title) { back() }) {
            if wide {
                HStack(alignment: .top, spacing: 16) { DeviceStage(story: d).frame(width: 330, height: d.layout != .plain ? 392 : d.note.isEmpty ? d.found.isEmpty ? 366 : 340 : 384); about(d) }
            } else { DeviceStage(story: d, small: true).frame(height: 226); about(d) }
            if d.layout != .plain, let row = d.days {
                PKSection("When it was here", note: "Only while this Mac was awake", beside: true) { PKCard { WeekHead(now: reading.now).padding(.leading, 3); Canvas { c, s in WeekLine.draw(&c, s, row, warm: d.tone == .warm) }.frame(height: 49).accessibilityLabel("The past seven days") } }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: wide ? 2 : 1), alignment: .leading, spacing: 16) {
                if d.layout == .gadget { PKSection("What it could do") { PKCard { ForEach(Array(d.could.enumerated()), id: \.offset) { n, t in PKRow(t.title, sub: t.text, last: n == d.could.count - 1) { PKTile(t.icon, t.good ? .ok : .neutral) } trail: { EmptyView() } } } } } else { PKSection(d.layout == .flagged ? "Since you flagged it" : "What it did") {
                    PKCard {
                        if d.steps.isEmpty { Text("Nothing in the past two days").foregroundStyle(PK.ink2).padding(14) }
                        ForEach(Array(d.steps.enumerated()), id: \.offset) { n, x in AroundStep(time: x.time, title: x.title, text: x.text, warm: x.warm, first: n == 0, last: n == d.steps.count - 1) }
                    }
                } }
                PKSection("What you can do") {
                    PKCard {
                        ForEach(Array(d.tips.enumerated()), id: \.offset) { n, t in
                            PKRow(t.title, sub: t.text, last: n == d.tips.count - 1) { PKTile(t.icon, t.warm ? .watch : .neutral) } trail: {
                                if let a = t.act { Button(t.label) { act(a) }.buttonStyle(.pk).disabled(isScanning && [.scan, .deeper].contains(a) || !item.here && [.scan, .deeper, .find].contains(a)) }
                            }
                        }
                    }
                }
            }
            if !d.found.isEmpty { PKSection("How sure is Pulse?") { lines(d.sure) } }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private var isScanning: Bool { if case .running = stage { true } else { false } }

    private func about(_ d: DeviceStory) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(d.question).font(.system(size: 21, weight: .semibold)).kerning(-0.4).foregroundStyle(d.tone == .warm ? PKTone.watch.ink : PK.ink).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                Text(d.text).font(.system(size: 13.5)).lineSpacing(2).foregroundStyle(PK.ink2).fixedSize(horizontal: false, vertical: true)
                PKFlow(insets: EdgeInsets(top: 8, leading: 0, bottom: 0, trailing: 0), spacing: 8) { ForEach(d.buttons, id: \.label) { button($0) } }
                if !d.note.isEmpty { HStack(spacing: 7) { PKIcon("eye", size: 12); Text(d.note).font(.system(size: 12)) }.foregroundStyle(PK.ink3).padding(.top, 6) }
            }
            if d.layout == .flagged { PKSection("Tell me right away when") { PKCard { ForEach(DeviceStory.Rule.allCases, id: \.self) { rule($0) } } } } else if d.layout == .gadget { PKSection("What Pulse knows") { lines(d.sure) } } else if d.found.isEmpty { PKSection("How sure is Pulse?") { lines(d.sure) } } else { PKSection("What the scan found") { lines(d.found) } }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func button(_ b: DeviceStory.Button) -> some View {
        let press = {
            if b.act == .copy { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(item.device.ip, forType: .string); copied = true } else { act(b.act) }
        }
        let gone = !item.here && [.scan, .scanNow, .deeper, .find].contains(b.act), label = b.act == .copy && copied ? "Copied" : b.label
        if b.main { Button(label, action: press).buttonStyle(.pkMain).disabled(gone) } else { Button(label, action: press).buttonStyle(.pk).disabled(gone) }
    }

    private func rule(_ r: DeviceStory.Rule) -> some View {
        let f = item.device.flag, noun = AroundText.noun(item.device)
        let (icon, title, text, on): (String, String, String, Bool) = switch r {
        case .used: ("folder.badge.person.crop", "It opens something on this Mac", "Files, screen or anything else.", true)
        case .changes: ("tag", "It gets a new name or address", "That can mean somebody changed it.", f?.changes ?? true)
        case .moves: ("arrow.triangle.2.circlepath", "It leaves, or comes back", "After it was away for more than an hour.", f?.moves ?? true)
        case .doors: ("door.left.hand.open", "A door opens on it", "Pulse scans it once a day. The \(noun) may notice.", f?.doors ?? false)
        }
        return PKRow(title, sub: text, last: r == .doors) { PKTile(icon, on ? .watch : .neutral) } trail: {
            if r == .used { PKPill("Always", .watch) } else { PKSwitch(label: title, isOn: Binding { on } set: { rule(r, $0) }) }
        }
    }

    private func lines(_ all: [DeviceStory.Line]) -> some View { PKCard { ForEach(Array(all.enumerated()), id: \.offset) { n, l in SureLine(line: l, last: n == all.count - 1) } } }
}

extension AroundTone {
    var ink: Color { switch self { case .ok: PKTone.ok.ink; case .say: PK.pair(0x2670c0, 0x8abfff); case .none: PK.ink3; case .warm: PKTone.watch.ink; case .bad: PKTone.serious.ink } }
    var back: Color { switch self { case .ok: PKTone.ok.bg; case .say: PK.pair(0xe0ecf9, 0x182b44); case .none: PK.btn; case .warm: PKTone.watch.bg; case .bad: PKTone.serious.bg } }
    /// A dot on a line, in both looks.
    var dot: Color { switch self { case .ok: PK.pair(0x00958c, 0x5df0d8); case .say, .none: PK.pair(0x2670c0, 0x8abfff); case .warm: PK.pair(0xc25e12, 0xffb072); case .bad: PK.pair(0xc23a50, 0xff9aa6) } }
    /// On the dark plate around a device.
    var light: Color { switch self { case .ok: PK.hex(0x5df0d8); case .say, .none: PK.hex(0x8abfff); case .warm: PK.hex(0xffb072); case .bad: PK.hex(0xff9aa6) } }
}

/// Something that tells who a device is, or that a scan found, and what it is worth.
struct SureLine: View {
    let line: DeviceStory.Line, last: Bool
    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 9, style: .continuous).fill(line.tone.back).frame(width: 30, height: 30).overlay(PKIcon(line.icon, size: 14).foregroundStyle(line.tone.ink))
            if !line.who.isEmpty { Text(line.who).foregroundStyle(PK.ink2).frame(width: 74, alignment: .leading) }
            VStack(alignment: .leading, spacing: 0) {
                Text(line.title).fontWeight(.semibold).foregroundStyle(line.who.isEmpty && line.tone == .warm ? PKTone.watch.ink : PK.ink).textSelection(.enabled)
                Text(line.text).font(.system(size: 12)).foregroundStyle(PK.ink2)
            }
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            Text(line.word).font(.system(size: 12, weight: .semibold)).foregroundStyle(line.tone.ink).lineLimit(1).fixedSize().padding(.horizontal, 9).frame(height: 22).background(line.tone.back, in: Capsule(style: .circular))
        }
        .font(.system(size: 13)).padding(.horizontal, 13).padding(.vertical, line.who.isEmpty ? 10 : 9)
        .overlay(alignment: .bottom) { if !last { PK.line.frame(height: 1) } }.accessibilityElement(children: .combine)
    }
}

// MARK: - The device on its plate

/// The device in 3D inside a ring. A closed ring that glows: somebody vouched for it.
/// A broken one: nobody has. After a scan the ring is its doors, and the open ones light up.
struct DeviceStage: View {
    let story: DeviceStory; var small = false
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var up = false
    @State private var turns = false
    private var turn: Double { turns ? 360 : 0 }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous), warm = story.tone == .warm, light = story.tone.light, moves = !still && !PageDrawing.on
        GeometryReader { g in
            let w = g.size.width, h = g.size.height, k = small ? 0.40 : 0.44, ghost = story.ghost != nil, full = min(w, h * 0.8) * 0.385
            let at = CGPoint(x: ghost ? w * (small ? 0.60 : 0.655) : w / 2, y: (h * k).rounded()), doors = story.ring != .plain, r = ghost ? full * 0.8 : small && doors ? full * 0.82 : full
            // The marks of open doors stand out, so a small circle leaves room for them.
            let side = small ? doors ? 130.0 : 146 : ghost ? 206 : story.picture.hasPrefix("mac") ? 262 : story.picture.hasPrefix("speaker") ? 236 : story.found.isEmpty ? 250 : 222
            ZStack {
                RadialGradient(stops: [.init(color: PK.hex(warm ? 0x4b3323 : story.tone == .ok ? 0x14384a : 0x173150), location: 0), .init(color: PK.hex(0x0d1a26), location: 0.46), .init(color: PK.hex(0x060e17), location: 0.80)], center: UnitPoint(x: 0.5, y: k), startRadius: 0, endRadius: hypot(w, h) * 0.62)
                Canvas { c, s in
                    for q in [62.0, 92, 128, 168] { c.stroke(Path(ellipseIn: CGRect(x: s.width / 2 - q, y: s.height * 0.8 - q * 0.24, width: 2 * q, height: q * 0.48)), with: .color(light.opacity(0.75 - q / 270)), lineWidth: q < 90 ? 1.6 : 1) }
                }
                ring(r, moves).position(at)
                if let name = story.ghost, let i = DevicePictures.large(name) {
                    let q = side * 0.74, x = w * (small ? 0.36 : 0.225)
                    i.resizable().interpolation(.high).frame(width: q, height: q).opacity(0.72).position(x: x, y: at.y - 4)
                    CheckDot(size: 24, dark: true).shadow(color: PK.hex(0x5df0d8).opacity(0.66), radius: 8).position(x: x, y: at.y + q * 0.40 + 12)
                }
                if let i = DevicePictures.large(story.picture) { i.resizable().interpolation(.high).frame(width: side, height: side).position(at).offset(y: up ? -7 : 0) }
                pill.position(x: w / 2, y: h - 28)
            }
        }
        .background(PK.hex(0x060e17)).clipShape(shape).overlay(shape.strokeBorder(light.opacity(0.24)))
        .floats($up, moves: moves).endless(.linear(duration: 60).repeatForever(autoreverses: false), $turns, moves: moves)
        .accessibilityElement(children: .ignore).accessibilityLabel(story.pill.text)
    }

    private var pill: some View {
        HStack(spacing: 7) { PKIcon(story.pill.icon, size: 13); Text(story.pill.text).font(.system(size: 12.5, weight: .semibold)).lineLimit(1).monospacedDigit() }
            .foregroundStyle(story.tone.light).padding(.horizontal, 11).frame(height: 28)
            .background(PK.hex(0x07131f).opacity(0.85), in: Capsule(style: .circular)).overlay(Capsule(style: .circular).strokeBorder(story.tone.light.opacity(0.4))).shadow(color: story.tone.light.opacity(0.35), radius: 9).fixedSize()
    }

    @ViewBuilder private func ring(_ r: Double, _ moves: Bool) -> some View {
        let box = 2 * r + 60
        switch story.ring {
        case .plain where story.tone == .ok:
            ZStack {
                Circle().stroke(PK.hex(0x5df0d8).opacity(0.13), lineWidth: 9)
                Circle().stroke(LinearGradient(colors: [PK.hex(0x5df0d8), PK.hex(0x8abfff), PK.hex(0xbf9ef9)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 2.4)
            }
            .frame(width: 2 * r, height: 2 * r)
            Canvas { c, s in
                for k in 0..<72 { let a = Double(k) * .pi / 36, big = k % 6 == 0; c.stroke(Self.tick(s, a, r + 9, big ? 7 : 4), with: .color(PK.hex(0x5df0d8).opacity(big ? 0.75 : 0.32)), style: StrokeStyle(lineWidth: 1.2, lineCap: .round)) }
            }
            .frame(width: box, height: box).rotationEffect(.degrees(turn))
        case .plain:
            Circle().stroke(story.tone.light.opacity(0.8), style: StrokeStyle(lineWidth: 2, dash: [r * 0.105, r * 0.105])).frame(width: 2 * r, height: 2 * r).rotationEffect(.degrees(-turn * 1.76))
        case .doors(let n, let done, let open, let odd):
            Canvas { c, s in Self.doors(&c, s, r, n, done, open, odd) }.frame(width: box, height: box)
            if done < n { Sweep(radius: r, moves: moves) }
        }
    }

    private static func tick(_ s: CGSize, _ a: Double, _ from: Double, _ long: Double) -> Path {
        var p = Path(); let x = cos(a), y = sin(a), m = CGPoint(x: s.width / 2, y: s.height / 2)
        p.move(to: CGPoint(x: m.x + x * from, y: m.y + y * from)); p.addLine(to: CGPoint(x: m.x + x * (from + long), y: m.y + y * (from + long))); return p
    }
    /// One mark for each door: short while nobody has knocked, longer once it stayed shut, bright when it is open.
    private static func doors(_ c: inout GraphicsContext, _ s: CGSize, _ r: Double, _ n: Int, _ done: Int, _ open: [Int], _ odd: [Int]) {
        let blue = PK.hex(0x8abfff), step = 2 * Double.pi / Double(max(1, n)), thin = n > 24
        c.stroke(Path(ellipseIn: CGRect(x: s.width / 2 - r, y: s.height / 2 - r, width: 2 * r, height: 2 * r)), with: .color(blue.opacity(0.55)), lineWidth: 1.4)
        let lit = Dictionary(open.compactMap { p in Doors.place(p, of: n).map { ($0, odd.contains(p)) } }) { a, b in a || b }
        for k in 0..<n {
            let a = Double(k) * step + step / 2 - .pi / 2
            if let bad = lit[k] {
                let t = tick(s, a, r + 6, bad ? 20 : 16), color = PK.hex(bad ? 0xffb072 : 0x5df0d8)
                c.stroke(t, with: .color(color.opacity(0.22)), style: StrokeStyle(lineWidth: thin ? 9 : 13, lineCap: .round)); c.stroke(t, with: .color(color), style: StrokeStyle(lineWidth: thin ? 3.4 : 5, lineCap: .round))
            } else { let shut = k < done; c.stroke(tick(s, a, r + 6, shut ? 8 : 5), with: .color(blue.opacity(shut ? 0.62 : 0.22)), style: StrokeStyle(lineWidth: thin ? 1.8 : shut ? 3 : 2, lineCap: .round)) }
        }
    }

    /// Goes around while the scan runs.
    private struct Sweep: View {
        let radius: Double, moves: Bool
        @State private var turns = false
        private var turn: Double { turns ? 360 : 0 }
        var body: some View {
            let r = radius + 17
            Canvas { c, s in
                let m = CGPoint(x: s.width / 2, y: s.height / 2), wide = 0.75
                var p = Path(); p.move(to: m); p.addArc(center: m, radius: r, startAngle: .zero, endAngle: .radians(wide), clockwise: false); p.closeSubpath()
                c.fill(p, with: .conicGradient(Gradient(stops: [.init(color: PK.hex(0x5df0d8).opacity(0), location: 0), .init(color: PK.hex(0x5df0d8).opacity(0.42), location: wide / 2 / .pi), .init(color: PK.hex(0x5df0d8).opacity(0), location: wide / 2 / .pi + 0.01)]), center: m))
                var l = Path(); l.move(to: m); l.addLine(to: CGPoint(x: m.x + cos(wide) * r, y: m.y + sin(wide) * r)); c.stroke(l, with: .color(PK.hex(0x83f6e0)), lineWidth: 1.6)
            }
            .frame(width: 2 * r + 4, height: 2 * r + 4).rotationEffect(.degrees(PageDrawing.on ? 20 : turn))
            .endless(.linear(duration: 2.4).repeatForever(autoreverses: false), $turns, moves: moves)
        }
    }
}

/// A round check mark: somebody vouched for this one.
struct CheckDot: View {
    var size: CGFloat = 17, dark = false
    var body: some View { Circle().fill(dark ? PK.hex(0x5df0d8) : PK.pair(0x00958c, 0x5df0d8)).frame(width: size, height: size).overlay(Image(systemName: "checkmark").font(.system(size: size * 0.52, weight: .bold)).foregroundStyle(dark ? PK.hex(0x062320) : PK.pair(0xffffff, 0x062320))).accessibilityHidden(true) }
}

/// The same plate, smaller, for a page that has nothing to show and says why.
struct DeviceNote<Buttons: View>: View {
    let icon: String, word: String, title: String, text: String, picture: String, warm: Bool
    @ViewBuilder var buttons: Buttons
    init(_ icon: String, _ word: String, _ title: String, _ text: String, picture: String = "unknown", warm: Bool = false, @ViewBuilder buttons: () -> Buttons = { EmptyView() }) { self.icon = icon; self.word = word; self.title = title; self.text = text; self.picture = picture; self.warm = warm; self.buttons = buttons() }
    var body: some View {
        PKCard {
            HStack(spacing: 18) {
                DeviceStage(story: DeviceStory(title: title, tone: warm ? .warm : .say, picture: picture, pill: .init(icon: icon, text: word)), small: true).frame(width: 190, height: 214)
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(.system(size: 17, weight: .semibold)).kerning(-0.3).foregroundStyle(warm ? PKTone.watch.ink : PK.ink).accessibilityAddTraits(.isHeader)
                    Text(text).font(.system(size: 13)).lineSpacing(2).foregroundStyle(PK.ink2)
                    if Buttons.self != EmptyView.self { HStack(spacing: 8) { buttons }.padding(.top, 8) }
                }
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 380, alignment: .leading)
                Spacer(minLength: 0)
            }
            .padding(10)
        }
    }
}
