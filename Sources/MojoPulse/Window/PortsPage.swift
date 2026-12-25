import AppKit
import SwiftUI

/// Every app that is waiting for connections, and who can reach it.
struct PortsPage: View {
    let s: PulseServices
    @EnvironmentObject var router: PulseRouter
    #if DEBUG
    /// Stands in for this Mac's ports in page previews.
    static var preview: OpenPortsModel?
    var body: some View { PortsContent(ports: Self.preview, security: s.security, engine: s.engine) }
    #else
    var body: some View { PortsContent(ports: nil, security: s.security, engine: s.engine) }
    #endif
}

private struct PortsContent: View {
    @StateObject private var model: OpenPortsModel
    @ObservedObject var security: SecurityCollector
    @ObservedObject var engine: DetectorEngine
    @State private var search = ""
    @State private var allowed: Set<String> = []
    private let live: Bool

    init(ports: OpenPortsModel?, security: SecurityCollector, engine: DetectorEngine) {
        _model = StateObject(wrappedValue: ports ?? OpenPortsModel()); live = ports == nil
        self.security = security; self.engine = engine
    }

    private static let columns = [PKColumn("App", 28), PKColumn("Ports", 26), PKColumn("Who can connect", 26), PKColumn("Status", 20)]

    var body: some View {
        let rows = PortsReport.rows(model.ports, status: status)
        let network = rows.filter { $0.exposure == .network }, local = rows.filter { $0.exposure == .loopback }
        PKPage("Open ports", PortsReport.subtitle(network: network.count, read: model.readAt != nil, failed: model.failed, complete: model.complete)) {
            PKSearch(tool: "App or port", text: $search)
            PKTool("Refresh", "arrow.clockwise") { if live { model.refresh() } }
        } content: {
            if model.failed {
                PKBanner(.watch, "exclamationmark.triangle", "The open ports could not be read", PortsReport.failure(readAt: model.readAt)) {
                    Button("Try again") { if live { model.refresh() } }.buttonStyle(.pk)
                }
            }
            if model.readAt != nil {
                table("Open to your network", network, model.complete ? "Nothing on this Mac can be reached from your network" : "None of your apps can be reached. Pulse could not check the ones macOS runs.")
                table("This Mac only", local, "No app is using a port on this Mac", note: PortsReport.note(local))
            } else if !model.failed {
                loading
            }
            others
        }
        .onChange(of: engine.activeIncidents, initial: true) { allowed = engine.allowedForGood() }
        .task {
            guard live else { return }
            while !Task.isCancelled { model.refresh(); try? await Task.sleep(for: .seconds(10)) }
        }
    }

    private func status(_ row: PortsReport.Row) -> PortsReport.Status {
        PortsReport.status(row, listeners: security.current.unexpectedListeners, incidents: engine.activeIncidents, allowed: allowed)
    }

