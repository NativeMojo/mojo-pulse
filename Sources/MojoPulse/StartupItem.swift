import Foundation
import Security

/// Something that starts by itself, in words a person knows: what it is called,
/// what really starts, and who made it. Made from an alert's context, so older
/// alerts, which only know a label and a path, still get a name.
struct StartupItem: Equatable, Sendable {
    /// What the signature says, checked against Apple's root and not only read.
    enum Sign: String, Sendable {
        case nobody, named, store
        /// Signed, but not by anyone Apple knows, or changed since.
        case stranger
        /// The file is gone, or Pulse may not read it.
        case unread
    }

    let label: String?
    /// The item's own file, in one of the startup folders.
    let file: String?
    /// The program or script that really starts. nil when it is a command, not a file.
    let runs: String?
    /// The program that reads the script: "python3.14".
    let by: String?
    /// nil until Pulse has looked.
    let sign: Sign?
    let maker: String?
    /// What macOS calls it in Login Items.
    let login: String?

    enum Key { static let file = "item_file", runs = "item_runs", by = "item_by", sign = "item_sign", maker = "item_maker", login = "item_login" }

    init(_ c: [String: String]) {
        func v(_ k: String) -> String? { AlertWords.value(c, k) }
        label = v("name"); file = v(Key.file); by = v(Key.by); sign = v(Key.sign).flatMap(Sign.init); maker = v(Key.maker); login = v(Key.login)
        // An older alert knows only the first program, which may be the one that reads the script.
        runs = v(Key.runs) ?? (sign == nil ? v("path").flatMap { $0.hasPrefix("/") && !$0.hasSuffix(".plist") && Runner.of($0) == nil ? $0 : nil } : nil)
    }

    // MARK: Its name

    /// "Maestro: team1", "GoogleUpdater", "sync agent".
    var name: String { app ?? parts.name }
    /// What several items have in common: "Maestro" in "com.example.maestro.v4.team1".
    var product: String? { app == nil ? parts.product : nil }
    /// The name without the product.
    var rest: String { app ?? parts.rest }

    /// The app it is part of, if any.
    var app: String? { runs.flatMap(ToolIdentity.outermostApp).map { String(($0 as NSString).lastPathComponent.dropLast(4)) } }

