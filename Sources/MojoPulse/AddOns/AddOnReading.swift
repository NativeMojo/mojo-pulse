import Foundation

/// The list of all add-ons: its lines, its numbers, and what stands over it.
struct AddOnReading {
    enum Show: String, CaseIterable, Hashable, Sendable { case all, ai, code, editor, brew }
    struct Row: Identifiable, Equatable {
        var id: String, glyph: AddOnGlyph?, path = "", name: String, sub: String, tone = AroundTone.none, used: String
        var icon: String, from: String, fromSub: String, fromTone = AroundTone.none, at: Date?, group: Show, order: Int
        var isOpen: Bool { tone == .bad || tone == .warm }
    }
    /// One tower of the city.
    struct Tower: Equatable { var size: Double, tone = AroundTone.none }
    struct Verdict: Equatable { var title: String, text: String, tone = AroundTone.ok, button = "", open: String? = nil, retry = false, settings = false, tour = false }

    var rows: [Row] = [], ai = 0, code = 0, editor = 0, brew = 0, verdict = Verdict(title: "", text: ""), subtitle = ""
    var towers: [Show: [Tower]] = [:]
    /// What needs a look, the worst first, and how many of those are known to be bad.
    var waiting: [String] = [], bad = 0
    /// How many keys are left to change, when that is all there is to do.
    var keysLeft: Int?
    var total: Int { ai + code + editor + brew }
    /// Nothing needs a look.
    var calm: Bool { verdict.tone == .ok || verdict.tone == .say }

