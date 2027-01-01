import Foundation
import AppKit
import UserNotifications

/// Delivers incidents as system notifications, which macOS mirrors to a paired
/// Apple Watch and the lock screen — the "reach me when I'm not staring at the
/// menu bar" path. Detection is independent of this; the manager only decides
/// whether and what to post.
///
/// Delivery policy is deliberately calm: we notify on red (`.issue`) incidents
/// and on anything in the `.security` category (posture problems, new startup
/// items, exposed services), but stay silent for routine yellow vitals like a
/// brief CPU/RAM blip — those live quietly in the menu bar where they belong.
@MainActor
final class NotificationManager: NSObject {
    private let settings: Settings
    private var limiter = NotificationLimiter()

    /// UNUserNotificationCenter requires a real bundle identifier; calling
    /// `.current()` from a bare `swift run` binary traps. So we only resolve
    /// the center when running inside the .app bundle and gate every call on
    /// it — the app still runs (just without notifications) under `swift run`.
    private let center: UNUserNotificationCenter?

    /// Fires when the user clicks a delivered notification (not on dismiss).
    /// Passed the notification's identifier — an incident signature for
    /// incident/test notifications, `"network.safety.<ssid>"` for the risky-
    /// Wi-Fi alert. MenuBarController wires this to open the matching window.
    var onOpen: ((String) -> Void)?
    /// The button on the notification about a new Pulse.
    var onUpdate: (() -> Void)?

    init(settings: Settings) {
        self.settings = settings
        self.center = Bundle.main.bundleIdentifier != nil
            ? UNUserNotificationCenter.current()
            : nil
        super.init()
        // Without a delegate, macOS suppresses banners while the app is
        // frontmost — and a menu-bar app IS frontmost whenever the popover or
        // a window is open, which is exactly when incidents tend to surface.
        center?.delegate = self

        // The Downloads watcher's offer gets a "Check It" button, and Pulse's own
        // update gets one too. Incident notifications carry no category, so
        // replacing the set is safe.
        if let center {
            let check = UNNotificationAction(
                identifier: Self.appCheckAction, title: "Check It", options: [.foreground])
            let offer = UNNotificationCategory(
                identifier: Self.appCheckCategory, actions: [check],
                intentIdentifiers: [], options: [])
            let update = UNNotificationCategory(
                identifier: Self.update, actions: [UNNotificationAction(identifier: Self.updateAction, title: "Update now", options: [])],
                intentIdentifiers: [], options: [])
            center.setNotificationCategories([offer, update])
        }
    }

    // MARK: App Check offers (Downloads watcher)

    nonisolated private static let appCheckCategory = "appcheck.offer"
    nonisolated private static let appCheckAction = "appcheck.check"
    nonisolated private static let appCheckPathKey = "appcheck.path"

    /// "New download: X — want a trust report before you open it?" One per
    /// file (path-keyed id, so a re-download coalesces instead of stacking),
    /// calm interruption level, and both the banner click and the "Check It"
    /// button open App Check on the file. Honors the master toggle.
    func postAppCheckOffer(displayName: String, path: String) {
        guard let center, settings.notificationsEnabled else { return }
        let content = UNMutableNotificationContent()
        content.title = "New download: \(displayName)"
        content.body = "Want a trust report before you open it?"
        content.interruptionLevel = .active
        content.categoryIdentifier = Self.appCheckCategory
        content.threadIdentifier = Self.appCheckCategory
        content.userInfo = [Self.appCheckPathKey: path]
        center.add(UNNotificationRequest(identifier: "appcheck.\(path)", content: content, trigger: nil)) { error in
            if let error {
                NSLog("MojoPulse: failed to post App Check offer: \(error.localizedDescription)")
            }
        }
    }

    // MARK: A new version of Pulse

    /// The notification, its category, and the row it opens on the Alerts page.
    nonisolated private static let update = AlertsPage.update
    nonisolated private static let updateAction = "pulse.update.now"

    /// Said once for each version, without a sound.
    func postUpdate(_ v: PulseVersion) {
        guard let center, settings.notificationsEnabled else { return }
        let content = UNMutableNotificationContent()
        content.title = "Mojo Pulse \(v.short) is ready"
        content.body = "It takes a few seconds. Pulse closes and opens again by itself."
        content.interruptionLevel = .active
        content.categoryIdentifier = Self.update
        content.threadIdentifier = Self.update
        center.add(UNNotificationRequest(identifier: Self.update, content: content, trigger: nil)) { error in
            if let error { NSLog("MojoPulse: failed to post the update notification: \(error.localizedDescription)") }
        }
    }

    func removeUpdate() { center?.removeDeliveredNotifications(withIdentifiers: [Self.update]) }

    /// Has macOS ask, unless it did before. If the user declines, posts simply
    /// no-op; the in-app menu-bar surface still works.
    func requestAuthorization() { Task { await ask() } }

    /// Returns once the user has answered macOS.
    func ask() async {
        guard let center else { return }
        await withCheckedContinuation { cont in
            center.requestAuthorization(options: [.alert, .sound]) { granted, error in
                if let error {
                    NSLog("MojoPulse: notification authorization error: \(error.localizedDescription)")
                } else if !granted {
                    NSLog("MojoPulse: notifications not authorized")
                }
                cont.resume()
            }
        }
    }

    /// Called by DetectorEngine.onIncidentOpened for each genuinely new
    /// incident (deduped — fires once per signature, not every tick).
    func handleIncidentOpened(_ incident: Incident) {
        guard settings.notificationsEnabled else { return }
        guard incident.isLoud || incident.category == .security else { return }
        // Something new in an app can wait in the menu and on Alerts.
        guard !incident.templateKey.hasPrefix("apps.") else { return }
        // So can a change in an AI tool. One that is known to be bad cannot.
        guard !incident.templateKey.hasPrefix("addons.") || incident.severity == .issue else { return }
        post(incident)
    }

