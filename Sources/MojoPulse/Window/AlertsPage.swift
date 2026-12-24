import AppKit
import SwiftUI

/// Everything that needs a decision: the list on the left, one alert explained
/// on the right. The words live in `AlertText`.
struct AlertsPage: View {
    let s: PulseServices
    @EnvironmentObject var router: PulseRouter
    @ObservedObject private var engine: DetectorEngine
    @ObservedObject private var security: SecurityCollector
    @State private var selected: String?

    init(s: PulseServices) { self.s = s; engine = s.engine; security = s.security }

    private var groups: [AlertGroup] { AlertGroup.make(engine.activeIncidents) }
    private var stillChecking: Bool { s.settings.securityMonitoringEnabled && !security.current.scanned }

    var body: some View {
        let groups = groups
        PKPage("Alerts", groups.isEmpty && stillChecking ? "Checking" : AlertGroup.summary(groups), flush: true, tools: {
            PKTool("Allowed items", "checkmark") { s.openIgnoredItems() }
        }) {
            if groups.isEmpty { empty } else {
                GeometryReader { g in
                    HStack(spacing: 0) {
                        list(groups).frame(width: g.size.width >= 690 ? 270 + (g.size.width - 690) / 3 : g.size.width * 0.39)
                        Rectangle().fill(PK.line).frame(width: 1)
                        if let open = groups.first(where: { $0.id == selected }) ?? groups.first {
                            AlertDetail(s: s, group: open).id(open.id).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        }
                    }
                }
            }
        }
        .kept("alert", $selected)
        .onChange(of: router.alert, initial: true) { _, signature in
            guard let signature else { return }
            if let g = groups.first(where: { $0.incidents.contains { $0.signature == signature } }) { selected = g.id }
            router.alert = nil
        }
        .onChange(of: groups.map(\.id)) { old, new in
            // The open alert ended or was dealt with: move to the one that took its place.
            guard let was = selected ?? old.first, !new.contains(was) else { return }
            selected = new.isEmpty ? nil : new[min(old.firstIndex(of: was) ?? 0, new.count - 1)]
        }
    }

    @ViewBuilder private var empty: some View {
        if stillChecking {
            PKEmpty("clock", "Checking your Mac", "The first check is still running.", working: true).frame(maxHeight: .infinity)
        } else {
            PKEmpty("checkmark", "Nothing needs you", "New alerts show here and in the menu bar. Everything Pulse has seen is in History."
                    + (s.settings.securityMonitoringEnabled ? "" : " Security monitoring is off, so startup items, open ports and unknown apps are not checked.")) {
                Button("Open History") { router.open(.history) }.buttonStyle(.pk)
            }
            .frame(maxHeight: .infinity)
        }
    }

    private func list(_ groups: [AlertGroup]) -> some View {
        ScrollView {
            LazyVStack(spacing: 3) {
                ForEach(groups) { g in
                    let text = AlertText.make(g), on = g.id == (selected ?? groups.first?.id)
                    Button { selected = g.id } label: {
                        HStack(spacing: 11) {
                            PKTile(g.icon, g.tone)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(text.row).font(.system(size: 13, weight: .semibold)).foregroundStyle(PK.ink)
                                Text(text.sub).font(.system(size: 12)).foregroundStyle(PK.ink2)
                            }
                            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 10)
                        .background(on ? PK.btn : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous)).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help(text.title)
                    .accessibilityLabel("\(g.isSerious ? "Serious. " : "")\(text.row), \(text.sub)").accessibilityAddTraits(on ? .isSelected : [])
                    .contextMenu { AlertMenu(engine: engine, incidents: g.incidents) }
                }
            }
            .padding(12)
        }
    }
}

// MARK: - One alert

private struct AlertDetail: View {
    let s: PulseServices, group: AlertGroup
    @EnvironmentObject var router: PulseRouter
    @State private var live: AlertLive?
    @State private var now = Date()
    @State private var showAll = false
    @State private var factWidth: CGFloat = 0
    @State private var confirmQuit = false
    @State private var quitFailed = false

