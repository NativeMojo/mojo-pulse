import Foundation

/// An app on this Mac, before its files are read.
struct AppFound: Equatable, Sendable {
    var path: String, name: String, bundle: String?, version: String, build: String
    /// When this version came to this Mac.
    var at: Date
    /// Changes when its files do.
    var stamp: String
}

/// Finds the apps on this Mac and reads one at a time. Nothing in them is run, and nothing is sent.
struct AppReader: Sendable {
    /// Nil when the folder could not be read.
    var list: @Sendable () -> [AppFound]?
    var read: @Sendable (AppFound) -> AppVersion

    static let live = AppReader(list: { find(["/Applications", NSHomeDirectory() + "/Applications"]) }, read: { look($0) })

    static func find(_ folders: [String]) -> [AppFound]? {
        let f = FileManager.default; guard let first = folders.first, f.isReadableFile(atPath: first) else { return nil }
        var out: [AppFound] = []
        func walk(_ folder: URL, _ deep: Int) {
            for u in (try? f.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: .skipsHiddenFiles)) ?? [] {
                guard let v = try? u.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]), v.isDirectory == true, v.isSymbolicLink != true else { continue }
                if u.pathExtension.lowercased() == "app" { if !TrustEvaluator.isWebApp(u.path), let one = one(u) { out.append(one) } } else if deep < 2 { walk(u, deep + 1) }
            }
        }
        folders.forEach { walk(URL(fileURLWithPath: $0), 0) }
        return out
    }

    static func one(_ url: URL) -> AppFound? {
        let inside = url.appendingPathComponent("Contents"), plist = inside.appendingPathComponent("Info.plist"), info = NSDictionary(contentsOf: plist)
        func text(_ k: String) -> String? { (info?[k] as? String)?.nonEmpty }
        var marks: [String] = [], at: Date?
        let program = text("CFBundleExecutable").map { inside.appendingPathComponent("MacOS/\($0)") }
        for u in [plist, inside.appendingPathComponent("_CodeSignature/CodeResources"), program, inside.appendingPathComponent("Resources/app.asar")].compactMap({ $0 }) {
            var s = stat(); guard lstat(u.path, &s) == 0 else { marks.append("-"); continue }
            marks.append("\(s.st_mtimespec.tv_sec).\(s.st_size)")
            // When it was written to this disk. macOS sets the date an app was added anew when it updates itself.
            if u == plist { at = Date(timeIntervalSince1970: Double(s.st_ctimespec.tv_sec)) }
        }
        // An app for iPhone or iPad keeps its files elsewhere, and is still an app.
        guard info != nil || FileManager.default.fileExists(atPath: url.appendingPathComponent("Wrapper").path) || !FileManager.default.isReadableFile(atPath: inside.path) else { return nil }
        return AppFound(path: url.path, name: url.deletingPathExtension().lastPathComponent, bundle: text("CFBundleIdentifier"), version: text("CFBundleShortVersionString") ?? text("CFBundleVersion") ?? "", build: text("CFBundleVersion") ?? "",
                        at: min(Date(), at ?? Date()), stamp: marks.joined(separator: "|"))
    }

    static func look(_ f: AppFound) -> AppVersion {
        let url = URL(fileURLWithPath: f.path), trust = ProcessTrust.evaluate(path: f.path, again: true), maker = AppMaker(trust, bundle: f.bundle)
        var out = AppVersion(version: f.version, build: f.build, at: f.at, maker: maker)
        out.fake = TrustEvaluator.impersonatedBrand(name: f.name, info: trust, path: f.path)
        let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist"))
        let asks = Set(AppAbility.allCases.filter { a in a.usage.contains { info?[$0] != nil } })
        // What Apple makes needs no second look, and some of it is huge.
        guard !maker.isApple else { out.can = AppAbility.allCases.filter(asks.contains); out.own = out.can; return out }
        let x = AppBytes.look(url)
        out.read = x.files > 0 && (info?["CFBundleExecutable"] as? String).map { FileManager.default.isReadableFile(atPath: "\(f.path)/Contents/MacOS/\($0)") } ?? true; out.hidden = Array(x.hidden.prefix(400))
        out.can = AppAbility.allCases.filter { x.can.contains($0) || x.own.contains($0) || asks.contains($0) }
        out.own = AppAbility.allCases.filter { x.own.contains($0) || asks.contains($0) }
        return out
    }
}
