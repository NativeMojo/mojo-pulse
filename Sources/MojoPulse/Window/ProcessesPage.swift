import SwiftUI

/// What uses the most, everything running, and any hour of the past week.
struct ProcessesPage: View {
    let s: PulseServices
    @EnvironmentObject var router: PulseRouter
    /// Kept here so the list is still in place when the user comes back from one app.
    @StateObject private var model = ProcessViewerModel()

    var body: some View {
        Group {
            if let proc = router.inspect { InspectorPage(s: s, start: proc).id(proc.pid) } else {
                switch router.top.tab {
                case .top: TopNowPage(s: s, top: s.top, tabs: tabs)
                case .all: ProcessList(s: s, model: model, views: tabs)
                case .earlier: EarlierPage(s: s, top: s.top, tabs: tabs)
                }
            }
        }
        .onAppear { model.readsThreads = false; takeRequest() }
        .onChange(of: router.processFilter) { takeRequest() }
        .onChange(of: router.processTab) { takeRequest() }
        .onChange(of: router.byMemory) { takeRequest() }
        .onReceive(NotificationCenter.default.publisher(for: .pulseSetProcessFilter)) { note in
            if let tab = note.object as? ProcTab { router.processTab = tab } else { router.processFilter = note.object as? String }
            router.inspect = nil
        }
        .onChange(of: model.query) { _, q in
            // "Everything" has no tab of its own: it lasts as long as the filter that asked for it.
            if q.isEmpty, model.tab == .all { model.tab = .apps }
        }
    }

    private var tabs: PKBar<ProcessView> {
        PKBar("Views of Processes", [.init(id: .top, title: "Top now", icon: "gauge.with.needle", sub: "What uses the most"), .init(id: .all, title: "All apps", icon: "list.bullet", sub: "Everything running"), .init(id: .earlier, title: "Earlier", icon: "clock", sub: "Any hour")], selection: $router.top.tab)
    }

    /// What the page was opened for: one group, or a filter that searches everything
    /// so a background tool can't hide behind the Apps tab.
    private func takeRequest() {
        if router.processTab != nil || router.byMemory || router.processFilter != nil { router.top.tab = .all }
        if let tab = router.processTab { router.processTab = nil; model.query = ""; model.tab = tab == .all ? .apps : tab }
        if router.byMemory { router.byMemory = false; model.query = ""; model.tab = .apps; model.sortKey = .memory; model.ascending = false }
        if let f = router.processFilter { router.processFilter = nil; if !f.isEmpty { model.query = f; model.tab = .all } }
    }
}

/// Everything running, grouped by app. Clicking one opens it in detail.
struct ProcessList: View {
    let s: PulseServices
    @ObservedObject var model: ProcessViewerModel
    let views: PKBar<ProcessView>
    @EnvironmentObject var router: PulseRouter
    @State private var width: CGFloat = 900
    static let columns = [PKColumn("App", 34), PKColumn("CPU", 22, .trailing), PKColumn("Memory", 16, .trailing), PKColumn("Made by", 28)]

