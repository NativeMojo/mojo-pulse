import AIModel
import AppKit
import SwiftUI

/// "On your network": who shares it, and whether one of them does not belong here.
/// From the designs signed off on 2026-12-26 and 2026-12-27. It only listens, until
/// the user has one device scanned.
struct DevicesPage: View {
    let s: PulseServices
    var body: some View { DevicesPageBody(s: s, arp: s.arp, settings: s.settings, wifi: s.wifi, around: s.around, security: s.security, net: s.net) }
}

private struct DevicesPageBody: View {
    let s: PulseServices
    @ObservedObject var arp: ARPCollector
    @ObservedObject var settings: Settings
    @ObservedObject var wifi: WiFiCollector
    @ObservedObject var around: AroundWatch
    @ObservedObject var security: SecurityCollector
    let net: NetMonitor
    @EnvironmentObject private var router: PulseRouter
    @StateObject private var ports = OpenPortsModel()
    @State private var waited = false
    @State private var traffic: [String: Bytes] = [:]
    @State private var outside = Bytes()
    @State private var moment: Int?
    /// The device somebody asked to scan, and how far that is.
    @State private var scan: Scan?
    @State private var naming: DevicesReading.Item?
    @State private var newName = ""
    /// Saving the name also says that the user knows what it is.
    @State private var solves = false
    /// The flag somebody just took away, so it can come back.
    @State private var unflagged: (id: String, flag: AroundMemory.Flag)?
    @State private var width: CGFloat = 860
    private struct Scan: Equatable { var id: String, tier: ProbeResult.Tier, asks = false, gone = false }

    private var reading: DevicesReading {
        #if DEBUG
        if let r = NetSamples.devices { return r }
        #endif
        let snap = arp.current, now = Date(), f = security.current.firewall
        let own = around.passers.filter { $0.value.key == snap.networkKey }.map { (String($0.key.dropFirst(snap.networkKey.count + 1)), $0.value.device) }
        return .make(.init(on: settings.lanWatchEnabled, scanned: arp.scannedOnce, waited: waited, linked: wifi.current.ssid != nil || !snap.devices.isEmpty || !arp.scannedOnce, snapshot: snap, net: around.net, strangers: around.strangers(now: now), passers: Dictionary(own) { a, _ in a },
                           copies: around.copies(now: now), mac: around.macWord, flows: traffic, outside: outside, firewall: f == .ok ? true : f == .problem ? false : nil, sharing: SharingState(ports).on.map { $0.keys.sorted() }), now: now)
    }

    var body: some View {
        let r = reading
        Group {
            if let id = router.around.device, let i = item(id, r) { one(i, r).id(id) } else if let id = router.around.device, let n = elsewhere(id) {
                PKPage(AroundText.name(n.device), "On \(n.network)", back: PKBack(PulsePage.devices.title) { router.around.device = nil }) {
                    DeviceNote("flag", "Not in sight", "Pulse cannot see it from here", "It only notices this \(AroundText.noun(n.device)) while this Mac is on \(n.network) and awake.", picture: DeviceKind.picture(n.device.kind, flagged: true), warm: true) { Button("Remove the flag") { around.flag(id) { $0 = nil }; router.around.device = nil }.buttonStyle(.pk) }
                }
            } else if router.around.device != nil, r.state != .looking {
                PKPage("Device", AlertWords.upperFirst(r.network), flush: true, back: PKBack(PulsePage.devices.title) { router.around.device = nil }) { PKEmpty("laptopcomputer.and.iphone", "This device is gone", "Pulse forgets a device it has not seen for a long time, and everyone on a shared network.").frame(maxHeight: .infinity) }
            } else if router.around.devices == .week, r.state == .ours { DevicesWeek(reading: r, tabs: tabs) { router.around.device = $0 } } else if router.around.devices == .list, r.state == .ours || r.state == .shared { DevicesList(reading: r, tabs: tabs, open: { router.around.device = $0 }) { menu($0, r) } } else { live(r) }
        }
        .kept("devices.moment", $moment)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task { if !PageDrawing.on { arp.rescan(); if settings.lanWatchEnabled { ports.refresh() } }; try? await Task.sleep(for: .seconds(12)); waited = true }
        .task { while !Task.isCancelled { count(); try? await Task.sleep(for: .seconds(5)) } }
        // Somebody is looking, so macOS is asked more often.
        .task { while !Task.isCancelled { if !PageDrawing.on { around.askMacOS(now: Date(), looking: true) }; try? await Task.sleep(for: .seconds(30)) } }
        .onChange(of: router.around.device) { _, id in if scan != nil, scan?.id != id { stop() }; unflagged = nil }
        .onDisappear { if scan != nil { stop() } }
        .alert("What do you want to call it?", isPresented: Binding { naming != nil } set: { if !$0 { naming = nil } }, presenting: naming) { i in
            TextField("Name", text: $newName)
            Button("Save") { rename(i) }.keyboardShortcut(.defaultAction)
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("Only you see this name. Leave it empty to use the name the device gives itself.") }
    }

