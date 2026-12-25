import CoreGraphics
import Foundation
import IOKit.pwr_mgt
import Sparkle

/// Keeps Pulse up to date. Sparkle does the work: it reads the feed, checks the
/// signature, replaces the app and starts it again. It shows no windows of its
/// own; what it has to say goes into the menu, the Alerts page and Settings.
///
/// The feed's address and the key that signs updates are in Info.plist
/// (SUFeedURL, SUPublicEDKey).
@MainActor
final class Updater: NSObject, ObservableObject {
    @Published private(set) var phase = UpdatePhase.idle
    @Published private(set) var check = UpdateCheck.idle
    @Published private(set) var log = UpdateLog() { didSet { if log != oldValue { save() } } }

    /// What the rest of Pulse knows. Set before `start()`.
    var isTesting: () -> Bool = { false }
    var isOffline: () -> Bool = { false }
    /// The menu or a window is open, so someone is looking at Pulse.
    var isInFront: () -> Bool = { false }
    var isWindowOpen: () -> Bool = { false }
    var isAway: () -> Bool = { Away.isAway() }
    var tell: (PulseVersion) -> Void = { _ in }
    var untell: () -> Void = {}
    /// Something went wrong after the notification's button was used, where nobody would see it.
    var showFailure: () -> Void = {}

