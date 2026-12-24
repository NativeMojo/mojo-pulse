import AIModel
import SwiftUI

/// One AI in detail: what it does, everything it runs, and everywhere it connects.
struct AIEnginePage: View {
    @ObservedObject var ai: AIMonitor
    let e: AIState, context: AIContext
    @ObservedObject var signers: AIAsks
    let act: (AIDetail.Act) -> Void
    @EnvironmentObject var router: PulseRouter
    @State private var search = ""
    @State private var byProgram = true
    @State private var openNow = false
    /// Groups that are open, and those showing every process in them.
    @State private var opened: Set<String> = []
    @State private var whole: Set<String> = []
    @State private var picked: ProcID?
    @State private var bottom: CGFloat = 0
    @State private var popup = CGSize.zero
    @State private var pageWidth: CGFloat = 902

    private var lines: [Line] { context.snap.lines(of: e.id) }
    private var blind: Bool { context.snap.watchedSince == nil }
    private var span: String { AIFacts.hourLabel(since: context.snap.watchedSince).lowercased() }
    private var during: String { AIFacts.during(since: context.snap.watchedSince) }
    private var small: Bool { pageWidth < 720 }
    private var tab: AIFocus.Tab { router.aiFocus.tab }

    var body: some View {
        ScrollViewReader { scroll in
            PKPage(e.name, subtitle, tabs: tabs) {
                switch tab { case .overview: overview; case .processes: processes; case .connections: connections }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { pageWidth = $0 }
            .onAppear { focus(scroll) }
        }
        .onExitCommand { picked = nil }
        .task(id: picked) { if let p = picked, let x = e.list.first(where: { $0.id == p }) { signers.sign(x.path) } }
    }

    private var tabs: some View {
        let n = AIConnectionList.make(e, context).rows.count
        return PKBar(e.name, [
            .init(id: AIFocus.Tab.overview, title: "Overview", icon: "pulse", sub: "What it is doing now"),
            .init(id: .processes, title: "Processes", icon: "list.bullet", sub: e.running ? "\(e.processes) running" : "Not running"),
            .init(id: .connections, title: "Connections", icon: "globe", sub: blind ? "Unknown right now" : n == 0 ? "No addresses" : n == 1 ? "1 address" : "\(n) addresses"),
        ], selection: Binding { tab } set: { t in search = ""; picked = nil; router.aiFocus = AIFocus(tab: t) })
    }

    private var subtitle: String {
        switch tab {
        case .overview:
            let n = AIFacts.active(ai.records?[e.id]).count
            return !e.running ? "\(AIFacts.surface(e)), not running" : ai.records?[e.id] == nil ? AIFacts.surface(e) : "\(AIFacts.surface(e)), \(n) \(n == 1 ? "session" : "sessions")"
        case .processes:
            let kinds = AIProcessList.make(e, lines: [], working: { _ in nil }).groups.count
            return e.running ? "\(e.processes) \(e.processes == 1 ? "process" : "processes"), \(kinds) \(kinds == 1 ? "kind" : "kinds") of program" : "Not running"
        case .connections: return blind ? "Connections are unknown right now" : AIConnectionList.subtitle(AIConnectionList.make(e, context).rows)
        }
    }

    /// Shows what this page was opened for.
    private func focus(_ scroll: ScrollViewProxy) {
        let f = router.aiFocus; if f.tab == .connections { search = f.query }
        #if DEBUG
        if let q = AIPreview.search { search = q }
        #endif
        guard f.tab == .processes else { return }
        var group = f.group
        if let p = f.process, let g = AIProcessList.make(e, lines: [], working: { _ in nil }).groups.first(where: { $0.rows.contains { $0.id == p } }) { group = g.id; if g.rows.firstIndex(where: { $0.id == p })! >= Self.few { whole.insert(g.id) }; picked = p }
        guard let group else { return }
        opened.insert(group); Task { try? await Task.sleep(for: .milliseconds(60)); scroll.scrollTo(group, anchor: UnitPoint(x: 0.5, y: 0.25)) }
    }

    // MARK: Overview

    @ViewBuilder private var overview: some View {
        let b = AIContext.sum(lines), r = ai.records?[e.id], sessions = AIFacts.active(r)
        let mem = Fmt.bytes(e.memory).split(separator: " ").map(String.init), up = AIFacts.size(b.tx).split(separator: " ").map(String.init), down = AIFacts.size(b.rx).split(separator: " ").map(String.init), share = AIFacts.share(e.cpu, cores: context.cores)
        PKStats([PKStat("\(e.processes)", "", "Processes"), PKStat(e.running ? share.replacingOccurrences(of: "%", with: "") : "0", e.running && e.cpu == nil ? "" : "%", "Of your CPU"), PKStat(mem[0], mem[1], "Memory")] + (blind ? [PKStat("Unknown", "", "Sent and received")] : [PKStat(up[0], up[1], "Sent, \(span)"), PKStat(down[0], down[1], "Received, \(span)")]))
        if !ai.readsRecords, e.id == "claude" || e.id == "chatgpt" { AIRecordsOffer(ai: ai) }
        if !sessions.isEmpty { PKSection("Working now") { table(sessions) } }
        PKColumns(minWidth: 380) {
            VStack(spacing: 18) {
                if let r, !r.recent.isEmpty { PKSection("Latest commands and files", note: "From \(e.name)’s own record") { PKCard { let l = Array(r.recent.prefix(8)); ForEach(Array(l.enumerated()), id: \.offset) { i, a in action(a, last: i == l.count - 1) } } } }
                PKSection("Programs it started", note: e.running ? "See all \(e.processes)" : "", link: { act(.processes(e.id, nil)) }) {
                    let p = Array(e.programs.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(6))
                    PKCard { if p.isEmpty { PKRow("None running", "", last: true) }; ForEach(p, id: \.key) { k, n in PKRow(k, "\(n) running", last: k == p.last?.key) } }
                }
            }
            VStack(spacing: 18) {
                let n = Set(lines.flatMap(\.addresses)).count
                PKSection("Connected to", note: n == 0 ? "" : n == 1 ? "See the address" : "See all \(n) addresses", link: { act(.connections(e.id, "")) }) {
                    let l = Array(lines.prefix(6))
                    PKCard { if blind || l.isEmpty { PKRow(blind ? "Unknown right now" : "Nothing \(during)", "", last: true) }; ForEach(l) { x in PKRow(x.via.map { "\(x.place.name), through \($0)" } ?? x.place.name, AIFacts.amounts(x.total), last: x.id == l.last?.id) } }
                }
                PKSection("Plan") { PKCard { VStack(alignment: .leading, spacing: 13) { plans }.padding(.horizontal, 14).padding(.vertical, 12) } }
                ports
            }
        }
    }

    private var ports: some View {
        PKSection("Open ports") {
            let p = Array(Set(context.snap.ports.filter { $0.engine == e.id })).sorted { ($0.thisMacOnly ? 1 : 0, $0.port) < ($1.thisMacOnly ? 1 : 0, $1.port) }, shown = Array(p.prefix(8))
            PKCard {
                if p.isEmpty { PKRow(blind ? "Unknown right now" : "None", "", last: true) }
                ForEach(shown, id: \.self) { x in PKRow("Port \(String(x.port)), \(x.program)", last: x == shown.last && p.count == shown.count) { if x.thisMacOnly { Text("This Mac only") } else { PKPill("Open to your network", .watch) } } }
                if p.count > shown.count { PKRow("\(p.count - shown.count) more", "This Mac only", last: true) }
            }
        }
    }

    @ViewBuilder private var plans: some View {
        if let l = ai.access?.limits[e.id], !l.isEmpty, l.allSatisfy({ Date().timeIntervalSince($0.asOf) < 3600 }) {
            ForEach(l, id: \.name) { x in
                let n = x.name.lowercased(), name = n.contains("week") ? "Weekly limit" : n.contains("5") ? "5-hour limit" : "Plan limit"
                let reset = x.resets.map { Calendar.current.isDateInToday($0) ? ". Resets at \($0.formatted(date: .omitted, time: .shortened))" : ". Resets \($0.formatted(.dateTime.weekday(.wide)))" } ?? ""
                AIPlanView(plan: .init(text: "\(name), \(Int(x.usedPercent.rounded()))% used\(reset)", used: x.usedPercent / 100))
            }
        } else { AIPlanView(plan: ai.access == nil ? .init(text: "Checking", used: nil) : AIFacts.plan(e.id, ai.access?.limits[e.id])) }
    }

    private func table(_ sessions: [Session]) -> some View {
        let columns = [PKColumn("Working in", 26), PKColumn("Model", 18), PKColumn("Commands", 28), PKColumn("Running for", 16, .trailing)], shown = Array(sessions.prefix(10))
        return PKTable(columns) {
            ForEach(Array(shown.enumerated()), id: \.offset) { i, x in
                let a = AIFacts.approval(AccessReader.verdict(x.approval))
                PKCells(columns, last: i == shown.count - 1) { Text(context.project(x.folder)).fontWeight(.semibold).lineLimit(1).truncationMode(.middle); Text(AIFacts.model(x.model)).lineLimit(1); PKPill(a.label, a.careful == true ? .ok : a.careful == false ? .watch : .neutral); Text(AIFacts.span(Date().timeIntervalSince(x.started))).foregroundStyle(PK.ink2) }
            }
        }
    }

    private func action(_ a: Action, last: Bool) -> some View {
        let file = (a.detail as NSString).lastPathComponent, first = AIFacts.gist(a.detail)
        return HStack(spacing: 10) {
            PKIcon(a.kind == "command" ? "terminal" : a.kind == "web" ? "globe" : "doc", size: 14).foregroundStyle(PK.ink2)
            VStack(alignment: .leading, spacing: 1) { Text(a.kind == "command" ? first : a.kind == "web" ? "Searched the web" : a.kind == "read" ? "Read \(file)" : "Changed \(file)").fontWeight(.semibold).lineLimit(1).truncationMode(.tail); Text(context.project(a.folder)).font(.system(size: 12)).foregroundStyle(PK.ink2).lineLimit(1) }.frame(maxWidth: .infinity, alignment: .leading)
            Text(a.time.formatted(date: .omitted, time: .shortened)).foregroundStyle(PK.ink2).monospacedDigit().fixedSize()
        }
        .padding(.horizontal, 14).padding(.vertical, 8).overlay(alignment: .bottom) { if !last { Rectangle().fill(PK.line).frame(height: 1) } }
    }

    // MARK: Every process

    /// How many of a group show before "Show 23 more".
    private static let few = 4
    /// The smallest window gives more of its room to the numbers.
    private var columns: [PKColumn] {
        zip(["Process", "Working in", "Running for", "CPU", "Memory", AIFacts.hourLabel(since: context.snap.watchedSince)], small ? [26, 19.5, 16.5, 9.5, 13.5, 15] : [27, 22, 17, 10.5, 12, 12]).enumerated().map { i, c in PKColumn(c.0, c.1, i > 2 ? .trailing : .leading) }
    }

    private func bar<C: View>(_ prompt: String, _ right: String, @ViewBuilder _ choice: () -> C) -> some View {
        HStack(spacing: 10) { PKSearch(prompt, text: $search, width: small ? 190 : 260); choice(); Spacer(minLength: 0); Text(right).font(.system(size: 12.5)).foregroundStyle(PK.ink2).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8) }
    }

