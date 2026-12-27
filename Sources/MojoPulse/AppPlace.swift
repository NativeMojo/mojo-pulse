import AppKit
import Security

/// Where Pulse runs from, and the way into Applications. From the downloaded
/// disk macOS can't open it at login, and it can't update itself.
enum AppPlace {
    /// macOS runs a fresh download from a copy in a hidden place. This is where
    /// the user sees it.
    static func original(_ app: URL) -> URL {
        guard app.path.contains("/AppTranslocation/") else { return app }
        typealias Find = @convention(c) (CFURL, UnsafeMutablePointer<Unmanaged<CFError>?>?) -> Unmanaged<CFURL>?
        guard let security = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY), let f = dlsym(security, "SecTranslocateCreateOriginalPathForURL"),
              let found = unsafeBitCast(f, to: Find.self)(app as CFURL, nil) else { return app }
        return found.takeRetainedValue() as URL
    }

    /// A downloaded disk is a volume of its own that nobody can write to. An
    /// external drive with Pulse on it is not one.
    static func isDisk(_ app: URL, readOnly: (URL) -> Bool = { (try? $0.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly ?? false }) -> Bool {
        let place = original(app)
        return place.path.hasPrefix("/Volumes/") && readOnly(place)
    }
    static var runsFromDisk: Bool { isDisk(Bundle.main.bundleURL) }

    enum Trouble: Error { case notOurs, notCopied }

    /// Copies Pulse from the disk to a folder of apps and says where it is now.
    /// A Pulse that is there already goes to the Trash, unless it is as new.
    static func copy(_ app: URL, to folder: URL, trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) throws -> URL {
        let files = FileManager.default, to = folder.appendingPathComponent(app.lastPathComponent)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let there = files.fileExists(atPath: to.path)
        if there, let mine = build(app), let old = build(to), !PulseVersion.isNewer(mine, than: old), isSame(to, as: app) { return to }
        // Next to its place first, so a copy that breaks off leaves the old one alone.
        let new = folder.appendingPathComponent(".\(app.lastPathComponent).\(UUID().uuidString)")
        defer { try? files.removeItem(at: new) }
        try files.copyItem(at: app, to: new)
        guard isSame(new, as: app) else { throw Trouble.notOurs }
        // macOS checked this app when it was opened from the disk. Without this it
        // would run from a hidden place again.
        release(new)
        if there { try trash(to) }
        try files.moveItem(at: new, to: to)
        return to
    }

    private static func build(_ app: URL) -> String? { NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleVersion"] as? String }

    /// Whole, and signed by whoever signed the other one.
    static func isSame(_ copy: URL, as app: URL) -> Bool {
        var mine: SecStaticCode?, theirs: SecStaticCode?, rule: SecRequirement?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &mine) == errSecSuccess, let mine, SecStaticCodeCreateWithPath(copy as CFURL, [], &theirs) == errSecSuccess, let theirs,
              SecCodeCopyDesignatedRequirement(mine, [], &rule) == errSecSuccess, let rule else { return false }
        return SecStaticCodeCheckValidity(theirs, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode), rule) == errSecSuccess
    }

    private static func release(_ app: URL) {
        let mark = "com.apple.quarantine"
        removexattr(app.path, mark, XATTR_NOFOLLOW)
        guard let all = FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil) else { return }
        for case let u as URL in all { removexattr(u.path, mark, XATTR_NOFOLLOW) }
    }

    /// The Applications folder, or the user's own when only an administrator may
    /// write to the shared one.
    static var folder: URL {
        let shared = URL(fileURLWithPath: "/Applications")
        return FileManager.default.isWritableFile(atPath: shared.path) ? shared : FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
    }

    /// Moves Pulse and opens it from its new place once this one has closed.
    /// False when that did not work: then the disk's own window opens, where it
    /// can be dragged across by hand.
    @MainActor static func move() async -> Bool {
        let app = Bundle.main.bundleURL, from = original(app), folder = folder
        do {
            // Another Pulse would keep the old files busy.
            for other in NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "") where other != .current { other.terminate() }
            let place = try await Task.detached { try copy(from, to: folder) }.value
            try open(place, after: ProcessInfo.processInfo.processIdentifier)
            NSApp.terminate(nil)
            return true
        } catch {
            NSLog("MojoPulse: could not move to Applications: \(error.localizedDescription)")
            NSWorkspace.shared.open(from.deletingLastPathComponent())
            return false
        }
    }

    /// A small helper outlives this Pulse and opens the other one.
    static func open(_ app: URL, after pid: Int32, with opener: String = "/usr/bin/open") throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "n=0; while /bin/kill -0 \"$1\" 2>/dev/null && [ $n -lt 300 ]; do /bin/sleep 0.1; n=$((n+1)); done; exec \"$3\" \"$2\"", "sh", "\(pid)", app.path, opener]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        try p.run()
    }
}
