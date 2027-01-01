import AppKit
import SwiftUI

/// What needs the user, most pressing first, on the left; one of them explained
/// on the right. The words live in `AlertText`, what the history says in
/// `AlertPast`.
struct AlertsPage: View {
    let s: PulseServices
    @EnvironmentObject var router: PulseRouter
    @ObservedObject private var engine: DetectorEngine
    @ObservedObject private var security: SecurityCollector
    @ObservedObject private var memory: AlertMemory
    @ObservedObject private var updater: Updater
    @State private var selected: String?

    /// The row of everything Pulse dealt with itself.
    static let quiet = "quiet"
    /// Pulse's own update. Its notification has the same name.
    nonisolated static let update = "pulse.update"

    init(s: PulseServices) { self.s = s; engine = s.engine; security = s.security; memory = s.engine.memory; updater = s.updater }

    private var groups: [AlertGroup] { AlertGroup.make(engine.activeIncidents) }
    private var stillChecking: Bool {
        #if DEBUG
        if AlertLook.waiting { return true }
        #endif
        return s.settings.securityMonitoringEnabled && !security.current.scanned
    }

    var body: some View {
        let groups = groups, kept = memory.failed ? [] : memory.kept(now: Date()), count = kept.reduce(0) { $0 + $1.events.count }, update = updater.card
        let waiting = groups.isEmpty && update == nil && stillChecking, open = open(groups, update, count)
        PKPage("Alerts", waiting ? "Checking" : groups.isEmpty && waits(update) ? "Nothing needs you now" : AlertGroup.summary(groups), flush: true, tools: {
            PKTool("Allowed items", "checkmark") { s.openIgnoredItems() }
            PKTool("Alert settings", "bell") { router.open(.settings) }
        }) {
            GeometryReader { g in
                HStack(spacing: 0) {
                    if waiting || !groups.isEmpty || count > 0 || update != nil {
                        list(groups, update, count, waiting, open).frame(width: g.size.width >= 760 ? 262 : 232)
                        Rectangle().fill(PK.line).frame(width: 1)
                    }
                    Group {
                        if waiting {
                            AlertCenter("clock", .neutral, "Checking this Mac", "Pulse is comparing what it sees with this Mac\u{2019}s history. This takes a few seconds.") {}
                        } else if open == Self.quiet {
                            AlertQuietView(s: s, memory: memory, sharing: s.sharing, kept: kept, count: count)
                        } else if open == Self.update, let update {
                            UpdateDetail(updater: updater, card: update)
                        } else if let group = groups.first(where: { $0.id == open }) {
                            AlertDetail(s: s, group: group, memory: memory, sharing: s.sharing).id(group.id)
                        } else { empty(count) }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
        }
        .kept("alert", $selected)
        .onChange(of: router.alert, initial: true) { _, signature in
            guard let signature else { return }
            if signature == Self.quiet || signature == Self.update { selected = signature } else if let g = groups.first(where: { $0.incidents.contains { $0.signature == signature } }) { selected = g.id }
            router.alert = nil
        }
        .onChange(of: groups.map(\.id)) { old, new in
            // The open alert ended or was dealt with: move to the one that took its place.
            // With nothing chosen the first of the list is open anyway.
            guard let was = selected, was != Self.quiet, was != Self.update, !new.contains(was) else { return }
            selected = new.isEmpty ? nil : new[min(old.firstIndex(of: was) ?? 0, new.count - 1)]
        }
    }

    private func waits(_ update: UpdateCard?) -> Bool { switch update { case nil, .done: false; default: true } }

    /// The row that is open: the chosen one while it is there, otherwise the first of the list.
    private func open(_ groups: [AlertGroup], _ update: UpdateCard?, _ count: Int) -> String? {
        if let selected, selected == Self.quiet ? count > 0 : selected == Self.update ? update != nil : groups.contains(where: { $0.id == selected }) { return selected }
        if waits(update), AlertGroup.pressing(groups) == 0 { return Self.update }
        return groups.first?.id ?? (update == nil ? nil : Self.update)
    }

    private func empty(_ count: Int) -> some View {
        AlertCenter("checkmark", .ok, "Nothing needs you", "Pulse is watching. It speaks up only when there is something for you to do."
                    + (s.settings.securityMonitoringEnabled ? "" : " Security monitoring is off, so startup items, open ports and unknown apps are not checked.")) {
            if count > 0 { Button("See what was kept quiet") { selected = Self.quiet }.buttonStyle(.pk) } else { Button("Open History") { router.open(.history) }.buttonStyle(.pk) }
        }
    }

    // MARK: The list

    private func list(_ groups: [AlertGroup], _ update: UpdateCard?, _ count: Int, _ waiting: Bool, _ open: String?) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 3) {
                if waiting {
                    heading(AlertGroup.Place.needs.title)
                    ForEach(0..<3, id: \.self) { _ in placeholder }
                }
                ForEach(AlertGroup.Place.allCases, id: \.self) { place in
                    let mine = groups.filter { $0.place == place }, updates = place == .time && waits(update)
                    if !mine.isEmpty || updates {
                        heading(place.title)
                        if updates, let update { updateRow(update, open) }
                        ForEach(mine) { g in
                            let text = AlertText.make(g)
                            row(g.id, g.icon, g.tone, text.row, text.sub, on: g.id == open).help(text.title)
                                .accessibilityLabel("\(g.isSerious ? "Serious. " : "")\(text.row), \(text.sub)")
                                .contextMenu { AlertMenu(engine: engine, incidents: g.incidents) }
                        }
                    }
                }
                let done = update != nil && !waits(update)
                if count > 0 || done { heading("Handled by Pulse") }
                if done, let update { updateRow(update, open) }
                if count > 0 { row(Self.quiet, "checkmark", .ok, AlertQuietRow.short(count), "Normal for this Mac", on: open == Self.quiet) }
            }
            .padding(EdgeInsets(top: 2, leading: 12, bottom: 12, trailing: 12))
        }
    }

