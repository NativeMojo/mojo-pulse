import SwiftUI

/// Lookup: who is behind an address or a website. Nothing is sent until someone
/// presses "Look up", "My address", "Try again" or a recent lookup.
struct LookupPage: View {
    let s: PulseServices
    var body: some View { LookupPageBody(info: s.networkInfo, sentinel: s.sentinel) }
}

/// What was typed: one address, one website, or neither.
enum LookupTarget: Equatable {
    case address(String), local(String), domain(String), unclear
    static func parse(_ text: String) -> LookupTarget {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if IPValidator.isValid(t) { return IPClass.isPublic(t) ? .address(t) : .local(t) }
        // "8.8.8.999" and "10.0.0" are mistyped addresses, not websites.
        guard let d = DomainLookupModel.normalize(t), d.contains(where: \.isLetter), !d.contains(where: \.isWhitespace), !d.contains(":") else { return .unclear }
        return .domain(d)
    }
}

struct RecentLookup: Codable, Equatable, Identifiable {
    enum Mark: String, Codable { case fine, watch, bad, none }
    let query: String, about: String, mark: Mark, at: Date
    var id: String { query }

    static func add(_ r: RecentLookup, to list: [RecentLookup]) -> [RecentLookup] { Array(([r] + list.filter { $0.query != r.query }).prefix(10)) }
}

enum LookupWords {
    struct Row: Equatable { let title: String, value: String }

    static func answer(_ g: GeoInfo, mine: Bool) -> NetworkReading.Answer {
        let who = [g.asnOrg ?? g.isp, g.countryName ?? g.countryCode].compactMap { $0 }.joined(separator: ", ")
        let owner = who.isEmpty ? "The owner is not known." : who
        func say(_ tone: PKTone, _ title: String, _ text: String) -> NetworkReading.Answer { .init(tone: tone, icon: tone == .ok ? "checkmark" : tone == .neutral ? "info.circle" : "exclamationmark.triangle", title: title, text: text) }
        // This Mac's own address is judged more strictly: a shared home or
        // carrier line often sits on a list without anything being wrong.
        if mine {
            switch g.ownReputation {
            case .clean: return say(.ok, "Nothing bad is known about your address", owner)
            case .mixed: return say(.neutral, "Some lists call your address suspicious", "\(owner). This is common on shared addresses. Some websites may ask for extra checks.")
            case .flagged: return say(.serious, "Your address is on a threat list", "Some websites may block you. If it stays this way, ask your provider for a new address.")
            }
        }
        if g.risk == .alert { return say(.serious, "This address has a bad reputation", "\(owner). Be careful with anything that connects to it.") }
        if g.isTor { return say(.watch, "This address is part of the Tor network", "\(owner). It hides who is behind it.") }
        if g.isVPN || g.isProxy { return say(.watch, "This address belongs to a VPN or proxy", "\(owner). It hides who is behind it.") }
        if g.isFlagged || g.risk == .watch { return say(.watch, "There are some reports about this address", owner) }
        return say(.ok, "Nothing bad is known about this address", owner)
    }

    static func whereRows(_ g: GeoInfo) -> [Row] {
        [Row(title: "Country", value: g.countryName ?? g.countryCode ?? "Unknown"), Row(title: "Time zone", value: g.timezone ?? "Unknown"), Row(title: "Type", value: g.connectionType.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "Unknown")]
    }
    static func networkRows(_ g: GeoInfo) -> [Row] {
        let hides = [g.isVPN ? "VPN" : nil, g.isProxy ? "Proxy" : nil, g.isTor ? "Tor" : nil].compactMap { $0 }
        return [Row(title: "Run by", value: g.asnOrg ?? g.isp ?? "Unknown"), Row(title: "Network number", value: g.asn.map { $0.uppercased().hasPrefix("AS") ? $0 : "AS\($0)" } ?? "Unknown"), Row(title: "VPN, proxy or Tor", value: hides.isEmpty ? "No" : hides.joined(separator: ", "))]
    }

