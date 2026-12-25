import SwiftUI
import Charts
import UserNotifications

// MARK: - About

/// Compact, friendly "what is this app" window. Leads with the philosophy,
/// sketches what Pulse watches in three short lines, reassures on privacy,
/// and then gets out of the way — the same restraint the app itself practices.
/// Opened from Settings.
struct AboutView: View {
    private static let appIcon: NSImage = NSImage(named: "AppIcon") ?? NSApplication.shared.applicationIconImage

    private var versionLine: String {
        let info = Bundle.main.infoDictionary
        let v = info?["CFBundleShortVersionString"] as? String ?? "—"
        let b = info?["CFBundleVersion"] as? String ?? "—"
        return "Version \(v) (\(b))"
    }

    private let repoURL = URL(string: "https://github.com/NativeMojo/mojo-pulse")!

    /// What "Share…" hands to the macOS share sheet — the public landing page,
    /// which introduces Pulse and carries its own download + Homebrew CTAs. A
    /// friendlier destination for a friend than a raw GitHub releases list.
    /// Static so the popover footer's share (MenuBarController) shares the
    /// same link.
    static let shareURL = URL(string: "https://mojopulse.io")!

    /// The pre-filled note both share surfaces attach alongside the link.
    static let shareMessage = "I've been using Mojo Pulse to keep an eye on my Mac's health and security — thought you might like it too."

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(nsImage: Self.appIcon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 54, height: 54)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Mojo Pulse")
                        .font(.title2.weight(.semibold))
                    Text("A calm companion for your Mac")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Text("Pulse lives in your menu bar as a single dot. It stays quiet when everything's fine — and turns yellow or red only when something genuinely needs you. No dashboards to watch, no numbers to babysit.")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 10) {
                aboutRow(
                    "waveform.path.ecg",
                    "Health, watched",
                    "CPU, memory, thermals, disk, battery and network — so slowdowns and surprises don't catch you off guard."
                )
                aboutRow(
                    "lock.shield",
                    "Posture, quietly",
                    "Encryption, system protections, new startup items, exposed sharing, unsigned apps and risky Wi-Fi."
                )
                aboutRow(
                    "hand.raised",
                    "Yours alone",
                    "Everything stays on your Mac. No accounts, no tracking, no phoning home."
                )
            }

            Text("\u{201C}Incidents shout, vitals whisper.\u{201D}")
                .font(.callout.italic())
                .foregroundStyle(.secondary)

            Divider()

            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(versionLine)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    Text("© 2026 NativeMojo LLC · Apache 2.0")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                ShareLink(
                    "Share…",
                    item: Self.shareURL,
                    subject: Text("Mojo Pulse for your Mac"),
                    message: Text(Self.shareMessage)
                )
                .controlSize(.small)
                Button("View on GitHub") { NSWorkspace.shared.open(repoURL) }
                    .controlSize(.small)
            }
        }
        .padding(20)
        .frame(width: 380)
    }

    @ViewBuilder
    private func aboutRow(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.callout)
                .foregroundStyle(.tint)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(text)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Settings

/// A proper settings window (opened from the footer gear) grouping all the
/// controls Pulse actually offers — monitoring toggles, an immediate re-scan,
/// the read-only XProtect status with a Software Update shortcut, app updates,
/// and launch-at-login. Honest about what's privileged: forcing an XProtect
/// definitions update or scan needs admin rights / is macOS-scheduled.
struct SettingsView: View {
    @ObservedObject var settings: Settings
    @ObservedObject var loginItem: LoginItem
    @ObservedObject var security: SecurityCollector
    var notifications: NotificationManager?
    var ignoredCount: Int = 0
    var onCheckForUpdates: () -> Void = {}
    var onManageIgnored: () -> Void = {}

    /// macOS-side notification permission, so the row below the toggle can
    /// say "off in System Settings" instead of letting posts fail silently.
    @State private var notifAuthStatus: UNAuthorizationStatus?
    @State private var testSent = false

    private static let relative: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter(); f.unitsStyle = .full; return f
    }()
    private static let day: DateFormatter = {
        let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .none; return f
    }()

    /// Sidebar categories. The old single tall scroll was overloaded; these
    /// group the settings the way the user reaches for them.
    enum SettingsSection: String, CaseIterable, Identifiable {
        case general = "General"
        case monitoring = "Monitoring"
        case network = "Network"
        case protection = "Protection"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .general: return "gearshape"
            case .monitoring: return "waveform.path.ecg"
            case .network: return "wifi"
            case .protection: return "checkmark.shield"
            }
        }
    }

    @State private var section: SettingsSection? = .general

    var body: some View {
        NavigationSplitView {
            List(selection: $section) {
                ForEach(SettingsSection.allCases) { item in
                    Label(item.rawValue, systemImage: item.icon).tag(item)
                }
            }
            .navigationSplitViewColumnWidth(min: 150, ideal: 168, max: 200)
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text((section ?? .general).rawValue)
                        .font(.title2.weight(.semibold))
                    sectionContent
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(width: 680, height: 480)
    }

    @ViewBuilder
    private var sectionContent: some View {
        switch section ?? .general {
        case .general: generalSection
        case .monitoring: monitoringSection
        case .network: networkSection
        case .protection: protectionSection
        }
    }

    // MARK: Sections

    @ViewBuilder
    private var generalSection: some View {
        group("Menu bar icon") {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Icon style").font(.callout)
                    Text("How Pulse appears in the menu bar. Color always shows status.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Picker("", selection: $settings.menuBarIconStyle) {
                    ForEach(MenuBarIconStyle.allCases) { style in
                        Text(style.displayName).tag(style)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
            }
        }

        group("Startup") {
            toggleRow("Launch at login",
                      "Start Pulse automatically when you log in.",
                      Binding(get: { loginItem.isEnabled }, set: { loginItem.set($0) }))
            if loginItem.requiresApproval {
                Button("Approve in Login Items…") { open(IncidentTemplates.loginItemsURL) }
                    .controlSize(.small)
            }
        }

        group("App updates") {
            HStack(alignment: .firstTextBaseline) {
                Text("Mojo Pulse \(versionLine)")
                    .font(.callout)
                Spacer(minLength: 8)
                Button("Check for Updates…") { onCheckForUpdates() }
                    .controlSize(.small)
                    .fixedSize()
            }
        }
    }

    @ViewBuilder
    private var monitoringSection: some View {
        group("Monitoring") {
            toggleRow("Security monitoring",
                      "Watch posture, new startup items, listeners, and unsigned apps.",
                      $settings.securityMonitoringEnabled)
            toggleRow("Notifications",
                      "Alert you — and your Apple Watch — about red and security events.",
                      $settings.notificationsEnabled)
            notificationStatusRow
        }
        .task { await refreshNotifAuth() }
        // Re-query when Pulse regains focus — the user coming back from
        // System Settings should see the row flip to healthy immediately.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await refreshNotifAuth() }
        }

        group("Performance") {
            toggleRow("Runaway-process alerts",
                      "Warn when one app pegs a CPU core for over a minute.",
                      $settings.runawayAlertsEnabled)
        }

        group("Scanning") {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Pulse re-checks automatically every minute.")
                        .font(.callout)
                    Text(lastCheckedText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button("Re-scan now") { security.forceRescan() }
                    .controlSize(.small)
                    .fixedSize()
            }
        }
    }

    /// Delivery health for the Notifications toggle above. macOS decides once
    /// and never re-asks, so when it's off we name the exact toggle to flip
    /// (guided recovery — same pattern as Location for the Wi-Fi name), and
    /// when it's on we offer a one-click end-to-end test.
    @ViewBuilder
    private var notificationStatusRow: some View {
        if let notifications {
            if notifAuthStatus == .denied {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Image(systemName: "bell.slash.fill")
                                .font(.caption)
                                .foregroundStyle(SeverityColors.watch)
                            Text("Notifications are off for Mojo Pulse in System Settings.")
                                .font(.callout)
                        }
                        Text("macOS only asks once. Switch on “Allow notifications” under Notifications → Mojo Pulse — alerts start working immediately.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Button("Open Notification Settings") { NotificationManager.openNotificationSettings() }
                        .controlSize(.small)
                        .fixedSize()
                }
            } else if notifAuthStatus == .notDetermined {
                HStack(alignment: .firstTextBaseline) {
                    Text("macOS hasn't asked for permission yet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Button("Enable notifications") {
                        notifications.requestAuthorization()
                        Task {
                            try? await Task.sleep(nanoseconds: 1_500_000_000)
                            await refreshNotifAuth()
                        }
                    }
                    .controlSize(.small)
                    .fixedSize()
                }
            } else {
                HStack(alignment: .firstTextBaseline) {
                    Text("Check the whole delivery path — the test should appear as a banner.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Button(testSent ? "Sent ✓" : "Send test notification") {
                        notifications.postTest()
                        testSent = true
                        Task {
                            try? await Task.sleep(nanoseconds: 2_500_000_000)
                            testSent = false
                        }
                    }
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(testSent)
                }
            }
        }
    }

    private func refreshNotifAuth() async {
        guard let notifications else { return }
        notifAuthStatus = await notifications.authorizationStatus()
    }

    @ViewBuilder
    private var networkSection: some View {
        group("Connection alerts") {
            toggleRow("Watch where apps connect",
                      "Alert if an app keeps a connection to a server flagged as an attacker or abuser, and quietly note when an app first talks to a new country. Checks destination addresses (public IPs only, never content) against mojoverify; results are cached on this Mac. Off by default.",
                      $settings.connectionAlertsEnabled)
        }

        group("Network sentinel") {
            toggleRow("Watch for network degradation",
                      "Passively learns this network's usual latency, loss, and queueing from tiny pings (~2 MB/day) and quietly flags when things drift well above it — before \u{201C}slow\u{201D} becomes \u{201C}down\u{201D}. Nothing leaves your Mac beyond the pings.",
                      $settings.sentinelEnabled)
            if settings.sentinelEnabled {
                toggleRow("Pause on battery",
                          "Skip sentinel probes while running on battery power.",
                          $settings.sentinelPauseOnBattery)
            }
        }

        group("Network watch") {
            toggleRow("Watch the local network",
                      "Quietly inventory the devices on your Wi-Fi and alert if your router's hardware address changes (a sign of an attack). No extra permissions, nothing leaves your Mac.",
                      $settings.lanWatchEnabled)
            if settings.lanWatchEnabled {
                toggleRow("Alert me about new devices",
                          "Flag a card when a device you haven't seen joins. Off by default — noisy on busy, guest, or public networks.",
                          $settings.lanNewDeviceAlertsEnabled)
                toggleRow("Identify devices (names & types)",
                          "Use Bonjour to label devices (e.g. “Living Room Apple TV”). Asks once for Local Network access; off = vendor names only.",
                          $settings.lanIdentifyEnabled)
                toggleRow("Allow active device probing",
                          "Lets you run an on-demand scan on a device you pick — to identify what it is. Unlike everything else, this connects directly to that device. One at a time, only when you click, with a warning first. Use only on networks you own. Off by default.",
                          $settings.lanActiveProbeEnabled)
            }
        }

        group("Network visibility") {
            toggleRow("Show paired Bluetooth devices",
                      "List the Bluetooth devices paired with this Mac in the Network Visibility panel, so unexpected pairings stand out. Asks once for Bluetooth access; off by default.",
                      $settings.bluetoothInventoryEnabled)
        }
    }

    @ViewBuilder
    private var protectionSection: some View {
        group("App Check") {
            toggleRow("Offer to check new downloads",
                      "When a new app, installer, or disk image lands in Downloads, offer a trust report before you open it — who signed it, what Apple's checks say, what it can access. Asks once for Downloads-folder access; reports never leave your Mac.",
                      $settings.appCheckWatchDownloads)
            if settings.appCheckWatchDownloads {
                toggleRow("Also watch the Desktop",
                          "Extend the same offer to files saved on your Desktop. Asks once for Desktop access.",
                          $settings.appCheckWatchDesktop)
            }
        }

        group("Malware protection (XProtect)") {
            infoRow("Definitions", definitionsText)
            infoRow("Automatic scans", autoScansText)
            HStack(alignment: .firstTextBaseline) {
                Text("macOS updates and runs XProtect automatically. Pulse only reads its status — it never asks for admin rights.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button("Software Update") { open(IncidentTemplates.softwareUpdateURL) }
                    .controlSize(.small)
                    .fixedSize()
            }
        }

        group("Ignored items") {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(ignoredCount == 0
                         ? "You're not ignoring anything."
                         : "\(ignoredCount) active mute rule\(ignoredCount == 1 ? "" : "s").")
                        .font(.callout)
                    Text("Review and lift anything you've muted or chosen to always ignore.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button("Manage…") { onManageIgnored() }
                    .controlSize(.small)
                    .fixedSize()
            }
        }
    }

    @ViewBuilder
    private func group<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .tracking(0.4)
            content()
        }
    }

    private func toggleRow(_ title: String, _ subtitle: String, _ binding: Binding<Bool>) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.callout)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: binding)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(.callout).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.callout)
        }
    }

    private func open(_ url: URL?) {
        if let url { NSWorkspace.shared.open(url) }
    }

    private var lastCheckedText: String {
        guard let last = security.lastScanAt else { return "Not yet run" }
        return "Last checked \(Self.relative.localizedString(for: last, relativeTo: Date()))"
    }

    private var definitionsText: String {
        let xp = security.current.xprotect
        guard let v = xp.definitionsVersion else { return "Unknown" }
        if let d = xp.definitionsDate {
            return "v\(v) · \(Self.day.string(from: d))"
        }
        return "v\(v)"
    }

    private var autoScansText: String {
        switch security.current.xprotect.automaticScans {
        case .some(true): return "On"
        case .some(false): return "Off"
        case .none: return "Unknown"
        }
    }

    private var versionLine: String {
        let info = Bundle.main.infoDictionary
        return info?["CFBundleShortVersionString"] as? String ?? "—"
    }
}