    var body: some View {
        let loading = model.rows.isEmpty && !model.readFailed
        PKPage("Processes", subtitle, tabs: views) {
            PKSearch(tool: "Filter", text: $model.query)
            tabs
        } content: {
            if loading {
                ProcessSkeleton()
                foot("Checking who made each app. This can take a few seconds after Pulse starts.")
            } else if model.rows.isEmpty {
                PKEmpty("exclamationmark.triangle", "Pulse could not read what is running", "macOS did not answer. Pulse tries again every few seconds.").fillsPKPage()
            } else {
                ProcessStats(system: s.system)
                table
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .kept("filter", $model.query).kept("tab", $model.tab)
        .task { while !Task.isCancelled { await model.refresh(); try? await Task.sleep(for: .seconds(4)) } }
    }

    private var subtitle: String {
        if model.rows.isEmpty { return model.readFailed ? "Not read" : "Reading running apps" }
        if model.readFailed { return "Could not refresh. These are the last numbers." }
        return ProcessText.count(apps: model.rows.reduce(0) { $0 + (model.category($1) == .app ? 1 : 0) }, processes: model.rows.count)
    }

    private var tabs: some View {
        PKSegmented([(ProcTab.apps, "Apps"), (.background, "Background"), (.system, "System"), (.unverified, "No developer")], selection: $model.tab)
    }

    @ViewBuilder private var table: some View {
        let shown = model.displayRows, most = max(shown.map(\.cpu).max() ?? 0, 1)
        if shown.isEmpty {
            let e = ProcessText.empty(query: model.query, tab: model.tab, allChecked: model.allChecked, total: model.rows.count)
            PKEmpty(e.icon, e.title, e.text)
        } else {
            PKCard {
                PKCells(Self.columns) { header("App", .name); header("CPU", .cpu); header("Memory", .memory); Text("Made by").font(.system(size: 12, weight: .semibold)).foregroundStyle(PK.ink2) }
                LazyVStack(spacing: 0) { ForEach(shown) { row($0, most: most, last: $0.id == shown.last?.id) } }
            }
            .accessibilityElement(children: .contain).accessibilityLabel("Running apps")
            foot(model.tab == .unverified && !model.allChecked ? "Still checking who made each app, so more may appear." : "CPU per app is a share of one core, the same as in Activity Monitor.")
        }
    }

    /// Clicking a heading sorts by it. The arrow shows only once that was used.
    private func header(_ title: String, _ key: ProcessViewerModel.SortKey) -> some View {
        let on = model.sortKey == key && !(key == .cpu && !model.ascending)
        return Button { model.toggleSort(key) } label: {
            HStack(spacing: 3) { Text(title); if on { PKIcon(model.ascending ? "chevron.up" : "chevron.down", size: 8) } }
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(PK.ink2).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel("Sort by \(title)").accessibilityAddTraits(model.sortKey == key ? .isSelected : [])
    }

    private func inspect(_ r: ProcDisplayRow) { router.open(.processes) { $0.inspect = r.row.asProcInfo } }

    private func row(_ r: ProcDisplayRow, most: Double, last: Bool) -> some View {
        let by = ProcessText.madeBy(r.row.trust), indent = CGFloat(min(r.depth, 8)) * 16, open = model.expandedPIDs.contains(r.id)
        return Button { inspect(r) } label: {
            PKCells(Self.columns, last: last) {
                Text(r.row.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle).padding(.leading, 20 + indent).frame(height: 19)
                HStack(spacing: 8) {
                    PKMeter(fraction: max(0.02, r.cpu / most), warnAt: 2, color: PK.down).frame(width: 60)
                    Text(Fmt.cpu(r.cpu)).frame(width: 42, alignment: .trailing)
                }
                Text(Fmt.bytes(r.memBytes)).foregroundStyle(PK.ink2).lineLimit(1)
                Text(by.text).foregroundStyle(by.known ? PK.ink2 : PK.ink3).lineLimit(1).truncationMode(.tail)
            }
        }
        .buttonStyle(PKRowButtonStyle())
        .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
        .accessibilityLabel("\(r.row.name), \(Fmt.cpu(r.cpu)) of one core, \(Fmt.bytes(r.memBytes)), made by: \(by.text)")
        .accessibilityAction { inspect(r) }
        .overlay(alignment: .leading) {
            if r.hasChildren {
                Button { model.toggleExpand(r.id) } label: { PKIcon(open ? "chevron.down" : "chevron.right", size: 10).foregroundStyle(PK.ink3).frame(width: 24, height: 30).contentShape(Rectangle()) }
                    .buttonStyle(.plain).padding(.leading, 5 + indent).accessibilityLabel("\(open ? "Hide" : "Show") the parts of \(r.row.name)")
            }
        }
    }

    private func foot(_ text: String) -> some View { Text(text).font(.system(size: 12)).foregroundStyle(PK.ink2) }
}

/// The numbers above the table. On their own, so their quick updates don't
/// lay out the whole list again.
private struct ProcessStats: View {
    @ObservedObject var system: SystemCollector
    var body: some View {
        #if DEBUG
        // Totals that go with the example apps.
        if PreviewFakes.processRead == .sample { PKStats([PKStat("9", "%", "CPU, all 18 cores"), PKStat("32.0", "of 64 GB", "Memory used"), PKStat("None", "", "Memory pressure")]) } else { live }
        #else
        live
        #endif
    }
    private var live: some View {
        let c = system.current
        return PKStats([
            system.hasRates ? PKStat("\(Int(c.cpuPercent.rounded()))", "%", "CPU, all \(ProcessInfo.processInfo.activeProcessorCount) cores") : PKStat("Reading", "", "CPU"),
            c.memoryTotalBytes > 0 ? PKStat(PerformanceText.memory(c.memoryUsedBytes).replacingOccurrences(of: " GB", with: ""), "of \(PerformanceText.memory(c.memoryTotalBytes))", "Memory used") : PKStat("Unknown", "", "Memory used"),
            c.memoryTotalBytes > 0 ? PKStat(ProcessText.pressure(c.memoryPressure), "", "Memory pressure") : PKStat("Unknown", "", "Memory pressure"),
        ])
    }
}

/// The table before the first reading is in.
private struct ProcessSkeleton: View {
    var body: some View {
        PKTable(ProcessList.columns) {
            let names: [CGFloat] = [120, 90, 150, 110, 80, 130, 100, 140]
            ForEach(names.indices, id: \.self) { i in
                PKCells(ProcessList.columns, last: i == names.count - 1) { bar(names[i]).frame(height: 19); bar(70); bar(54); bar(120) }
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("Loading apps")
    }
    private func bar(_ w: CGFloat) -> some View { Capsule().fill(PK.track).frame(width: w, height: 11) }
}

/// Words for the Processes page.
enum ProcessText {
    static func count(apps: Int, processes: Int) -> String {
        "\(apps.formatted()) \(apps == 1 ? "app" : "apps"), \(processes.formatted()) \(processes == 1 ? "process" : "processes")"
    }

    static func pressure(_ p: MemoryPressure) -> String { switch p { case .normal: "None"; case .warn: "Some"; case .critical: "High" } }

    /// Who signed it. "Unknown" is for a signature Pulse could not read or place,
    /// which is not the same as having none.
    static func madeBy(_ trust: TrustInfo?) -> (text: String, known: Bool) {
        switch trust?.label {
        case nil: return ("Checking", false)
        case .apple: return ("Apple", true)
        case .developerID(let who): return (company(who), true)
        case .macAppStore: return ("App Store", true)
        case .adhoc, .unsigned: return ("No known developer", false)
        case .unknown: return ("Unknown", false)
        }
    }

    /// "Google LLC (EQHXZ8M8AV)" → "Google LLC".
    static func company(_ signer: String) -> String { signer.range(of: " (", options: .backwards).map { String(signer[..<$0.lowerBound]) } ?? signer }

    static func empty(query: String, tab: ProcTab, allChecked: Bool, total: Int) -> (icon: String, title: String, text: String) {
        let q = query.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty {
            switch tab {
            case .all: return ("magnifyingglass", "Not running right now", "Nothing running matches “\(q)”. It may have quit.")
            case .apps: return ("magnifyingglass", "No app matches “\(q)”", "It may be under Background or System.")
            default: return ("magnifyingglass", "Nothing here matches “\(q)”", "Try another tab.")
            }
        }
        guard tab == .unverified else { return ("list.bullet", "Nothing here right now", "No running process belongs to this group.") }
        return allChecked ? ("checkmark.seal", "Everything has a known developer", "Pulse checked all \(total.formatted()) running processes.")
            : ("clock", "Still checking", "Pulse is checking who made each running process. None without a developer so far.")
    }
}