    private func heading(_ t: String) -> some View {
        Text(t).font(.system(size: 12, weight: .semibold)).foregroundStyle(PK.ink2).padding(EdgeInsets(top: 10, leading: 11, bottom: 3, trailing: 11)).accessibilityAddTraits(.isHeader)
    }

    private var placeholder: some View {
        HStack(spacing: 11) {
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(PK.btn).frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 6) { Capsule().fill(PK.btn).frame(width: 130, height: 11); Capsule().fill(PK.btn).frame(width: 90, height: 9) }
        }
        .padding(.horizontal, 11).padding(.vertical, 9).accessibilityHidden(true)
    }

    private func updateRow(_ card: UpdateCard, _ open: String?) -> some View {
        let r = UpdateRow.make(card, found: updater.log.found)
        return row(Self.update, r.icon, .ok, r.title, r.sub, on: open == Self.update, look: r.look)
    }

    private func row(_ id: String, _ icon: String, _ tone: PKTone, _ title: String, _ sub: String, on: Bool, look: UpdateCardText.Look? = nil) -> some View {
        Button { selected = id } label: {
            HStack(spacing: 11) {
                UpdateTile(icon, look ?? .tone(tone), size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(PK.ink).lineLimit(2)
                    Text(sub).font(.system(size: 12)).foregroundStyle(PK.ink2).lineLimit(id == AlertGroup.startup ? 2 : 1)
                }
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 11).padding(.vertical, 9)
            .background { if on { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(PK.pair(0xe3edf3, 0x182332)).strokeBorder(PK.line) } }.contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - One alert

private struct AlertDetail: View {
    let s: PulseServices, group: AlertGroup
    @ObservedObject var memory: AlertMemory
    @ObservedObject var sharing: OtherMacs
    @EnvironmentObject var router: PulseRouter
    @State private var live: AlertLive?
    @State private var scene = AlertScene()
    @State private var now = Date()
    @State private var showAll = false
    @State private var factWidth: CGFloat = 0
    @State private var asking: Asking?
    @State private var quitFailed = false

    private enum Asking: Equatable { case program(String), app(String); var name: String { switch self { case .program(let n), .app(let n): n } } }

    private var context: [String: String] { group.context }
    private var path: String? { context["path"].flatMap { $0.hasPrefix("/") && !$0.contains("*") ? $0 : nil } }
    private var report: String? { context["report"].flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil } }
    private var name: String { context["project"] ?? context["name"] ?? context["process"] ?? AlertText.make(group).row }
    /// The app this is about, in the words of the rest of the alert.
    private var appName: String { let n = ShareCount.app(template: group.key, context: context)?.name ?? name; return MacPart.named(n)?.name ?? n }
    private var subject: String { AlertSubject.key(template: group.key, signature: group.lead.signature, context: context) }

    var body: some View {
        let text = AlertText.make(group, scene: scene, live: live, now: now), proof = AlertText.proof(group, scene: scene, live: live)
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                AlertHead(group.icon, group.tone, text.title, text.when)
                let first = AlertButton.first(for: group, scene: scene, live: live, hasReport: report != nil)
                AlertFirst(tone: group.isSerious ? .serious : text.isFine ? .ok : .watch, title: text.step, text: text.why, hasButtons: !first.isEmpty) {
                    ForEach(first) { button($0) }
                }
                if !proof.isEmpty { AlertProof(proof: proof) }
                facts
                if memory.failed {
                    PKCard {
                        PKRow("Pulse could not read this Mac\u{2019}s history", sub: "So it cannot say if this is normal here. Alerts still work, and you may see a few more than usual.", last: true) { PKTile("questionmark.circle") } trail: {
                            Button("Try again") { memory.reload() }.buttonStyle(.pk)
                        }
                    }
                } else if proof.isEmpty, let past = AlertPast.make(group, memory, scene: scene, now: now) { AlertPastCard(past: past, tone: group.tone) }
                if let (kind, id, macs) = sharing.known(group.lead) { ShareCard(kind: kind, app: appName, isPart: id.hasPrefix("apple:"), seen: macs, macs: sharing.saved.news?.macs) }
                // The proofs already say what a fake app does.
                if proof.isEmpty, group.key != "event.panic" { block("What is happening", text.what) }
                if let matters = text.matters { block("Does it matter?", matters) }
                ForEach(text.more) { block($0.title, $0.text) }
                if !text.then.isEmpty { AlertSteps(title: text.thenTitle, steps: text.then) }
                AlertFlow(spacing: 8) { ForEach(AlertButton.foot(for: group, scene: scene, live: live, wasAsked: memory.alwaysTell.contains(subject))) { button($0) } }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(EdgeInsets(top: 10, leading: 24, bottom: 26, trailing: 24))
        }
        .task {
            #if DEBUG
            if let fake = AlertLook.preview[group.id] { live = fake }
            if let fake = AlertLook.scene { scene = fake; return }
            #endif
            // Keeps "still running" and what is open true while the alert is open.
            while !Task.isCancelled {
                scene = AlertScene.now(s, for: group); now = Date()
                let found = await AlertLook.run(group); guard !Task.isCancelled else { return }
                live = found
                try? await Task.sleep(for: .seconds(8))
            }
        }
        .confirmationDialog("\(stops ? "Stop" : "Quit") \(asking?.name ?? "it")?", isPresented: Binding { asking != nil } set: { if !$0 { asking = nil } }, presenting: asking) { what in
            Button("\(stops ? "Stop" : "Quit") \(what.name)", role: .destructive) { switch what { case .program: quit(); case .app(let app): quit(app: app) } }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("Unsaved changes in it may be lost.") }
        .alert("Couldn't quit \(name)", isPresented: $quitFailed) { Button("OK", role: .cancel) {} } message: {
            Text("It likely belongs to another user or the system, which Pulse can't quit without elevated privileges.")
        }
    }

    /// A server is stopped, an app is quit.
    private var stops: Bool { group.key == "security.unexpectedListener" || group.key == "security.devServerExposed" }

    private func block(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(PK.ink).accessibilityAddTraits(.isHeader)
            Text(text).font(.system(size: 13)).foregroundStyle(PK.ink2).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 600, alignment: .leading)
        }
    }

    @ViewBuilder private var facts: some View {
        if group.id == AlertGroup.startup { StartupCard(engine: s.engine, incidents: StartupItems.order(group.incidents), now: now) } else { factList }
    }

    @ViewBuilder private var factList: some View {
        let all = AlertText.facts(group, live: live, now: now), shown = showAll || all.count <= 10 ? all : Array(all.prefix(8))
        if !all.isEmpty {
            PKCard {
                ForEach(shown.indices, id: \.self) { i in
                    let f = shown[i]
                    PKRow(f.name, last: i == shown.count - 1 && shown.count == all.count) {
                        AlertValue(limit: AlertValue.room(beside: f.name, in: factWidth)) { Text(f.value).lineLimit(1).truncationMode(.middle).textSelection(.enabled) }.help(f.full ?? f.value)
                    }
                    .contextMenu { Button("Copy") { AlertMenu.copy(f.full ?? f.value) } }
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
        case .quit: asking = .program(name)
        case .quitApp(let app): asking = .app(app)
        case .showProcess: showProcess()
        case .finder: if let path = group.id == AlertGroup.startup ? StartupItem(context).shown() : path { AlertMenu.reveal(path) }
        case .report: if let report { NSWorkspace.shared.open(URL(fileURLWithPath: report)) }
        case .quiet: memory.tell(subject, false); AlertDo.run(.dismiss, group, s.engine)
        case .processes: router.open(.processes)
        case .memory: router.open(.processes) { $0.byMemory = true }
        case .battery: router.open(.battery)
        case .disk: router.open(.disk)
        case .speedTest: router.open(.network) { $0.overview.tab = .test }
        case .ai: router.open(.ai) { $0.aiTab = group.key == "ai.newTool" ? .access : .live }
        case .around(let goal): router.open(goal.page) { $0.around = AroundWhere(goal) }
        case .app(let id): router.open(.appCheck) { $0.apps = AppWhere(app: id) }
        case .addOn(let id): router.open(.appCheck) { $0.apps = AppWhere(addOn: id) }
        case .flag(let id): if s.around.raise(id) { AlertDo.run(.dismiss, group, s.engine) }
        case .networkSafety: s.openNetworkSafety()
        case .allow, .dismiss, .remind, .tomorrow, .normal, .reports, .open, .ignoreMenu: AlertDo.run(act, group, s.engine)
        }
    }

    /// The program itself while it runs, otherwise the list filtered to it.
    private func showProcess() {
        let name = context["name"] ?? context["process"] ?? name, path = path
        guard let pid = live?.pid else {
            router.open(.processes) { $0.processFilter = path ?? name }
            return
        }
        let router = router
        Task {
            let info = await Task.detached { EventProcessInfo.fetch(pid: pid, name: name, fallbackPath: path) }.value
            router.open(.processes) { $0.inspect = info }
        }
    }

    private func quit() {
        guard let pid = live?.pid else { return }
        // The number may belong to another program by now.
        if let path, ProcessPath.resolve(pid: pid, fallback: "") != path { live?.pid = nil; live?.running = false; return }
        s.engine.did("quit \(name)", about: group.lead.signature)
        if let app = NSRunningApplication(processIdentifier: pid_t(pid)), app.terminate() { return }
        if kill(pid_t(pid), SIGTERM) != 0 { quitFailed = true } else { live?.pid = nil; live?.running = nil }
    }

    private func quit(app: String) { if !AlertDo.quit(app, about: group, s.engine) { quitFailed = true } }
}

/// What a button does when it needs nothing but the alert, for the page and the
/// menu alike.
@MainActor enum AlertDo {
    static func run(_ act: AlertAct, _ g: AlertGroup, _ engine: DetectorEngine) {
        switch act {
        case .allow: g.incidents.forEach { engine.recordFeedback(.mutedForever, for: $0) }
        case .dismiss: g.incidents.forEach { engine.recordFeedback(.dismissed, for: $0) }
        case .remind: g.incidents.forEach { engine.recordFeedback(.muted1h, for: $0) }
        case .tomorrow: g.incidents.forEach { engine.recordFeedback(.muted1d, for: $0) }
        case .normal(let app):
            engine.applyFeedback(.mutedForever, signature: LoadDetector.normal(app), evidenceAt: nil)
            g.incidents.forEach { engine.recordFeedback(.dismissed, for: $0) }
        case .quitApp(let app): _ = quit(app, about: g, engine)
        case .reports: NSWorkspace.shared.open(URL(fileURLWithPath: "/Library/Logs/DiagnosticReports", isDirectory: true))
        case .open(let url): NSWorkspace.shared.open(url)
        default: break
        }
    }

    /// The same as Quit in the app's own menu: it can still ask to save.
    static func quit(_ name: String, about g: AlertGroup, _ engine: DetectorEngine) -> Bool {
        guard let app = AlertScene.app(name) else { return false }
        engine.did("quit \(name)", about: g.lead.signature)
        return app.terminate()
    }
}

extension AlertScene {
    /// What is true right now, for one alert.
    @MainActor static func now(_ s: PulseServices, for g: AlertGroup) -> AlertScene {
        var x = AlertScene.now(s)
        let memory = s.engine.memory, key = AlertSubject.key(template: g.key, signature: g.lead.signature, context: g.context)
        x.isFirst = !memory.failed && memory.since.map { Date().timeIntervalSince($0) > 86400 } ?? false && Calendar.current.isDateInToday(g.lead.startedAt) && !memory.knows(key, besides: g.lead.id)
        return x
    }

    @MainActor static func now(_ s: PulseServices) -> AlertScene {
        #if DEBUG
        if let fake = AlertLook.scene { return fake }
        #endif
        var x = AlertScene(), booted = timeval(), size = MemoryLayout<timeval>.size
        let wifi = s.wifi.current
        x.network = wifi.ssid; x.onWiFi = wifi.hasWiFiLink
        x.isOpenWiFi = wifi.hasWiFiLink && wifi.security.isInsecure
        x.open = openApps()
        // Found again after every start, so the oldest time it was seen without a break counts.
        x.update = s.engine.memory.events("system:updates:pending").last.flatMap { $0.end == nil && $0.context["macos"] == "yes" ? $0.start : nil }
        if sysctlbyname("kern.boottime", &booted, &size, nil, 0) == 0, booted.tv_sec > 0 { x.uptime = Date().timeIntervalSince1970 - TimeInterval(booted.tv_sec) }
        x.reports = ((try? FileManager.default.contentsOfDirectory(atPath: "/Library/Logs/DiagnosticReports")) ?? []).count { $0.lowercased().contains("panic") && !$0.hasPrefix(".") }
        return x
    }

    private static func canQuit(_ a: NSRunningApplication) -> Bool { a.activationPolicy == .regular && a.bundleIdentifier != "com.apple.finder" && a.processIdentifier != getpid() }
    /// An app goes by the name macOS shows, or by the name of its file.
    private static func names(_ a: NSRunningApplication) -> [String] { [a.localizedName, a.bundleURL?.deletingPathExtension().lastPathComponent, a.executableURL?.lastPathComponent].compactMap { $0 } }
    static func openApps() -> Set<String> { Set(NSWorkspace.shared.runningApplications.filter(canQuit).flatMap(names)) }
    static func app(_ name: String) -> NSRunningApplication? { NSWorkspace.shared.runningApplications.first { canQuit($0) && names($0).contains(name) } }
}

// MARK: - The parts of an alert

struct AlertHead: View {
    let icon: String, tone: PKTone, title: String, sub: String
    init(_ icon: String, _ tone: PKTone, _ title: String, _ sub: String) { self.icon = icon; self.tone = tone; self.title = title; self.sub = sub }
    var body: some View {
        HStack(spacing: 12) {
            PKTile(icon, tone, size: 34)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.system(size: 18, weight: .bold)).tracking(-0.2).foregroundStyle(PK.ink).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                Text(sub).font(.system(size: 12.5)).foregroundStyle(PK.ink2).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The one thing to do first, tinted by how much it matters.
struct AlertFirst<Buttons: View>: View {
    let tone: PKTone, title: String, text: String, hasButtons: Bool
    /// Says something else than how much it matters.
    var says: String?
    @ViewBuilder var buttons: Buttons
    private var label: String { says ?? { switch tone { case .serious: "Do this now"; case .ok: "Most likely fine"; default: "Do this first" } }() }
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(.system(size: 12, weight: .bold)).foregroundStyle(tone.ink)
            Text(title).font(.system(size: 16, weight: .bold)).foregroundStyle(PK.ink).fixedSize(horizontal: false, vertical: true).padding(.top, 2).accessibilityAddTraits(.isHeader)
            Text(text).font(.system(size: 13)).foregroundStyle(PK.ink2).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 580, alignment: .leading).padding(.top, 3)
            if hasButtons { AlertFlow(spacing: 8) { buttons }.padding(.top, 12) }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(EdgeInsets(top: 13, leading: 16, bottom: 14, trailing: 16))
        .background(GeometryReader { g in
            let line = HaloSurface.line(120, in: g.size)
            shape.fill(LinearGradient(stops: [.init(color: tone.bg, location: 0), .init(color: tone.bg.opacity(0), location: 0.75)], startPoint: line.from, endPoint: line.to))
        })
        .background(shape.fill(PK.card))
        .overlay(GeometryReader { g in
            let line = HaloSurface.line(130, in: g.size)
            shape.strokeBorder(LinearGradient(stops: [.init(color: tone.fill.opacity(0.67), location: 0), .init(color: PK.line, location: 0.6)], startPoint: line.from, endPoint: line.to))
        }.allowsHitTesting(false))
        .accessibilityElement(children: .contain)
    }
}

private struct AlertProof: View {
    let proof: [AlertText.Block]
    var body: some View {
        PKCard {
            Text("Why Pulse is sure").font(.system(size: 13, weight: .semibold)).foregroundStyle(PK.ink).padding(EdgeInsets(top: 11, leading: 14, bottom: 9, trailing: 14)).accessibilityAddTraits(.isHeader)
            Rectangle().fill(PK.line).frame(height: 1)
            ForEach(proof) { p in PKRow(p.title, sub: p.text, last: p.id == proof.last?.id) { PKIcon("xmark", size: 12).foregroundStyle(PK.red).frame(width: 16) } trail: {} }
        }
    }
}

/// New startup items: one line each, which opens in place. A single one is open from the start.
private struct StartupCard: View {
    let engine: DetectorEngine, incidents: [Incident], now: Date
    @State private var opened: Set<String> = AlertLook.openedItems
    @State private var showAll = false

    var body: some View {
        let shown = showAll || incidents.count <= 10 ? incidents : Array(incidents.prefix(8))
        PKCard {
            if incidents.count == 1 {
                StartupFacts(facts: StartupItem(incidents[0].context).facts, size: 13).padding(EdgeInsets(top: 12, leading: 16, bottom: 13, trailing: 16))
            } else {
                ForEach(shown, id: \.signature) { i in row(i, last: i.signature == shown.last?.signature && shown.count == incidents.count) }
                if shown.count < incidents.count {
                    Button { showAll = true } label: { PKRow("\(incidents.count - shown.count) more", last: true) { Text("Show"); PKIcon("chevron.right", size: 9).foregroundStyle(PK.ink3) } }.buttonStyle(PKRowButtonStyle())
                }
            }
        }
    }

    private func row(_ i: Incident, last: Bool) -> some View {
        let item = StartupItem(i.context), open = opened.contains(i.signature), day = AlertWords.dayName(i.startedAt, now: now)
        return VStack(alignment: .leading, spacing: 0) {
            Button { if !opened.insert(i.signature).inserted { opened.remove(i.signature) } } label: {
                HStack(spacing: 10) {
                    PKIcon(open ? "chevron.down" : "chevron.right", size: 10).foregroundStyle(PK.ink2).frame(width: 12)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(PK.ink).lineLimit(1).truncationMode(.middle)
                        Text(item.sub).font(.system(size: 12)).foregroundStyle(item.isOdd ? PK.amberInk : PK.ink2).fixedSize(horizontal: false, vertical: true)
                    }
                    .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                    Text(day).font(.system(size: 12.5)).foregroundStyle(PK.ink2).fixedSize()
                }
                .padding(.horizontal, 14).padding(.vertical, 9)
            }
            .buttonStyle(PKRowButtonStyle()).accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
            .accessibilityLabel("\(item.name), \(item.sub) \(day)").accessibilityValue(open ? "Open" : "Closed").accessibilityAction { if !opened.insert(i.signature).inserted { opened.remove(i.signature) } }
            .contextMenu { AlertMenu(engine: engine, incidents: [i]) }
            if open {
                VStack(alignment: .leading, spacing: 11) {
                    StartupFacts(facts: item.facts, size: 12.5)
                    AlertFlow(spacing: 8) {
                        Button("Allow this one") { engine.recordFeedback(.mutedForever, for: i) }.buttonStyle(.pk).accessibilityLabel("Allow \(item.name)")
                        if let file = item.shown(exists: { _ in true }) { Button("Show the file") { AlertMenu.reveal(item.shown() ?? file) }.buttonStyle(.pk).accessibilityLabel("Show the file of \(item.name)") }
                    }
                }
                .padding(EdgeInsets(top: 0, leading: 36, bottom: 13, trailing: 14))
            }
        }
        .overlay(alignment: .bottom) { if !last { Rectangle().fill(PK.line).frame(height: 1) } }
    }
}