    private var parts: (name: String, product: String?, rest: String) {
        guard let label else { return ("A new item", nil, "A new item") }
        // The name of the file, because the file could not be read: nothing to take apart.
        if label.hasSuffix(".plist") { let n = String(label.dropLast(6)); return (n, nil, n) }
        func only(_ n: String) -> (String, String?, String) { (n, nil, n) }
        if let f = Self.formula(label) { return only(f) }
        var words = label.split(separator: ".").map(String.init).filter { w in !w.allSatisfy(\.isNumber) && w.range(of: #"^v\d+$"#, options: .regularExpression) == nil }
        // Who made it, as far as the label says. Not part of the name, unless nothing else is left.
        var company: String?
        if words.count > 1, Self.mine.contains(words[0].lowercased()) { words.removeFirst() } else if words.count > 1, Self.endings.contains(words[0].lowercased()) {
            words.removeFirst(); if words.count > 1 { company = words.removeFirst() }
        }
        guard let last = words.last else { return only(label) }
        // "agent" alone says nothing.
        if Self.vague.contains(last.lowercased()) {
            if words.count > 1 { words.removeLast(); words[words.count - 1] += " " + last } else if let company { return only("\(AlertWords.upperFirst(company)) \(last)") }
        }
        guard words.count > 1 else { return only(words[0]) }
        let product = AlertWords.upperFirst(words[0]), rest = words.dropFirst().joined(separator: " ")
        return rest.lowercased() == product.lowercased() ? only(rest) : ("\(product): \(rest)", product, rest)
    }

    /// "sh.brew.postgresql@17" is PostgreSQL 17.
    private static func formula(_ label: String) -> String? {
        guard let start = ["sh.brew.", "homebrew.mxcl."].first(where: label.hasPrefix) else { return nil }
        let bits = label.dropFirst(start.count).split(separator: "@", maxSplits: 1).map(String.init)
        guard let formula = bits.first else { return nil }
        let known = ["postgresql": "PostgreSQL", "mysql": "MySQL", "mariadb": "MariaDB", "mongodb-community": "MongoDB", "nginx": "nginx", "php": "PHP"][formula] ?? AlertWords.upperFirst(formula)
        return bits.count > 1 ? "\(known) \(bits[1])" : known
    }

    private static let endings: Set<String> = ["com", "org", "net", "io", "sh", "us", "dev", "app", "co", "ai", "me", "info", "de", "uk", "fr", "nl", "eu", "ch", "ca", "au", "jp", "tv", "xyz", "cloud", "tech", "edu", "gov"]
    private static let mine: Set<String> = ["local", "user", "my"]
    private static let vague: Set<String> = ["agent", "daemon", "helper", "updater", "update", "service", "xpcservice", "launcher", "app", "server", "xpc", "login", "check", "wake"]

    // MARK: Who made it

    /// Well-known makers, by the word in the label. A label is only text, so
    /// one of these without that maker's signature is worth a look.
    private static let makers = ["apple": "Apple", "google": "Google", "microsoft": "Microsoft", "adobe": "Adobe", "docker": "Docker", "dropbox": "Dropbox", "spotify": "Spotify", "mozilla": "Mozilla", "oracle": "Oracle",
                                 "zoom": "Zoom", "openai": "OpenAI", "anthropic": "Anthropic", "1password": "1Password", "logitech": "Logitech", "nvidia": "NVIDIA", "vmware": "VMware", "cisco": "Cisco", "teamviewer": "TeamViewer"]

    /// Carries a well-known maker's name without the signature.
    var pretends: String? {
        guard sign == .nobody || sign == .stranger, !isBrew, let w = label?.split(separator: ".").map({ $0.lowercased() }), w.count > 1 else { return nil }
        return Self.makers[Self.endings.contains(w[0]) ? w[1] : w[0]]
    }

    private var isBrew: Bool {
        guard let runs, app == nil else { return false }
        return ["/opt/homebrew/", "/usr/local/Cellar/", "/usr/local/opt/"].contains(where: runs.hasPrefix)
    }

    /// Pulse can say who made it.
    var isKnown: Bool { sign == .named || sign == .store || sign == .nobody && isBrew }
    /// Worth a look before the others.
    var isOdd: Bool {
        guard let sign, !isKnown else { return false }
        return sign != .nobody || pretends != nil || by == nil || runs == nil || AlertWords.place(runs).map { ["Downloads", "another disk", "a disk image", "a temporary folder"].contains($0.short) } == true
    }

    /// Its kind and where it is: "A Python script in your home folder".
    private var what: String {
        guard let runs else { return by.map { "Runs a command with \($0)" } ?? "A program" }
        let kind = by == nil ? runs.hasSuffix(".app") ? "An app" : "A program" : Runner.script(by!)
        if by != nil, let app { return "\(kind) inside \(app)" }
        guard let p = AlertWords.place(runs) else { return kind }
        switch p.short {
        case "the Desktop": return "\(kind) on your Desktop"
        case "another disk": return "\(kind) on another disk"
        case "an unusual folder": return runs.hasPrefix("/Library/") ? "\(kind) in this Mac\u{2019}s Library folder" : "\(kind) in \(AlertWords.folder(runs))"
        default: return "\(kind) in \(p.long)"
        }
    }

    /// The line under its name.
    var sub: String {
        switch sign {
        case nil: return "Checking who made it"
        case .unread: return "Pulse cannot read its file."
        case .named: return "Made by \(maker ?? "a known developer")"
        case .store: return "From the App Store"
        case .nobody, .stranger:
            if let p = pretends { return "Calls itself \(p), but \(p) did not sign it." }
            if isBrew { return Self.formula(label ?? "") == nil ? "A program from Homebrew" : "A service from Homebrew" }
            if sign == .stranger { return "\(what). No known maker signed it." }
            return by != nil && runs != nil ? what : "\(what). Nobody signed it."
        }
    }

    /// The same for the menu, where a date follows and there is room for one thing.
    var brief: String {
        guard sign == .nobody || sign == .stranger, !isBrew else { return sub.hasSuffix(".") ? String(sub.dropLast()) : sub }
        if let p = pretends { return "Not signed by \(p)" }
        if by != nil, runs == nil { return what }
        return sign == .stranger ? "No known maker signed it" : by == nil ? "Nobody signed it" : what
    }

    /// About the only new item: what it is, and when to allow it.
    var about: String {
        func allow(_ know: String) -> String { "If you \(know) it, allow it and Pulse stops asking." }
        switch sign {
        case nil: return "Pulse is checking who made it. " + allow("know")
        case .unread: return "Pulse cannot read its file, so it cannot say who made it. " + allow("know")
        case .named: return "\(maker ?? "A known developer") made it. " + allow("installed")
        case .store: return "It is from the App Store. " + allow("installed")
        case .nobody, .stranger:
            let there = "If you put it there, allow it and Pulse stops asking."
            if let p = pretends { return "It calls itself \(p), but \(p) did not sign it. Allow it only if you put it there yourself." }
            if isBrew { return "It is \(AlertWords.lowerFirst(sub)). " + allow("installed") }
            let it = what.hasPrefix("Runs") ? "It \(AlertWords.lowerFirst(what))" : "It is \(AlertWords.lowerFirst(what))"
            if sign == .stranger { return "\(it), and no known maker signed it. \(there)" }
            return by != nil && runs != nil ? "\(it). \(there)" : "\(it), and nobody signed it. \(there)"
        }
    }

    // MARK: When it is open

    struct Fact: Equatable { let name: String, value: String; var isCode = false, after = "" }

    var facts: [Fact] {
        let starts = runs.map { Fact(name: "Starts", value: AlertWords.short($0), isCode: true) } ?? by.map { Fact(name: "Starts", value: "A command with \($0), written in the item itself") }
        let made: String = switch sign {
        case nil: "Checking"
        case .unread: "Not known. Pulse cannot read its file."
        case .named: maker ?? "A known developer"
        case .store: "A developer in the App Store"
        case .stranger: "Not known. The signature is not from a maker Apple knows."
        case .nobody: "Nobody signed it" + (pretends != nil ? "" : isBrew ? ". That is normal for Homebrew." : by != nil && runs != nil ? ". That is normal for a script." : "")
        }
        return [label.map { Fact(name: "Full name", value: $0, isCode: true) }, starts, Fact(name: "Made by", value: made), login.map { Fact(name: "In Login Items", value: $0, after: ", under \(Self.section())") }].compactMap { $0 }
    }

    /// The heading macOS gives these in Login Items.
    static func section(_ major: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion) -> String {
        major >= 27 ? "Background App Activity" : major == 26 ? "App Background Activity" : "Allow in the Background"
    }

    /// What to show in the Finder: what starts, or else the item's own file.
    func shown(exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> String? { [runs, file].compactMap { $0 }.first { $0.hasPrefix("/") && exists($0) } }
}

/// The words for all new startup items together, the same everywhere.
struct StartupItems: Equatable {
    let all: [StartupItem]
    init(_ incidents: [Incident]) { self.init(contexts: incidents.map(\.context)) }
    init(contexts: [[String: String]]) { all = contexts.map(StartupItem.init) }

    /// All of them give the same name themselves, and no signature says more.
    var product: String? {
        guard all.count > 1, let p = all[0].product, all.allSatisfy({ $0.product == p && !$0.isKnown && $0.pretends == nil }) else { return nil }
        return p
    }

    /// The ones to look at first lead, and the ones with a maker come last.
    static func order(_ incidents: [Incident]) -> [Incident] { order(incidents) { StartupItem($0.context) } }
    private static func order<T>(_ all: [T], _ item: (T) -> StartupItem) -> [T] {
        let rank = all.map { x in let i = item(x); return i.isOdd ? 0 : !i.isKnown ? 1 : i.sign == .nobody ? 3 : 2 }
        return (0...3).flatMap { r in zip(all, rank).filter { $0.1 == r }.map(\.0) }
    }

    var title: String { all.count == 1 ? "1 new startup item" : "\(all.count) new startup items" }

    /// "They call themselves Maestro", or the names that fit.
    func sub(room: Int = 32) -> String { product.map { "They call themselves \($0)" } ?? names(room: room) }

    /// "sync agent, Docker and Redis". Long names must not cut off how many more there are.
    func names(room: Int = 42) -> String {
        let n = Self.order(all) { $0 }.map(\.name).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        if n.count < 3 { return AlertWords.list(n) }
        let some = AlertWords.list(n, limit: 3)
        if n.count < 5, some.count <= room { return some }
        let two = AlertWords.list(n)
        return two.count <= room ? two : "\(n[0]) and \(n.count - 1) more"
    }

    /// "Maestro: website, team1, team2 and team3".
    var past: String {
        guard let product else { return names(room: 60) }
        return "\(product): " + AlertWords.list(Self.order(all) { $0 }.map(\.rest).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }, limit: 3)
    }

    var question: String {
        if let product { return "Did you set up \(product)?" }
        return all.count == 1 ? "Do you know \(all[0].name)?" : "Do you know these?"
    }

    var why: String {
        let n = all.count
        if n == 1 { return all[0].about }
        if let product { return "\(n == 2 ? "Both" : "All \(n)") call themselves \(product). If you set it up, allow them and Pulse stops asking." }
        let known = all.filter(\.isKnown).count, odd = all.filter(\.isOdd).count, waiting = all.filter { $0.sign == nil }.count
        var out: [String] = []
        if waiting == n { out.append("Pulse is checking who made them.") } else if known == n { out.append("Pulse found out who made \(n == 2 ? "both" : "all \(n)").") } else if known > 0 { out.append("Pulse found out who made \(known == 1 ? "one" : "\(known)") of them.") } else if waiting == 0 { out.append("Nobody signed them, so Pulse cannot say who made them.") }
        if odd > 0 { out.append(odd == n ? "Look at each one." : odd == 1 ? "Look at the first one." : "Look at the first \(odd).") }
        return (out + ["If you know \(n == 2 ? "both" : "all \(n)"), allow them and Pulse stops asking."]).joined(separator: " ")
    }

    /// What to do about one nobody knows.
    var then: [String] {
        let logins = Set(all.map(\.login)), one = all.count == 1, section = StartupItem.section()
        let off: String
        if logins.count == 1, let l = logins.first ?? nil {
            let script = all.allSatisfy { $0.by != nil && $0.by == l }
            off = "Look for \(l) under \(section)" + (script ? ": macOS lists a script by the program that runs it." : ".")
        } else if logins == [nil] { off = "It stops running at the next login." } else { off = "Click an item above to see what macOS calls it there." }
        return ["Turn it off in Login Items. \(off)", product != nil && !one ? "Not sure? Click it above to see its file, and search the web for its full name." : "Not sure? Search the web for its full name before you remove it."]
    }
}

// MARK: - What really starts

/// Programs that only start or read something else.
enum Runner: Equatable {
    /// Starts another program: env, nice, open.
    case wrapper
    /// Reads a script: python, bash, osascript.
    case reader
    /// A tool of macOS that works on what it is given: curl, rsync.
    case tool

    private static let wrappers: Set<String> = ["env", "nice", "nohup", "caffeinate", "time", "timeout", "arch", "taskpolicy", "open", "sudo", "exec"]
    private static let shells: Set<String> = ["sh", "bash", "zsh", "dash", "fish", "ksh", "csh", "tcsh"]

    static func of(_ program: String) -> Runner? {
        let n = (program as NSString).lastPathComponent.lowercased()
        if wrappers.contains(n) { return .wrapper }
        if shells.contains(n) || n == "osascript" || n == "pypy" || ToolIdentity.isInterpreter(n) { return .reader }
        return ["/bin/", "/sbin/", "/usr/bin/", "/usr/sbin/"].contains(where: program.hasPrefix) ? .tool : nil
    }

    /// "A Python script"
    static func script(_ by: String) -> String {
        let n = by.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "0123456789."))
        if shells.contains(n) { return "A shell script" }
        return ["python": "A Python script", "pypy": "A Python script", "node": "A Node script", "ruby": "A Ruby script", "perl": "A Perl script", "php": "A PHP script", "osascript": "An AppleScript", "java": "A Java program"][n] ?? "A script"
    }

