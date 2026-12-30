import AIModel
import Foundation

/// One thing on the AI map that can be clicked.
enum AIPick: Hashable {
    case ai(String)
    /// A program, by the AI that started it.
    case program(String, String)
    /// The small parts of macOS that run for an AI.
    case helpers(String)
    /// The programs that did not fit on the map.
    case rest(String)
    /// The chips that did not fit.
    case others(String)
    case place(String)
    /// The places folded together: not used now, or too many to show.
    case morePlaces
    case model, coming, ports

    /// The AI it belongs to, for everything on this Mac.
    var ai: String? { switch self { case .ai(let a), .program(let a, _), .helpers(let a), .rest(let a), .others(let a): a; default: nil } }
}

/// What a pop-up says. Built by plain functions, so each one can be tested.
struct AIDetail: Equatable {
    struct Tile: Equatable { var value: String, label: String }
    struct Row: Equatable { var title: String, soft = "", sub = "", value = "", mono = false }
    enum Part: Equatable { case text(String), heading(String, String), row(Row) }
    enum Act: Equatable {
        case openAI(String), processes(String, String?), process(String, ProcID), connections(String, String), finder(String), inspect(String, ProcID)
        case lookUp(String), copy(String), openPorts, allow(String), quit(String, ProcID, String), quitOdd, tryAgain, askAgain(String), settings
    }
    struct Button: Equatable { var label: String, act: Act }
    enum Icon: String { case ai = "flow", program = "terminal", mac = "app.badge", place = "globe", model = "cpu", port = "powerplug", closed = "shield", warning = "exclamationmark.triangle.fill", quiet = "clock" }

    var icon: Icon, warn = false, title: String, soft = "", sub: String
    var tiles: [Tile] = [], parts: [Part] = []
    /// The first is the main one.
    var buttons: [Button] = []
}

/// Everything the pop-ups are written from.
struct AIContext {
    /// How an address Pulse knows nothing about is being looked up.
    enum Lookup: Equatable { case off, asking, failed, answered }
    var snap: Snapshot
    var project: (String) -> String = { ($0 as NSString).lastPathComponent }
    var records: [String: AIRecord]? = nil
    var model: (name: String, memory: UInt64, since: Date?)? = nil
    var oddities: [AIOddity] = []
    var lastUsed: (String) -> Date? = { _ in nil }
    var lookup: (String) -> Lookup = { _ in .answered }
    /// Who signed the file at a path, once that is known.
    var signer: (String) -> String? = { _ in nil }
    /// Names of devices on the network, by address.
    var device: (String) -> String? = { _ in nil }
    var network: String? = nil
    /// Ports the person said may stay open, with the name each is allowed under.
    var allowedPorts: Set<Int> = [], portSignature: (Int) -> String? = { _ in nil }
    /// The places folded into one on the map.
    var folded: [String] = []
    var cores = 1, now = Date()

    private var blind: Bool { snap.watchedSince == nil }
    private var during: String { AIFacts.during(since: snap.watchedSince, now: now) }
    private var hour: String { AIFacts.hourLabel(since: snap.watchedSince, now: now) }
    private func ai(_ id: String) -> AIState? { snap.engines.first { $0.id == id } }
    private func name(_ id: String) -> String { ai(id)?.name ?? Engine.named(id)?.name ?? id }

    // MARK: Parts used by several

