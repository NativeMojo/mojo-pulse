import SwiftUI

/// Grouping and words for the page about one program. Pure, so it can be tested.
enum InspectorText {
    // MARK: Processes

    /// One process and everything below it, in tree order.
    static func branch(of pid: Int, in all: [FamilyProc]) -> [FamilyProc] {
        guard let i = all.firstIndex(where: { $0.pid == pid }) else { return [] }
        return [all[i]] + all[(i + 1)...].prefix { $0.depth > all[i].depth }
    }

    /// The program itself, then the three busiest of its helpers, then the rest.
    /// A single leftover is shown instead of "1 more".
    static func busiest(_ family: [FamilyProc], target: Int) -> (top: [FamilyProc], rest: [FamilyProc]) {
        let others = family.filter { $0.pid != target }.sorted { ($0.cpu, $0.memBytes, $1.pid) > ($1.cpu, $1.memBytes, $0.pid) }
        let shown = others.count == 4 ? 4 : 3
        return (family.filter { $0.pid == target } + others.prefix(shown), Array(others.dropFirst(shown)))
    }

    /// "Google Chrome Helper (Renderer)" → "Google Chrome Helper": what is in
    /// brackets is in the next column, in plain words.
    static func name(_ p: FamilyProc) -> String {
        guard p.role != nil, p.name.hasSuffix(")"), let open = p.name.range(of: " (", options: .backwards) else { return p.name }
        return String(p.name[..<open.lowerBound])
    }

    static func job(_ p: FamilyProc, in family: FamilySnapshot?, browser: Bool) -> String {
        if p.depth == 0 || p.role == .app { return "Main app" }
        switch p.role {
        case .renderer: return browser ? "Page" : "Window"
        case .gpu: return "Graphics"
        case .network: return "Network"
        case .utility: return "Helper"
        case .app, nil:
            if let root = family?.procs.first, let app = AppBundle.bundleURL(forExecutable: root.path), p.path.hasPrefix(app.path + "/") { return "Helper" }
            return family?.proc(p.ppid).map { "Started by \($0.name)" } ?? "Helper"
        }
    }

    static func restJob(_ rest: [FamilyProc], browser: Bool) -> String {
        let pages = rest.filter { $0.role == .renderer }.count
        if browser, pages * 2 >= rest.count { return "Pages and extensions" }
        return rest.contains { $0.role == nil } ? "Helpers and tools it started" : "Helpers"
    }

    // MARK: Cards

    static func memoryTrend(_ samples: [MetricSample]) -> String {
        guard let last = samples.last, let first = samples.first(where: { last.timestamp.timeIntervalSince($0.timestamp) <= 60 }),
              last.timestamp.timeIntervalSince(first.timestamp) > 15 else { return "watching for changes" }
        let change = last.value - first.value
        // Apps breathe a little all the time; that is not a change.
        if abs(change) < max(16 * 1_048_576, first.value * 0.03) { return "steady" }
        return "\(change > 0 ? "up" : "down") \(Fmt.bytes(UInt64(abs(change)))) in the last minute"
    }

    static func sum(_ a: MetricSeries, _ b: MetricSeries) -> MetricSeries {
        var out = MetricSeries(capacity: a.capacity)
        for (x, y) in zip(a.samples, b.samples) { out.append(MetricSample(timestamp: x.timestamp, value: x.value + y.value)) }
        return out
    }

    /// Who carries the traffic, for a whole app; which way it goes, for one process.
    static func networkSub(_ rate: (down: Double, up: Double)?, by: [Int: (inRate: Double, outRate: Double)], target: Int) -> String {
        guard let rate else { return "takes a few seconds" }
        let total = rate.down + rate.up
        if total < 1024 { return "quiet right now" }
        let split = "\(Fmt.rate(rate.down)) down, \(Fmt.rate(rate.up)) up"
        let carriers = by.mapValues { $0.inRate + $0.outRate }.filter { $0.value >= 1 }
        guard let top = carriers.max(by: { $0.value < $1.value }) else { return split }
        if top.value >= total * 0.95 { return top.key == target ? split : "all through one helper" }
        return "through \(carriers.count) processes"
    }

    // MARK: Connections

    struct Company: Identifiable, Equatable { let name: String, place: String, count: Int, flagged: Int, unchecked: Int, color: Color; var id: String { name } }

    static func company(_ g: HostGroup) -> String { g.org ?? (isLocal(g) ? "Your own network" : g.displayHost) }
    static func isLocal(_ g: HostGroup) -> Bool { !g.endpoints.isEmpty && g.endpoints.allSatisfy { !IPClass.isPublic(ProcessInspectorModel.address($0.remote)) } }
    private static func isFlagged(_ g: HostGroup) -> Bool { g.risk == .alert || g.risk == .watch }

