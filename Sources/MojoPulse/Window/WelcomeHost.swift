import UserNotifications

/// The real settings behind the welcome window.
@MainActor final class WelcomeSettings: WelcomeHost {
    private let s: PulseServices
    init(_ s: PulseServices) { self.s = s }

    func read() async -> WelcomeState {
        s.loginItem.refresh()
        var x = WelcomeState()
        x.login = s.loginItem.isEnabled ? .on : s.loginItem.requiresApproval ? .heldBack : .off
        x.updates = s.updater.updatesItself
        x.notices = s.settings.notificationsEnabled
        x.permission = switch await s.notifications.authorizationStatus() { case .denied: .blocked; case nil, .notDetermined: .notAsked; default: .allowed }
        x.looksUp = s.settings.geoLookupEnabled; x.watches = s.settings.connectionAlertsEnabled
        x.macs = s.sharing.state; x.sharing = s.sharing.isOn; x.declinedMacs = !s.sharing.canOffer && !s.sharing.isOn
        x.offline = s.updater.isOffline()
        return x
    }

    func set(_ t: WelcomeThing, _ on: Bool) {
        switch t {
        case .login: s.loginItem.set(on)
        case .updates: s.updater.updatesItself = on
        case .notices: s.settings.notificationsEnabled = on
        case .places: s.settings.geoLookupEnabled = on; s.settings.connectionAlertsEnabled = on
        case .macs: if on { s.sharing.turnOn() } else { s.sharing.turnOff() }
        }
    }
    func decline(_ t: WelcomeThing) { if t == .macs { s.sharing.declined() } }

    func askMacOS() async { await s.notifications.ask() }
}
