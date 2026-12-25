import AIModel
import AppKit
import SwiftUI

/// One part of an app: its web pages, its graphics, a tool it started.
struct TopPart: Equatable, Sendable, Identifiable {
    enum Kind: Hashable, Sendable { case pages, windows, itself, graphics, tool(String), rest }
    var kind: Kind, count: Int, cpu: Double, memory: UInt64
    var id: Kind { kind }
    var title: String { switch kind { case .pages: "Web pages"; case .windows: "Windows"; case .itself: "The app itself"; case .graphics: "Graphics"; case .tool(let n): n; case .rest: "Everything else" } }
    var note: String { kind == .itself && count == 1 ? "" : "\(count.formatted()) \(count == 1 ? "process" : "processes")" }

    /// Every program of an app in a few parts people have words for.
    static func group(_ procs: [FamilyProc], bundle: String?, browser: Bool) -> [TopPart] {
        var sums: [Kind: TopPart] = [:]
        for p in procs {
            let k: Kind = switch p.role {
            case .renderer: browser ? .pages : .windows
            case .gpu: .graphics
            case nil where p.depth == 0: .itself
            case nil where bundle.map({ !p.path.hasPrefix($0) }) ?? true: .tool(AppID.of(path: p.path, process: p.name).name)
            default: .rest
            }
            var s = sums[k] ?? TopPart(kind: k, count: 0, cpu: 0, memory: 0); s.count += 1; s.cpu += p.cpu; s.memory += p.memBytes; sums[k] = s
        }
        // Three tools have room; the others are counted together.
        let tools = sums.values.filter { if case .tool = $0.kind { true } else { false } }.sorted { ($0.cpu.rounded(), $0.memory, $1.title) > ($1.cpu.rounded(), $1.memory, $0.title) }
        for t in tools.dropFirst(3) { sums[t.kind] = nil; var r = sums[.rest] ?? TopPart(kind: .rest, count: 0, cpu: 0, memory: 0); r.count += t.count; r.cpu += t.cpu; r.memory += t.memory; sums[.rest] = r }
        return sums.values.sorted { a, b in (a.kind == .rest ? 0 : 1, a.cpu, a.memory) > (b.kind == .rest ? 0 : 1, b.cpu, b.memory) }
    }

    /// The same order as last time, so no row moves away from the pointer.
    static func settle(_ new: [TopPart], after old: [TopPart]) -> [TopPart] {
        let by = Dictionary(uniqueKeysWithValues: new.map { ($0.kind, $0) }), kept = old.compactMap { by[$0.kind] }, fresh = new.filter { n in !old.contains { $0.kind == n.kind } }
        let all = kept + fresh; return all.filter { $0.kind != .rest } + all.filter { $0.kind == .rest }
    }

    /// "Made by Google LLC. Open since 8:41 AM."
    static func about(_ trust: TrustInfo?, system: Bool, window: Bool, since: Date?, now: Date, calendar c: Calendar = .current) -> String {
        let maker: String? = switch trust?.label {
        case .apple: system ? "Part of macOS." : "Made by Apple."
        case .developerID(let who): "Made by \(ProcessText.company(who))\(who.hasSuffix(".") || ProcessText.company(who).hasSuffix(".") ? "" : ".")"
        case .macAppStore: "From the App Store."
        case .adhoc, .unsigned: "No known developer."
        case .unknown, nil: nil
        }
        let when = since.map { d in "\(window ? "Open" : "Running") since \(c.isDate(d, inSameDayAs: now) ? d.formatted(date: .omitted, time: .shortened) : d.formatted(.dateTime.month(.wide).day()))." }
        return [maker, when].compactMap { $0 }.joined(separator: " ")
    }
}

/// Reads one app's parts every two seconds, only while they are shown.
@MainActor final class TopPartsModel: ObservableObject {
    @Published private(set) var parts: [TopPart] = []
    @Published private(set) var about = ""
    private var roles: [Int: HelperRole?] = [:], app = ""