    static func recent(_ g: GeoInfo, mine: Bool, at: Date) -> RecentLookup {
        let a = answer(g, mine: mine), who = g.asnOrg ?? g.isp ?? g.countryName ?? "Owner not known"
        let mark: RecentLookup.Mark = a.tone == .ok ? .fine : a.tone == .serious ? .bad : a.tone == .watch ? .watch : .none
        let end = switch mark { case .fine: "nothing bad known"; case .bad: "bad reputation"; case .watch: g.isVPN || g.isProxy || g.isTor ? "hides who is behind it" : "some reports"; case .none: "on some lists" }
        return RecentLookup(query: g.ip, about: "\(who), \(end)", mark: mark, at: at)
    }
    /// A website report says who registered it, not whether it is safe, so
    /// nothing here claims that.
    static func recent(_ r: DomainReport, at: Date) -> RecentLookup {
        let about = r.registrant ?? r.registrar.map { "Registered with \($0)" } ?? (r.isRegistered == false ? "Not registered" : "Owner not known")
        return RecentLookup(query: r.domain, about: about, mark: .none, at: at)
    }

    static func failure(_ e: LookupError, query: String, online: Bool?, lastWorked: Date?, now: Date = Date()) -> (title: String, text: String) {
        let title = switch e {
        case .noKey: "This copy of Pulse cannot use the lookup service"
        case .notAuthorized: "The lookup service is refusing this copy of Pulse"
        case .rateLimited: "The lookup service is asking Pulse to slow down"
        case .notFound: "The lookup service knows nothing about this"
        case .network where online == false: "This Mac has no internet"
        default: "The lookup service is not answering"
        }
        var text = ["This is not a result for \(query)."]
        if online == true, e != .noKey, e != .notFound { text.append("Your internet is working.") }
        if let lastWorked { text.append("Last worked \(NetText.inSentence(lastWorked, now: now)).") }
        return (title, text.joined(separator: " "))
    }
}

struct LookupReading {
    enum Shown { case nothing, address(GeoInfo, mine: Bool), domain(DomainReport), message(String, String), failed(String, LookupError) }
    var text = "", shown = Shown.nothing, working = false, recent: [RecentLookup] = [], online: Bool?, lastWorked: Date?
}

@MainActor private final class LookupPageModel: ObservableObject {
    @Published var text = ""
    @Published private(set) var shown = LookupReading.Shown.nothing
    @Published private(set) var working = false
    @Published private(set) var recent: [RecentLookup] = []
    private var task: Task<Void, Never>?
    private static let key = "lookup.recent"

    init() { if let d = UserDefaults.standard.data(forKey: Self.key) { recent = (try? JSONDecoder().decode([RecentLookup].self, from: d)) ?? [] } }

    func submit(mine: String?) {
        guard !PageDrawing.on else { return }
        task?.cancel(); working = false
        switch LookupTarget.parse(text) {
        case .unclear: shown = .message("That is not an address or a website", "Try something like 8.8.8.8 or example.com.")
        case .local(let ip): shown = .message("\(ip) is a local address", "It only means something inside your own network, so there is nothing to look up. Nothing was sent.")
        case .address(let ip): text = ip; run { let r = await GeoIPClient.shared.result(for: ip, userInitiated: true); return { m in m.finish(ip, r.map { g in (.address(g, mine: ip == mine), LookupWords.recent(g, mine: ip == mine, at: Date())) }) } }
        case .domain(let name): text = name; run { let r = await DomainLookupClient.shared.lookup(name); return { m in m.finish(name, r.map { d in (.domain(d), LookupWords.recent(d, at: Date())) }) } }
        }
    }

    func lookUpMine(_ info: NetworkInfo) {
        guard !PageDrawing.on else { return }
        task?.cancel(); working = true
        task = Task {
            if info.publicIP == nil { await info.refreshPublic(force: true) }
            guard !Task.isCancelled else { return }
            working = false
            if let ip = info.publicIP { text = ip; submit(mine: ip) } else { shown = .message("Your address is not known right now", "This Mac could not find out its public address. Check the connection, then try again.") }
        }
    }

    func stop() { task?.cancel(); working = false }

    private func run(_ ask: @escaping @Sendable () async -> @MainActor (LookupPageModel) -> Void) {
        working = true
        task = Task { let done = await ask(); if !Task.isCancelled { done(self) } }
    }
    private func finish(_ query: String, _ result: Result<(LookupReading.Shown, RecentLookup), LookupError>) {
        working = false
        switch result {
        case .success(let (what, item)):
            shown = what; recent = RecentLookup.add(item, to: recent)
            if let d = try? JSONEncoder().encode(recent) { UserDefaults.standard.set(d, forKey: Self.key) }
        case .failure(let e): shown = .failed(query, e)
        }
    }
}