    private var context: [String: String] { group.context }
    private var path: String? { context["path"].flatMap { $0.hasPrefix("/") && !$0.contains("*") ? $0 : nil } }
    private var report: String? { context["report"].flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil } }
    private var name: String { context["name"] ?? context["process"] ?? AlertText.make(group).row }

    var body: some View {
        let text = AlertText.make(group, network: s.wifi.current.ssid, live: live, now: now)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    PKTile(group.icon, group.tone)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(text.title).font(.system(size: 17, weight: .bold)).foregroundStyle(PK.ink).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                        Text(text.when).font(.system(size: 12.5)).foregroundStyle(PK.ink2)
                    }
                }
                block("What is happening", text.what)
                if let matters = text.matters { block("Does it matter?", matters) }
                // With a battery running down, what to do comes before the numbers.
                let fixFirst = group.key.hasPrefix("battery.charger")
                if !fixFirst { facts }
                if let fix = text.fix { block(text.fixTitle, fix) }
                if fixFirst { facts }
                AlertFlow(spacing: 8) { ForEach(AlertButton.row(for: group, live: live, hasReport: report != nil)) { button($0) } }
                if let note = text.note { Text(note).font(.system(size: 12)).foregroundStyle(PK.ink2).fixedSize(horizontal: false, vertical: true) }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 26)
        }
        .task {
            #if DEBUG
            if let fake = AlertLook.preview[group.id] { live = fake; return }
            #endif
            // Keeps "still running" and the connection count true while the alert is open.
            while !Task.isCancelled {
                let found = await AlertLook.run(group); guard !Task.isCancelled else { return }
                live = found; now = Date()
                try? await Task.sleep(for: .seconds(8))
            }
        }
        .confirmationDialog("Quit \(name)?", isPresented: $confirmQuit) {
            Button("Quit \(name)", role: .destructive) { quit() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Unsaved changes in it may be lost.") }
        .alert("Couldn't quit \(name)", isPresented: $quitFailed) { Button("OK", role: .cancel) {} } message: {
            Text("It likely belongs to another user or the system, which Pulse can't quit without elevated privileges.")
        }
    }

    private func block(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(PK.ink).accessibilityAddTraits(.isHeader)
            Text(text).font(.system(size: 13)).foregroundStyle(PK.ink2).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 560, alignment: .leading)
        }
    }

    @ViewBuilder private var facts: some View {
        let all = AlertText.facts(group, live: live, now: now), shown = showAll || all.count <= 10 ? all : Array(all.prefix(8))
        if !all.isEmpty {
            PKCard {
                ForEach(shown.indices, id: \.self) { i in
                    let f = shown[i]
                    PKRow(f.name, last: i == shown.count - 1 && shown.count == all.count) {
                        AlertValue(limit: AlertValue.room(beside: f.name, in: factWidth)) { Text(f.value).lineLimit(1).truncationMode(.middle).textSelection(.enabled) }.help(f.full ?? f.value)
                    }
                    .contextMenu {
                        if group.id == AlertGroup.startup { AlertMenu(engine: s.engine, incidents: [group.incidents[i]]) } else {
                            Button("Copy") { AlertMenu.copy(f.full ?? f.value) }
                        }
                    }
                }
                if shown.count < all.count {
                    Button { showAll = true } label: {
                        PKRow("\(all.count - shown.count) more", last: true) { Text("Show"); PKIcon("chevron.right", size: 9).foregroundStyle(PK.ink3) }
                    }
                    .buttonStyle(PKRowButtonStyle())
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { factWidth = $0 }
        }
    }

    @ViewBuilder private func button(_ b: AlertButton) -> some View {
        if b.act == .ignoreMenu { AlertIgnoreMenu(engine: s.engine, record: IncidentRecord(group.lead), name: name) } else {
            Button(b.label) { perform(b.act) }.buttonStyle(AlertButtonStyle(look: b.look))
        }
    }

    private func perform(_ act: AlertAct) {
        switch act {
        case .quit: confirmQuit = true
        case .allow: group.incidents.forEach { s.engine.recordFeedback(.mutedForever, for: $0) }
        case .dismiss: group.incidents.forEach { s.engine.recordFeedback(.dismissed, for: $0) }
        case .remind: group.incidents.forEach { s.engine.recordFeedback(.muted1h, for: $0) }
        case .showProcess: showProcess()
        case .processes: router.open(.processes)
        case .battery: router.open(.battery)
        case .connections: router.open(.activity)
        case .speedTest: router.open(.network) { $0.overview.tab = .test }
        case .ai: router.open(.ai) { $0.aiTab = group.key == "ai.newTool" ? .access : .live }
        case .networkSafety: s.openNetworkSafety()
        case .finder: if let path { AlertMenu.reveal(path) }
        case .report: if let report { NSWorkspace.shared.open(URL(fileURLWithPath: report)) }
        case .open(let url): NSWorkspace.shared.open(url)
        case .ignoreMenu: break
        }
    }

    /// The program itself while it runs, otherwise the list filtered to it.
    private func showProcess() {
        guard let pid = live?.pid else {
            router.open(.processes) { $0.processFilter = path ?? name }
            return
        }
        let name = name, path = path, router = router
        Task {
            let info = await Task.detached { EventProcessInfo.fetch(pid: pid, name: name, fallbackPath: path) }.value
            router.open(.processes) { $0.inspect = info }
        }
    }

    private func quit() {
        guard let pid = live?.pid else { return }
        // The number may belong to another program by now.
        if let path, ProcessPath.resolve(pid: pid, fallback: "") != path { live?.pid = nil; live?.running = false; return }
        if let app = NSRunningApplication(processIdentifier: pid_t(pid)), app.terminate() { return }
        if kill(pid_t(pid), SIGTERM) != 0 { quitFailed = true } else { live?.pid = nil; live?.running = nil }
    }
}

// MARK: - Menus

/// The right-click menu of the old alert card, with the old window's extra
/// actions, for a row in the list or one startup item.
struct AlertMenu: View {
    let engine: DetectorEngine, incidents: [Incident]
    var body: some View {
        Button("Dismiss") { send(.dismissed) }
        Button("Snooze for 1 Hour") { send(.muted1h) }
        Button("Always Ignore") { send(.mutedForever) }
        if let only = incidents.first, incidents.count == 1 {
            Divider()
            Button("Search the Web") { WebLookup.search(AlertWords.webQuery(only)) }
            if let path = only.context["path"], path.hasPrefix("/"), !path.contains("*") { Button("Reveal in Finder") { Self.reveal(path) } }
            if let command = only.context["cmd"], !command.isEmpty { Button("Copy Command") { Self.copy(command) } }
            if let report = only.context["report"] {
                Button("Show Report in Finder") { Self.reveal(report) }
                Button("All Crash Reports…") { NSWorkspace.shared.open(URL(fileURLWithPath: report).deletingLastPathComponent()) }
            }
        }
    }
    private func send(_ f: IncidentFeedback) { incidents.forEach { engine.recordFeedback(f, for: $0) } }
    static func reveal(_ path: String) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
    static func copy(_ text: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }
}

/// The old Ignore menu, word for word: how widely to ignore a program.
private struct AlertIgnoreMenu: View {
    let engine: DetectorEngine, record: IncidentRecord, name: String

    var body: some View {
        Menu {
            Button("Snooze for 1 Hour") { apply(.muted1h) }
            Section("Always ignore, but keep it listed in Security") {
                Button("This Exact Command") { engine.muteExactCommand(of: record) }
                let folders = AlertWords.scriptFolders(record.context["script"])
                if !folders.isEmpty {
                    Menu("\(name) Scripts in") {
                        ForEach(folders, id: \.self) { f in Button(label(f)) { add(TrustRule(kind: .scriptDir, subject: name, qualifier: f)) } }
                    }
                }
                if let launcher = record.context["runBy"]?.components(separatedBy: " ‹ ").first?.nonEmpty {
                    Button("Anything Run by \(launcher)") { add(TrustRule(kind: .launcher, subject: "*", qualifier: launcher)) }
                }
            }
        } label: { HStack(spacing: 5) { Text("Ignore"); Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).accessibilityHidden(true) } }
        .menuStyle(.button).buttonStyle(.pk).menuIndicator(.hidden).fixedSize().help("Snooze or always ignore events like this")
    }

    private func label(_ folder: String) -> String {
        FileManager.default.fileExists(atPath: folder + "/.git") ? "\(AlertWords.short(folder))  (this project)" : AlertWords.short(folder)
    }
    private func apply(_ f: IncidentFeedback) { engine.applyFeedback(f, signature: record.signature, evidenceAt: record.evidenceAt) }
    /// The rule takes over from here, so the alert goes now.
    private func add(_ rule: TrustRule) { TrustBaselineStore().addRule(rule); apply(.dismissed) }
}

