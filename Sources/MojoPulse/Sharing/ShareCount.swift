import Foundation

/// How often something happened in a week, never the number itself.
enum ShareOften: String, Codable, Sendable, Comparable {
    case once = "1", few = "2-5", many = "6+"
    init(_ n: Int) { self = n <= 1 ? .once : n <= 5 ? .few : .many }
    var words: String { switch self { case .once: "Once"; case .few: "2 to 5 times"; case .many: "6 or more times" } }
    private var rank: Int { switch self { case .once: 0; case .few: 1; case .many: 2 } }
    static func < (a: Self, b: Self) -> Bool { a.rank < b.rank }
}

/// One line of the weekly report, exactly as MojoVerify gets it.
struct ShareFact: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable { case busy, memory, crash, dismissed, allowed }
    let kind: Kind
    var software: String?
    var about: ShareAbout?
    let often: ShareOften
    var line: String { "\(kind.rawValue) \(software ?? about?.rawValue ?? "") \(often.rawValue)" }
}

/// The kinds of alert an answer can be about. A fake app and malware are left
/// out on purpose: they are never sent, not even as an answer.
enum ShareAbout: String, Codable, Sendable, CaseIterable {
    case busyApp = "busy-app", overload, internet = "internet-drop", openPort = "open-port", unusual = "unusual-program", startup = "startup-item", country = "new-country"
    case flagged = "flagged-server", openWiFi = "open-wifi", riskyNetwork = "risky-network", crash = "app-crash", restart, battery, disk = "disk-space", diskFailing = "disk-failing"
    case update = "update-waiting", protection = "protection-off", sharing = "sharing-on", device = "new-device", ai = "ai-tool"

    init?(template t: String) {
        func any(_ s: String...) -> Bool { s.contains(where: t.hasPrefix) }
        if t == "cpu.runaway" { self = .busyApp } else if any("cpu.sustained", "memory.", "swap.", "thermal.") { self = .overload }
        else if t == "network.offline" || any("network.degrade") { self = .internet }
        else if ["security.unexpectedListener", "security.devServerExposed"].contains(t) { self = .openPort }
        else if ["security.suspectProcess", "security.unsignedApp"].contains(t) { self = .unusual }
        else if t == "security.persistenceNew" { self = .startup } else if t == "network.connNewCountry" { self = .country } else if t == "security.connFlagged" { self = .flagged }
        else if t == "security.insecureWifi" { self = .openWiFi } else if any("security.riskyNetwork", "network.guestsApart", "network.lan.gatewayMAC") { self = .riskyNetwork }
        else if t == "event.crash" { self = .crash } else if t == "event.panic" { self = .restart } else if any("battery.") { self = .battery } else if any("disk.") { self = .disk }
        else if t == "event.diskFailing" { self = .diskFailing } else if t == "system.updatesPending" { self = .update }
        else if ["security.filevaultOff", "security.firewallOff", "security.gatekeeperOff", "security.sipOff", "security.autoLoginOn", "security.guestOn"].contains(t) { self = .protection }
        else if any("security.exposedService") { self = .sharing } else if t == "network.lan.newDevice" { self = .device } else if any("ai.") { self = .ai } else { return nil }
    }

    /// "Alerts about open ports"
    var words: String {
        switch self {
        case .busyApp: "busy apps"; case .overload: "a busy Mac"; case .internet: "internet drops"; case .openPort: "open ports"; case .unusual: "unusual programs"; case .startup: "startup items"
        case .country: "new countries"; case .flagged: "flagged servers"; case .openWiFi: "open Wi-Fi"; case .riskyNetwork: "risky networks"; case .crash: "app crashes"; case .restart: "restarts"
        case .battery: "the battery"; case .disk: "disk space"; case .diskFailing: "a failing disk"; case .update: "waiting updates"; case .protection: "protections that are off"
        case .sharing: "sharing"; case .device: "new devices"; case .ai: "AI tools"
        }
    }
}

/// Everything about one report: what goes, and how much stays.
struct ShareList: Equatable, Sendable {
    /// Counted, but never sent. These numbers stay here too.
    struct Kept: Equatable, Sendable { var apps = 0, files = 0, names = 0, addresses = 0 }
    var facts: [ShareFact] = [], kept = Kept(), week = ""
}

/// An alert about an app, before Pulse knows what the app is called by its signature.
struct ShareSeen: Hashable, Sendable { let kind: ShareFact.Kind, name: String, path: String?, times: Int }

/// Turns a week of alerts into a few counts.
enum ShareCount {
    static let days = 7
    static let most = 200