    /// Hosts folded by who runs them: flagged ones first, then the most used.
    static func companies(_ groups: [HostGroup]) -> [Company] {
        Dictionary(grouping: groups, by: company).map { name, gs in
            let worst = gs.max { $0.risk.rawValue < $1.risk.rawValue } ?? gs[0]
            var places: [String] = []
            for g in gs { if let c = country(g.countryCode), !places.contains(c) { places.append(c) } }
            let unchecked = gs.reduce(0) { $0 + $1.unchecked }, flagged = gs.filter(isFlagged)
            var place = places.count > 2 ? "\(places.count) countries" : places.joined(separator: " and ")
            if place.isEmpty { place = isLocal(worst) ? "Stays on your network" : unchecked > 0 ? "Not looked up" : "Country unknown" }
            if let f = flagged.first { place += ", " + flagWords(f) }
            return Company(name: name, place: place, count: gs.reduce(0) { $0 + $1.endpoints.count }, flagged: flagged.reduce(0) { $0 + $1.endpoints.count }, unchecked: unchecked,
                           color: flagged.isEmpty && unchecked > 0 ? PK.ink3 : color(worst))
        }
        .sorted { ($0.flagged, $0.count, $1.name) > ($1.flagged, $1.count, $0.name) }
    }

    /// "Nothing flagged" only when every address was looked up.
    static func connectionNote(_ companies: [Company]) -> String {
        let open = companies.reduce(0) { $0 + $1.count }, flagged = companies.reduce(0) { $0 + $1.flagged }, unchecked = companies.reduce(0) { $0 + $1.unchecked }
        guard open > 0 else { return "" }
        var said = ["\(open) open"]
        if flagged > 0 { said.append("\(flagged) flagged") }
        if unchecked > 0 { said.append("\(unchecked) not looked up") }
        if said.count == 1 { said.append("nothing flagged") }
        return said.joined(separator: ", ")
    }

    static func connections(_ n: Int) -> String { "\(n.formatted()) \(n == 1 ? "connection" : "connections")" }

    static func color(_ g: HostGroup) -> Color {
        switch g.risk { case .alert: PK.red; case .watch: PK.amber; default: g.unchecked > 0 ? PK.ink3 : PK.green }
    }

    private static func flagWords(_ g: HostGroup) -> String {
        let named = g.tags.filter { $0 != "datacenter" && $0 != "cloud" && $0 != "mobile" }
        return named.first.map { $0 == "abuser" ? "reported for abuse" : $0 } ?? (g.risk == .alert ? "high risk" : "worth a look")
    }

    static func country(_ code: String?) -> String? { code.map { Locale.current.localizedString(forRegionCode: $0) ?? $0 } }

    static func hostDetail(_ g: HostGroup) -> String {
        if isLocal(g) { return "On your own network" }
        var said = [g.org == g.displayHost ? nil : g.org, country(g.countryCode)].compactMap { $0 }
        if said.isEmpty { said.append(g.unchecked > 0 ? "Not looked up" : "Owner unknown") }
        if isFlagged(g) { said.append(flagWords(g)) }
        return said.joined(separator: ", ")
    }

    static func endpointDetail(_ e: HostGroup.Endpoint, owner: String?) -> String {
        let state: String? = switch e.state.uppercased() {
        case "": nil
        case "ESTABLISHED": "connected"
        case "SYN_SENT", "SYN_RCVD", "SYN_RECEIVED": "connecting"
        default: "closing"
        }
        return [owner, e.proto.uppercased(), state, e.rttMs.map { "answers in \(Int($0.rounded())) ms" }].compactMap { $0 }.joined(separator: ", ")
    }

    static func endpointRate(_ e: HostGroup.Endpoint) -> String {
        guard e.inRate != nil || e.outRate != nil else { return "" }
        let r = (e.inRate ?? 0) + (e.outRate ?? 0)
        return r < 1024 ? "Quiet" : Fmt.rate(r)
    }

    /// The same hosts with only the connections of these processes.
    static func only(_ pids: Set<Int>, in groups: [HostGroup]) -> [HostGroup] {
        groups.compactMap { g in
            let mine = g.endpoints.filter { pids.contains($0.pid) }
            guard !mine.isEmpty else { return nil }
            return HostGroup(key: g.key, displayHost: g.displayHost, org: g.org, countryCode: g.countryCode, tags: g.tags, risk: g.risk, endpoints: mine,
                             inRate: mine.reduce(0) { $0 + ($1.inRate ?? 0) }, outRate: mine.reduce(0) { $0 + ($1.outRate ?? 0) }, listening: g.listening, unchecked: min(g.unchecked, mine.count))
        }
    }