    /// What really starts, and the program that reads it. No file when the
    /// command itself is all there is. Words from the command are never kept:
    /// they can hold keys.
    static func resolve(_ words: [String], folder: String? = nil) -> (runs: String?, by: String?) {
        guard let first = words.first, !first.isEmpty else { return (nil, nil) }
        let name = (first as NSString).lastPathComponent, rest = Array(words.dropFirst())
        guard let kind = of(first) else { return (first, nil) }
        if rest.isEmpty { return (first, nil) }
        if kind == .tool { return (nil, name) }
        func isFile(_ w: String) -> Bool { w.contains("/") && !w.hasPrefix("-") && !w.contains("://") && w.split(separator: "/", omittingEmptySubsequences: false)[0].contains("=") == false }
        func full(_ w: String) -> String { w.hasPrefix("/") ? w : folder.map { (($0 as NSString).appendingPathComponent(w) as NSString).standardizingPath } ?? w }
        for (i, w) in rest.enumerated() {
            if kind == .reader {
                if ["-c", "-lc", "-ic", "-lic", "-e", "-le", "--eval", "-m", "-p"].contains(w) {
                    // One plain program or script is as good as a file.
                    guard w.hasSuffix("c"), i + 1 < rest.count, !rest[i + 1].contains(where: { ";|&$`<>()\n\"'\\".contains($0) }) else { return (nil, name) }
                    let inner = rest[i + 1].split(separator: " ").map(String.init), plain = inner.first == "exec" ? Array(inner.dropFirst()) : inner
                    guard let p = plain.first, p.hasPrefix("/") else { return (nil, name) }
                    return resolve(plain, folder: folder)
                }
                if isFile(w) { return (full(w), name) }
                if !w.hasPrefix("-"), [".py", ".js", ".mjs", ".cjs", ".ts", ".rb", ".pl", ".php", ".sh", ".zsh", ".scpt", ".applescript", ".jar"].contains(where: w.hasSuffix) { return (full(w), name) }
            } else {
                if name == "open" {
                    if w == "-b" { return (nil, name) }
                    if w == "-a", i + 1 < rest.count { let a = rest[i + 1]; return (a.hasPrefix("/") ? a : "/Applications/\(a.hasSuffix(".app") ? a : a + ".app")", nil) }
                }
                if of(w) != nil, !w.hasPrefix("-") { return resolve(Array(rest[i...]), folder: folder) }
                if isFile(w) { return (full(w), nil) }
            }
        }
        return (nil, name)
    }
}

