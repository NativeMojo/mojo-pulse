import AppKit
import SwiftUI

/// Devices on this network. Reads what the Mac already knows about its
/// neighbors; a click opens the existing single-device window.
struct DevicesPage: View {
    let s: PulseServices
    var body: some View { DevicesPageBody(s: s, arp: s.arp, settings: s.settings, wifi: s.wifi) }
}

struct DevicesReading {
    enum State { case off, looking, unreadable, ready }
    var state = State.looking, network = "", namesBlocked = false
    var devices: [LANDevice] = [], known: Set<String> = [], networkKey = ""

    /// Marked with "I know this", per network.
    func mark(_ d: LANDevice) -> String { "\(networkKey)|\(d.id)" }
    var fresh: [LANDevice] { devices.filter { $0.isNew && !$0.isGateway && !known.contains(mark($0)) } }
    var settled: [LANDevice] {
        let new = Set(fresh.map(\.id))
        return devices.filter { !new.contains($0.id) }.sorted {
            if $0.isGateway != $1.isGateway { return $0.isGateway }
            let a = Self.hasName($0), b = Self.hasName($1)
            if a != b { return a }
            return a ? Self.name($0).localizedStandardCompare(Self.name($1)) == .orderedAscending : $0.ip.compare($1.ip, options: .numeric) == .orderedAscending
        }
    }
    /// Nothing but the router answers.
    var isAlone: Bool { state == .ready && !devices.contains { !$0.isGateway } }

    var subtitle: String {
        guard state == .ready, !isAlone else { return network }
        let new = fresh.count
        return "\(devices.count) on \(network)" + (new > 0 ? ", \(new) new" : "")
    }

    func matching(_ list: [LANDevice], _ query: String) -> [LANDevice] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? list : list.filter { d in [Self.name(d), Self.maker(d), d.ip, d.mac].contains { $0.localizedCaseInsensitiveContains(q) } }
    }

    static func hasName(_ d: LANDevice) -> Bool { d.customName?.isEmpty == false || d.name?.isEmpty == false }
    static func name(_ d: LANDevice) -> String {
        if let n = d.customName, !n.isEmpty { return n }
        if let n = d.name, !n.isEmpty { return n }
        if d.isGateway { return "Router" }
        return "Unknown device"
    }
    static func maker(_ d: LANDevice) -> String { d.vendor ?? (d.kind == .randomized ? "Hidden" : "Unknown") }

    /// "Always here" for what was there when Pulse first saw this network,
    /// once that is more than a week ago.
    static func seen(_ d: LANDevice, first: Date?, now: Date) -> String {
        let c = Calendar.current, days = c.dateComponents([.day], from: c.startOfDay(for: d.firstSeen), to: c.startOfDay(for: now)).day ?? 0
        if let first, now.timeIntervalSince(first) > 7 * 86_400, d.firstSeen.timeIntervalSince(first) < 3600 { return "Always here" }
        if days <= 0 { return "Since today" }
        if days == 1 { return "Since yesterday" }
        if days < 31 { return "Since \(NetText.date(d.firstSeen, now: now))" }
        let f = DateFormatter(); f.dateFormat = c.isDate(d.firstSeen, equalTo: now, toGranularity: .year) ? "MMMM" : "MMMM yyyy"
        return "Since \(f.string(from: d.firstSeen))"
    }

    static func joined(_ d: LANDevice, now: Date) -> String {
        let maker = d.vendor.map { "Made by \($0)." } ?? (d.kind == .randomized ? "Private address, so the maker is hidden." : "The maker is not known.")
        return "Joined \(NetText.inSentence(d.firstSeen, now: now)). \(maker)"
    }
}

/// Which new devices the owner said they know. Kept on this Mac.
enum KnownDevices {
    private static let key = "devices.known"
    static func load(_ store: UserDefaults = .standard) -> Set<String> { Set(store.stringArray(forKey: key) ?? []) }
    static func add(_ mark: String, _ store: UserDefaults = .standard) -> Set<String> {
        var list = store.stringArray(forKey: key) ?? []
        if !list.contains(mark) { list.append(mark); store.set(Array(list.suffix(300)), forKey: key) }
        return Set(list)
    }
}

private struct DevicesPageBody: View {
    let s: PulseServices
    @ObservedObject var arp: ARPCollector
    @ObservedObject var settings: Settings
    @ObservedObject var wifi: WiFiCollector
    @EnvironmentObject private var router: PulseRouter
    @State private var query = ""
    @State private var known = KnownDevices.load()
    @State private var opened: LANDevice?
    @State private var waitedLong = false

