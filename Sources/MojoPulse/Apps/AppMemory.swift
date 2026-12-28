import Foundation

/// Who signed an app.
struct AppMaker: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable { case developer, store, apple, nobody, unknown }
    var kind: Kind, name = "", team: String?

    init(kind: Kind, name: String = "", team: String? = nil) { self.kind = kind; self.name = name; self.team = team }
    init(_ t: TrustInfo, bundle: String?) {
        switch t.label {
        case .developerID(let who): self.init(kind: .developer, name: t.teamID.flatMap { MakerKind.companies[$0] } ?? AlertWords.developer(who), team: t.teamID)
        // The store lets nobody but Apple use this name.
        case .macAppStore: self.init(kind: .store, name: bundle?.hasPrefix("com.apple.") == true ? "Apple" : "", team: t.teamID)
        case .apple: self.init(kind: .apple, name: "Apple", team: t.teamID)
        case .adhoc, .unsigned: self.init(kind: .nobody)
        case .unknown: self.init(kind: .unknown)
        }
    }
    var isApple: Bool { kind == .apple || kind == .store && name == "Apple" }
    var isPerson: Bool { kind == .developer && MakerKind.isPerson(name) }
    /// Somebody signed it, and Pulse could read who.
    var isKnown: Bool { kind != .nobody && kind != .unknown }

    /// Another one than before. A maker who only changed their name keeps the team, and one with the same name moved to a new account.
    func isAnother(than old: AppMaker) -> Bool {
        if kind == .unknown || old.kind == .unknown || old.kind == .nobody { return false }
        if kind == .nobody { return true }
        if let team, let was = old.team { return team != was && (name.isEmpty || old.name.isEmpty || MakerKind.core(name) != MakerKind.core(old.name)) }
        return isApple != old.isApple
    }
}

/// Tells the name of a person from the name of a company. Apple writes both the same way.
enum MakerKind {
    /// Companies that sign with the name of one person. Cursor and Grok Build come from this one.
    static let companies = ["VDXQ22DGB9": "Anysphere"]
    private static let company: Set<String> = Set("""
    inc incorporated llc llp lp ltd limited corp corporation co company gmbh ag kg ug se sa sas sarl srl spa bv nv oy oyj ab as aps pty plc pbc pte sro doo kft sp zoo ood eood ltda eirl \
    coding code software labs lab laboratories studio studios systems system technologies technology tech digital media games game gaming solutions services service group team apps app design designs development developer developers \
    interactive networks network foundation institute university college school project projects works workshop industries international global enterprises ventures partners holdings productions publishing press audio music video \
    security cloud data computing computer computers consulting consultancy creative creations products tools robotics research engineering electronics mobile online web internet ai the and of for bureau agency factory collective cooperative association society org organization
    """.split(whereSeparator: \.isWhitespace).map(String.init))

    static func isPerson(_ name: String) -> Bool {
        let words = name.replacing(/[,()]/, with: " ").split(separator: " ").map(String.init)
        // Names written in Chinese, Japanese or Korean come without spaces.
        if words.count == 1, let w = words.first, (2...4).contains(w.count), w.unicodeScalars.allSatisfy({ (0x3400...0x9fff).contains($0.value) || (0xac00...0xd7a3).contains($0.value) }) { return true }
        guard (2...5).contains(words.count) else { return false }
        return words.allSatisfy { w in
            let bare = w.lowercased().filter(\.isLetter)
            guard !bare.isEmpty, !company.contains(bare), !w.contains(where: { $0.isNumber || "&@/+!".contains($0) }) else { return false }
            // "JetBrains" is no one's surname, "McDonald" and "O'Brien" are.
            let humps = zip(w, w.dropFirst()).count { $0.isLowercase && $1.isUppercase }
            return humps == 0 || humps == 1 && ["mc", "mac", "de", "di", "da", "la", "le", "van", "fitz", "du"].contains { bare.hasPrefix($0) }
        }
    }
    /// Without "Inc." and the like, so a new kind of company is not a new maker.
    static func core(_ name: String) -> String {
        let legal: Set<String> = ["inc", "incorporated", "llc", "ltd", "limited", "corp", "corporation", "co", "company", "gmbh", "ag", "pbc", "bv", "sa", "sas", "srl", "oy", "ab", "plc", "pty", "opco"]
        let words = name.lowercased().split(whereSeparator: { " ,".contains($0) }).map { $0.filter { $0.isLetter || $0.isNumber } }
        return words.filter { !legal.contains($0) }.joined()
    }
}

