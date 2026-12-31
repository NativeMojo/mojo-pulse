import AppKit
import SwiftUI

/// App Check: who made each app on this Mac, what its updates changed, and a check for a file.
/// From the design "Who made your apps", signed off on 2026-12-28.
struct AppCheckPage: View {
    let s: PulseServices
    var body: some View { AppCheckBody(watch: s.apps, addOns: s.addOns) }
}

private struct AppCheckBody: View {
    @ObservedObject var watch: AppWatch
    let addOns: AddOnWatch
    @EnvironmentObject private var router: PulseRouter

    var body: some View {
        let m = watch.memory, now = AppClock.now
        Group {
            if router.apps.tab == .addOns { AddOnsPage(watch: addOns, tabs: tabs) } else if router.apps.tab == .file { AppCheckFile(tabs: tabs) } else if let id = router.apps.app {
                if let r = m.apps[id], r.gone == nil { AppPage(app: r, watch: watch) { router.apps.app = nil }.id(id) } else {
                    PKPage("App", "Not on this Mac", flush: true, back: PKBack(PulsePage.appCheck.title) { router.apps.app = nil }) { PKEmpty("square.dashed", "This app is gone", "It is not in the Applications folder any more.").frame(maxHeight: .infinity) }
                }
            } else if m.since == nil {
                PKPage(PulsePage.appCheck.title, router.apps.tab == .apps ? "Who made your apps" : "What your updates changed", tabs: tabs) { reading }
            } else if router.apps.tab == .updates { AppUpdatesPage(memory: m, news: AppNews(m, now: now), now: now, tabs: tabs, open: open) } else { AppList(memory: m, now: now, tabs: tabs, open: open) }
        }
        .task { if !PageDrawing.sampled { watch.opened() } }
    }

    private var tabs: PKBar<AppWhere.Tab> {
        PKBar("App Check views", [.init(id: .apps, title: "Your apps", icon: "square.grid.2x2", sub: "Who made them"), .init(id: .updates, title: "After updates", icon: "arrow.down.to.line", sub: "What changed"), .init(id: .addOns, title: "Add-ons", icon: "cube", sub: "For code and AI"), .init(id: .file, title: "Check a file", icon: "magnifyingglass", sub: "Before you open it", short: "Before opening")],
              selection: Binding { router.apps.tab } set: { router.apps = AppWhere(tab: $0) })
    }
    private func open(_ id: String) { router.apps.app = id }

    @ViewBuilder private var reading: some View {
        if watch.failed {
            AppNote(face: ("", "?"), tone: .say, pill: ("eye", "Not read"), "Pulse cannot see your apps", "macOS did not let it open the Applications folder.") { Button("Try again") { watch.opened() }.buttonStyle(.pkMain) }
        } else {
            let p = watch.progress, name = p?.path.map { ($0 as NSString).lastPathComponent.replacingOccurrences(of: ".app", with: "") }
            AppNote(face: (p?.path ?? "", name ?? "Apps"), tone: .say, pill: ("square.grid.2x2", p.map { "\($0.done) of \($0.all) apps" } ?? "One moment"), "Pulse is reading your apps", "This takes about a minute, and only once. You can close this window.") {
                GeometryReader { g in
                    Capsule().fill(PK.btn).overlay(alignment: .leading) { Capsule().fill(LinearGradient(colors: [PK.hex(0x5df0d8), PK.hex(0x8abfff)], startPoint: .leading, endPoint: .trailing)).frame(width: max(6, g.size.width * Double(p?.done ?? 0) / Double(max(1, p?.all ?? 1)))).shadow(color: PK.glow, radius: 6) }
                }
                .frame(width: 260, height: 6).accessibilityElement().accessibilityLabel("Apps read").accessibilityValue(p.map { "\($0.done) of \($0.all)" } ?? "")
            }
        }
    }
}

/// The time the pages go by. Drawings keep the time of the design.
@MainActor enum AppClock {
    #if DEBUG
    static var fixed: Date?
    static var now: Date { fixed ?? Date() }
    #else
    static var now: Date { Date() }
    #endif
}