    @ViewBuilder private var processes: some View {
        let list = AIProcessList.make(e, lines: lines, query: search, working: context.working)
        if !e.running {
            PKCard { PKRow("\(e.name) is not running", "", last: true) }
        } else {
            bar("Name, folder or number", list.groups.isEmpty ? "" : "\(AIFacts.share(e.cpu, cores: context.cores)) of your CPU, \(Fmt.bytes(e.memory)) memory") { PKSegmented([(true, "By program"), (false, "One list")], selection: $byProgram) }
            if list.groups.isEmpty {
                nothing("\(e.name) is running \(e.processes) \(e.processes == 1 ? "process" : "processes"). None has that name, folder or number.")
            } else {
                PKTable(columns) {
                    LazyVStack(spacing: 0) {
                        if byProgram { ForEach(list.groups) { g in group(g, last: g.id == list.groups.last?.id).id(g.id) } }
                        else { let rows = list.rows; ForEach(rows) { r in row(r, last: r.id == rows.last?.id, inside: false) } }
                    }
                }
                .overlayPreferenceValue(AIRowFrame.self) { a in GeometryReader { g in if let a, let p = picked { details(p, g[a], g.size) } } }
                .frame(minHeight: picked == nil ? 0 : bottom, alignment: .top).coordinateSpace(.named("list"))
                Text("CPU per process is a share of one core, the same as on Processes.").font(.system(size: 12)).foregroundStyle(PK.ink2).padding(.horizontal, 3)
            }
        }
    }

