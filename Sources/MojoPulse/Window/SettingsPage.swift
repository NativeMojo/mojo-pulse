import AppKit
import SwiftUI
import UserNotifications

struct SettingsPage: View {
    let s: PulseServices
    @EnvironmentObject var router: PulseRouter
    @ObservedObject private var settings: Settings
    @ObservedObject private var login: LoginItem
    @ObservedObject private var sharing: OtherMacs
    @ObservedObject private var updater: Updater
    /// macOS's own answer about notifications. nil until it is known.
    @State private var permission: UNAuthorizationStatus?
    @State private var testSent = false
    @State private var ignored = 0

    #if DEBUG
    static var previewPermission: UNAuthorizationStatus?
    #endif

    init(s: PulseServices) { self.s = s; settings = s.settings; login = s.loginItem; sharing = s.sharing; updater = s.updater }

    private var update: UpdateHeader { .make(version: Updater.version.nonEmpty, found: updater.log.found, phase: updater.phase, check: updater.check) }
    private var canTest: Bool { permission != .denied && permission != .notDetermined }

    var body: some View {
        VStack(spacing: 0) {
            if let back = PKBack(router) { PKBackRow(back: back) }
            page
        }
        .foregroundStyle(PK.ink).font(.system(size: 13))
        .task { await refresh() }
        // Coming back from System Settings or the ignored items window.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await refresh() } }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in Task { await refresh() } }
    }

    private var page: some View {
        ScrollView {
            VStack(spacing: 0) {
                header
                VStack(alignment: .leading, spacing: 22) {
                    PKColumns {
                        VStack(alignment: .leading, spacing: 20) { general; alerts; downloads }
                        VStack(alignment: .leading, spacing: 20) { addOns; network }
                    }
                    MyMaestroCard()
                }
                .padding(.horizontal, 22).padding(.top, 4).padding(.bottom, 24)
            }
        }
        .keepsScroll()
    }

    // MARK: Header

