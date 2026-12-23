import Foundation
import Combine

/// Offers an App Check report the moment a new app, installer, or disk image
/// lands in ~/Downloads (optionally Desktop too) — BEFORE the user double-
/// clicks it. The offer is a notification; clicking it (or its "Check It"
/// button) opens the App Check window on that file.
///
/// Quiet by design: it only fires for *quarantined* arrivals (quarantine =
/// it really came from the internet) of launchable types, existing files
/// seed silently at start, and each file offers at most once (path-keyed
/// notification id). macOS's own Downloads-folder consent prompt appears on
/// the first directory read — the one-time consent this feature ships
/// behind; the Settings toggle is the off-switch.
@MainActor
final class DownloadsWatch {
    private let settings: Settings
    private let notifications: NotificationManager

    private struct Watcher {
        let dir: URL
        let source: DispatchSourceFileSystemObject
    }
    private var watchers: [Watcher] = []
    /// Directory path → entry names already seen (and therefore never offered).
    private var known: [String: Set<String>] = [:]
    private var settle: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()

    /// Launchable arrivals worth an offer. Plain documents never notify.
    private static let interesting: Set<String> = ["app", "pkg", "mpkg", "dmg"]

    init(settings: Settings, notifications: NotificationManager) {
        self.settings = settings
        self.notifications = notifications
        settings.$appCheckWatchDownloads
            .dropFirst().removeDuplicates()
            .afterChange()
            .sink { [weak self] _ in self?.restart() }
            .store(in: &cancellables)
        settings.$appCheckWatchDesktop
            .dropFirst().removeDuplicates()
            .afterChange()
            .sink { [weak self] _ in self?.restart() }
            .store(in: &cancellables)
        start()
    }

    private func watchedDirs() -> [URL] {
        guard settings.appCheckWatchDownloads else { return [] }
        let home = FileManager.default.homeDirectoryForCurrentUser
        var dirs = [home.appendingPathComponent("Downloads", isDirectory: true)]
        if settings.appCheckWatchDesktop {
            dirs.append(home.appendingPathComponent("Desktop", isDirectory: true))
        }
        return dirs
    }

    func start() {
        for dir in watchedDirs() {
            seed(dir)
            watch(dir)
        }
    }

    func stop() {
        settle?.cancel()
        settle = nil
        for w in watchers { w.source.cancel() }   // cancel handler closes the fd
        watchers.removeAll()
    }

    private func restart() {
        stop()
        known.removeAll()
        start()
    }

    /// Adopt everything already present without offering — only NEW arrivals
    /// after this point count. (This first read is also what triggers the
    /// one-time macOS Downloads consent prompt.)
    private func seed(_ dir: URL) {
        known[dir.path] = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)).map(Set.init) ?? []
    }

    private func watch(_ dir: URL) {
        let fd = open(dir.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        source.setEventHandler { [weak self] in self?.scheduleScan() }
        source.setCancelHandler { close(fd) }
        source.resume()
        watchers.append(Watcher(dir: dir, source: source))
    }

    /// Directory events arrive in bursts while a download finishes (temp
    /// file, rename, quarantine stamp). Coalesce and let things settle so we
    /// read the final name with its quarantine attribute in place.
    private func scheduleScan() {
        settle?.cancel()
        settle = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            self?.scanAll()
        }
    }

    private func scanAll() {
        for w in watchers { scan(w.dir) }
    }

    private func scan(_ dir: URL) {
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return }
        let current = Set(entries)
        let previous = known[dir.path] ?? []
        known[dir.path] = current

        for name in current.subtracting(previous) {
            guard !name.hasPrefix("."),
                  Self.interesting.contains((name as NSString).pathExtension.lowercased()) else { continue }
            let url = dir.appendingPathComponent(name)
            // Quarantined and not yet user-approved = genuinely fresh from
            // the internet and never opened. Anything else — a local build, a
            // file moved from elsewhere, an already-blessed download — stays
            // silent.
            guard let q = AppCheckEngine.quarantineInfo(url: url), !q.approved else { continue }
            notifications.postAppCheckOffer(displayName: name, path: url.path)
        }
    }
}
