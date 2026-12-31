import AIModel
import AppKit
import SwiftUI

struct AIActivityPage: View {
    let s: PulseServices
    @EnvironmentObject var router: PulseRouter
    @ObservedObject var ai: AIMonitor
    @StateObject private var asks = AIAsks()
    @State private var minute: Int?
    @State private var picked: AIPick?
    @State private var quitting: AIQuit?
    @State private var couldNotQuit: String?
    @State private var projects = ProjectNames()
    /// How far an open pop-up reaches below the map.
    @State private var below: CGFloat = 0

    init(s: PulseServices) {
        self.s = s; ai = s.ai
        #if DEBUG
        _picked = State(initialValue: AIPreview.pick); _minute = State(initialValue: AIPreview.back.map { FlowWatcher.minute(Date()) - $0 })
        #endif
    }

    var body: some View {
        Group {
            if let id = router.aiEngine, let e = ai.snapshot?.engines.first(where: { $0.id == id }), let snap = ai.snapshot { AIEnginePage(ai: ai, e: e, context: context(snap), signers: asks, act: act).id(id) }
            else { switch router.aiTab { case .live: live; case .today: today; case .access: access } }
        }
        .onAppear { ai.pageOpened() }.onDisappear { ai.pageClosed() }
        // An AI that is no longer on this Mac has no page to be on.
        .onChange(of: gone, initial: true) { _, gone in if gone { router.back() } }
        .confirmationDialog("Quit \(quitting?.name ?? "this program")?", isPresented: Binding { quitting != nil } set: { if !$0 { quitting = nil } }, presenting: quitting) { q in
            Button("Quit \(q.name)", role: .destructive) { if !q.quit() { couldNotQuit = q.name } }
            Button("Cancel", role: .cancel) {}
        } message: { q in Text("\(q.by) started it. Work it has not saved will be lost.") }
        .alert("Could not quit \(couldNotQuit ?? "it")", isPresented: Binding { couldNotQuit != nil } set: { if !$0 { couldNotQuit = nil } }) { Button("OK", role: .cancel) {} } message: { Text("It may have finished already, or it belongs to macOS or to another user.") }
        #if DEBUG
        .onChange(of: AIPreview.pick, initial: true) { _, p in if let p { picked = p } }
        .onChange(of: AIPreview.back, initial: true) { _, b in minute = b.map { FlowWatcher.minute(Date()) - $0 } }
        #endif
    }

    private var gone: Bool { router.aiEngine.map { id in ai.snapshot.map { !$0.engines.contains { $0.id == id } } ?? false } ?? false }

    // MARK: Pop-ups

    private func context(_ snap: Snapshot, folded: [String] = []) -> AIContext {
        let ports = AIPorts(security: s.security.current.unexpectedListeners, allowed: s.engine.allowedForGood()), lookups = s.settings.geoLookupEnabled && Secrets.hasGeoKey
        var c = AIContext(snap: snap, project: projects.name, records: ai.records, model: ai.localModel, oddities: ai.oddities)
        c.lastUsed = { id in ai.seen.first { $0.kind == .ai && $0.ai == id }?.last }
        c.lookup = { ip in lookups ? asks.lookups[ip] ?? .asking : .off }
        c.signer = { asks.signers[$0] }
        c.device = { ip in s.arp.current.devices.first { $0.ip == ip }?.label }
        c.network = s.wifi.current.ssid; c.allowedPorts = ports.allowed(snap.ports); c.portSignature = ports.signature
        c.folded = folded; c.cores = ProcessInfo.processInfo.activeProcessorCount
        #if DEBUG
        AIPreview.adjust(&c)
        #endif
        return c
    }

