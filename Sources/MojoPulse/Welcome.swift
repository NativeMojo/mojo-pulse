import Foundation

/// Something useful that is off until someone says yes.
enum WelcomeThing: String, CaseIterable, Identifiable {
    case login, updates, notices, places, macs
    var id: String { rawValue }
    /// These two send something to MojoVerify, so nobody gets them suggested.
    var sends: Bool { self == .places || self == .macs }
}

/// How this Mac is set up right now, read fresh each time.
struct WelcomeState: Equatable {
    enum Login: Equatable { case off, on, heldBack }
    enum Permission: Equatable { case notAsked, allowed, blocked }
    var login = Login.off, updates = false
    /// Pulse's own switch, and what macOS says.
    var notices = true, permission = Permission.notAsked
    /// Two switches in Settings, one question here.
    var looksUp = false, watches = false
    var macs = OtherMacs.State.off, sharing = false
    /// The offer to learn from other Macs was answered with no.
    var declinedMacs = false
    /// There is no internet at the moment.
    var offline = false

    func isOn(_ t: WelcomeThing) -> Bool {
        switch t {
        case .login: login == .on
        case .updates: updates
        case .notices: notices && permission == .allowed
        case .places: looksUp && watches
        case .macs: sharing
        }
    }
    /// Said yes to, but something else keeps it from working.
    func isHeld(_ t: WelcomeThing) -> Bool {
        switch t {
        case .login: login == .heldBack
        case .notices: notices && permission == .blocked
        case .macs: sharing && [.unreachable, .full, .refused].contains(macs)
        case .updates, .places: false
        }
    }
    /// Someone already said no to this, so Pulse doesn't push it.
    func isDeclined(_ t: WelcomeThing) -> Bool {
        switch t {
        case .notices: !notices || permission == .blocked
        case .macs: declinedMacs
        case .login, .updates, .places: false
        }
    }
    var off: [WelcomeThing] { WelcomeThing.allCases.filter { !isOn($0) } }
}

/// Whether Pulse has asked yet. It asks once: in a window on the first start,
/// or with one card in the menu for people who already have Pulse.
struct WelcomeLog: Codable, Equatable {
    var isNew: Bool, over = false

    static let key = "pulse.welcome"
    /// `hadData`: Pulse ran on this Mac before, so its history is there already.
    static func read(_ defaults: UserDefaults?, hadData: Bool) -> WelcomeLog {
        if let data = defaults?.data(forKey: key), let old = try? JSONDecoder().decode(WelcomeLog.self, from: data) { return old }
        // Written down at once: on the second start the history is always there.
        let new = WelcomeLog(isNew: !hadData)
        new.write(defaults)
        return new
    }
    func write(_ defaults: UserDefaults?) { if let defaults, let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) } }

    var opensWindow: Bool { isNew && !over }
    /// How many things the card in the menu counts. nil when there is no card.
    func card(_ s: WelcomeState) -> Int? {
        guard !isNew, !over, s.off.contains(where: { !s.isDeclined($0) }) else { return nil }
        return s.off.count
    }
}

/// Reads and changes the real settings. Tests and drawings bring their own.
@MainActor protocol WelcomeHost: AnyObject {
    func read() async -> WelcomeState
    func set(_ t: WelcomeThing, _ on: Bool)
    /// Offered and left off: Pulse does not bring it up again elsewhere.
    func decline(_ t: WelcomeThing)
    /// Has macOS ask about notifications, and waits for the answer.
    func askMacOS() async
}

/// The welcome window: which page is open, and what was chosen on it. Nothing
/// is changed before the main button is pressed.
@MainActor final class WelcomeModel: ObservableObject {
    enum Page: Equatable {
        /// Running from the downloaded disk.
        case disk
        case choose
        /// What leaves this Mac, before the switch goes on.
        case explain(WelcomeThing)
        case asking, result
    }

    @Published private(set) var page: Page
    @Published private(set) var chosen: Set<WelcomeThing> = []
    @Published private(set) var state: WelcomeState
    @Published private(set) var log: WelcomeLog { didSet { if log != oldValue { log.write(defaults) } } }
    /// Being moved to Applications.
    @Published private(set) var moving = false
    /// What the first page offers: everything, or only what is still off.
    @Published private(set) var offered: [WelcomeThing] = []
    /// Everything chosen on the way here, for the last page.
    private(set) var wanted: Set<WelcomeThing> = []

