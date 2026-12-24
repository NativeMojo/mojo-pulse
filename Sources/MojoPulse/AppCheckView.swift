import SwiftUI
import AppKit
import UniformTypeIdentifiers

extension Notification.Name {
    /// Open (or re-target) the App Check window on a file. object: URL.
    /// Posted by every entry door — Security row, menu-bar drop, Services,
    /// Open With, the Downloads watcher notification, and process rows.
    static let pulseAppCheck = Notification.Name("mojopulse.appCheck")
}

// MARK: - Menu-bar drop target

/// Transparent overlay for the menu-bar status button: accepts file drags
/// (opening App Check on the dropped file) while passing clicks through to
/// the button untouched. Drag-destination discovery honors
/// `registerForDraggedTypes` on subviews independently of `hitTest`, so
/// returning nil here removes the overlay from click routing only.
final class AppCheckDropView: NSView {
    var onDropURL: ((URL) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        fileURL(from: sender) != nil ? .copy : []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let url = fileURL(from: sender) else { return false }
        onDropURL?(url)
        return true
    }

    private func fileURL(from info: NSDraggingInfo) -> URL? {
        NSURL(from: info.draggingPasteboard) as URL?
    }
}

// MARK: - Model

/// Orchestrates the engine's readers off-main and publishes each section as
/// it lands (progressive fill), then computes the verdict once everything
/// needed is in. Re-targeting mid-check is safe: a token guards stale writes.
@MainActor
final class AppCheckModel: ObservableObject {
    enum Phase: Equatable { case empty, checking, loaded, failed(String) }
    enum Tab: String, CaseIterable, Identifiable {
        case overview = "Overview", identity = "Identity", privacy = "Privacy"
        case inside = "Inside", network = "Network"
        var id: String { rawValue }
    }

    @Published private(set) var phase: Phase = .empty
    @Published var tab: Tab = .overview
    @Published private(set) var target: AppCheckTarget?
    @Published private(set) var signing: AppCheckSigning?
    @Published private(set) var integrity: AppCheckIntegrity?
    @Published private(set) var gatekeeper: AppCheckGatekeeper?
    @Published private(set) var quarantine: AppCheckQuarantine?
    @Published private(set) var quarantineLoaded = false
    @Published private(set) var caps: AppCheckCapabilities?
    @Published private(set) var inside: AppCheckInside?
    @Published private(set) var network: AppCheckNetworkInfo?
    @Published private(set) var sha256: String?
    @Published private(set) var running: AppCheckRunning?
    @Published private(set) var runningLoaded = false
    @Published private(set) var verdict: AppCheckVerdict?
    @Published private(set) var seller: AppStoreLookup.Outcome?
    /// Set when the report is about a payload found inside a disk image.
    @Published private(set) var container: AppCheckContainer?
    /// Captured once when the target lands — for dmg payloads the mount is
    /// gone by render time, so a live NSWorkspace lookup would come up blank.
    @Published private(set) var iconImage: NSImage?

    private var runToken = UUID()

    func reset() {
        runToken = UUID()
        phase = .empty
        clearSections()
    }

    private func clearSections() {
        target = nil; signing = nil; integrity = nil; gatekeeper = nil
        quarantine = nil; quarantineLoaded = false; caps = nil; inside = nil
        network = nil; sha256 = nil; running = nil; runningLoaded = false
        verdict = nil; seller = nil; container = nil; iconImage = nil
        tab = .overview
    }