    /// Two waves running into the ring, with Pulse's own line in its lens.
    private var header: some View {
        ZStack(alignment: .top) {
            HStack(spacing: 132) {
                HaloWave(wave: Halo.Wave(shape: .bank, amplitude: 0.92, strong: true, hues: [.aqua, .aqua, .ice]))
                HaloWave(wave: Halo.Wave(shape: .bank, amplitude: 0.92, phase: 0.6, strong: true, hues: [.lilac, .lilac, .ice]), mirrored: true)
            }
            .frame(height: 124).padding(.top, 48).accessibilityHidden(true)
            HaloRing(204) { PKIcon("pulse", size: 34) }.padding(.top, 8)
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Settings").font(.system(size: 24, weight: .semibold)).kerning(-0.6).accessibilityAddTraits(.isHeader)
                    Text(update.text).font(.system(size: 12.5)).foregroundStyle(PK.ink2)
                }
                HStack(spacing: 10) {
                    PKTool(update.button, update.icon, update.main ? .main : .plain, action: checkOrUpdate).disabled(!update.enabled)
                    PKTool(testSent ? "Sent" : "Send test alert", "bell", action: sendTest).disabled(testSent || !canTest)
                        .help(canTest ? "" : "Notifications are off for Mojo Pulse")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 22).padding(.top, 18)
        }
        .frame(height: 206, alignment: .top).frame(maxWidth: .infinity).clipped()
    }

    /// The Alerts page shows how far the update is, and what to do if it stops.
    private func checkOrUpdate() {
        guard update.installs else { return updater.checkNow() }
        updater.install()
        router.open(.alerts) { $0.alert = AlertsPage.update }
    }

    // MARK: Groups

    private var general: some View {
        HueSection("General", .aqua) {
            toggle("power", "Open at login", "Start Pulse when you log in.", Binding(get: { login.isEnabled || login.requiresApproval }, set: { login.set($0) }))
            toggle("arrow.triangle.2.circlepath", "Let Pulse update itself", "While you are away. It then tells you what changed.", Binding(get: { updater.updatesItself }, set: { updater.updatesItself = $0 }))
            if login.requiresApproval {
                row("exclamationmark.triangle", "macOS needs your approval", "Allow Mojo Pulse in Login Items.") {
                    Button("Open Login Items") { if let url = IncidentTemplates.loginItemsURL { NSWorkspace.shared.open(url) } }.buttonStyle(.pk)
                }
            }
            themes
            row("circle.fill", "Dot when all is well", "System is white or black.") { PKSegmented(CalmDot.allCases.map { ($0, $0.name) }, selection: $settings.calmDot) }
            link("questionmark.circle", "About Mojo Pulse", last: true) { s.openAbout() }
        }
    }

    /// One row, with the pictures under its words.
    private var themes: some View {
        VStack(alignment: .leading, spacing: 0) {
            row("circle.righthalf.filled", "Theme", "System follows your Mac.", last: true) { EmptyView() }
            ThemePicker(theme: $settings.theme).padding(.leading, 52).padding(.trailing, 14).padding(.top, 5).padding(.bottom, 13)
        }
        .overlay(alignment: .bottom) { Rectangle().fill(PK.line).frame(height: 1) }
    }

    private var alerts: some View {
        HueSection("Alerts", .gold, on: [settings.notificationsEnabled, settings.securityMonitoringEnabled, settings.runawayAlertsEnabled, settings.developerMode, sharing.isOn]) {
            toggle("bell", "Notifications", "Serious problems and security events.", $settings.notificationsEnabled)
            if permission == .denied {
                row("exclamationmark.triangle", "macOS is blocking notifications", "Turn on Allow notifications for Mojo Pulse.") {
                    Button("Open settings") { NotificationManager.openNotificationSettings() }.buttonStyle(.pk)
                }
            } else if permission == .notDetermined {
                row("exclamationmark.triangle", "macOS has not asked you yet", "Notifications need your permission.") {
                    Button("Allow", action: askPermission).buttonStyle(.pk)
                }
            }
            toggle("shield", "Security monitoring", "Startup items, open ports and unknown apps.", $settings.securityMonitoringEnabled)
            toggle("flame", "Busy app alerts", "When one app keeps a core full for over a minute.", $settings.runawayAlertsEnabled)
            toggle("terminal", "Developer mode", "Stay quiet about compilers, package folders and local builds.", $settings.developerMode)
            learning
            link("list.bullet", "Allowed and ignored items", "\(ignored)", last: true) { s.openIgnoredItems() }
        }
    }

    /// Off until the user has seen what is sent.
    @ViewBuilder private var learning: some View {
        let state = sharing.state, words = ShareText.row(state)
        row("macs", ShareText.name, words.text) {
            if words.retry { Button("Try now") { sharing.tryNow() }.buttonStyle(.pk).disabled(sharing.working) }
            PKSwitch(label: ShareText.name, isOn: Binding { sharing.isOn } set: { if $0 { router.question = .start } else { router.stopSharing(sharing) } })
        }
        if state == .refused, let id = sharing.saved.id { row("list.bullet", "This Mac\u{2019}s number, for support") { ShareNumber(id: id) } } else if sharing.isOn, let sent = sharing.saved.sent {
            link("list.bullet", "What this Mac shares", ShareText.sent(sent)) { router.open(.settings) { $0.sharing = true } }
        }
    }

    private var downloads: some View {
        let watching = settings.appCheckWatchDownloads
        return HueSection("New downloads", .rose, on: [watching, watching && settings.appCheckWatchDesktop]) {
            toggle("square.and.arrow.down", "Offer to check new apps", "When one lands in Downloads.", $settings.appCheckWatchDownloads, last: !watching)
            if watching { toggle("menubar.dock.rectangle", "Watch the Desktop too", "Same offer for files saved there.", $settings.appCheckWatchDesktop, last: true) }
        }
    }

    private var addOns: some View {
        HueSection("Security", .aqua, on: [settings.badAddOnsEnabled, settings.aiToolsWatched]) {
            toggle("list.bullet", "Look for known bad add-ons", "Downloads a list from MojoVerify a few times a day and compares it here. Sends nothing about this Mac.", $settings.badAddOnsEnabled)
            toggle("sparkles", "Watch AI tools for changes", "Remembers what each one runs and where it goes, on this Mac only.", $settings.aiToolsWatched, last: true)
        }
    }

    private var network: some View {
        let slow = settings.sentinelEnabled, lan = settings.lanWatchEnabled
        return HueSection("Network", .ice, on: [settings.geoLookupEnabled, settings.connectionAlertsEnabled, slow, slow && settings.sentinelPauseOnBattery, lan, lan && settings.lanNewDeviceAlertsEnabled, lan && settings.lanIdentifyEnabled, lan && settings.lanActiveProbeEnabled, settings.bluetoothWatchEnabled]) {
            toggle("globe", "Look up addresses", "Sends public addresses to MojoVerify for place and reputation.", $settings.geoLookupEnabled)
            toggle("map", "Watch where apps connect", "Warns about flagged servers and new countries. Sends public addresses to MojoVerify.", $settings.connectionAlertsEnabled)
            toggle("gauge.with.needle", "Watch for a slow network", "About 2 MB a day.", $settings.sentinelEnabled)
            if slow { toggle("battery.75percent", "Pause on battery", "Stop those checks when unplugged.", $settings.sentinelPauseOnBattery) }
            toggle("wifi", "Watch devices on this network", "Warns if your router is swapped.", $settings.lanWatchEnabled)
            if lan {
                toggle("laptopcomputer.and.iphone", "Alert me about new devices", "Can be noisy on public networks.", $settings.lanNewDeviceAlertsEnabled)
                toggle("tag", "Name devices", "Uses Bonjour to find names.", $settings.lanIdentifyEnabled)
                toggle("magnifyingglass", "Allow device scans", "Only one at a time, when you ask.", $settings.lanActiveProbeEnabled)
            }
            toggle("bluetooth", "Watch for trackers and new keyboards", "Listens for 10 seconds every few minutes.", $settings.bluetoothWatchEnabled, last: true)
        }
    }

    // MARK: Rows

    private func row(_ icon: String, _ title: String, _ sub: String = "", last: Bool = false, @ViewBuilder trail: () -> some View) -> some View {
        PKRow(title, sub: sub, last: last, lead: { HueTile(icon: icon) }, trail: trail)
    }

    private func toggle(_ icon: String, _ title: String, _ sub: String, _ on: Binding<Bool>, last: Bool = false) -> some View {
        row(icon, title, sub, last: last) { PKSwitch(label: title, isOn: on) }
    }

    private func link(_ icon: String, _ title: String, _ value: String = "", last: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            row(icon, title, last: last) { if !value.isEmpty { Text(value) }; PKIcon("chevron.right", size: 9).foregroundStyle(PK.ink3) }
        }
        .buttonStyle(PKRowButtonStyle())
    }

    // MARK: Actions

    private func refresh() async {
        ignored = s.engine.activeSuppressions().count + TrustBaselineStore().rules().count
        login.refresh()
        #if DEBUG
        if let fake = Self.previewPermission { permission = fake; return }
        #endif
        permission = await s.notifications.authorizationStatus()
    }

    private func sendTest() {
        s.notifications.postTest(); testSent = true
        Task { try? await Task.sleep(for: .seconds(2.5)); testSent = false }
    }

    private func askPermission() {
        s.notifications.requestAuthorization()
        Task { try? await Task.sleep(for: .seconds(1.5)); await refresh() }
    }
}