// MARK: - Looking at the program

/// Finds the program behind an alert and what can be read about it.
@MainActor enum AlertLook {
    #if DEBUG
    static var preview: [String: AlertLive] = [:]
    #endif

    private static let programs: Set<String> = ["security.unexpectedListener", "security.devServerExposed", "security.impersonation", "security.suspectProcess", "security.unsignedApp", "security.connFlagged", "network.connNewCountry", "cpu.runaway"]

    static func run(_ g: AlertGroup) async -> AlertLive {
        let c = g.context, key = g.key
        guard programs.contains(key), let name = c["name"] ?? c["process"] else { return AlertLive() }
        let path = c["path"].flatMap { $0.hasPrefix("/") ? $0 : nil }, pid = c["pid"].flatMap(Int.init)
        let app = path == nil ? NSWorkspace.shared.runningApplications.first { $0.activationPolicy == .regular && $0.localizedName == name }.map { Int($0.processIdentifier) } : nil
        var live = await Task.detached { read(name: name, path: path, pid: pid, app: app, connections: key == "security.impersonation") }.value
        if case .count(let n, _, _) = live.connections, n > 0, let pid = live.pid { live.connections = await reputation(pid: pid) }
        if let path, case .known("App Store") = live.signer, let seller = await AppStoreLookup.verifiedSeller(forExecutable: path) { live.signer = .known("\(seller), App Store") }
        return live
    }