    func check(url: URL) {
        let token = UUID()
        runToken = token
        clearSections()
        phase = .checking

        Task.detached(priority: .userInitiated) { [weak self] in
            guard var resolvedTarget = AppCheckEngine.resolve(url: url) else {
                await MainActor.run { [weak self] in
                    guard let self, self.runToken == token else { return }
                    self.phase = .failed("That can't be checked — drop an app, installer, disk image, or executable.")
                }
                return
            }

            // Disk images: the report is really about the app inside. Mount
            // read-only and invisible (nothing opens, nothing runs), retarget
            // to the payload, and keep the image as context. Falls back to a
            // container-only report when there's nothing inspectable inside.
            var containerInfo: AppCheckContainer?
            var mount: String?
            var fingerprintURL: URL?
            if resolvedTarget.kind == .dmg {
                await MainActor.run { [weak self] in
                    guard let self, self.runToken == token else { return }
                    self.target = resolvedTarget
                    self.iconImage = NSWorkspace.shared.icon(forFile: resolvedTarget.url.path)
                    self.phase = .loaded
                }
                if let (m, payloadURL) = AppCheckEngine.dmgAttach(url) {
                    if let payloadURL, let inner = AppCheckEngine.resolve(url: payloadURL) {
                        mount = m
                        containerInfo = AppCheckEngine.container(forDMG: url)
                        fingerprintURL = url
                        resolvedTarget = inner
                    } else {
                        AppCheckEngine.dmgDetach(m)
                    }
                }
            }

            let resolved = resolvedTarget
            let container = containerInfo
            await MainActor.run { [weak self] in
                guard let self, self.runToken == token else { return }
                self.target = resolved
                self.container = container
                self.iconImage = NSWorkspace.shared.icon(forFile: resolved.url.path)
                self.phase = .loaded
            }

            enum Part: Sendable {
                case signing(AppCheckSigning)
                case integrity(AppCheckIntegrity)
                case gatekeeper(AppCheckGatekeeper)
                case quarantine(AppCheckQuarantine?)
                case capsNet(AppCheckCapabilities, AppCheckNetworkInfo)
                case inside(AppCheckInside)
                case sha(String?)
                case running(AppCheckRunning?)
            }

            var gotSigning: AppCheckSigning?
            var gotIntegrity: AppCheckIntegrity?
            var gotGatekeeper: AppCheckGatekeeper?
            var gotQuarantine: AppCheckQuarantine?
            var gotCaps: AppCheckCapabilities?
            var gotInside: AppCheckInside?
            var gotRunning: AppCheckRunning?

            await withTaskGroup(of: Part.self) { group in
                group.addTask { .signing(AppCheckEngine.signing(resolved)) }
                group.addTask { .integrity(AppCheckEngine.integrity(resolved)) }
                group.addTask { .gatekeeper(AppCheckEngine.gatekeeper(resolved)) }
                group.addTask { .quarantine(AppCheckEngine.quarantine(resolved)) }
                group.addTask {
                    let c = AppCheckEngine.capabilities(resolved)
                    return .capsNet(c, AppCheckEngine.network(resolved, caps: c))
                }
                group.addTask { .inside(AppCheckEngine.inside(resolved)) }
                // Container flow: the fingerprint worth looking up is the
                // downloaded dmg itself, not the app buried inside it.
                let fingerprint = fingerprintURL
                group.addTask {
                    if let fingerprint { return .sha(AppCheckEngine.sha256(file: fingerprint)) }
                    return .sha(AppCheckEngine.sha256(resolved))
                }
                group.addTask { .running(AppCheckEngine.running(resolved)) }

                for await part in group {
                    switch part {
                    case .signing(let v): gotSigning = v
                    case .integrity(let v): gotIntegrity = v
                    case .gatekeeper(let v): gotGatekeeper = v
                    case .quarantine(let v): gotQuarantine = v
                    case .capsNet(let c, _): gotCaps = c
                    case .inside(let v): gotInside = v
                    case .running(let v): gotRunning = v
                    case .sha: break
                    }
                    await MainActor.run { [weak self] in
                        guard let self, self.runToken == token else { return }
                        switch part {
                        case .signing(let v): self.signing = v
                        case .integrity(let v): self.integrity = v
                        case .gatekeeper(let v): self.gatekeeper = v
                        case .quarantine(let v): self.quarantine = v; self.quarantineLoaded = true
                        case .capsNet(let c, let n): self.caps = c; self.network = n
                        case .inside(let v): self.inside = v
                        case .sha(let v): self.sha256 = v
                        case .running(let v): self.running = v; self.runningLoaded = true
                        }
                    }
                }
            }

            guard let s = gotSigning, let i = gotIntegrity, let g = gotGatekeeper,
                  let c = gotCaps, let ins = gotInside else { return }
            // For payload-in-container reports the download's freshness lives
            // on the dmg's quarantine, not the (usually unstamped) inner app.
            let verdict = AppCheckEngine.verdict(
                target: resolved, signing: s, integrity: i, gatekeeper: g,
                quarantine: container?.quarantine ?? gotQuarantine, caps: c, inside: ins, running: gotRunning
            )
            await MainActor.run { [weak self] in
                guard let self, self.runToken == token else { return }
                self.verdict = verdict
            }

            // App Store apps: confirm the seller from Apple's catalog (the
            // existing on-demand check, run automatically here).
            if case .macAppStore = s.trust.label, let bundleID = resolved.bundleID {
                let outcome = await AppStoreLookup.verify(bundleID: bundleID)
                await MainActor.run { [weak self] in
                    guard let self, self.runToken == token else { return }
                    self.seller = outcome
                }
            }

            // Every reader is done (and the icon captured) — the mount can
            // go. Deliberately NOT token-gated: this task owns the mount and
            // must release it even if the user re-targeted mid-check.
            if let mount { AppCheckEngine.dmgDetach(mount) }
        }
    }
}