    private var tabs: PKBar<AroundWhere.Devices> {
        let wide = width > 700
        return PKBar("Views", [.init(id: .live, title: "Live", icon: "dome", sub: wide ? "Who is here now" : ""), .init(id: .list, title: "List", icon: "list.bullet", sub: wide ? "Everyone, one per line" : ""), .init(id: .week, title: "This week", icon: "clock", sub: wide ? "Who was here, and when" : "")], selection: Binding { router.around.devices } set: { router.around.devices = $0; AroundWhere.remember($0) })
    }

    @ViewBuilder private func one(_ i: DevicesReading.Item, _ r: DevicesReading) -> some View {
        switch router.around.part {
        case .find:
            HuntPage(item: i, allowed: settings.gadgetKnocksAllowed, device: { arp.current.devices.first { $0.id == i.id } }, look: { arp.rescan() }, allow: { settings.gadgetKnocksAllowed = true }, save: { name, kind, d in
                if let d { arp.setCustomName(name, for: d) }
                close(i); around.found(i.id, name: name, kind: kind)
            }, flag: { flag(i) }) { router.around.part = $0 }
        case .away: AwayPage(item: i, maker: r.items.first { $0.device.router }?.device.maker) { router.around.part = .page }
        case .page: DevicePage(item: i, reading: r, stage: stage(i.id), act: { act($0, i) }, back: { router.around.device = nil }) { rule($0, $1, i.id) }
        }
    }
    /// One the user flagged on a network this Mac is not on now.
    private func elsewhere(_ id: String) -> (network: String, device: AroundMemory.Device)? {
        around.memory.nets.filter { $0.key != arp.current.networkKey && $0.value.mine == true }.compactMap { k, n in n.devices[id].flatMap { $0.flag == nil ? nil : (n.name, $0) } }.max { $0.device.last < $1.device.last }
    }

    /// One opened from an alert can be somebody on a shared network.
    private func item(_ id: String, _ r: DevicesReading) -> DevicesReading.Item? {
        if let i = r.items.first(where: { $0.id == id }) { return i }
        return around.passers["\(r.key)|\(id)"].map { p in DevicesReading.Item(id: id, device: p.device, mark: p.device.unanswered == nil ? .known : .stranger, here: arp.current.devices.contains { $0.id == id }) }
    }

    /// How much each neighbor moved with this Mac in the past two minutes.
    private func count() {
        guard let l = net.live else { return }
        var near: [String: Bytes] = [:], far = Bytes()
        for m in l.minutes.suffix(2) { for (k, b) in m { if AroundWatch.isNear(k.remote) { near[k.remote, default: Bytes()].add(b) } else { far.add(b) } } }
        if near != traffic { traffic = near }; if far != outside { outside = far }
    }

    // MARK: Live