    nonisolated private static func read(name: String, path: String?, pid: Int?, app: Int?, connections: Bool) -> AlertLive {
        var live = AlertLive()
        var procs: [Int: ProcInfo] = [:], parents: [Int: Int] = [:]
        for line in (Shell.complete("/bin/ps", ["-axo", "pid=,ppid=,comm="]) ?? "").split(separator: "\n") {
            let p = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true).map(String.init)
            guard p.count == 3, let id = Int(p[0]), let parent = Int(p[1]) else { continue }
            procs[id] = ProcInfo(pid: id, name: (p[2] as NSString).lastPathComponent, path: p[2], cpuPercent: 0, memoryBytes: 0); parents[id] = parent
        }
        // Only the exact program: a different "node" must never be offered to quit.
        if let path {
            if let pid, ProcessPath.resolve(pid: pid, fallback: "") == path { live.pid = pid } else { live.pid = procs.values.filter { $0.path == path }.map(\.pid).min() }
            if !procs.isEmpty { live.running = live.pid != nil }
        } else if let app { live.pid = app; live.running = true } else {
            let same = procs.values.filter { $0.name == name }
            if same.count == 1 { live.pid = same[0].pid }
            if !procs.isEmpty { live.running = !same.isEmpty }
        }
        if let path = path ?? live.pid.map({ ProcessPath.resolve(pid: $0, fallback: "") }), FileManager.default.fileExists(atPath: path) {
            live.signer = switch ProcessTrust.evaluate(path: path).label {
            case .apple: .known("Apple"); case .developerID(let who): .known(AlertWords.developer(who)); case .macAppStore: .known("App Store")
            case .adhoc, .unsigned: .nobody; case .unknown: .unknown
            }
        } else { live.signer = path == nil ? nil : .unknown }
        guard let found = live.pid else { return live }
        var scripts: [Int: String?] = [:]
        switch LaunchAttribution.resolve(pid: found, name: name, procs: procs, parents: parents, refineInterpreters: true, scriptNames: &scripts) {
        case .by(let who, _): live.startedBy = who
        case .standalone: live.startedBy = "Nothing you have open"
        case .unknown: break
        }
        var info = proc_bsdinfo()
        if proc_pidinfo(Int32(found), PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 { live.openedAt = Date(timeIntervalSince1970: TimeInterval(info.pbi_start_tvsec)) }
        if connections { live.connections = remotes(pid: found).map { .count($0.count, flagged: 0, unchecked: $0.count) } ?? .failed }
        return live
    }

    /// The other ends of this program's connections. nil when macOS did not answer.
    nonisolated private static func remotes(pid: Int) -> Set<String>? {
        guard let out = Shell.complete("/usr/sbin/lsof", ["-nP", "-i", "-a", "-p", "\(pid)"]) else { return nil }
        return AlertWords.remotes(lsof: out)
    }