// MARK: - Top processes

/// Live "what's eating my Mac" panel: donut charts + breakdowns of the top
/// processes by CPU and by memory. Pull-only (opened from the Vitals header),
/// so it's never nagging. Reads the same `ps`-backed snapshot the incident
/// attribution uses.
struct ProcessesView: View {
    @ObservedObject var processes: ProcessCollector
    @ObservedObject var system: SystemCollector
    var onShowAllProcesses: () -> Void = {}

    @State private var selected: ProcInfo?

    private struct Slice: Identifiable {
        let id: String
        let name: String
        let value: Double
        let display: String
        let color: Color
        var proc: ProcInfo? = nil
        /// Processes folded into this slice (an app plus its helpers). 1 for
        /// standalone processes; 0 for aggregate slices (Other/Free).
        var memberCount: Int = 0
    }

    private static let palette: [Color] = [.blue, .green, .orange, .purple, .pink]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 11) {
                Image(systemName: "gauge.with.dots.needle.67percent")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Top processes")
                        .font(.title3.weight(.semibold))
                    Text("Live, from macOS's own process table")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            chartSection("CPU", cpuSlices, center: cpuCenter)
            chartSection("Memory", memorySlices, center: memoryCenter)

            Divider()

            HStack {
                Text("CPU is a share of one core, so a multithreaded app can exceed 100%.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button("All processes") { onShowAllProcesses() }
                    .controlSize(.small)
                    .fixedSize()
            }
        }
        .padding(20)
        .frame(width: 440)
        .onChange(of: selected) { _, proc in
            // Clicking a slice opens the shared Process Inspector window
            // (live, re-targetable) instead of the old snapshot sheet.
            guard let proc else { return }
            NotificationCenter.default.post(name: .pulseInspectProcess, object: proc)
            selected = nil
        }
    }

    /// One legend entry. Real processes (those carrying a `proc`) are clickable
    /// to open the detail sheet; aggregate slices ("Other", "Free") are not.
    /// Layout is identical either way — only a tap target + link cursor are added.
    @ViewBuilder
    private func legendRow(_ s: Slice) -> some View {
        let row = HStack(spacing: 8) {
            Circle().fill(s.color).frame(width: 8, height: 8)
            Text(s.name).font(.caption).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 6)
            Text(s.display).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
        if let proc = s.proc {
            row
                .contentShape(Rectangle())
                .pointerStyle(.link)
                .onTapGesture { selected = proc }
                .help(s.memberCount > 1
                      ? "\(s.name) and \(s.memberCount - 1) helper processes, combined — click to inspect the main process"
                      : "Click to inspect")
        } else {
            row
        }
    }

    @ViewBuilder
    private func chartSection(_ title: String, _ slices: [Slice], center: (value: String, label: String)?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .tracking(0.4)
            if slices.isEmpty {
                Text("Gathering…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                HStack(alignment: .center, spacing: 16) {
                    ZStack {
                        Chart(slices) { s in
                            SectorMark(angle: .value("share", s.value),
                                       innerRadius: .ratio(0.62),
                                       angularInset: 1.5)
                                .foregroundStyle(s.color)
                                .cornerRadius(2)
                        }
                        .chartLegend(.hidden)
                        if let center {
                            VStack(spacing: 0) {
                                Text(center.value)
                                    .font(.callout.weight(.semibold).monospacedDigit())
                                Text(center.label)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .frame(width: 128, height: 128)

                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(slices) { s in
                            legendRow(s)
                        }
                    }
                }
            }
        }
    }

    private var cpuCenter: (value: String, label: String)? {
        ("\(ProcessInfo.processInfo.activeProcessorCount)", "cores")
    }

    private var memoryCenter: (value: String, label: String)? {
        let total = system.current.memoryTotalBytes
        guard total > 0 else { return nil }
        return (String(format: "%.0f GB", Double(total) / 1_073_741_824), "total")
    }

    // Slices come from the FOLDED groups (Chrome + its 100 helpers = one
    // "Google Chrome" slice — the same rollup the All Processes explorer
    // shows), so the chart matches how the user thinks about apps. Clicking a
    // slice inspects the tree's root process; the group total rides in `help`.

    private var cpuSlices: [Slice] {
        let top = processes.current.topGroupsByCPU
        guard !top.isEmpty else { return [] }
        var slices = top.enumerated().map { i, g in
            Slice(id: "cpu-\(g.root.pid)", name: g.name, value: max(g.cpuPercent, 0.1),
                  display: g.cpuDisplay, color: Self.palette[i % Self.palette.count],
                  proc: g.root, memberCount: g.count)
        }
        let other = processes.current.totalCPUPercent - top.reduce(0) { $0 + $1.cpuPercent }
        if other > 1 {
            slices.append(Slice(id: "cpu-other", name: "Other", value: other,
                                display: String(format: "%.0f%%", other), color: .gray))
        }
        return slices
    }

    private var memorySlices: [Slice] {
        let top = processes.current.topGroupsByMemory
        guard !top.isEmpty else { return [] }
        var slices = top.enumerated().map { i, g in
            Slice(id: "mem-\(g.root.pid)", name: g.name, value: Double(g.memoryBytes),
                  display: g.memoryDisplay, color: Self.palette[i % Self.palette.count],
                  proc: g.root, memberCount: g.count)
        }
        let used = system.current.memoryUsedBytes
        let total = system.current.memoryTotalBytes
        let topSum = top.reduce(UInt64(0)) { $0 + $1.memoryBytes }
        if used > topSum {
            let other = used - topSum
            slices.append(Slice(id: "mem-other", name: "Other apps", value: Double(other),
                                display: gb(other), color: Color.gray.opacity(0.6)))
        }
        if total > used {
            let free = total - used
            slices.append(Slice(id: "mem-free", name: "Free", value: Double(free),
                                display: gb(free), color: Color.gray.opacity(0.25)))
        }
        return slices
    }

    private func gb(_ bytes: UInt64) -> String {
        let g = Double(bytes) / 1_073_741_824
        return g >= 1 ? String(format: "%.1f GB", g) : String(format: "%.0f MB", Double(bytes) / 1_048_576)
    }
}