// MARK: - Looking at the files

/// Reads what an alert about a startup item needs. Slow the first time, so never on the main thread.
enum StartupReader {
    /// Folders macOS would ask about first, and other disks, are left alone.
    static func shut() -> ShutFolders { ShutFolders(NSHomeDirectory()) { FolderAccess.isClosed($0) } }

    static func about(_ file: String, shut: ShutFolders = shut()) -> [String: String] {
        typealias K = StartupItem.Key
        var out = [K.file: file]
        guard let data = FileManager.default.contents(atPath: file), let d = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any] else { out[K.sign] = StartupItem.Sign.unread.rawValue; return out }
        let args = d["ProgramArguments"] as? [String] ?? [], program = d["Program"] as? String
        let words = program.map { [$0] + args.dropFirst() } ?? args
        guard let first = words.first else { out[K.sign] = StartupItem.Sign.unread.rawValue; return out }
        let (runs, by) = Runner.resolve(words, folder: d["WorkingDirectory"] as? String)
        out[K.runs] = runs; out[K.by] = by
        // A script has no signature of its own; what reads it says nothing about it.
        let (sign, maker) = runs.map { by != nil && shut.has($0) ? (.nobody, nil) : signature($0, shut: shut) } ?? (.nobody, nil)
        out[K.sign] = sign.rawValue; out[K.maker] = maker
        // macOS names these by the program, or by who signed that program.
        let name = ToolIdentity.outermostApp(first).map { String(($0 as NSString).lastPathComponent.dropLast(4)) } ?? (first as NSString).lastPathComponent
        let who = signature(first, shut: shut).maker.flatMap { $0 == "Apple" || $0.hasPrefix(name) ? nil : $0 }
        out[K.login] = who.map { "\(name) or \($0)" } ?? name
        return out
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: (stamp: String, sign: StartupItem.Sign, maker: String?)] = [:]

    static func signature(_ path: String, shut: ShutFolders = shut()) -> (sign: StartupItem.Sign, maker: String?) {
        guard path.hasPrefix("/"), !shut.has(path), shut.open(path) != nil, FileManager.default.isReadableFile(atPath: path), let a = try? FileManager.default.attributesOfItem(atPath: (path as NSString).resolvingSymlinksInPath) else { return (.unread, nil) }
        let stamp = "\(a[.systemFileNumber] ?? 0)-\((a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)-\(a[.size] ?? 0)"
        lock.lock(); let hit = cache[path]; lock.unlock()
        if let hit, hit.stamp == stamp { return (hit.sign, hit.maker) }
        let (sign, maker) = check(path)
        lock.lock(); cache[path] = (stamp, sign, maker); lock.unlock()
        return (sign, maker)
    }

    /// The name only counts when the chain ends at Apple and the program is unchanged.
    private static func check(_ path: String) -> (StartupItem.Sign, String?) {
        var code: SecStaticCode?, info: CFDictionary?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code else { return (.nobody, nil) }
        // The program itself is checked, not every picture in the app, and nothing is asked of the network.
        let flags = SecCSFlags(rawValue: kSecCSDoNotValidateResources).union(.noNetworkAccess)
        func holds(_ rule: String) -> Bool {
            var r: SecRequirement?
            return SecRequirementCreateWithString(rule as CFString, [], &r) == errSecSuccess && r != nil && SecStaticCodeCheckValidity(code, flags, r) == errSecSuccess
        }
        if holds("anchor apple") { return (.named, "Apple") }
        if holds("anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.9] exists") { return (.store, nil) }
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess, let about = info as? [String: Any] else { return (.nobody, nil) }
        if holds("anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"),
           let leaf = (about[kSecCodeInfoCertificates as String] as? [SecCertificate])?.first, let who = SecCertificateCopySubjectSummary(leaf) as String? {
            return (.named, AlertWords.developer(who.replacingOccurrences(of: "Developer ID Application: ", with: "")))
        }
        // No signature, or one without anybody's name on it, as every program needs on Apple silicon.
        let adhoc = ((about[kSecCodeInfoFlags as String] as? UInt32) ?? 0) & 2 != 0
        return (about[kSecCodeInfoIdentifier as String] == nil || adhoc ? .nobody : .stranger, nil)
    }
}