private struct StartupFacts: View {
    let facts: [StartupItem.Fact], size: CGFloat
    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 17, verticalSpacing: size > 12.5 ? 6 : 5) {
            ForEach(facts, id: \.name) { f in
                GridRow {
                    Text(f.name).foregroundStyle(PK.ink2).fixedSize()
                    (f.isCode ? Text(f.value).font(.system(size: size - 1, design: .monospaced)) : f.after.isEmpty ? Text(f.value) : Text("\(Text(f.value).fontWeight(.semibold))\(f.after)"))
                        .foregroundStyle(PK.ink).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .font(.system(size: size))
    }
}

private struct AlertPastCard: View {
    let past: AlertPast, tone: PKTone
    var body: some View {
        PKCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 7) {
                    PKIcon("clock", size: 13).foregroundStyle(PK.down)
                    Text("What this Mac\u{2019}s history says").font(.system(size: 13, weight: .semibold)).foregroundStyle(PK.ink).accessibilityAddTraits(.isHeader)
                }
                .padding(.bottom, 8)
                if let bars = past.bars { AlertStrip(bars: bars, color: tone == .neutral ? PK.amber : tone.fill) }
                if past.bars != nil, !past.facts.isEmpty { Rectangle().fill(PK.line).frame(height: 1).padding(.top, 11).padding(.bottom, 10) }
                AlertColumns {
                    ForEach(past.facts) { f in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(f.name).font(.system(size: 12)).foregroundStyle(PK.ink2)
                            Text(f.value).font(.system(size: 13, weight: .semibold)).foregroundStyle(PK.ink)
                        }
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
                    }
                }
            }
            .padding(EdgeInsets(top: 12, leading: 16, bottom: 13, trailing: 16))
        }
    }
}