    private func live(_ r: DevicesReading) -> some View {
        PKPage(PulsePage.devices.title, r.subtitle(moment), flush: true, tabs: tabs) {
            GeometryReader { g in
                let small = g.size.width < 700, m = r.state == .ours ? moment : nil
                ZStack(alignment: .topLeading) {
                    Stage3D(scene: scene(r, m, small), label: "Live view of \(r.network). Drag to turn it.", pick: { router.around.device = $0 }) { menu($0, r) }
                    over(r, m, small, g.size).environment(\.colorScheme, .dark)
                }
                .clipped()
            }
            .overlay(alignment: .top) { AIStage.line.frame(height: 1) }
        }
    }

    private func scene(_ r: DevicesReading, _ m: Int?, _ small: Bool) -> DomeScene {
        var d = DomeScene()
        let odd = r.state == .ours && m == nil && r.items.contains { $0.here && $0.warm }, new = r.state == .ours && m == nil && !odd && r.items.contains { $0.here && $0.mark == .new }
        if small { d.middle = UnitPoint(x: odd ? 0.415 : 0.5, y: odd ? 0.6 : 0.565); d.scale = odd ? 0.245 : 0.295; d.mac = 0.82 }
        switch r.state {
        case .ours:
            let shown = r.shown(m), k = DomeSeats.spots(shown, moment: m, small: small)
            d.spots = k.spots; if k.rest > 0 { d.crowd = DomeSeats.crowd(k.rest, from: 0.35, to: 1.0) }
            if odd, r.strangers.first != nil { d.hole = [1.05, 0.42, 0.30]; if !small { d.middle = UnitPoint(x: 0.475, y: 0.594); d.scale = 0.257 } } else if odd, !small { d.middle = UnitPoint(x: 0.475, y: 0.594); d.scale = 0.257 } else if new, !small { d.middle = UnitPoint(x: 0.494, y: 0.589); d.scale = 0.262 }
        case .shared:
            d.dome = 0.58; d.tall = 0.66; d.rings = []; d.tight = true; d.mac = 0.75; d.scale = small ? 0.33 : 0.317; d.tallest = 0.4; d.middle = UnitPoint(x: 0.504, y: 0.597)
            d.crowd = DomeSeats.crowd(r.others, from: 0.78, to: 1.9)
            if r.isClosed { d.macSub = r.others == 1 ? "Closed to it" : "Closed to all of them" }
            if let c = r.camera { d.spots.append(Spot3D(id: "", picture: "camera_w", angle: 0.28, radius: 1.02, size: small ? 84 : 112, name: c.count == 1 ? "1 camera" : "\(c.count) cameras", sub: c.maker.isEmpty ? "" : "Made by \(c.maker)", tone: .warm, outside: true, picked: true)) }
            for (n, i) in r.items.prefix(3).enumerated() { d.spots.append(Spot3D(id: i.id, picture: "unknown_w", angle: [2.4, 1.3, 3.0][n], radius: 1.05, size: small ? 84 : 112, name: i.name, sub: "Reached this Mac", tone: .warm, flow: 2, outside: true, picked: n == 0)) }
            if !r.items.isEmpty { d.hole = [-0.77, 0.5, 0.71] }
        default:
            d.asleep = true; d.dome = 1.14; d.rings = [0.6, 0.95]; d.macName = ""
            d.middle = small ? UnitPoint(x: 0.6, y: 0.74) : UnitPoint(x: 0.70, y: 0.597); d.scale = 0.242; d.mac = 0.9
            if r.state != .noNetwork { d.spots = [(2.7, 0.8), (-2.3, 0.9), (-0.7, 0.95), (0.5, 0.85), (1.6, 0.86)].map { Spot3D(id: "", picture: "unknown_g", angle: $0.0, radius: $0.1, size: 98, name: "", tone: .gray, off: true) } }
        }
        return d
    }