/// A small picture and a few words, for a view that has nothing to list.
struct AppNote<More: View>: View {
    let face: (path: String, name: String), tone: AroundTone, pill: (String, String), title: String, text: String
    var glyph: AddOnGlyph?, plates: [AppStory.Plate] = [.init(name: "", tone: .ok, word: "", sign: "checkmark.seal"), .init(name: "", tone: .ok, word: ""), .init(name: "", tone: .ok, word: "")]
    @ViewBuilder var more: More
    /// About add-ons: a sign on glass, and what its first plate says.
    init(_ glyph: AddOnGlyph, tone: AroundTone, pill: (String, String), sign: String = "checkmark.seal", _ title: String, _ text: String, @ViewBuilder more: () -> More = { EmptyView() }) {
        self.init(face: ("", title), tone: tone, pill: pill, title, text, more: more); self.glyph = glyph; plates[0] = .init(name: "", tone: tone, word: "", sign: sign)
    }
    init(face: (path: String, name: String), tone: AroundTone, pill: (String, String), _ title: String, _ text: String, @ViewBuilder more: () -> More = { EmptyView() }) { self.face = face; self.tone = tone; self.pill = pill; self.title = title; self.text = text; self.more = more() }
    var body: some View {
        PKCard {
            HStack(spacing: 18) {
                AppPlates(path: face.path, name: face.name, tone: tone, plates: plates, pill: pill, size: .mini, glyph: glyph).frame(width: 168, height: 202)
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(.system(size: 17, weight: .semibold)).kerning(-0.3).foregroundStyle(PK.ink).accessibilityAddTraits(.isHeader)
                    Text(text).font(.system(size: 13)).lineSpacing(2).foregroundStyle(PK.ink2)
                    if More.self != EmptyView.self { more.padding(.top, 8) }
                }
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 380, alignment: .leading)
                Spacer(minLength: 0)
            }
            .padding(10)
        }
    }
}

// MARK: - Your apps

private struct AppList: View {
    let memory: AppMemory, now: Date, tabs: PKBar<AppWhere.Tab>, open: (String) -> Void
    @State private var query = ""
    @State private var show = AppMemory.Show.all
    @State private var width: CGFloat = 860

    var body: some View {
        let all = memory.here.count, look = count(.look), rows = memory.list(show, query, now: now), wide = width > 700, weights: [CGFloat] = [1.25, 1.25, 0.9] + (wide ? [0.6] : [])
        PKPage(PulsePage.appCheck.title, "\(all) app\(all == 1 ? "" : "s"), \(look == 0 ? "nothing to look at" : "\(look) to look at")", tabs: tabs) {
            PKSearch(tool: "App or maker", text: $query, width: wide ? 210 : 140)
            PKSegmented(filters(all), selection: $show, tool: true)
        } content: {
            VStack(alignment: .leading, spacing: 10) {
                if rows.isEmpty { empty(all) } else {
                    PKCard {
                        ListColumns(weights: weights) {
                            Text("App").fontWeight(.semibold).foregroundStyle(PK.ink).padding(.leading, 4).frame(maxWidth: .infinity, alignment: .leading)
                            head("Signed by"); head("Its code can use"); if wide { head("Last update") }
                            Color.clear.frame(height: 1)
                        }
                        .modifier(ListHeading())
                        LazyVStack(spacing: 0) {
                            ForEach(rows, id: \.app.id) { r in Button { open(r.app.id) } label: { line(r.app, r.state, weights, wide, last: r.app.id == rows.last?.app.id) }.buttonStyle(PKRowButtonStyle()).accessibilityHint("Opens details") }
                        }
                    }
                    Text("\u{201C}Its code can use\u{201D} does not mean it is allowed to. macOS asks you first for the keyboard, screen, camera and microphone.").font(.system(size: 12)).lineSpacing(1.5).foregroundStyle(PK.ink2).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 2)
                }
            }
        }
        .kept("apps.find", $query).kept("apps.show", $show)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private func count(_ s: AppMemory.Show) -> Int { memory.list(s, now: now).count }
    private func filters(_ all: Int) -> [(AppMemory.Show, String)] {
        [(AppMemory.Show.look, "To look at"), (.person, "By a person"), (.nobody, "Nobody signed")].reduce(into: [(.all, "All \(all)")]) { out, x in let n = count(x.0); if n > 0 || show == x.0 { out.append((x.0, "\(x.1) \(n)")) } }
    }
    private func head(_ t: String) -> some View { Text(t).foregroundStyle(PK.ink2).frame(maxWidth: .infinity, alignment: .leading) }