    private func act(_ a: AIDetail.Act) {
        switch a {
        case .openAI(let id): openAI(id, AIFocus())
        case .processes(let id, let group): openAI(id, AIFocus(tab: .processes, group: group))
        case .process(let id, let p): openAI(id, AIFocus(tab: .processes, process: p))
        case .connections(let id, let q): openAI(id, AIFocus(tab: .connections, query: q))
        case .finder(let path): NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        case .inspect(let id, let p):
            guard let x = ai.snapshot?.engines.first(where: { $0.id == id })?.list.first(where: { $0.id == p }) else { return }
            // Coming back shows that process in the list again.
            if router.aiEngine != nil { router.aiFocus = AIFocus(tab: .processes, process: p) }
            let info = ProcInfo(pid: Int(p.pid), name: x.name, path: x.path, cpuPercent: (x.cpu ?? 0) * 100, memoryBytes: x.memory)
            router.open(.processes) { $0.inspect = info }
        case .lookUp(let ip): router.open(.lookup) { $0.lookUp = ip }
        case .copy(let t): NSPasteboard.general.clearContents(); NSPasteboard.general.setString(t, forType: .string)
        case .openPorts: router.open(.ports)
        case .allow(let signature): s.engine.muteForever(signature: signature); picked = nil
        case .quit(let id, let p, let path): quitting = AIQuit(name: (path as NSString).lastPathComponent, by: Engine.named(id)?.name ?? id, pid: p.pid, start: p.start, path: path)
        case .quitOdd: if let o = ai.oddities.first { quitting = AIQuit(name: o.via ?? o.speaker, by: o.speaker, pid: o.pid, start: nil, path: o.path) }
        case .tryAgain: ai.tryAgain()
        case .askAgain(let ip): asks.ask(ip, again: true)
        case .settings: router.open(.settings)
        }
    }

    /// One AI in detail. On its own page already, only what it shows changes.
    private func openAI(_ id: String, _ focus: AIFocus) {
        if router.aiEngine == id { router.aiFocus = focus } else { router.open(.ai) { $0.aiFocus = focus; $0.aiEngine = id } }
    }

    private var tabs: some View {
        PKBar("AI activity views", [.init(id: AITab.live, title: "Live", icon: "pulse", sub: "What AI is doing now"), .init(id: .today, title: "Today", icon: "clock", sub: "What it has done today"),
                                    .init(id: .access, title: "Access", icon: "shield", sub: "What it is able to do")], selection: $router.aiTab)
    }

    // MARK: Header

    private func review(_ snap: Snapshot) -> Int {
        AIFacts.toReview(snap, oddities: ai.oddities, allowed: AIPorts(security: s.security.current.unexpectedListeners, allowed: s.engine.allowedForGood()).allowed(snap.ports))
    }

    /// The same on every tab, so the header stays put when you switch.
    private var art: HaloArt {
        guard let snap = ai.snapshot else { return .ai(running: false, blind: true, review: 0, harmful: false) }
        return .ai(running: snap.engines.contains(where: \.running), blind: snap.watchedSince == nil, review: review(snap), harmful: snap.lines.contains { $0.place.flagged })
    }

    // MARK: Live

    @ViewBuilder private var live: some View {
        if let snap = ai.snapshot {
            if snap.engines.isEmpty {
                PKPage("AI activity", "Watching for AI tools", art: art, tabs: tabs) { PKEmpty("flow", "No AI tools on this Mac", "When Claude, ChatGPT, Gemini, Grok or a local model shows up, you will see it here.") { Button("Check again") { ai.tryAgain() }.buttonStyle(.pk) } }
            } else { GeometryReader { g in map(snap, max(540, g.size.width)) } }
        } else {
            PKPage("AI activity", "Checking for the first time", art: art, flush: true, tabs: tabs) { GeometryReader { g in AIMapView(map: AIMapLayout(size: CGSize(width: max(540, g.size.width), height: AIStage.size.height)), mode: .looking, picked: .constant(nil)) { _ in EmptyView() }} }
        }
    }