/// The last 30 days, one mark each. A day it happened stands up.
private struct AlertStrip: View {
    let bars: [AlertPast.Bar], color: Color
    @State private var width: CGFloat = 0
    var body: some View {
        let cal = Calendar.current, now = Date(), n = AlertPast.days
        func day(_ back: Int) -> String { AlertWords.day(cal.date(byAdding: .day, value: -back, to: now) ?? now, now: now) }
        return VStack(spacing: 3) {
            Canvas { c, size in
                let step = size.width / CGFloat(n), at = Dictionary(uniqueKeysWithValues: bars.map { ($0.day, $0) }), narrow = size.width < 460
                for d in 0..<n {
                    let bar = at[d], h = bar.map { 14 + (size.height - 34) * $0.height } ?? 7
                    c.fill(Path(roundedRect: CGRect(x: CGFloat(d) * step + 2, y: size.height - h, width: step - 4, height: h), cornerRadius: 3, style: .continuous), with: .color(bar == nil ? PK.ink3.opacity(0.35) : color))
                }
                // The latest labels win when there is no room for all of them.
                var free = size.width + 8
                let first = bars.first { $0.label != nil }?.day
                for b in bars.reversed() {
                    guard let label = narrow && b.day != first ? b.short ?? b.label : b.label else { continue }
                    let text = c.resolve(Text(label).font(.system(size: 11, weight: .semibold)).foregroundStyle(PK.ink)), w = text.measure(in: size).width
                    let mid = (CGFloat(b.day) + 0.5) * step, x = min(max(0, mid - w / 2), size.width - w)
                    guard x + w + 6 <= free else { continue }
                    c.draw(text, at: CGPoint(x: x, y: size.height - 14 - (size.height - 34) * b.height - 4), anchor: .bottomLeading); free = x
                }
            }
            .frame(height: 70)
            HStack { Text(day(n - 1)); Spacer(); Text("Today") }.overlay { Text(day(n / 2)) }.font(.system(size: 11)).foregroundStyle(PK.ink2).padding(.horizontal, 2)
        }
        .accessibilityElement().accessibilityLabel("The last 30 days. It happened on " + AlertWords.list(bars.map { $0.day == n - 1 ? "today" : day(n - 1 - $0.day) }, limit: 30))
    }
}