// MARK: - Malware protection info

/// Confidence panel for the malware-scan row. Makes explicit that Pulse isn't
/// a separate antivirus — it surfaces macOS's own built-in XProtect protection
/// — and shows current status + definitions version so the user can trust it.
struct MalwareProtectionView: View {
    @ObservedObject var security: SecurityCollector

    private var xp: XProtectStatus { security.current.xprotect }

    private static let dateTime: DateFormatter = {
        let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .short; return f
    }()
    private static let day: DateFormatter = {
        let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .none; return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 11) {
                Image(systemName: headerIcon)
                    .font(.title2)
                    .foregroundStyle(headerColor)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Malware protection")
                        .font(.title3.weight(.semibold))
                    Text(headerSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Text("Mojo Pulse doesn't run its own antivirus. This reflects macOS's built-in protection — Apple's XProtect — which scans quietly in the background and removes known threats automatically. Pulse just surfaces what it's already doing, which macOS normally keeps out of sight.")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 8) {
                infoRow("clock", "Last scan", lastScanText)
                infoRow("shield.lefthalf.filled", "Definitions", definitionsText)
                infoRow("arrow.triangle.2.circlepath", "Schedule", "macOS scans automatically, several times a day.")
            }

            if !xp.detections.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text("Flagged by macOS")
                        .font(.subheadline.weight(.semibold))
                    ForEach(xp.detections.prefix(5), id: \.key) { d in
                        Text("• \(d.plugin) — \(d.status) · \(Self.dateTime.string(from: d.date))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            Divider()

            HStack(alignment: .center, spacing: 8) {
                Text("Encryption, firewall, and other protections are checked separately by Pulse.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button("Security Settings") {
                    if let url = IncidentTemplates.privacySecurityURL {
                        NSWorkspace.shared.open(url)
                    }
                }
                .controlSize(.small)
                .fixedSize()
            }
        }
        .padding(20)
        .frame(width: 400)
    }

    private var headerIcon: String {
        if !xp.detections.isEmpty { return "exclamationmark.shield.fill" }
        if xp.foundNothing { return "checkmark.shield.fill" }
        return "shield"
    }

    private var headerColor: Color {
        if !xp.detections.isEmpty { return SeverityColors.watch }
        if xp.foundNothing { return SeverityColors.good }
        return SeverityColors.quiet
    }

    private var headerSubtitle: String {
        if !xp.detections.isEmpty {
            return xp.detections.count == 1 ? "1 item flagged by macOS" : "\(xp.detections.count) items flagged by macOS"
        }
        if xp.foundNothing { return "No threats found" }
        if !xp.available { return "Scan history needs an admin account" }
        return "Checking…"
    }

    private var lastScanText: String {
        guard let last = xp.lastScan else {
            return xp.available ? "No recent scan recorded" : "Unavailable (needs an admin account)"
        }
        return Self.dateTime.string(from: last)
    }

    private var definitionsText: String {
        guard let v = xp.definitionsVersion else { return "Unknown" }
        if let d = xp.definitionsDate {
            return "v\(v) · updated \(Self.day.string(from: d))"
        }
        return "v\(v)"
    }

    @ViewBuilder
    private func infoRow(_ icon: String, _ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Security posture detail

/// The click-through panel behind the "Security posture" row: every on-device
/// check Pulse performs, with a clear on/off status and plain-language naming.
/// Reassures when all is well and itemizes what to look at when it isn't.
struct SecurityPostureView: View {
    @ObservedObject var security: SecurityCollector
    @ObservedObject var settings: Settings
    var onShowPorts: () -> Void = {}

    private var s: SecuritySnapshot { security.current }

    private var problemCount: Int {
        guard s.scanned else { return 0 }
        var n = 0
        for state in [s.fileVault, s.sip, s.gatekeeper, s.firewall, s.autoLogin, s.guestAccount] where state == .problem {
            n += 1
        }
        n += s.exposedServices.count + s.suspectProcesses.count
        n += s.unexpectedListeners.count + s.newPersistenceItems.count
        return n
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 11) {
                Image(systemName: headerIcon)
                    .font(.title2)
                    .foregroundStyle(headerColor)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Security posture")
                        .font(.title3.weight(.semibold))
                    Text(headerSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Text("These are on-device checks Pulse runs against your Mac's own security settings and running software. Nothing leaves your Mac — no accounts, no cloud, no tracking.")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 8) {
                postureItem("lock.fill", "Disk encryption (FileVault)", s.fileVault, okLabel: "On", problemLabel: "Off")
                postureItem("checkmark.seal", "System Integrity Protection", s.sip, okLabel: "Enabled", problemLabel: "Disabled")
                postureItem("hand.raised", "Gatekeeper", s.gatekeeper, okLabel: "Enabled", problemLabel: "Disabled")
                postureItem("lock.shield", "Firewall", s.firewall, okLabel: "On", problemLabel: "Off")
                postureItem("person.badge.key", "Automatic login", s.autoLogin, okLabel: "Off", problemLabel: "On")
                postureItem("person.2.slash", "Guest account", s.guestAccount, okLabel: "Off", problemLabel: "On")
            }

            Divider()

            VStack(spacing: 8) {
                countItem("network", "Remote sharing exposed", s.exposedServices.count)
                countItem("exclamationmark.triangle", "Suspect processes", s.suspectProcesses.count)
                countItem("dot.radiowaves.left.and.right", "Unexpected listeners",
                          s.unexpectedListeners.count, action: onShowPorts)
                countItem("clock.arrow.circlepath", "New startup items", s.newPersistenceItems.count)
            }

            Divider()

            HStack(alignment: .center, spacing: 8) {
                Text("Anything that needs attention also appears as a card in the popover.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button("Security Settings") {
                    if let url = IncidentTemplates.privacySecurityURL {
                        NSWorkspace.shared.open(url)
                    }
                }
                .controlSize(.small)
                .fixedSize()
            }
        }
        .padding(20)
        .frame(width: 400)
    }

    private var headerIcon: String {
        if !settings.securityMonitoringEnabled { return "shield.slash" }
        if !s.scanned { return "shield" }
        return problemCount == 0 ? "checkmark.shield.fill" : "exclamationmark.shield.fill"
    }

    private var headerColor: Color {
        if !settings.securityMonitoringEnabled || !s.scanned { return SeverityColors.quiet }
        return problemCount == 0 ? SeverityColors.good : SeverityColors.watch
    }

    private var headerSubtitle: String {
        if !settings.securityMonitoringEnabled { return "Monitoring is turned off" }
        if !s.scanned { return "Checking…" }
        if problemCount == 0 { return "All clear" }
        return problemCount == 1 ? "1 item to review" : "\(problemCount) items to review"
    }

    private func postureItem(_ icon: String, _ name: String, _ state: PostureState, okLabel: String, problemLabel: String) -> some View {
        let statusIcon: String
        let statusColor: Color
        let statusText: String
        switch state {
        case .ok:
            statusIcon = "checkmark.circle.fill"; statusColor = SeverityColors.good; statusText = okLabel
        case .problem:
            statusIcon = "exclamationmark.circle.fill"; statusColor = SeverityColors.watch; statusText = problemLabel
        case .unknown:
            statusIcon = "minus.circle"; statusColor = SeverityColors.quiet; statusText = "Unknown"
        }
        return HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(width: 18)
            Text(name)
                .font(.callout)
            Spacer(minLength: 8)
            Image(systemName: statusIcon)
                .font(.caption)
                .foregroundStyle(statusColor)
            Text(statusText)
                .font(.caption)
                .foregroundStyle(statusColor)
        }
    }

    @ViewBuilder
    private func countItem(_ icon: String, _ name: String, _ count: Int, action: (() -> Void)? = nil) -> some View {
        let ok = count == 0
        let row = HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(width: 18)
            Text(name)
                .font(.callout)
            Spacer(minLength: 8)
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.caption)
                .foregroundStyle(ok ? SeverityColors.good : SeverityColors.watch)
            Text(ok ? "None" : String(count))
                .font(.caption)
                .foregroundStyle(ok ? SeverityColors.good : SeverityColors.watch)
            if action != nil {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        if let action {
            Button(action: action) { row.contentShape(Rectangle()) }
                .buttonStyle(.plain)
        } else {
            row
        }
    }
}

// MARK: - VitalCell

// MARK: - Card action routing

/// Internal card-action route. `mojopulse://` action URLs never leave the app —
/// the event detail's primary button posts this and MenuBarController opens the
/// All Processes explorer. Pulse's own viewer beats bouncing the user to
/// Activity Monitor (it shows signer, posture, connections, trust).
extension Notification.Name {
    /// Open the All Processes explorer. `object` optionally carries a filter
    /// string (an executable path or process name) to narrow straight to one
    /// process — so an event can point at exactly what it flagged.
    static let pulseShowProcessViewer = Notification.Name("mojopulse.showProcessViewer")
    static let pulseShowAI = Notification.Name("mojopulse.showAI")
    static let pulseShowSpeedTest = Notification.Name("mojopulse.showSpeedTest")
    /// Open the Network Safety checklist window — the risky-network incident
    /// cards' "see the evidence" action.
    static let pulseShowNetworkSafety = Notification.Name("mojopulse.showNetworkSafety")
    /// Re-target an already-open explorer window to a new filter string.
    static let pulseSetProcessFilter = Notification.Name("mojopulse.setProcessFilter")
}

// MARK: - History views

// MARK: - Incident detail

/// Full details for one event (live or historical), redesigned around an
/// identity header, folded detail chips, and an actions row. Renders the same
/// What/Why copy the live card shows — from the persisted context, so a past
/// event still names the specific app — and lets the user investigate (Search
/// the web, Reveal, look up the App Store seller) and act (Quit, Ignore)
/// straight from history, not just while the card is live.
struct IncidentDetailView: View {
    let record: IncidentRecord
    /// When present, unlocks the per-signature Ignore rule (the same one the
    /// live card sets) for events that already resolved. nil hides it.
    var engine: DetectorEngine?
    /// How the hosting surface closes this view (window close / sheet
    /// dismissal). The view owns its footer bar — including Done — so the
    /// investigate verbs, Ignore menu, and Done live on one native row.
    var onClose: (() -> Void)? = nil
    @Environment(\.colorScheme) private var colorScheme
    @State private var now = Date()
    @State private var muteScope: DetectorEngine.MuteScope?
    private var ignored: Bool { muteScope != nil }
    @State private var quitPID: Int?
    @State private var seller: String?
    @State private var appIcon: NSImage?
    @State private var detailProc: ProcInfo?
    @State private var showQuitConfirm = false
    @State private var quitFailed = false