// MARK: - View

struct AppCheckView: View {
    @StateObject private var model: AppCheckModel
    @State private var dropTargeted = false
    let initialURL: URL?
    /// Shows a check someone else runs, as the full report behind the App Check
    /// page: that page then owns what is being checked.
    private let borrowed: Bool

    init(initialURL: URL? = nil, model: AppCheckModel? = nil) {
        self.initialURL = initialURL
        borrowed = model != nil
        _model = StateObject(wrappedValue: model ?? AppCheckModel())
    }

    var body: some View {
        Group {
            switch model.phase {
            case .empty:
                emptyState
            case .failed(let message):
                failedState(message)
            case .checking, .loaded:
                report
            }
        }
        .padding(16)
        .frame(minWidth: 560, minHeight: 620)
        .overlay(dropHighlight)
        .onDrop(of: [UTType.fileURL], isTargeted: $dropTargeted) { providers in
            handleDrop(providers)
        }
        .onAppear { if let url = initialURL { model.check(url: url) } }
        .onReceive(NotificationCenter.default.publisher(for: .pulseAppCheck)) { note in
            if !borrowed, let url = note.object as? URL { model.check(url: url) }
        }
    }

    @ViewBuilder
    private var dropHighlight: some View {
        if dropTargeted {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.8), style: StrokeStyle(lineWidth: 2, dash: [7]))
                .background(RoundedRectangle(cornerRadius: 14).fill(Color.accentColor.opacity(0.06)))
                .allowsHitTesting(false)
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else { return false }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) { item, _ in
            var url: URL?
            if let data = item as? Data {
                url = URL(dataRepresentation: data, relativeTo: nil)
            } else if let u = item as? URL {
                url = u
            }
            guard let url else { return }
            Task { @MainActor in model.check(url: url) }
        }
        return true
    }

    // MARK: Empty / failed

    private var emptyState: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                Image(systemName: "arrow.down.doc")
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(.tertiary)
                    .padding(.bottom, 6)
                Text("Check an app before you open it")
                    .font(.title3.weight(.semibold))
                Text("Drop an app, installer, disk image, or any file. Pulse reads who signed it, what Apple thinks of it, and what it can access — the file is never launched.")
                    .font(.callout).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 400)
                Button("Choose a File…") { chooseFile() }
                    .buttonStyle(.borderedProminent)
                    .padding(.top, 10)
                runningAppsMenu
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.15), style: StrokeStyle(lineWidth: 1.5, dash: [7]))
            )
            Text("Nothing is run, changed, or sent anywhere. The report stays on your Mac.")
                .font(.caption).foregroundStyle(.tertiary)
                .padding(.top, 12)
        }
    }

    private var runningAppsMenu: some View {
        Menu("…or check an app that's running now") {
            ForEach(runningApps(), id: \.0) { name, url in
                Button(name) { model.check(url: url) }
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .padding(.top, 2)
    }

    private func runningApps() -> [(String, URL)] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app in
                guard let url = app.bundleURL else { return nil }
                return (app.localizedName ?? url.deletingPathExtension().lastPathComponent, url)
            }
            .sorted { $0.0.localizedCaseInsensitiveCompare($1.0) == .orderedAscending }
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose an app, installer, disk image, or executable to check"
        if panel.runModal() == .OK, let url = panel.url {
            model.check(url: url)
        }
    }

    private func failedState(_ message: String) -> some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: "questionmark.folder").font(.system(size: 38)).foregroundStyle(.tertiary)
            Text("Couldn't check that").font(.title3.weight(.semibold))
            Text(message).font(.callout).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).frame(maxWidth: 380)
            Button("Try another file…") { model.reset() }
                .buttonStyle(.bordered)
                .padding(.top, 8)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Report

    private var report: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Picker("", selection: $model.tab) {
                ForEach(AppCheckModel.Tab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.top, 12)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 10) {
                    switch model.tab {
                    case .overview: overviewTab
                    case .identity: identityTab
                    case .privacy: privacyTab
                    case .inside: insideTab
                    case .network: networkTab
                    }
                }
                .padding(.top, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            if let icon = model.iconImage {
                Image(nsImage: icon)
                    .resizable().frame(width: 48, height: 48)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(model.target?.displayName ?? "Checking…")
                    .font(.headline.weight(.bold))
                    .lineLimit(1)
                Text(headerSubtitle)
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            verdictPill
        }
    }

    private var headerSubtitle: String {
        guard let t = model.target else { return "" }
        var parts = [t.kind.rawValue]
        if let size = model.inside?.bundleSizeBytes ?? t.flatSizeBytes {
            parts.append(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
        }
        if let v = t.version { parts.append("Version \(v)") }
        if let c = model.container {
            parts.append("inside \(c.fileName)")
        } else {
            parts.append(compactPath(t.url.deletingLastPathComponent().path))
        }
        return parts.joined(separator: " · ")
    }

    private func compactPath(_ path: String) -> String {
        path.hasPrefix(NSHomeDirectory()) ? "~" + path.dropFirst(NSHomeDirectory().count) : path
    }

    @ViewBuilder
    private var verdictPill: some View {
        if let v = model.verdict {
            Text(v.tier.pill)
                .font(.caption.weight(.bold))
                .foregroundStyle(tierColor(v.tier))
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Capsule().fill(tierColor(v.tier).opacity(0.15)))
                .overlay(Capsule().strokeBorder(tierColor(v.tier).opacity(0.35), lineWidth: 0.5))
        } else {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Checking").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func tierColor(_ tier: AppCheckTier) -> Color {
        switch tier {
        case .trustworthy: return SeverityColors.good
        case .caution: return SeverityColors.watch
        case .risky: return SeverityColors.issue
        }
    }

    private func weightColor(_ w: AppCheckReason.Weight) -> Color {
        switch w {
        case .good: return SeverityColors.good
        case .info: return SeverityColors.info
        case .warn: return SeverityColors.watch
        case .bad: return SeverityColors.issue
        }
    }

    // MARK: Overview tab

    @ViewBuilder
    private var overviewTab: some View {
        if let v = model.verdict {
            Text(v.sentence)
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if !v.chips.isEmpty {
                HStack(spacing: 6) {
                    ForEach(v.chips, id: \.label) { chip in
                        Text(chip.label)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(weightColor(chip.weight))
                            .padding(.horizontal, 9).padding(.vertical, 3)
                            .background(RoundedRectangle(cornerRadius: 7).fill(weightColor(chip.weight).opacity(0.12)))
                    }
                }
            }

            sectionLabel("Why")
            ForEach(v.reasons) { reason in
                reasonRow(reason)
            }
            if let c = model.container {
                reasonRow(AppCheckReason(
                    weight: .info,
                    text: "Checked \(model.target?.displayName ?? "the app") inside \(c.fileName) — nothing was opened or run",
                    tab: "Identity"))
            }

            if let sha = model.sha256 {
                HStack(spacing: 8) {
                    Text("SHA-256").font(.caption).foregroundStyle(.secondary)
                    Text(sha.prefix(16) + "…").font(.caption.monospaced()).textSelection(.enabled)
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(sha, forType: .string)
                    } label: { Image(systemName: "doc.on.doc").font(.caption2) }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .help("Copy the full hash")
                    Spacer()
                    Button("Check on VirusTotal") { openVirusTotal(sha) }
                        .buttonStyle(.link).font(.caption)
                        .help("Opens virustotal.com in your browser — nothing is uploaded")
                }
                .padding(.top, 6)
            }
        } else {
            VStack(spacing: 10) {
                ProgressView()
                Text("Reading trust signals…").font(.callout).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 40)
        }
    }

    private func reasonRow(_ reason: AppCheckReason) -> some View {
        Button {
            if let tabName = reason.tab, let tab = AppCheckModel.Tab(rawValue: tabName) {
                model.tab = tab
            }
        } label: {
            HStack(spacing: 9) {
                Text(reasonIcon(reason.weight))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(weightColor(reason.weight))
                    .frame(width: 16)
                Text(reason.text)
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                if let tab = reason.tab {
                    Text("\(tab) ›").font(.caption2).foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowButtonStyle())
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.primary.opacity(0.04)))
    }

    private func reasonIcon(_ w: AppCheckReason.Weight) -> String {
        switch w {
        case .good: return "✓"
        case .info: return "ℹ"
        case .warn: return "!"
        case .bad: return "✕"
        }
    }

    private func openVirusTotal(_ sha: String) {
        if let url = URL(string: "https://www.virustotal.com/gui/file/\(sha)") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Identity tab

    @ViewBuilder
    private var identityTab: some View {
        card("Who made it") {
            if let s = model.signing {
                kv("Signed by", s.trust.label.display)
                if let team = s.trust.teamID { kv("Team ID", team, mono: true) }
                kv("Distribution", distributionLabel(s.trust.label))
                if let id = model.target?.bundleID ?? s.identifier { kv("Bundle ID", id, mono: true) }
                if let when = s.signedOn { kv("Signed on", when) }
                if !s.chain.isEmpty {
                    kv("Certificate chain", s.chain.joined(separator: " → "))
                }
                sellerRow
            } else {
                loadingRow
            }
        }
        card("Apple's checks") {
            if let s = model.signing {
                // Stapled ticket OR Gatekeeper's "Notarized …" source — a
                // missing staple alone doesn't mean un-notarized.
                let notarized = s.trust.notarized
                    || (model.gatekeeper?.saysNotarized ?? false)
                kv("Notarized", notarized ? "Yes — Apple scanned it for malware" : "No",
                   color: notarized ? SeverityColors.good : nil)
            }
            if let i = model.integrity {
                kv("Signature", i.detail,
                   color: i.intact == true ? SeverityColors.good : (i.intact == false ? SeverityColors.issue : nil))
            }
            if let g = model.gatekeeper {
                kv("Gatekeeper",
                   g.accepted == true ? "Would open normally" : (g.accepted == false ? "Would block it" : g.sourceNote),
                   color: g.accepted == false ? SeverityColors.issue : nil)
            }
            if let s = model.signing {
                kv("Hardened runtime", s.trust.hardenedRuntime ? "On" : "Off")
            }
            // With a container, the download story belongs to the dmg card.
            if model.quarantineLoaded, model.container == nil {
                if let q = model.quarantine {
                    kv("Downloaded", quarantineLine(q))
                } else {
                    kv("Quarantine", "Not quarantined — not a fresh download")
                }
            }
        }
        if let c = model.container {
            card("The disk image it came in") {
                kv("File", c.fileName, mono: true)
                if let size = c.sizeBytes {
                    kv("Size", ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
                }
                kv("Image signature", c.imageSigner == "Unsigned"
                   ? "None — common; the app inside carries the signature"
                   : c.imageSigner)
                if let q = c.quarantine {
                    kv("Downloaded", quarantineLine(q))
                }
            }
        }
    }

    @ViewBuilder
    private var sellerRow: some View {
        switch model.seller {
        case .found(let name, let seller):
            kv("App Store seller", "\(seller) (\(name))", color: SeverityColors.good)
        case .notFound:
            kv("App Store seller", "Not in Apple's catalog", color: SeverityColors.watch)
        case .failed, nil:
            EmptyView()
        }
    }

    private func distributionLabel(_ label: TrustLabel) -> String {
        switch label {
        case .apple: return "Part of macOS"
        case .developerID: return "Direct download (Developer ID)"
        case .macAppStore: return "Mac App Store"
        case .adhoc: return "Ad-hoc signed — no distribution identity"
        case .unsigned: return "Unsigned"
        case .unknown: return "Unknown"
        }
    }

    private func quarantineLine(_ q: AppCheckQuarantine) -> String {
        var parts: [String] = []
        if let when = q.when {
            let f = RelativeDateTimeFormatter()
            parts.append(f.localizedString(for: when, relativeTo: Date()))
        }
        if let host = q.sourceHost { parts.append("from \(host)") }
        else if let agent = q.agent { parts.append("via \(agent)") }
        parts.append(q.approved ? "— first-open check already passed" : "— macOS will verify it on first open")
        return parts.joined(separator: " ")
    }

    // MARK: Privacy tab

    @ViewBuilder
    private var privacyTab: some View {
        card("What it can ask for") {
            if let caps = model.caps {
                if caps.entries.isEmpty {
                    Text(model.target?.kind == .app
                         ? "Doesn't declare access to your camera, microphone, screen, or personal data."
                         : "No declared privacy access to read for this kind of file.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(caps.entries) { entry in
                        HStack(alignment: .top, spacing: 8) {
                            Text(entry.name)
                                .font(.caption.weight(entry.sensitive ? .semibold : .regular))
                                .foregroundStyle(entry.sensitive ? Color.primary : Color.secondary)
                            Spacer(minLength: 8)
                            Text(entry.reason ?? "No reason given")
                                .font(.caption)
                                .foregroundStyle(entry.reason == nil ? SeverityColors.watch : Color.secondary)
                                .multilineTextAlignment(.trailing)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, 1.5)
                    }
                }
            } else {
                loadingRow
            }
        }
        card("Sandbox") {
            if let caps = model.caps {
                switch caps.sandboxed {
                case true:
                    kv("App Sandbox", "On — macOS limits what it can touch", color: SeverityColors.good)
                case false:
                    kv("App Sandbox", "Off — it can attempt anything you can")
                default:
                    kv("App Sandbox", "Unknown — no signature to read entitlements from")
                }
            }
        }
        Text("These are the app's own declarations — macOS still asks you the first time each one is used.")
            .font(.caption2).foregroundStyle(.tertiary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Inside tab

    @ViewBuilder
    private var insideTab: some View {
        card("What's inside") {
            if let inside = model.inside {
                if !inside.architectures.isEmpty {
                    kv("Runs on", inside.architectures.joined(separator: " + "))
                }
                if let tech = inside.techStack { kv("Built with", tech) }
                if let size = inside.bundleSizeBytes {
                    kv("Size", ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
                }
                kv("XPC services", "\(inside.xpcServices)")
                kv("App extensions", "\(inside.appExtensions)")
                kv("Login items", inside.loginItems > 0 ? "\(inside.loginItems) — can run at login" : "None",
                   color: inside.loginItems > 0 ? SeverityColors.info : nil)
                kv("Privileged helpers", inside.privilegedHelpers > 0 ? "\(inside.privilegedHelpers) — installs with admin rights" : "None",
                   color: inside.privilegedHelpers > 0 ? SeverityColors.watch : nil)
            } else {
                loadingRow
            }
        }
        if let inside = model.inside, !inside.frameworks.isEmpty {
            card("Frameworks (\(inside.frameworks.count))") {
                Text(inside.frameworks.prefix(12).joined(separator: " · ")
                     + (inside.frameworks.count > 12 ? " · +\(inside.frameworks.count - 12) more" : ""))
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Network tab

    @ViewBuilder
    private var networkTab: some View {
        if model.runningLoaded, let r = model.running {
            card("Connected right now") {
                if r.connections.isEmpty {
                    Text("No active connections at the moment.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(r.connections) { conn in
                        HStack(spacing: 8) {
                            Text(conn.remote ?? "—").font(.caption.monospaced())
                            Spacer(minLength: 8)
                            Text(conn.proto + (conn.state.isEmpty ? "" : " · \(conn.state.lowercased())"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 1)
                    }
                }
                Button {
                    openInInspector(r)
                } label: {
                    HStack {
                        Text("Open in Process Inspector").font(.caption)
                        Spacer()
                        Text("›").foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(RowButtonStyle())
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
                .padding(.top, 4)
            }
        }
        card("Network access") {
            if let net = model.network {
                Text(net.accessNote).font(.caption)
            } else {
                loadingRow
            }
        }
        if let net = model.network {
            card(domainsTitle(net)) {
                if net.domains.isEmpty {
                    Text("No web domains found in the code.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(net.domains.prefix(20), id: \.domain) { row in
                        HStack(spacing: 8) {
                            Text(row.domain).font(.caption.monospaced()).textSelection(.enabled)
                            Spacer(minLength: 8)
                            if row.hits > 1 {
                                Text("×\(row.hits)").font(.caption2).foregroundStyle(.tertiary)
                            }
                        }
                        .padding(.vertical, 1)
                    }
                    if net.domains.count > 20 {
                        Text("+\(net.domains.count - 20) more")
                            .font(.caption2).foregroundStyle(.tertiary)
                    }
                }
                Text("Found by reading the app's code — possible destinations, not proof it connects."
                     + (net.truncated ? " Large binary — only the first part was scanned." : ""))
                    .font(.caption2).foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
        }
    }

    private func domainsTitle(_ net: AppCheckNetworkInfo) -> String {
        net.domains.isEmpty ? "In the app's code" : "In the app's code (\(net.domains.count))"
    }

    private func openInInspector(_ r: AppCheckRunning) {
        guard let t = model.target else { return }
        let proc = ProcInfo(
            pid: r.pid,
            name: t.displayName.replacingOccurrences(of: ".app", with: ""),
            path: t.executableURL?.path ?? t.url.path,
            cpuPercent: 0,
            memoryBytes: 0
        )
        NotificationCenter.default.post(name: .pulseInspectProcess, object: proc)
    }

    // MARK: Building blocks

    private func sectionLabel(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.caption2).foregroundStyle(.secondary).tracking(0.4)
            .padding(.top, 6)
    }

    private func card<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption2).foregroundStyle(.secondary).textCase(.uppercase).tracking(0.4)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(11)
        .cardSurface(cornerRadius: 10)
    }

    private func kv(_ label: String, _ value: String, mono: Bool = false, color: Color? = nil) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value)
                .font(mono ? .caption.monospaced() : .caption)
                .foregroundStyle(color ?? Color.primary)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 1.5)
    }

    private var loadingRow: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("Checking…").font(.caption).foregroundStyle(.secondary)
        }
    }
}