private struct AlertSteps: View {
    let title: String, steps: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(PK.ink).accessibilityAddTraits(.isHeader)
            ForEach(steps.indices, id: \.self) { i in
                HStack(alignment: .top, spacing: 9) {
                    Text("\(i + 2)").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(PK.ink).frame(width: 19, height: 19).background(PK.btn, in: Circle())
                    Text(steps[i]).font(.system(size: 13)).foregroundStyle(PK.ink2).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).padding(.top, 1.5)
                }
                .frame(maxWidth: 600, alignment: .leading).accessibilityElement(children: .combine)
            }
        }
    }
}

/// The middle of the page when there is nothing to list.
struct AlertCenter<Actions: View>: View {
    let icon: String, tone: PKTone, title: String, text: String
    @ViewBuilder var actions: Actions
    init(_ icon: String, _ tone: PKTone, _ title: String, _ text: String, @ViewBuilder actions: () -> Actions) { self.icon = icon; self.tone = tone; self.title = title; self.text = text; self.actions = actions() }
    var body: some View {
        VStack(spacing: 4) {
            Group {
                // Blue while there is no answer yet.
                if tone == .neutral { RoundedRectangle(cornerRadius: 12.4, style: .continuous).fill(PK.down.opacity(0.18)).frame(width: 46, height: 46).overlay(PKIcon(icon, size: 22).foregroundStyle(PK.down)) } else { PKTile(icon, tone, size: 46) }
            }
            .padding(.bottom, 8)
            Text(title).font(.system(size: 19, weight: .bold)).tracking(-0.2).foregroundStyle(PK.ink).accessibilityAddTraits(.isHeader)
            Text(text).font(.system(size: 13)).foregroundStyle(PK.ink2).fixedSize(horizontal: false, vertical: true)
            actions.padding(.top, 10)
        }
        .multilineTextAlignment(.center).frame(maxWidth: 400).padding(.bottom, 60).padding(.horizontal, 24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Kept quiet

private struct AlertQuietView: View {
    let s: PulseServices
    @ObservedObject var memory: AlertMemory
    @ObservedObject var sharing: OtherMacs
    let kept: [AlertMemory.Kept], count: Int
    @EnvironmentObject var router: PulseRouter
    @State private var showAll = false
    var body: some View {
        let rows = (showAll || kept.count <= 10 ? kept : Array(kept.prefix(8))).map { AlertQuietRow.make($0, memory) }
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                AlertHead("checkmark", .ok, AlertQuietRow.title(count), "Pulse saw them, checked them, and did not interrupt you")
                PKCard {
                    ForEach(rows) { r in
                        PKRow(r.title, sub: r.text, last: r.id == rows.last?.id && rows.count == kept.count) { PKTile(r.icon) } trail: {
                            if r.others { ShareTag() }
                            Button(r.asked ? "Will alert you" : "Alert me") { memory.tell(r.id, !r.asked) }.buttonStyle(.pk)
                                .help(r.asked ? "Click to keep it quiet again" : "Tell me about this from now on").accessibilityLabel("\(r.asked ? "Will alert you" : "Alert me") about: \(r.title)")
                        }
                    }
                    if rows.count < kept.count {
                        Button { showAll = true } label: { PKRow("\(kept.count - rows.count) more", last: true) { Text("Show"); PKIcon("chevron.right", size: 9).foregroundStyle(PK.ink3) } }.buttonStyle(PKRowButtonStyle())
                    }
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("How Pulse decides").font(.system(size: 13, weight: .semibold)).foregroundStyle(PK.ink).accessibilityAddTraits(.isHeader)
                    Text(ShareText.decides(sharing.isOn))
                        .font(.system(size: 13)).foregroundStyle(PK.ink2).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 600, alignment: .leading)
                }
                if sharing.canOffer {
                    PKCard {
                        PKRow("Pulse can also learn from other Macs", sub: "Nothing is shared unless you turn it on.", last: true) { ShareTile() } trail: {
                            Button("See how it works") { router.question = .start }.buttonStyle(.pkMain)
                            Button("No thanks") { sharing.declined() }.buttonStyle(.pk)
                        }
                    }
                }
                Button("See all in History") { router.open(.history) }.buttonStyle(.pk)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(EdgeInsets(top: 10, leading: 24, bottom: 26, trailing: 24))
        }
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
            if let path = only.templateKey == "security.persistenceNew" ? StartupItem(only.context).shown(exists: { _ in true }) : only.context["path"], path.hasPrefix("/"), !path.contains("*") { Button("Reveal in Finder") { Self.reveal(path) } }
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
    /// Startup items that are open at the start, for the drawings.
    static var openedItems: Set<String> = []
    #if DEBUG
    static var preview: [String: AlertLive] = [:]
    static var scene: AlertScene?
    static var waiting = false
    #endif

    private static let programs: Set<String> = ["security.unexpectedListener", "security.devServerExposed", "security.impersonation", "security.suspectProcess", "security.unsignedApp", "security.connFlagged", "network.connNewCountry", "cpu.runaway"]

    static func run(_ g: AlertGroup) async -> AlertLive {
        let c = g.context, key = g.key
        guard programs.contains(key), let name = c["name"] ?? c["process"] else { return AlertLive() }
        let path = c["path"].flatMap { $0.hasPrefix("/") ? $0 : nil }, pid = c["pid"].flatMap(Int.init)
        let app = path == nil ? NSWorkspace.shared.runningApplications.first { $0.activationPolicy == .regular && $0.localizedName == name }.map { Int($0.processIdentifier) } : nil
        var live = await Task.detached { read(name: name, path: path, pid: pid, app: app) }.value
        if key == "security.impersonation" { live.realOne = await Task.detached { realOne(c["brand"], not: path) }.value }
        if let path, case .known("App Store") = live.signer, let seller = await AppStoreLookup.verifiedSeller(forExecutable: path) { live.signer = .known("\(seller), App Store") }
        return live
    }

    nonisolated private static func read(name: String, path: String?, pid: Int?, app: Int?) -> AlertLive {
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
        return live
    }

    /// The real app is installed, and its own developer signed it.
    nonisolated private static func realOne(_ brand: String?, not fake: String?) -> Bool? {
        guard let brand else { return nil }
        let app = "/Applications/\(brand).app"
        guard fake?.hasPrefix(app + "/") != true, let path = Bundle(path: app)?.executablePath else { return nil }
        switch ProcessTrust.evaluate(path: path).label { case .apple, .macAppStore: return true; case .developerID(let who): return AlertWords.developer(who).localizedCaseInsensitiveContains(AlertWords.maker(of: brand)); default: return nil }
    }
}

extension AlertWords {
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
struct AlertButtonStyle: ButtonStyle {
    let look: AlertButton.Look
    func makeBody(configuration c: Configuration) -> some View {
        if look == .danger {
            c.label.font(.system(size: 12.5, weight: .medium)).lineLimit(1).fixedSize().foregroundStyle(.white).padding(.horizontal, 13).frame(height: 28)
                .background(Capsule(style: .circular).fill(PK.hex(0xc4414f)).shadow(color: PK.hex(0xff6f80).opacity(0.5), radius: 8, y: 2)).opacity(c.isPressed ? 0.7 : 1).contentShape(Rectangle())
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

/// As many equal columns as fit, at least 150 points wide.
struct AlertColumns: Layout {
    private let gap = CGSize(width: 18, height: 8)
    private func place(_ width: CGFloat, _ subviews: Subviews) -> (frames: [CGRect], height: CGFloat) {
        let n = max(1, min(subviews.count, Int((width + gap.width) / (150 + gap.width)))), w = (width - CGFloat(n - 1) * gap.width) / CGFloat(n)
        var out: [CGRect] = [], y: CGFloat = 0
        for start in stride(from: 0, to: subviews.count, by: n) {
            let row = start..<min(start + n, subviews.count), h = row.map { subviews[$0].sizeThatFits(ProposedViewSize(width: w, height: nil)).height }.max() ?? 0
            for k in row { out.append(CGRect(x: CGFloat(k - start) * (w + gap.width), y: y, width: w, height: h)) }
            y += h + gap.height
        }
        return (out, max(0, y - gap.height))
    }
    func sizeThatFits(proposal p: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { let w = p.width.flatMap { $0.isFinite ? $0 : nil } ?? 560; return CGSize(width: w, height: place(w, subviews).height) }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, f) in zip(subviews, place(b.width, subviews).frames) { v.place(at: CGPoint(x: b.minX + f.minX, y: b.minY + f.minY), proposal: ProposedViewSize(width: f.width, height: f.height)) }
    }
}

/// Buttons in a row that wrap when the page is narrow.
struct AlertFlow: Layout {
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