    @ViewBuilder private func over(_ r: DevicesReading, _ m: Int?, _ small: Bool, _ size: CGSize) -> some View {
        switch r.state {
        case .ours, .shared:
            let v = r.verdict(m)
            AroundVerdict(v.title, v.text, warm: v.warm, note: small ? "" : v.note, width: small ? 420 : m == nil && (v.warm || r.items.contains { $0.here && $0.mark == .new }) ? 440 : 392) { buttons(r, m) }
                .padding(.leading, 22).padding(.top, 20).padding(.trailing, 22)
            VStack { Spacer(minLength: 0); foot(r) }.padding(.horizontal, 22).padding(.bottom, 16)
        case .off:
            halt(small, size) {
                AroundHalt("Who is on your Wi-Fi?", "Pulse learns which devices belong here. Then it tells you only when something is wrong:",
                           lines: [.init(icon: "square.and.arrow.up", text: "A stranger opens something on this Mac"), .init(icon: "wifi", text: "Something takes the place of your router"), .init(icon: "square.on.square", text: "A device pretends to be one you know")],
                           note: "It only listens, and asks macOS for nothing. The list stays on this Mac.") { Button("Start watching") { settings.lanWatchEnabled = true; arp.rescan() }.buttonStyle(.pkMain) }
            }
        case .ask:
            halt(small, size) {
                AroundHalt("Is this your network?", "On your own network Pulse learns every device. On a shared one it keeps no list.", note: "\(AlertWords.upperFirst(r.network)). Pulse asks once for each network.") {
                    Button("It is mine") { around.decide(mine: true) }.buttonStyle(.pkMain); Button("It is shared") { around.decide(mine: false) }.buttonStyle(.pk)
                }
            }
        case .looking: halt(small, size) { AroundHalt("Looking for devices", "This takes a few seconds.") }
        case .unreadable: halt(small, size) { AroundHalt("The device list could not be read", "Try again in a moment.") { Button("Try again") { arp.rescan() }.buttonStyle(.pkMain) } }
        case .noNetwork: halt(small, size) { AroundHalt("This Mac is on no network", "Nobody can reach it, and there is nobody to show.") }
        }
    }
    private func halt(_ small: Bool, _ size: CGSize, @ViewBuilder _ c: () -> some View) -> some View {
        c().padding(.leading, 34).padding(.top, small ? 28 : max(28, min(112, size.height * 0.156)))
    }