enum SettingsText {
    static func version(_ v: String?) -> String { v.map { "Mojo Pulse \($0)" } ?? "Mojo Pulse, version unknown" }
}

// MARK: - Groups with a color of their own

private extension EnvironmentValues { @Entry var hue = Halo.Hue.aqua }

/// A group of settings. Its color marks the icons and the card's edge, never
/// whether something is on.
private struct HueSection<Content: View>: View {
    let title: String, hue: Halo.Hue; var on: [Bool]
    @ViewBuilder var content: Content
    init(_ title: String, _ hue: Halo.Hue, on: [Bool] = [], @ViewBuilder content: () -> Content) { self.title = title; self.hue = hue; self.on = on; self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                Circle().fill(hue.color).frame(width: 7, height: 7).shadow(color: hue.color, radius: 5).background(Circle().fill(hue.color.opacity(0.13)).frame(width: 15, height: 15)).accessibilityHidden(true)
                Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(PK.ink).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if !on.isEmpty { Text("\(on.filter { $0 }.count) on").font(.system(size: 12)).monospacedDigit().foregroundStyle(PK.ink2) }
            }
            .padding(.horizontal, 7)
            VStack(alignment: .leading, spacing: 0) { content }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).haloSurface(hue: hue.color)
        }
        .environment(\.hue, hue).frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct HueTile: View {
    let icon: String
    @Environment(\.hue) private var hue
    @Environment(\.colorScheme) private var look
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        shape.fill(hue.color.opacity(look == .dark ? 0.15 : 0.11)).strokeBorder(hue.color.opacity(0.3)).frame(width: 28, height: 28)
            .overlay(PKIcon(icon, size: icon == "pulse" ? 17 : 13).foregroundStyle(hue.color))
    }
}