    private func table(_ title: String, _ rows: [PortsReport.Row], _ empty: String, note: String = "") -> some View {
        let shown = PortsReport.matching(rows, search)
        return PKSection(title, note: note) {
            if shown.isEmpty {
                PKCard { PKRow(rows.isEmpty ? empty : "No match for \u{201C}\(search)\u{201D}", last: true) { EmptyView() } }
            } else {
                PKTable(Self.columns) {
                    ForEach(shown) { r in
                        PKCells(Self.columns, last: r.id == shown.last?.id) {
                            HStack(spacing: 9) {
                                PKDot(r.status == .review ? PK.amber : r.status == .open ? PK.ink3 : PK.green, size: r.status == .review ? 8 : 7)
                                Text(r.name).fontWeight(.medium).lineLimit(2).truncationMode(.middle).help(r.name)
                            }
                            Text(verbatim: r.ports.map(String.init).joined(separator: ", ")).fixedSize(horizontal: false, vertical: true)
                            Text(r.exposure == .network ? "Anyone on your network" : "This Mac only").foregroundStyle(PK.ink2)
                            if let label = r.status.label { PKPill(label, r.status == .review ? .watch : .neutral) } else { Text("") }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    private var loading: some View {
        PKSection("Open to your network") {
            PKTable(Self.columns) {
                ForEach(Array([120, 90, 150, 110].enumerated()), id: \.offset) { i, w in
                    PKCells(Self.columns, last: i == 3) { bar(CGFloat(w)); bar(120); bar(120); bar(70) }
                }
            }
            .accessibilityElement(children: .ignore).accessibilityLabel("Reading the open ports")
        }
    }
    private func bar(_ width: CGFloat) -> some View { Capsule().fill(PK.track).frame(maxWidth: width).frame(height: 11).padding(.vertical, 2.5) }

    private var others: some View {
        let sharing = SharingState(model)
        return PKSection("What others see") {
            PKCard {
                PKRow("Bluetooth and AirDrop", sub: "AirDrop returns to Contacts Only 10 minutes after you allow everyone.") {
                    PKIcon("bluetooth", size: 15).foregroundStyle(PK.ink2)
                } trail: {
                    Button("AirDrop settings") { SystemPane.open(IncidentTemplates.airDropHandoffURL, IncidentTemplates.sharingURL) }.buttonStyle(.pk)
                }
                PKRow("Sharing", sharing.summary, sub: sharing.sentence, last: true) {
                    PKIcon("square.and.arrow.up", size: 15).foregroundStyle(PK.ink2)
                }
            }
        }
    }
}

/// Opens the first System Settings link that works, so a pane renamed by a new
/// macOS falls back to one that still exists.
enum SystemPane {
    @MainActor static func open(_ urls: URL?...) { for case let url? in urls where NSWorkspace.shared.open(url) { return } }
}

extension DetectorEngine {
    /// Signatures the user allowed with no end date.
    func allowedForGood() -> Set<String> { Set(activeSuppressions().filter(\.isPermanent).map(\.signature)) }
}

// MARK: - What the page says

enum PortsReport {
    enum Status: Equatable {
        case review, macOS, allowed
        /// Reachable, not part of macOS, and Pulse has no alert or permission for it.
        case open
        /// Reachable from this Mac only: nothing to say.
        case local
        var label: String? {
            switch self { case .review: "To review"; case .macOS: "Part of macOS"; case .allowed: "Allowed"; case .open, .local: nil }
        }
    }

    /// One app, with all the ports it holds open to the same people.
    struct Row: Identifiable, Equatable {
        let name: String, exposure: PortExposure, isApple: Bool
        var ports: [Int], processes: Set<String>, paths: Set<String>
        var status = Status.local
        var id: String { "\(exposure.rawValue)|\(isApple)|\(name)" }
    }

    static func rows(_ ports: [OpenPort], status: (Row) -> Status) -> [Row] {
        var groups: [String: Row] = [:]
        for p in ports {
            let name = displayName(p)
            let row = Row(name: name, exposure: p.exposure, isApple: p.isAppleSystem, ports: [], processes: [], paths: [])
            var r = groups[row.id] ?? row
            r.ports.append(p.port); r.processes.insert(p.process); if let path = p.path { r.paths.insert(path) }
            groups[row.id] = r
        }
        return groups.values.map { row in
            var r = row
            r.ports = Array(Set(r.ports)).sorted()
            if r.exposure == .network { r.status = status(r) }
            return r
        }
        .sorted {
            let a = $0.status == .review, b = $1.status == .review
            return a != b ? a : $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    /// Whether an app open to the network still needs a decision. It is matched
    /// to the alerts by port first, since one interpreter can run several servers.
    static func status(_ row: Row, listeners: [ListenerItem], incidents: [Incident], allowed: Set<String>) -> Status {
        let sharing = row.ports.filter { SecurityScanner.sharingPorts[$0] != nil }.map { "security:exposed:\($0)" }
        let mine = listeners.filter { row.ports.contains($0.port) && (row.processes.contains($0.process) || row.paths.contains($0.path ?? "")) }
        let known = sharing.map { [$0] } + mine.map { l in
            let key = djb2(ToolIdentity.listenerKey(process: l.process, path: l.path, command: l.command, scriptPath: l.scriptPath))
            return ["security:listeners:\(key)", "security:listeners:away:\(key)",
             "security:listener:\(l.process):\(l.port)"]
        }
        let active = Set(incidents.map(\.signature))
        if known.joined().contains(where: active.contains) { return .review }
        if incidents.contains(where: { i in
            i.detectorID == "security.unexpectedListener"
                && (i.context["path"].map(row.paths.contains) ?? row.processes.contains(i.context["process"] ?? ""))
        }) { return .review }
        if !known.isEmpty, known.allSatisfy({ $0.contains(where: allowed.contains) }) { return .allowed }
        // A sharing feature is asked about on the Security page until it is allowed.
        if !sharing.isEmpty { return .review }
        return row.isApple ? .macOS : .open
    }

    static func matching(_ rows: [Row], _ search: String) -> [Row] {
        let q = search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return rows }
        return rows.filter { $0.name.localizedCaseInsensitiveContains(q) || $0.ports.contains { String($0).hasPrefix(q) } }
    }

    static func subtitle(network: Int, read: Bool, failed: Bool, complete: Bool = true) -> String {
        guard read else { return failed ? "Not checked" : "Reading the open ports" }
        if failed { return "Not up to date" }
        // Without the system's own ports, any count is a minimum.
        if !complete { return network == 0 ? "Not everything could be checked" : "At least \(network) \(network == 1 ? "app" : "apps") can be reached from your network" }
        switch network {
        case 0: return "No app can be reached from your network"
        case 1: return "1 app can be reached from your network"
        default: return "\(network) apps can be reached from your network"
        }
    }

    static func note(_ rows: [Row]) -> String {
        let apps = rows.count, ports = rows.reduce(0) { $0 + $1.ports.count }
        return apps == 0 ? "" : "\(apps) \(apps == 1 ? "app" : "apps"), \(ports) \(ports == 1 ? "port" : "ports")"
    }

    static func failure(readAt: Date?) -> String {
        let last = readAt.map { " This list is from \($0.formatted(date: .omitted, time: .shortened))." } ?? ""
        return "macOS did not answer. This does not mean that nothing is open." + last
    }

    // MARK: Names

    /// The name people know an app by. A system service that only carries a
    /// sharing feature is named after the feature: "launchd" says nothing.
    static func displayName(_ p: OpenPort) -> String {
        if p.isAppleSystem, let name = SharingState.name(port: p.port) { return name }
        guard let path = p.path else { return p.process }
        if let bundle = bundleRoot(path) { return bundleName(bundle) ?? p.process }
        return toolName(plainTitle(p.process), path: path)
    }

    /// Some servers write their address into their own title:
    /// "redis-server 127.0.0.1:6379".
    static func plainTitle(_ title: String) -> String {
        guard let space = title.firstIndex(of: " "), title[space...].contains(":"), title[title.index(after: space)...].contains(where: \.isNumber) else { return title }
        return String(title[..<space])
    }

    static func bundleRoot(_ path: String) -> String? {
        let parts = path.split(separator: "/")
        guard let i = parts.firstIndex(where: { $0.hasSuffix(".app") || $0.hasSuffix(".systemextension") }) else { return nil }
        return "/" + parts[...i].joined(separator: "/")
    }

    /// A tool kept in a folder per version is named after the folder above it:
    /// ".../claude/versions/2.1.7" is claude.
    static func toolName(_ process: String, path: String) -> String {
        func isVersion(_ s: Substring) -> Bool { s.contains(".") && s.allSatisfy { $0.isNumber || $0 == "." } }
        guard isVersion(Substring(process)) else { return process }
        return path.split(separator: "/").reversed().first { !isVersion($0) && !["versions", "bin"].contains($0) }.map(String.init) ?? process
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var names: [String: String] = [:]
    /// Read from disk once per app.
    private static func bundleName(_ root: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        if let known = names[root] { return known }
        let info = Bundle(path: root)?.localizedInfoDictionary, plain = Bundle(path: root)?.infoDictionary
        var name = root.hasSuffix(".app") ? FileManager.default.displayName(atPath: root)
            : (info?["CFBundleDisplayName"] ?? plain?["CFBundleDisplayName"] ?? plain?["CFBundleName"]) as? String ?? (root as NSString).lastPathComponent
        if name.hasSuffix(".app") { name.removeLast(4) }
        names[root] = name
        return name.isEmpty ? nil : name
    }
}

/// Which of the Mac's sharing features other devices can reach. Also used by the
/// Security page.
struct SharingState: Equatable {
    /// Feature name to its open ports. nil when it could not be read.
    let on: [String: [Int]]?
    /// The first read has not finished.
    var waiting = false

    init(on: [String: [Int]]?, waiting: Bool = false) { self.on = on; self.waiting = waiting }
    init(ports: [OpenPort]) {
        var on: [String: [Int]] = [:]
        for p in ports where p.exposure == .network { if let n = Self.name(port: p.port), on[n]?.contains(p.port) != true { on[n, default: []].append(p.port) } }
        self.on = on.mapValues { $0.sorted() }
    }
    @MainActor init(_ model: OpenPortsModel) {
        if !model.scannedOnce { self.init(on: nil, waiting: true) } else if model.failed || !model.complete { self.init(on: nil) } else { self.init(ports: model.ports) }
    }

    static func name(port: Int) -> String? {
        switch port {
        case 22: "Remote login"
        case 5900: "Screen sharing"
        case 3283: "Remote management"
        case 445, 548: "File sharing"
        default: nil
        }
    }

    var names: [String] { (on ?? [:]).keys.sorted() }

    var summary: String {
        guard on != nil else { return waiting ? "Checking" : "Not checked" }
        return names.isEmpty ? "Nothing shared" : "\(names.count) shared"
    }

    var sentence: String {
        guard on != nil else { return waiting ? "Looking at file sharing, screen sharing and remote login." : "macOS did not answer. Pulse will ask again in a moment." }
        guard !names.isEmpty else { return "File sharing, screen sharing and remote login are off." }
        let list = names.enumerated().map { $0.offset == 0 ? $0.element : $0.element.lowercased() }.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
        return "\(list) \(names.count == 1 ? "is" : "are") on. Other devices can connect to this Mac."
    }
}