    private func line(_ r: AppRecord, _ s: AppMemory.State, _ weights: [CGFloat], _ wide: Bool, last: Bool) -> some View {
        let sub = AppLine.sub(r, s, now: now), by = AppLine.by(r, s), hot = AppLine.hot(r, s), day = AppText.day(r.now.at, now: now), signs = AppAbility.signs(r.now.can)
        return ListColumns(weights: weights) {
            HStack(spacing: 11) {
                AppFace(path: r.path, name: r.name, size: 32)
                VStack(alignment: .leading, spacing: 0) { Text(r.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(PK.ink); if let sub { Text(sub.text).font(.system(size: 12)).foregroundStyle(sub.tone.ink) } }.lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 9) {
                PKIcon(by.icon, size: 14).foregroundStyle(by.tone.ink).frame(width: 17)
                VStack(alignment: .leading, spacing: 0) { Text(by.name).font(.system(size: 13, weight: by.tone == .warm ? .semibold : .medium)).foregroundStyle(by.tone == .warm || by.tone == .bad ? by.tone.ink : PK.ink); Text(by.sub).font(.system(size: 12)).foregroundStyle(PK.ink2) }.lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Group {
                if signs.isEmpty { Text(r.now.read ? "Nothing special" : "Not read").font(.system(size: 12)).foregroundStyle(PK.ink3) } else {
                    HStack(spacing: 5) { ForEach(signs, id: \.self) { a in AppTile(icon: a.icon, tone: hot.contains(a) ? .warm : .none, size: 24).help(AlertWords.upperFirst(a.can)) } }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if wide { Text(day).font(.system(size: 13)).foregroundStyle(day == "Today" ? PK.ink : PK.ink2).frame(maxWidth: .infinity, alignment: .leading) }
            listChevron
        }
        .modifier(ListLine(tone: s.isOpen ? (sub?.tone ?? .warm) : .none, last: last)).accessibilityElement(children: .ignore)
        .accessibilityLabel([r.name, sub?.text, "signed by \(by.name), \(by.sub.lowercased())", signs.isEmpty ? nil : "can \(AlertWords.list(signs.map(\.can), limit: 5))", "last update \(day)"].compactMap { $0 }.joined(separator: ", "))
    }

    private func empty(_ all: Int) -> some View {
        let q = query.trimmingCharacters(in: .whitespaces), short = q.count > 24 ? q.prefix(22) + "\u{2026}" : q[...]
        return AppNote(face: ("", q.nonEmpty ?? "A"), tone: .say, pill: ("magnifyingglass", "0 of \(all)"), q.isEmpty ? "Nothing to show" : "Nothing is called \u{201C}\(short)\u{201D}", q.isEmpty ? "No app fits this choice." : "Look for an app, or for who made it.") { Button("Show all \(all)") { query = ""; show = .all }.buttonStyle(.pk) }
    }
}

/// What one line in the list says.
enum AppLine {
    static func sub(_ r: AppRecord, _ s: AppMemory.State, now: Date) -> (text: String, tone: AroundTone)? {
        let v = { (c: AppChange) in c.to.version.isEmpty ? "" : " in \(c.to.version)" }
        switch s {
        case .fake(let b): return ("Not the real \(b)", .bad)
        case .maker(let c): return (c.to.maker.kind == .nobody ? "No maker\(v(c))" : "New maker\(v(c))", .warm)
        case .hidden(let c): return ("Hidden file\(v(c))", .warm)
        default:
            guard let at = r.since, r.versions.count == 1, now.timeIntervalSince(at) < AppMemory.recent else { return nil }
            return ("New \(AppText.at(at, now: now).components(separatedBy: " at ")[0])", s == .person ? .warm : .say)
        }
    }
    static func by(_ r: AppRecord, _ s: AppMemory.State) -> (icon: String, name: String, sub: String, tone: AroundTone) {
        let m = r.now.maker, w = AppText.company(m)
        if case .maker = s { return (w.icon, w.name, m.kind == .nobody ? "It had a maker before" : m.isPerson ? "New maker, a person" : "New maker", .warm) }
        if case .fake = s { return ("nosign", w.name, "Not the real maker", .bad) }
        return (w.icon, w.name, w.sub, m.kind == .nobody || m.kind == .unknown ? .none : m.isPerson ? .say : .ok)
    }
    /// The signs that are part of why it needs a look.
    static func hot(_ r: AppRecord, _ s: AppMemory.State) -> Set<AppAbility> {
        switch s {
        case .maker: Set(AppAbility.shown)
        case .hidden(let c): Set(AppAbility.signs(c.can))
        case .person: [.keyboard, .screen]
        default: []
        }
    }
}

// MARK: - After updates

private struct AppUpdatesPage: View {
    let memory: AppMemory, news: AppNews, now: Date, tabs: PKBar<AppWhere.Tab>, open: (String) -> Void
    @EnvironmentObject private var router: PulseRouter
    @State private var width: CGFloat = 860

    var body: some View {
        if news.updates.isEmpty {
            let any = memory.here.contains { $0.versions.count > 1 }, app = memory.here.max { $0.now.at < $1.now.at }, face = (app?.path ?? "", app?.name ?? "Apps"), n = memory.here.count
            PKPage(PulsePage.appCheck.title, any ? "No updates in the past 2 weeks" : "No updates so far", tabs: tabs) {
                if any { AppNote(face: face, tone: .ok, pill: ("checkmark", "No updates"), "Nothing changed in 2 weeks", "Older updates stay on the page of each app.") { Button("See your apps") { router.apps = AppWhere() }.buttonStyle(.pkMain) } } else {
                    AppNote(face: face, tone: .ok, pill: ("checkmark", "\(n) app\(n == 1 ? "" : "s") read"), "Nothing to compare yet", "Pulse knows your apps as they are today. From the next update on, it shows what changed.")
                }
            }
        } else {
            PKPage(PulsePage.appCheck.title, news.subtitle, flush: true, tabs: tabs) {
                OverviewBody {
                    ZStack(alignment: .topLeading) {
                        AppRiver(spots: { AppNews.spots(news.updates, now: now, width: $0) }, open: open)
                        verdict.padding(.leading, 22).padding(.trailing, 16).padding(.top, 20)
                    }
                    .frame(height: 352).background(PK.hex(0x050c15)).clipped().environment(\.colorScheme, .dark).overlay(alignment: .top) { AIStage.line.frame(height: 1) }
                } content: {
                    PKSection("What was new", note: "One new thing alone is normal, so Pulse only lists it", beside: true) {
                        PKCard { ForEach(news.rows) { r in if let id = r.app { Button { open(id) } label: { line(r) }.buttonStyle(PKRowButtonStyle()).accessibilityHint("Opens details") } else { line(r) } } }
                    }
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        }
    }

    @ViewBuilder private var verdict: some View {
        if let u = news.open.last { AroundVerdict(news.title, news.text, warm: news.warm, width: 520) { Button("See details") { open(u.app.id) }.buttonStyle(.pkMain) } } else {
            AroundVerdict(news.title, news.text, note: "Pulse compares the files on this Mac. Nothing is sent.", width: 520)
        }
    }

    private func line(_ r: AppNews.Row) -> some View {
        HStack(spacing: 12) {
            AppFace(path: r.path, name: r.name, size: 32)
            two(r.name, r.sub).frame(width: width > 700 ? 150 : 104, alignment: .leading)
            two(r.title, r.text, 2).frame(maxWidth: .infinity, alignment: .leading)
            Text(r.word).font(.system(size: 12, weight: .semibold)).foregroundStyle(r.tone.ink).lineLimit(1).fixedSize().padding(.horizontal, 9).frame(height: 22).background(r.tone.back, in: Capsule(style: .circular))
        }
        .padding(.horizontal, 14).padding(.vertical, 8).frame(minHeight: 56).contentShape(Rectangle())
        .overlay(alignment: .bottom) { if r.id != news.rows.last?.id { PK.line.frame(height: 1) } }.accessibilityElement(children: .combine)
    }
    private func two(_ a: String, _ b: String, _ lines: Int = 1) -> some View { VStack(alignment: .leading, spacing: 0) { Text(a).font(.system(size: 13, weight: .semibold)).foregroundStyle(PK.ink).lineLimit(lines); Text(b).font(.system(size: 12)).foregroundStyle(PK.ink2).lineLimit(lines) } }
}

// MARK: - One app

/// One app: who made it, what changed, and what to do.
struct AppPage: View {
    let app: AppRecord
    @ObservedObject var watch: AppWatch
    let back: () -> Void
    @EnvironmentObject private var router: PulseRouter
    @State private var more = AppStory.More()
    @State private var copied = false
    @State private var busy = false
    @State private var width: CGFloat = 860
    #if DEBUG
    static var preview: AppStory.More?
    #endif

    var body: some View {
        let d = AppStory.make(app, watch.memory, more, now: AppClock.now), wide = width > 700
        PKPage(d.title, d.subtitle, back: PKBack(PulsePage.appCheck.title, back)) {
            if wide { HStack(alignment: .top, spacing: 16) { picture(d, .tall).frame(width: 330, height: 396); about(d) } } else { picture(d, .wide).frame(height: 240); about(d) }
            if d.dots.count > 1 { PKSection("Its updates", note: "Pulse compares each version with the one before", beside: true) { PKCard { AppTimeline(dots: d.dots).frame(height: 66).padding(.horizontal, 26).padding(.top, 10).padding(.bottom, 12) } } }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: wide && !d.why.isEmpty ? 2 : 1), alignment: .leading, spacing: 16) {
                if !d.why.isEmpty { PKSection(d.means) { tips(d.why) } }
                PKSection("What you can do") { tips(d.tips) }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: app.stamp) { await learn() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification).merge(with: NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification))) { _ in more.running = !copies.isEmpty }
    }

    private func picture(_ d: AppStory, _ s: AppPlates.Size) -> AppPlates { AppPlates(path: app.path, name: app.name, tone: d.tone, plates: d.plates, pill: d.pill, size: s) }

    private func about(_ d: AppStory) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(d.question).font(.system(size: 21, weight: .semibold)).kerning(-0.4).foregroundStyle(d.tone == .warm || d.tone == .bad ? d.tone.ink : PK.ink).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                Text(d.text).font(.system(size: 13.5)).lineSpacing(2).foregroundStyle(PK.ink2).fixedSize(horizontal: false, vertical: true)
                if !d.buttons.isEmpty { PKFlow(insets: EdgeInsets(top: 8, leading: 0, bottom: 0, trailing: 0), spacing: 8) { ForEach(d.buttons, id: \.label) { b in Button(b.label) { act(b.act) }.buttonStyle(AlertButtonStyle(look: b.kind == .main ? .main : b.kind == .danger ? .danger : .plain)).disabled(off(b.act)).opacity(b.kind == .danger && off(b.act) ? 0.45 : 1) } } }
            }
            PKSection(d.head) { PKCard { ForEach(Array(d.lines.enumerated()), id: \.offset) { n, l in SureLine(line: l, last: n == d.lines.count - 1) } } }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func tips(_ all: [AppStory.Tip]) -> some View {
        PKCard {
            ForEach(Array(all.enumerated()), id: \.offset) { n, t in
                PKRow(t.title, sub: t.text, last: n == all.count - 1) { AppTile(icon: t.icon, tone: t.tone) } trail: { if let a = t.act { Button(a == .copy && copied ? "Copied" : t.label) { act(a) }.buttonStyle(.pk).disabled(off(a)) } }
            }
        }
    }

    // MARK: What the buttons do

    private var copies: [NSRunningApplication] { NSWorkspace.shared.runningApplications.filter { $0.bundleURL?.path == app.path } }
    private func off(_ a: AppStory.Act) -> Bool { a == .quit && !more.running || a == .again && busy }

    private func act(_ a: AppStory.Act) {
        let web = { (u: URL?) in if let u { NSWorkspace.shared.open(u) } }
        switch a {
        case .look(let words): web(AppText.lookUp(words))
        case .fine(let what): watch.answer(app.id, what, true)
        case .undo(let what): watch.answer(app.id, what, false)
        // The normal way, so it can still save what is open.
        case .quit: copies.forEach { $0.terminate() }
        case .settings(let one): web(AppText.privacyURL(one))
        case .finder: NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: app.path)])
        case .check: router.open(.appCheck) { $0.checkURL = URL(fileURLWithPath: app.path) }
        case .again: busy = true; Task { await watch.readAgain(app.id); busy = false }
        case .copy:
            guard let c = app.changes.last(where: { $0.maker || $0.isHidden }) ?? app.changes.last else { return }
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(AppStory.letter(app, c), forType: .string); copied = true
        }
    }

    /// What takes a moment to find out: Apple's word on it, and where it came from.
    private func learn() async {
        #if DEBUG
        if let p = Self.preview { more = p; return }
        #endif
        more.running = !copies.isEmpty
        let url = URL(fileURLWithPath: app.path), known = [.apple, .store].contains(app.now.maker.kind)
        let (from, word) = await Task.detached(priority: .userInitiated) { () -> (AppCheckQuarantine?, Bool?) in
            let target = AppCheckTarget(url: url, kind: .app, displayName: url.lastPathComponent, executableURL: nil, bundleID: nil, version: nil, flatSizeBytes: nil)
            return (AppCheckEngine.quarantineInfo(url: url), known ? true : AppCheckEngine.gatekeeper(target).accepted)
        }.value
        guard !Task.isCancelled else { return }
        more.host = from?.sourceHost; more.agent = from?.agent; more.came = from?.when; more.apple = word; more.asked = true
    }
}