    static func sum(_ lines: [Line]) -> Bytes { lines.reduce(Bytes()) { $0 + $1.total } }
    private func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }
    private func ago(_ d: Date) -> String { now.timeIntervalSince(d) < 60 ? "just now" : "\(AIFacts.span(now.timeIntervalSince(d))) ago" }

    /// The project a process works in, when it says something.
    func working(_ p: AIProcess) -> String? { p.folder.flatMap { $0 == "/" || $0.hasPrefix("/System") ? nil : project($0) } }
    /// Names from the AI down to this process, without the process itself.
    func startedBy(_ p: AIProcess, ai id: String) -> String {
        var names = p.chain.dropLast().map { $0 == "codex" ? "Codex" : $0 == "claude" ? "Claude" : Engine.named($0)?.name ?? $0 }
        if names.first != name(id) { names.insert(name(id), at: 0) }
        return names.reduce(into: [String]()) { if $0.last != $1 { $0.append($1) } }.joined(separator: ", ")
    }
    private func biggest(_ ps: [AIProcess]) -> [AIDetail.Part] {
        ps.sorted { ($0.memory, $1.id.pid) > ($1.memory, $0.id.pid) }.prefix(3).map { p in
            .row(.init(title: working(p) ?? "Process \(p.id.pid)", soft: "for \(AIFacts.brief(now.timeIntervalSince(p.started)))", value: Fmt.bytes(p.memory))) }
    }

    /// The addresses in these lines, busiest first.
    struct Address: Equatable { var ip: String, bytes = Bytes(), connections = 0, open = 0, last = Date.distantPast, ports: Set<Int> = [], users: [String] = [], place: Place }
    func addresses(_ lines: [Line]) -> [Address] {
        var out: [String: Address] = [:]
        for l in lines {
            let who = l.via ?? "\(name(l.engine)) itself"
            for c in l.contacts {
                var a = out[c.address] ?? Address(ip: c.address, place: l.place)
                a.bytes.add(c.bytes); a.connections += c.connections; a.open += c.open; a.last = max(a.last, c.last); if c.port > 0 { a.ports.insert(c.port) }
                if !a.users.contains(who) { a.users.append(who) }
                out[c.address] = a
            }
        }
        return out.values.sorted { ($0.bytes.total, $1.ip) > ($1.bytes.total, $0.ip) }
    }
    /// When something last moved. A connection can stay open long after that.
    func lastUse(_ lines: [Line]) -> Date { lines.map { l in l.minutes.keys.max().map { min(l.info.last, Date(timeIntervalSince1970: Double($0 + 1) * 60)) } ?? l.info.last }.max() ?? .distantPast }

    // MARK: Each pop-up

    /// nil when what was picked is no longer there.
    func detail(_ pick: AIPick) -> AIDetail? {
        switch pick {
        case .ai(let id): ai(id).map(engine)
        case .program(let id, let p): program(id, p)
        case .helpers(let id): helpers(id)
        case .rest, .others: nil
        case .place(let n): place(n)
        case .morePlaces: quiet()
        case .model: localModel()
        case .coming: coming()
        case .ports: ports()
        }
    }

    private func engine(_ e: AIState) -> AIDetail {
        let lines = snap.lines(of: e.id), open = AIDetail.Button(label: "Open \(e.name)", act: .openAI(e.id))
        guard e.running else {
            let last = lastUsed(e.id).map { d -> String in
                let time = d.formatted(date: .omitted, time: .shortened), c = Calendar.current
                return c.isDate(d, inSameDayAs: now) ? " Last used at \(time)." : c.isDate(d, inSameDayAs: now.addingTimeInterval(-86400)) ? " Last used yesterday at \(time)." : " Last used \(AIFacts.day(d, now: now)) at \(time)."
            } ?? ""
            return AIDetail(icon: .ai, title: e.name, sub: AIFacts.surface(e), parts: [.text("Not running.\(last)")], buttons: [open])
        }
        let b = Self.sum(lines), own = e.list.filter(\.own).count, other = max(0, e.processes - own), local = Engine.named(e.id)?.localModels == true
        var d = AIDetail(icon: .ai, title: e.name, sub: AIFacts.surface(e))
        d.tiles = [.init(value: "\(e.processes)", label: "Processes"), .init(value: AIFacts.share(e.cpu, cores: cores), label: "CPU"), .init(value: Fmt.bytes(e.memory), label: "Memory"), .init(value: blind ? "Unknown" : AIFacts.amount(b.tx), label: "Sent")]
        d.parts.append(.text(other == 0 ? (own == 1 ? "It started nothing else." : own == 2 ? "Both its own." : "All its own.") : "\(own) its own, \(other) it started."))
        if local {
            if let model { d.parts += [.heading("Loaded", ""), .row(.init(title: "\(model.name) model", value: Fmt.bytes(model.memory)))] } else { d.parts.append(.text("No model is loaded.")) }
        } else {
            let w = workingIn(e); if !w.isEmpty { d.parts.append(.heading("Working in", "")); d.parts += w.map(AIDetail.Part.row) }
        }
        if blind { d.parts.append(.text("Pulse can’t read connections right now. It will try again in 1 minute.")) }
        else if lines.isEmpty { d.parts.append(.text(local ? "Nothing leaves this Mac." : "It has not used the internet \(during).")) }
        else {
            let places = Dictionary(grouping: lines, by: \.place.name).mapValues(Self.sum).sorted { ($0.value.total, $1.key) > ($1.value.total, $0.key) }
            d.parts.append(.heading("Most used places", hour)); d.parts += places.prefix(3).map { .row(.init(title: $0.key, value: AIFacts.amounts($0.value))) }
            if places.count > 3 { d.parts.append(.row(.init(title: count(places.count - 3, "more place", "more places")))) }
        }
        d.buttons = [open, .init(label: "See all \(e.processes)", act: .processes(e.id, nil))]
        return d
    }

    /// Where an AI works: from its own record when that may be read, else from
    /// the folders its processes are in.
    private func workingIn(_ e: AIState) -> [AIDetail.Row] {
        let sessions = AIFacts.active(records?[e.id], now: now)
        if !sessions.isEmpty {
            let by = Dictionary(grouping: sessions) { project($0.folder) }.mapValues(\.count).sorted { ($0.value, $1.key) > ($1.value, $0.key) }
            return by.prefix(4).map { .init(title: $0.key, value: (e.id == "chatgpt" ? "Codex, " : "") + count($0.value, "session", "sessions")) }
        }
        let by = Dictionary(grouping: e.list.compactMap { working($0) }) { $0 }.mapValues(\.count).filter { $0.key != "Home folder" }.sorted { ($0.value, $1.key) > ($1.value, $0.key) }
        return by.prefix(3).map { .init(title: $0.key, value: count($0.value, "process", "processes")) }
    }

    private func program(_ id: String, _ n: String) -> AIDetail? {
        let running = ai(id)?.list.filter { $0.name == n && !$0.own && !$0.helper } ?? [], q = max(running.count, ai(id)?.programs[n] ?? 0), lines = snap.lines(of: id).filter { $0.via == n }
        guard q > 0 || !lines.isEmpty else { return nil }
        let who = name(id), b = Self.sum(lines), path = running.first?.path ?? lines.first?.info.path ?? ""
        let finder: [AIDetail.Button] = path.hasPrefix("/") ? [.init(label: "Show in Finder", act: .finder(path))] : []
        var d = AIDetail(icon: .program, title: n, sub: "Started by \(who)")
        let see = AIDetail.Button(label: q == 1 ? "See process" : "See all \(q)", act: q == 1 && running.count == 1 ? .process(id, running[0].id) : .processes(id, n))

        if q == 0 {
            let last = lastUse(lines), from = lines.flatMap(\.contacts).compactMap(\.process).filter { $0.start > 0 }.map { Date(timeIntervalSince1970: Double($0.start) / 1e6) }.max() ?? lines.map(\.info.first).min() ?? last
            d.sub = "Finished \(ago(last)), started by \(who)"
            d.tiles = [.init(value: AIFacts.amount(b.tx), label: "Sent"), .init(value: AIFacts.amount(b.rx), label: "Received"), .init(value: AIFacts.brief(last.timeIntervalSince(from)), label: "Ran for")]
            d.parts = [.heading("Connected to", "")] + lines.prefix(5).map { l in .row(.init(title: l.place.name, sub: ips(l), value: count(max(1, l.info.connections), "connection", "connections"))) } + [.text("Kept for an hour, then forgotten.")]
            d.buttons = [.init(label: "See connections", act: .connections(id, n))]
            return d
        }
        if blind {
            d.soft = "\(q) running"
            d.tiles = [.init(value: "Unknown", label: "Sent"), .init(value: "Unknown", label: "Received"), .init(value: Fmt.bytes(running.reduce(0) { $0 + $1.memory }), label: "Memory")]
            d.parts = [.text("Pulse can’t read connections right now. It will try again in 1 minute."), .heading("Biggest right now", "")] + biggest(running); d.buttons = [see, .init(label: "Try again", act: .tryAgain)]
            return d
        }
        let open = snap.ports.filter { $0.engine == id && $0.program == n }.sorted { $0.port < $1.port }
        if lines.isEmpty {
            d.sub = q > 1 ? "\(q) running, started by \(who)" : "Running, started by \(who)"
            var t = "Has not used the internet \(during)."
            if let p = open.first { t += open.count == 1 ? " Port \(p.port) is open to \(p.thisMacOnly ? "this Mac only" : "your network")." : " It has \(open.count) ports open." }
            d.parts = [.text(t), .heading("Running now", "")] + biggest(running); d.buttons = [see] + finder
            return d
        }
        let online = Set(lines.flatMap(\.contacts).filter { $0.open > 0 }.compactMap(\.process)).count
        d.soft = "\(q) running"; if online > 0 { d.sub += ", \(online) online now" }
        d.tiles = [.init(value: AIFacts.amount(b.tx), label: "Sent"), .init(value: AIFacts.amount(b.rx), label: "Received"), .init(value: Fmt.bytes(running.reduce(0) { $0 + $1.memory }), label: "Memory")]
        d.parts = [.heading("Connects to", hour)] + lines.prefix(5).map { l in .row(.init(title: l.place.name, sub: ips(l), value: AIFacts.amounts(l.total))) }
        if lines.count > 5 { d.parts.append(.row(.init(title: count(lines.count - 5, "more place", "more places")))) }
        if !open.isEmpty { d.parts.append(.text(open.count == 1 ? "Port \(open[0].port) is open to \(open[0].thisMacOnly ? "this Mac only" : "your network")." : "It has \(open.count) ports open.")) }
        d.parts += [.heading("Biggest right now", "")] + biggest(running); d.buttons = [see] + finder
        return d
    }
    /// "34.149.66.137, 34.120.214.181 and 3 more", unless the place has no better name.
    private func ips(_ l: Line) -> String {
        let a = l.addresses.filter { $0 != l.place.name }; return a.count > 2 ? "\(a.prefix(2).joined(separator: ", ")) and \(a.count - 2) more" : a.joined(separator: ", ")
    }

    private func helpers(_ id: String) -> AIDetail? {
        let n = ai(id)?.list.filter(\.helper).count ?? 0; guard n > 0 else { return nil }
        return AIDetail(icon: .mac, title: "macOS helpers", sub: "\(n) running for \(name(id))", parts: [.text("Small parts of macOS that run for any app, such as the window that opens files. They say nothing about the AI.")], buttons: [.init(label: n == 1 ? "See process" : "See all \(n)", act: .processes(id, "macOS helpers"))])
    }

    /// What kind of place it is, in a few words.
    static func kind(_ p: Place) -> String {
        if p.name == "Your network" { return "A device on your own network" }
        let what = p.name == "PyPI" ? "Python packages" : p.name == "npm registry" ? "Node packages" : p.sure == .service ? "Known service" : p.sure == .company ? "Known company" : p.sure == .cloud ? "A cloud, so the service is unknown" : "Nothing known about it"
        if p.flagged { return "MojoVerify lists it as harmful" }
        return p.sure == .cloud ? what : p.country.map { "\(what), \($0)" } ?? what
    }

    private func place(_ n: String) -> AIDetail? {
        let lines = snap.lines.filter { $0.place.name == n }; guard let p = lines.first?.place else { return nil }
        if let o = oddities.first(where: { $0.place == n }) { return odd(o, lines) }
        let b = Self.sum(lines), list = addresses(lines), ip = list.first?.ip ?? lines.first?.addresses.first ?? n, all = list.isEmpty ? Set(lines.flatMap(\.addresses)).sorted() : list.map(\.ip)
        let copy = AIDetail.Button(label: "Copy", act: .copy(all.isEmpty ? n : all.joined(separator: "\n"))), see = AIDetail.Button(label: "See connections", act: .connections(lines[0].engine, n))
        var d = AIDetail(icon: .place, warn: p.flagged, title: n, sub: Self.kind(p))
        d.tiles = [.init(value: AIFacts.amount(b.tx), label: "Sent"), .init(value: AIFacts.amount(b.rx), label: "Received"), .init(value: "\(lines.reduce(0) { $0 + max(1, $1.info.connections) })", label: "Connections")]
        let users: [AIDetail.Part] = lines.prefix(5).map { l in .row(.init(title: l.via.map { "\(name(l.engine)), through \($0)" } ?? "\(name(l.engine)) itself", value: AIFacts.amounts(l.total))) } + (lines.count > 5 ? [.row(.init(title: "\(lines.count - 5) more"))] : [])
        if p.sure == .unknown {
            switch lookup(ip) {
            case .off:
                d.sub = "Country and owner are not looked up"; d.parts = [.text("Pulse can ask MojoVerify who runs an address. That sends the address, and nothing else.")]
                d.buttons = [.init(label: "Open Settings", act: .settings), copy]; return d
            case .asking: d.sub = "Finding out who runs it"; d.parts = [.heading("Used by", "")] + users; d.buttons = [see, copy]; return d
            case .failed:
                d.sub = "Could not find out who runs it"; d.parts = [.text("MojoVerify did not answer. What was sent and received is still right.")]
                d.buttons = [.init(label: "Try again", act: .askAgain(ip)), copy]; return d
            case .answered: break
            }
        }
        if !list.isEmpty {
            d.parts.append(.heading(list.count > 1 ? "Addresses" : "Address", hour))
            d.parts += list.prefix(5).map { a in
                let port = a.ports.count == 1 ? "Port \(a.ports.first!), " : a.ports.count > 1 ? "Ports \(a.ports.sorted().prefix(3).map(String.init).joined(separator: ", ")), " : ""
                return .row(.init(title: a.ip, sub: "\(port)\(a.users.prefix(2).joined(separator: ", ")), \(a.open > 0 ? "in use now" : ago(a.last))", value: AIFacts.amounts(a.bytes), mono: true)) }
            if list.count > 5 { d.parts.append(.row(.init(title: "\(list.count - 5) more"))) }
        }
        d.parts.append(.heading("Used by", "")); d.parts += users
        d.buttons = p.name == "Your network" ? [see, copy] : [see, .init(label: "Look up", act: .lookUp(ip)), copy]
        return d
    }

    private func odd(_ o: AIOddity, _ lines: [Line]) -> AIDetail {
        let b = Self.sum(lines), p = ai(o.ai)?.list.first { $0.id.pid == o.pid }, folder = p.flatMap { working($0) }
        var d = AIDetail(icon: .place, warn: true, title: o.place, sub: lines.first.map { $0.place.sure == .unknown ? "Nothing known about it" : Self.kind($0.place) } ?? "Nothing known about it")
        d.tiles = [.init(value: AIFacts.amount(b.tx), label: "Sent"), .init(value: AIFacts.amount(b.rx), label: "Received"), .init(value: AIFacts.span(now.timeIntervalSince(o.started)), label: "Since first seen")]
        d.parts = [.text("No AI on this Mac has used this address before."), .heading("What is using it", ""), .row(.init(title: o.via ?? o.speaker, sub: "Process \(o.pid)\(folder.map { ", in \($0)" } ?? "")", value: "\(AIFacts.amount(o.sent)) out")), .row(.init(title: "Started by", value: AIFacts.startedBy(o).replacingOccurrences(of: ", then ", with: ", "))), .row(.init(title: "Signed by", value: signer(o.path) ?? "Checking"))]
        d.buttons = (o.via.map { [.init(label: "Quit \($0)", act: .quitOdd)] } ?? []) + [.init(label: "Allow", act: .allow(AIDetector.signature(place: o.place, ai: o.ai))), .init(label: "Look up", act: .lookUp(o.address ?? o.place))]
        return d
    }

    private func quiet() -> AIDetail? {
        let all = folded.compactMap { n -> (String, [Line])? in let l = snap.lines.filter { $0.place.name == n }; return l.isEmpty ? nil : (n, l) }.sorted { lastUse($0.1) > lastUse($1.1) }
        guard let first = all.first else { return nil }
        // The same rule as on the map: a connection that is only kept open is not in use.
        let minute = FlowWatcher.minute(now), inUse = { (l: [Line]) in l.contains { AIMapLayout.used($0.minutes, minute) } }, resting = !all.contains { inUse($0.1) }, only = all.count == Set(snap.lines.map(\.place.name)).count
        var d = AIDetail(icon: .quiet, title: count(all.count, only ? "place" : "more place", only ? "places" : "more places"), sub: resting ? "Used in the past hour, not now" : "The least used in the past hour")
        d.parts = [.heading("Addresses", "")] + all.prefix(6).map { n, l in
            let a = Set(l.flatMap(\.addresses)).sorted(), who = l[0].via.map { "\($0), started by \(name(l[0].engine))" } ?? "\(name(l[0].engine)) itself"
            return .row(.init(title: n, sub: (a.first == n || a.isEmpty ? "" : a.count == 1 ? "\(a[0]), " : "\(a.count) addresses, ") + who, value: inUse(l) && l.contains { $0.open > 0 } ? "In use now" : ago(lastUse(l)))) }
        if all.count > 6 { d.parts.append(.row(.init(title: "\(all.count - 6) more"))) }
        d.buttons = [.init(label: "See connections", act: .connections(first.1[0].engine, ""))]
        return d
    }

    private func localModel() -> AIDetail? {
        guard let model else { return nil }
        return AIDetail(icon: .model, title: "\(model.name) model", sub: "Running in Ollama", tiles: [.init(value: Fmt.bytes(model.memory), label: "Memory")] + (model.since.map { [.init(value: AIFacts.span(now.timeIntervalSince($0)), label: "Loaded for")] } ?? []), parts: [.text("It answers on this Mac. Nothing leaves it.")], buttons: [.init(label: "Open Ollama", act: .openAI("ollama"))])
    }

    private func user(_ id: String, _ via: String?) -> String { via.map { "\($0) started by \(name(id))" } ?? name(id) }
    private func seeProcess(_ id: String, _ n: String?) -> AIDetail.Button? {
        let ps = ai(id)?.list.filter { n == nil || n == id ? $0.own : $0.name == n && !$0.own } ?? []
        return ps.isEmpty ? nil : .init(label: "See process", act: ps.count == 1 ? .process(id, ps[0].id) : .processes(id, n == nil || n == id ? "\(name(id)) itself" : n))
    }
    private func callers(_ list: [Incoming]) -> [AIDetail.Part] {
        list.prefix(5).map { i in
            let from = i.from.hasPrefix("Google Chrome") ? "Google Chrome" : AIFacts.peer(i.from); return .row(.init(title: from, sub: i.thisMac ? "From this Mac" : device(i.from) ?? "On your network", value: count(i.connections, "connection", "connections"))) } + (list.count > 5 ? [.row(.init(title: "\(list.count - 5) more"))] : [])
    }

    private func coming() -> AIDetail? {
        guard let c = snap.incoming.first else { return nil }
        let same = snap.incoming.filter { $0.engine == c.engine && $0.via == c.via && $0.port == c.port }, who = AIFacts.peer(c.from), what = c.via == nil ? name(c.engine) : "a program \(name(c.engine)) started"
        let others = Set(same.map { AIFacts.peer($0.from) }).count - 1
        return AIDetail(icon: .port, warn: !c.thisMac, title: "\(others > 0 ? "\(who) and \(others) more" : who), coming in", sub: "Port \(c.port), \(user(c.engine, c.via))", parts: [.text(c.thisMac ? "\(who) on this Mac is using \(what). \(snap.ports.contains { $0.port == c.port && !$0.thisMacOnly } ? "Other devices on your network can reach it too." : "No other device can reach it.")" : "Another device on your network is using \(what)."), .heading("Connected", hour)] + callers(same), buttons: [seeProcess(c.engine, c.via), .init(label: "See open ports", act: .openPorts)].compactMap { $0 })
    }

    /// The port most in need of a look: open to the network and not allowed.
    var openPort: AIModel.OpenPort? { snap.ports.filter { !$0.thisMacOnly }.min { (allowedPorts.contains($0.port) ? 1 : 0, $0.port) < (allowedPorts.contains($1.port) ? 1 : 0, $1.port) } }

    private func ports() -> AIDetail? {
        let all = Array(Set(snap.ports)).sorted { ($0.port, $0.engine) < ($1.port, $1.engine) }, see = AIDetail.Button(label: "See open ports", act: .openPorts)
        func who(_ p: AIModel.OpenPort) -> String { p.program == p.engine || p.program == name(p.engine) || ai(p.engine)?.programs[p.program] == nil ? name(p.engine) : "\(p.program), started by \(name(p.engine))" }
        guard let p = openPort else {
            return AIDetail(icon: .closed, title: "Closed to the outside", sub: all.isEmpty ? "No AI has a port open" : "\(count(all.count, "port", "ports")) open, \(all.count == 1 ? "" : "all ")to this Mac only", parts: all.isEmpty ? [] : [.heading("Open to this Mac", "")] + all.prefix(8).map { .row(.init(title: "Port \($0.port)", sub: who($0), value: "This Mac only")) } + (all.count > 8 ? [.row(.init(title: "\(all.count - 8) more"))] : []), buttons: [see])
        }
        let fine = allowedPorts.contains(p.port), rest = all.filter { $0.port != p.port }, callers = callers(snap.incoming.filter { $0.port == p.port && $0.engine == p.engine })
        var d = AIDetail(icon: fine ? .port : .warning, warn: !fine, title: "Port \(p.port) is open to your network", sub: who(p))
        d.parts = [.text("Any device on \(network ?? "your network") can reach this program. It is often a test site that was meant for this Mac only.\(fine ? " You allowed it." : "")"), .heading("Who has connected", hour)] + (callers.isEmpty ? [.row(.init(title: "No one"))] : callers)
        if !rest.isEmpty {
            d.parts.append(.heading("Other open ports", ""))
            for (list, value) in [(rest.filter { !$0.thisMacOnly }, "Your network"), (rest.filter(\.thisMacOnly), "This Mac only")] where !list.isEmpty {
                let n = list.map { String($0.port) }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }, shown = n.prefix(4)
                d.parts.append(.row(.init(title: n.count > 4 ? "\(shown.joined(separator: ", ")) and \(n.count - 4) more" : n.count > 1 ? "\(n.dropLast().joined(separator: ", ")) and \(n.last!)" : n[0], value: value)))
            }
        }
        d.buttons = [seeProcess(p.engine, ai(p.engine)?.programs[p.program] == nil ? nil : p.program)].compactMap { $0 } + (fine ? [] : portSignature(p.port).map { [.init(label: "Allow", act: .allow($0))] } ?? []) + [see]
        return d
    }

    // MARK: One process

    func process(_ id: String, _ pid: ProcID) -> AIDetail? {
        guard let p = ai(id)?.list.first(where: { $0.id == pid }) else { return nil }
        let mine = snap.lines(of: id).compactMap { l -> (Line, [Contact])? in let c = l.contacts.filter { $0.process == pid }; return c.isEmpty ? nil : (l, c) }
        let used = mine.map { (l: $0.0, c: $0.1, b: $0.1.reduce(Bytes()) { $0 + $1.bytes }) }.sorted { $0.b.total > $1.b.total }, total = used.reduce(Bytes()) { $0 + $1.b }
        let since = p.started.formatted(date: Calendar.current.isDate(p.started, inSameDayAs: now) ? .omitted : .abbreviated, time: .shortened)
        var d = AIDetail(icon: .program, title: p.name, sub: "Process \(pid.pid), \(p.own ? "part of \(name(id))" : p.helper ? "a macOS helper for \(name(id))" : "started by \(name(id))")")
        d.tiles = [.init(value: AIFacts.ofOneCore(p.cpu), label: "CPU, one core"), .init(value: Fmt.bytes(p.memory), label: "Memory"), .init(value: blind ? "Unknown" : AIFacts.amount(total.total), label: hour)]
        if p.chain.count > 1 { d.parts.append(.row(.init(title: "Started by", value: startedBy(p, ai: id)))) }
        d.parts += [.row(.init(title: "Working in", value: working(p) ?? "No folder")), .row(.init(title: "Running for", value: "\(AIFacts.brief(now.timeIntervalSince(p.started))), since \(since)")), .row(.init(title: "Signed by", value: signer(p.path) ?? "Checking"))]
        if blind { d.parts.append(.text("Pulse can’t read connections right now. It will try again in 1 minute.")) }
        else if used.isEmpty { d.parts.append(.text("Has not used the internet \(during).")) }
        else {
            d.parts.append(.heading("Connected to", hour))
            d.parts += used.prefix(4).map { x in let a = x.c.map(\.address).reduce(into: [String]()) { if !$0.contains($1), $1 != x.l.place.name { $0.append($1) } }; return .row(.init(title: x.l.place.name, sub: a.count > 2 ? "\(a.prefix(2).joined(separator: ", ")) and \(a.count - 2) more" : a.joined(separator: ", "), value: AIFacts.amounts(x.b))) }
            if used.count > 4 { d.parts.append(.row(.init(title: count(used.count - 4, "more place", "more places")))) }
        }
        d.buttons = [.init(label: "Open in Processes", act: .inspect(id, pid))] + (p.path.hasPrefix("/") ? [.init(label: "Show in Finder", act: .finder(p.path))] : []) + (p.helper ? [] : [.init(label: "Quit", act: .quit(id, pid, p.path))])
        return d
    }
}