/// One version of an app, as Pulse found it on this Mac.
struct AppVersion: Codable, Equatable, Sendable {
    var version: String, build = ""
    /// When it came to this Mac.
    var at: Date
    var maker: AppMaker
    /// In all of it, and in the part its own maker wrote.
    var can: [AppAbility] = [], own: [AppAbility] = []
    var hidden: [HiddenFile] = []
    /// False when its files are closed to Pulse.
    var read = true
    /// The known app whose name it wears without being it.
    var fake: String?
}

/// What an update brought.
struct AppChange: Equatable, Sendable {
    let from: AppVersion, to: AppVersion
    var maker = false, can: [AppAbility] = [], files: [HiddenFile] = []

    init(_ a: AppVersion, _ b: AppVersion) {
        from = a; to = b; maker = b.maker.isAnother(than: a.maker)
        guard a.read, b.read else { return }
        // What the maker wrote counts, and what macOS will ask about. What a browser engine brings along does not.
        let had = Set(a.own), now = Set(b.own); can = AppAbility.allCases.filter { now.contains($0) && !had.contains($0) }
        let known = Set(a.hidden.map(\.plain)); files = b.hidden.filter { !known.contains($0.plain) }
    }
    var count: Int { can.count + files.count }
    /// One new thing is normal in an update. A file nobody can read and a new ability together are worth a look.
    var isHidden: Bool { !files.isEmpty && !can.isEmpty }
    var isNothing: Bool { !maker && count == 0 }
    /// What the user can say is fine.
    var answer: String { maker ? "maker|\(to.maker.team ?? to.maker.kind.rawValue)" : "hidden|\(to.version)|\(to.build)" }
}

/// Everything Pulse remembers about one app.
struct AppRecord: Codable, Equatable, Sendable, Identifiable {
    var id: String, name: String, path: String, bundle: String?
    /// When it was new here. Nil for one that was here before Pulse looked.
    var since: Date?
    /// Oldest first.
    var versions: [AppVersion]
    /// Changes when its files do.
    var stamp: String
    /// What the user said is fine.
    var fine: [String] = []
    var gone: Date?

    var now: AppVersion { versions[versions.count - 1] }
    var changes: [AppChange] {
        let now = now.maker; var signed: [AppMaker] = []
        return zip(versions, versions.dropFirst()).map { a, b in
            var a = a
            // A version whose signature could not be read, or had none, does not hide who signed the one before it.
            if a.maker.isKnown { signed.append(a.maker) } else if let last = signed.last, a.maker.kind == .unknown || b.maker.isKnown { a.maker = last }
            var c = AppChange(a, b)
            // The maker from before is back, so there is nothing to look at any more.
            if c.maker, now.isKnown, signed.contains(where: { !now.isAnother(than: $0) }) { c.maker = false }
            return c
        }
    }
}

struct AppMemory: Codable, Equatable, Sendable {
    /// How long a page keeps pointing at something nobody answered, and how far back "After updates" looks.
    static let look: TimeInterval = 30 * 86400, recent: TimeInterval = 14 * 86400

    /// When Pulse had read every app for the first time.
    var since: Date?
    var rules = AppBytes.rules
    var apps: [String: AppRecord] = [:]

    var here: [AppRecord] { apps.values.filter { $0.gone == nil } }
    /// The one that is at this place, or that was there before it moved.
    func id(of f: AppFound) -> String? {
        if let r = apps.values.first(where: { $0.path == f.path }) { return r.id }
        guard let b = f.bundle, let r = apps.values.filter({ $0.bundle == b && $0.gone != nil }).max(by: { $0.gone! < $1.gone! }) else { return nil }
        return r.id
    }
    func isDue(_ f: AppFound) -> Bool { guard let id = id(of: f), let r = apps[id] else { return true }; return r.stamp != f.stamp || r.gone != nil || r.path != f.path || rules != AppBytes.rules }

