import AppKit
import SwiftUI

/// Is this Mac safe? One answer, the one thing to fix, and the four layers that
/// protect it. Signed off 2026-12-24.
struct SecurityPage: View {
    let s: PulseServices
    var body: some View { SecurityContent(s: s) }

    #if DEBUG
    /// Stands in for this Mac in page previews.
    struct Sample {
        var snapshot: SecuritySnapshot, sharing: SharingState, incidents: [Incident] = [], allowed: Set<String> = []
        var wifi = SecurityWiFi.fine(name: "Home Wi-Fi", how: "WPA3", router: true), updates = SecurityUpdates.waiting(0)
        var record: SecurityRecord?, checked: Date?, layer: SecurityLayer?, showsGaps = false, off = false
    }
    static var preview: Sample?
    #endif
}

private struct SecurityContent: View {
    let s: PulseServices
    @ObservedObject private var security: SecurityCollector
    @ObservedObject private var settings: Settings
    @ObservedObject private var engine: DetectorEngine
    @ObservedObject private var safety: NetworkSafetyModel
    @EnvironmentObject private var router: PulseRouter
    @StateObject private var ports = OpenPortsModel()
    @State private var allowed: Set<String> = []
    @State private var updates = SecurityUpdates.checking
    @State private var record: SecurityRecord?
    @State private var layer: SecurityLayer?
    @State private var showsGaps = false
    @State private var width: CGFloat = 848
    @State private var quitting: Incident?
    @State private var trouble: String?

    init(s: PulseServices) {
        self.s = s; security = s.security; settings = s.settings; engine = s.engine; safety = s.networkSafety
        #if DEBUG
        if let p = SecurityPage.preview { _layer = State(initialValue: p.layer); _showsGaps = State(initialValue: p.showsGaps); _record = State(initialValue: p.record) }
        #endif
    }

    private var picture: SecurityPicture {
        #if DEBUG
        if let p = SecurityPage.preview { return .make(p.snapshot, sharing: p.sharing, incidents: p.incidents, allowed: p.allowed, wifi: p.wifi, updates: p.updates) }
        #endif
        let wifi = SecurityWiFi.make(safety.report, now: s.wifi.current, trusted: s.wifi.current.ssid.map(s.networkTrust.isTrusted) ?? false)
        return .make(security.current, sharing: SharingState(ports), incidents: engine.activeIncidents, allowed: allowed, wifi: wifi, updates: updates)
    }
    private var checked: String {
        #if DEBUG
        if let p = SecurityPage.preview { return SecurityPicture.checked(p.checked, p.snapshot) }
        #endif
        return SecurityPicture.checked(security.lastScanAt, security.current)
    }
    private var live: Bool {
        #if DEBUG
        return SecurityPage.preview == nil
        #else
        return true
        #endif
    }
    private var scanning: Bool { live && security.isScanning }
    private var off: Bool {
        #if DEBUG
        if let p = SecurityPage.preview { return p.off }
        #endif
        return !settings.securityMonitoringEnabled
    }

    var body: some View {
        Group {
            if off {
                PKPage("Security", "Checks are off") {
                    PKEmpty("shield.slash", "Security checks are off", "Pulse is not looking at how this Mac is protected. Turn the checks on in Settings.") {
                        Button("Open Settings") { router.open(.settings) }.buttonStyle(.pkMain)
                    }
                }
            } else { page(picture) }
        }
        .kept("layer", Binding { layer?.name ?? "" } set: { name in layer = SecurityLayer.allCases.first { $0.name == name } })
        .onChange(of: engine.activeIncidents, initial: true) { allowed = engine.allowedForGood() }
        .task { if live { safety.refreshIfStale(); while !Task.isCancelled { await look(); try? await Task.sleep(for: .seconds(60)) } } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in if live { Task { await look() } } }
        .task(id: Set(engine.activeIncidents.map(\.signature)).union(allowed)) { if live { await readHistory() } }
        .confirmationDialog("Quit \(quitting?.context["name"] ?? "this app")?", isPresented: Binding { quitting != nil } set: { if !$0 { quitting = nil } }, presenting: quitting) { i in
            Button("Quit \(i.context["name"] ?? "it")", role: .destructive) { Task { await quit(i) } }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("Unsaved changes in it may be lost.") }
        .alert(trouble ?? "", isPresented: Binding { trouble != nil } set: { if !$0 { trouble = nil } }) { Button("OK", role: .cancel) {} }
    }

    // MARK: Reading

    /// What the security check itself does not read.
    private func look() async {
        ports.refresh()
        if let old = safety.report, old.ssid != s.wifi.current.ssid || old.onWiFi != s.wifi.current.hasWiFiLink { safety.run() }
        updates = await .read()
    }

    private func readHistory() async {
        let database = s.database, allowed = allowed, most = HistoryStore.fullLimit
        record = await Task.detached { SecurityRecord.make(try? database?.fetchRecentIncidents(limit: most), allowed: allowed) }.value
    }

    private func checkAgain() { security.forceRescan(); safety.run(); Task { await look(); await readHistory() } }

    // MARK: The page

    private func page(_ p: SecurityPicture) -> some View {
        // Nothing to open before the first check is done.
        let layer = p.isFirst ? nil : layer, viz = min(510, max(370, width - 338))
        return PKPage("Security", checked) {
            PKTool("Check again", "arrow.clockwise", action: checkAgain).disabled(scanning)
            PKTool("Check an app", "checkmark.square") { router.open(.appCheck) { $0.apps.tab = .file } }
            PKTool("Open ports", "powerplug") { router.open(.ports) }
        } content: {
            HStack(alignment: .center, spacing: 10) {
                Group { if let layer { opened(layer, p) } else { answer(p) } }.frame(maxWidth: .infinity, alignment: .leading)
                SecurityPlates(picture: p, picked: layer) { l in self.layer = l == layer ? nil : l }.frame(width: viz)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            if let layer { rows("In this layer", p.rows(layer)) } else if !p.isFirst {
                if p.fixes.count > 1 { more(Array(p.fixes.dropFirst())) }
                // With something to fix in the big card, there is no button there for these.
                if p.unread > 0, showsGaps || !p.fixes.isEmpty { rows("Could not check", p.unanswered) }
                cards(p)
                history
            }
        }
    }

    private func big(_ text: String, room: CGFloat) -> some View {
        Text(text).font(.system(size: 30, weight: .bold)).tracking(-0.9).foregroundStyle(PK.ink).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: SecurityPicture.balanced(text, in: room), alignment: .leading).accessibilityAddTraits(.isHeader)
    }
    private func under(_ text: String) -> some View {
        Text(text).font(.system(size: 14)).lineSpacing(3).foregroundStyle(PK.ink2).fixedSize(horizontal: false, vertical: true).padding(.top, 7)
    }
    private var room: CGFloat { width - 10 - min(510, max(370, width - 338)) }

    private func answer(_ p: SecurityPicture) -> some View {
        let a = p.answer
        return VStack(alignment: .leading, spacing: 0) {
            big(a.title, room: room)
            under(a.text)
            if let fix = p.fixes.first, !p.isFirst { card(fix).padding(.top, 18) } else if a.kind == .good {
                HStack(spacing: 9) { Image(systemName: "checkmark").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(PK.green).frame(width: 16); Text("Nothing for you to do.").foregroundStyle(PK.ink2) }.padding(.top, 18)
            } else if a.kind == .unread {
                PKFlow(spacing: 8) {
                    Button("Try again", action: checkAgain).buttonStyle(.pkMain).disabled(scanning)
                    Button("See why") { showsGaps.toggle() }.buttonStyle(.pk).accessibilityHint("Shows what macOS did not answer")
                }
                .padding(.top, 18)
            }
        }
    }