    func follow(_ start: AppUse, now current: @escaping () -> AppUse?) async {
        if app != start.id { app = start.id; parts = []; about = ""; roles = [:] }
        #if DEBUG
        if let f = TopSamples.parts(start.id) { parts = f.parts; about = f.about; return }
        #endif
        let first = start.asProcInfo, bundle = LaunchAttribution.outermostAppName(first.path) == nil ? nil : first.path.range(of: ".app/").map { String(first.path[..<$0.upperBound]) }
        let running = NSRunningApplication(processIdentifier: pid_t(first.pid)), browser = running?.bundleIdentifier.map { BrowserTabs.kind(forBundleID: $0) != nil } ?? false || AlertWords.isBrowser(start.name)
        let window = running?.activationPolicy == .regular, system = first.isAppleSystem && !window
        about = TopPart.about(nil, system: system, window: window, since: Self.started(first.pid), now: Date())
        Task { [weak self] in
            let trust = await Task.detached(priority: .userInitiated) { ProcessTrust.evaluate(path: first.path) }.value
            guard let self, app == start.id else { return }; about = TopPart.about(trust, system: system, window: window, since: Self.started(first.pid), now: Date())
        }
        while !Task.isCancelled {
            guard let use = current() else { return }
            let known = roles, read = await Task.detached(priority: .userInitiated) { () -> (procs: [FamilyProc], roles: [Int: HelperRole?])? in
                guard let f = InspectorSampler.sampleFamilies(roots: use.roots) else { return nil }
                let new = f.filter { known[$0.pid] == nil }, commands = InspectorSampler.commands(pids: new.map(\.pid)); var roles = known
                for p in new { roles[p.pid] = .some(HelperRole.parse(command: commands[p.pid] ?? "", path: p.path)) }
                return (f.map { var p = $0; p.role = roles[p.pid] ?? nil; return p }, roles)
            }.value
            guard !Task.isCancelled, app == start.id else { return }
            if let read, !read.procs.isEmpty { roles = read.roles; let now = TopPart.settle(TopPart.group(read.procs, bundle: bundle, browser: browser), after: parts); if now != parts { parts = now } }
            try? await Task.sleep(for: .seconds(2))
        }
    }

    /// When a program was started. macOS tells this about every program.
    static func started(_ pid: Int) -> Date? {
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride, mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, Int32(pid)]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let t = info.kp_proc.p_un.__p_starttime; return t.tv_sec > 0 ? Date(timeIntervalSince1970: Double(t.tv_sec)) : nil
    }
}

/// One app's parts, under the rings.
struct TopPartsCard: View {
    let app: AppUse, color: Color; @ObservedObject var model: TopPartsModel
    let details: () -> Void, quit: (() -> Void)?, close: () -> Void

    var body: some View {
        let most = max(1, model.parts.map(\.cpu).max() ?? 1)
        PKCard {
            HStack(alignment: .top, spacing: 12) {
                TopIcon(app, color: color, size: 32)
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: app.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(PK.ink).accessibilityAddTraits(.isHeader)
                    Text(verbatim: model.about.isEmpty ? " " : model.about).font(.system(size: 12)).foregroundStyle(PK.ink2)
                    PKFlow(spacing: 8) {
                        Button("Open details", action: details).buttonStyle(.pkMain)
                        if let quit { Button("Quit…", action: quit).buttonStyle(.pk) }
                        Button("Close", action: close).buttonStyle(.pk)
                    }
                    .padding(.top, 9)
                }
            }
            .padding(EdgeInsets(top: 13, leading: 16, bottom: 12, trailing: 14))
            if model.parts.isEmpty { line { Text("Reading its parts").foregroundStyle(PK.ink2); Spacer() } }
            ForEach(model.parts) { p in
                line {
                    (Text(verbatim: p.title).fontWeight(.medium).foregroundStyle(PK.ink) + Text(verbatim: p.note.isEmpty ? "" : "   \(p.note)").font(.system(size: 12)).foregroundStyle(PK.ink3)).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                    PKMeter(fraction: p.cpu / most, warnAt: 2, color: color).frame(width: 90)
                    Text(Fmt.cpu(p.cpu)).monospacedDigit().foregroundStyle(PK.ink2).frame(width: 74, alignment: .trailing)
                    Text(TopWords.size(p.memory)).monospacedDigit().foregroundStyle(PK.ink2).frame(width: 74, alignment: .trailing)
                }
                .accessibilityElement(children: .ignore).accessibilityLabel("\(p.title)\(p.note.isEmpty ? "" : ", \(p.note)"), \(Fmt.cpu(p.cpu)) of one core, \(TopWords.size(p.memory))")
            }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("The parts of \(app.name)")
    }
    private func line<V: View>(@ViewBuilder _ v: () -> V) -> some View {
        HStack(spacing: 11, content: v).font(.system(size: 13)).padding(.horizontal, 16).padding(.vertical, 3).frame(minHeight: 40).overlay(alignment: .top) { PK.line.frame(height: 1) }
    }
}