    /// Laid out for the room there is, so it follows the window both ways.
    private func map(_ snap: Snapshot, _ width: CGFloat) -> some View {
        let blind = snap.watchedSince == nil, odd = ai.oddities.first, plain = context(snap), whole = ai.withKept(snap), hour = AIFacts.hourLabel(since: snap.watchedSince)
        let map = AIMapLayout.make(whole, oddities: ai.oddities, busy: ai.busy, model: ai.localModel?.name, modelMemory: ai.localModel.map { Fmt.bytes($0.memory) } ?? "", allowed: plain.allowedPorts, lastOnline: ai.lastOnline, minute: blind ? nil : minute, width: width), c = context(whole, folded: map.folded)
        let review = review(snap)
        let sub = blind ? "Connections are unknown right now" : review > 0 ? "\(review) \(review == 1 ? "thing" : "things") to review" : AIFacts.headline(snap.engines, busy: ai.busy.contains)
        return PKPage("AI activity", sub, art: art, flush: true, tabs: tabs) {
            ScrollView {
                VStack(spacing: 0) {
                    if blind {
                        PKBanner(.watch, "icloud.slash", "Pulse can’t read connections right now", "Processes are still being watched." + (lastGood.map { " The last good reading was at \($0.formatted(date: .omitted, time: .shortened))." } ?? "")) { Button("Try again") { ai.tryAgain() }.buttonStyle(.pk) }.padding(.horizontal, 22).padding(.vertical, 14)
                    } else if let odd {
                        PKBanner(.watch, "flow", AIFacts.title(odd), AIFacts.text(odd)) { Button("See details") { minute = nil; pick(.place(odd.place)) }.buttonStyle(.pkMain) }.padding(.horizontal, 22).padding(.vertical, 14)
                    }
                    AITotalsStrip(engines: snap.engines, system: s.system)
                    AIMapView(map: map, mode: blind ? .blind : .normal, minute: blind ? nil : minute, hour: hour.prefix(1).lowercased() + hour.dropFirst(), picked: Binding { picked } set: { pick($0) }, below: $below) { p in
                        if let d = c.detail(p) { AIPopup(detail: d, width: map.node(p)?.kind == .place || p == .morePlaces || p == .ports ? 344 : 340, close: { picked = nil }, act: act) }
                    }
                    // What glides on the map glides inside it: a warning that appears above
                    // moves the whole map at once, not over the cards.
                    .geometryGroup()
                    // A tall pop-up on a short map lies over what is below.
                    .zIndex(1)
                    VStack(spacing: 0) {
                    if !blind { AIRewindBar(lines: snap.lines, minute: $minute, hour: hour) }
                    VStack(spacing: 18) {
                        PKSection("AI on this Mac", note: "Click anything on the map to see more", beside: true) { table(snap, blind: blind, cores: c.cores, small: width < 720) }
                        if let odd { command(odd) }
                    }
                    .padding(.horizontal, 22).padding(.top, 16).padding(.bottom, 24)
                    }
                    .frame(minHeight: below, alignment: .top)
                }
            }
        }
        .onChange(of: snap.taken) { follow(map, c) }
        .task(id: picked) { asks.need(picked, c) }
    }

    /// Programs that did not fit on the map have no pop-up: they are in the list.
    private func pick(_ p: AIPick?) { switch p { case .rest(let id), .others(let id): act(.processes(id, nil)); default: picked = p; if let p { ai.looked(at: p) } } }

    /// An address can get a name while its details are open, and a program can end.
    private func follow(_ map: AIMapLayout, _ c: AIContext) {
        guard let p = picked, map.node(p) == nil else { return }
        if case .place(let n) = p { picked = c.snap.lines.first { $0.addresses.contains(n) || $0.place.name == n }.map { map.folded.contains($0.place.name) ? .morePlaces : .place($0.place.name) } } else { picked = nil }
    }

    private var lastGood: Date? { if case .failed(let d) = ai.feed { return d }; return nil }

    private func table(_ snap: Snapshot, blind: Bool, cores: Int, small: Bool) -> some View {
        // The smallest window has no room for the process count, which the map
        // shows too, or for the plan, which is on the AI's own page.
        let hour = AIFacts.hourLabel(since: snap.watchedSince), columns = small
            ? [PKColumn("AI", 21), PKColumn("Doing now", 28.5), PKColumn("CPU", 11, .trailing), PKColumn("Memory", 16, .trailing), PKColumn(hour, 23.5)]
            : [PKColumn("AI", 12), PKColumn("Doing now", 27), PKColumn("Processes", 10.5, .trailing), PKColumn("CPU", 7.5, .trailing), PKColumn("Memory", 9.5, .trailing), PKColumn(hour, 18.2), PKColumn("Plan used", 15.3)]
        return PKTable(columns) {
            ForEach(snap.engines) { e in
                let lines = snap.lines(of: e.id), b = lines.reduce(Bytes()) { $0 + $1.total }, busy = ai.busy.contains(e.id), plan = AIFacts.plan(e.id, ai.access?.limits[e.id]), local = Engine.named(e.id)?.localModels == true
                PKCells(columns, last: e.id == snap.engines.last?.id) {
                    HStack(spacing: 9) { AIStateDot(running: e.running, busy: busy); Button(e.name) { act(.openAI(e.id)) }.buttonStyle(.plain).fontWeight(.semibold).foregroundStyle(PK.blue).lineLimit(1).minimumScaleFactor(0.8) }
                    Text(AIFacts.doing(e, busy: busy, record: ai.records?[e.id], online: AIBusy.rate(lines, upTo: snap.upTo) > AIBusy.bytes, model: ai.localModel?.name, lastUsed: ai.seen.first { $0.kind == .ai && $0.ai == e.id }?.last, project: projects.name)).fontWeight(busy ? .semibold : .regular).lineLimit(2)
                    if !small { Text(e.running ? "\(e.processes)" : "None").foregroundStyle(PK.ink2) }
                    Text(e.running ? AIFacts.share(e.cpu, cores: cores) : "None").foregroundStyle(PK.ink2).lineLimit(1).minimumScaleFactor(0.7)
                    Text(e.running ? Fmt.bytes(e.memory) : "None").foregroundStyle(PK.ink2).lineLimit(1).minimumScaleFactor(0.8)
                    Text(!e.running && b.total == 0 ? "None" : blind ? "Unknown" : b.total == 0 ? (local ? "Stays on this Mac" : "None") : unbroken(b)).foregroundStyle(PK.ink2).lineLimit(2)
                    if small { EmptyView() } else if ai.access == nil { Text("Checking").foregroundStyle(PK.ink2) } else { AIPlanView(plan: plan) }
                }
            }
        }
    }