    @ViewBuilder private func buttons(_ r: DevicesReading, _ m: Int?) -> some View {
        let look = r.here(nil).filter(\.isNews), odd = look.first(where: \.warm), new = look.filter { !$0.warm }
        if m != nil { Button("Back to now") { moment = nil }.buttonStyle(.pkMain) }
        else if let x = r.strangers.first {
            if AroundText.isShared(x.reach.service) { Button("Open Sharing settings") { SystemPane.open(IncidentTemplates.sharingURL) }.buttonStyle(.pkMain) }
            if let i = item(x.id, r) { if r.state == .ours { answers(i) } else { Button("I know this device") { say(i, .mine) }.buttonStyle(.pk) } }
            Button("Details") { router.around.device = x.id }.buttonStyle(.pk)
        } else if r.state == .shared {
            if r.sharing?.isEmpty == false { Button("Open Sharing settings") { SystemPane.open(IncidentTemplates.sharingURL) }.buttonStyle(.pkMain) } else if r.firewall == false { Button("Open Firewall settings") { SystemPane.open(IncidentTemplates.firewallURL) }.buttonStyle(.pkMain) }
        } else if let i = odd { Button("Details") { router.around.device = i.id }.buttonStyle(.pkMain); answers(i) } else if !r.learning, let n = new.first {
            if new.count == 1 { Button("Scan this device") { router.around.device = n.id; ask(n.id, .standard) }.buttonStyle(.pkMain); answers(n); Button("Details") { router.around.device = n.id }.buttonStyle(.pk) } else { Button("Show them") { router.kept["devices.whose"] = AnyHashable(DevicesReading.Whose.new); router.around.devices = .list }.buttonStyle(.pkMain) }
        } else if !r.learning {
            let flagged = r.here(nil).filter { $0.mark == .flagged }
            if let f = flagged.first, flagged.count == 1 {
                Button("See details") { router.around.device = f.id }.buttonStyle(.pkMain)
                if f.device.isRiddle { Button("Find out what it is") { router.around.device = f.id; router.around.part = .find }.buttonStyle(.pk) }
            } else if flagged.count > 1 { Button("Show them") { router.kept["devices.whose"] = AnyHashable(DevicesReading.Whose.flagged); router.around.devices = .list }.buttonStyle(.pkMain) }
        }
    }
    /// A right click on a device, in the live view and in the list.
    @ViewBuilder private func menu(_ id: String, _ r: DevicesReading) -> some View {
        if r.state == .ours, let i = r.items.first(where: { $0.id == id }) {
            if !i.device.router {
                if let f = i.device.flag { Button { unflag(i, f) } label: { Label("Remove the flag", systemImage: "flag.slash") } } else { Button { flag(i) } label: { Label("Flag it", systemImage: "flag") } }
                Button { router.around.device = id; ask(id, .standard) } label: { Label("Scan this device", systemImage: "magnifyingglass") }.disabled(!i.here)
                if !i.device.isSettled { Button { say(i, .mine) } label: { Label("It is mine", systemImage: "person") } }
            }
            Button { newName = i.device.name ?? ""; solves = false; naming = i } label: { Label("Name it", systemImage: "pencil") }
        }
    }
    @ViewBuilder private func answers(_ i: DevicesReading.Item) -> some View { Button("It is mine") { say(i, .mine) }.buttonStyle(.pk); Button("It is a guest\u{2019}s") { say(i, .guest) }.buttonStyle(.pk) }