    static var version: String {
        #if DEBUG
        if let sampleVersion { return sampleVersion }
        #endif
        return Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    }
    static var build: String { Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0" }
    /// The download, the unpacked copy and the old one, all at once.
    static let room: Int64 = 200_000_000
    private static let key = "pulse.update"
    /// How often Pulse looks for a quiet moment. Tests don't wait that long.
    static var quietEvery = 60.0

    private var sparkle: SPUUpdater?
    private let store: UserDefaults?
    private var switchPreview = false

    /// Someone asked for the update, or Pulse chose a quiet moment for it.
    private var wanted = false, alone = false, anyway = false, fromBanner = false
    /// Our own check is running in Sparkle, and not one of its daily ones.
    private var asking = false
    /// A new version is unpacked and goes in as soon as Pulse closes.
    private var prepared = false, dropping = false
    private var missedCheck = false
    private var cancel: (() -> Void)?, received: UInt64 = 0
    private var ready: ((SPUUserUpdateChoice) -> Void)?
    private var waiting: Task<Void, Never>?, fading: Task<Void, Never>?, quiet: Task<Void, Never>?, limit: Task<Void, Never>?

    /// `starting: false` builds it idle, for previews: it reads and writes nothing.
    init(starting: Bool = true) {
        store = starting ? .standard : nil
        super.init()
        if let data = store?.data(forKey: Self.key), let old = try? JSONDecoder().decode(UpdateLog.self, from: data) { log = old }
    }

    private func save() { if let store, let data = try? JSONEncoder().encode(log) { store.set(data, forKey: Self.key) } }

    /// Says what became of the last update, then begins the daily checks.
    /// Returns whether the window was open before Pulse closed itself.
    @discardableResult func start() -> Bool {
        guard store != nil, sparkle == nil, Bundle.main.bundleIdentifier != nil else { return false }
        let window = log.change.map { $0.windowOpen && $0.began } ?? false
        var log = log
        if log.started(build: Self.build, now: Date()) { phase = .failed(.notReplaced) }
        self.log = log
        let u = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: self)
        do { try u.start(); sparkle = u } catch { NSLog("MojoPulse: updates are not available: \(error.localizedDescription)") }
        quiet = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Self.quietEvery))
                self?.quietMoment()
            }
        }
        return window
    }

    func closing() { log.closedAt = Date() }

    // MARK: What people can do

    var card: UpdateCard? { log.card(phase, now: Date()) }

    /// Kept by Sparkle, so the choice made in its old window still counts.
    var updatesItself: Bool {
        get { sparkle?.automaticallyDownloadsUpdates ?? switchPreview }
        set {
            objectWillChange.send()
            switchPreview = newValue
            guard let sparkle else { return }
            sparkle.automaticallyDownloadsUpdates = newValue
            if !newValue { if prepared { drop() } } else if let v = log.found, !prepared, log.mayInstallAlone(v.build), !sparkle.sessionInProgress { sparkle.checkForUpdatesInBackground() }
        }
    }

    /// "Check for updates".
    func checkNow() {
        guard let sparkle, !phase.isBusy, check != .checking else { return }
        set(.checking)
        if !sparkle.sessionInProgress { sparkle.checkForUpdates() }
    }

    /// "Update now", and "Try again".
    func install(fromBanner: Bool = false) {
        guard sparkle != nil, !phase.isBusy else { return }
        wanted = true; alone = false; anyway = false; self.fromBanner = fromBanner
        untell()
        go()
    }

    /// "Update now anyway", while a network test runs.
    func installAnyway() { anyway = true; if phase == .waiting { go() } }

    func stop() {
        guard case .getting = phase else { return }
        let cancel = cancel
        calm()
        cancel?()
    }

    func notNow() { if case .failed = phase { phase = .idle }; log.notNow(Date()); untell() }
    func skip() { if case .failed = phase { phase = .idle }; log.skip(); untell(); if prepared { drop() } }
    func seen() { log.done = nil }

    /// Called when a screen that shows the card opens.
    func refresh() { if phase == .failed(.noRoom), Self.hasRoom { phase = .idle } }
    func backOnline() { if phase == .failed(.noInternet) { install(fromBanner: fromBanner) } }

    // MARK: Installing

    private static var hasRoom: Bool {
        guard let free = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage else { return true }
        return free >= room
    }

    /// The next step towards the new version, whichever that is.
    private func go() {
        guard wanted, let sparkle else { return }
        if isTesting(), !anyway { return wait() }
        waiting?.cancel(); waiting = nil
        if let ready { self.ready = nil; return begin(ready) }
        guard Self.hasRoom else { return fail(.noRoom) }
        phase = prepared ? .installing : .getting(0, of: log.found?.bytes ?? 0)
        // One of Sparkle's own checks may be running. `didFinish` comes back here.
        if !sparkle.sessionInProgress { asking = true; sparkle.checkForUpdates() }
    }

    /// A test takes a minute or two, and a new Pulse can wait that long.
    private func wait() {
        phase = .waiting
        guard waiting == nil else { return }
        waiting = Task { [weak self] in
            while let self, self.isTesting(), !self.anyway, !Task.isCancelled { try? await Task.sleep(for: .seconds(1)) }
            guard let self, !Task.isCancelled else { return }
            self.waiting = nil
            self.go()
        }
    }

    private func begin(_ reply: @escaping (SPUUserUpdateChoice) -> Void) {
        guard let to = log.found else { return reply(.dismiss) }
        phase = .installing
        log.change = .init(from: Self.version, to: to, byItself: alone, windowOpen: isWindowOpen(), began: true)
        reply(.install)
        // Pulse should be gone in a moment. If it is still here, macOS said no.
        limit = Task { [weak self] in
            try? await Task.sleep(for: .seconds(120))
            guard let self, !Task.isCancelled, self.phase == .installing else { return }
            self.fail(.notReplaced)
        }
    }

    private func fail(_ why: UpdateFailure) {
        let banner = fromBanner, tried = log.found?.build
        if alone, why == .notReplaced || why == .notSigned, let tried { log.gaveUp = tried; log.askNow(Date()) }
        // Alone, a lost connection is no news: tomorrow is another day.
        let quietly = alone && why != .notReplaced && why != .notSigned
        prepared = false
        calm()
        guard !quietly else { return }
        phase = .failed(why)
        if banner { showFailure() }
    }

    private func calm() {
        phase = .idle
        wanted = false; alone = false; anyway = false; fromBanner = false; asking = false
        cancel = nil; ready = nil
        waiting?.cancel(); waiting = nil; limit?.cancel(); limit = nil
        if log.change?.began == true { log.change = nil }
    }

    /// Takes back an unpacked version, so closing Pulse does not install it.
    private func drop() {
        prepared = false; log.change = nil
        guard let sparkle else { return }
        dropping = true
        if !sparkle.sessionInProgress { sparkle.checkForUpdates() }
    }

    // MARK: While nobody is looking

    private func quietMoment() {
        guard prepared, updatesItself, !phase.isBusy, let v = log.found, log.mayInstallAlone(v.build), !isTesting(), !isInFront(), isAway() else { return }
        wanted = true; alone = true; anyway = false; fromBanner = false
        go()
    }

    private func set(_ c: UpdateCheck) {
        check = c
        fading?.cancel()
        // An old answer is not an answer any more.
        guard c == .newest || c == .failed(offline: true) || c == .failed(offline: false) else { return }
        fading = Task { [weak self] in
            try? await Task.sleep(for: .seconds(c == .newest ? 30 : 600))
            if !Task.isCancelled { self?.check = .idle }
        }
    }

    // MARK: What Sparkle found

    private func remember(_ item: SUAppcastItem) {
        guard PulseVersion.isNewer(item.versionString, than: Self.build) else { return }
        log.saw(PulseVersion(name: item.displayVersionString, build: item.versionString, bytes: item.contentLength, news: UpdateNews.lines(item.itemDescription)), updatesItself: updatesItself, now: Date())
    }

    static func failure(_ error: Error, offline: Bool) -> UpdateFailure? {
        var chain: [NSError] = [], next: NSError? = error as NSError
        while let e = next, chain.count < 8 { chain.append(e); next = e.userInfo[NSUnderlyingErrorKey] as? NSError }
        func has(_ domain: String, _ codes: Int...) -> Bool { chain.contains { $0.domain == domain && codes.contains($0.code) } }
        // The person said no to macOS's question. That is an answer, not a problem.
        if has(SUSparkleErrorDomain, 4007, 4008) { return nil }
        if has(NSPOSIXErrorDomain, Int(ENOSPC)) || has(NSCocoaErrorDomain, NSFileWriteOutOfSpaceError) { return .noRoom }
        // Something wrong with the signature, before or after unpacking.
        if has(SUSparkleErrorDomain, 3001, 3002) { return .notSigned }
        if offline || has(NSURLErrorDomain, NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost, NSURLErrorDataNotAllowed) { return .noInternet }
        let code = chain.first { $0.domain == SUSparkleErrorDomain }?.code ?? 0
        return code == 1003 || code == 1005 || code >= 4000 ? .notReplaced : .download
    }

    private struct Refused: Error {}

    #if DEBUG
    static var sampleVersion: String?
    /// The test copy writes down what Sparkle said, word for word.
    var heard: (Error) -> Void = { _ in }
    func checkAsDaily() { if let sparkle, !sparkle.sessionInProgress { sparkle.checkForUpdatesInBackground() } }
    func preview(_ phase: UpdatePhase, _ check: UpdateCheck, _ log: UpdateLog, itself: Bool) {
        Self.sampleVersion = "2.1.0"
        self.phase = phase; self.check = check; self.log = log; updatesItself = itself
    }
    #endif
}