    private var copy: IncidentCopy { record.copy }
    private var tint: Color { SeverityColors.color(for: record.severity, fallbackQuiet: false) }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                header
                chipRow
                sections
                evidence
                if let action = copy.action { handleCallout(action) }
                if let primary = primaryAction { primaryButton(primary) }
            }
            .padding(18)
            Divider()
            footerBar
        }
        .frame(width: 400)
        .task { await resolve() }
        .onChange(of: detailProc) { _, proc in
            guard let proc else { return }
            NotificationCenter.default.post(name: .pulseInspectProcess, object: proc)
            detailProc = nil
        }
        .confirmationDialog("Quit \(subjectName)?", isPresented: $showQuitConfirm) {
            Button("Quit \(subjectName)", role: .destructive) { quit() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Unsaved changes in it may be lost.")
        }
        .alert("Couldn't quit \(subjectName)", isPresented: $quitFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("It likely belongs to another user or the system, which Pulse can't quit without elevated privileges.")
        }
    }

    // MARK: Header + chips

    private var header: some View {
        HStack(spacing: 13) {
            headerIcon
            VStack(alignment: .leading, spacing: 2) {
                Text(copy.title).font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(record.category.rawValue.capitalized) · \(statusText)")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Text(statusChip)
                .font(.caption2.weight(.medium))
                .foregroundStyle(record.isActive ? tint : Color.secondary)
                .padding(.horizontal, 9).padding(.vertical, 3)
                .background(Capsule().fill(record.isActive ? tint.opacity(0.14) : Color.secondary.opacity(0.12)))
        }
    }

    /// The real app icon when the event's subject resolves to a bundle (makes a
    /// specific app instantly recognizable); otherwise the Pulse mark, white on
    /// a SOLID severity tile — notification-icon language, one confident brand
    /// anchor instead of a washed-out glyph. SF glyph only as the last resort.
    @ViewBuilder
    private var headerIcon: some View {
        if let appIcon {
            Image(nsImage: appIcon)
                .resizable()
                .frame(width: 44, height: 44)
        } else if let mark = PulseMark.image {
            RoundedRectangle(cornerRadius: 11)
                .fill(tint)
                .frame(width: 44, height: 44)
                .overlay(
                    Image(nsImage: mark)
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 28, height: 28)
                        .foregroundStyle(.white)
                )
        } else {
            RoundedRectangle(cornerRadius: 11)
                .fill(tint.opacity(0.15))
                .frame(width: 44, height: 44)
                .overlay(
                    Image(systemName: record.category.systemImage)
                        .font(.system(size: 21))
                        .foregroundStyle(tint)
                )
        }
    }

    // MARK: Body sections

    private var sections: some View {
        VStack(alignment: .leading, spacing: 12) {
            labeledBlock("What's happening", copy.what)
            if let why = copy.why { labeledBlock("Why it matters", why) }
            if let seller {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.caption2).foregroundStyle(SeverityColors.good)
                    Text("Verified: sold by \(seller) on the App Store")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func labeledBlock(_ label: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            sectionLabel(label)
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            // A step darker than .secondary — the 10pt uppercase labels were
            // borderline on the hazy window material (color mockup feedback).
            .foregroundStyle(Color.primary.opacity(0.65))
            .textCase(.uppercase)
            .tracking(0.5)
    }

    /// The template's "what you can do" guidance — a NEUTRAL panel with a thin
    /// severity bar (option C from the color mockups). The eye still lands on
    /// the advice, but the severity color stays a whisper: a red event no
    /// longer floods the lower dialog, and dark mode avoids the muddy tint.
    private func handleCallout(_ text: String) -> some View {
        HStack(spacing: 0) {
            Rectangle().fill(tint).frame(width: 3)
            VStack(alignment: .leading, spacing: 4) {
                Text("How to handle")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(calloutLabelTint)
                    .textCase(.uppercase)
                    .tracking(0.5)
                Text(text)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color.primary.opacity(0.04))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.primary.opacity(0.07), lineWidth: 0.5))
        .clipShape(RoundedRectangle(cornerRadius: 9))
    }

    /// The severity color tuned for small-text contrast: darker on the light
    /// neutral panel, the raw tint on dark (where it already reads well).
    private var calloutLabelTint: Color {
        colorScheme == .dark ? tint : SeverityColors.textEmphasis(for: record.severity)
    }

    /// The concrete evidence: where the subject runs from, its full command
    /// line, and — for crashes — what the report says went wrong. The "what am
    /// I actually looking at / ignoring?" facts. Only rendered when the event
    /// carries them; copyable and selectable so the user can paste them anywhere.
    @ViewBuilder
    private var evidence: some View {
        if subjectPath != nil || subjectCommand != nil || subjectRunBy != nil || crashReason != nil || crashFrame != nil {
            VStack(alignment: .leading, spacing: 9) {
                if let reason = crashReason { factRow("Why it crashed", reason) }
                if let frame = crashFrame { factRow("Crashed in", frame) }
                if let path = subjectPath { factRow("Location", path) }
                if let cmd = subjectCommand { factRow("Command", cmd) }
                if let runBy = subjectRunBy { factRow("Run by", runBy) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(11)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color.primary.opacity(0.04)))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.primary.opacity(0.07), lineWidth: 0.5))
        }
    }

    /// The report's own machinery line — "EXC_CRASH (SIGABRT) · Abort trap: 6".
    /// The plain-English translation lives in the What's-happening copy; this
    /// row is the searchable/copyable exact form.
    private var crashReason: String? { record.context["rawReason"] }
    private var crashFrame: String? { record.context["crashedIn"] }
    private var crashReportPath: String? { record.context["report"] }

    private func factRow(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                sectionLabel(label)
                Spacer()
                EventCopyButton(value: value)
            }
            Text(value)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .lineLimit(4)
                .truncationMode(.middle)
        }
    }

    private var chipRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(detailChips, id: \.self) { chip(text: $0, icon: nil) }
                chip(text: timelineText, icon: "clock")
            }
        }
    }

    private func chip(text: String, icon: String?) -> some View {
        HStack(spacing: 5) {
            if let icon { Image(systemName: icon).font(.system(size: 10)) }
            Text(text).font(.caption)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(Capsule().fill(Color.primary.opacity(0.05)))
        .overlay(Capsule().stroke(Color.primary.opacity(0.08), lineWidth: 0.5))
        .lineLimit(1)
    }

    // MARK: Tools & actions

    /// A prominent primary action (derived from the template's action target —
    /// "Open in All Processes" for anything process-shaped, or the right System
    /// Settings pane). Occasional verbs live in the footer's menus instead of a
    /// button grid — a native macOS dialog bar, not an iOS tab bar.
    private var footerBar: some View {
        HStack(spacing: 10) {
            Menu {
                Button("Search the Web") { WebLookup.search(searchQuery) }
                if let path = subjectPath {
                    Button("Reveal in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                    }
                }
                if let cmd = subjectCommand {
                    Button("Copy Command") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(cmd, forType: .string)
                    }
                }
                if let report = crashReportPath {
                    Divider()
                    Button("Show Report in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: report)])
                    }
                    // The 24h window can hold more reports than the one we
                    // parsed — the folder shows every crash, for every app.
                    Button("All Crash Reports…") {
                        NSWorkspace.shared.open(URL(fileURLWithPath: report).deletingLastPathComponent())
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 15))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More actions")

            if quitPID != nil {
                Button(role: .destructive) { showQuitConfirm = true } label: {
                    Text("Quit…")
                }
                .help("Quit \(subjectName)")
            }

            Spacer()

            if engine != nil { ignoreMenu }

            if record.isActive, engine != nil {
                // The one resolution most people want: acknowledged, cleared,
                // kept in Recent. Return-key default; Done stays the "keep the
                // alert, just close the window" escape hatch.
                Button("Done") { close() }
                    .keyboardShortcut(.cancelAction)
                Button("Dismiss") {
                    applyFeedback(.dismissed)
                    close()
                }
                .keyboardShortcut(.defaultAction)
                .help("Clears this event (kept in Recent). You'll only be alerted again if something new happens.")
            } else {
                Button("Done") { close() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }

    private func close() {
        if let onClose { onClose() } else { NSApp.keyWindow?.performClose(nil) }
    }

    /// Silencing options. Non-process events keep the two blunt choices with
    /// the rule's exact scope as the section header. Process events with a
    /// command get graduated scopes instead: the exact command (a mute, as
    /// before) or a scoped Trust Engine rule — scripts in a folder, or
    /// anything run by the same launcher — which quiets matching findings
    /// into Security's review list where they stay visible and re-checked.
    /// Dismiss lives as the footer's default button, not in here.
    private var ignoreMenu: some View {
        Menu {
            if ignored {
                Section(ignoreScopeText) {
                    Button("Stop Ignoring") {
                        engine?.unmute(record)
                        muteScope = nil
                    }
                }
            } else if isProcessEvent, subjectCommand != nil {
                Button("Snooze for 1 Hour") { applyFeedback(.muted1h) }
                Section("Always ignore — still listed & watched in Security") {
                    Button("This Exact Command") {
                        engine?.muteExactCommand(of: record)
                        refreshMuteScope()
                    }
                    if !scriptFolderOptions.isEmpty {
                        Menu("\(subjectName) Scripts in") {
                            ForEach(scriptFolderOptions, id: \.self) { folder in
                                Button(folderLabel(folder)) {
                                    addIgnoreRule(TrustRule(kind: .scriptDir, subject: subjectName, qualifier: folder))
                                }
                            }
                        }
                    }
                    if let launcher = ruleLauncher {
                        Button("Anything Run by \(launcher)") {
                            addIgnoreRule(TrustRule(kind: .launcher, subject: "*", qualifier: launcher))
                        }
                    }
                }
            } else {
                Section(ignoreScopeText) {
                    Button("Snooze for 1 Hour") { applyFeedback(.muted1h) }
                    Button("Always Ignore") { applyFeedback(.mutedForever) }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: ignored ? "bell.slash.fill" : "bell.slash")
                Text(ignored ? "Ignoring" : "Ignore")
            }
        }
        .fixedSize()
        .help(ignored ? "This event is being ignored" : "Snooze or always ignore events like this")
    }

    /// The first meaningful ancestor from the event's launch chain — the
    /// subject of an "Anything Run by …" rule.
    private var ruleLauncher: String? {
        subjectRunBy?.components(separatedBy: " ‹ ").first
    }

    /// Ancestor folders offered for a "Scripts in" rule: the script's git
    /// project root first (the natural scope), then broader ancestors —
    /// capped at three, never the home folder itself, and nothing outside
    /// home (a /tmp script shouldn't be ignorable by folder).
    private var scriptFolderOptions: [String] {
        guard let script = record.context["script"], script.hasPrefix("/") else { return [] }
        let home = NSHomeDirectory()
        var ancestors: [String] = []
        var cur = (script as NSString).deletingLastPathComponent
        while cur.hasPrefix(home + "/"), ancestors.count < 10 {
            ancestors.append(cur)
            cur = (cur as NSString).deletingLastPathComponent
        }
        guard !ancestors.isEmpty else { return [] }
        if let gitIdx = ancestors.firstIndex(where: { FileManager.default.fileExists(atPath: $0 + "/.git") }) {
            return Array(ancestors[gitIdx...].prefix(3))
        }
        return Array(ancestors.prefix(3))
    }

    private func folderLabel(_ path: String) -> String {
        let home = NSHomeDirectory()
        let short = path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
        return FileManager.default.fileExists(atPath: path + "/.git") ? "\(short)  (this project)" : short
    }

    /// Create a scoped ignore rule, then clear the card: the rule takes over
    /// from here (the collector rescans immediately, the finding demotes to
    /// the review list, and the open incident closes on its own).
    private func addIgnoreRule(_ rule: TrustRule) {
        TrustBaselineStore().addRule(rule)
        applyFeedback(.dismissed)
        close()
    }

    /// What an ignore rule from this event actually matches — a whole worker
    /// tree for command-scoped process events, the event kind otherwise.
    private var ignoreScopeText: String {
        // A grouped event ignored from its card covers the whole tool, not one
        // command.
        let wholeGroup = muteScope == .signature && record.exactSignature != nil
        guard isProcessEvent, subjectCommand != nil, !wholeGroup else { return "Applies to this kind of event" }
        if let n = record.context["procs"].flatMap(Int.init), n > 1 {
            return "Applies to this exact command + \(n - 1) worker\(n == 2 ? "" : "s")"
        }
        return "Applies to this exact command line"
    }

    private func refreshMuteScope() { muteScope = engine?.muteScope(of: record) }

    private func applyFeedback(_ fb: IncidentFeedback) {
        engine?.applyFeedback(fb, signature: record.signature, evidenceAt: record.evidenceAt)
        refreshMuteScope()
    }

    private struct PrimaryAction { let icon: String; let label: String; let run: () -> Void }

    /// The main "go investigate this" button, mapped from the template's action
    /// URL: Pulse's own All Processes explorer for process/connection/listener
    /// events (where signer, path, connections, open files, and trust all live),
    /// or the specific System Settings pane for posture events.
    private var primaryAction: PrimaryAction? {
        // A crash's single best investigate action: the report itself, opened
        // in Console (the system viewer for .ips) — full backtrace and all.
        if record.templateKey == "event.crash", let report = crashReportPath,
           FileManager.default.fileExists(atPath: report) {
            return PrimaryAction(icon: "doc.text.magnifyingglass", label: "Open Crash Report in Console") {
                NSWorkspace.shared.open(URL(fileURLWithPath: report))
            }
        }
        // A still-running process → open its full detail (the exact rich
        // inspector the Processes explorer shows: signer, path, command,
        // connections, open files, env). The single best investigate action.
        if isProcessEvent, let pid = quitPID {
            return PrimaryAction(icon: "cube.box", label: "View process details") {
                openProcessDetail(pid: pid)
            }
        }
        guard let url = copy.actionURL else { return nil }
        if url.scheme == "mojopulse" {
            if url.host == "speedtest" {
                return PrimaryAction(icon: "gauge.with.needle", label: "Test my network") {
                    NotificationCenter.default.post(name: .pulseShowSpeedTest, object: nil)
                }
            }
            if url.host == "ai" {
                return PrimaryAction(icon: "point.3.connected.trianglepath.dotted", label: "Open AI Activity") {
                    NotificationCenter.default.post(name: .pulseShowAI, object: nil)
                }
            }
            if url.host == "networksafety" {
                return PrimaryAction(icon: "checkmark.shield", label: "Open Network Safety") {
                    NotificationCenter.default.post(name: .pulseShowNetworkSafety, object: nil)
                }
            }
            // Process ended (or never resolved): fall back to the explorer,
            // filtered to this executable path so it's not a needle-in-haystack.
            let target = subjectPath ?? subjectName
            return PrimaryAction(icon: "list.bullet.indent", label: "Show in All Processes") {
                NotificationCenter.default.post(name: .pulseShowProcessViewer, object: target)
            }
        }
        return PrimaryAction(icon: "gearshape", label: settingsLabel(for: url)) {
            NSWorkspace.shared.open(url)
        }
    }

    /// Whether this event is about a specific process (so "process details" and
    /// the explorer deep-link apply) — the templates route those to the
    /// mojopulse:// process viewer.
    private var isProcessEvent: Bool {
        copy.actionURL?.scheme == "mojopulse"
            && copy.actionURL?.host != "speedtest"
            && copy.actionURL?.host != "networksafety"
            && copy.actionURL?.host != "ai"
    }

    /// Open the full process inspector for a running PID, as a sheet over the
    /// event. Fetches live CPU/memory (which the inspector's header shows)
    /// off-main, then presents.
    private func openProcessDetail(pid: Int) {
        let name = subjectName
        let fallback = subjectPath
        Task {
            let info = await Task.detached {
                EventProcessInfo.fetch(pid: pid, name: name, fallbackPath: fallback)
            }.value
            detailProc = info
        }
    }

    /// Friendly label for the System Settings pane an action URL opens.
    private func settingsLabel(for url: URL) -> String {
        let s = url.absoluteString
        if s.contains(".battery") { return "Open Battery Settings" }
        if s.contains(".Storage") { return "Open Storage Settings" }
        if s.contains("wifi-settings") { return "Open Wi-Fi Settings" }
        if s.contains("FileVault") { return "Open FileVault Settings" }
        if s.contains("PrivacySecurity") { return "Open Privacy & Security" }
        if s.contains("LoginItems") { return "Open Login Items" }
        if s.contains("Users-Groups") { return "Open Users & Groups" }
        if s.contains("Sharing") { return "Open Sharing Settings" }
        if s.contains("Software-Update") { return "Open Software Update" }
        return "Open Settings"
    }

    /// The hero action — SOLID accent fill, the one confident button in the
    /// dialog (Done demotes to plain so nothing competes with it).
    private func primaryButton(_ p: PrimaryAction) -> some View {
        Button(action: p.run) {
            HStack(spacing: 7) {
                Image(systemName: p.icon).font(.system(size: 14, weight: .semibold))
                Text(p.label).font(.callout.weight(.semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.accentColor))
            .foregroundStyle(.white)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Derived subject

    private var subjectName: String {
        record.context["name"] ?? record.context["process"] ?? copy.title
    }
    private var subjectPath: String? {
        record.context["path"].flatMap { $0.hasPrefix("/") ? $0 : nil }
    }
    /// The exact PID captured when the event fired — used to Quit precisely and
    /// to deep-link the explorer to *this* process, not a name lookalike.
    private var subjectPID: Int? { record.context["pid"].flatMap(Int.init) }
    private var subjectCommand: String? {
        guard let c = record.context["cmd"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !c.isEmpty else { return nil }
        return c
    }
    /// The launch chain captured at detection — "claude ‹ iTerm2" — the
    /// provenance that separates "my agent's test run" from "who started that?".
    private var subjectRunBy: String? {
        guard let r = record.context["runBy"], !r.isEmpty else { return nil }
        return r
    }

    /// Context-seeded web query — lands the user on a real answer, not a bare
    /// name search. Tuned per event kind.
    private var searchQuery: String {
        let name = subjectName
        let q: String
        switch record.templateKey {
        case "security.unexpectedListener", "security.devServerExposed":
            q = "\(name) mac listening port \(record.context["port"] ?? "")"
        case "security.suspectProcess", "security.impersonation":
            q = "\(name) mac app \(record.context["signer"] ?? "")"
        case "network.connFlagged", "network.connNewCountry":
            q = "\(name) mac app network connections"
        case "event.crash":
            // The raw indicator ("Abort trap: 6", a TCC message) is exactly
            // what forums and release notes mention.
            q = "\(name) mac crash \(record.context["rawReason"] ?? "")"
        default:
            q = "\(name) macOS"
        }
        return q.trimmingCharacters(in: .whitespaces)
    }

    private var detailChips: [String] {
        let c = record.context
        var out: [String] = []
        if let p = c["process"] { out.append(p) }
        if let n = c["name"], n != c["process"] { out.append(n) }
        if let n = c["procs"] { out.append("\(n) processes") }
        if let port = c["port"] { out.append("port \(port)") }
        if let ip = c["ip"] { out.append(ip) }
        if let place = c["place"] { out.append(place) }
        else if let country = c["country"] { out.append(country) }
        if let signer = c["signer"], signer.count <= 22 { out.append(signer) }
        if let tags = c["tags"], !tags.isEmpty, tags.count <= 26 { out.append(tags) }
        if record.templateKey == "event.crash" {
            if let n = c["count"], n != "1" { out.append("\(n) crashes") }
            if let v = c["version"] { out.append("v\(v)") }
            if let evidence = record.evidenceAt { out.append("last at \(time(evidence))") }
        }
        return Array(out.prefix(5))
    }

    // MARK: Resolution (runs on appear)

    private func resolve() async {
        refreshMuteScope()

        // Quit is only offered when the subject is still running, resolved in
        // precision order so it targets the exact process, never a lookalike.
        let name = subjectName

        // 1) The PID captured when the event fired, if it's still alive as the
        //    same on-disk binary — the precise target for a suspect process.
        if let pid = subjectPID, let path = subjectPath {
            let live = await Task.detached { ProcessPath.resolve(pid: pid, fallback: "") }.value
            if live == path { quitPID = pid }
        }
        // 2) Foreground GUI app by display name (also yields its real icon).
        if quitPID == nil,
           let app = NSWorkspace.shared.runningApplications.first(where: {
               $0.activationPolicy == .regular && $0.localizedName == name
           }) {
            quitPID = Int(app.processIdentifier)
            if let icon = app.icon { appIcon = sized(icon) }
        }
        // 3) Off-main path/name scan for daemons / CLI tools.
        if quitPID == nil {
            let path = subjectPath
            quitPID = await Task.detached { RunningProcessLookup.pidByScan(name: name, path: path) }.value
        }

        // Fall back to the bundle's own icon when the subject resolves to a
        // .app on disk (covers events whose subject isn't a foreground GUI app).
        if appIcon == nil, let path = subjectPath, let bundle = AppBundle.bundleURL(forExecutable: path) {
            appIcon = sized(NSWorkspace.shared.icon(forFile: bundle.path))
        }

        // App Store seller, only when the subject's own signature is App Store
        // class — a matching bundle ID alone proves nothing.
        if let path = subjectPath {
            seller = await AppStoreLookup.verifiedSeller(forExecutable: path)
        }
    }

    /// A copy of an icon sized for the header, so we never mutate a shared
    /// NSImage instance the process explorer also renders at a smaller size.
    private func sized(_ image: NSImage) -> NSImage {
        let copy = image.copy() as? NSImage ?? image
        copy.size = NSSize(width: 44, height: 44)
        return copy
    }

    // MARK: Quit

    private func quit() {
        guard let pid = quitPID else { return }
        if let app = NSRunningApplication(processIdentifier: pid_t(pid)), app.terminate() { return }
        if kill(pid_t(pid), SIGTERM) != 0 { quitFailed = true } else { quitPID = nil }
    }

    // MARK: Formatting

    private var statusText: String {
        // Point-in-time events (crash, panic) aren't "active" — they happened.
        // Say when, from the evidence's own timestamp.
        if record.isActive, let evidence = record.evidenceAt {
            return "happened \(RelativeTime.short(from: evidence, to: now))"
        }
        return record.isActive ? "active now" : "resolved \(RelativeTime.short(from: record.endedAt ?? record.startedAt, to: now))"
    }
    private var statusChip: String { record.isActive ? severityName : "Resolved" }

    private var severityName: String {
        switch record.severity {
        case .info: return "Info"
        case .watch: return "Worth knowing"
        case .issue: return "Needs attention"
        }
    }

    private var timelineText: String {
        let dur = RelativeTime.duration(seconds: Int(record.duration(now: now)))
        if let ended = record.endedAt {
            return "\(time(record.startedAt)) → \(time(ended)) · \(dur)"
        }
        return "since \(time(record.startedAt)) · \(dur)"
    }

    private func time(_ date: Date) -> String {
        let f = DateFormatter(); f.dateStyle = .none; f.timeStyle = .short
        return f.string(from: date)
    }
}

/// A compact copy-to-clipboard glyph button that flashes a checkmark for ~1.2s.
/// Used by the event detail's Location / Command evidence rows; copies the full
/// value even when the on-screen text is truncated.
private struct EventCopyButton: View {
    let value: String
    @State private var copied = false

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(value, forType: .string)
            withAnimation { copied = true }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                withAnimation { copied = false }
            }
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.system(size: 10))
                .foregroundStyle(copied ? SeverityColors.good : .secondary)
        }
        .buttonStyle(.plain)
        .help("Copy")
    }
}

/// Opens the user's default browser to a web search — the "just tell me what
/// this is" escape hatch for any process, including daemons the App Store
/// catalog can't answer.
enum WebLookup {
    static func search(_ query: String) {
        var c = URLComponents(string: "https://www.google.com/search")!
        c.queryItems = [URLQueryItem(name: "q", value: query)]
        if let url = c.url { NSWorkspace.shared.open(url) }
    }
}

/// Best-effort "is the subject of this event still running?" by executable
/// path or name. GUI-app matching (by display name) is done by the caller on
/// the main actor; this is the off-main `ps` fallback for daemons/CLI tools.
enum RunningProcessLookup {
    nonisolated static func pidByScan(name: String, path: String?) -> Int? {
        guard let out = Shell.run("/bin/ps", ["-axo", "pid=,comm="]) else { return nil }
        for line in out.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard let sp = t.firstIndex(of: " "), let pid = Int(t[..<sp]) else { continue }
            let comm = String(t[t.index(after: sp)...]).trimmingCharacters(in: .whitespaces)
            if let path, comm == path { return pid }
            if (comm as NSString).lastPathComponent == name { return pid }
        }
        return nil
    }
}

/// Builds a `ProcInfo` for one PID so the event detail can open the full
/// process inspector (which shows live CPU/memory in its header). One `ps` for
/// %CPU + resident size, plus proc_pidpath for the true executable path.
enum EventProcessInfo {
    nonisolated static func fetch(pid: Int, name: String, fallbackPath: String?) -> ProcInfo {
        let out = (Shell.run("/bin/ps", ["-p", "\(pid)", "-o", "pcpu=,rss=,comm="]) ?? "")
            .trimmingCharacters(in: .whitespaces)
        // "pcpu rss comm…" — split off the two leading numbers, keep the rest.
        let toks = out.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true).map(String.init)
        let cpu = toks.count > 0 ? (Double(toks[0]) ?? 0) : 0
        let rssKB = toks.count > 1 ? (UInt64(toks[1]) ?? 0) : 0
        let comm = toks.count > 2 ? toks[2] : ""
        let path = ProcessPath.resolve(pid: pid, fallback: comm.isEmpty ? (fallbackPath ?? "") : comm)
        return ProcInfo(pid: pid, name: name, path: path, cpuPercent: cpu, memoryBytes: rssKB * 1024)
    }
}

/// The full-screen (or rather, full-panel) history view. Scrollable table
/// of every incident we've persisted. Uses SwiftUI's `Table` so it gets
/// free column headers, sortable-looking chrome, and macOS-native row
/// selection behavior.
struct HistoryPanelView: View {
    @ObservedObject var history: HistoryStore
    var engine: DetectorEngine?
    @State private var now = Date()
    @State private var detailRecord: IncidentRecord?
    @State private var filter: EventFilter = .all

    private let timer = Timer.publish(every: 15, on: .main, in: .common).autoconnect()

    private enum EventFilter: String, CaseIterable, Identifiable {
        case all = "All", security = "Security", performance = "Performance", system = "System"
        var id: String { rawValue }
    }

    private func matches(_ c: IncidentCategory) -> Bool {
        switch filter {
        case .all: return true
        case .security: return c == .security
        case .performance: return [.cpu, .memory, .swap, .thermal, .battery, .disk].contains(c)
        case .system: return [.app, .system, .network].contains(c)
        }
    }

    private var filtered: [IncidentRecord] { history.all.filter { matches($0.category) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Event history")
                    .font(.title3.weight(.semibold))
                Spacer()
                Text("\(history.all.count) events")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button { history.refresh() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless)
                    .help("Refresh")
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 10)

            Picker("", selection: $filter) {
                ForEach(EventFilter.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 16)
            .padding(.bottom, 10)

            Divider()

            if filtered.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "tray")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text(history.all.isEmpty ? "No events yet" : "Nothing in this filter")
                        .font(.headline)
                    Text("Events show up here as Mojo Pulse notices things.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding()
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(filtered) { record in
                            eventRow(record)
                            Divider()
                        }
                    }
                }
            }
        }
        .frame(minWidth: 640, minHeight: 420)
        .onReceive(timer) { now = $0 }
        .onAppear { history.refresh() }
        .sheet(item: $detailRecord) { record in
            // The detail view owns its footer (incl. Done), so no extra chrome.
            IncidentDetailView(record: record, engine: engine, onClose: { detailRecord = nil })
        }
    }

    private func startedLabel(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .short
        return f.string(from: date)
    }

    private func durationLabel(for row: IncidentRecord) -> String {
        let seconds = Int(row.duration(now: now))
        return RelativeTime.duration(seconds: seconds)
    }

    private func eventRow(_ r: IncidentRecord) -> some View {
        Button { detailRecord = r } label: {
            HStack(spacing: 11) {
                Circle()
                    .fill(SeverityColors.color(for: r.severity, fallbackQuiet: false))
                    .frame(width: 8, height: 8)
                Image(systemName: r.category.systemImage)
                    .font(.callout).foregroundStyle(.secondary).frame(width: 18)
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(r.title)
                        .font(.callout).lineLimit(1).truncationMode(.tail)
                        .layoutPriority(1)
                    // The home card's essence line, same vocabulary — five
                    // "Process running away" rows become five different
                    // stories ("Python · via claude · 99%"). nil (posture
                    // events, pre-context rows) keeps the row title-only.
                    if let essence = IncidentTemplates.summary(
                        templateKey: r.templateKey, context: r.context) {
                        Text("·")
                            .font(.caption).foregroundStyle(.tertiary)
                        Text(essence)
                            .font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.tail)
                    }
                }
                Spacer(minLength: 10)
                Text(startedLabel(r.startedAt))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .frame(width: 120, alignment: .trailing)
                Text(durationLabel(for: r))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .frame(width: 72, alignment: .trailing)
                Group {
                    if r.isActive {
                        Text("Active")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 8).padding(.vertical, 2)
                            .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                    } else {
                        Text("Resolved")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 72, alignment: .trailing)
            }
            .padding(.vertical, 9).padding(.horizontal, 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Muted items manager

/// Lists every active mute/ignore rule so the user can audit and lift them —
/// the "undo" for "Always ignore this" / "Mute for 1 hour" / a scoped Trust
/// Engine rule. Scoped rules group first (they're policies, not mutes), then
/// permanent ignores; temporary mutes show a live countdown. Un-muting takes
/// effect immediately; the next detector tick re-surfaces the condition if it
/// still holds.
struct MutedItemsView: View {
    let engine: DetectorEngine

    @State private var entries: [SuppressionEntry] = []
    @State private var rules: [TrustRule] = []
    @State private var now = Date()

    private let timer = Timer.publish(every: 20, on: .main, in: .common).autoconnect()

    private var permanent: [SuppressionEntry] { entries.filter(\.isPermanent) }
    private var temporary: [SuppressionEntry] { entries.filter { !$0.isPermanent } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Ignored items")
                    .font(.title3.weight(.semibold))
                Spacer()
                Text(entries.isEmpty && rules.isEmpty ? "none" : "\(entries.count + rules.count) active")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider()

            if entries.isEmpty && rules.isEmpty {
                emptyState
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if !rules.isEmpty {
                            rulesSection
                        }
                        if !permanent.isEmpty {
                            section("Always ignored", permanent)
                        }
                        if !temporary.isEmpty {
                            section("Muted temporarily", temporary)
                        }
                        Text("Un-muting takes effect right away — if the condition is still happening, the event comes back on the next check.")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 2)
                    }
                    .padding(16)
                }
            }
        }
        .frame(width: 460, height: 430)
        .onAppear { refresh() }
        .onReceive(timer) { now = $0; refresh() }
    }

    /// Scoped Trust Engine rules — a different beast than signature mutes:
    /// matching processes stay visible in Security's review list and keep
    /// being re-checked; they just never alert.
    private var rulesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Ignore rules")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .tracking(0.4)
            ForEach(rules) { ruleRow($0) }
        }
    }

    private func ruleRow(_ rule: TrustRule) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "eye")
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(rule.title)
                    .font(.subheadline.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                Text("Still listed in Security's review list and re-checked every scan — never notifies.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button("Remove") {
                TrustBaselineStore().removeRule(id: rule.id)
                refresh()
            }
            .controlSize(.small)
            .fixedSize()
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
    }

    private func section(_ title: String, _ items: [SuppressionEntry]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .tracking(0.4)
            ForEach(items) { row($0) }
        }
    }

    private func row(_ entry: SuppressionEntry) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: entry.record?.category.systemImage ?? "bell.slash")
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(label(for: entry))
                    .font(.subheadline.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                Text(scope(for: entry))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button("Un-mute") {
                engine.unmute(signature: entry.signature)
                refresh()
            }
            .controlSize(.small)
            .fixedSize()
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "bell.badge.slash")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("You're not ignoring anything")
                .font(.headline)
            Text("When you choose “Always ignore” or “Snooze for 1 hour” on an event, it shows up here so you can lift it later.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 320)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }

    private func label(for entry: SuppressionEntry) -> String {
        let base = entry.record?.title ?? Self.fallbackLabel(entry.signature)
        // The template title is category-level ("Unexpected network listener"),
        // so two listeners look identical. Append the distinguishing detail
        // (process:port, app name, …) so each muted rule is identifiable.
        if let d = detail(for: entry) { return "\(base) — \(d)" }
        return base
    }

    /// The specific thing a rule is about, pulled from the incident context
    /// (preferred) or parsed from the signature as a fallback.
    private func detail(for entry: SuppressionEntry) -> String? {
        if let ctx = entry.record?.context, !ctx.isEmpty {
            if let project = ctx["project"] { return project }
            if let proc = ctx["process"], let port = ctx["port"] { return "\(proc):\(port)" }
            if let port = ctx["port"] { return "port \(port)" }
            if let name = ctx["name"] { return name }
            if let app = ctx["app"] { return app }
            if let ssid = ctx["ssid"] { return ssid }
        }
        return Self.signatureDetail(entry.signature)
    }

    /// Distinguishing tail parsed straight from a signature, for when no
    /// incident row survives to supply context.
    static func signatureDetail(_ signature: String) -> String? {
        let p = signature.split(separator: ":").map(String.init)
        if p.count >= 4, p[0] == "security", p[1] == "listener" { return "\(p[2]):\(p[3])" }
        if p.count >= 3, p[0] == "security", p[1] == "exposed" { return "port \(p[2])" }
        if p.count >= 3, p[0] == "cpu", p[1] == "runaway" { return p[2] }
        if p.count >= 3, p[0] == "event", p[1] == "crash" { return p[2] }
        return nil
    }

    private func scope(for entry: SuppressionEntry) -> String {
        if entry.isPermanent { return "Ignored permanently" }
        let secs = max(0, Int(entry.until.timeIntervalSince(now)))
        return "Muted · \(RelativeTime.duration(seconds: secs)) left"
    }

    private func refresh() {
        entries = engine.activeSuppressions(now: now)
        rules = TrustBaselineStore().rules()
    }

    /// Friendly text for a raw signature when no incident row survives to title
    /// it (rare). Mirrors the signature shapes the detectors emit.
    static func fallbackLabel(_ signature: String) -> String {
        let p = signature.split(separator: ":").map(String.init)
        switch p.first {
        case "security" where p.count >= 2:
            switch p[1] {
            case "listener" where p.count >= 4: return "\(p[2]) listening on port \(p[3])"
            case "exposed" where p.count >= 3: return "Exposed service on port \(p[2])"
            case "unsigned": return "Unsigned app"
            case "listeners": return "Unexpected network listener"
            case "suspect": return "Suspect process running"
            case "persistence": return "New startup item"
            case "firewall": return "Firewall is off"
            case "insecureWifi" where p.count >= 3: return "Insecure Wi-Fi · \(p[2])"
            default: return signature
            }
        case "cpu" where p.count >= 3 && p[1] == "runaway": return "\(p[2]) running away"
        case "event" where p.count >= 3 && p[1] == "crash": return "\(p[2]) crashing"
        case "load" where p.count >= 3 && p[1] == "app": return "\(p[2]) using a lot of this Mac"
        default: return signature
        }
    }
}