/// The versions Pulse has seen, on one line. The last one is on the right.
private struct AppTimeline: View {
    let dots: [AppStory.Dot]
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, n = dots.count, first = dots[0].at.timeIntervalSince1970, span = max(1, dots[n - 1].at.timeIntervalSince1970 - first), odd = dots.contains { $0.tone == .warm }
            // Mostly even, and a little by their dates, so the words always have room.
            let x = dots.enumerated().map { k, d in (0.02 + 0.96 * (0.7 * Double(k) / Double(n - 1) + 0.3 * (d.at.timeIntervalSince1970 - first) / span)) * w }, room = max(44, w * 0.672 / Double(n - 1) - 8)
            ZStack(alignment: .topLeading) {
                Capsule().fill(LinearGradient(stops: [.init(color: AroundTone.ok.dot, location: 0), .init(color: AroundTone.say.dot, location: 0.78), .init(color: odd ? AroundTone.warm.dot : AroundTone.say.dot, location: 1)], startPoint: .leading, endPoint: .trailing)).frame(width: w, height: 2).offset(y: 17)
                ForEach(Array(dots.enumerated()), id: \.offset) { k, d in
                    let r: CGFloat = d.tone == .ok ? 5 : 8, side: HorizontalAlignment = k == 0 ? .leading : k == n - 1 ? .trailing : .center
                    Circle().fill(d.tone.dot).frame(width: 2 * r, height: 2 * r).shadow(color: d.tone.dot.opacity(0.8), radius: r).position(x: x[k], y: 18)
                    VStack(alignment: side, spacing: 0) { Text(d.version).font(.system(size: 13, weight: d.tone == .ok ? .medium : .bold)).foregroundStyle(d.tone == .ok ? PK.ink : d.tone.ink); Text(d.day).font(.system(size: 12)).foregroundStyle(PK.ink2) }
                        .lineLimit(1).truncationMode(.middle).frame(width: room, alignment: Alignment(horizontal: side, vertical: .center)).offset(x: side == .leading ? x[k] : side == .trailing ? x[k] - room : x[k] - room / 2, y: 32)
                }
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(dots.map { "\($0.version), \($0.day)" }.joined(separator: ". "))
    }
}