// MARK: - The full lists

/// Every process of one AI, by program or in one list.
struct AIProcessList: Equatable {
    struct Row: Equatable, Identifiable { var id: ProcID, name: String, folder: String?, started: Date, cpu: Double?, memory: UInt64, traffic: UInt64 }
    struct Group: Equatable, Identifiable {
        var id: String, rows: [Row]
        var folders: String { let f = Set(rows.compactMap(\.folder)).sorted(); return f.count > 1 ? "\(f.count) folders" : f.first ?? "" }
        var cpu: Double? { rows.contains { $0.cpu != nil } ? rows.reduce(0) { $0 + ($1.cpu ?? 0) } : nil }
        var memory: UInt64 { rows.reduce(0) { $0 + $1.memory } }
        var traffic: UInt64 { rows.reduce(0) { $0 + $1.traffic } }
    }
    /// The biggest first, with the parts that belong to macOS last.
    var groups: [Group] = []
    var rows: [Row] { groups.flatMap(\.rows).sorted(by: Self.bigger) }
    static let helpers = "macOS helpers"

    static func make(_ e: AIState, lines: [Line], query: String = "", working: (AIProcess) -> String?) -> AIProcessList {
        var traffic: [ProcID: UInt64] = [:]; for l in lines { for c in l.contacts { if let p = c.process { traffic[p, default: 0] += c.bytes.total } } }
        let q = query.trimmingCharacters(in: .whitespaces); var groups: [String: [Row]] = [:]
        for p in e.list {
            let group = p.own ? "\(e.name) itself" : p.helper ? helpers : p.name, folder = working(p)
            guard q.isEmpty || [p.name, group, folder ?? "", p.folder ?? "", String(p.id.pid)].contains(where: { $0.localizedCaseInsensitiveContains(q) }) else { continue }
            groups[group, default: []].append(Row(id: p.id, name: p.name, folder: folder, started: p.started, cpu: p.cpu, memory: p.memory, traffic: traffic[p.id] ?? 0))
        }
        return AIProcessList(groups: groups.map { Group(id: $0.key, rows: $0.value.sorted(by: bigger)) }.sorted { ($0.id == helpers ? 0 : 1, $0.memory, $1.id) > ($1.id == helpers ? 0 : 1, $1.memory, $0.id) })
    }
    private static func bigger(_ a: Row, _ b: Row) -> Bool { (a.memory, b.id.pid) > (b.memory, a.id.pid) }
}