private struct LookupPageBody: View {
    @ObservedObject var info: NetworkInfo
    @ObservedObject var sentinel: NetworkSentinel
    @EnvironmentObject private var router: PulseRouter
    @StateObject private var model = LookupPageModel()
    @FocusState private var typing: Bool

    private var reading: LookupReading {
        #if DEBUG
        if let r = NetSamples.lookup { return r }
        #endif
        let q = sentinel.quality
        return LookupReading(text: model.text, shown: model.shown, working: model.working, recent: model.recent, online: q.state == .offline ? false : q.rttMs != nil ? true : nil, lastWorked: LookupClock.lastWorked)
    }

    var body: some View {
        let r = reading
        PKPage("Lookup", "Who is behind an address or a website") {
            search(r)
            switch r.shown {
            case .nothing: recents(r)
            case .address(let g, let mine): address(g, mine: mine)
            case .domain(let d): PKCard { DomainLookupView(report: d).padding(16).id(d.domain) }
            case .message(let title, let text): PKBanner(.neutral, "info.circle", title, text); recents(r)
            case .failed(let query, let e):
                let words = LookupWords.failure(e, query: query, online: r.online, lastWorked: r.lastWorked)
                PKBanner(.watch, "icloud.slash", words.title, words.text) { if e != .noKey { Button("Try again", action: submit).buttonStyle(.pk).disabled(r.working) } }
                recents(r)
            }
            if case .failed = r.shown {} else { Text("Pulse sends only the address you type to MojoVerify.").font(.system(size: 12)).foregroundStyle(PK.ink2) }
        }
        .onAppear { typing = !PageDrawing.on; openMine() }
        .onChange(of: router.lookUpMine) { openMine() }
        .onChange(of: router.lookUp) { openMine() }
        .onDisappear { model.stop() }
    }

    private func submit() { model.submit(mine: info.publicIP) }
    /// Opened from another page with something to look up.
    private func openMine() {
        if let address = router.lookUp { router.lookUp = nil; model.text = address; submit() }
        if router.lookUpMine { router.lookUpMine = false; model.lookUpMine(info) }
    }

    private func search(_ r: LookupReading) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                PKIcon("magnifyingglass", size: 14).foregroundStyle(PK.ink3)
                TextField("IP address or domain", text: PageDrawing.on ? .constant(r.text) : $model.text).textFieldStyle(.plain).font(.system(size: 15)).focused($typing).onSubmit(submit).accessibilityLabel("IP address or domain")
            }
            .padding(.horizontal, 12).frame(height: 38).background(PK.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(PK.edge)).frame(maxWidth: 400)
            Button(action: submit) {
                Text(r.working ? "Looking up" : "Look up").font(.system(size: 13, weight: .semibold)).foregroundStyle(PK.onSel).fixedSize().padding(.horizontal, 20).frame(height: 38)
                    .background { Capsule(style: .circular).fill(PK.sel).shadow(color: PK.glow, radius: 9, y: 2) }.contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(r.working || r.text.trimmingCharacters(in: .whitespaces).isEmpty)
            PKTool("My address", "globe") { model.lookUpMine(info) }.disabled(r.working)
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private func address(_ g: GeoInfo, mine: Bool) -> some View {
        let a = LookupWords.answer(g, mine: mine)
        PKBanner(a.tone, a.icon, a.title, a.text)
        PKColumns {
            PKSection("Where") { rows(LookupWords.whereRows(g)) }
            PKSection("Network") { rows(LookupWords.networkRows(g)) }
        }
    }
    private func rows(_ list: [LookupWords.Row]) -> some View {
        PKCard { ForEach(list, id: \.title) { r in PKRow(r.title, last: r == list.last) { Text(r.value).lineLimit(1).truncationMode(.tail).textSelection(.enabled).help(r.value) } } }
    }

    @ViewBuilder private func recents(_ r: LookupReading) -> some View {
        if !r.recent.isEmpty {
            PKSection("Recent lookups") {
                PKCard {
                    ForEach(r.recent) { item in
                        Button { model.text = item.query; submit() } label: {
                            PKRow(item.query, NetText.when(item.at), sub: item.about, last: item == r.recent.last) { PKDot(item.mark == .fine ? PK.green : item.mark == .bad ? PK.red : item.mark == .watch ? PK.amber : PK.ink3) }
                        }
                        .buttonStyle(PKRowButtonStyle()).disabled(r.working).accessibilityHint("Looks it up again")
                    }
                }
            }
        }
    }
}