// MARK: - Sparkle asks

extension Updater: SPUUpdaterDelegate {
    func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        // A download would spoil the numbers of a network test.
        guard updateCheck != .updates, isTesting(), !anyway else { return }
        missedCheck = true
        Task { [weak self] in
            while let self, self.isTesting() { try? await Task.sleep(for: .seconds(5)) }
            guard let self, self.missedCheck, let sparkle = self.sparkle, !sparkle.sessionInProgress else { return }
            self.missedCheck = false
            sparkle.checkForUpdatesInBackground()
        }
        throw Refused()
    }

    func updater(_ updater: SPUUpdater, shouldProceedWithUpdate updateItem: SUAppcastItem, updateCheck: SPUUpdateCheck) throws {
        remember(updateItem)
        if updateCheck != .updates, updatesItself, !log.mayInstallAlone(updateItem.versionString) { throw Refused() }
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: any Error) {
        // Sparkle also says this about a version it was told to skip.
        if let latest = (error as NSError).userInfo[SPULatestAppcastItemFoundKey] as? SUAppcastItem, PulseVersion.isNewer(latest.versionString, than: Self.build) { return }
        guard log.found != nil else { return }
        log.found = nil; log.askFrom = nil
        untell()
    }

    /// The new version is unpacked. It goes in when Pulse closes, or sooner if a quiet moment comes.
    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        remember(item)
        prepared = true
        if let to = log.found { log.change = .init(from: Self.version, to: to, byItself: true, windowOpen: false, began: false) }
        return false
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: any Error) {
        // Only a bad signature is worth telling when nobody asked.
        guard !asking, !(error is Refused), Self.failure(error, offline: false) == .notSigned else { return }
        log.gaveUp = log.found?.build
        phase = .failed(.notSigned)
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        let mine = asking
        asking = false
        // Sparkle was busy with a check of its own when something was asked of it.
        Task {
            guard let sparkle, !sparkle.sessionInProgress else { return }
            if dropping || check == .checking { sparkle.checkForUpdates() } else if wanted, !mine, phase != .waiting { go() }
        }
    }
}

