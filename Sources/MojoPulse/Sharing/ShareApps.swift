import Foundation
import Security

/// The apps MojoVerify lets anyone name, so naming one says nothing about who
/// uses it. A copy ships with Pulse: the exact list can be shown before anything
/// was ever asked of MojoVerify.
struct PublicApps: Codable, Equatable, Sendable {
    struct App: Codable, Equatable, Sendable { let name: String, software: [String] }
    let apps: [App]

    static let none = PublicApps(apps: [])
    static let bundled: PublicApps = {
        var file = Bundle.main.url(forResource: "AlertApps", withExtension: "json")
        #if DEBUG
        file = file ?? URL(fileURLWithPath: "Resources/AlertApps.json")
        #endif
        guard let file, let data = try? Data(contentsOf: file), let list = try? JSONDecoder().decode(PublicApps.self, from: data) else {
            NSLog("MojoPulse: the list of public apps could not be read"); return none
        }
        return list
    }()

    func has(_ software: String) -> Bool { software.hasPrefix("apple:com.apple.") || apps.contains { $0.software.contains(software) } }
    /// Whether it may be named to someone who never had it.
    func isKnown(_ software: String) -> Bool {
        software.hasPrefix("apple:") ? MacPart.knows(id: String(software.dropFirst(6))) : has(software)
    }
    /// The name to show for it.
    func name(_ software: String) -> String {
        if let app = apps.first(where: { $0.software.contains(software) }) { return app.name }
        guard software.hasPrefix("apple:") else { return software }
        return MacPart.name(id: String(software.dropFirst(6)))
    }
}

/// Parts of macOS people never open themselves, in words.
struct MacPart {
    /// "Photo analysis", and what it did: "Photos looked through your pictures".
    let name: String, did: String

    private static let parts: [String: MacPart] = {
        let photos = MacPart(name: "Photo analysis", did: "Photos looked through your pictures"), search = MacPart(name: "Spotlight", did: "Spotlight indexed your files")
        let icloud = MacPart(name: "iCloud", did: "iCloud kept your files in step"), smart = MacPart(name: "Apple Intelligence", did: "Apple Intelligence worked in the background")
        return ["mediaanalysisd": photos, "photoanalysisd": photos, "photolibraryd": photos,
                "mds": search, "mds_stores": search, "mdworker": search, "mdworker_shared": search, "corespotlightd": search, "spotlightknowledged": search,
                "cloudd": icloud, "bird": icloud, "fileproviderd": icloud, "intelligenceplatformd": smart, "suggestd": smart,
                "backupd": MacPart(name: "Time Machine", did: "Time Machine made a backup"), "softwareupdated": MacPart(name: "Software Update", did: "macOS got an update ready"),
                "WindowServer": MacPart(name: "The screen", did: "macOS worked hard to draw the screen"), "syspolicyd": MacPart(name: "App safety check", did: "macOS checked apps before opening them")]
    }()

    static let suffix = ", part of macOS"
    static func named(_ process: String) -> MacPart? { parts[process] }
    /// A name Pulse has words for. Anyone can report `com.apple.anything`, so other
    /// names from other Macs are shown only when the same happened here.
    static func knows(id: String) -> Bool { apps[id] != nil || parts.keys.contains { id == "com.apple.\($0)" } }
    /// "Photo analysis, part of macOS". Apps are known by their own name.
    static func name(id: String) -> String {
        let last = id.split(separator: ".").last.map(String.init) ?? id
        if let p = parts[last] { return p.name + suffix }
        if let app = apps[id] { return app }
        return last + suffix
    }
    private static let apps = ["com.apple.Safari": "Safari", "com.apple.Photos": "Photos", "com.apple.finder": "Finder", "com.apple.mail": "Mail", "com.apple.Music": "Music", "com.apple.TV": "TV",
                               "com.apple.MobileSMS": "Messages", "com.apple.iCal": "Calendar", "com.apple.Notes": "Notes", "com.apple.Preview": "Preview", "com.apple.Maps": "Maps", "com.apple.FaceTime": "FaceTime"]
}

/// What a program is called by its signature: `TEAMID:com.example.App`, or
/// `apple:com.apple.…`. Only a signature that checks out has one, so a copied
/// name never does.
enum SoftwareID {
    private static let shells: Set<String> = ["sh", "bash", "zsh", "fish", "dash", "ksh", "tcsh", "csh", "tmux", "screen", "osascript", "swift", "env"]

    /// The app this path is in, or the program itself. nil for what only runs
    /// something of the user's: how busy a script is says nothing about its language.
    static func target(_ path: String) -> String? {
        guard path.hasPrefix("/"), !path.contains("*") else { return nil }
        let file = (path as NSString).lastPathComponent
        if ToolIdentity.isInterpreter(file) || shells.contains(file) || ["/bin/", "/sbin/", "/usr/bin/"].contains(where: path.hasPrefix) { return nil }
        // Compilers and test runners inside Xcode: they fail because of the project, not because of Xcode.
        if path.contains(".app/Contents/Developer/") { return nil }
        let parts = path.split(separator: "/")
        guard let app = parts.firstIndex(where: { $0.hasSuffix(".app") }) else { return path }
        return "/" + parts[...app].joined(separator: "/")
    }

    /// Reads the signature. Slow the first time, so never on the main thread.
    nonisolated static func read(_ path: String) -> String? {
        // The disk does not mind capitals, but `claude` is not Claude.app.
        guard let target = target(path), let name = try? URL(fileURLWithPath: target).resourceValues(forKeys: [.nameKey]).name, name == (target as NSString).lastPathComponent else { return nil }
        let stamp = stamp(target)
        lock.lock(); let hit = cache[target]; lock.unlock()
        if let hit, hit.stamp == stamp { return hit.id }
        let id = signed(target)
        lock.lock(); cache[target] = (stamp, id); lock.unlock()
        return id
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: (stamp: String, id: String?)] = [:]

    private static func stamp(_ path: String) -> String {
        guard let a = try? FileManager.default.attributesOfItem(atPath: path) else { return "missing" }
        return "\(a[.systemFileNumber] ?? 0)-\((a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)-\(a[.size] ?? 0)"
    }

    private static func signed(_ path: String) -> String? {
        var code: SecStaticCode?, info: CFDictionary?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        // The program itself is checked, not every picture in the app, and nothing is asked of the network.
        let flags = SecCSFlags(rawValue: kSecCSDoNotValidateResources).union(.noNetworkAccess)
        func holds(_ rule: String) -> Bool {
            var r: SecRequirement?
            return SecRequirementCreateWithString(rule as CFString, [], &r) == errSecSuccess && r != nil && SecStaticCodeCheckValidity(code, flags, r) == errSecSuccess
        }
        let apple = holds("anchor apple")
        guard apple || holds("anchor apple generic"), SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let about = info as? [String: Any], let id = about[kSecCodeInfoIdentifier as String] as? String, !id.isEmpty else { return nil }
        if apple { return id.hasPrefix("com.apple.") ? "apple:\(id)" : nil }
        return (about[kSecCodeInfoTeamIdentifier as String] as? String).map { "\($0):\(id)" }
    }
}