    /// What an alert says about one app: that it kept the Mac busy, filled the
    /// memory, or crashed. nil when it is not about an app.
    static func app(template: String, context c: [String: String]) -> (kind: ShareFact.Kind, name: String, path: String?)? {
        switch template {
        case "cpu.runaway": return c["name"].map { (.busy, $0, c["appPath"]) }
        case "event.crash": return c["app"].map { (.crash, $0, c["path"].flatMap { $0.contains("*") ? nil : $0 }) }   // macOS hides some folders in its reports
        case let t where ["cpu.sustained", "memory.", "swap.", "thermal."].contains(where: t.hasPrefix):
            if let m = c["topMemory"] { return (.memory, m, c["topMemoryPath"]) }
            return c["topCPU"].map { (.busy, $0, c["topCPUPath"]) }
        default: return nil
        }
    }

    /// The week's alerts about apps. What ended before it mattered never was one.
    @MainActor static func seen(_ memory: AlertMemory, now: Date) -> [ShareSeen] {
        let from = now.addingTimeInterval(-Double(days) * 86400)
        var out: [ShareSeen] = []
        for key in memory.keys(startingWith: "") where key == "load" || key.hasPrefix("cpu|") || key.hasPrefix("crash|") {
            // One app of a busy Mac, one count, however often its numbers changed.
            var groups: [String: (ShareFact.Kind, String, String?, Int)] = [:]
            for run in memory.runs(key, where: { $0.start >= from && $0.quiet != .short }) {
                guard let (kind, name, path) = app(template: run.last.template, context: run.last.context) else { continue }
                let old = groups["\(kind)|\(name)"]
                groups["\(kind)|\(name)"] = (kind, name, path ?? old?.2, (old?.3 ?? 0) + 1)
            }
            out += groups.values.map { ShareSeen(kind: $0.0, name: $0.1, path: $0.2, times: $0.3) }
        }
        return out.sorted { ($0.kind.rawValue, $0.name) < ($1.kind.rawValue, $1.name) }
    }

    /// What the user answered this week, by kind of alert.
    @MainActor static func answers(_ memory: AlertMemory, now: Date) -> [ShareFact] {
        let from = now.addingTimeInterval(-Double(days) * 86400)
        var n: [ShareFact.Kind: [ShareAbout: Int]] = [:]
        for (about, feedback) in memory.answered(since: from) { n[feedback == .dismissed ? .dismissed : .allowed, default: [:]][about, default: 0] += 1 }
        return n.flatMap { kind, all in all.map { ShareFact(kind: kind, about: $0, often: ShareOften($1)) } }
    }

    /// Adds up the helpers of one app, and drops every app that is not public.
    static func facts(_ seen: [ShareSeen], ids: [ShareSeen: String], apps: PublicApps, answers: [ShareFact]) -> (facts: [ShareFact], hidden: Int) {
        var n: [ShareFact.Kind: [String: Int]] = [:], hidden = 0
        for s in seen {
            guard let id = ids[s], apps.has(id) else { hidden += s.times; continue }
            n[s.kind, default: [:]][id, default: 0] += s.times
        }
        let about = n.flatMap { kind, all in all.map { ShareFact(kind: kind, software: $0, often: ShareOften($1)) } }
        // Apps first, the most frequent on top, then the answers.
        let list = about.sorted { ($1.often, apps.name($0.software!), $0.line) < ($0.often, apps.name($1.software!), $1.line) } + answers.sorted { ($1.often, $0.line) < ($0.often, $1.line) }
        return (Array(list.prefix(most)), hidden)
    }

    private static let address = try! NSRegularExpression(pattern: #"(?<![\d.])(?:\d{1,3}\.){3}\d{1,3}(?![\d.])|(?i:\b(?:[0-9a-f]{1,2}:){5}[0-9a-f]{1,2}\b)|(?i:\b(?:[0-9a-f]{1,4}:){3,7}[0-9a-f]{1,4}\b)|(?i:\b(?:[0-9a-f]{1,4}:)+:[0-9a-f:]*)"#)

    /// How many different names and addresses this week's alerts hold.
    static func kept(_ records: [IncidentRecord], hidden: Int) -> ShareList.Kept {
        var files = Set<String>(), names = Set<String>(), addresses = Set<String>()
        for c in records.map(\.context) {
            for k in ["path", "script", "project", "report", "appPath", "topCPUPath", "topMemoryPath"] { if let v = c[k], !v.isEmpty { files.insert(v) } }
            for k in ["ssid", "net", "who"] { if let v = c[k], !v.isEmpty { names.insert(v) } }
            for v in c.values where v.contains(".") || v.contains(":") {
                for m in address.matches(in: v, range: NSRange(v.startIndex..., in: v)) { if let r = Range(m.range, in: v) { addresses.insert(v[r].lowercased()) } }
            }
        }
        return .init(apps: hidden, files: files.count, names: names.count, addresses: addresses.count)
    }

    /// The ISO week, in UTC, as MojoVerify counts: "2026-W52".
    static func week(_ now: Date) -> String {
        let d = weeks.dateComponents([.yearForWeekOfYear, .weekOfYear], from: now)
        return String(format: "%04d-W%02d", d.yearForWeekOfYear ?? 0, d.weekOfYear ?? 0)
    }
    private static let weeks: Calendar = { var c = Calendar(identifier: .iso8601); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
}
