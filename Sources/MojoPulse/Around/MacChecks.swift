import Foundation

/// macOS checks who a device is whenever it uses Handoff or AirDrop with this Mac:
/// signed in to the same Apple Account, or in the user's Family group. It notes the
/// answer in its own log. Pulse reads that note, asks nobody, and keeps only the answer.
enum MacChecks {
    struct Check: Equatable, Sendable { var ip: String, proof: AroundMemory.Proof, at: Date }
    enum Answer: Equatable, Sendable {
        case checks([Check])
        /// Only an administrator can read the log.
        case closed
        case failed
    }

    private static let what = #"process == "rapportd" AND category == "CLinkCnx" AND (eventMessage CONTAINS "Activate for server" OR eventMessage CONTAINS "PairVerify completed server" OR eventMessage CONTAINS "IdentityProofsVerify RP")"#

    /// What macOS noted since then, for at most two days. Takes a second or two.
    static func read(since: Date, now: Date = Date()) -> Answer {
        guard isAdministrator() else { return .closed }
        let minutes = max(1, min(2880, Int((now.timeIntervalSince(since) / 60).rounded(.up))))
        guard let t = Shell.complete("/usr/bin/log", ["show", "--last", "\(minutes)m", "--style", "ndjson", "--predicate", what], timeout: 40, successOnly: true) else { return .failed }
        return .checks(parse(t))
    }

    /// A note counts only when the same connection says both where the device is and
    /// who it is. Talk about a device that never connected here proves nothing.
    static func parse(_ text: String) -> [Check] {
        struct Line { var ip: String?, proof: AroundMemory.Proof?, at = Date.distantPast }
        var all: [String: Line] = [:], order: [String] = []
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSSSSZ"
        for raw in text.split(separator: "\n") {
            guard let e = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any], let m = e["eventMessage"] as? String, (e["processImagePath"] as? String)?.hasSuffix("/rapportd") ?? true,
                  m.hasPrefix("["), let close = m.firstIndex(of: "]"), let n = Int(m[m.index(after: m.startIndex)..<close]) else { continue }
            let key = "\(e["processID"] as? Int ?? 0)|\(n)", said = m[m.index(after: close)...].drop { $0 == " " }
            var l = all[key] ?? Line()
            if said.hasPrefix("Activate for server") { l = Line(); l.ip = peer(said) } else if let p = proof(said) { l.proof = l.proof == .owner ? .owner : p; if let t = e["timestamp"] as? String, let d = f.date(from: t) { l.at = d } } else { continue }
            if all[key] == nil { order.append(key) }; all[key] = l
        }
        return order.compactMap { k in let l = all[k]!; return l.ip.flatMap { ip in l.proof.map { Check(ip: ip, proof: $0, at: l.at) } } }.filter { $0.at > .distantPast }
    }

    /// The other end of "… 192.168.1.2:49545 -> 192.168.1.24:58672, WiFi". Nil for the
    /// direct link between Apple devices, whose addresses are not those on the network.
    static func peer(_ s: Substring) -> String? {
        guard let r = s.range(of: " -> "), s.range(of: "awdl", options: .caseInsensitive) == nil, s.range(of: "llw0") == nil else { return nil }
        let to = s[r.upperBound...].prefix { $0 != "," && $0 != " " }
        if to.hasPrefix("[") { return to.dropFirst().prefix { $0 != "%" && $0 != "]" }.lowercased().nonEmpty }
        let ip = to.split(separator: ":"); return ip.count == 2 && ip[0].split(separator: ".").count == 4 ? String(ip[0]) : nil
    }

    private static func proof(_ s: Substring) -> AroundMemory.Proof? {
        guard s.hasPrefix("PairVerify completed server:") || s.hasPrefix("IdentityProofsVerify RP: yes") else { return nil }
        // The words between < and >. A shared home, such as a guest's invitation, is not enough.
        let words = Set(s.split(separator: "<").dropFirst().flatMap { $0.prefix { $0 != ">" }.split { $0 == " " || $0 == "," } })
        return words.contains("Owner") ? .owner : words.contains("Family") ? .family : nil
    }

    static func isAdministrator() -> Bool {
        var n = Int32(64), groups = [Int32](repeating: 0, count: 64); guard let p = getpwuid(getuid()) else { return false }
        if getgrouplist(p.pointee.pw_name, Int32(p.pointee.pw_gid), &groups, &n) < 0 { groups = [Int32](repeating: 0, count: Int(max(64, n))); n = Int32(groups.count); _ = getgrouplist(p.pointee.pw_name, Int32(p.pointee.pw_gid), &groups, &n) }
        return groups.prefix(Int(max(0, n))).contains(80)
    }
}