// MARK: - Sparkle speaks

extension Updater: SPUUserDriver {
    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: true, sendSystemProfile: false))
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) { cancel = cancellation }

    func showUpdateFound(with appcastItem: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        remember(appcastItem)
        let unpacked = state.stage == .installing
        if dropping {
            dropping = false
            return reply(unpacked ? .skip : .dismiss)
        }
        guard wanted else {
            if check == .checking { set(.idle); log.told = log.found?.build } else {
                // With the switch on, getting this far means macOS wants someone to agree.
                if updatesItself, !unpacked { log.askNow(Date()) }
                if let v = log.found, log.shouldTell(updatesItself: updatesItself, Date()) { log.told = v.build; tell(v) }
            }
            return reply(.dismiss)
        }
        asking = true; prepared = unpacked
        set(.idle)
        if unpacked { ready = reply; go() } else { reply(.install) }
    }

    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: any Error) {}

    func showUpdateNotFoundWithError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        dropping = false
        if wanted { calm() }
        if check == .checking || log.found == nil { set(.newest) }
        acknowledgement()
    }

    func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        dropping = false
        #if DEBUG
        heard(error)
        #endif
        if wanted {
            if let why = Self.failure(error, offline: isOffline()) { fail(why) } else { calm() }
        } else if check == .checking { set(.failed(offline: Self.failure(error, offline: isOffline()) == .noInternet)) }
        acknowledgement()
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        cancel = cancellation; received = 0
        phase = .getting(0, of: log.found?.bytes ?? 0)
    }

    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {
        if case .getting(let part, _) = phase, expectedContentLength > 0 { phase = .getting(part, of: expectedContentLength) }
    }

    func showDownloadDidReceiveData(ofLength length: UInt64) {
        received += length
        guard case .getting(let shown, let all) = phase else { return }
        // Hundreds of small pieces a second; the bar needs a hundred in all.
        if received >= all || received - min(shown, received) >= max(all / 100, 50_000) { phase = .getting(all > 0 ? min(received, all) : received, of: all) }
    }

    func showDownloadDidStartExtractingUpdate() { cancel = nil; phase = .installing }
    func showExtractionReceivedProgress(_ progress: Double) {}

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        guard wanted else { return reply(.dismiss) }
        ready = reply
        go()
    }

    func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool, retryTerminatingApplication: @escaping () -> Void) { phase = .installing }
    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) { acknowledgement() }
    func showUpdateInFocus() {}

    func dismissUpdateInstallation() {
        cancel = nil; ready = nil
        if asking, phase.isBusy { calm() }
    }
}

/// Whether anyone is using this Mac.
enum Away {
    static func isAway() -> Bool {
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        return isAway(idle: idle, screenHeld: screenHeld())
    }

    /// A film or a call keeps the screen on without a key being touched.
    static func isAway(idle: TimeInterval, screenHeld: Bool) -> Bool { idle >= (screenHeld ? 1800 : 300) }

    private static func screenHeld() -> Bool {
        var found: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsStatus(&found) == kIOReturnSuccess, let all = found?.takeRetainedValue() as? [String: Int] else { return false }
        return (all[kIOPMAssertionTypePreventUserIdleDisplaySleep as String] ?? 0) > 0
    }
}