    /// "49 MB out, 40 MB in", which only breaks after the comma.
    private func unbroken(_ b: Bytes) -> String { AIFacts.amounts(b).split(separator: ", ").map { $0.replacingOccurrences(of: " ", with: "\u{a0}") }.joined(separator: ", ") }

    /// The command that started an odd program, when the AI's own record names it.
    @ViewBuilder private func command(_ o: AIOddity) -> some View {
        if let cmd = AIFacts.command(for: o, in: ai.records?[o.ai]) {
            PKSection("The command behind it") {
                PKCard {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(cmd.detail).font(.system(size: 12.5, design: .monospaced)).textSelection(.enabled).lineLimit(12)
                        Text("From \(o.speaker)’s own record on this Mac, \(cmd.time.formatted(date: .omitted, time: .shortened))").font(.system(size: 12)).foregroundStyle(PK.ink2)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 11)
                }
            }
        }
    }

    static func signed(_ t: TrustInfo) -> String {
        switch t.label { case .apple: "Apple"; case .developerID(let who): who; case .macAppStore: "The App Store"; case .adhoc, .unsigned: "No developer"; case .unknown: "Unknown" }
    }

    // MARK: Today

    private static var now: Date {
        #if DEBUG
        if Film.on { return NetSampleData.now }
        #endif
        return Date()
    }

    private var today: some View {
        let news = ai.newToday, on = ai.readsRecords
        return PKPage("AI activity", Date().formatted(.dateTime.weekday(.wide).day().month(.wide)), art: art, tabs: tabs) {
            if on, let r = ai.records {
                let start = Calendar.current.startOfDay(for: Date()), places = Set(ai.seen.filter { $0.kind == .place && $0.last >= start }.map(\.name)).count, new = news.filter { $0.kind == .place }.count
                PKStats([PKStat(r.values.reduce(0) { $0 + $1.commands }.formatted(), "", "Commands run"), PKStat(r.values.reduce(0) { $0 + $1.filesRead.count }.formatted(), "", "Files read"), PKStat(r.values.reduce(0) { $0 + $1.filesChanged.count }.formatted(), "", "Files edited"), PKStat("\(places)", "", new > 0 ? "Places used, \(new) new" : "Places used")])
            } else if on { Text("Reading today’s record").foregroundStyle(PK.ink2) } else { AIRecordsOffer(ai: ai) }
            PKSection("When each AI was working", note: news.isEmpty ? "" : "Amber marks something new") { lanes(news) }
            PKSection("New today") {
                PKCard {
                    if news.isEmpty { PKRow(ai.isLearning ? "Pulse is learning what is normal here. New things show up after the first day." : "Nothing new today", "", last: true) }
                    ForEach(Array(news.prefix(12).enumerated()), id: \.offset) { i, n in newRow(n, last: i == news.count - 1) }
                    if news.count > 12 { PKRow("\(news.count - 12) more", "", last: true) }
                }
            }
            if on, let r = ai.records { PKSection("Folders AI worked in") { folders(r) } }
            MyMaestroLine(ais: ai.snapshot?.engines.count ?? 0)
        }
    }

    @ViewBuilder private func newRow(_ n: AISeen, last: Bool) -> some View {
        let who = AIFacts.speaker(n.ai), at = n.first.formatted(date: .omitted, time: .shortened)
        switch n.kind {
        case .tool:
            let screen = AIFacts.controlsScreen(n.name)
            PKRow("\(who) added a tool, \(n.name)", sub: screen ? "\(at). It can see and control the screen" : at, last: last, lead: { PKTile("key", n.allowed ? .neutral : .watch) }) {
                if !n.allowed { Button("Allow") { s.engine.muteForever(signature: AIDetector.signature(tool: n.name, ai: n.ai)) }.buttonStyle(.pk) }
                Button("See access") { router.aiTab = .access }.buttonStyle(.pk)
            }
        case .place: PKRow("\(Engine.named(n.ai)?.name ?? n.ai) reached a new place, \(n.name)", at, sub: n.detail.isEmpty ? "" : "Through \(n.detail)", last: last) { PKTile("globe") }
        case .ai: PKRow("\(Engine.named(n.ai)?.name ?? n.ai) used for the first time", at, last: last) { PKTile("flow") }
        }
    }

    private func lanes(_ news: [AISeen]) -> some View {
        let engines = ai.snapshot?.engines.filter { Engine.named($0.id)?.runsOthers != true } ?? []
        let slots = engines.map { e in ai.records?[e.id].flatMap { $0.slots.isEmpty ? nil : $0.slots } ?? ai.trafficSlots[e.id] ?? [] }
        let c = Calendar.current.dateComponents([.hour, .minute], from: Self.now), h = AIFacts.hours(slots, now: Double(c.hour!) + Double(c.minute!) / 60), length = Double(h.upperBound - h.lowerBound)
        let step = max(1, Int((length / 7).rounded(.up))), marks = Array(stride(from: h.lowerBound, through: h.upperBound, by: step))
        func x(_ v: Double, _ w: CGFloat) -> CGFloat { CGFloat((v - Double(h.lowerBound)) / length) * w }
        return PKCard {
            VStack(spacing: 0) {
                ForEach(Array(engines.enumerated()), id: \.element.id) { i, e in
                    let runs = AIFacts.runs(slots[i])
                    HStack(spacing: 12) {
                        Text(e.name).fontWeight(.semibold).lineLimit(1).frame(width: 76, alignment: .leading)
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 4).fill(PK.track)
                                ForEach(runs.indices, id: \.self) { r in RoundedRectangle(cornerRadius: 3).fill(PK.blue).frame(width: max(3, x(runs[r].upperBound, g.size.width) - x(runs[r].lowerBound, g.size.width))).offset(x: x(runs[r].lowerBound, g.size.width)) }
                                ForEach(Array(news.filter { $0.ai == e.id }.enumerated()), id: \.offset) { _, n in
                                    let d = Calendar.current.dateComponents([.hour, .minute], from: n.first)
                                    RoundedRectangle(cornerRadius: 2).fill(PK.amber).frame(width: 3, height: 14).scaleEffect(y: 22 / 14).offset(x: x(Double(d.hour!) + Double(d.minute!) / 60, g.size.width))
                                }
                            }
                            .frame(height: 14)
                        }
                        .frame(height: 14)
                    }
                    .frame(height: 30).accessibilityElement(children: .ignore)
                    .accessibilityLabel(runs.isEmpty ? "\(e.name), no work seen today" : "\(e.name), working from \(clock(runs.first!.lowerBound)) to \(clock(runs.last!.upperBound)), with \(runs.count) \(runs.count == 1 ? "stretch" : "stretches")")
                }
                HStack(spacing: 12) {
                    Color.clear.frame(width: 76, height: 1)
                    GeometryReader { g in ForEach(marks, id: \.self) { m in Text(AIFacts.hourName(m)).fixedSize().frame(width: 60, alignment: m == h.lowerBound ? .leading : m == h.upperBound ? .trailing : .center).offset(x: x(Double(m), g.size.width) - (m == h.lowerBound ? 0 : m == h.upperBound ? 60 : 30)) } }.frame(height: 16)
                }
                .font(.system(size: 11.5)).foregroundStyle(PK.ink3).accessibilityHidden(true)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
    }
    private func clock(_ h: Double) -> String { let m = Int((h * 60).rounded()); return "\((m / 60 + 11) % 12 + 1):\(String(format: "%02d", m % 60)) \(m / 60 % 24 < 12 ? "AM" : "PM")" }

    private func folders(_ r: [String: AIRecord]) -> some View {
        struct Row { var who: Set<String> = [], commands = 0, edited: Set<String> = [] }
        var rows: [String: Row] = [:]
        for (id, x) in r {
            for (f, n) in x.byFolder { let k = projects.name(f); rows[k, default: Row()].commands += n; rows[k]!.who.insert(AIFacts.speaker(id, commandLine: false)) }
            for (f, e) in x.changedByFolder { let k = projects.name(f); rows[k, default: Row()].edited.formUnion(e); rows[k]!.who.insert(AIFacts.speaker(id, commandLine: false)) }
        }
        let list = rows.sorted { ($0.value.commands, $1.key) > ($1.value.commands, $0.key) }, shown = Array(list.prefix(12))
        let columns = [PKColumn("Folder", 32), PKColumn("Worked on by", 28), PKColumn("Commands", 18, .trailing), PKColumn("Files edited", 20, .trailing)]
        return PKTable(columns) {
            if shown.isEmpty { PKRow("No commands or edits recorded today", "", last: true) }
            ForEach(shown, id: \.key) { k, v in
                PKCells(columns, last: k == shown.last?.key && list.count == shown.count) { Text(k).fontWeight(.semibold).lineLimit(1).truncationMode(.middle); Text(v.who.sorted().joined(separator: ", ")).lineLimit(1); Text(v.commands.formatted()).foregroundStyle(PK.ink2); Text(v.edited.count.formatted()).foregroundStyle(PK.ink2) }
            }
            if list.count > shown.count { PKRow("\(list.count - shown.count) more folders", "\(list.dropFirst(12).reduce(0) { $0 + $1.value.commands }.formatted()) commands", last: true) }
        }
    }

    // MARK: Access

    private var access: some View {
        PKPage("AI activity", "What each AI is able to do", art: art, tabs: tabs) {
            if let a = ai.access {
                PKSection("Tools AI can use", note: "Pulse tells you when one of these changes") { tools(a) }
                PKColumns(minWidth: 380) {
                    VStack(spacing: 18) {
                        PKSection("Running commands") { approvals(a) }
                        PKSection("Where sign-ins are kept", note: "Checked, never read") { signIns(a) }
                    }
                    PKSection("Found on this Mac") { found }
                }
            } else { Text("Checking what each AI can do").foregroundStyle(PK.ink2) }
        }
    }

    private func tools(_ a: Access) -> some View {
        let groups = Dictionary(grouping: a.tools, by: \.name).sorted { ($0.value.contains { AIFacts.controlsScreen($0.name) } ? 0 : 1, $0.key.lowercased()) < ($1.value.contains { AIFacts.controlsScreen($0.name) } ? 0 : 1, $1.key.lowercased()) }
        let columns = [PKColumn("Tool", 24), PKColumn("Used by", 18), PKColumn("Where it runs", 24), PKColumn("Added", 14), PKColumn("", 20)]
        return PKTable(columns) {
            if groups.isEmpty { PKRow("No tools added to any AI", "", last: true) }
            ForEach(groups, id: \.key) { name, uses in
                let seen = ai.seen.filter { $0.kind == .tool && $0.name == name }, first = seen.map(\.first).min(), before = first.flatMap { f in ai.watchingSince.map { f.timeIntervalSince($0) < AIFacts.learning } } ?? true, ok = seen.contains(where: \.allowed)
                PKCells(columns, last: name == groups.last?.key) {
                    Text(name).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                    Text(Set(uses.map { AIFacts.speaker($0.usedBy) }).sorted().joined(separator: ", ")).lineLimit(1)
                    Text(uses.contains(where: \.online) ? "Online" : "A program on this Mac").foregroundStyle(PK.ink2)
                    Text(before ? "Before Pulse" : AIFacts.day(first!)).foregroundStyle(PK.ink2).lineLimit(1)
                    if ok { PKPill("Allowed", .ok) } else if AIFacts.controlsScreen(name) { PKPill("Controls the screen", .watch) } else if before { PKPill("Allowed", .ok) } else { PKPill("New", .watch) }
                }
            }
        }
    }

    private func approvals(_ a: Access) -> some View {
        let list = (ai.snapshot?.engines ?? []).filter { ["claude", "chatgpt", "gemini", "grok"].contains($0.id) }
        return PKCard {
            ForEach(list) { e in
                let x = ai.readsRecords ? AIFacts.approval(sessions: ai.records?[e.id]?.sessions ?? [], project: projects.name) : AIFacts.Approval(label: "Not checked", note: "Turn on commands and files in Today", careful: nil)
                PKRow(AIFacts.speaker(e.id), sub: x.label == "Unknown" && (e.id == "claude" || e.id == "chatgpt") ? "No session today" : x.note, last: e.id == list.last?.id) { PKPill(x.label, x.careful == true ? .ok : x.careful == false ? .watch : .neutral) }
            }
        }
    }

    /// "App 2.4 and command line", "App, 3 models"
    private func installedDetail(_ e: AIState) -> String? {
        let known = Engine.named(e.id); guard known?.runsOthers != true else { return nil }
        let version = known?.appPath().flatMap { NSDictionary(contentsOfFile: $0 + "/Contents/Info.plist")?["CFBundleShortVersionString"] as? String }
        if e.id == "ollama" {
            let root = NSHomeDirectory() + "/.ollama/models/manifests", n = FileManager.default.enumerator(atPath: root)?.reduce(0) { n, f in var dir: ObjCBool = false; return FileManager.default.fileExists(atPath: "\(root)/\(f)", isDirectory: &dir) && !dir.boolValue ? n + 1 : n } ?? 0
            return (e.app ? "App, " : "Command line, ") + (n == 1 ? "1 model" : "\(n) models")
        }
        return version.map { AIFacts.surface(e).replacingOccurrences(of: "App", with: "App \($0)") }
    }

    private func signIns(_ a: Access) -> some View {
        let list = (ai.snapshot?.engines ?? []).filter { ["claude", "chatgpt", "gemini", "grok"].contains($0.id) }
        return PKCard {
            ForEach(list) { e in
                let v = a.signIns[e.id]
                PKRow(AIFacts.speaker(e.id), last: e.id == list.last?.id) {
                    if v == "file, others can read" { PKPill("File others can open", .watch) } else { Text(v == "keychain" ? "Keychain" : v != nil ? "File only you can open" : "Not found") }
                }
            }
        }
    }

    private var found: some View {
        let details = Dictionary(uniqueKeysWithValues: (ai.snapshot?.engines ?? []).compactMap { e in installedDetail(e).map { (e.id, $0) } })
        return PKCard {
            ForEach(ai.snapshot?.engines ?? []) { e in PKRow(e.name, details[e.id] ?? AIFacts.surface(e)) }
            PKRow("AI websites in your browser", sub: ai.readsBrowserTabs ? (ai.browserDenied ? "Allow it in System Settings, Privacy & Security, Automation" : "From the names of open tabs") : "Needs permission to read tab names", last: true) {
                if ai.readsBrowserTabs { Text(ai.browserDenied ? "Not allowed" : ai.browserSites.map { $0.isEmpty ? "None open" : $0.joined(separator: ", ") } ?? "Checking").lineLimit(2) } else { Button("Turn on") { ai.turnOnBrowserTabs() }.buttonStyle(.pk) }
            }
        }
    }
}