// MARK: - Open ports panel

/// Live inventory of every TCP port in LISTEN state, split into network-reachable
/// (your attack surface) and localhost-only (dev servers, generally harmless).
/// Read unprivileged via lsof; re-scans on a slow timer while open.
struct OpenPortsView: View {
    @StateObject private var model = OpenPortsModel()
    @State private var selectedPort: OpenPort?

    private let timer = Timer.publish(every: 10, on: .main, in: .common).autoconnect()

    private var network: [OpenPort] { model.ports.filter { $0.exposure == .network } }
    private var loopback: [OpenPort] { model.ports.filter { $0.exposure == .loopback } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            content
        }
        .frame(width: 520, height: 460)
        .onAppear { model.refresh() }
        .onReceive(timer) { _ in model.refresh() }
        .sheet(item: $selectedPort) { port in
            VStack(spacing: 0) {
                PortDetailView(port: port)
                Divider()
                HStack {
                    Spacer()
                    Button("Done") { selectedPort = nil }
                        .keyboardShortcut(.defaultAction)
                }
                .padding(12)
            }
            .frame(width: 400)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Open ports").font(.title3.weight(.semibold))
                Text(summary).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Activity Monitor") { openActivityMonitor() }
                .controlSize(.small)
            Button { model.refresh() } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.borderless)
                .help("Re-scan")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var summary: String {
        if !model.scannedOnce { return "Scanning…" }
        let n = model.ports.count
        let listening = n == 1 ? "1 listening" : "\(n) listening"
        return "\(listening) · \(model.networkCount) network-reachable"
    }