    let host: WelcomeHost
    private let defaults: UserDefaults?
    var isNew: Bool { log.isNew }

    init(host: WelcomeHost, log: WelcomeLog, defaults: UserDefaults?, onDisk: Bool = false, state: WelcomeState = WelcomeState()) {
        self.host = host; self.log = log; self.defaults = defaults; self.state = state
        page = onDisk ? .disk : .choose
        offer()
    }

    private func offer() {
        offered = isNew ? WelcomeThing.allCases : state.off
        chosen = Set(offered.filter { state.isOn($0) || (!$0.sends && !state.isDeclined($0)) })
    }

    /// Reads this Mac again. The first page keeps what is being chosen on it.
    func refresh() async {
        let now = await host.read()
        if now != state { state = now }
        if page == .asking, state.permission != .notAsked { page = .result }
    }

    /// Before the window opens, so its first page shows how things really are.
    func prepare() async { await refresh(); offer(); if page != .disk { page = .choose } }
    /// How many things the card in the menu counts.
    var card: Int? { log.card(state) }

    // MARK: The first page

    /// A switch. The two that send something explain themselves first.
    func flip(_ t: WelcomeThing) {
        if chosen.contains(t) { chosen.remove(t) } else if t.sends, !state.isOn(t) { page = .explain(t) } else { chosen.insert(t) }
    }
    func answer(_ yes: Bool) {
        guard case .explain(let t) = page else { return }
        if yes { chosen.insert(t) }
        page = .choose
    }

    /// "Start Pulse" and "Turn on".
    func start() async {
        guard page == .choose else { return }
        wanted = chosen
        decline()
        for t in offered where t != .notices && chosen.contains(t) != state.isOn(t) { host.set(t, chosen.contains(t)) }
        log.over = true
        // While macOS blocks them, the switch showed "off" though Pulse's own is on. Left alone, it stays on.
        if offered.contains(.notices), chosen.contains(.notices) != (state.permission == .blocked ? state.isOn(.notices) : state.notices) { host.set(.notices, chosen.contains(.notices)) }
        let ask = chosen.contains(.notices) && state.permission == .notAsked
        page = ask ? .asking : .result
        await refresh()
        guard page == .asking else { return }
        await host.askMacOS()
        await refresh()
        // An answer macOS does not explain, such as Pulse without a bundle.
        if page == .asking { skip() }
    }

    /// Goes on without macOS's answer, which may still come.
    func skip() { if page == .asking { page = .result } }

    /// "Not now", and the window's own close button. On the disk nothing was asked yet.
    func close() {
        guard page != .disk else { return }
        if !log.over { chosen = []; decline() }
        log.over = true
    }
    private func decline() { for t in offered where !chosen.contains(t) && !state.isOn(t) { host.decline(t) } }

    func move(_ how: () async -> Bool) async {
        guard page == .disk, !moving else { return }
        moving = true
        if await !how() { moving = false }
    }

    // MARK: The last page

    /// Chosen, and held back by macOS or MojoVerify.
    var held: [WelcomeThing] {
        // macOS can also refuse Open at login without saying that it waits for something.
        WelcomeThing.allCases.filter { wanted.contains($0) && (state.isHeld($0) || $0 == .login && !state.isOn($0)) }
    }
    var done: [WelcomeThing] { WelcomeThing.allCases.filter { state.isOn($0) && !held.contains($0) } }
    var left: [WelcomeThing] { WelcomeThing.allCases.filter { !held.contains($0) && !done.contains($0) } }

    #if DEBUG
    /// Any moment of the window, for drawing and for tests.
    func preview(_ page: Page, chosen: Set<WelcomeThing>? = nil, wanted: Set<WelcomeThing> = [], state: WelcomeState? = nil) {
        if let state { self.state = state; offer() }
        if let chosen { self.chosen = chosen }
        self.page = page; self.wanted = wanted
    }
    #endif
}