    private var reading: DevicesReading {
        #if DEBUG
        if var r = NetSamples.devices { r.known.formUnion(known); return r }
        #endif
        let snap = arp.current
        var r = DevicesReading()
        r.network = snap.ssid ?? wifi.current.ssid ?? "This network"
        r.state = !settings.lanWatchEnabled ? .off : arp.scannedOnce ? .ready : waitedLong ? .unreadable : .looking
        r.namesBlocked = snap.discovery == .denied
        r.devices = snap.devices; r.known = known; r.networkKey = snap.networkKey
        return r
    }

    var body: some View {
        let r = reading
        PKPage("Devices", r.subtitle, flush: r.state != .ready || r.isAlone) {
            if r.state == .ready, !r.isAlone { PKSearch(tool: "Name or address", text: $query) }
            if r.state != .off { PKTool("Scan again", "arrow.clockwise") { arp.rescan() } }
        } content: {
            if r.namesBlocked, r.state == .ready {
                PKBanner(.watch, "lock", "Device names are unavailable", "macOS is not letting Pulse see the local network. Makers and addresses still show.") { Button("Open Settings", action: openLocalNetwork).buttonStyle(.pk) }
            }
            switch r.state {
            case .off:
                PKEmpty("laptopcomputer.and.iphone", "Pulse is not watching this network", "Turn on “Watch devices on this network” in Settings to see what is here.") { Button("Open Settings") { router.open(.settings) }.buttonStyle(.pkMain) }.frame(maxHeight: .infinity)
            case .looking: PKEmpty("laptopcomputer.and.iphone", "Looking for devices", "This takes a few seconds.", working: true).frame(maxHeight: .infinity)
            case .unreadable: PKEmpty("laptopcomputer.and.iphone", "The device list could not be read", "Scan again in a moment.").frame(maxHeight: .infinity)
            case .ready where r.isAlone: PKEmpty("laptopcomputer.and.iphone", "No other devices found", "Some networks, such as guest Wi-Fi, hide devices from each other.").frame(maxHeight: .infinity)
            case .ready: lists(r)
            }
        }
        .task {
            if !PageDrawing.on { arp.rescan() }
            try? await Task.sleep(for: .seconds(12))
            waitedLong = true
        }
        .sheet(item: $opened) { LANDeviceDetailView(device: $0, arp: arp, settings: settings) }
    }

    @ViewBuilder private func lists(_ r: DevicesReading) -> some View {
        let now = Date(), fresh = r.matching(r.fresh, query), all = r.settled, settled = r.matching(all, query)
        if !fresh.isEmpty {
            PKSection("New") {
                PKCard {
                    ForEach(fresh) { d in
                        PKRow(DevicesReading.name(d), sub: DevicesReading.joined(d, now: now), last: d.id == fresh.last?.id) { PKTile("questionmark.circle", .watch) } trail: {
                            Button("I know this") { acknowledge(d, r) }.buttonStyle(.pk).accessibilityLabel("I know \(DevicesReading.name(d))")
                            Button("Details") { opened = d }.buttonStyle(.pk).accessibilityLabel("Details for \(DevicesReading.name(d))")
                        }
                    }
                }
            }
        }
        PKSection("Known", note: settled.count < all.count ? "\(settled.count) of \(all.count) shown" : "") {
            let cols = [PKColumn("Name", 32), PKColumn("Maker", 22), PKColumn("Address", 22), PKColumn("Seen", 24)], first = r.devices.map(\.firstSeen).min()
            PKTable(cols) {
                if settled.isEmpty { PKRow("Nothing matches", last: true) { EmptyView() } }
                ForEach(settled) { d in
                    Button { opened = d } label: {
                        PKCells(cols, last: d.id == settled.last?.id) {
                            HStack(spacing: 9) { PKDot(PK.green); Text(DevicesReading.name(d)).fontWeight(.medium).lineLimit(1).truncationMode(.middle).help(DevicesReading.name(d)) }
                            Text(DevicesReading.maker(d)).lineLimit(1)
                            Text(d.ip).foregroundStyle(PK.ink2).lineLimit(1)
                            Text(DevicesReading.seen(d, first: first, now: now)).foregroundStyle(PK.ink2).lineLimit(1)
                        }
                    }
                    .buttonStyle(PKRowButtonStyle()).accessibilityHint("Opens details")
                }
            }
        }
    }

    /// Moves the device to Known and clears the alert it raised, if any.
    private func acknowledge(_ d: LANDevice, _ r: DevicesReading) {
        known = KnownDevices.add(r.mark(d))
        s.engine.applyFeedback(.dismissed, signature: "lan:new:\(r.networkKey):\(d.id)", evidenceAt: d.firstSeen)
    }

    private func openLocalNetwork() {
        for link in ["com.apple.settings.PrivacySecurity.extension?Privacy_LocalNetwork", "com.apple.settings.PrivacySecurity"] {
            if let url = URL(string: "x-apple.systempreferences:\(link)"), NSWorkspace.shared.open(url) { return }
        }
    }
}