    @ViewBuilder private func foot(_ r: DevicesReading) -> some View {
        if let d = r.day { AroundStrip(day: d, moment: $moment) } else if let c = r.camera {
            HStack(spacing: 13) {
                DeviceWell(picture: "camera_w", size: 48, warm: true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(c.count == 1 ? "There is a camera on this network" : "There are \(c.count) cameras on this network").font(.system(size: 13.5, weight: .semibold)).foregroundStyle(AIStage.amber)
                    Text("It may just watch the lobby. If you sleep here, look around your room. Cameras on another network do not show up.").font(.system(size: 12.5)).foregroundStyle(AIStage.ink2).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button("Where to look") { router.open(.alerts) { $0.alert = "around:camera:\(r.key)" } }.buttonStyle(.pkMain)
                Button("Hide") { s.engine.applyFeedback(.mutedForever, signature: "around:camera:\(r.key)", evidenceAt: nil); around.cameraSeen() }.buttonStyle(.pk)
            }
            .padding(.horizontal, 14).padding(.vertical, 12).modifier(AroundPlate(warm: true))
        }
    }

    // MARK: What can be done

    /// What the user says counts, and closes the alert about it. A guest's device is
    /// let in this once: the next time it opens something, Pulse says so again.
    private func say(_ i: DevicesReading.Item, _ whose: AroundMemory.Whose?) {
        let k = arp.current.networkKey
        for kind in ["stranger", "copy"] {
            let sign = "around:\(kind):\(k)|\(i.id)"
            switch whose { case .mine: s.engine.applyFeedback(.mutedForever, signature: sign, evidenceAt: nil); case .guest: s.engine.unmute(signature: sign); s.engine.applyFeedback(.dismissed, signature: sign, evidenceAt: Date()); case nil: s.engine.unmute(signature: sign) }
        }
        if whose != nil { s.engine.applyFeedback(.dismissed, signature: "lan:new:\(k):\(i.id)", evidenceAt: nil) }
        around.say(k, i.id, whose)
    }

    /// The alerts about it are answered: the user has taken a side.
    private func close(_ i: DevicesReading.Item) {
        let k = arp.current.networkKey
        for kind in ["stranger", "copy"] { s.engine.applyFeedback(.dismissed, signature: "around:\(kind):\(k)|\(i.id)", evidenceAt: Date()) }
        s.engine.applyFeedback(.dismissed, signature: "lan:new:\(k):\(i.id)", evidenceAt: nil)
    }
    private func flag(_ i: DevicesReading.Item) { close(i); unflagged = nil; around.raise(i.id) }
    private func unflag(_ i: DevicesReading.Item, _ f: AroundMemory.Flag) { around.flag(i.id) { $0 = nil }; unflagged = (i.id, f) }
    private func rule(_ r: DeviceStory.Rule, _ on: Bool, _ id: String) {
        // Turning scans on is the user's yes to them.
        if r == .doors, on { settings.lanActiveProbeEnabled = true; settings.recordProbeConsent(forNetwork: arp.current.networkKey) }
        around.flag(id) { f in switch r { case .used: break; case .changes: f?.changes = on; case .moves: f?.moves = on; case .doors: f?.doors = on } }
    }

    private func act(_ a: DeviceStory.Act, _ i: DevicesReading.Item) {
        switch a {
        case .find: router.around.part = .find
        case .away: router.around.part = .away
        case .flag: flag(i)
        case .unflag: if let f = i.device.flag { unflag(i, f) }
        case .undo: if let u = unflagged, u.id == i.id { around.flag(i.id) { $0 = u.flag }; unflagged = nil }
        case .fine(let e): s.engine.applyFeedback(.mutedForever, signature: "around:flag:\(arp.current.networkKey)|\(i.id)|\(e)", evidenceAt: nil); around.flagDone(arp.current.networkKey, i.id, e, true)
        case .know: newName = ""; solves = true; naming = i
        case .mine: say(i, .mine)
        case .guest: say(i, .guest)
        case .change: say(i, nil)
        case .scan: ask(i.id, .standard)
        case .deeper: ask(i.id, .deep)
        case .scanNow: settings.lanActiveProbeEnabled = true; settings.recordProbeConsent(forNetwork: arp.current.networkKey); ask(i.id, scan?.tier ?? .standard)
        case .cancel, .stop: stop()
        case .name: newName = i.device.name ?? ""; solves = false; naming = i
        case .sharing: SystemPane.open(IncidentTemplates.sharingURL)
        case .network: SystemPane.open(AroundText.localNetworkURL)
        case .other(let id): router.around.device = id
        case .copy: break
        }
    }

    // MARK: The scan

    /// The first time, the page says what a scan is and asks.
    private func ask(_ id: String, _ tier: ProbeResult.Tier) {
        guard let d = arp.current.devices.first(where: { $0.id == id }) else { scan = Scan(id: id, tier: tier, gone: true); return }
        guard settings.lanActiveProbeEnabled, settings.hasAcceptedProbeConsent(forNetwork: arp.current.networkKey) else { scan = Scan(id: id, tier: tier, asks: true); return }
        scan = Scan(id: id, tier: tier); arp.probeDevice(d, tier: tier)
    }
    private func stop() { if scan?.asks == false { arp.cancelProbe() }; scan = nil }

    private func stage(_ id: String) -> DeviceStory.Stage {
        #if DEBUG
        if let x = NetSamples.deviceStage { return x }
        #endif
        guard let scan, scan.id == id else { return unflagged?.id == id ? .unflagged : .none }
        if scan.asks { return .first }
        if scan.gone { return .silent }
        guard let r = arp.probeResults[id] else { return .none }
        let n = (r.tier == .deep ? ActiveProber.deepPorts : ActiveProber.standardPorts).count
        switch r.state {
        case .running: return .running(tried: min(n, r.portsTried), of: n, open: r.openPorts.map(\.port))
        case .permissionDenied: return .refused
        case .failed: return .silent
        case .done: return r.answered || !r.openPorts.isEmpty ? .none : .silent
        case .cancelled: return .none
        }
    }

    private func rename(_ i: DevicesReading.Item) {
        let n = newName.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty.map { String($0.prefix(60)) }
        // It may have left. Then its address is all there is, and that is enough.
        if let d = arp.current.devices.first(where: { $0.id == i.id }) { arp.setCustomName(n, for: d) } else if !i.id.hasPrefix("ip:") { arp.setCustomName(n, mac: i.id, kind: i.device.hidden ? .randomized : .global, id: i.id) }
        if solves { if n != nil { close(i); around.found(i.id, name: n, kind: .unknown) } } else { around.rename(arp.current.networkKey, i.id, n) }
        arp.rescan()
    }
}

// MARK: - The week

/// Who was here, and when: one line for each device.
private struct DevicesWeek: View {
    let reading: DevicesReading, tabs: PKBar<AroundWhere.Devices>, open: (String) -> Void
    @State private var query = ""
    @State private var show = DevicesReading.Show.all
    @State private var over: String?
    private static let name: CGFloat = 218

