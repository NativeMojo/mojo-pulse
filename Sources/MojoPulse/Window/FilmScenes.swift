#if DEBUG
import AIModel
import SwiftUI

@MainActor enum FilmScenes {
    static let window = CGSize(width: 1120, height: 780)
    static let names = ["ai", "live", "map", "test", "day", "dayphone", "aiphone", "livephone", "mapphone", "testphone", "pin", "addfix", "addask", "addtour", "addfixphone", "addaskphone", "addtourphone"]

    static func play(_ name: String, _ folder: String, _ s: PulseServices) async {
        if name.hasPrefix("day") { await day(s, folder, phone: name == "dayphone"); return }
        if name == "pin" { await pin(s, folder); return }
        if name.hasPrefix("menu=") { await menu(String(name.dropFirst(5)), folder, s); return }
        let router = PulseRouter(), tall = name.hasSuffix("phone"), set = FilmSet(PulseWindowView(services: s, router: router, engine: s.engine), size: window, width: tall ? 800 : 1920, shape: tall ? 0.8 : nil)
        await set.wait(0.5)
        // `still=ai:ax` keeps one picture of a page in a state.
        if name.hasPrefix("still=") {
            let p = name.dropFirst(6).split(separator: ":", omittingEmptySubsequences: false).map(String.init)
            guard let page = PulsePage(rawValue: p[0]) else { print("no page \(p[0])"); return }
            PreviewFakes.clear(); router.go(page); if page == .ai, p.count > 2 { AIPreview.boards("", router, s.ai); AIPreview.pick = nil; aiDay(p[2], router, s.ai) } else { await PreviewStates.apply(p.count > 1 ? p[1] : "", page, router, s) }
            // The app's own readers may have looked at this Mac meanwhile: put the example back.
            await set.wait(2); if page == .ai, p.count > 2 { aiDay(p[2], router, s.ai) }; await set.wait(0.2); set.still(folder + "/" + p.filter { !$0.isEmpty }.joined(separator: "-") + ".png"); set.window.close(); return
        }
        switch name {
        case "ai": await ai(set, router, s, folder)
        case "live": await live(set, router, s, folder)
        case "map": await map(set, router, s, folder)
        case "test": await test(set, router, s, folder)
        case "aiphone": await aiPhone(set, router, s, folder)
        case "livephone": await livePhone(set, router, s, folder)
        case "mapphone": await mapPhone(set, router, s, folder)
        case "testphone": await test(set, router, s, folder, phone: true)
        case "addfix", "addfixphone": await addFix(set, router, s, folder, phone: tall)
        case "addask", "addaskphone": await addAsk(set, router, s, folder, phone: tall)
        case "addtour", "addtourphone": await addTour(set, router, s, folder, phone: tall)
        default: print("no scene called \(name)")
        }
        set.window.close()
    }