    @ViewBuilder
    private var content: some View {
        if !model.scannedOnce && model.scanning {
            centerNote("Scanning ports…")
        } else if model.ports.isEmpty {
            centerNote("No listening ports found.")
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !network.isEmpty { section("Network-reachable", network, reachable: true) }
                    if !loopback.isEmpty { section("Localhost only", loopback, reachable: false) }
                    Text("Localhost-only ports aren't reachable from the network. System processes may show limited detail — Pulse never asks for admin rights.")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                }
                .padding(16)
            }
        }
    }

    private func section(_ title: String, _ items: [OpenPort], reachable: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                    .tracking(0.4)
                Text("\(items.count)").font(.caption2).foregroundStyle(.tertiary)
            }
            ForEach(items) { portRow($0, reachable: reachable) }
        }
    }

    private func portRow(_ p: OpenPort, reachable: Bool) -> some View {
        Button { selectedPort = p } label: {
            HStack(spacing: 12) {
                VStack(spacing: 1) {
                    Text(verbatim: "\(p.port)")
                        .font(.system(.callout, design: .monospaced).weight(.semibold))
                    Text("TCP").font(.system(size: 9, weight: .medium)).foregroundStyle(.tertiary)
                }
                .frame(width: 56)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(p.process).font(.subheadline.weight(.medium))
                        if p.isAppleSystem {
                            Text("system")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Capsule().fill(Color.primary.opacity(0.06)))
                        }
                    }
                    Text(verbatim: "pid \(p.pid) · \(p.addressLabel)")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                Text(reachable ? "reachable" : "localhost")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(reachable ? SeverityColors.watch : SeverityColors.good)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Capsule().fill((reachable ? SeverityColors.watch : SeverityColors.good).opacity(0.12)))

                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func centerNote(_ text: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.largeTitle).foregroundStyle(.secondary)
            Text(text).font(.callout).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }

    private func openActivityMonitor() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// Detail for one open port: full executable path, bind scope explained, and