    var body: some View {
        let all = reading.week(), rows = DevicesReading.pick(all, show, query)
        PKPage(PulsePage.devices.title, "\(AroundText.devices(all.count)) on \(reading.network) this week", tabs: tabs) {
            PKSearch(tool: "Name or address", text: $query)
            PKSegmented([(.all, "All \(all.count)"), (.new, "New \(DevicesReading.pick(all, .new, "").count)"), (.reached, "Reached this Mac \(DevicesReading.pick(all, .reached, "").count)")], selection: $show, tool: true)
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                PKCard {
                    header
                    if rows.isEmpty { Text(all.isEmpty ? "Nothing yet. Come back tomorrow." : "Nothing matches").foregroundStyle(PK.ink2).padding(14) }
                    ForEach(rows) { r in
                        Button { open(r.id) } label: { line(r, last: r.id == rows.last?.id) }.buttonStyle(PKRowButtonStyle()).accessibilityLabel("\(r.item.name), \(r.item.sub)").accessibilityHint("Opens details")
                    }
                }
                legend
            }
        }
        .kept("devices.query", $query).kept("devices.show", $show)
    }

    private var header: some View {
        HStack(spacing: 0) {
            Text("Device").padding(.leading, 14).frame(width: Self.name, alignment: .leading)
            WeekHead(now: reading.now, line: false).padding(.trailing, 14)
        }
        .font(.system(size: 12)).foregroundStyle(PK.ink2).frame(height: 30).overlay(alignment: .bottom) { PK.line.frame(height: 1) }
    }

    private func line(_ r: DevicesReading.Row, last: Bool) -> some View {
        let warm = r.item.warm || r.item.mark == .flagged
        return HStack(spacing: 0) {
            HStack(spacing: 10) {
                DeviceWell(picture: r.item.picture, size: 34, warm: warm)
                VStack(alignment: .leading, spacing: 0) {
                    Text(r.item.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(PK.ink)
                    Text(r.item.look ?? (r.item.mark == .flagged ? "You flagged it" : r.item.sub)).font(.system(size: 12)).foregroundStyle(r.item.warm ? PKTone.watch.ink : r.item.mark == .new ? AroundTone.say.ink : PK.ink2)
                }
                .lineLimit(1).truncationMode(.middle)
            }
            .padding(.leading, 10).padding(.trailing, 6).frame(width: Self.name, alignment: .leading)
            Canvas { c, s in WeekLine.draw(&c, s, r, warm: warm) }.frame(height: 46).padding(.trailing, 14)
        }
        .frame(height: 46)
        .background { if warm { LinearGradient(colors: [PKTone.watch.bg, .clear], startPoint: .leading, endPoint: UnitPoint(x: 0.7, y: 0.5)) } }
        .overlay(alignment: .bottom) { if !last { PK.line.frame(height: 1) } }
    }

    private var legend: some View {
        PKFlow(spacing: 18) {
            HStack(spacing: 7) { Capsule().fill(LinearGradient(colors: [WeekLine.aqua, WeekLine.ice], startPoint: .leading, endPoint: .trailing)).frame(width: 22, height: 7); Text("On the network") }
            HStack(spacing: 7) { Circle().strokeBorder(PK.ink, lineWidth: 3).frame(width: 10, height: 10); Text("Reached this Mac") }
            HStack(spacing: 7) { RoundedRectangle(cornerRadius: 3).fill(WeekLine.night).overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(PK.line)).frame(width: 14, height: 12); Text("Night") }
            Text("Only while this Mac was awake")
        }
        .font(.system(size: 12)).foregroundStyle(PK.ink2).padding(.horizontal, 2)
    }
}