    /// Called when an incident that opened yellow turns red. The Mac's load and its
    /// battery move between the two as one event; the security ones that can turn red (an
    /// exposed service on a network that isn't safe) already notified when they
    /// opened, and refresh quietly by design.
    func handleIncidentEscalated(_ incident: Incident) {
        guard settings.notificationsEnabled, ["load", "internet", "battery"].contains(incident.detectorID) else { return }
        post(incident)
    }

    private func post(_ incident: Incident) {
        guard let center else { return }
        // Red always gets through. Yellow is worth a banner, not a stream of
        // them: past the limit the alert is still in the app.
        guard incident.isLoud || limiter.allow(incident.detectorID, at: Date()) else { return }

        // The same words as the Alerts page: what it is, then what to do first.
        let text = AlertText.make(AlertGroup(id: incident.signature, incidents: [incident]), scene: AlertScene(open: AlertScene.openApps()))
        let content = UNMutableNotificationContent()
        content.title = text.title
        content.body = "\(text.step)\(text.step.hasSuffix("?") ? "" : ".") \(text.why)"
        if incident.isLoud {
            content.sound = .default
        }
        content.interruptionLevel = incident.severity == .issue ? .timeSensitive : .active
        // One stack per kind of alert in Notification Center.
        content.threadIdentifier = incident.detectorID

        // Use the signature as the request id so a re-open of the same
        // condition coalesces rather than stacking duplicate banners.
        let request = UNNotificationRequest(
            identifier: incident.signature,
            content: content,
            trigger: nil
        )
        center.add(request) { error in
            if let error {
                NSLog("MojoPulse: failed to post notification: \(error.localizedDescription)")
            }
        }
    }

    /// The macOS-side permission, so Settings can say "off in System
    /// Settings" instead of failing silently. nil = no center (swift run).
    func authorizationStatus() async -> UNAuthorizationStatus? {
        guard let center else { return nil }
        return await withCheckedContinuation { cont in
            center.getNotificationSettings { cont.resume(returning: $0.authorizationStatus) }
        }
    }

    /// User-initiated delivery check from Settings. Deliberately skips the
    /// in-app toggle (pressing the button IS intent) but not the macOS
    /// permission — that's the thing being tested. Unique id per click so a
    /// repeat test banners again instead of coalescing into the previous one.
    func postTest() {
        guard let center else { return }
        let content = UNMutableNotificationContent()
        content.title = "Test notification"
        content.body = "This is what a Mojo Pulse alert looks like. You're all set."
        content.sound = .default
        content.interruptionLevel = .active
        center.add(UNNotificationRequest(identifier: "test-\(UUID().uuidString)", content: content, trigger: nil)) { error in
            if let error {
                NSLog("MojoPulse: failed to post test notification: \(error.localizedDescription)")
            }
        }
    }

    /// Open System Settings → Notifications. macOS never re-prompts once the
    /// user has decided, so guided recovery is the only path back — same
    /// lesson as Location access for the Wi-Fi name.
    static func openNotificationSettings() {
        let candidates = [
            "x-apple.systempreferences:com.apple.Notifications-Settings.extension",
            "x-apple.systempreferences:com.apple.preference.notifications"
        ]
        for c in candidates {
            if let url = URL(string: c), NSWorkspace.shared.open(url) { return }
        }
    }
}

/// How many yellow banners one kind of alert may post: a short burst, then a
/// slower hourly rate.
struct NotificationLimiter {
    static let burst = (count: 3, window: TimeInterval(10 * 60))
    static let hourly = (count: 6, window: TimeInterval(3600))

    private var posted: [String: [Date]] = [:]

    /// Whether `kind` may post now; counts it if so.
    mutating func allow(_ kind: String, at now: Date) -> Bool {
        let recent = (posted[kind] ?? []).filter { now.timeIntervalSince($0) < Self.hourly.window }
        let burst = recent.filter { now.timeIntervalSince($0) < Self.burst.window }
        guard recent.count < Self.hourly.count, burst.count < Self.burst.count else {
            posted[kind] = recent
            return false
        }
        posted[kind] = recent + [now]
        return true
    }
}

extension NotificationManager: UNUserNotificationCenterDelegate {
    /// Present banners even while Pulse is the active app — the system
    /// default is to swallow them, which reads as "notifications are broken"
    /// exactly when the user is looking at the app.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    /// Fires both when the user clicks the notification and when they
    /// explicitly dismiss it — only the former should open a window, so we
    /// gate on the default-action identifier. Hop to the main actor to
    /// invoke `onOpen`, since this delegate callback isn't guaranteed to
    /// arrive there.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        // App Check offers route straight to the report window — both the
        // banner click and the explicit "Check It" action mean "check it".
        if let path = response.notification.request.content.userInfo[Self.appCheckPathKey] as? String,
           response.actionIdentifier == UNNotificationDefaultActionIdentifier
            || response.actionIdentifier == Self.appCheckAction {
            Task { @MainActor in
                NotificationCenter.default.post(name: .pulseAppCheck, object: URL(fileURLWithPath: path))
            }
            completionHandler()
            return
        }
        if response.actionIdentifier == Self.updateAction {
            Task { @MainActor in self.onUpdate?() }
            completionHandler()
            return
        }
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
            let identifier = response.notification.request.identifier
            Task { @MainActor in
                self.onOpen?(identifier)
            }
        }
        completionHandler()
    }
}