enum AITab: Hashable { case live, today, access }

/// What to show on one AI's own page, and what to open there.
struct AIFocus: Equatable {
    enum Tab: Hashable { case overview, processes, connections }
    var tab = Tab.overview, group: String?, process: ProcID?, query = ""
}

/// A program the person asked to quit.
struct AIQuit: Identifiable {
    var name: String, by: String, pid: pid_t, start: UInt64?, path: String
    var id: pid_t { pid }
    /// Only if it is still that program: the number may have been given to another.
    func quit() -> Bool {
        guard pid > 1, !path.isEmpty, start.map({ ProcessTable.isRunning(ProcID(pid: pid, start: $0), path: path) }) ?? (ProcessTable.path(pid) == path) else { return false }
        return kill(pid, SIGTERM) == 0
    }
}

/// Which ports the person said may stay open, matched to the port alerts.
struct AIPorts {
    let security: [ListenerItem], allowed: Set<String>
    private func signatures(_ port: Int) -> [String] {
        security.filter { $0.port == port }.flatMap { ["security:listeners:\(djb2(ToolIdentity.listenerKey(process: $0.process, path: $0.path, command: $0.command, scriptPath: $0.scriptPath)))", "security:listener:\($0.process):\($0.port)"] }
    }
    func signature(_ port: Int) -> String? { signatures(port).first }
    func allowed(_ ports: [AIModel.OpenPort]) -> Set<Int> { Set(ports.filter { !$0.thisMacOnly && signatures($0.port).contains(where: allowed.contains) }.map(\.port)) }
}