    /// Keeps what was read. `first`: Pulse reads this Mac for the first time, so nothing in it is new.
    mutating func take(_ f: AppFound, _ v: AppVersion, now: Date, first: Bool, sameRules: Bool = true) {
        guard let id = id(of: f), var r = apps[id] else {
            var id = f.bundle ?? f.path; if apps[id] != nil { id = "\(id)|\(f.path)" }
            // A maker the user already has is not a stranger, but the app is still new.
            apps[id] = AppRecord(id: id, name: f.name, path: f.path, bundle: f.bundle, since: first ? nil : now, versions: [v], stamp: f.stamp); return
        }
        r.name = f.name; r.path = f.path; r.bundle = f.bundle; r.gone = nil; r.stamp = f.stamp
        var v = v; let old = r.now, same = old.version == v.version && old.build == v.build
        // Pulse looks for other things now. What it did not look for before is not new.
        if !sameRules { let n = r.versions.count - 1; r.versions[n].can = v.can; r.versions[n].own = v.own; r.versions[n].hidden = v.hidden; r.versions[n].read = v.read }
        if same, AppChange(r.now, v).isNothing { v.at = old.at; r.versions[r.versions.count - 1] = v } else {
            // Its files changed without an update, so they do not say when. And times never run backwards on the line of its versions.
            v.at = max(same ? now : v.at, old.at); r.versions.append(v); if r.versions.count > 6 { r.versions.removeFirst() }
        }
        apps[id] = r
    }

    /// An app that is not there any more is forgotten after a while.
    mutating func miss(_ paths: Set<String>, now: Date) {
        for (id, r) in apps {
            if !paths.contains(r.path), r.gone == nil { apps[id]!.gone = now }
            if let g = r.gone, now.timeIntervalSince(g) > 60 * 86400 { apps[id] = nil }
        }
    }

    mutating func answer(_ id: String, _ what: String, _ yes: Bool) { guard var r = apps[id] else { return }; r.fine.removeAll { $0 == what }; if yes { r.fine.append(what) }; if r.fine.count > 20 { r.fine.removeFirst() }; apps[id] = r }

    // MARK: What is worth a word

    /// What an app's page is about. The first one that is true.
    enum State: Equatable, Sendable {
        case fake(String), maker(AppChange), hidden(AppChange), person, nobody, closed, one(AppChange), fine(AppChange), plain
        /// Worth a look, and not answered yet.
        var isOpen: Bool { switch self { case .fake, .maker, .hidden, .person: true; default: false } }
    }

    func state(_ r: AppRecord, now: Date) -> State {
        if let f = r.now.fake { return .fake(f) }
        let odd = r.changes.last { ($0.maker || $0.isHidden) && now.timeIntervalSince($0.to.at) < Self.look }
        if let odd, !r.fine.contains(odd.answer) { return odd.maker ? .maker(odd) : .hidden(odd) }
        if isNewByPerson(r, now: now), !r.fine.contains("person") { return .person }
        if r.now.maker.kind == .nobody, !r.fine.contains("nobody") { return .nobody }
        if !r.now.read { return .closed }
        if let odd { return .fine(odd) }
        if let c = r.changes.last, c.count > 0, now.timeIntervalSince(c.to.at) < Self.recent { return .one(c) }
        return .plain
    }

    /// Came after Pulse, is signed by a person this Mac did not know yet, and can watch the keyboard or the screen.
    private func isNewByPerson(_ r: AppRecord, now: Date) -> Bool {
        guard let at = r.since, now.timeIntervalSince(at) < Self.look, r.now.maker.isPerson, r.now.own.contains(.keyboard) || r.now.own.contains(.screen) else { return false }
        return !apps.values.contains { $0.id != r.id && $0.now.maker.team == r.now.maker.team && ($0.since ?? .distantPast) < at }
    }
}

struct AppFile: Sendable {
    let url: URL
    static func standard() -> AppFile? { (try? Database.storageURL()).map { AppFile(url: $0.deletingLastPathComponent().appendingPathComponent("apps.json")) } }
    func read() -> AppMemory { (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(AppMemory.self, from: $0) } ?? AppMemory() }
    func write(_ m: AppMemory) {
        guard let d = try? JSONEncoder().encode(m) else { return }
        do { try d.write(to: url, options: .atomic); try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path) } catch { NSLog("MojoPulse: could not save the apps: \(error.localizedDescription)") }
    }
}

// MARK: - What the pages show

/// One update of one app.
struct AppUpdate: Equatable, Sendable, Identifiable {
    let app: AppRecord, change: AppChange, state: AppMemory.State
    var id: String { "\(app.id)|\(change.to.version)|\(change.to.build)|\(change.to.at.timeIntervalSince1970)" }
    /// Not answered yet.
    var isOpen: Bool { switch state { case .maker(let c), .hidden(let c): c == change; default: false } }
}

