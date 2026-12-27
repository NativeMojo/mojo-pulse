import AppKit
import CoreBluetooth
import SwiftUI

/// "Near you": whether something follows the user, and what is allowed to use this
/// Mac. From the designs signed off on 2026-12-26 and 2026-12-27. It only listens. The radio hears
/// hundreds of signals a second, so the page looks at them every other second.
struct BluetoothPage: View {
    let s: PulseServices
    var body: some View { BluetoothPageBody(s: s, around: s.around, settings: s.settings) }
}

private struct BluetoothPageBody: View {
    let s: PulseServices
    @ObservedObject var around: AroundWatch
    @ObservedObject var settings: Settings
    @EnvironmentObject private var router: PulseRouter
    @State private var reading = AirReading()
    @State private var how = false
    /// The scan of the device whose page is open.
    @State private var stage = NearStory.Stage.none
    @State private var work: Task<Void, Never>?
    /// How it was when it was last heard, for when it leaves.
    @State private var known: AirOne?
    @State private var width: CGFloat = 860

    /// It left while its page was open.
    private var gone: AirOne? { var o = known; o?.level = 0; o?.connected = false; return o }
    private var shown: AirReading {
        #if DEBUG
        if let r = NetSamples.bluetooth { return r }
        #endif
        return reading
    }