/// Answers the pop-ups wait for: who runs an address and who signed a program.
@MainActor final class AIAsks: ObservableObject {
    @Published private(set) var lookups: [String: AIContext.Lookup] = [:]
    @Published private(set) var signers: [String: String] = [:]
    private var signing: Set<String> = []

    /// Asks only about what is open. An address is only sent when lookups are on.
    func need(_ pick: AIPick?, _ c: AIContext) {
        guard case .place(let n) = pick else { return }
        if let o = c.oddities.first(where: { $0.place == n }) { sign(o.path) }
        guard let l = c.snap.lines.first(where: { $0.place.name == n }), l.place.sure == .unknown, let ip = c.addresses([l]).first?.ip ?? l.addresses.first, c.lookup(ip) == .asking else { return }
        ask(ip)
    }
    func ask(_ ip: String, again: Bool = false) {
        guard !PageDrawing.on, again || lookups[ip] == nil else { return }
        lookups[ip] = .asking
        Task {
            switch await GeoIPClient.shared.result(for: ip, userInitiated: again, purpose: .page) {
            // Nothing being known about an address is an answer too.
            case .success, .failure(.notPublic), .failure(.notFound): lookups[ip] = .answered
            case .failure: lookups[ip] = .failed
            }
        }
    }
    func sign(_ path: String) {
        guard path.hasPrefix("/"), signers[path] == nil, signing.insert(path).inserted else { return }
        Task { signers[path] = AIActivityPage.signed(await Task.detached(operation: { ProcessTrust.evaluate(path: path) }).value) }
    }
}

