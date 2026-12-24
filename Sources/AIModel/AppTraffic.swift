import Foundation

/// The app a program belongs to, the same from one run and one update to the next.
public struct AppID: Hashable, Sendable {
    /// Where it lives, without the parts that change, such as a version number.
    public let key: String, name: String
    public init(key: String, name: String) { self.key = key; self.name = name }

    /// "Google Chrome Helper" belongs to "Google Chrome": the outermost app in
    /// the path, or the program itself.
    public static func of(path: String, process: String) -> AppID {
        guard path.hasPrefix("/") else { return AppID(key: process, name: process) }
        if path.hasPrefix("/System/") || path.hasPrefix("/usr/") || path.hasPrefix("/Library/Apple/"), let s = parts[(path as NSString).lastPathComponent] { return s }
        var folders = path.split(separator: "/").map(String.init)
        // macOS runs a freshly downloaded app from a made-up place.
        if let t = folders.firstIndex(of: "AppTranslocation"), folders.count > t + 3 { folders = ["Downloaded"] + folders[(t + 3)...] }
        for (i, p) in folders.enumerated() {
            for end in [".app", ".app.bundle"] where p.hasSuffix(end) && p.count > end.count {
                return AppID(key: "/" + (folders[..<i].map(steady) + [p]).joined(separator: "/"), name: String(p.dropLast(end.count)))
            }
        }
        return AppID(key: "/" + folders.map(steady).joined(separator: "/"), name: ProcessTable.tidy(path))
    }

    /// The name behind a key, for an app that is not saved yet.
    public static func name(of key: String) -> String {
        if key.hasPrefix("macos:") { return key == kernel.key ? kernel.name : parts.values.first { $0.key == key }?.name ?? String(key.dropFirst(6)).capitalized }
        let f = (key as NSString).lastPathComponent; return f.hasSuffix(".app") ? String(f.dropLast(4)) : f
    }

    /// Traffic macOS makes for itself, such as a shared folder on another computer.
    public static let kernel = AppID(key: "macos:itself", name: "macOS itself")
    /// The background programs behind parts of macOS people know by name.
    private static let parts: [String: AppID] = Dictionary(uniqueKeysWithValues: [
        ("iCloud Drive", ["cloudd", "bird", "fileproviderd", "com.apple.CloudDocs.iCloudDriveFileProvider"]), ("iCloud Photos", ["cloudphotod", "photolibraryd", "photoanalysisd"]), ("Time Machine", ["backupd", "backupd-helper"]),
        ("Software Update", ["softwareupdated", "mobileassetd", "com.apple.MobileSoftwareUpdate.UpdateBrainService"]), ("App Store", ["appstored", "appstoreagent", "storedownloadd", "storeassetd", "commerce"]), ("Push notifications", ["apsd"]),
        ("DNS lookups", ["mDNSResponder"]), ("Certificate checks", ["trustd", "ocspd", "syspolicyd"]), ("iMessage and FaceTime", ["identityservicesd", "imagent", "IMTransferAgent", "avconferenced"]), ("AirDrop and Continuity", ["rapportd", "sharingd"]),
        ("Clock", ["timed"]), ("Weather", ["weatherd"]), ("Map data", ["geod", "com.apple.geod", "mapspushd"]), ("iPhone and iPad", ["usbmuxd", "remotepairingd", "AMPDeviceDiscoveryAgent", "AMPDevicesAgent"]), ("Apple Account", ["akd", "amsaccountsd", "accountsd"]), ("Find My", ["searchpartyd", "searchpartyuseragent", "findmydeviced", "findmylocateagent"]), ("Location Services", ["locationd"]),
        ("Background downloads", ["nsurlsessiond"]), ("iCloud Private Relay", ["networkserviceproxy"]), ("Network setup", ["configd", "airportd", "captiveagent"]), ("Mail, Contacts and Calendar", ["dataaccessd", "exchangesyncd", "CalendarAgent", "ContactsAgent", "remindd"]),
    ].flatMap { name, all in all.map { ($0, AppID(key: "macos:" + name.lowercased(), name: name)) } })

    /// "22.1.0", "v20.4" and long made-up names become "*".
    static func steady(_ p: String) -> String {
        let c = Array(p.utf8), start = c.first == 0x76 ? 1 : 0
        if c.count > start, (0x30...0x39).contains(c[start]), c.contains(0x2e), c[start...].prefix(while: { $0 == 0x2e || (0x30...0x39).contains($0) }).contains(0x2e) { return "*" }
        let hex = c.filter { (0x30...0x39).contains($0) || (0x61...0x66).contains($0) || (0x41...0x46).contains($0) || $0 == 0x2d }.count
        return c.count >= 12 && hex == c.count && c.contains { (0x30...0x39).contains($0) } ? "*" : p
    }
}

