import AppKit
import CoreBluetooth
import SwiftUI

/// Bluetooth: what is nearby and roughly how far. The manager hears hundreds of
/// signals a second, so the page looks at it once a second instead of redrawing
/// on every one.
struct BluetoothPage: View {
    let s: PulseServices
    @State private var reading = BluetoothReading()
    @State private var connected: Set<String> = []
    /// When the page asked for a scan; the radio takes a moment to start.
    @State private var asked: Date?

    private var shown: BluetoothReading {
        #if DEBUG
        if let r = NetSamples.bluetooth { return r }
        #endif
        return reading
    }

    var body: some View {
        let r = shown
        Group {
            switch r.state {
            case .notAsked, .denied, .poweredOff:
                PKPage("Bluetooth", "Not scanning", flush: true) { unavailable(r.state).frame(maxHeight: .infinity) }
            case .starting, .scanning, .stopped:
                PKPage("Bluetooth", r.subtitle) {
                    if r.state == .stopped { PKTool("Scan again", "arrow.clockwise", action: start) }
                    else { PKTool("Stop scan", "xmark") { asked = nil; s.bluetooth.stopScan(); look() } }
                } content: { found(r) }
            }
        }
        .task {
            // Only when macOS already said yes: the first scan is what asks.
            if !PageDrawing.on, CBManager.authorization == .allowedAlways { s.bluetooth.reset(); start() }
            var tick = 0
            while !Task.isCancelled {
                if tick % 10 == 0 { readConnected() }
                look(); tick += 1
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func start() { asked = Date(); s.bluetooth.startScan(); look() }

    private func readConnected() {
        guard !PageDrawing.on, CBManager.authorization == .allowedAlways else { return }
        connected = Set(BluetoothInventory.pairedDevices().filter(\.connected).map { $0.name.lowercased() })
    }

    private func look() {
        let m = s.bluetooth, starting = !m.autoStopped && asked.map { Date().timeIntervalSince($0) < 5 } == true
        let next = BluetoothReading.make(access: CBManager.authorization, denied: m.denied, poweredOff: m.poweredOff, scanning: m.scanning, starting: starting, devices: Array(m.devices.values), connected: connected, now: Date())
        if next != reading { reading = next }
    }

    @ViewBuilder private func unavailable(_ state: BluetoothReading.State) -> some View {
        switch state {
        case .denied:
            PKEmpty("bluetooth", "Pulse needs Bluetooth access", "It is turned off for Pulse in System Settings. Pulse only listens for nearby devices and never connects to them.") {
                Button("Open Settings") { if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth") { NSWorkspace.shared.open(url) } }.buttonStyle(.pkMain)
            }
        case .poweredOff:
            PKEmpty("bluetooth", "Bluetooth is off", "Turn it on in Control Center to see what is nearby.")
        default:
            PKEmpty("bluetooth", "Pulse needs Bluetooth access", "macOS asks once. Pulse only listens for nearby devices and never connects to them.") {
                Button("Allow Bluetooth", action: start).buttonStyle(.pkMain)
            }
        }
    }

    @ViewBuilder private func found(_ r: BluetoothReading) -> some View {
        PKColumns(minWidth: 320) {
            VStack(spacing: 10) {
                BluetoothSonar(items: r.items).frame(maxWidth: 380)
                Text("Rings show signal strength. Direction is not known.").font(.system(size: 12)).foregroundStyle(PK.ink2)
            }
            .frame(maxWidth: .infinity)
            PKCard {
                if r.items.isEmpty { PKRow(r.state == .stopped ? "Nothing found" : "Listening for devices", last: true) { EmptyView() } }
                ForEach(r.items) { d in
                    PKRow(d.name, d.range.pageWord, sub: d.detail, last: d.id == r.items.last?.id) { PKDot(d.tone.row, size: 9) }.accessibilityElement(children: .combine)
                }
            }
        }
    }
}

extension BluetoothRange {
    var pageWord: String { switch self { case .armsReach: "Arm's reach"; case .sameRoom: "Same room"; case .nearby: "Nearby"; case .faint: "Far" } }
    /// Distance from the middle, on a circle 180 wide: halfway between two rings.
    var orbit: CGFloat { switch self { case .armsReach: 33; case .sameRoom: 78; case .nearby: 120; case .faint: 157 } }
}

struct BluetoothReading: Equatable {
    enum State: Equatable { case notAsked, denied, poweredOff, starting, scanning, stopped }
    enum Tone: Int { case tracker, named, unnamed
        var row: Color { switch self { case .tracker: PK.amber; case .named: PK.down; case .unnamed: PK.hex(0x8e939e) } }
        var blip: Color { switch self { case .tracker: PK.hex(0xffbb83); case .named: PK.hex(0x74b6ff); case .unnamed: PK.hex(0xb9bfca) } }
    }
    struct Item: Identifiable, Equatable { let id: String, name: String, detail: String, range: BluetoothRange, tone: Tone; let angle: Double }
    var state = State.starting, items: [Item] = []

    var subtitle: String {
        if items.isEmpty { return state == .stopped ? "Not scanning" : "Looking for devices" }
        return NetText.count(items.count, "device", "devices") + " nearby" + (state == .stopped ? ", not scanning" : "")
    }

    static func make(access: CBManagerAuthorization, denied: Bool, poweredOff: Bool, scanning: Bool, starting: Bool, devices: [NearbyBluetoothDevice], connected: Set<String>, now: Date) -> BluetoothReading {
        if denied || access == .denied || access == .restricted { return BluetoothReading(state: .denied) }
        if poweredOff { return BluetoothReading(state: .poweredOff) }
        if access == .notDetermined, !scanning { return BluetoothReading(state: .notAsked) }
        // Something not heard for a minute has left. After a stop, keep the last picture.
        let end = scanning ? now : devices.map(\.lastSeen).max() ?? now
        let items = devices.filter { end.timeIntervalSince($0.lastSeen) < 60 }.map { item($0, connected: connected, end: end) }
            .sorted { ($0.range.rawValue, $0.tone.rawValue, $0.name, $0.id) < ($1.range.rawValue, $1.tone.rawValue, $1.name, $1.id) }
        return BluetoothReading(state: scanning ? .scanning : starting ? .starting : .stopped, items: items)
    }

    static func item(_ d: NearbyBluetoothDevice, connected: Set<String>, end: Date) -> Item {
        let name = d.name.flatMap { $0.isEmpty ? nil : $0 }
        let tone: Tone = d.isTracker ? .tracker : name != nil || d.isPairedToThisMac ? .named : .unnamed
        let seen = "Seen for \(NetText.span(max(0, end.timeIntervalSince(d.firstSeen))))"
        let detail: String
        if d.isPairedToThisMac { detail = name.map { connected.contains($0.lowercased()) } == true ? "Yours, connected" : "Yours" }
        else if d.isTracker || name == nil { detail = seen }
        else { detail = kindWord(d.kind) ?? d.companyName.flatMap { $0.hasPrefix("Company 0x") ? nil : $0 } ?? seen }
        let shown = name ?? (d.isTracker ? "Unnamed tracker" : d.companyName.flatMap { $0.hasPrefix("Company 0x") ? nil : "\($0) device" } ?? "Unnamed device")
        let b = d.id.uuid, turn = Double(UInt16(b.0) << 8 | UInt16(b.1)) / 65_536
        // Around the circle by identity, so a dot stays put. The top is kept clear for the labels.
        return Item(id: d.id.uuidString, name: shown, detail: detail, range: d.band, tone: tone, angle: 25 + turn * 310)
    }

    private static func kindWord(_ k: BluetoothKind) -> String? {
        switch k { case .audio: "Headphones or speaker"; case .wearable: "Watch or band"; case .input: "Keyboard or mouse"; case .tv: "TV"; case .apple, .findMy: "Apple device"; case .tracker, .other: nil }
    }
}

/// Rings by signal strength with one dot per device. Always dark, like the maps.
private struct BluetoothSonar: View {
    let items: [BluetoothReading.Item]
    var body: some View {
        Canvas { g, size in
            let k = min(size.width, size.height) / 360, c = CGPoint(x: size.width / 2, y: size.height / 2)
            func disc(_ at: CGPoint, _ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: at.x - r, y: at.y - r, width: 2 * r, height: 2 * r)) }
            g.fill(disc(c, 178 * k), with: .color(PK.hex(0x0a1c2a)))
            for r in [55, 100, 140, 174] as [CGFloat] { g.stroke(disc(c, r * k), with: .color(PK.hex(0x2a5a6c)), lineWidth: 1) }
            for (y, word) in [(92, "Same room"), (52, "Nearby"), (18, "Far")] as [(CGFloat, String)] {
                g.draw(Text(word).font(.system(size: 12)).foregroundStyle(PK.hex(0xa6dfe6)), at: CGPoint(x: c.x, y: c.y + (y - 180) * k))
            }
            for d in items {
                let a = (d.angle - 90) * .pi / 180
                g.fill(disc(CGPoint(x: c.x + cos(a) * d.range.orbit * k, y: c.y + sin(a) * d.range.orbit * k), 7 * k), with: .color(d.tone.blip))
            }
            g.fill(disc(c, 10 * k), with: .color(.white))
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement(children: .ignore).accessibilityLabel("Nearby Bluetooth devices by signal strength")
    }
}