    /// Only what Pulse already knows: opening an alert never sends an address anywhere.
    private static func reputation(pid: Int) async -> AlertLive.Connections {
        guard let all = await Task.detached(operation: { remotes(pid: pid) }).value else { return .failed }
        var flagged = 0, unchecked = 0
        for ip in all where IPClass.isPublic(ip) {
            if let known = await GeoIPClient.shared.recent(ip) { flagged += known.isFlagged ? 1 : 0 } else { unchecked += 1 }
        }
        return .count(all.count, flagged: flagged, unchecked: unchecked)
    }
}

extension AlertWords {
    static func remotes(lsof out: String) -> Set<String> {
        Set(out.split(separator: "\n").compactMap { line in
            guard let r = line.range(of: "->"), let end = line[r.upperBound...].split(separator: " ").first, let colon = end.lastIndex(of: ":") else { return nil }
            let ip = end[..<colon].trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            return ip == "127.0.0.1" || ip == "::1" ? nil : ip
        })
    }

    /// The script's project first, then the folders around it, never the home
    /// folder itself or anything outside it.
    static func scriptFolders(_ script: String?, isProject: (String) -> Bool = { FileManager.default.fileExists(atPath: $0 + "/.git") }) -> [String] {
        guard let script, script.hasPrefix("/") else { return [] }
        var out: [String] = [], cur = (script as NSString).deletingLastPathComponent
        while cur.hasPrefix(NSHomeDirectory() + "/"), out.count < 10 { out.append(cur); cur = (cur as NSString).deletingLastPathComponent }
        return Array(out[(out.firstIndex(where: isProject) ?? 0)...].prefix(3))
    }

    static func webQuery(_ i: Incident) -> String {
        let c = i.context, name = c["name"] ?? c["process"] ?? c["app"] ?? AlertText.make(AlertGroup(id: "", incidents: [i])).title
        let q = switch i.templateKey {
        case "security.unexpectedListener", "security.devServerExposed": "\(name) mac listening port \(c["port"] ?? "")"
        case "security.suspectProcess", "security.impersonation": "\(name) mac app \(c["signer"] ?? "")"
        case "security.connFlagged", "network.connNewCountry": "\(name) mac app network connections"
        case "event.crash": "\(name) mac crash \(c["rawReason"] ?? "")"
        default: "\(name) macOS"
        }
        return q.trimmingCharacters(in: .whitespaces)
    }
}

// MARK: - Parts only this page needs

/// The shared button, plus the red one for stopping a harmful app.
private struct AlertButtonStyle: ButtonStyle {
    let look: AlertButton.Look
    func makeBody(configuration c: Configuration) -> some View {
        if look == .danger {
            c.label.font(.system(size: 12.5, weight: .medium)).lineLimit(1).fixedSize().foregroundStyle(.white).padding(.horizontal, 13).frame(height: 28)
                .background(PK.hex(0xc22f26), in: Capsule(style: .circular)).opacity(c.isPressed ? 0.7 : 1).contentShape(Rectangle())
        } else { PKButtonStyle(kind: look == .main ? .main : .plain).makeBody(configuration: c) }
    }
}

/// A value that may use all the room its label leaves, not just half the row.
private struct AlertValue: Layout {
    var limit: CGFloat
    static func room(beside name: String, in width: CGFloat) -> CGFloat {
        let label = (name as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13)]).width
        return max(width / 2 - 20, width - 42 - ceil(label))
    }
    func sizeThatFits(proposal p: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let s = subviews[0].sizeThatFits(.unspecified); return CGSize(width: min(s.width, max(0, limit)), height: s.height)
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) { subviews[0].place(at: b.origin, proposal: ProposedViewSize(b.size)) }
}

/// Buttons in a row that wrap when the page is narrow.
private struct AlertFlow: Layout {
    var spacing: CGFloat
    private func place(_ width: CGFloat, _ subviews: Subviews) -> (points: [CGPoint], size: CGSize) {
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0, points: [CGPoint] = []
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width { x = 0; y += line + spacing; line = 0 }
            points.append(CGPoint(x: x, y: y)); x += s.width + spacing; line = max(line, s.height); widest = max(widest, x - spacing)
        }
        return (points, CGSize(width: widest, height: y + line))
    }
    func sizeThatFits(proposal p: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { place(p.width ?? .infinity, subviews).size }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, p) in zip(subviews, place(b.width, subviews).points) { v.place(at: CGPoint(x: b.minX + p.x, y: b.minY + p.y), proposal: .unspecified) }
    }
}