    /// The one thing to fix first.
    private func card(_ f: SecurityReport.Item) -> some View {
        PKCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 11) { PKTile(f.tone == .serious ? "exclamationmark.triangle" : f.icon, f.tone); Text(f.card.todo).font(.system(size: 14, weight: .semibold)).foregroundStyle(PK.ink).fixedSize(horizontal: false, vertical: true) }
                Text(f.card.why).lineSpacing(2).foregroundStyle(PK.ink2).fixedSize(horizontal: false, vertical: true).padding(.top, 9).padding(.bottom, 12)
                PKFlow(spacing: 8) { ForEach(f.card.buttons, id: \.label) { button($0, about: f.title) } }
            }
            .padding(.horizontal, 15).padding(.vertical, 14)
        }
    }

    private func opened(_ l: SecurityLayer, _ p: SecurityPicture) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            big(l.name, room: room)
            under(p.summary(l))
            Button { layer = nil } label: { HStack(spacing: 5) { Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold)).accessibilityHidden(true); Text("All layers") } }
                .buttonStyle(.pk).keyboardShortcut(.cancelAction).padding(.top, 16)
        }
    }

    @ViewBuilder private func button(_ b: SecurityReport.Choice, about title: String) -> some View {
        Button(b.label) { run(b.action) }.buttonStyle(AlertButtonStyle(look: b.look)).disabled(b.action == .again && scanning).accessibilityLabel("\(b.label), \(title)")
    }

    private func rows(_ title: String, _ rows: [SecurityPicture.Row]) -> some View {
        PKSection(title) {
            PKCard {
                ForEach(rows) { r in
                    PKRow(r.title, sub: r.text, last: r.id == rows.last?.id) {
                        if let tone = r.tone { PKTile(r.icon, tone) } else { PKIcon("questionmark.circle", size: 15).foregroundStyle(PK.ink3).frame(width: 30, height: 30) }
                    } trail: { ForEach(r.buttons, id: \.label) { button($0, about: r.title) } }
                }
            }
        }
    }

    private func more(_ fixes: [SecurityReport.Item]) -> some View {
        rows("\(fixes.count) more \(fixes.count == 1 ? "thing" : "things") to fix", fixes.map { .init(id: $0.id, icon: $0.icon, tone: $0.tone, title: $0.title, text: $0.text, buttons: $0.buttons) })
    }

    private func cards(_ p: SecurityPicture) -> some View {
        PKSection("What protects this Mac", note: "Click any part to see more") {
            let lines = width >= 780 ? [SecurityLayer.allCases] : [[.network, .apps], [.macOS, .files]]
            VStack(spacing: 12) {
                ForEach(lines, id: \.first) { line in
                    HStack(alignment: .top, spacing: 12) { ForEach(line) { card($0, p) } }.fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func card(_ l: SecurityLayer, _ p: SecurityPicture) -> some View {
        Button { layer = l } label: {
            VStack(alignment: .leading, spacing: 0) {
                Text(l.name).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(PK.ink)
                Text(l.why).font(.system(size: 12)).foregroundStyle(PK.ink2).fixedSize(horizontal: false, vertical: true).frame(minHeight: 32, alignment: .top).padding(.bottom, 5)
                ForEach(p.parts(l)) { c in
                    HStack(spacing: 8) {
                        Image(systemName: c.state.sign).font(.system(size: 11, weight: c.state == .fine ? .semibold : .medium)).foregroundStyle(c.state.color).frame(width: 14)
                        Text(c.label).foregroundStyle(c.state.ink).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .frame(minHeight: 26)
                }
            }
            .padding(EdgeInsets(top: 12, leading: 14, bottom: 10, trailing: 14)).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .buttonStyle(PKRowButtonStyle()).haloSurface()
        .accessibilityElement(children: .ignore).accessibilityLabel("\(l.name). \(l.why)").accessibilityValue(p.parts(l).map(\.label).joined(separator: ", ")).accessibilityHint("Shows this layer")
        .accessibilityAddTraits(.isButton).accessibilityAction { layer = l }
    }

    private var history: some View {
        PKSection("Last 30 days") {
            PKCard {
                PKRow(record?.title ?? "Reading the last 30 days", sub: record?.text ?? "", last: true) {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(PK.pair(0xe0ecf9, 0x182b44)).frame(width: 30, height: 30).overlay(PKIcon("clock", size: 14.5).foregroundStyle(Halo.Hue.ice.color))
                } trail: {
                    if let record, !record.days.isEmpty { SecurityDays(days: record.days) }
                    if record?.failed == true { Button("Try again") { Task { await readHistory() } }.buttonStyle(.pk) }
                    Button("See history") { router.open(.history) { $0.kept["filter"] = AnyHashable(HistoryFilter.security) } }.buttonStyle(.pk)
                }
            }
        }
    }

    // MARK: Doing something

    private func run(_ action: SecurityReport.Action) {
        switch action {
        case .allow(let signatures):
            signatures.forEach { engine.muteForever(signature: $0) }
            allowed = engine.allowedForGood()
        case .ports: router.open(.ports)
        case .alert(let signature): router.open(.alerts) { $0.alert = signature }
        case .settings(let url): SystemPane.open(url)
        case .malware: s.openMalwareInfo()
        case .network: router.open(.network)
        case .checkApp: router.open(.appCheck) { $0.apps.tab = .file }
        case .noDeveloper: router.open(.processes) { $0.processTab = .unverified }
        case .again: checkAgain()
        case .finder(let path): AlertMenu.reveal(path)
        case .quit(let signature): quitting = engine.activeIncidents.first { $0.signature == signature }
        }
    }

    private func quit(_ i: Incident) async {
        let name = i.context["name"] ?? "It", live = await AlertLook.run(AlertGroup(id: i.signature, incidents: [i]))
        defer { security.rescan() }
        guard let pid = live.pid else { trouble = live.running == false ? "\(name) is not running any more" : "Pulse could not find \(name)"; return }
        // The number may belong to another program by now.
        if let path = i.context["path"], path.hasPrefix("/"), ProcessPath.resolve(pid: pid, fallback: "") != path { trouble = "\(name) is not running any more"; return }
        if let app = NSRunningApplication(processIdentifier: pid_t(pid)), app.terminate() { return }
        if kill(pid_t(pid), SIGTERM) != 0 { trouble = "Pulse could not quit \(name). It likely belongs to another user or the system." }
    }
}

/// One bar for each of the last 30 days, today last.
private struct SecurityDays: View {
    let days: [SecurityRecord.Day]
    var body: some View {
        Canvas { c, size in
            let step = size.width / CGFloat(days.count)
            for (i, d) in days.enumerated() {
                let h: CGFloat = d == .watch || d == .serious ? 16 : 5, bar = Path(roundedRect: CGRect(x: CGFloat(i) * step + 1, y: size.height - h - 3, width: step - 2.2, height: h), cornerRadius: 1.5)
                c.fill(bar, with: .color(d == .serious ? PK.red : d == .watch ? PK.amber : PK.ink3.opacity(d == .quiet ? 0.4 : 0.14)))
            }
        }
        .frame(width: 190, height: 22).accessibilityHidden(true)
    }
}

// MARK: - What the page says

/// Everything on the Security page, worked out from the last scan, the open
/// alerts and what the user allowed. No views and no reads, so it can be tested.
struct SecurityReport: Equatable {
    enum Action: Equatable { case allow([String]), ports, alert(String), settings(URL?), malware, network, checkApp, noDeveloper, again, finder(String), quit(String) }
    struct Choice: Equatable { let label: String, action: Action; var look = AlertButton.Look.plain }
    struct Item: Identifiable, Equatable {
        let id: String, icon: String
        var tone = PKTone.watch
        let title: String, text: String
        var buttons: [Choice]
        /// False for something off that the user chose to leave that way.
        var counts = true
        var card = Card()
    }
    /// The same thing as the one to fix first: what to do, why, and the page's
    /// answer when it is serious. `label` is its few words in the drawing.
    struct Card: Equatable { var part = SecurityPart.fake, label = "", todo = "", why = "", buttons: [Choice] = [], headline = "", lead = "", isOff = false }
    struct Pass: Identifiable, Equatable { let id: String, label: String }
    struct Gap: Identifiable, Equatable { let id: String, title: String; var text = "macOS did not answer. Pulse will ask again in a minute." }
    struct Reference: Equatable { let title: String, text: String }

    var review: [Item] = [], protection: [Item] = [], passing: [Pass] = [], gaps: [Gap] = [], reference: Reference?

    static func make(_ s: SecuritySnapshot, sharing: SharingState, incidents: [Incident], allowed: Set<String>, now: Date = Date()) -> SecurityReport {
        var r = SecurityReport()
        r.review = review(incidents)

        // Settings that are simply on or off.
        for c in switches {
            switch s[keyPath: c.state] {
            case .problem:
                r.protection.append(item(c.id, c.icon, c.serious ? .serious : .watch, c.off, c.effect, [c.signature], leave: c.leave, open: c.open, url: c.url, allowed: allowed,
                                         card: Card(part: c.part, label: c.label, todo: c.todo, why: c.why, headline: c.headline, lead: c.lead, isOff: true)))
            case .ok where !s.unread.contains(c.read):
                r.passing.append(Pass(id: c.id, label: c.passing))
            // Never read, or read before but not this time: not known now.
            case .ok, .unknown: r.gaps.append(Gap(id: c.id, title: c.name))
            }
        }

        // Sharing. What the scan found counts even when the page's own read failed.
        var on = sharing.on ?? [:]
        for e in s.exposedServices { if let n = SharingState.name(port: e.port), on[n]?.contains(e.port) != true { on[n, default: []].append(e.port) } }
        for name in on.keys.sorted() {
            r.protection.append(item("sharing.\(name)", "square.and.arrow.up", .watch, "\(name) is on", "Other devices can connect to this Mac",
                                     on[name]!.sorted().map { "security:exposed:\($0)" }, leave: "Leave it on", open: "Open Sharing settings", url: IncidentTemplates.sharingURL, allowed: allowed,
                                     card: Card(part: .sharing, label: "\(name) is on", todo: "Turn off \(AlertWords.lowerFirst(name)) if you do not use it", why: "While it is on, other devices can connect to this Mac. It is handy at home. On a network you do not trust, it is a way in.")))
        }
        if sharing.on == nil {
            if !sharing.waiting { r.gaps.append(Gap(id: "sharing", title: "Sharing")) }
        } else if on.isEmpty {
            r.passing.append(Pass(id: "sharing", label: "Nothing shared"))
        }

        malware(s.xprotect, now: now, into: &r)

        if s.unread.contains(.listeners) { r.gaps.append(Gap(id: "listeners", title: "Apps open to your network")) }
        if s.unread.contains(.apps) { r.gaps.append(Gap(id: "apps", title: "Who made the running apps")) }
        if s.unread.contains(.startup) { r.gaps.append(Gap(id: "startup", title: "Startup items", text: "Pulse could not read every startup folder. It will try again in a minute.")) }

        r.reference = reference(s.unrecognizedProcesses)
        return r
    }

    // MARK: Protection

    struct Switch: Sendable {
        let id: String, part: SecurityPart, state: KeyPath<SecuritySnapshot, PostureState> & Sendable, read: SecurityRead
        let name: String, passing: String, icon: String, off: String, effect: String
        var serious = false
        let signature: String, leave: String, open: String, url: URL?
        // Its few words when off, what to do about it, and what it is for.
        let label: String, todo: String, why: String
        var headline = "", lead = ""
        let on: String, does: String, settings: String
    }
    static let switches: [Switch] = [
        Switch(id: "filevault", part: .filevault, state: \.fileVault, read: .fileVault, name: "Disk encryption", passing: "Disk encryption", icon: "lock.open",
               off: "Disk encryption is off", effect: "Anyone who takes this Mac could read its files",
               signature: "security:filevault:off", leave: "Leave it off", open: "Open FileVault settings", url: IncidentTemplates.fileVaultURL,
               label: "Disk encryption is off", todo: "Turn on disk encryption", why: "While it is off, anyone who takes this Mac could read its files. FileVault encrypts them while you keep working.",
               on: "Your files are encrypted", does: "Nobody can read them without your password", settings: "FileVault settings"),
        Switch(id: "sip", part: .sip, state: \.sip, read: .sip, name: "System integrity", passing: "System integrity", icon: "shield.slash",
               off: "System integrity is off", effect: "Other software can change protected parts of macOS", serious: true,
               signature: "security:sip:off", leave: "Leave it off", open: "How to turn it on", url: URL(string: "https://support.apple.com/102149"),
               label: "System integrity is off", todo: "Turn on system integrity", why: "You turn it on in macOS Recovery. Apple\u{2019}s guide shows the steps.",
               headline: "Act now: system integrity is off", lead: "Other software can change protected parts of macOS. It is on by default and rarely needs to be off.",
               on: "System integrity is on", does: "Stops other software from changing protected parts of macOS", settings: "What it is"),
        Switch(id: "gatekeeper", part: .gatekeeper, state: \.gatekeeper, read: .gatekeeper, name: "App checks (Gatekeeper)", passing: "App checks (Gatekeeper)", icon: "hand.raised",
               off: "App checks (Gatekeeper) are off", effect: "Apps can open without being checked first", serious: true,
               signature: "security:gatekeeper:off", leave: "Leave them off", open: "Open Privacy & Security settings", url: IncidentTemplates.privacySecurityURL,
               label: "App checks are off", todo: "Turn on app checks", why: "Choose which apps may open in Privacy & Security. Until then, open only apps you know.",
               headline: "Act now: app checks are off", lead: "Apps can open without being checked by macOS first. This is one of the main defenses against bad software.",
               on: "App checks (Gatekeeper) are on", does: "macOS checks every new app before it runs", settings: "Privacy & Security settings"),
        Switch(id: "firewall", part: .firewall, state: \.firewall, read: .firewall, name: "Firewall", passing: "Firewall is on", icon: "flame",
               off: "Firewall is off", effect: "Other devices can reach open ports on this Mac",
               signature: "security:firewall:off", leave: "Leave it off", open: "Open Firewall settings", url: IncidentTemplates.firewallURL,
               label: "Firewall is off", todo: "Turn on the firewall", why: "While it is off, any device on the same Wi-Fi can try to reach apps on this Mac. It matters most on Wi-Fi away from home.",
               on: "Firewall is on", does: "Blocks other devices from reaching apps on this Mac", settings: "Firewall settings"),
        Switch(id: "autologin", part: .autologin, state: \.autoLogin, read: .autoLogin, name: "Automatic login", passing: "Automatic login is off", icon: "person.badge.key",
               off: "Automatic login is on", effect: "Anyone who restarts this Mac gets into your account",
               signature: "security:autologin:on", leave: "Leave it on", open: "Open Users & Groups settings", url: IncidentTemplates.usersGroupsURL,
               label: "No password at startup", todo: "Ask for a password at startup", why: "Automatic login is on, so anyone who restarts this Mac gets into your account.",
               on: "This Mac asks for a password at startup", does: "A restart does not let anyone into your account", settings: "Users & Groups settings"),
        Switch(id: "guest", part: .guest, state: \.guestAccount, read: .guestAccount, name: "Guest account", passing: "Guest account is off", icon: "person.2",
               off: "Guest account is on", effect: "Anyone can use this Mac without a password",
               signature: "security:guest:on", leave: "Leave it on", open: "Open Users & Groups settings", url: IncidentTemplates.usersGroupsURL,
               label: "Guest account is on", todo: "Turn off the guest account", why: "Anyone can use this Mac without a password while it is on. It is off by default.",
               on: "Guest account is off", does: "Nobody can use this Mac without an account", settings: "Users & Groups settings"),
    ]

    private static func item(_ id: String, _ icon: String, _ tone: PKTone, _ title: String, _ effect: String, _ signatures: [String],
                             leave: String, open: String, url: URL?, allowed: Set<String>, card: Card) -> Item {
        let settled = signatures.allSatisfy(allowed.contains), settings = Choice(label: open, action: .settings(url)), stay = Choice(label: leave, action: .allow(signatures))
        var card = card; card.buttons = [Choice(label: open, action: .settings(url), look: .main), stay]
        return settled
            ? Item(id: id, icon: icon, tone: .neutral, title: title, text: "\(effect). You chose to \(leave.lowercased()).", buttons: [settings], counts: false, card: card)
            : Item(id: id, icon: icon, tone: tone, title: title, text: effect, buttons: [stay, settings], card: card)
    }

    /// macOS 26 no longer says what a scan found, so there the most that can be
    /// said is that its scans are switched on.
    private static func malware(_ x: XProtectStatus, now: Date, into r: inout SecurityReport) {
        guard x.detections.isEmpty else { return }   // these are alerts, listed under To review
        if x.automaticScans == false {
            r.protection.append(Item(id: "malware", icon: "ladybug", title: "Automatic malware scans are off", text: "macOS is not looking for known malware by itself",
                                     buttons: [Choice(label: "See details", action: .malware)],
                                     card: Card(part: .malware, label: "Malware scans are off", todo: "Turn on automatic malware scans", why: "macOS is not looking for known malware by itself. The details show where to turn it on.",
                                                buttons: [Choice(label: "See details", action: .malware, look: .main)], isOff: true)))
        } else if x.available, x.foundNothing, let last = x.lastScan {
            let f = RelativeDateTimeFormatter(); f.locale = Locale(identifier: "en_US")
            r.passing.append(Pass(id: "malware", label: "Malware scan, \(f.localizedString(for: last, relativeTo: now))"))
        } else if x.automaticScans == true {
            r.passing.append(Pass(id: "malware", label: "Malware protection is on"))
        } else {
            r.gaps.append(Gap(id: "malware", title: "Malware protection", text: "macOS did not answer. Pulse will ask again in a few hours."))
        }
    }

    // MARK: To review

    /// Alerts shown elsewhere on this page, or not about security.
    private static let elsewhere: Set<String> = ["system.updatesPending", "security.filevaultOff", "security.sipOff", "security.gatekeeperOff", "security.firewallOff",
                                                 "security.autoLoginOn", "security.guestOn", "security.exposedService", "security.exposedServiceRisky"]

    static func review(_ incidents: [Incident]) -> [Item] {
        let mine = incidents.filter { $0.category == .security && !elsewhere.contains($0.templateKey) }
        var serious: [Item] = [], other: [Item] = []

        // One row per app, whatever number of ports or alerts it has.
        var listeners: [(key: String, all: [Incident])] = []
        for i in mine where i.detectorID == "security.unexpectedListener" {
            let process = i.context["process"] ?? ""
            let key = ToolIdentity.isInterpreter(process) ? i.signature : i.context["path"] ?? process
            if let at = listeners.firstIndex(where: { $0.key == key }) { listeners[at].all.append(i) } else { listeners.append((key, [i])) }
        }
        for (key, all) in listeners {
            let name = all[0].context["process"] ?? "An app", red = all.contains { $0.severity == .issue }
            let ports = all.reduce(0) { $0 + portCount($1.context["port"] ?? "") }, first = all.map(\.startedAt).min()!
            let allow = Choice(label: "Allow", action: .allow(all.map(\.signature))), on = ports == 0 ? "" : ", on \(ports) \(ports == 1 ? "port" : "ports")"
            let item = Item(id: "listener|\(key)", icon: "powerplug", tone: red ? .serious : .watch, title: "\(name) is open to your network",
                            text: (ports == 0 ? "" : "\(ports) \(ports == 1 ? "port" : "ports"), ") + "first seen \(day(first))",
                            buttons: [allow, Choice(label: "See ports", action: .ports)],
                            card: Card(part: .ports, label: "1 app open to others", todo: "Check who can reach \(name)", why: "It accepts connections from other devices on your network\(on). Allow it if that is what you want.",
                                       buttons: [Choice(label: "See ports", action: .ports, look: .main), allow],
                                       headline: "Act now: an app is open on a Wi-Fi that is not safe", lead: "Anyone nearby can try to connect to \(name)\(on)."))
            if red { serious.append(item) } else { other.append(item) }
        }

        let startup = mine.filter { $0.templateKey == "security.persistenceNew" }
        if let first = startup.first {
            let n = startup.count, names = list(startupNames(startup.map { $0.context["name"] ?? "" }))
            let allow = Choice(label: n == 1 ? "Allow" : "Allow all", action: .allow(startup.map(\.signature))), title = n == 1 ? "1 new startup item" : "\(n) new startup items"
            other.append(Item(id: "startup", icon: "power", title: title, text: names, buttons: [allow, Choice(label: "Review", action: .alert(first.signature))],
                              card: Card(part: .startup, label: title, todo: n == 1 ? "Look at a new startup item" : "Look at \(n) new startup items",
                                         why: "\(names.isEmpty ? "It" : names) now \(n == 1 ? "starts" : "start") when you log in. Allow \(n == 1 ? "it if you know it" : "the ones you know").",
                                         buttons: [Choice(label: "Review", action: .alert(first.signature), look: .main), allow])))
        }

        for i in mine where i.detectorID != "security.unexpectedListener" && i.templateKey != "security.persistenceNew" {
            let (icon, title, text) = words(i), red = i.severity == .issue, look = Choice(label: "Review", action: .alert(i.signature))
            // Something serious is worth reading before it can be allowed.
            let allow = Choice(label: "Allow", action: .allow([i.signature]))
            let item = Item(id: i.signature, icon: icon, tone: red ? .serious : .watch, title: title, text: text, buttons: red ? [look] : [allow, look], card: card(i, title: title, text: text, allow: allow))
            if red { serious.append(item) } else { other.append(item) }
        }
        return serious + other
    }

    private static func words(_ i: Incident) -> (icon: String, title: String, text: String) {
        let c = i.context, name = c["name"] ?? "An app"
        let network = c["ssid"].map { $0.hasPrefix("this ") ? $0 : "\u{201C}\($0)\u{201D}" } ?? "this network"
        func upper(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }
        switch i.templateKey {
        case "security.impersonation": return ("checkmark.square", "This is not the real \(c["brand"] ?? name)", "It uses that name, but its maker did not sign it")
        case "security.suspectProcess": return ("exclamationmark.triangle", "\(name) looks unusual", upper((c["reasons"] ?? "It has several unusual traits").replacingOccurrences(of: "no developer identity (ad-hoc signature)", with: "no known developer")))
        case "security.connFlagged": return ("network", "\(name) is connected to a flagged address", [c["ip"], c["place"]].compactMap { $0 }.joined(separator: ", "))
        case "security.xprotectDetection": return ("ladybug", "macOS found malware", [c["status"], c["when"]].compactMap { $0 }.joined(separator: ", "))
        case "security.insecureWifi": return ("wifi.exclamationmark", upper("\(network) is not encrypted"), "People nearby could read what you send")
        case "security.riskyNetwork.arp": return ("wifi.exclamationmark", "Do not trust \(network)", "Another device is posing as the router")
        case "security.riskyNetwork.dns": return ("wifi.exclamationmark", "Do not trust \(network)", "Website lookups are being sent somewhere else")
        case "security.riskyNetwork.tls": return ("wifi.exclamationmark", "Do not trust \(network)", "Secure connections are being opened on the way")
        case "around.stranger": return ("laptopcomputer.and.iphone", "A stranger \(AroundText.did(c["service"] ?? "File Sharing", still: true))", "It is on \(network), and you have not said you know it")
        case "around.flag": return ("flag", AroundText.flagRow(c), c["key"] == "air" ? "It is near this Mac" : "On \(network)")
        case "around.tracker": return ("location.circle", "A tracker has stayed with you", "At \(c["places"] ?? "2") places, and its owner is not near it")
        case "around.input": return ("keyboard", "A new \(c["types"] == "no" ? "mouse" : "keyboard") was added", "\u{201C}\(name)\u{201D} can control this Mac")
        case let k where k.hasPrefix("addons."):
            let t = AddOnText.alert(AlertGroup(id: i.signature, incidents: [i]), now: Date(), calendar: .current)
            return (AlertWords.icon(i.category, k), t?.row ?? "\(name) changed", t?.sub ?? "")
        case let k where k.hasPrefix("apps."):
            let t = AppText.alert(AlertGroup(id: i.signature, incidents: [i]), now: Date(), calendar: .current)
            return (AlertWords.icon(i.category, k), t?.row ?? "\(name) changed", t?.sub ?? "")
        case "network.lan.gatewayMAC": return ("wifi.router", upper("the router on \(network) changed"), "Expected if you replaced it. If not, someone may be posing as it")
        default: return ("exclamationmark.triangle", i.copyTitle, "")
        }
    }

    private static func card(_ i: Incident, title: String, text: String, allow: Choice) -> Card {
        let c = i.context, name = c["name"] ?? "An app", red = i.severity == .issue
        let network = c["ssid"].map { $0.hasPrefix("this ") ? $0 : "\u{201C}\($0)\u{201D}" } ?? "this network"
        let look = Choice(label: red ? "See what it is" : "Review", action: .alert(i.signature), look: .main)
        let show = c["path"].flatMap { $0.hasPrefix("/") && !$0.contains("*") ? Choice(label: "Show in Finder", action: .finder($0)) : nil }
        func make(_ part: SecurityPart, _ label: String, _ todo: String, _ why: String, _ headline: String? = nil, _ lead: String = "", extra: [Choice] = []) -> Card {
            Card(part: part, label: label, todo: todo, why: why, buttons: [look] + (red ? extra : [allow]), headline: headline ?? "Act now: \(AlertWords.lowerFirst(title))", lead: lead.isEmpty ? why : lead)
        }
        switch i.templateKey {
        case "security.impersonation":
            let brand = c["brand"] ?? name, place = AlertWords.place(c["path"]).map { " It runs from \($0.long)." } ?? ""
            return Card(part: .fake, label: "A fake app is running", todo: "Quit it, then move it to the Trash", why: "Do not type a password into it. If you already did, change that password on another device.",
                        buttons: [Choice(label: "Quit it now", action: .quit(i.signature), look: .danger)] + [show, Choice(label: "See what it is", action: .alert(i.signature))].compactMap { $0 },
                        headline: "Act now: a fake app is running", lead: "It uses the name \(brand), but \(AlertWords.maker(of: brand)) did not sign it.\(place)")
        case "security.suspectProcess", "security.unsignedApp":
            let signs = AlertWords.reasons(c["reasons"]), told = signs.isEmpty ? "\(name) shows signs that are rare in normal software." : "\(name) \(AlertWords.list(signs, limit: 5))."
            return red ? make(.fake, "An app hides its name", "Quit it if you do not know it", "Look at where it is and who started it first.", "Act now: an app hides its real name", told + " Normal software does not do this.", extra: [show].compactMap { $0 })
                : make(.fake, "An app looks unusual", "Look at \(name)", told + " One sign proves nothing, but unwanted software often shows several.")
        case "security.connFlagged":
            return make(.fake, "A flagged connection", red ? "Quit it if you do not know it" : "Look at \(name)", "It keeps a connection open to \(text.isEmpty ? "an address" : text). That address has a bad record.", "Act now: \(name) is connected to a flagged address")
        case "security.xprotectDetection":
            return make(.fake, "macOS found malware", "Read what macOS found", "Apple\u{2019}s own scanner reported a threat. macOS usually removes what it finds by itself.")
        case "security.insecureWifi":
            return make(.wifi, "Wi-Fi is not secure", "Take care on \(network)", "It is not encrypted, so people nearby could read what you send. \(c["vpn"] == VPNUse.some.rawValue ? "Your VPN does not carry web pages" : "A VPN protects you here").")
        case let k where k.hasPrefix("security.riskyNetwork"):
            return make(.wifi, "Network is not safe", "Leave this network, or turn on a VPN", "Do not type a password or pay for anything while you use it.", "Act now: do not trust this network", "\(text) on \(network).", extra: [Choice(label: "See network", action: .network)])
        case "network.lan.gatewayMAC":
            return make(.wifi, "The router changed", "Check the router", "The one on \(network) is not the one from before. That is normal if you replaced it. If not, someone may be posing as it.")
        case "around.stranger":
            return make(.wifi, "A stranger got in", "Say whether you know this device", "\(text). If you do not, turn off what it opened.")
        case "around.flag":
            return make(.wifi, AroundText.flagRow(c), "Look at what it did", "You flagged this \(c["noun"] ?? "device"), so Pulse tells you what it does.")
        case "around.tracker":
            return make(.wifi, "A tracker is with you", "Look for it close to you", "It tells its owner where it is, and so where you are.")
        case "around.input":
            return make(.fake, "A new keyboard was added", "Say whether you added it", "\(text). If you did not add it, remove it in Bluetooth settings.")
        case "apps.maker":
            return make(.fake, "An app has a new maker", "Say whether you know about it", "\(text). Apps get sold, but a copy can also take the place of an app.")
        case "apps.hidden":
            return make(.fake, "An app hides something", "Look at what \(name) brought", "\(text). Often this is protection against fraud.")
        case "apps.person":
            return make(.fake, "A new app needs a look", "Say whether you know this app", "\(text). Be sure you know where it came from.")
        case "addons.bad":
            return make(.fake, "A bad \(c["noun"] ?? "package") is here", "Follow the steps on its page", "\(text) The page has the steps, one after the other.", c["noun"] == "app" ? "Act now: \(title)" : nil)
        case "addons.keys":
            return make(.fake, "Keys to change", "Change each key, then tick it", text)
        case "addons.maybe":
            return make(.fake, "Maybe a bad \(c["noun"] ?? "package")", "Read the report about it", text)
        case let k where k.hasPrefix("addons."):
            return make(.fake, "An AI tool changed", "Look at what is new", "\(title). \(text)")
        case let k where k.hasPrefix("ai."):
            return make(.fake, "An AI app needs a look", "Look at what \(name) did", "\(title). Allow it if that is what you want.")
        default: return make(.fake, "1 alert to review", title, text.isEmpty ? "The alert explains what happened and what you can do." : text)
        }
    }

    /// "5173, 8080, 9000 +4" is seven ports.
    static func portCount(_ s: String) -> Int {
        let parts = s.components(separatedBy: " +")
        return parts[0].split(separator: ",").filter { Int($0.trimmingCharacters(in: .whitespaces)) != nil }.count + (parts.count > 1 ? Int(parts[1]) ?? 0 : 0)
    }

    /// Never with the year.
    static func day(_ d: Date) -> String { AlertWords.day(d, now: d) }

    /// "Redis, PostgreSQL and 5 more".
    static func list(_ names: [String]) -> String {
        switch names.count {
        case 0: ""
        case 1: names[0]
        case 2: "\(names[0]) and \(names[1])"
        default: "\(names[0]), \(names[1]) and \(names.count - 2) more"
        }
    }

    /// Well-known names first: they say more than a label nobody has seen.
    static func startupNames(_ labels: [String]) -> [String] {
        let names = labels.map(startupName)
        return names.filter(famous.values.contains) + names.filter { !famous.values.contains($0) }
    }

    private static let famous = ["redis": "Redis", "postgresql": "PostgreSQL", "mysql": "MySQL", "mariadb": "MariaDB", "mongodb-community": "MongoDB", "docker": "Docker", "tailscale": "Tailscale"]
    private static let filler: Set<String> = ["agent", "daemon", "helper", "service", "xpcservice", "launcher", "updater", "update", "login", "check", "wake", "plist", "app", "macos"]

    /// The readable part of a startup label: "sh.brew.postgresql@17" is
    /// PostgreSQL, "com.nativemojo.maestro-job-observer.501" is maestro-job-observer.
    static func startupName(_ label: String) -> String {
        var parts = label.split(separator: ".").map(String.init)
        if let last = parts.last, last == "plist" { parts.removeLast() }
        let words = parts.count > 2 ? Array(parts.dropFirst()) : parts   // drop the "com"
        let word = words.last { Int($0) == nil && !filler.contains($0.lowercased()) } ?? parts.last ?? label
        let plain = word.split(separator: "@").first.map(String.init) ?? word
        return famous[plain.lowercased()] ?? plain
    }

    // MARK: For reference

    static func reference(_ apps: [TrustFinding]) -> Reference? {
        guard !apps.isEmpty else { return nil }
        let tools = apps.filter(isDeveloperTool), mostly = tools.count * 2 > apps.count
        var names: [String] = []
        // Runtimes everyone has heard of make the best examples.
        for a in (mostly ? tools : apps).sorted(by: { ToolIdentity.isInterpreter($0.name) && !ToolIdentity.isInterpreter($1.name) }) {
            let n = ToolIdentity.isInterpreter(a.name) ? a.name.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "0123456789.")) : a.name
            if !names.contains(n) { names.append(n) }
        }
        let examples = names.prefix(2).joined(separator: " and ")
        guard apps.count > 1 else { return Reference(title: "1 app with no known developer", text: "\(examples). Pulse never alerts on this.") }
        return Reference(title: "\(apps.count) apps with no known developer",
                         text: "\(mostly ? "Mostly developer tools such as" : "Such as") \(examples). Pulse never alerts on these.")
    }

    static func isDeveloperTool(_ f: TrustFinding) -> Bool {
        ToolIdentity.isInterpreter(f.name) || ProcessPosture.buildOutputRoot(f.path) != nil
            || ["/opt/homebrew/", "/usr/local/", "/node_modules/", "/.cargo/", "/.nvm/", "/.npm/", "/.pyenv/", "/venv/", "/.venv/", "/go/bin/", "/Library/Developer/"].contains(where: f.path.contains)
    }
}

private extension Incident { var copyTitle: String { IncidentTemplates.render(self).title } }

// MARK: - The four layers

/// What stands between this Mac and trouble, outermost first.
enum SecurityLayer: Int, CaseIterable, Identifiable, Sendable {
    case network, apps, macOS, files
    var id: Int { rawValue }
    var name: String { ["Network", "Apps", "macOS", "Your files"][rawValue] }
    var why: String { ["Keeps other devices out", "Keeps bad software from running", "Keeps the system itself intact", "Safe if this Mac is lost or stolen"][rawValue] }
    var parts: [SecurityPart] {
        switch self {
        case .network: [.firewall, .wifi, .sharing, .ports]
        case .apps: [.gatekeeper, .malware, .fake, .startup]
        case .macOS: [.sip, .updates]
        case .files: [.filevault, .autologin, .guest]
        }
    }
}

/// The 13 protections.
enum SecurityPart: String, CaseIterable, Sendable {
    case firewall, wifi, sharing, ports, gatekeeper, malware, fake, startup, sip, updates, filevault, autologin, guest
    var layer: SecurityLayer { SecurityLayer.allCases.first { $0.parts.contains(self) } ?? .network }
    private var words: (icon: String, fine: String, short: String) {
        switch self {
        case .firewall: ("flame", "Firewall on", "Firewall"); case .wifi: ("wifi", "Private Wi-Fi", "Wi-Fi"); case .sharing: ("person", "Nothing shared", "Sharing")
        case .ports: ("powerplug", "No open ports to review", "Open ports"); case .gatekeeper: ("checkmark", "App checks on", "App checks"); case .malware: ("shield", "Malware protection on", "Malware scans")
        case .fake: ("macwindow", "No fake apps", "Running apps"); case .startup: ("power", "Startup items reviewed", "Startup items"); case .sip: ("cpu", "System integrity", "Integrity")
        case .updates: ("arrow.down.to.line", "Up to date", "Updates"); case .filevault: ("internaldrive", "Disk encryption", "Encryption"); case .autologin: ("terminal", "Password at startup", "Password")
        case .guest: ("person", "Guest account off", "Guest account")
        }
    }
    var icon: String { words.icon }
    /// How it reads when all is well, and its name in "Wi-Fi: no answer".
    var fine: String { words.fine }
    var short: String { words.short }
    /// Which of two things to fix comes first.
    fileprivate var rank: Int { [.fake, .gatekeeper, .sip, .wifi, .malware, .firewall, .sharing, .autologin, .filevault, .updates, .guest, .ports, .startup].firstIndex(of: self) ?? 99 }
}

/// How private the network is, from the last network check and the Wi-Fi in use now.
enum SecurityWiFi: Equatable, Sendable {
    /// `none`: this Mac uses no Wi-Fi. `router` is false when a VPN made it impossible to see.
    case checking, unread(String), none, fine(name: String?, how: String, router: Bool), vpn(name: String?), open(name: String?, how: String, signature: String, vpn: Bool = false), risky(name: String?, SafetyCheck.Kind, trusted: Bool)

    static func make(_ r: NetworkSafetyReport?, now w: WiFiSnapshot, trusted: Bool) -> SecurityWiFi {
        // A report on another network says nothing about this one, and a new one is on its way.
        guard let r, r.ssid == w.ssid, r.onWiFi == w.hasWiFiLink else { return .checking }
        for kind in [SafetyCheck.Kind.arp, .dns, .tls] where r.checks.contains(where: { $0.kind == kind && $0.status == .fail }) { return .risky(name: w.ssid, kind, trusted: trusted) }
        guard w.hasWiFiLink else { return .none }
        if w.security == .unknown { return .unread("macOS did not say how this Wi-Fi is protected. Pulse will ask again soon.") }
        if w.security.isInsecure { return w.vpnProtects ? .vpn(name: w.ssid) : .open(name: w.ssid, how: w.security.label, signature: "security:insecureWifi:\(w.ssid ?? "unknown"):\(w.security.rawValue)", vpn: w.vpnActive) }
        let router = r.checks.contains { $0.kind == .arp && $0.status == .pass }
        return router || w.vpnProtects ? .fine(name: w.ssid, how: w.security.label, router: router) : .unread("Pulse could not see which router this Wi-Fi uses. It will look again soon.")
    }
}

/// How many updates macOS lists as waiting.
enum SecurityUpdates: Equatable, Sendable {
    case checking, unread, waiting(Int)
    static func read() async -> SecurityUpdates { await Task.detached { SystemEventsScanner.listedUpdates().map { .waiting($0.count) } ?? .unread }.value }
}

/// The same facts as `SecurityReport` and the ones it does not cover, as the
/// page shows them: one answer, what to fix, and 13 protections in four layers.
struct SecurityPicture: Equatable {
    enum State: Equatable { case fine, off, serious, byChoice, unread, checking }
    struct Part: Identifiable, Equatable { let kind: SecurityPart, state: State, label: String; var id: String { kind.rawValue } }
    /// A line in an opened layer. No tone means there was no answer.
    struct Row: Identifiable, Equatable { let id: String, icon: String, tone: PKTone?, title: String, text: String, buttons: [SecurityReport.Choice] }
    struct Answer: Equatable {
        enum Kind { case good, gap, serious, unread, checking }
        let kind: Kind, title: String, text: String
    }

    /// The very first check is still running.
    var isFirst = false
    var parts: [Part] = []
    /// The most serious first.
    var fixes: [SecurityReport.Item] = []
    private var lines: [SecurityPart: [Row]] = [:]

    func parts(_ l: SecurityLayer) -> [Part] { parts.filter { $0.kind.layer == l } }
    func rows(_ l: SecurityLayer) -> [Row] { l.parts.flatMap { lines[$0] ?? [] } + (l == .apps ? reference : []) }
    var unanswered: [Row] { parts.filter { $0.state == .unread }.flatMap { lines[$0.kind] ?? [] } }
    var unread: Int { count(.unread) }
    private var reference: [Row] = []
    private func count(_ s: State) -> Int { parts.count { $0.state == s } }
    private func isFine(_ p: SecurityPart) -> Bool { parts.contains { $0.kind == p && $0.state == .fine } }

    static func make(_ s: SecuritySnapshot, sharing: SharingState, incidents: [Incident], allowed: Set<String>, wifi: SecurityWiFi, updates: SecurityUpdates, now: Date = Date()) -> SecurityPicture {
        var p = SecurityPicture()
        guard s.scanned else {
            p.isFirst = true; p.parts = SecurityPart.allCases.map { Part(kind: $0, state: .checking, label: "Checking \($0.short)") }
            return p
        }
        let r = SecurityReport.make(s, sharing: sharing, incidents: incidents, allowed: allowed, now: now)
        var open = r.review + r.protection, waits: Set<SecurityPart> = []
        var gaps: [SecurityPart: String] = [:]
        for g in r.gaps { gaps[["listeners": .ports, "apps": .fake][g.id] ?? SecurityPart(rawValue: g.id) ?? .fake] = g.text }
        if sharing.on == nil, sharing.waiting { waits.insert(.sharing) }

        switch wifi {
        case .checking: waits.insert(.wifi)
        case .unread(let why): gaps[.wifi] = why
        case .none, .fine, .vpn: break
        // The alert says it better, so this speaks only when there is none.
        case .open, .risky: if !r.review.contains(where: { $0.card.part == .wifi }) { open.append(network(wifi, allowed: allowed)) }
        }
        switch updates {
        case .checking: waits.insert(.updates)
        case .unread: gaps[.updates] = "macOS did not say if updates are waiting. Pulse will ask again in a minute."
        case .waiting(let n): if n > 0 { open.append(update(n, allowed: allowed)) }
        }
        let order = open.filter(\.counts).enumerated().sorted { a, b in
            let x = (a.element.tone == .serious ? 0 : 1, a.element.card.part.rank, a.offset), y = (b.element.tone == .serious ? 0 : 1, b.element.card.part.rank, b.offset)
            return x < y
        }
        p.fixes = order.map(\.element)

        for part in SecurityPart.allCases {
            let mine = p.fixes.filter { $0.card.part == part }, left = open.filter { $0.card.part == part && !$0.counts }
            let state: State = mine.contains { $0.tone == .serious } ? .serious : !mine.isEmpty ? .off : gaps[part] != nil ? .unread : waits.contains(part) ? .checking : !left.isEmpty ? .byChoice : .fine
            let label = switch state {
            case .fine: part.fine
            case .off, .serious: Self.label(part, mine)
            case .byChoice: left.count == 1 ? left[0].card.label : "\(left.count) features shared"
            case .unread: "\(part.short): no answer"
            case .checking: "Checking \(part == .wifi ? part.short : AlertWords.lowerFirst(part.short))"
            }
            p.parts.append(Part(kind: part, state: state, label: label))
            var rows = (mine + left).map(line)
            if state == .unread { rows.append(Row(id: "\(part.rawValue).unread", icon: part.icon, tone: nil, title: label, text: gaps[part] ?? "", buttons: [.init(label: "Try again", action: .again)])) }
            if state == .checking { rows.append(Row(id: "\(part.rawValue).checking", icon: part.icon, tone: .neutral, title: label, text: "This takes a moment", buttons: [])) }
            if state == .fine { rows.append(fine(part, s, r, wifi, allowed)) }
            p.lines[part] = rows
        }
        if let ref = r.reference { p.reference = [Row(id: "reference", icon: "questionmark.circle", tone: .neutral, title: ref.title, text: ref.text, buttons: [.init(label: "Show", action: .noDeveloper)])] }
        return p
    }

    // MARK: Things the report does not cover

    private static func quoted(_ name: String?) -> String { name.map { "\u{201C}\($0)\u{201D}" } ?? "This Wi-Fi" }

    private static func network(_ w: SecurityWiFi, allowed: Set<String>) -> SecurityReport.Item {
        let see = SecurityReport.Choice(label: "See network", action: .network), main = SecurityReport.Choice(label: "See network", action: .network, look: .main)
        func risky(_ name: String?, _ kind: SafetyCheck.Kind, _ trusted: Bool) -> SecurityReport.Item {
            let where_ = name.map { "\u{201C}\($0)\u{201D}" } ?? "this network"
            let what = switch kind { case .arp: "Another device is posing as the router"; case .dns: "Website lookups are being sent somewhere else"; default: "Secure connections are being opened on the way" }
            return .init(id: "wifi", icon: "wifi.exclamationmark", tone: trusted ? .neutral : .serious, title: trusted ? "You trust \(where_)" : "Do not trust \(where_)", text: trusted ? "\(what). You chose to trust this network." : what, buttons: [see], counts: !trusted,
                         card: .init(part: .wifi, label: "Network is not safe", todo: "Leave this network, or turn on a VPN", why: "Do not type a password or pay for anything while you use it.", buttons: [main],
                                     headline: "Act now: do not trust this network", lead: "\(what) on \(where_)."))
        }
        switch w {
        case .risky(let name, let kind, let trusted): return risky(name, kind, trusted)
        case .open(let name, let how, let signature, let vpn):
            let settled = allowed.contains(signature)
            return .init(id: "wifi", icon: "wifi.exclamationmark", tone: settled ? .neutral : .watch, title: "\(quoted(name)) is not secure", text: "Its protection is \u{201C}\(how)\u{201D}, so people nearby could read what you send" + (settled ? ". You chose to allow it." : ""), buttons: [see], counts: !settled,
                         card: .init(part: .wifi, label: "Wi-Fi is not secure", todo: "Take care on this Wi-Fi", why: "People nearby could read what you send. \(vpn ? "Your VPN does not carry web pages" : "A VPN protects you here").", buttons: [main]))
        default: return risky(nil, .arp, false)
        }
    }

    private static func update(_ n: Int, allowed: Set<String>) -> SecurityReport.Item {
        let settled = allowed.contains("system:updates:pending"), one = n == 1
        return .init(id: "updates", icon: "arrow.down.to.line", tone: settled ? .neutral : .watch, title: one ? "1 update is waiting" : "\(n) updates are waiting",
                     text: "Updates close holes that others already know about" + (settled ? ". You chose not to be told about them." : ""), buttons: [.init(label: "Open Software Update", action: .settings(IncidentTemplates.softwareUpdateURL))], counts: !settled,
                     card: .init(part: .updates, label: one ? "1 update waiting" : "\(n) updates waiting", todo: one ? "Install the waiting update" : "Install the \(n) waiting updates", why: "Updates close holes that others already know about, so sooner is better.",
                                 buttons: [.init(label: "Open Software Update", action: .settings(IncidentTemplates.softwareUpdateURL), look: .main)]))
    }

    // MARK: Lines in a layer

    private static func label(_ part: SecurityPart, _ mine: [SecurityReport.Item]) -> String {
        guard mine.count > 1 else { return mine.first?.card.label ?? part.fine }
        if let worst = mine.first, worst.tone == .serious { return worst.card.label }
        return switch part {
        case .ports: "\(mine.count) apps open to others"
        case .sharing: "\(mine.count) features shared"
        case .fake: "\(mine.count) apps to look at"
        default: mine[0].card.label
        }
    }

    private static func line(_ i: SecurityReport.Item) -> Row {
        // A setting says what it is for and offers the one thing to do about it.
        guard let c = SecurityReport.switches.first(where: { $0.id == i.id }) else { return Row(id: i.id, icon: i.icon, tone: i.tone, title: i.title, text: i.text, buttons: i.buttons) }
        return Row(id: i.id, icon: c.part.icon, tone: i.tone, title: i.title, text: i.counts ? c.does : i.text, buttons: i.counts ? Array(i.card.buttons.prefix(1)) : i.buttons)
    }

    private static func fine(_ part: SecurityPart, _ s: SecuritySnapshot, _ r: SecurityReport, _ wifi: SecurityWiFi, _ allowed: Set<String>) -> Row {
        func row(_ title: String, _ text: String, _ button: String, _ action: SecurityReport.Action) -> Row { Row(id: part.rawValue, icon: part.icon, tone: .ok, title: title, text: text, buttons: [.init(label: button, action: action)]) }
        if let c = SecurityReport.switches.first(where: { $0.part == part }) { return row(c.on, c.does, c.settings, .settings(c.url)) }
        switch part {
        case .wifi:
            switch wifi {
            case .fine(let name, let how, let router): return row("Wi-Fi is private", "\(quoted(name)) uses \(how), and \(router ? "nobody is posing as the router" : "a VPN is on")", "See network", .network)
            case .vpn(let name): return row("Your VPN keeps this Wi-Fi private", "\(quoted(name)) is not secure, but the VPN protects what you send", "See network", .network)
            default: return row("This Mac is not on Wi-Fi", "Nobody nearby can listen in", "See network", .network)
            }
        case .sharing: return row("Nothing is shared", "Screen, file and remote login sharing are off", "Sharing settings", .settings(IncidentTemplates.sharingURL))
        case .ports:
            let (names, ports, all) = listeners(s.unexpectedListeners, allowed: allowed)
            if names.isEmpty { return row(part.fine, "No app accepts connections from other devices, apart from macOS itself", "See ports", .ports) }
            let one = names.count == 1
            return row((one ? "1 app is open to others" : "\(names.count) apps are open to others") + (all ? ", which you allowed" : ""), "\(SecurityReport.list(names)), on \(ports) \(ports == 1 ? "port" : "ports")", "See ports", .ports)
        case .malware: return row("Malware protection is on", r.passing.first { $0.id == "malware" }.map { $0.label.hasPrefix("Malware scan,") ? "macOS looks for known malware by itself. Last scan \($0.label.dropFirst(14))" : "macOS looks for known malware by itself" } ?? "macOS looks for known malware by itself", "See details", .malware)
        case .fake: return row("No fake apps", "No running app borrows a well-known name or hides what it is", "Check an app", .checkApp)
        case .startup: return row("Startup items reviewed", "Nothing new starts when you log in", "Login Items settings", .settings(IncidentTemplates.loginItemsURL))
        default: return row("macOS is up to date", "No update is waiting", "Software Update settings", .settings(IncidentTemplates.softwareUpdateURL))
        }
    }

    /// The apps other devices can reach, and whether the user allowed every one.
    static func listeners(_ all: [ListenerItem], allowed: Set<String>) -> (names: [String], ports: Int, allowed: Bool) {
        var names: [String] = []
        for l in all where !names.contains(l.process) { names.append(l.process) }
        let known = all.allSatisfy { l in
            allowed.contains("security:listeners:\(djb2(ToolIdentity.listenerKey(process: l.process, path: l.path, command: l.command, scriptPath: l.scriptPath)))") || allowed.contains("security:listener:\(l.process):\(l.port)")
        }
        return (names.sorted(), Set(all.map(\.port)).count, known)
    }

    // MARK: The answer

    var answer: Answer {
        if isFirst { return Answer(kind: .checking, title: "Checking your Mac", text: "This takes a few seconds the first time.") }
        let ok = count(.fine), total = parts.count, waiting = count(.checking), left = count(.byChoice), place = "\(ok) of \(total) protections are in place."
        if let f = fixes.first {
            if f.tone == .serious { return Answer(kind: .serious, title: f.card.headline, text: f.card.lead) }
            let n = fixes.count, gaps = fixes.allSatisfy(\.card.isOff)
            let what = "\(Self.word(n)) \(gaps ? "gap" : "thing")\(n == 1 ? "" : "s")\(gaps ? "" : " to check")"
            // With a check missing, "well protected" would be a claim too many.
            if unread > 0 { return Answer(kind: .gap, title: "\(AlertWords.upperFirst(what)), and \(Self.checks(unread)) could not run", text: "\(place) macOS did not answer about \(Self.word(unread)) of them, so there may be more to fix.") }
            if waiting > 0 { return Answer(kind: .gap, title: "\(AlertWords.upperFirst(what)) so far", text: "\(place) Pulse is still checking the rest.") }
            let next = n == 1 ? behind(f.card.part) : " Start with this one. \(n == 2 ? "The other one is" : "The others are") below."
            return Answer(kind: .gap, title: n > 2 ? AlertWords.upperFirst(what) : "Well protected, with \(what)", text: place + next)
        }
        if ok == 0 { return Answer(kind: .unread, title: "The checks could not run", text: "macOS did not answer, so Pulse cannot say if this Mac is safe.") }
        if unread * 2 > total { return Answer(kind: .unread, title: "Most checks could not run", text: "\(place) macOS did not answer about \(Self.word(unread)) of them, so Pulse cannot say if this Mac is safe.") }
        if unread > 0 {
            let rest = ok + unread == total ? "the other \(unread == 1 ? "one" : Self.word(unread))" : "\(Self.word(unread)) of them"
            return Answer(kind: .unread, title: "No problems found, but \(Self.checks(unread)) could not run", text: "\(place) macOS did not answer about \(rest), so Pulse will not call this Mac safe yet.")
        }
        if waiting > 0 { return Answer(kind: .checking, title: "Checking your Mac", text: "\(ok) of \(total) protections are in place so far.") }
        guard left > 0 else { return Answer(kind: .good, title: "Your Mac is well protected", text: "All \(total) protections are in place, and Pulse found nothing unusual running.") }
        // Something important, or a lot, left off on purpose: true, but no praise.
        let bare = left > 2 || parts.contains { $0.state == .byChoice && ($0.kind == .sip || $0.kind == .gatekeeper || $0.kind == .wifi) }
        return Answer(kind: .good, title: bare ? "Nothing new to fix" : "Your Mac is well protected", text: "\(place) \(left == 1 ? "The other one is how you chose to leave it." : "The other \(Self.word(left)) are how you chose to leave them.")")
    }

    /// What still helps when this one is off.
    private func behind(_ p: SecurityPart) -> String {
        switch p.layer {
        case .network: isFine(.gatekeeper) ? " If something gets past the network, macOS still checks every new app before it runs." : ""
        case .apps: isFine(.sip) ? " If bad software does run, it still cannot change macOS itself." : ""
        case .macOS: isFine(.gatekeeper) ? " macOS still checks every new app before it runs." : ""
        case .files: " This one matters if someone else gets hold of this Mac."
        }
    }

    private static func checks(_ n: Int) -> String { n == 1 ? "1 check" : "\(n) checks" }
    static func word(_ n: Int) -> String { (1...9).contains(n) ? ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine"][n - 1] : "\(n)" }

    /// "Checked 2 minutes ago". The time is that of the last check that could read everything.
    static func checked(_ at: Date?, _ s: SecuritySnapshot, now: Date = Date()) -> String {
        guard s.scanned else { return "First check" }
        guard let at else { return "Some checks could not run" }
        return "\(s.unread.isEmpty ? "Checked" : "Last full check") \(AlertWords.ago(at, now: now))"
    }

    // MARK: One layer

    /// The worst thing in a layer, which gives it its color.
    func state(_ l: SecurityLayer) -> State {
        let all = parts(l).map(\.state)
        return [State.serious, .off, .unread, .checking].first(where: all.contains) ?? .fine
    }
    func status(_ l: SecurityLayer) -> String {
        let mine = parts(l), bad = mine.filter { $0.state == .serious } + mine.filter { $0.state == .off }, left = mine.count { $0.state == .byChoice }
        func n(_ s: State) -> Int { mine.count { $0.state == s } }
        if let first = bad.first { return bad.count == 1 || first.state == .serious ? first.label : "\(bad.count) things to fix" }
        if n(.unread) > 0 { return "\(n(.unread)) not checked" }
        if n(.checking) > 0 { return "Checking" }
        return left > 0 ? "\(left) off by your choice" : "All in place"
    }
    func summary(_ l: SecurityLayer) -> String {
        let mine = parts(l), ok = mine.count { $0.state == .fine }, n = mine.count
        let does = l == .files ? "It keeps your files safe if this Mac is lost or stolen." : "It \(AlertWords.lowerFirst(l.why))."
        let place = ok == n ? n == 2 ? "Both of its parts are in place." : "All \(n) of its parts are in place." : ok == 0 ? "None of its \(n) parts is in place." : "\(ok) of its \(n) parts \(ok == 1 ? "is" : "are") in place."
        return "The \(["first", "second", "third", "last"][l.rawValue]) layer. \(does) \(place)"
    }

    /// The width at which a heading breaks into even lines, using no more of them than it must.
    static func balanced(_ text: String, in room: CGFloat, size: CGFloat = 30, weight: NSFont.Weight = .bold, kern: CGFloat = -0.9) -> CGFloat {
        let font = NSFont.systemFont(ofSize: size, weight: weight), look: [NSAttributedString.Key: Any] = [.font: font, .kern: kern]
        let words = text.split(separator: " ").map(String.init), width = { (s: String) in ceil((s as NSString).size(withAttributes: look).width) }
        func lines(_ w: CGFloat) -> Int {
            var n = 1, line = ""
            for word in words { let next = line.isEmpty ? word : line + " " + word; if width(next) > w, !line.isEmpty { n += 1; line = word } else { line = next } }
            return n
        }
        let most = lines(room), widest = words.map(width).max() ?? 0
        guard most > 1, room > widest else { return room }
        var low = widest, high = room
        while high - low > 2 { let mid = (low + high) / 2; if lines(mid) <= most { high = mid } else { low = mid } }
        return min(room, high + 3)
    }
}

extension SecurityPicture.State {
    var sign: String { switch self { case .fine: "checkmark"; case .off, .serious: "exclamationmark.triangle"; case .byChoice: "minus.circle"; case .unread: "questionmark.circle"; case .checking: "ellipsis" } }
    var color: Color { switch self { case .fine: PK.green; case .off: PK.amber; case .serious: PK.red; default: PK.ink3 } }
    var ink: Color { switch self { case .fine: PK.ink; case .off: PK.amberInk; case .serious: PK.redInk; default: PK.ink2 } }
}

// MARK: - The last 30 days

/// What the record says about security. Pure, so it can be tested.
struct SecurityRecord: Equatable, Sendable {
    /// `unknown`: before the record begins.
    enum Day: Equatable, Sendable { case quiet, watch, serious, unknown }
    var days: [Day] = [], title = "", text = "", failed = false

    /// `rows` is nil when the record could not be read.
    static func make(_ rows: [IncidentRecord]?, allowed: Set<String>, now: Date = Date(), calendar: Calendar = .current) -> SecurityRecord {
        guard let rows else { return SecurityRecord(title: "The last 30 days could not be read", text: "Pulse\u{2019}s record on this Mac did not open, so it cannot say what happened.", failed: true) }
        let today = calendar.startOfDay(for: now), length = 30
        func ago(_ d: Date) -> Int { calendar.dateComponents([.day], from: calendar.startOfDay(for: d), to: today).day ?? 0 }
        let mine = rows.filter { $0.category == .security && $0.templateKey != "system.updatesPending" && $0.context["quiet"] == nil && (0..<length).contains(ago($0.startedAt)) }
        let first = rows.map(\.startedAt).min(), from = min(length - 1, first.map(ago) ?? 0)
        var days = (0..<length).map { $0 < length - 1 - from ? Day.unknown : .quiet }
        for r in mine { let i = length - 1 - ago(r.startedAt); if days[i] != .serious { days[i] = r.severity == .issue ? .serious : .watch } }

        let red = distinct(mine.filter { $0.severity == .issue }), rest = distinct(mine.filter { $0.severity != .issue })
        var out = SecurityRecord(days: days)
        // A record that starts later must not pass for 30 quiet days.
        let since = first.map { ago($0) < length - 1 ? " Pulse\u{2019}s record starts on \(AlertWords.day($0, now: now, calendar: calendar))." : "" } ?? ""
        func when(_ d: Date) -> String { ago(d) == 0 ? "today" : ago(d) == 1 ? "yesterday" : "on \(AlertWords.day(d, now: now, calendar: calendar))" }
        if let last = red.first {
            out.title = red.count == 1 ? "1 serious alert, \(when(last.startedAt))" : "\(red.count) serious alerts, the last one \(when(last.startedAt))"
            out.text = "\(name(last)), found \(ago(last.startedAt) == 0 ? "at \(AlertWords.clock(last.startedAt, calendar: calendar))" : AlertWords.moment(last.startedAt, now: now, calendar: calendar, at: true))"
            if !since.isEmpty { out.text += "." + since }
            return out
        }
        out.title = "No serious security alert"
        guard first != nil else { out.text = "Pulse has not recorded anything yet"; return out }
        guard let last = rest.first else { out.text = "No smaller one either" + (since.isEmpty ? "" : "." + since); return out }
        let kinds = Dictionary(grouping: rest, by: kind).sorted { ($0.value.count, $1.key.one) > ($1.value.count, $0.key.one) }.map { $0.value.count == 1 ? "1 \($0.key.one)" : "\($0.value.count) \($0.key.many)" }
        if kinds.count == 1 {
            let settled = rest.allSatisfy { allowed.contains($0.signature) && $0.endedAt != nil }
            out.text = kinds[0] + (settled ? rest.count == 1 ? ", which you allowed \(when(last.endedAt ?? last.startedAt))" : ", which you allowed" : rest.count == 1 ? ", \(when(last.startedAt))" : ", the last one \(when(last.startedAt))")
        } else { out.text = "\(rest.count) smaller ones: \(kinds.count > 3 ? "\(kinds[0]), \(kinds[1]) and more" : kinds.dropLast().joined(separator: ", ") + " and " + kinds.last!)" }
        if !since.isEmpty { out.text += "." + since }
        return out
    }

    /// One of each thing, its latest first: a program that came back is not a new alert.
    private static func distinct(_ rows: [IncidentRecord]) -> [IncidentRecord] {
        var seen: Set<String> = []
        return rows.sorted { $0.startedAt > $1.startedAt }.filter { seen.insert($0.signature).inserted }
    }

    private struct Kind: Hashable { let one: String, many: String }
    private static func kind(_ r: IncidentRecord) -> Kind {
        switch r.templateKey {
        case "security.persistenceNew": Kind(one: "new startup item", many: "new startup items")
        case "security.unexpectedListener", "security.devServerExposed": Kind(one: "app open to your network", many: "apps open to your network")
        case "security.exposedService", "security.exposedServiceRisky": Kind(one: "shared feature", many: "shared features")
        case "security.filevaultOff", "security.sipOff", "security.gatekeeperOff", "security.firewallOff", "security.autoLoginOn", "security.guestOn": Kind(one: "protection that was off", many: "protections that were off")
        case "security.insecureWifi", "network.lan.gatewayMAC": Kind(one: "network warning", many: "network warnings")
        case let k where k.hasPrefix("around."): Kind(one: "stranger or tracker", many: "strangers or trackers")
        case "security.suspectProcess", "security.unsignedApp": Kind(one: "unusual app", many: "unusual apps")
        case let k where k.hasPrefix("addons."): Kind(one: "add-on to look at", many: "add-ons to look at")
        case let k where k.hasPrefix("apps."): Kind(one: "app to look at", many: "apps to look at")
        case "security.connFlagged": Kind(one: "flagged connection", many: "flagged connections")
        case let k where k.hasPrefix("ai."): Kind(one: "AI alert", many: "AI alerts")
        default: Kind(one: "other alert", many: "other alerts")
        }
    }

    private static func name(_ r: IncidentRecord) -> String {
        if r.templateKey == "security.impersonation" { return "A fake \(r.context["brand"] ?? "app")" }
        let live = Incident(category: r.category, severity: r.severity, detectorID: r.detectorID, templateKey: r.templateKey, context: r.context, signature: r.signature, startedAt: r.startedAt)
        return AlertText.make(AlertGroup(id: r.signature, incidents: [live])).title
    }
}