/// Works out which project a folder is in, once per folder.
final class ProjectNames {
    private var known: [String: String] = [:]
    static func guarded(_ path: String, home: String = NSHomeDirectory()) -> Bool { ["/Desktop", "/Documents", "/Downloads", "/Library/Mobile Documents"].contains { path == home + $0 || path.hasPrefix(home + $0 + "/") } || path.hasPrefix("/Volumes/") }
    func name(_ folder: String) -> String {
        if let n = known[folder] { return n }
        var worktree: String?
        let n = AIFacts.project(folder) { path in
            let git = path + "/.git"; guard FileManager.default.fileExists(atPath: git) else { return false }
            // Opening a file in these folders would make macOS ask the person for permission.
            if !Self.guarded(path), let text = try? String(contentsOfFile: git, encoding: .utf8), let real = AIFacts.project(gitFile: text) { worktree = real }
            return true
        }
        known[folder] = worktree ?? n; return worktree ?? n
    }
}


/// Busy is a full dot with a light around it, quiet an open one.
struct AIStateDot: View {
    let running: Bool, busy: Bool
    var body: some View {
        Group { if busy { Circle().fill(PK.green).background(Circle().fill(PK.green.opacity(0.28)).padding(-3)) } else if running { Circle().strokeBorder(PK.green, lineWidth: 2) } else { Circle().fill(PK.ink3.opacity(0.5)) } }
            .frame(width: 8, height: 8).accessibilityHidden(true)
    }
}

struct AIPlanView: View {
    let plan: AIFacts.Plan
    var body: some View {
        VStack(alignment: .leading, spacing: 4) { Text(plan.text).foregroundStyle(plan.used == nil ? PK.ink2 : PK.ink).lineLimit(3); if let u = plan.used { PKMeter(fraction: u) } }
    }
}

struct AIRecordsOffer: View {
    @ObservedObject var ai: AIMonitor
    var body: some View {
        PKBanner(.neutral, "terminal", "See commands and files too", "Claude and Codex keep their own record on this Mac. Pulse can count commands and list files from it. Nothing is sent anywhere.") { Button("Turn on") { ai.readsRecords = true }.buttonStyle(.pkMain) }
    }
}