extension AppMemory {
    enum Show: String, CaseIterable, Sendable { case all, look, person, nobody }

    /// What needs a look first, then by name.
    func list(_ show: Show, _ query: String = "", now: Date) -> [(app: AppRecord, state: State)] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return here.map { ($0, state($0, now: now)) }
            .filter { r, s in
                switch show { case .all: true; case .look: s.isOpen; case .person: r.now.maker.isPerson; case .nobody: r.now.maker.kind == .nobody }
            }
            .filter { r, _ in q.isEmpty || r.name.localizedCaseInsensitiveContains(q) || r.now.maker.name.localizedCaseInsensitiveContains(q) || AppText.company(r.now.maker).name.localizedCaseInsensitiveContains(q) }
            .sorted { a, b in a.1.isOpen != b.1.isOpen ? a.1.isOpen : a.0.name.localizedStandardCompare(b.0.name) == .orderedAscending }
    }
    /// Updates of the past two weeks, oldest first.
    func updates(now: Date) -> [AppUpdate] {
        here.flatMap { r in let s = state(r, now: now); return r.changes.filter { (0...Self.recent).contains(now.timeIntervalSince($0.to.at)) }.map { AppUpdate(app: r, change: $0, state: s) } }.sorted { ($0.change.to.at, $0.id) < ($1.change.to.at, $1.id) }
    }
}

/// What the view "After updates" says.
struct AppNews: Equatable {
    struct Row: Equatable, Identifiable { let id: String, app: String?, path: String, name: String, sub: String, title: String, text: String, word: String; var tone = AroundTone.ok }
    /// Where an icon stands over the line: 0 is two weeks ago, 1 is now. `up` is nil when there is no room for one.
    struct Spot: Equatable, Identifiable { let id: String, app: String, path: String, name: String, x: Double, up: Double?, aside: Double, tone: AroundTone, about: String }

    var title = "", text = "", warm = false, open: [AppUpdate] = [], rows: [Row] = [], updates: [AppUpdate] = []
    var subtitle: String { updates.count == 1 ? "1 update in the past 2 weeks" : "\(updates.count) updates in the past 2 weeks" }

    init(_ m: AppMemory, now: Date, calendar: Calendar = .current) {
        updates = m.updates(now: now); open = updates.filter(\.isOpen)
        let n = updates.count, answered = updates.filter { !$0.isOpen && ($0.change.maker || $0.change.isHidden) }
        if open.count == 1 { title = Self.words(open[0]); text = n == 1 ? "It is the only update in the past 2 weeks." : "\(n == 2 ? "The other update" : "The other \(n - 1) updates") in the past 2 weeks \(n == 2 ? "looks" : "look") fine."; warm = true } else if open.count > 1 {
            title = "\(open.count) updates to look at"; text = "\(AlertWords.list(Self.unique(open.reversed().map(\.app.name)), limit: 3)) brought something you should know about."; warm = true
        } else {
            title = "Nothing hidden in your updates"
            text = "\(subtitle), \(answered.isEmpty ? n == 1 ? "from the same maker as before." : "all from the same makers as before." : "and you said that \(AlertWords.list(Self.unique(answered.map(\.app.name)), limit: 3)) \(Set(answered.map(\.app.id)).count == 1 ? "is" : "are") fine.")"
        }
        rows = Self.rows(updates, now: now, calendar: calendar)
    }

    static func words(_ u: AppUpdate) -> String { u.change.maker ? u.change.to.maker.kind == .nobody ? "\(u.app.name) has lost its maker" : "\(u.app.name) has a new maker" : "\(u.app.name) hides something new" }
    private static func unique(_ s: [String]) -> [String] { s.reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }

    private static func rows(_ all: [AppUpdate], now: Date, calendar: Calendar) -> [Row] {
        func when(_ u: AppUpdate) -> String {
            let day = AppText.day(u.change.to.at, now: now, calendar: calendar), v = u.change.to.version
            return v.isEmpty ? day : "\(v), \(["Today", "Yesterday"].contains(day) ? day.lowercased() : day)"
        }
        let news = all.reversed().filter { !$0.change.isNothing }.sorted { $0.isOpen && !$1.isOpen }
        var out = news.prefix(12).map { u -> Row in
            let c = u.change, odd = c.maker || c.isHidden, (title, text) = what(c)
            return Row(id: u.id, app: u.app.id, path: u.app.path, name: u.app.name, sub: when(u), title: title, text: text, word: u.isOpen ? "To look at" : odd ? "Fine for you" : c.count == 1 ? "1 new thing" : "\(c.count) new things", tone: u.isOpen ? .warm : odd ? .ok : .say)
        }
        // Everything else, in as few lines as possible.
        let told = Set(news.map(\.app.id)), quiet = Dictionary(grouping: all.filter { !told.contains($0.app.id) }, by: \.app.id).values.sorted { ($0.count, $0.last!.change.to.at) > ($1.count, $1.last!.change.to.at) }
        let often = quiet.filter { $0.count > 1 }.prefix(3), rest = quiet.dropFirst(often.count)
        func same(_ u: AppUpdate, _ sub: String, _ many: Bool = false) -> Row { Row(id: "same|\(u.app.id)", app: many ? nil : u.app.id, path: u.app.path, name: u.app.name, sub: sub, title: "Nothing new to tell", text: many ? "Same makers, same things they can do." : "Same maker, same things it can do.", word: "Same") }
        out += often.map { same($0.last!, "\($0.count) updates") }
        if let r = rest.first { out.append(rest.count == 1 ? same(r.last!, when(r.last!)) : same(r.last!, "and \(rest.count - 1) more app\(rest.count == 2 ? "" : "s")", true)) }
        return out
    }
    static func what(_ c: AppChange) -> (title: String, text: String) {
        if c.maker { return c.to.maker.kind == .nobody ? ("Nobody signs it now", "\(AlertWords.upperFirst(AppText.who(c.from.maker))) signed it before.") : ("\(AlertWords.upperFirst(AppText.who(c.to.maker))) signs it now", "\(AlertWords.upperFirst(AppText.who(c.from.maker))) signed it before.") }
        let f = c.files, size = AppText.size(f.reduce(0) { $0 + $1.size })
        if c.isHidden { return ("\(f.count == 1 ? "A scrambled file" : "\(f.count) scrambled files") and \(c.can.count == 1 ? "a new ability" : "\(c.can.count) new abilities")", "\u{201C}\(f[0].name)\u{201D}\(f.count > 1 ? " and \(f.count - 1) more" : ""), and it can \(c.can[0].can).") }
        if !f.isEmpty { return (f.count == 1 ? "1 new scrambled file" : "\(f.count) new scrambled files", "\u{201C}\(f[0].name)\u{201D}\(f.count > 1 ? " and \(f.count - 1) more" : ""), \(size). Often this is artwork.") }
        if c.can.count == 1 { return ("Its code can now \(c.can[0].can)", c.can[0].asks ? "macOS asks you before it may." : c.can[0].note) }
        return ("Its code can do \(c.can.count) new things", AlertWords.upperFirst(AlertWords.list(c.can.map(\.can), limit: 3)) + ".")
    }

    /// Icons at three heights, so none covers another one or stands in its way. What is new gets its place first.
    static func spots(_ all: [AppUpdate], now: Date, width: Double) -> [Spot] {
        func x(_ u: AppUpdate) -> Double { min(1, max(0, 1 - now.timeIntervalSince(u.change.to.at) / AppMemory.recent)) }
        var placed: [(x: Double, level: Int, big: Bool)] = [], up: [String: (Double, Double)] = [:]
        for u in all.reversed().sorted(by: { !$0.change.isNothing && $1.change.isNothing }) {
            let dot = x(u) * width, big = !u.change.isNothing
            // One that came at the same time as another stands a little to its side.
            search: for aside in big ? [0.0, -30, 30, -58, 58, -86] : [0] {
                let at = min(width - 8, max(8, dot + aside))
                for level in big ? [1, 0, 2] : [0, 1, 2] where !placed.contains(where: { abs($0.x - at) < 25 || $0.level == level && abs($0.x - at) < ($0.big || big ? 54 : 42) }) {
                    placed.append((at, level, big)); up[u.id] = ([42, 86, 130][level] + Double(placed.count % 3) * 2, at - dot); break search
                }
            }
        }
        return all.map { u in Spot(id: u.id, app: u.app.id, path: u.app.path, name: u.app.name, x: x(u), up: up[u.id]?.0, aside: up[u.id]?.1 ?? 0, tone: u.isOpen ? .warm : u.change.isNothing || u.change.maker || u.change.isHidden ? .ok : .say, about: "\(u.app.name) \(u.change.to.version), \(u.change.isNothing ? "nothing new to tell" : what(u.change).title)") }
    }
}