/// Every address one AI reached in the past hour.
struct AIConnectionList: Equatable {
    struct Row: Equatable, Identifiable { var address: AIContext.Address, users: String; var id: String { address.ip }; var now: Bool { address.open > 0 } }
    var rows: [Row] = []
    var total: Bytes { rows.reduce(Bytes()) { $0 + $1.address.bytes } }

    static func make(_ e: AIState, _ context: AIContext, query: String = "", openOnly: Bool = false) -> AIConnectionList {
        let q = query.trimmingCharacters(in: .whitespaces)
        return AIConnectionList(rows: context.addresses(context.snap.lines(of: e.id)).compactMap { a in
            let gone = !a.users.contains { $0.hasSuffix(" itself") || e.programs[$0] != nil }, r = Row(address: a, users: a.users.joined(separator: ", ") + (gone ? ", finished" : ""))
            guard !openOnly || r.now, q.isEmpty || [a.place.name, a.ip, r.users].contains(where: { $0.localizedCaseInsensitiveContains(q) }) else { return nil }
            return r
        })
    }
    static func subtitle(_ rows: [Row]) -> String {
        let places = Set(rows.map(\.address.place.name)).count, bad = rows.filter(\.address.place.flagged).count
        guard !rows.isEmpty else { return "No addresses in the past hour" }
        return "\(rows.count) \(rows.count == 1 ? "address" : "addresses") in \(places) \(places == 1 ? "place" : "places"), \(bad == 0 ? "nothing" : String(bad)) flagged"
    }
}