    var body: some View {
        let r = shown
        Group {
            if let id = router.around.near, let o = r.one ?? gone, o.id == id || id == "tracker" { one(o, r) } else if let id = router.around.near {
                // The first moment, before Pulse has looked, stays empty.
                PKPage(r.open == id ? "Not heard any more" : " ", r.open == id ? "Pulse forgets strangers when they leave" : " ", back: PKBack(PulsePage.bluetooth.title) { router.around.near = nil }) { if r.open == id { PKCard { PKEmpty("waveform", "Pulse does not hear it any more", "It may be off, or too far away.") } } }
            } else { switch router.around.air {
            case .nearby: nearby(r)
            case .list: if halt(r) == nil { AirList(reading: r, tabs: tabs, open: { router.around.near = $0.goal }) { menu($0, r) } } else { nearby(r) }
            case .along: along(r)
            case .paired: paired(r)
            } }
        }
        .onAppear(perform: look)
        .onChange(of: router.around.near) { stop(); known = nil; if router.around.near != nil { s.peripherals.refreshIfAllowed() }; look() }
        .onDisappear { stop() }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onChange(of: settings.bluetoothWatchEnabled) { look() }
        .task {
            // Only when macOS already said yes: the first listen is what asks.
            while !Task.isCancelled {
                if !PageDrawing.on, CBManager.authorization == .allowedAlways { around.listen(looking: true) }
                try? await Task.sleep(for: .seconds(25))
            }
        }
        .task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(2)); look() } }
    }

    private func look() {
        guard !PageDrawing.on else { return }
        let ok = CBManager.authorization == .allowedAlways, b = s.bluetooth
        let own = AirReading.Known.all(around.memory, here: s.arp.current.networkKey)
        let next = AirReading.make(.init(on: settings.bluetoothWatchEnabled, access: CBManager.authorization, denied: b.denied, poweredOff: b.poweredOff, listened: around.listenedAt != nil, heard: Array(b.devices.values), paired: around.pairedNow, memory: around.memory, own: own,
                                         visible: ok ? BluetoothInventory.isVisible() : nil, airDrop: CFPreferencesCopyAppValue("DiscoverableMode" as CFString, "com.apple.sharingd" as CFString) as? String,
                                         open: router.around.near, signals: around.signals, scans: around.airScans, batteries: s.peripherals.devices), now: Date())
        if let o = next.one, o.level > 0 { known = o }
        // The time alone is no reason to draw again.
        var same = next; same.now = reading.now; if same != reading { reading = next }
    }

    private var tabs: PKBar<AroundWhere.Air> {
        // Four of them leave no room for a second line in the smallest window.
        let wide = width > 700
        return PKBar("Views", [.init(id: .nearby, title: "Live", icon: "dot.radiowaves.left.and.right", sub: wide ? "What is around you" : ""), .init(id: .list, title: "List", icon: "list.bullet", sub: wide ? "One per line" : ""), .init(id: .along, title: "With you", icon: "point.topleft.down.to.point.bottomright.curvepath", sub: wide ? "What travels along" : ""), .init(id: .paired, title: "Paired", icon: "link", sub: wide ? "What can use this Mac" : "")],
                     selection: Binding { router.around.air } set: { router.around.air = $0; AroundWhere.remember($0) })
    }

    // MARK: One device

    /// Only a Mac that can be carried around finds things.
    private var carried: Bool { PageDrawing.on || s.system.current.battery != nil }

    @ViewBuilder private func one(_ o: AirOne, _ r: AirReading) -> some View {
        if router.around.part == .find { FindPage(one: o, read: { signal(o) }, hold: { s.bluetooth.hold($0) }) { router.around.part = .page } } else { NearPage(one: o, stage: shownStage, now: r.now, carried: carried, act: { act($0, o, r) }) { router.around.near = nil } }
    }
    private var shownStage: NearStory.Stage {
        #if DEBUG
        if let s = NetSamples.airStage { return s }
        #endif
        return stage
    }
    /// The strongest fresh signal of it: over the air, or the one a connected device has.
    private func signal(_ o: AirOne) -> Double? {
        let now = Date(), low = o.card?.name.lowercased()
        let heard = s.bluetooth.devices.values.filter { now.timeIntervalSince($0.lastSeen) < 3 && ($0.id.uuidString == o.id || low != nil && $0.name?.lowercased() == low) }.map(\.rssi).max()
        return heard ?? o.card.flatMap { BluetoothInventory.strength($0.id) }
    }

    private func act(_ a: NearStory.Act, _ o: AirOne, _ r: AirReading) {
        switch a {
        case .find: router.around.part = .find
        case .settings: SystemPane.open(AroundText.bluetoothURL)
        case .scan: if settings.airScanAllowed { scan(o) } else { stage = .asks }
        case .scanNow: settings.airScanAllowed = true; scan(o)
        case .cancel, .stop: stop()
        case .mine: say(o) { $0.whose = .mine; $0.saidAt = Date(); $0.flag = nil }
        case .change: say(o) { $0.whose = nil; $0.saidAt = nil }
        case .flag: say(o) { $0.whose = nil; $0.flag = .init(at: Date()) }
        case .unflag: say(o) { $0.flag = nil }
        case .network(let id): router.open(.devices) { $0.around = AroundWhere(.device(id)) }
        case .joined: router.around.near = nil; router.around.air = .along
        case .know: know(r); router.around.near = nil
        case .added: s.engine.applyFeedback(.mutedForever, signature: "around:input:\(o.id)", evidenceAt: nil); around.setPairedKnown(o.id, true); look()
        case .list: router.around.near = nil; router.around.air = .list
        }
    }
    private func say(_ o: AirOne, _ work: (inout AroundMemory.Air) -> Void) {
        around.air(o.id, .init(name: o.name, kind: o.kind, maker: o.maker, last: o.last ?? Date()), work); stage = .none; look()
    }

    private func scan(_ o: AirOne) {
        guard let id = UUID(uuidString: o.id) else { return }
        work?.cancel(); let b = s.bluetooth, began = Date(); stage = .running(0)
        work = Task {
            b.probe(id)
            while b.probing == id { stage = .running(min(1, Date().timeIntervalSince(began) / BluetoothScanManager.probeSeconds)); try? await Task.sleep(for: .milliseconds(100)); if Task.isCancelled { return } }
            guard let x = b.probeResults[id], !x.isEmpty else { stage = .failed; return }
            around.airScanned(o.id, .init(at: Date(), took: Date().timeIntervalSince(began), maker: x.manufacturer?.nonEmpty, model: x.model?.nonEmpty, version: x.firmware?.nonEmpty)); stage = .none; look()
        }
    }
    private func stop() { if work != nil { work?.cancel(); work = nil; s.bluetooth.cancelProbe() }; if stage != .none { stage = .none } }

    /// A right click on somebody, in the live view and in the list. Nothing for the things people wear or carry.
    @ViewBuilder private func menu(_ id: String, _ r: AirReading) -> some View {
        if let d = (r.near + r.unnamed).first(where: { $0.id == id }), let o = facts(d, r) {
            if o.said?.flag != nil { Button { act(.unflag, o, r) } label: { Label("Remove the flag", systemImage: "flag.slash") } } else if o.isOpen(r.now), d.tie == nil {
                Button { act(.flag, o, r) } label: { Label("Flag it", systemImage: "flag") }
                Button { router.around.near = id; act(.scan, o, r) } label: { Label("Scan this device", systemImage: "magnifyingglass") }
                Button { act(.mine, o, r) } label: { Label("It is mine", systemImage: "person") }
            }
            if carried, d.tie == .paired || o.said != nil || o.isOpen(r.now) && d.tie == nil { Button { router.around.near = id; router.around.part = .find } label: { Label("Find it", systemImage: "scope") } }
        }
    }
    private func facts(_ d: AirReading.Near, _ r: AirReading) -> AirOne? {
        let heard = s.bluetooth.devices[UUID(uuidString: d.id) ?? UUID()]
        return AirOne(id: d.id, name: d.name, named: heard?.name?.nonEmpty != nil || d.tie != nil, kind: d.kind, tie: d.tie, level: d.level, since: d.since, last: heard?.lastSeen ?? r.now, maker: heard?.maker, glasses: d.glasses, lost: heard?.isTracker ?? false, said: around.memory.air?[d.id])
    }

    // MARK: Nearby

    private func nearby(_ r: AirReading) -> some View {
        PKPage(PulsePage.bluetooth.title, r.nearSubtitle, flush: true, tabs: tabs) {
            GeometryReader { g in
                let small = g.size.width < 700
                ZStack(alignment: .topLeading) {
                    Stage3D(scene: r.state == .ready && !(r.near.isEmpty && r.othersCount == 0 && r.tracker == nil) ? r.field(small: small) : AirReading.quiet(small: small, lit: r.state == .ready || r.state == .looking), label: "What is near this Mac. Drag to turn it.", pick: { router.around.near = $0 }) { menu($0, r) }
                    over(r, small, g.size).environment(\.colorScheme, .dark)
                }
                .clipped()
            }
            .overlay(alignment: .top) { AIStage.line.frame(height: 1) }
        }
    }

    @ViewBuilder private func over(_ r: AirReading, _ small: Bool, _ size: CGSize) -> some View {
        let v = r.nearVerdict
        if let h = halt(r) { h.padding(.leading, 34).padding(.top, small ? 28 : max(28, min(100, size.height * 0.139))) } else if r.near.isEmpty, r.othersCount == 0, r.tracker == nil {
            AroundHalt(v.title, v.text).padding(.leading, 34).padding(.top, small ? 28 : max(28, min(100, size.height * 0.139)))
        } else {
            AroundVerdict(v.title, v.text, warm: v.warm, note: small ? "" : v.note, width: small ? 420 : v.warm ? 480 : 392) {
                if v.warm {
                    Button("See where it joined you") { router.around.air = .along }.buttonStyle(.pkMain)
                    Button("How to find it") { how = true; router.around.air = .along }.buttonStyle(.pk)
                    Button("I know whose it is") { know(r) }.buttonStyle(.pk)
                }
            }
            .padding(.leading, 22).padding(.top, 20).padding(.trailing, 22)
            VStack { Spacer(minLength: 0); AroundFoot(items: foot(r)) }.padding(.horizontal, 22).padding(.bottom, 16)
        }
    }

    private func foot(_ r: AirReading) -> [AroundFoot.Item] {
        var out: [AroundFoot.Item] = []
        if let t = r.tracker { out.append(.init(icon: "tag", title: r.trackers == 1 ? "1 tracker is with you" : "\(r.trackers) trackers are with you", text: "Since \(Calendar.current.isDate(t.from, inSameDayAs: r.now) ? NetText.clock(t.from) : NetText.inSentence(t.from, now: r.now))", warm: true)) } else { out.append(.init(icon: "tag", title: "No tracker is with you", text: "Checked at each place you go")) }
        out.append(r.glasses > 0 ? .init(icon: "eyeglasses", title: "\(NetText.count(r.glasses, "pair of camera glasses", "camera glasses")) nearby", text: "They may not be recording") : .init(icon: "eyeglasses", title: "No camera glasses nearby", text: "Pulse knows the common makes"))
        if let v = r.visible { out.append(v ? .init(icon: "eye", title: "This Mac can be found", text: "While Bluetooth settings are open") : .init(icon: "eye.slash", title: "This Mac is hidden", text: "Strangers cannot find it")) }
        return out
    }

    /// Why there is nothing to show, and what to do about it.
    private func halt(_ r: AirReading) -> AnyView? {
        switch r.state {
        case .off:
            return AnyView(AroundHalt("Is anything following you?", "A tracker in your bag, a keyboard you did not add: you would never notice. Pulse does.",
                                      lines: [.init(icon: "tag", text: "A tracker goes where you go"), .init(icon: "keyboard", text: "A new keyboard or mouse is added"), .init(icon: "bell.badge", text: "Someone floods you with fake pop-ups")],
                                      note: (r.asked ? "" : "macOS will ask if Pulse may use Bluetooth. ") + "It listens for 10 seconds every few minutes, and saves nothing about people passing by.") { Button("Start watching") { settings.bluetoothWatchEnabled = true }.buttonStyle(.pkMain) })
        case .denied: return AnyView(AroundHalt("Pulse may not use Bluetooth", "Allow Mojo Pulse in System Settings, under Privacy and Security.") { Button("Open System Settings") { SystemPane.open(AroundText.bluetoothPrivacyURL) }.buttonStyle(.pkMain) })
        case .poweredOff: return AnyView(AroundHalt("Bluetooth is off", "Turn it on to see what is around you.") { Button("Open Bluetooth settings") { SystemPane.open(AroundText.bluetoothURL) }.buttonStyle(.pkMain) })
        case .looking: return AnyView(AroundHalt("Listening", "This takes ten seconds."))
        case .ready: return nil
        }
    }

    // MARK: With you

    @ViewBuilder private func along(_ r: AirReading) -> some View {
        if let h = halt(r), r.state != .looking {
            PKPage(PulsePage.bluetooth.title, r.nearSubtitle, flush: true, tabs: tabs) {
                GeometryReader { g in ZStack(alignment: .topLeading) { Stage3D(scene: AirReading.asleep(small: g.size.width < 700), label: "Not watching"); h.padding(.leading, 34).padding(.top, g.size.width < 700 ? 28 : 100).environment(\.colorScheme, .dark) }.clipped() }
            }
        } else {
            ScrollViewReader { p in
                PKPage(PulsePage.bluetooth.title, r.alongSubtitle, flush: true, tabs: tabs) {
                    let v = r.alongVerdict
                    OverviewBody {
                        GeometryReader { g in
                            let small = g.size.width < 700
                            ZStack(alignment: .topLeading) {
                                Stage3D(scene: r.trail(small: small), label: "Where you went, and what went along. Drag to turn it.")
                                AroundVerdict(v.title, v.text, warm: v.warm, width: 440) { if v.warm { Button("I found it") { found(r) }.buttonStyle(.pkMain); Button("I know whose it is") { know(r) }.buttonStyle(.pk) } }.padding(.horizontal, 22).padding(.vertical, 20).environment(\.colorScheme, .dark)
                            }
                        }
                        .frame(height: 540).clipped().overlay(alignment: .top) { AIStage.line.frame(height: 1) }.overlay(alignment: .bottom) { AIStage.line.frame(height: 1) }
                    } content: {
                        if r.tracker != nil {
                            PKSection("How to find it") {
                                PKColumns(minWidth: 230) {
                                    tip("magnifyingglass", "Look close to you", "Bag, coat pockets, laptop sleeve, and under the car seat.")
                                    tip("iphone.radiowaves.left.and.right", "Hold your phone to it", "The white side shows its number, and how to turn it off.")
                                    tip("exclamationmark.shield", "Do you feel unsafe?", "Go where other people are, and call the police. Keep the tracker.", warm: true)
                                }
                            }
                            .id("how")
                        } else { Text("Pulse compares the places this Mac was at in the past day. It keeps nothing about trackers it met only once.").font(.system(size: 12.5)).foregroundStyle(PK.ink2) }
                    }
                }
                .task { if how { how = false; try? await Task.sleep(for: .milliseconds(120)); withAnimation { p.scrollTo("how", anchor: .bottom) } } }
            }
        }
    }
    private func tip(_ icon: String, _ title: String, _ text: String, warm: Bool = false) -> some View {
        PKCard {
            HStack(alignment: .top, spacing: 11) {
                PKTile(icon, warm ? .watch : .neutral)
                VStack(alignment: .leading, spacing: 2) { Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(PK.ink); Text(text).font(.system(size: 12)).foregroundStyle(PK.ink2).fixedSize(horizontal: false, vertical: true) }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(12)
        }
    }

    private func know(_ r: AirReading) { if let t = r.tracker { s.engine.applyFeedback(.mutedForever, signature: "around:tracker:\(t.id)", evidenceAt: nil); look() } }
    private func found(_ r: AirReading) { if let t = r.tracker { s.engine.applyFeedback(.dismissed, signature: "around:tracker:\(t.id)", evidenceAt: nil); around.foundTracker(t.id); look() } }

    // MARK: Paired

    @ViewBuilder private func paired(_ r: AirReading) -> some View {
        if let h = halt(r), r.state != .looking, r.state != .poweredOff {
            PKPage(PulsePage.bluetooth.title, r.nearSubtitle, flush: true, tabs: tabs) {
                GeometryReader { g in ZStack(alignment: .topLeading) { Stage3D(scene: AirReading.asleep(small: g.size.width < 700), label: "Not watching"); h.padding(.leading, 34).padding(.top, g.size.width < 700 ? 28 : 100).environment(\.colorScheme, .dark) }.clipped() }
            }
        } else {
            PKPage(PulsePage.bluetooth.title, r.pairedSubtitle, tabs: tabs) {
                let new = r.new, rest = r.cards.filter { $0.id != new?.id }
                if let new { hero(new, r) }
                PKSection("Paired with this Mac", note: new != nil && !rest.isEmpty ? "\(rest.count) more that you already had" : "", beside: true) {
                    if rest.isEmpty { PKCard { Text(new == nil ? "Nothing is paired with this Mac over Bluetooth" : "Nothing else").foregroundStyle(PK.ink2).padding(14) } }
                    PKColumns(minWidth: 330) { ForEach(rest) { c in Button { router.around.near = c.id } label: { card(c) }.buttonStyle(.plain).accessibilityHint("Opens details") } }
                }
                PKSection("What strangers can do") {
                    PKCard {
                        let drop = r.airDrop
                        if let v = r.visible { PKRow(v ? "Strangers can find this Mac now" : "Strangers cannot find this Mac", sub: v ? "It shows up because Bluetooth settings are open. Close them to hide it." : "It only shows up while you are in Bluetooth settings.", last: drop == nil) { PKTile(v ? "eye" : "eye.slash", v ? .watch : .ok) } trail: { EmptyView() } }
                        if let drop {
                            PKRow(drop == .everyone ? "AirDrop is open to everyone" : drop == .contacts ? "AirDrop is open to your contacts only" : "AirDrop is off", sub: drop == .everyone ? "Anyone near you can offer you a file. Say no to what you do not expect." : "Strangers cannot send you files.", last: true) { PKTile("dot.radiowaves.up.forward", drop == .everyone ? .watch : .ok) } trail: {
                                if drop == .everyone { Button("Open AirDrop settings") { SystemPane.open(IncidentTemplates.airDropHandoffURL) }.buttonStyle(.pk) }
                            }
                        }
                        if r.visible == nil, drop == nil { Text("macOS does not say").foregroundStyle(PK.ink2).padding(14) }
                    }
                }
            }
        }
    }

    private func hero(_ c: AirReading.Card, _ r: AirReading) -> some View {
        let kind = c.types ? "keyboard" : "mouse"
        return HStack(alignment: .top, spacing: 22) {
            DeviceHolo(picture: "keyboard_w", warm: true, side: 250, corner: 0).frame(width: 300, height: 196)
            VStack(alignment: .leading, spacing: 5) {
                Text("A \(kind) was added \(AroundText.at(c.first, now: r.now))").font(.system(size: 21, weight: .semibold)).kerning(-0.4).foregroundStyle(AIStage.amber).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                Text("\u{201C}\(c.name)\u{201D} is new. A \(kind) can \(c.types ? "type anything on this Mac, even commands" : "move your pointer and click on anything"). If you did not add it, remove it now.").font(.system(size: 13.5)).lineSpacing(2).foregroundStyle(AIStage.ink2).fixedSize(horizontal: false, vertical: true)
                PKFlow(insets: EdgeInsets(top: 9, leading: 0, bottom: 0, trailing: 0), spacing: 8) {
                    Button("I added it") { s.engine.applyFeedback(.mutedForever, signature: "around:input:\(c.id)", evidenceAt: nil); around.setPairedKnown(c.id, true); look() }.buttonStyle(.pkMain)
                    Button("Open Bluetooth settings") { SystemPane.open(AroundText.bluetoothURL) }.buttonStyle(.pk)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 18).padding(.top, 20)
        }
        .background(LinearGradient(colors: [PK.hex(0x2a2220), PK.hex(0x10161f)], startPoint: .leading, endPoint: .trailing)).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(PK.hex(0xffb072).opacity(0.35))).environment(\.colorScheme, .dark)
    }

    private func card(_ c: AirReading.Card) -> some View {
        PKCard {
            HStack(spacing: 14) {
                DeviceWell(picture: c.kind == .mac ? "mac2" : c.kind.rawValue, size: 92)
                VStack(alignment: .leading, spacing: 2) {
                    Text(c.name).font(.system(size: 14, weight: .semibold)).foregroundStyle(PK.ink).lineLimit(1).truncationMode(.middle)
                    Text(c.used).font(.system(size: 12)).foregroundStyle(PK.ink2)
                    PKFlow(insets: EdgeInsets(top: 7, leading: 0, bottom: 0, trailing: 0), spacing: 6, lines: 6) {
                        ForEach(c.can, id: \.word) { a in
                            HStack(spacing: 5) { Image(systemName: a.icon).font(.system(size: 10)); Text(a.word) }.font(.system(size: 11.5, weight: .medium)).foregroundStyle(PK.ink2).padding(.horizontal, 9).frame(height: 22).background(Capsule().fill(PK.btn)).fixedSize()
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(12)
        }
        .accessibilityElement(children: .combine)
    }
}