/// The names of the seven days, above the line of one or many devices.
struct WeekHead: View {
    let now: Date; var line = true
    var body: some View {
        HStack(spacing: 0) { ForEach(0..<7, id: \.self) { i in Text(i == 6 ? "Today" : AlertWords.weekday(Calendar.current.date(byAdding: .day, value: i - 6, to: now)!, short: true)).fontWeight(i == 6 ? .semibold : .medium).foregroundStyle(i == 6 ? PK.ink : PK.ink2).padding(.leading, 7).frame(maxWidth: .infinity, alignment: .leading) } }
            .font(.system(size: 12)).frame(height: 30).overlay(alignment: .bottom) { if line { PK.line.frame(height: 1).padding(.leading, -3) } }
    }
}

enum WeekLine {
    static let aqua = PK.pair(0x12a594, 0x5df0d8), ice = PK.pair(0x2f7fe0, 0x74b6ff), night = PK.pair(0x2670c0, 0.07, 0x000000, 0.22), amber = PK.pair(0xe08a3c, 0xffb072)
    static func draw(_ c: inout GraphicsContext, _ s: CGSize, _ r: DevicesReading.Row, warm: Bool) {
        let d = s.width / 7
        // From 11 in the evening to 6 in the morning.
        for i in 0..<7 { let x = Double(i) * d; c.fill(Path(CGRect(x: x, y: 0, width: d * 6 / 24, height: s.height)), with: .color(night)); c.fill(Path(CGRect(x: x + d * 23 / 24, y: 0, width: d / 24, height: s.height)), with: .color(night)) }
        for b in r.bars {
            let x = b.lowerBound * d, w = max(9, (b.upperBound - b.lowerBound) * d), box = CGRect(x: min(x, s.width - w), y: 19, width: w, height: 8), p = Path(roundedRect: box, cornerRadius: 4)
            var g = c; g.addFilter(.shadow(color: (warm ? amber : aqua).opacity(0.5), radius: 5))
            g.fill(p, with: warm ? .color(amber) : .linearGradient(Gradient(colors: [aqua, ice]), startPoint: CGPoint(x: box.minX, y: 0), endPoint: CGPoint(x: box.maxX, y: 0)))
        }
        for x in r.reached { let p = Path(ellipseIn: CGRect(x: min(x * d, s.width - 6) - 4, y: 19, width: 8, height: 8)); c.fill(Path(ellipseIn: CGRect(x: min(x * d, s.width - 6) - 5.5, y: 17.5, width: 11, height: 11)), with: .color(warm ? amber : PK.ink)); c.fill(p.applying(.init(translationX: 0, y: 0)), with: .color(warm ? amber : PK.ink)); c.fill(Path(ellipseIn: CGRect(x: min(x * d, s.width - 6) - 2.5, y: 20.5, width: 5, height: 5)), with: .color(PK.card)) }
        if let f = r.flag {
            let m = CGPoint(x: min(max(11, f * d), s.width - 11), y: 23), o = Path(ellipseIn: CGRect(x: m.x - 10, y: m.y - 10, width: 20, height: 20))
            c.fill(o, with: .color(PK.card)); c.stroke(o, with: .color(amber), lineWidth: 2); c.draw(Text(Image(systemName: "flag")).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(amber), at: m)
        }
    }
}