    /// The menu by itself, for the pictures of what the dot can say.
    static func menu(_ state: String, _ folder: String, _ s: PulseServices) async {
        guard let menu = HomeSamples.show(state, PulseRouter(), s) else { print("no menu called \(state)"); return }
        let host = NSHostingView(rootView: menu.view), w = FilmWindow(contentRect: NSRect(x: -30000, y: -30000, width: HomeMenu.width, height: 400), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = host; w.appearance = NSAppearance(named: .darkAqua); w.hideAway()
        try? await Task.sleep(for: .seconds(1)); w.setContentSize(host.fittingSize); try? await Task.sleep(for: .milliseconds(400)); host.layoutSubtreeIfNeeded(); host.display()
        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) { host.cacheDisplay(in: host.bounds, to: rep); try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/menu-\(state).png")); print("menu", state, rep.pixelsWide, rep.pixelsHigh) }
        w.close(); HomeSamples.reading = nil
    }
    /// The two widgets, close up. The end runs into the start.
    private static func pin(_ s: PulseServices, _ folder: String) async {
        let m = FilmPins(), day = FilmDay(), router = PulseRouter(), size = CGSize(width: 512, height: 640); day.hour = 10.5; m.read(s, router)
        let f = FilmSet(FilmPinView(m: m, day: day, top: s.top, net: s.pins.network, size: size), size: size, width: 1024, bare: true); await f.wait(1.5)
        let numbers = Task { @MainActor in while !Task.isCancelled { m.read(s, router); try? await Task.sleep(for: .seconds(1.5)) } }
        f.roll(folder + "/pin.mov"); await f.wait(2.6)
        let y = FilmPinView.low + 22, x = size.width - 24 - 282 + 12 + 26 + 6 + 13
        await f.point(x + 70, y + 60, 0.8); m.network.over = true; await f.point(x, y, 0.7); await f.wait(0.45); await f.click(); await f.wait(1.1)
        await f.point(x - 60, y + 130, 0.7); m.network.over = false; f.hide(); await f.wait(2.4)
        day.label = "CPU"; withAnimation(.easeOut(duration: 0.3)) { m.stuck = true; day.alert = true; m.read(s, router) }; day.ring += 1; await f.wait(3.6)
        withAnimation(.easeInOut(duration: 0.35)) { m.stuck = false; day.alert = false; m.network.strip = false; m.read(s, router) }; await f.wait(1)
        await f.cut(); numbers.cancel(); f.window.close()
    }
    /// A made-up working day for the Today and Access tabs.
    static func aiDay(_ tab: String, _ router: PulseRouter, _ ai: AIMonitor) {
        func at(_ h: Int, _ m: Int) -> Date { Calendar.current.date(bySettingHour: h, minute: m, second: 0, of: Date())! }
        func slots(_ r: [ClosedRange<Int>]) -> Set<Int> { Set(r.flatMap { Array($0) }) }
        var claude = AISample.records()["claude"]!, codex = AISample.records()["chatgpt"] ?? AIRecord(), gemini = AIRecord()
        claude.commands = 1_284; claude.filesRead = Set((1...311).map { "/w/\($0)" }); claude.filesChanged = Set((1...58).map { "/w/\($0)" }); claude.byFolder = ["/w/shop-app": 702, "/w/photo-site": 391, "/w/api-server": 191]; claude.changedByFolder = ["/w/shop-app": Set((1...34).map { "\($0)" }), "/w/photo-site": Set((1...17).map { "\($0)" }), "/w/api-server": Set((1...7).map { "\($0)" })]
        codex.commands = 420; codex.filesRead = Set((400...496).map { "/w/\($0)" }); codex.filesChanged = Set((400...421).map { "/w/\($0)" }); codex.byFolder = ["/w/weather-bar": 420]; codex.changedByFolder = ["/w/weather-bar": Set((1...22).map { "\($0)" })]
        gemini.commands = 36; gemini.filesRead = ["/w/g"]
        // Slots are five minutes long.
        claude.slots = slots([98...113, 118...146, 158...171]); codex.slots = slots([108...121, 150...176]); gemini.slots = slots([130...136])
        let places = ["Anthropic", "GitHub", "npm registry", "PyPI", "Google Cloud", "OpenAI", "Amazon cloud", "Google"].map { AISeen(kind: .place, ai: "claude", name: $0, detail: "", first: at(8, 0).addingTimeInterval(-86400 * 20), last: Date(), allowed: false) }
        let seen = places + [AISeen(kind: .tool, ai: "claude", name: "playwright", detail: "", first: at(9, 24), last: Date(), allowed: false), AISeen(kind: .place, ai: "claude", name: "203.0.113.66", detail: "python", first: at(14, 6), last: Date(), allowed: false), AISeen(kind: .place, ai: "chatgpt", name: "Hugging Face", detail: "python", first: at(12, 41), last: Date(), allowed: false)]
        var a = AISample.access()
        a.tools = (try? JSONDecoder().decode([Tool].self, from: Data(#"[{"name":"computer-use","usedBy":"chatgpt","online":false},{"name":"github","usedBy":"claude","online":true},{"name":"github","usedBy":"chatgpt","online":true},{"name":"playwright","usedBy":"claude","online":false},{"name":"postgres","usedBy":"claude","online":false},{"name":"sentry","usedBy":"claude","online":true}]"#.utf8))) ?? []
        a.signIns = ["claude": "keychain", "chatgpt": "file", "gemini": "file, others can read"]
        let before = Date(timeIntervalSinceNow: -86400 * 24), tools = ["computer-use", "github", "postgres", "sentry"].map { AISeen(kind: .tool, ai: $0 == "computer-use" ? "chatgpt" : "claude", name: $0, detail: "", first: before, last: Date(), allowed: $0 != "computer-use") }
        ai.preview(snapshot: AISample.snapshot(), feed: .ok, records: ["claude": claude, "chatgpt": codex, "gemini": gemini], access: a, seen: seen + tools, since: before)
        ai.readsRecords = true; router.aiTab = tab == "today" ? .today : .access
    }

    /// What AI is doing, and the moment it does something new.
    private static func ai(_ f: FilmSet, _ router: PulseRouter, _ s: PulseServices, _ folder: String) async {
        let feed = FilmAI(router, s.ai); router.go(.ai); await f.wait(3.5)
        f.roll(folder + "/ai.mov"); await f.wait(2.4)
        await f.point(633, 458, 1); await f.click(); await f.wait(0.25); f.look(CGRect(x: 430, y: 285, width: 690, height: 480)); await f.wait(4)
        f.look(); await f.point(782, 517, 0.9); await f.click(); await f.wait(1.2)
        feed.turn("oddquiet"); await f.wait(1.8)
        await f.point(1035, 175, 0.9); await f.click(); await f.wait(0.3); await f.scroll(170); f.look(CGRect(x: 420, y: 250, width: 700, height: 487)); await f.wait(4.6)
        // Closed again. Some time later nothing works, and nothing moves.
        await f.point(1089, 449, 0.7); await f.click(); f.hide(); f.look(); await f.scroll(-400, 0.9); await f.wait(0.5); feed.turn("rest"); await f.wait(3.8)
        await f.cut(); feed.stop()
    }
    private static func live(_ f: FilmSet, _ router: PulseRouter, _ s: PulseServices, _ folder: String) async {
        await NetSampleData.open("now", router, s); await f.wait(2.5)
        f.roll(folder + "/live.mov"); await f.wait(2.6)
        await f.point(340, 376, 1); await f.click(); await f.wait(0.3); f.look(CGRect(x: 230, y: 290, width: 650, height: 452)); await f.wait(3.8)
        await f.point(545, 702, 0.7); await f.click(); f.look(nil, 1); await f.wait(5); f.hide(); await f.wait(0.5)
        await f.cut()
    }
    private static func map(_ f: FilmSet, _ router: PulseRouter, _ s: PulseServices, _ folder: String) async {
        await NetSampleData.open("map", router, s); await f.wait(2.5)
        f.roll(folder + "/map.mov"); await f.wait(2)
        await f.point(960, 610, 1); await f.click(); await f.wait(3.6)
        await f.point(960, 403, 0.8); await f.click(); await f.wait(1.4); f.look(CGRect(x: 230, y: 250, width: 760, height: 530)); await f.wait(4); f.hide(); f.look(); await f.wait(1.5)
        await f.cut()
    }
    private static func test(_ f: FilmSet, _ router: PulseRouter, _ s: PulseServices, _ folder: String, phone: Bool = false) async {
        router.go(.network); await PreviewStates.apply("new", .network, router, s); await f.wait(2.5); if phone { f.look(CGRect(x: 225, y: 118, width: 500, height: 625), 0); await f.wait(0.1) }
        f.roll(folder + (phone ? "/testphone.mov" : "/test.mov")); await f.wait(1.4)
        await f.point(318, 155, 0.9); await f.click(pretend: true); await f.wait(0.15); f.hide()
        // The same steps as a real test, four times as fast.
        let start = f.now, total = 9.0; var line: [Double?] = [], up: [Double?] = []
        func near(_ v: Double, _ by: Double) -> Double { v + Double.random(in: -by...by) }
        var panned = false
        while f.now - start < total {
            let t = (f.now - start) / total; if phone, !panned, t > 0.42 { panned = true; f.look(CGRect(x: 640, y: 150, width: 480, height: 600), 2.6) }
             var r = TestRun(progress: t, secondsLeft: Int((1 - t) * 30)); r.link = AirLink(rssi: -67, noise: -95, rate: 480, band: .five, channel: 36, width: 80, kind: "Wi-Fi 6"); r.sharing = 6; r.usualDown = 640
            if t > 0.12 { r.stage = .path; r.dnsMs = 14 }
            if t > 0.2 { r.stage = .idle; r.now = StepDelay(router: near(6, 1), provider: near(11, 1), internet: near(18, 1)); r.idle = 18 }
            if t > 0.36 { r.stage = .download; let u = (t - 0.36) / 0.34; r.now = StepDelay(router: near(6 + 74 * u, 5), provider: near(11 + 76 * u, 5), internet: near(18 + 80 * u, 5)); let v = near(312 * (1 - exp(-u * 6)), 8); r.down = max(1, v); if Double(line.count) < u * 21 { line.append(r.down) }; r.line = line + Array(repeating: nil, count: max(0, 21 - line.count)) }
            if t > 0.7 { r.stage = .upload; let u = (t - 0.7) / 0.3; r.down = 312; r.now = StepDelay(router: near(50, 4), provider: near(58, 4), internet: near(66, 4)); let v = near(84 * (1 - exp(-u * 6)), 3); r.up = max(1, v); if Double(up.count) < u * 21 { up.append(r.up) }; r.line = up + Array(repeating: nil, count: max(0, 21 - up.count)) }
            NetSamples.run = r; router.objectWillChange.send(); s.networkInfo.objectWillChange.send(); await f.wait(0.16)
        }
        withAnimation(.smooth(duration: 0.5)) { NetSamples.run = nil; NetSamples.setOverview("testwifi", router); router.objectWillChange.send(); s.networkInfo.objectWillChange.send() }
        if phone { f.look(CGRect(x: 222, y: 175, width: 484, height: 605), 1.4); await f.wait(4.6); await f.scroll(250, 1.1); await f.wait(3.4) } else { await f.wait(1.2); f.look(CGRect(x: 225, y: 180, width: 700, height: 487)); await f.wait(3.6); f.look(nil, 1.2); await f.wait(0.9); await f.scroll(250, 1.1); await f.wait(3.2) }
        await f.cut()
    }

    // MARK: Add-ons

    /// From "known to be bad" to "You are done". The clicks are real, except where one would touch this Mac.
    private static func addFix(_ f: FilmSet, _ router: PulseRouter, _ s: PulseServices, _ folder: String, phone: Bool) async {
        router.go(.appCheck); _ = AddOnSamples.apply("addons.fix1", router, s); var guide: AddOnGuide?
        AddOnGuidePage.prepare = { $0.preview(AddOnSamples.programs()); guide = $0 }
        let id = AddOnSamples.bad().id, words = CGRect(x: 584, y: 100, width: 520, height: 650), plates = CGRect(x: 236, y: 172, width: 356, height: 445)
        func edit(_ e: (inout BadCase) -> Void) { withAnimation(.easeInOut(duration: 0.35)) { s.addOns.edit(id, e) } }
        func near(_ r: CGRect, _ time: Double = 1.2) { if phone { f.look(r, time) } }
        near(plates, 0); await f.wait(2.5)
        f.roll(folder + (phone ? "/addfixphone.mov" : "/addfix.mov")); await f.wait(phone ? 1.6 : 2); near(words); await f.wait(phone ? 2.4 : 0)
        // What happened.
        await f.point(640, 512, 1); await f.wait(0.3); await f.click(); await f.wait(1.9)
        // Stop it. The three programs close one after the other.
        await f.point(650, 502, 0.6); await f.wait(0.5); await f.click(pretend: true)
        let all = AddOnSamples.programs(), asked = Dictionary(uniqueKeysWithValues: all.map { ($0.id, AddOnSamples.now) })
        guide?.preview(all, asked: asked); await f.wait(0.8)
        for n in 1...3 { withAnimation(.easeInOut(duration: 0.35)) { guide?.preview(Array(all.dropFirst(n)), asked: asked) }; await f.wait(0.6) }
        edit { $0.stopped = AddOnSamples.ago(0, 9, 31); $0.programs = 3 }; near(plates); await f.wait(phone ? 1.9 : 0.9)
        router.apps.spot = .fix(2); near(words); await f.wait(2)
        // Remove it.
        await f.point(718, 334, 0.8); await f.wait(0.2); await f.click(pretend: true); await f.wait(0.4)
        edit { $0.moved = [.init(from: "", to: "")]; $0.gone = AddOnSamples.ago(0, 9, 33) }; await f.wait(phone ? 1.6 : 1.2)
        await f.point(1046, 415, 0.8); await f.click(pretend: true); await f.wait(0.9)
        withAnimation(.easeInOut(duration: 0.35)) { var m = s.addOns.memory; let p = "/samples/Projects/shop-website"; m.sets[p] = AddOnSamples.set("shop-website", .npm, 1204, AddOnSamples.ago(0, 9, 33), extra: ["npm\ttint-shelf\t2.1.3"]); s.addOns.preview(m, checked: AddOnSamples.now.addingTimeInterval(-120)) }
        await f.wait(phone ? 1.4 : 1); await f.point(625, 464, 0.7); await f.click(); await f.wait(phone ? 1.6 : 1.3)
        // The keys, one by one.
        for (n, y) in [401.0, 473, 513, 585].enumerated() { await f.point([817, 817, 797, 843][n], y, n == 0 ? 0.9 : 0.5); await f.wait(n == 0 ? 0.5 : 0.25); await f.click(); await f.wait(n == 0 ? 0.8 : 0.5) }
        edit { $0.keysAt = AddOnSamples.ago(0, 9, 41) }
        await f.wait(0.3); await f.point(630, 520, 0.7); await f.click(); f.hide(); near(plates); await f.wait(phone ? 1.6 : 0.2); near(words); await f.wait(3.2)
        await f.cut(); AddOnGuidePage.prepare = nil
    }

    /// An AI tool goes to a new address: the question, what helps to decide, and off.
    private static func addAsk(_ f: FilmSet, _ router: PulseRouter, _ s: PulseServices, _ folder: String, phone: Bool) async {
        router.go(.appCheck); _ = AddOnSamples.apply("addons.ask", router, s)
        func near(_ r: CGRect, _ time: Double = 1.3) { if phone { f.look(r, time) } }
        near(CGRect(x: 225, y: 90, width: 440, height: 550), 0); await f.wait(2.5)
        f.roll(folder + (phone ? "/addaskphone.mov" : "/addask.mov")); await f.wait(phone ? 1.8 : 3.4)
        near(CGRect(x: 665, y: 90, width: 440, height: 550), 2.4); await f.wait(phone ? 3.4 : 0); near(CGRect(x: 440, y: 180, width: 440, height: 550)); await f.wait(phone ? 1 : 0)
        await f.point(611, 593, 1); await f.wait(0.2); await f.click(); near(CGRect(x: 225, y: 90, width: 520, height: 650)); await f.wait(phone ? 2.6 : 3.6)
        near(CGRect(x: 600, y: 90, width: 505, height: 631), 2); await f.wait(phone ? 2.6 : 0); near(CGRect(x: 225, y: 90, width: 520, height: 650)); await f.wait(phone ? 1.2 : 0)
        await f.point(287, 580, 0.9); await f.wait(0.2); await f.click(); await f.wait(2)
        // The user turned it off in both, and Pulse saw it.
        for ai in ["Claude", "Cursor"] { withAnimation(.easeInOut(duration: 0.4)) { var m = s.addOns.memory; for (k, v) in m.addOns where v.name == "Mail Helper" && v.usedBy == ai { m.addOns[k]!.gone = AddOnSamples.now }; s.addOns.preview(m, checked: AddOnSamples.now.addingTimeInterval(-120)) }; if ai == "Claude" { f.hide() }; await f.wait(1.3) }
        await f.wait(1.8); await f.cut()
    }

    /// The four steps of the tour.
    private static func addTour(_ f: FilmSet, _ router: PulseRouter, _ s: PulseServices, _ folder: String, phone: Bool) async {
        router.go(.appCheck); _ = AddOnSamples.apply("addons.tour1", router, s)
        let words = CGRect(x: 226, y: 62, width: 440, height: 550), picture = CGRect(x: 610, y: 140, width: 505, height: 631)
        func show() async { if phone { f.look(words, 1); await f.wait(2.6); f.look(picture, 1.4); await f.wait(3) } else { await f.wait(3.6) } }
        if phone { f.look(words, 0) }; await f.wait(2.5)
        f.roll(folder + (phone ? "/addtourphone.mov" : "/addtour.mov"))
        for n in 0..<4 { await show(); if n < 3 { await f.point(n == 3 ? 275 : 275, 735, n == 0 ? 0.9 : 0.35); await f.click(); if n == 2 { f.hide() } } }
        await f.wait(0.6); await f.cut()
    }

    // MARK: The same, closer, for the phone page

    private static func aiPhone(_ f: FilmSet, _ router: PulseRouter, _ s: PulseServices, _ folder: String) async {
        let feed = FilmAI(router, s.ai), left = CGRect(x: 222, y: 225, width: 444, height: 555); router.go(.ai); f.look(left, 0); await f.wait(3.5)
        f.roll(folder + "/aiphone.mov"); await f.wait(2); await f.point(633, 458, 1); await f.click(); await f.wait(0.25); f.look(CGRect(x: 470, y: 250, width: 412, height: 515)); await f.wait(4)
        await f.point(782, 517, 0.8); await f.click(); f.look(CGRect(x: 676, y: 225, width: 444, height: 555)); await f.wait(1.6)
        feed.turn("oddquiet")
        f.look(CGRect(x: 222, y: 125, width: 500, height: 625)); await f.wait(3); await f.point(1035, 175, 0.4); await f.click(); await f.scroll(170); f.look(CGRect(x: 688, y: 240, width: 432, height: 540)); await f.wait(4.6)
        await f.point(1089, 449, 0.6); await f.click(); f.hide(); f.look(CGRect(x: 222, y: 0, width: 500, height: 625)); await f.scroll(-400, 0.9); await f.wait(0.5); feed.turn("rest"); await f.wait(3.8)
        await f.cut(); feed.stop()
    }
    private static func livePhone(_ f: FilmSet, _ router: PulseRouter, _ s: PulseServices, _ folder: String) async {
        await NetSampleData.open("now", router, s); f.look(CGRect(x: 222, y: 215, width: 452, height: 565), 0); await f.wait(2.5)
        f.roll(folder + "/livephone.mov"); await f.wait(1.6); f.look(CGRect(x: 668, y: 215, width: 452, height: 565), 3); await f.wait(4); f.look(CGRect(x: 222, y: 215, width: 452, height: 565), 1.8); await f.wait(1.4)
        await f.point(340, 376, 0.9); await f.click(); await f.wait(0.3); f.look(CGRect(x: 330, y: 215, width: 452, height: 565)); await f.wait(4.6); f.hide(); await f.wait(0.4)
        await f.cut()
    }
    private static func mapPhone(_ f: FilmSet, _ router: PulseRouter, _ s: PulseServices, _ folder: String) async {
        await NetSampleData.open("map", router, s); f.look(CGRect(x: 225, y: 168, width: 489, height: 612), 0); await f.wait(2.5)
        f.roll(folder + "/mapphone.mov"); await f.wait(2.4); await f.point(960, 610, 0.1); await f.click(); await f.wait(4)
        await f.point(960, 403, 0.1); await f.click(); await f.wait(1.6); f.look(CGRect(x: 225, y: 205, width: 460, height: 575)); await f.wait(4.6)
        await f.cut()
    }

    /// A day on which nothing happens, except once. The site lays its headline
    /// over the empty part of the wallpaper, so the camera stays still.
    private static func day(_ s: PulseServices, _ folder: String, phone: Bool) async {
        let m = FilmDay(), router = PulseRouter(); guard let menu = HomeSamples.show("aiodd", router, s) else { return }
        let size = phone ? CGSize(width: 400, height: 680) : CGSize(width: 1240, height: 775)
        let f = FilmSet(FilmDayView(m: m, menu: menu.view, size: size), size: size, width: phone ? 800 : 2400, bare: true)
        let feed = Task { while !Task.isCancelled { HomeSamples.again("aiodd", s); try? await Task.sleep(for: .seconds(2)) } }; defer { feed.cancel() }; await f.wait(1.5)
        f.roll(folder + (phone ? "/dayphone.mov" : "/day.mov")); await f.wait(1)
        await m.run(to: 14.2, 5, f); await f.wait(0.4)
        withAnimation(.easeOut(duration: 0.35)) { m.alert = true }; m.ring += 1; await f.wait(1.5)
        await f.point(m.dot.x, m.dot.y + 3, 1.1); await f.click(); await f.wait(2.6)
        await f.point(m.at + (phone ? 40 : 60), 108, 0.8); await f.wait(0.5); await f.click(pretend: true); await f.wait(0.35); withAnimation(.easeOut(duration: 0.2)) { m.open = false }; await f.wait(0.6)
        withAnimation(.easeOut(duration: 0.6)) { m.alert = false }; f.hide(); await f.wait(0.8)
        await m.run(to: 21, 4, f); await f.wait(1.2); withAnimation(.easeInOut(duration: 0.8)) { m.hour = 9 }; await f.wait(0.8); await f.cut(); f.window.close()
    }
}

/// The sample AI tools, read again every two seconds as in the app, so their
/// dots go on for as long as the film.
@MainActor final class FilmAI {
    private let router: PulseRouter, ai: AIMonitor
    private var state = "", task: Task<Void, Never>?
    init(_ router: PulseRouter, _ ai: AIMonitor) {
        self.router = router; self.ai = ai; AIPreview.clear(); AIPreview.boards("", router, ai)
        task = Task { [weak self] in while !Task.isCancelled { try? await Task.sleep(for: .seconds(2)); if !Task.isCancelled, let self { AIPreview.boards(self.state, self.router, self.ai) } } }
    }
    /// At once, as in the app: the map glides by itself.
    func turn(_ to: String) { state = to; AIPreview.boards(to, router, ai) }
    func stop() { task?.cancel(); AIPreview.clear() }
}

/// Both widgets on a wallpaper: their numbers move, one becomes a strip, and
/// the other warns about an app that is stuck.
@MainActor final class FilmPins: ObservableObject {
    @Published var stuck = false
    let processes = PinLook(), network = PinLook()
    private var step = 0
    /// New numbers, as after every reading.
    func read(_ s: PulseServices, _ router: PulseRouter) {
        step += 1; let t = Double(step); func w(_ k: Double, _ by: Double) -> Double { 1 + by * (sin(t * k) + 0.5 * sin(t * k * 2.3 + 1)) }
        if stuck { TopSamples.apply("stuck", router, s) } else {
            TopSamples.apply("now", router, s)
            s.processes.preview(TopSamples.snapshot(TopSamples.apps.enumerated().map { i, a in var a = a; a.cpu = (a.cpu * w(0.9 + Double(i) * 0.37, 0.09)).rounded(); return a }))
        }
        let rows = PinPreview.rows.enumerated().map { i, r in var r = r; r.down = UInt64(Double(r.down) * w(0.8 + Double(i) * 0.41, 0.16)); r.up = UInt64(Double(r.up) * w(1.1 + Double(i) * 0.29, 0.12)); return r }
        let now = Date(), past = (0...40).map { i in let x = Double(i) * 1.5 + t * 1.5; return NetPinModel.Moment(at: now.addingTimeInterval(Double(i - 40) * 1.5), down: 1_500_000 + 420_000 * sin(x / 7) + 260_000 * sin(x / 2.9), up: 380_000 + 70_000 * sin(x / 4.1 + 1)) }
        s.pins.network.preview(NetPinFacts(rows: rows, down: rows.reduce(0) { $0 + $1.down }, up: rows.reduce(0) { $0 + $1.up }), past: past, failed: false)
    }
}
struct FilmPinView: View {
    @ObservedObject var m: FilmPins
    let day: FilmDay, top: TopModel, net: NetPinModel, size: CGSize
    static let low = 348.0
    var body: some View {
        ZStack(alignment: .topTrailing) {
            FilmDayView(m: day, menu: AnyView(EmptyView()), size: size)
            card(PinView(kind: .processes, look: m.processes, top: top, network: net, acts: PinActs())).padding(.top, 48)
            card(PinView(kind: .network, look: m.network, top: top, network: net, acts: PinActs(turn: { m.network.strip.toggle() }))).padding(.top, Self.low)
        }.frame(width: size.width, height: size.height, alignment: .topTrailing).environment(\.colorScheme, .dark)
    }
    private func card(_ v: PinView) -> some View { v.fixedSize().compositingGroup().shadow(color: .black.opacity(0.42), radius: 17, y: 11).padding(.trailing, 24) }
}

@MainActor final class FilmDay: ObservableObject {
    @Published var hour = 9.0
    @Published var alert = false
    @Published var open = false
    @Published var ring = 0
    var label = "Sec"
    var dot = CGPoint(x: 962, y: 15)
    /// Where the middle of the menu hangs.
    var at: CGFloat { max(HomeMenu.width / 2 + 14, min(dot.x, far)) }
    var far = CGFloat.infinity
    func run(to: Double, _ time: Double, _ f: FilmSet) async {
        let from = hour, t = f.now
        while f.now - t < time { let u = (f.now - t) / time; hour = from + (to - from) * u * u * (3 - 2 * u); await f.wait(1 / 60) }
        hour = to
    }
    var clock: String { let m = Int(hour * 60); return "\((m / 60 + 11) % 12 + 1):\(String(format: "%02d", m % 60)) \(m < 720 ? "AM" : "PM")" }
}

/// The right side of a Mac's screen: a wallpaper, a menu bar, and one dot.
struct FilmDayView: View {
    @ObservedObject var m: FilmDay
    let menu: AnyView, size: CGSize
    private var phone: Bool { size.width < 600 }

    var body: some View {
        ZStack(alignment: .topLeading) {
            sky(0x0a2733, 0x0f4552, 0x1f7f7c); sky(0x081d42, 0x12407c, 0x2b72b0).opacity(over(9, 13)); sky(0x0c0920, 0x241a4a, 0x643f80).opacity(over(14.5, 19))
            HaloWave().frame(width: 1500, height: 560).offset(x: phone ? -560 : -130, y: size.height - 520).opacity(0.7).blendMode(.plusLighter)
            bar
            if m.open {
                menu.clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous)).overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.16), lineWidth: 0.75) }
                    .shadow(color: .black.opacity(0.45), radius: 26, y: 14).fixedSize().offset(x: m.at - HomeMenu.width / 2, y: 38).transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
            }
        }.frame(width: size.width, height: size.height, alignment: .topLeading).clipped().onAppear { m.far = size.width - HomeMenu.width / 2 - 14 }.environment(\.colorScheme, .dark)
    }
    private func over(_ a: Double, _ b: Double) -> Double { let u = min(1, max(0, (m.hour - a) / (b - a))); return u * u * (3 - 2 * u) }
    private func sky(_ top: Int, _ mid: Int, _ low: Int) -> some View {
        func c(_ v: Int) -> Color { Color(red: Double(v >> 16) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255) }
        return ZStack { LinearGradient(stops: [.init(color: c(top), location: 0), .init(color: c(mid), location: 0.62), .init(color: c(low), location: 1)], startPoint: .topTrailing, endPoint: .bottomLeading); RadialGradient(colors: [c(low).opacity(0.55), .clear], center: UnitPoint(x: 0.18, y: 1.02), startRadius: 0, endRadius: 820) }
    }
    private var bar: some View {
        HStack(spacing: 17) {
            Spacer()
            Button { withAnimation(.easeOut(duration: 0.16)) { m.open.toggle() } } label: {
                HStack(spacing: 4) {
                    Circle().fill(m.alert ? Color(red: 0.95, green: 0.65, blue: 0.10) : Color(red: 0.30, green: 0.72, blue: 0.40)).frame(width: m.alert ? 9 : 8, height: m.alert ? 9 : 8)
                        .background { FilmRing(count: m.ring) }
                    if m.alert { Text(m.label).font(.system(size: 11, weight: .medium)) }
                }.padding(.horizontal, 7).frame(height: 24).background(RoundedRectangle(cornerRadius: 6).fill(.white.opacity(m.open ? 0.22 : 0)))
            }.buttonStyle(.plain).background { GeometryReader { g in Color.clear.onChange(of: g.frame(in: .global), initial: true) { _, r in m.dot = CGPoint(x: r.midX, y: r.midY) } } }
            Image(systemName: "battery.75percent").font(.system(size: 15)); Image(systemName: "wifi").font(.system(size: 13, weight: .semibold)); Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .semibold)); Image(systemName: "switch.2").font(.system(size: 13, weight: .medium))
            HStack(spacing: 8) { if !phone { Text("Thu Dec 24") }; Text(m.clock).frame(width: 62, alignment: .trailing) }.monospacedDigit().font(.system(size: 13, weight: .medium))
        }.foregroundStyle(.white).padding(.trailing, 16).frame(width: size.width, height: 30).background(.black.opacity(0.18))
    }
}
/// One soft ring when the dot changes, so the eye finds it.
private struct FilmRing: View {
    let count: Int; @State private var out = false
    var body: some View {
        Circle().stroke(Color(red: 0.95, green: 0.65, blue: 0.10), lineWidth: 1.5).frame(width: 9, height: 9).scaleEffect(out ? 5 : 1).opacity(count == 0 || out ? 0 : 0.9)
            .onChange(of: count) { out = false; withAnimation(.easeOut(duration: 1.3)) { out = true } }
    }
}
#endif