/// One app reaching one address, by one way out of this Mac.
public struct TrafficKey: Hashable, Sendable {
    public let app: String, remote: String, port: Int
    /// The network it went through, such as "en0" or "utun5". Empty when macOS did not say.
    public let link: String
    /// Something connected TO this app.
    public let incoming: Bool
    public init(app: String, remote: String, port: Int = 443, link: String = "en0", incoming: Bool = false) { self.app = app; self.remote = remote; self.port = port; self.link = link; self.incoming = incoming }
}

/// A connection that is open now. The bytes are for as long as it has been open.
public struct OpenConnection: Sendable, Equatable {
    public var key: TrafficKey, process: String, pid: pid_t, opened: Date, bytes: Bytes, udp: Bool
    public init(key: TrafficKey, process: String, pid: pid_t = 0, opened: Date, bytes: Bytes, udp: Bool = false) { self.key = key; self.process = process; self.pid = pid; self.opened = opened; self.bytes = bytes; self.udp = udp }
}

public struct AppSeen: Sendable, Equatable {
    public var id: AppID, path: String, pid: pid_t
    /// The app that started it, for a program that is not an app itself.
    public var startedBy: String?
    public init(id: AppID, path: String, pid: pid_t = 0, startedBy: String? = nil) { self.id = id; self.path = path; self.pid = pid; self.startedBy = startedBy }
}

/// What every app moved: by second for the rate now, by minute for the past
/// hour, and in ten-minute steps until someone saves them.
struct TrafficLedger {
    static let step = 600, keptSeconds = 20, mostKeys = 1500
    private(set) var seconds: [Int: [TrafficKey: Bytes]] = [:], minutes: [Int: [TrafficKey: Bytes]] = [:], unsaved: [Int: [TrafficKey: Bytes]] = [:]
    private(set) var apps: [String: AppSeen] = [:]
    private var prunedAt = 0

    mutating func add(_ k: TrafficKey, _ b: Bytes, at now: Date) {
        guard b.total > 0 else { return }
        let t = Int(now.timeIntervalSince1970), m = t / 60, s = t / Self.step; var k = k
        // A program that tries thousands of addresses is one line, not thousands.
        if let all = unsaved[s], all.count >= Self.mostKeys, all[k] == nil { k = TrafficKey(app: k.app, remote: "", port: 0, link: k.link, incoming: k.incoming) }
        seconds[t, default: [:]][k, default: Bytes()].add(b); minutes[m, default: [:]][k, default: Bytes()].add(b); unsaved[s, default: [:]][k, default: Bytes()].add(b)
        if t != prunedAt {
            prunedAt = t; seconds = seconds.filter { $0.key > t - Self.keptSeconds }
            if minutes.count > FlowWatcher.keptMinutes { minutes = minutes.filter { $0.key > m - FlowWatcher.keptMinutes } }
            // Nobody is saving: a day is enough to hold.
            if unsaved.count > 144 { unsaved = unsaved.filter { $0.key > s - 144 } }
        }
    }
    mutating func know(_ a: AppSeen) { apps[a.id.key] = a }
    mutating func takeUnsaved() -> [Int: [TrafficKey: Bytes]] { defer { unsaved = [:] }; return unsaved }
    /// Saving failed, so it goes back to be saved next time.
    mutating func putBack(_ all: [Int: [TrafficKey: Bytes]]) { for (s, one) in all { for (k, b) in one { unsaved[s, default: [:]][k, default: Bytes()].add(b) } } }
}

extension FlowWatcher {
    public struct Traffic: Sendable {
        public var seconds: [Int: [TrafficKey: Bytes]] = [:], minutes: [Int: [TrafficKey: Bytes]] = [:], apps: [String: AppSeen] = [:], open: [OpenConnection] = []
        public var startedAt = Date(), heardAt = Date(), taken = Date()
        public init() {}
        /// Bytes a second over the past few seconds.
        public func rates(over span: Int = 10) -> [TrafficKey: Bytes] {
            // Counters are read once a second, so the newest second is still filling up.
            let t = Int(taken.timeIntervalSince1970); var out: [TrafficKey: Bytes] = [:]
            for (s, all) in seconds where s > t - span { for (k, b) in all { out[k, default: Bytes()].add(b) } }
            return out.mapValues { Bytes(rx: $0.rx / UInt64(span), tx: $0.tx / UInt64(span)) }
        }
    }
    /// The address without the older form wrapped around it.
    static func plain(_ a: String) -> String { a.hasPrefix("::ffff:") && a.contains(".") ? String(a.dropFirst(7)) : a }
}