    init(_ m: AddOnMemory, looks: Bool = true, now: Date, calendar: Calendar = .current) {
        func at(_ d: Date) -> String { AppText.at(d, now: now, calendar: calendar) }
        func plain(_ d: Date) -> String { at(d).components(separatedBy: " at ")[0] }
        // One tool given to two AIs is one line.
        let groups = Dictionary(grouping: m.here, by: \.twin).values.map { $0.sorted { $0.id < $1.id } }, open = m.openCases, clear = m.cases.values.filter { $0.state == .clear && !$0.done }
        ai = groups.count { $0[0].kind.isAI }; editor = groups.count - ai; code = m.code; brew = m.brew?.count ?? 0
        var changed: [(a: AddOn, c: AddOnChange)] = []

        for g in groups {
            let a = g.first { m.state($0, now: now).isOpen } ?? g[0], l = a.look, used = g.map(\.usedBy).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.sorted().joined(separator: ", ")
            var r = Row(id: "add:\(a.id)", glyph: AddOnGlyph(a.kind), name: a.name, sub: "", used: used, icon: "folder", from: "This Mac", fromSub: "", at: a.when, group: a.kind == .editor ? .editor : .ai, order: [.skill: 0, .tool: 1, .start: 2, .editor: 3][a.kind]!)
            switch a.kind {
            case .tool:
                r.sub = "AI tool"; r.icon = l.server == nil ? "desktopcomputer" : "globe"; r.from = l.server ?? "This Mac"; r.fromSub = l.server != nil ? "Runs on their server" : l.package != nil ? l.version.map { "Version \($0)" } ?? "Always the newest version" : l.program.map(Folder.name) ?? "Not known"
                if l.server == nil, let repo = l.repo { r.icon = "folder"; r.from = "GitHub"; r.fromSub = Folder.name(repo) }
            case .skill: r.sub = "Skill"; if let repo = l.repo { r.from = "GitHub"; r.fromSub = Folder.name(repo) } else if let p = l.plugin { r.from = "A plugin"; r.fromSub = p } else { r.fromSub = AlertWords.upperFirst(AlertWords.folder(a.path)) }
            case .start: r.sub = "Runs with \(a.usedBy)"; r.from = l.plugin == nil ? "This Mac" : "A plugin"; r.fromSub = l.plugin ?? "In the settings of \(a.usedBy)"
            case .editor: r.sub = "Editor extension"; r.icon = "cube"; r.from = l.market ?? "Not known"; r.fromSub = l.version.map { "Version \($0)" } ?? ""
            }
            switch m.state(a, now: now) {
            case .open(let c): r.tone = .warm; r.sub = switch c.kind { case .address: "Goes somewhere new"; case .program: "Runs something else"; case .skill: "Runs something new"; default: "New, and runs by itself" }; changed.append((a, c))
            case .new: r.sub += ", new \(plain(a.since!))"
            default: break
            }
            if let c = open.first(where: { c in c.gone == nil && c.places.contains { p in g.contains { $0.id == p.id } } }) { r.id = "bad:\(c.id)"; r.tone = c.isSure ? .bad : .warm; r.sub = c.isSure ? "Known to be bad" : "Its name is on a list"; if c.isSure { r.icon = "nosign"; r.fromTone = .bad } }
            rows.append(r)
        }
        for s in m.sets.values where s.count > 0 {
            let bad = open.filter { c in c.gone == nil && c.places.contains { $0.id == s.id } }, sure = bad.filter(\.isSure), shops = s.kinds.map(\.shop).joined(separator: ", ")
            var r = Row(id: "set:\(s.id)", glyph: .box, name: s.name, sub: AddOnText.full(s.count, "code package"), used: s.isProject ? "Your project" : "This Mac", icon: "cube", from: shops, fromSub: s.isProject ? "In \u{201C}\(Folder.name(Folder.parent(s.path)))\u{201D}" : "For all projects", at: s.at, group: .code, order: s.isProject ? 4 : 5)
            if let c = sure.first ?? bad.first {
                r.id = bad.count == 1 ? "bad:\(c.id)" : r.id; r.tone = sure.isEmpty ? .warm : .bad
                r.sub = sure.isEmpty ? "The name \u{201C}\(c.name)\u{201D} is on a list" : sure.count == 1 ? "\(c.name) is known to be bad" : "\(c.name) and \(sure.count - 1) more are bad"
                if !sure.isEmpty { r.icon = "nosign"; r.from = "\(sure.count) of \(s.count.formatted()) \(sure.count == 1 ? "is" : "are") bad"; r.fromSub = shops; r.fromTone = .bad }
            }
            rows.append(r)
        }
        // What is gone, but whose keys are not new yet, what was a false alarm, and apps.
        for c in open + clear where c.gone != nil && c.off == nil || c.off != nil || c.kind == .app {
            let app = c.kind == .app
            rows.append(Row(id: "bad:\(c.id)", glyph: AddOnGlyph(c.kind), path: app ? c.places.first?.path ?? "" : "", name: c.name, sub: c.off != nil ? "It was a false alarm" : c.gone != nil ? "It is gone. Now the keys" : c.isSure ? "Known to be bad" : "Its name is on a list", tone: c.off != nil ? .ok : c.state == .bad ? .bad : .warm, used: app ? "You" : c.places.first.map { $0.isProject ? "Your project" : $0.name } ?? "This Mac",
                            icon: c.gone == nil && c.off == nil ? "nosign" : "clock", from: c.off != nil ? "Not on the list" : c.gone != nil ? "Not here any more" : "An app", fromSub: c.version.map { "Version \($0)" } ?? "", at: c.off ?? c.gone ?? c.found, group: app ? .all : c.kind == .package ? .code : c.kind == .editor ? .editor : .ai, order: 6))
        }
        if let b = m.brew, b.count > 0 { rows.append(Row(id: "brew", glyph: .mug, name: "Homebrew", sub: AddOnText.full(b.count, "tool"), used: "You", icon: "mug", from: "Homebrew", fromSub: "No list covers these yet", at: b.at, group: .brew, order: 7)) }
        rows.sort { a, b in
            func rank(_ r: Row) -> Int { r.tone == .bad ? 0 : r.tone == .warm ? 1 : r.tone == .ok ? 2 : 3 + r.order }
            return rank(a) != rank(b) ? rank(a) < rank(b) : a.group == .code && a.at != b.at ? a.at ?? .distantPast > b.at ?? .distantPast : (a.name.lowercased(), a.id) < (b.name.lowercased(), b.id)
        }

        // The city. The biggest get a tower when there are too many.
        let most = Double(max(1, m.sets.values.map(\.count).max() ?? 1))
        func tall(_ n: Int) -> Double { pow(Double(n) / most, 0.75) }
        func odd(_ s: String) -> Double { Double(s.unicodeScalars.reduce(UInt64(7)) { ($0 &* 31 &+ UInt64($1.value)) & 0xffff_ffff } % 1000) / 1000 }
        func first(_ rows: [Row], _ most: Int, _ size: (Row) -> Double) -> [Tower] { rows.sorted { (($0.isOpen ? 0 : 1), -size($0), $0.id) < (($1.isOpen ? 0 : 1), -size($1), $1.id) }.prefix(most).map { Tower(size: size($0), tone: $0.tone == .bad || $0.tone == .warm ? $0.tone : .none) } }
        let sizes = Dictionary(m.sets.values.map { ($0.name, $0.count) }, uniquingKeysWith: max)
        towers[.code] = first(rows.filter { $0.group == .code }, 36) { tall(sizes[$0.name] ?? 1) }; towers[.ai] = first(rows.filter { $0.group == .ai }, 25) { pow(odd($0.name), 1.6) }; towers[.editor] = first(rows.filter { $0.group == .editor }, 16) { pow(odd($0.name), 1.6) }
        towers[.brew] = Array(repeating: Tower(size: 0), count: min(49, brew))

        // What it says over the city.
        let sure = open.filter { $0.state == .bad }, keys = open.filter { $0.state == .keys }, maybe = open.filter { $0.state == .maybe }, all = AddOnText.full(total, "add-on"), look = keys.count + maybe.count + Set(changed.map { $0.a.question }).count
        subtitle = "\(all), \(!sure.isEmpty ? "\(sure.count) known to be bad" : look > 0 ? "\(look) to look at" : looks && m.list != nil ? "none known to be bad" : "not looked up")"
        bad = sure.count; waiting = (sure + keys + maybe).map { "bad:\($0.id)" } + Dictionary(grouping: changed, by: \.a.question).values.compactMap { $0.map(\.a.id).min() }.sorted().map { "add:\($0)" }
        if waiting.count == 1, let c = keys.first { keysLeft = c.left.count }
        func also() -> String {
            guard let one = changed.first else { return "" }; let days = Set(changed.map { AppText.day($0.c.at, now: now, calendar: calendar) })
            return changed.count == 1 ? " One \(AddOnText.noun(one.a.kind)) also changed \(plain(one.c.at))." : " \(changed.count) AI tools also changed\(days == ["Today"] ? " today" : "")."
        }
        if let c = sure.first {
            let kinds = Set(sure.map(\.kind)), noun = kinds.count == 1 ? AddOnText.noun(c.kind, sure.count) : "add-ons"
            verdict = Verdict(title: "\(sure.count) known bad \(noun)", text: "\(c.name) is \(AddOnText.place(c))." + (sure.count > 1 ? " \(AlertWords.upperFirst(AlertWords.list(sure.dropFirst().map(\.name), limit: 2))) \(sure.count == 2 ? "is" : "are") on the list too." : "") + also(), tone: .bad, button: "See what to do", open: "bad:\(c.id)")
        } else if let c = keys.first {
            verdict = Verdict(title: "It is gone. Now the keys", text: "Removing \(c.name) does not take back what it may have read. \(c.keys.count - c.left.count) of \(AddOnText.full(c.keys.count, "key")) changed.", tone: .warm, button: "Go on", open: "bad:\(c.id)")
        } else if let c = maybe.first {
            verdict = Verdict(title: maybe.count == 1 ? "This may be a bad \(AddOnText.noun(c.kind))" : "\(maybe.count) names are on a list", text: "\(c.name) is \(AddOnText.place(c)). \(c.doubt == .named ? "It names an address that is on the list" : c.doubt == .own ? "The list has its name, but yours came from another place" : "The list has its name, but no version").", tone: .warm, button: "See details", open: "bad:\(c.id)")
        } else if let (a, c) = changed.max(by: { $0.c.at < $1.c.at }) {
            let n = Set(changed.map { $0.a.question }).count
            let title = switch c.kind { case .address: "\(a.name) goes somewhere new"; case .program: "\(a.name) runs something else"; case .skill: "An AI skill does more now"; default: "Something new runs with \(a.usedBy)" }
            let text = switch c.kind { case .address, .program: "Before: \(c.from ?? "not known"). Now: \(c.to ?? "not known")."; case .skill: "\(a.name) runs a new script and names a new address."; default: "\u{201C}\(a.name)\u{201D} now runs \(AddOnText.moment(a.look.event, a.usedBy))." }
            verdict = Verdict(title: n == 1 ? title : "\(n) AI tools changed", text: n == 1 ? text : "\(a.name) is the last one.", tone: .warm, button: "See details", open: "add:\(a.id)")
        } else if !looks {
            verdict = Verdict(title: "\(all) on this Mac", text: "Pulse does not look for known bad ones. That is off in Settings.", tone: .say, button: "Open Settings", open: nil, settings: true)
        } else if m.list != nil {
            verdict = Verdict(title: "Nothing known to be bad", text: "You do not need to do anything. The dot turns yellow or red if that changes.", button: "How it works", tour: true)
        } else {
            verdict = Verdict(title: "\(all) on this Mac", text: "Pulse could not get the list of known bad ones yet. It tries again each hour.", tone: .say, button: "Try again", open: nil, retry: true)
        }
    }

