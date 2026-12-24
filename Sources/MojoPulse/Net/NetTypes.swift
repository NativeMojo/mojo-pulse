import AIModel
import Foundation

/// How data leaves this Mac: through a VPN, straight out, or only as far as
/// the network it is on.
struct NetWay: Hashable, Sendable {
    enum Kind: Int, Sendable { case vpn, direct, local }
    var kind: Kind, name: String
}

/// One app and one address, and what moved between them in some stretch of time.
struct NetUse: Equatable, Sendable {
    var app: String, remote: String, way: NetWay
    var port = 443, bytes = Bytes(), incoming = false
    var first: Date?, last: Date?
}

/// An app that used the internet, whether it is running or not.
struct NetApp: Equatable, Sendable, Identifiable {
    enum Maker: Equatable, Sendable {
        case unchecked, macOS, apple, store, company(String), unnamed, unsigned, unknown
        /// How it is kept on disk.
        var code: String { switch self { case .unchecked: ""; case .macOS: "macos"; case .apple: "apple"; case .store: "store"; case .company(let c): "by:" + c; case .unnamed: "adhoc"; case .unsigned: "none"; case .unknown: "unknown" } }
        init(code: String) {
            switch code { case "macos": self = .macOS; case "apple": self = .apple; case "store": self = .store; case "adhoc": self = .unnamed; case "none": self = .unsigned; case "unknown": self = .unknown
            default: self = code.hasPrefix("by:") ? .company(String(code.dropFirst(3))) : .unchecked }
        }
        init(_ t: TrustInfo, path: String) {
            switch t.label {
            case .apple: self = ["/System/", "/usr/", "/bin/", "/sbin/", "/Library/Apple/"].contains(where: path.hasPrefix) ? .macOS : .apple
            case .developerID(let who): self = .company(ProcessText.company(who)); case .macAppStore: self = .store
            case .adhoc: self = .unnamed; case .unsigned: self = .unsigned; case .unknown: self = .unknown
            }
        }
        /// Somebody can be held to it.
        var isKnown: Bool { switch self { case .macOS, .apple, .store, .company: true; default: false } }
    }
    var key: String, name: String
    var path = "", maker = Maker.unchecked
    /// The app that started it, for command-line programs.
    var startedBy: String?
    var first = Date(), last = Date()
    /// When Pulse noticed it had quit. nil while it runs, or when that is not known.
    var ended: Date?
    /// Which chart color it has. The busiest apps get one each and keep it.
    var slot: Int?
    var id: String { key }
}

/// Who is behind an address, and where.
struct NetPlace: Equatable, Sendable {
    var name: String
    var sure = Place.Sure.unknown
    var city: String?, region: String?, country: String?, code: String?, lat: Double?, lon: Double?
    /// The company running the machine, and the machine's own name.
    var org: String?, host: String?
    var flagged = false, rented = false
    /// MojoVerify answered about it.
    var checked = false
    /// The user said it is fine.
    var fine = false
    var local = false
}

/// Something out of the ordinary.
struct NetEvent: Equatable, Sendable, Identifiable {
    enum Kind: Int, Sendable { case newServer, moreThanUsual, newPlace }
    var id: Int64 = 0
    var kind: Kind, app: String, place: String, remote: String, at: Date
    var minutes = 0
    var bytes: UInt64
    var times = 0.0
    /// Nothing is known about where it went.
    var unknown = false
    var done = false
    var needsLook: Bool { unknown && !done && kind != .newPlace }
}

/// Everything known about the apps and addresses, by name.
struct NetBook: Equatable, Sendable {
    var apps: [String: NetApp] = [:], places: [String: NetPlace] = [:], events: [NetEvent] = []
    /// When Pulse started keeping history per app.
    var since: Date?
    /// What each app moved per day for 30 days. The last one is today.
    var days: [String: [Bytes]] = [:]
    /// The places each app used in those days, by name.
    var used: [String: Set<String>] = [:]
    /// When each place was first used by anything on this Mac, by name.
    var firstSeen: [String: Date] = [:]
    var size: Int64 = 0

    func name(_ app: String) -> String { apps[app]?.name ?? AppID.name(of: app) }
    func place(_ ip: String) -> NetPlace { places[ip] ?? NetPlace(name: ip.isEmpty ? "Many addresses" : ip, local: !ip.isEmpty && !IPClass.isPublic(ip)) }
}

enum NetTab: Hashable, Sendable { case live, map, history, apps }

/// A stretch of saved history the user chose to look at.
struct NetMoment: Hashable, Sendable { var from: Date, to: Date }

/// Where someone is in Network activity.
struct NetWhere: Hashable, Sendable {
    var tab = NetTab.live
    /// An app's own page, when it is not one window can inspect: it quit, or it
    /// is a program with many copies.
    var app: String?, appName: String?
    var place: String?
    /// Map: only this app, or open this place. Live and Map: this moment instead of now.
    var only: String?, spot: String?, moment: NetMoment?
    var isInside: Bool { app != nil || place != nil }
}