    private func nothing(_ text: String) -> some View {
        VStack(spacing: 6) {
            Text("Nothing matches “\(search)”").font(.system(size: 17, weight: .semibold)); Text(text).foregroundStyle(PK.ink2)
            Button("Clear search") { search = "" }.buttonStyle(.pk).padding(.top, 8)
        }
        .multilineTextAlignment(.center).frame(maxWidth: .infinity, minHeight: 380)
    }

    @ViewBuilder private func group(_ g: AIProcessList.Group, last: Bool) -> some View {
        // A search opens what it finds.
        let open = opened.contains(g.id) || !search.isEmpty, all = whole.contains(g.id) || !search.isEmpty || g.rows.count <= Self.few + 1, shown = all ? g.rows : Array(g.rows.prefix(Self.few))
        VStack(spacing: 0) {
            Button { if !opened.insert(g.id).inserted { opened.remove(g.id); picked = nil } } label: {
                PKCells(columns, last: last && !open) {
                    HStack(spacing: 8) { PKIcon(open ? "chevron.down" : "chevron.right", size: 9).foregroundStyle(PK.ink3).frame(width: 11); Text(g.id).fontWeight(.semibold).lineLimit(1).truncationMode(.middle); Text("\(g.rows.count)").foregroundStyle(PK.ink2).fixedSize() }.frame(height: 20)
                    Text(g.folders).foregroundStyle(PK.ink2).lineLimit(1).truncationMode(.middle)
                    Text("")
                    Text(AIFacts.ofOneCore(g.cpu)).foregroundStyle(PK.ink2).lineLimit(1).minimumScaleFactor(0.7)
                    Text(Fmt.bytes(g.memory)).foregroundStyle(PK.ink2).lineLimit(1)
                    Text(blind ? "Unknown" : AIFacts.amount(g.traffic)).foregroundStyle(PK.ink2).lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .buttonStyle(PKRowButtonStyle()).accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
            .accessibilityLabel("\(g.id), \(g.rows.count) running, \(AIFacts.ofOneCore(g.cpu)) of one core, \(Fmt.bytes(g.memory))").accessibilityValue(open ? "Open" : "Closed")
            .accessibilityAction { if !opened.insert(g.id).inserted { opened.remove(g.id) } }
            if open {
                ForEach(shown) { r in row(r, last: last && all && r.id == shown.last?.id, inside: true) }
                if !all {
                    Button { whole.insert(g.id) } label: { Text("Show \(g.rows.count - shown.count) more").foregroundStyle(PK.blue).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 31).padding(.vertical, 9.5).background(PK.track.opacity(0.27)).overlay(alignment: .bottom) { if !last { Rectangle().fill(PK.line).frame(height: 1) } } }.buttonStyle(PKRowButtonStyle())
                }
            }
        }
    }

    private func row(_ r: AIProcessList.Row, last: Bool, inside: Bool) -> some View {
        let on = picked == r.id, time = AIFacts.brief(context.now.timeIntervalSince(r.started))
        return Button { popup = .zero; picked = on ? nil : r.id } label: {
            PKCells(columns, last: last) {
                HStack(spacing: 4) { Text(r.name).lineLimit(1).truncationMode(.middle); Text(verbatim: "\(r.id.pid)").foregroundStyle(PK.ink2).fixedSize() }.padding(.leading, inside ? 19 : 0)
                Text(r.folder ?? "").lineLimit(1).truncationMode(.middle)
                Text(time).foregroundStyle(PK.ink2).lineLimit(1).minimumScaleFactor(0.8)
                Text(AIFacts.ofOneCore(r.cpu)).lineLimit(1).minimumScaleFactor(0.7)
                Text(Fmt.bytes(r.memory)).lineLimit(1)
                Text(blind ? "Unknown" : AIFacts.amount(r.traffic)).foregroundStyle(PK.ink2).lineLimit(1).minimumScaleFactor(0.8)
            }
            .background { if on { PK.soft.overlay(Rectangle().strokeBorder(PK.glow)) } else if inside { PK.track.opacity(0.27) } }
        }
        .buttonStyle(PKRowButtonStyle())
        .anchorPreference(key: AIRowFrame.self, value: .bounds) { on ? $0 : nil }
        .accessibilityElement(children: .ignore).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityLabel("\(r.name), process \(r.id.pid), \(r.folder ?? ""), running for \(time), \(AIFacts.ofOneCore(r.cpu)) of one core, \(Fmt.bytes(r.memory))").accessibilityHint("Shows details")
        .accessibilityAction { picked = on ? nil : r.id }
    }

    /// Below its row, or above when there is no room left in the list.
    @ViewBuilder private func details(_ p: ProcID, _ row: CGRect, _ list: CGSize) -> some View {
        if let d = context.process(e.id, p) {
            let w: CGFloat = 360, x = max(8, list.width - w - 24), above = row.maxY + 10 + popup.height > list.height && row.minY - 10 - popup.height >= 0, y = above ? row.minY - 10 - popup.height : row.maxY + 10
            AIPopup(detail: d, width: w, close: { picked = nil }, act: act).environment(\.aiPopupSpot, AIPopupSpot(origin: .zero, arrow: above ? .bottom : .top, at: 66))
                .onGeometryChange(for: CGSize.self) { $0.size } action: { popup = $0; bottom = above ? 0 : row.maxY + 14 + $0.height }
                .fixedSize().offset(x: x, y: y).opacity(popup == .zero ? 0 : 1)
        }
    }

    // MARK: Every address

    private var places: [PKColumn] {
        small ? [PKColumn("Where", 22.5), PKColumn("Address", 24.5), PKColumn("Used by", 13), PKColumn("Sent", 11.5, .trailing), PKColumn("Received", 13, .trailing), PKColumn("Last used", 15.5, .trailing)]
            : [PKColumn("Where", 18), PKColumn("Address", 19), PKColumn("Used by", 16.5), PKColumn("Country", 15), PKColumn("Sent", 10, .trailing), PKColumn("Received", 10.5, .trailing), PKColumn("Last used", 11.5, .trailing)]
    }

    @ViewBuilder private var connections: some View {
        let list = AIConnectionList.make(e, context, query: search, openOnly: openNow)
        bar("Place, address or program", blind || list.rows.isEmpty ? "" : AIFacts.amounts(list.total)) { PKSegmented([(false, "Past hour"), (true, "Open now")], selection: $openNow) }
        if list.rows.isEmpty, !search.isEmpty, !blind {
            let n = AIConnectionList.make(e, context).rows.count
            nothing("\(e.name) used \(n) \(n == 1 ? "address" : "addresses") \(during). None has that place, address or program.")
        } else {
            PKTable(places) {
                if list.rows.isEmpty { PKRow(blind ? "Unknown right now. Pulse will try again in 1 minute." : openNow ? "Nothing is connected right now" : "Nothing \(during)", "", last: true) }
                LazyVStack(spacing: 0) {
                    ForEach(list.rows) { r in
                        let a = r.address, country = a.place.country ?? (a.place.name == "Your network" ? "On your network" : "Unknown")
                        PKCells(places, last: r.id == list.rows.last?.id) {
                            HStack(spacing: 8) { PKDot(a.place.flagged ? PK.amber : r.now ? PK.green : PK.ink3.opacity(0.5)); VStack(alignment: .leading, spacing: 0) { Text(verbatim: a.place.name == a.ip ? "Unknown" : a.place.name).fontWeight(.semibold).foregroundStyle(a.place.flagged ? PK.amberInk : PK.ink); if small, country != "Unknown" { Text(country).font(.system(size: 11.5)).foregroundStyle(PK.ink2) } }.lineLimit(1) }
                            Text(verbatim: a.ip).font(.system(size: 12, design: .monospaced)).lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(a.ip)
                            Text(r.users).lineLimit(2)
                            if !small { Text(country).foregroundStyle(PK.ink2).lineLimit(1).minimumScaleFactor(0.85) }
                            Text(AIFacts.amount(max(1, a.bytes.tx))).lineLimit(1).minimumScaleFactor(0.8); Text(AIFacts.amount(max(1, a.bytes.rx))).lineLimit(1).minimumScaleFactor(0.8)
                            Text(r.now ? "Now" : context.now.timeIntervalSince(a.last) < 60 ? "Just now" : "\(AIFacts.span(context.now.timeIntervalSince(a.last))) ago").foregroundStyle(PK.ink2).lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        if search.isEmpty { ports }
    }
}

/// Where the clicked row is, so its details can open beside it.
private struct AIRowFrame: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}