    func list(_ show: Show, _ query: String = "") -> [Row] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return rows.filter { r in (show == .all || r.group == show || r.group == .all && show == .code) && (q.isEmpty || [r.name, r.sub, r.used, r.from, r.fromSub].contains { $0.lowercased().contains(q) }) }
    }
    /// A name can also be that of a package inside a project.
    func list(_ show: Show, _ query: String, inside m: AddOnMemory) -> [Row] {
        let named = list(show, query), has = Self.packages(query, m); guard !has.isEmpty else { return named }
        let known = Set(named.map(\.id))
        return named + list(show).filter { has[$0.id] != nil && !known.contains($0.id) }.map { r in var r = r; r.sub = has[r.id] ?? r.sub; return r }
    }
    /// Projects that have a package with this name in them.
    static func packages(_ query: String, _ m: AddOnMemory) -> [String: String] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased(); guard q.count > 2 else { return [:] }
        var out: [String: String] = [:]
        for s in m.sets.values where s.packs.range(of: q, options: .caseInsensitive) != nil { if let l = s.lines.first(where: { $0.split(separator: "\t").dropFirst().first?.lowercased().contains(q) ?? false }) { let p = l.split(separator: "\t"); out["set:\(s.id)"] = "Has \(p[1]) \(p.count > 2 ? p[2] : "")" } }
        return out
    }
}