    // MARK: Who made it

    /// The line under the name; `short` is for a narrow window.
    static func signer(_ trust: TrustInfo?, short: Bool = false) -> String {
        if short {
            switch trust?.label {
            case nil: return "Checking"
            case .apple: return "Made by Apple"
            case .macAppStore: return "From the App Store"
            case .developerID(let who): return ProcessText.company(who)
            default: break
            }
        }
        return switch trust?.label {
        case nil: "Checking who made it"
        case .apple: "Made and signed by Apple"
        case .macAppStore: "From the App Store, approved by Apple"
        case .developerID(let who): "\(ProcessText.company(who)), signed\(trust?.notarized == true ? " and approved by Apple" : "")"
        case .adhoc, .unsigned: "No known developer"
        case .unknown: "Pulse could not read who made it"
        }
    }

    static func signedBy(_ trust: TrustInfo?) -> String {
        switch trust?.label {
        case nil: "Checking"
        case .apple: "Apple"
        case .macAppStore: trust?.teamID.map { "App Store, team \($0)" } ?? "App Store"
        case .developerID(let who): who
        case .adhoc: "No developer, only a local signature"
        case .unsigned: "Not signed"
        case .unknown: "Unknown"
        }
    }

    /// Pulse sees approval only when the app carries it, so a missing one is not a no.
    static func approved(_ trust: TrustInfo?) -> String {
        switch trust?.label {
        case nil: "Checking"
        case .apple: "Made by Apple"
        case .macAppStore: "Yes, through the App Store"
        case .developerID: trust?.notarized == true ? "Yes" : "Not confirmed. App Check can tell."
        case .adhoc, .unsigned: "No"
        case .unknown: "Unknown"
        }
    }

    /// Plain words for the check of a program against its signature. A check that
    /// could not run must not read like a pass or like tampering.
    static func integrity(ok: Bool, message: String) -> String {
        if ok { return "Yes. The program on disk matches its signature." }
        let m = message.lowercased()
        if m.hasPrefix("no path") || m.contains("unavailable") || m.hasPrefix("couldn't run") || m.contains("no such file") || m.contains("permission denied") { return "Pulse could not check it." }
        if m.contains("not signed at all") { return "It has no signature to compare with." }
        let why = message.range(of: ": ", options: .backwards).map { String(message[$0.upperBound...]) } ?? message
        return "No. It does not match its signature: \(why)"
    }

    static func posture(_ f: PostureFlag) -> String {
        switch f {
        case .invisibleUnicode: return "Its name holds invisible or reversed characters, which some disguised apps use."
        case .recentlyModified(let age): return "The program on disk changed \(age.replacingOccurrences(of: "h ago", with: " hours ago"))."
        case .suspiciousLocation: return f.detail.contains("translocated") ? "Opened from a disk image or straight from a download, not installed." : f.detail
        }
    }

    static func listing(_ found: AppStoreLookup.Outcome?, checking: Bool) -> String {
        if checking { return "Checking" }
        switch found {
        case nil: return "Not checked yet. Asks the App Store who sells it."
        case .found(_, let seller): return "Sold by \(seller)"
        case .notFound: return "Not found in the App Store for your region."
        case .failed: return "The App Store did not answer. Try again."
        }
    }

    // MARK: About

    static func started(_ raw: String) -> String {
        guard raw != "—", !raw.isEmpty else { return "Unknown" }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
        let squeezed = raw.split(separator: " ").joined(separator: " ")
        for format in ["EEE MMM d HH:mm:ss yyyy", "EEE d MMM HH:mm:ss yyyy"] {
            f.dateFormat = format
            if let d = f.date(from: squeezed) { return d.formatted(date: .abbreviated, time: .shortened) }
        }
        return raw
    }

    static func startedBy(_ d: ProcessDetail) -> String {
        if !d.ancestry.isEmpty { return d.ancestry.replacingOccurrences(of: " ▸ ", with: ", then ") }
        switch d.parentName { case "launchd": return "macOS"; case "—", "": return "Unknown"; default: return d.parentName }
    }

    static func firstSeen(_ date: Date?, known: Bool) -> String {
        guard known else { return "Reading" }
        guard let date else { return "Not recorded" }
        // Programs already here when Pulse was installed carry no date.
        return date.timeIntervalSince1970 < 86400 ? "Before Pulse was installed" : date.formatted(date: .abbreviated, time: .omitted)
    }
}