/// quick actions. Read-only — Pulse never closes ports for you.
struct PortDetailView: View {
    let port: OpenPort

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 11) {
                Image(systemName: port.exposure == .network ? "dot.radiowaves.left.and.right" : "house")
                    .font(.title2)
                    .foregroundStyle(port.exposure == .network ? SeverityColors.watch : SeverityColors.good)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: "\(port.process) · port \(port.port)")
                        .font(.title3.weight(.semibold))
                    Text(port.exposure == .network ? "Reachable from the network" : "Localhost only")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            VStack(spacing: 8) {
                detailRow("Process", port.process)
                detailRow("PID", String(port.pid))
                detailRow("Port", "\(port.port) · TCP")
                detailRow("Bind address", "\(port.address) (\(port.addressLabel))")
                detailRow("Origin", port.isAppleSystem ? "Apple / system" : "Third-party")
            }

            if let path = port.path {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Executable")
                        .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        .textCase(.uppercase).tracking(0.4)
                    Text(path)
                        .font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Text(port.exposure == .network
                 ? "This port accepts connections from other devices on your network. If you don't recognize it, quit the process or check it in Activity Monitor."
                 : "Bound to localhost, so only apps on this Mac can reach it — usually a local dev server. Generally harmless.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button("Activity Monitor") { openActivityMonitor() }
                    .controlSize(.small)
                if let path = port.path {
                    Button("Reveal in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                    }
                    .controlSize(.small)
                }
                Spacer()
            }
        }
        .padding(20)
        .frame(width: 400, alignment: .leading)
    }

    private func detailRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(.callout).foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value).font(.callout).multilineTextAlignment(.trailing)
        }
    }

    private func openActivityMonitor() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - Relative time helper

/// Tiny helper for human-readable relative timestamps and durations.
/// Kept local (not using `RelativeDateTimeFormatter`) because its output
/// at short intervals ("in 0 seconds") reads badly, and we want tight
/// fixed-length strings for the monospaced-digit table columns.
enum RelativeTime {
    /// "12s ago", "4m ago", "3h ago", "2d ago".
    static func short(from past: Date, to now: Date) -> String {
        let delta = max(0, Int(now.timeIntervalSince(past)))
        if delta < 60 { return "\(delta)s ago" }
        if delta < 3600 { return "\(delta / 60)m ago" }
        if delta < 86400 { return "\(delta / 3600)h ago" }
        return "\(delta / 86400)d ago"
    }

    /// "12s", "4m 03s", "1h 22m", "2d 4h".
    static func duration(seconds total: Int) -> String {
        let s = max(0, total)
        if s < 60 { return "\(s)s" }
        if s < 3600 {
            let m = s / 60, sec = s % 60
            return String(format: "%dm %02ds", m, sec)
        }
        if s < 86400 {
            let h = s / 3600, m = (s % 3600) / 60
            return String(format: "%dh %02dm", h, m)
        }
        let d = s / 86400, h = (s % 86400) / 3600
        return "\(d)d \(h)h"
    }
}

// MARK: - Pulse mark

/// The app-icon mark extracted as a template (white shield, pulse line knocked
/// out to transparency — built from Resources/AppIcon-source.png by the
/// extract-mark script). Rendered white on a solid severity tile in the event
/// header, so Pulse's own alerts carry the brand the way notification icons
/// do. nil if the resource is missing; callers fall back to an SF glyph.
@MainActor
enum PulseMark {
    static let image: NSImage? = Bundle.main.url(forResource: "PulseMark", withExtension: "png")
        .flatMap { NSImage(contentsOf: $0) }
}

// MARK: - Severity colors

/// Single source of truth for the severity tints used in the dot, the
/// popover header, the security shield, and incident cards. Muted from
/// raw system colors so they read well on the translucent popover
/// material in light + dark.
enum SeverityColors {
    static let quiet = Color(red: 0.55, green: 0.60, blue: 0.65)   // gray
    static let info  = Color(red: 0.30, green: 0.58, blue: 0.95)   // blue
    static let watch = Color(red: 0.95, green: 0.65, blue: 0.10)   // yellow
    static let issue = Color(red: 0.90, green: 0.30, blue: 0.25)   // red
    static let good  = Color(red: 0.30, green: 0.72, blue: 0.40)   // green — reward state

    static func color(for severity: IncidentSeverity, fallbackQuiet: Bool) -> Color {
        switch severity {
        case .info:  return fallbackQuiet ? quiet : info
        case .watch: return watch
        case .issue: return issue
        }
    }

    /// Darker severity variants for small text on light neutral panels — the
    /// raw tints (esp. amber) fall below comfortable contrast at caption sizes.
    /// Dark mode keeps the raw tint, which already reads well there.
    static func textEmphasis(for severity: IncidentSeverity) -> Color {
        switch severity {
        case .info:  return Color(red: 0.14, green: 0.38, blue: 0.68)
        case .watch: return Color(red: 0.60, green: 0.40, blue: 0.04)
        case .issue: return Color(red: 0.62, green: 0.17, blue: 0.14)
        }
    }
}
