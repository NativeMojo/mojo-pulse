#if DEBUG
import Foundation

/// Invented apps for drawings and tests. The paths lead nowhere, so each shows its first letter.
@MainActor enum AppSamples {
    /// The same afternoon as in the design, whatever the time is now.
    static let now = Calendar.current.date(bySettingHour: 14, minute: 30, second: 0, of: Date())!
    private static func ago(_ days: Double, _ h: Int? = nil, _ m: Int = 0) -> Date {
        let d = now.addingTimeInterval(-days * 86400); return h.map { Calendar.current.date(bySettingHour: $0, minute: m, second: 0, of: d)! } ?? d
    }
    static func company(_ n: String) -> AppMaker { AppMaker(kind: .developer, name: n, team: "T-\(n)") }

    static func app(_ name: String, _ v: [AppVersion], since: Date? = nil, fine: [String] = []) -> AppRecord { AppRecord(id: "sample.\(name)", name: name, path: "/samples/\(name).app", bundle: "sample.\(name)", since: since, versions: v, stamp: "1", fine: fine) }
    static func version(_ v: String, _ at: Date, _ m: AppMaker, _ can: [AppAbility] = [], hidden: [HiddenFile] = [], read: Bool = true, fake: String? = nil) -> AppVersion { AppVersion(version: v, build: v, at: at, maker: m, can: can, own: can, hidden: hidden, read: read, fake: fake) }

    static func nimbus(_ fine: Bool = false) -> AppRecord {
        let m = company("Nimbus Labs, Inc.")
        return app("Nimbus", [version("3.8", ago(87), m, []), version("3.9", ago(54), m, []), version("4.0", ago(30), m, []), version("4.1", ago(0, 9, 12), m, [.serial, .counts], hidden: [HiddenFile(name: "core.bin", size: 248_000)])], fine: fine ? ["hidden|4.1|4.1"] : [])
    }
    static func note(_ fine: Bool = false) -> AppRecord {
        let was = company("Brightside Software, Inc.")
        return app("Quick Note", [version("3.0", ago(167), was, [.screen]), version("3.1", ago(69), was, [.screen]), version("3.2", ago(0, 9, 12), company("Dana Miller"), [.screen])], fine: fine ? ["maker|T-Dana Miller"] : [])
    }
    static func buddy(_ fine: Bool = false) -> AppRecord { app("Window Buddy", [version("1.4", ago(0, 14, 5), company("Jonas Berg"), [.keyboard, .screen])], since: ago(0, 14, 5), fine: fine ? ["person"] : []) }

    static func memory(odd: Bool = true, buddy new: Bool? = true, updates: Bool = true, more: Bool = false) -> AppMemory {
        var m = AppMemory(); m.since = ago(120)
        func put(_ r: AppRecord) { m.apps[r.id] = r }
        if odd { put(nimbus()); put(note()) }
        if let new { put(buddy(new)) }
        func line(_ n: String, _ maker: AppMaker, _ can: [AppAbility], _ v: [(String, Double)], last: (inout AppVersion) -> Void = { _ in }) {
            var all = [version("1.0", ago(updates ? 40 : 90), maker, can)] + v.map { version($0.0, updates ? ago($0.1) : ago($0.1 + 30), maker, can) }; last(&all[all.count - 1]); put(app(n, all))
        }
        line("Pages", AppMaker(kind: .store, name: "Apple"), [], [("16.0", 13.5)])
        line("Google Chrome", company("Google LLC"), [.camera, .microphone, .screen], [("158.0", 12.2), ("159.0", 6.1)])
        line("Terminal Pro", company("Maya Lindholm"), [], [("5.2", 10.7)])
        line("Huddle", company("Huddle Software, Inc."), [.camera, .microphone, .screen], [("6.9", 9)]) { $0.can.append(.bluetooth); $0.own.append(.bluetooth) }
        line("Spotify", company("Spotify"), [], [("1.3", 7.4)])
        line("Slack", company("Slack Technologies"), [.camera, .microphone, .screen], [("4.53", 4.8)])
        line("Claude", company("Anthropic PBC"), [.keyboard, .screen], [("1.9", 1.9)])
        line("Postcard", company("Postcard Studio, Inc."), [.keyboard, .screen, .microphone], [("26.1", 0.77)]) { $0.hidden = [HiddenFile(name: "Snow.pack", size: 1_200_000)] }
        if more {
            put(app("Old Tool", [version("0.9", ago(300), AppMaker(kind: .nobody), [])]))
            let names = "Atlas Beacon Canvas Drift Ember Falcon Garden Harbor Inkwell Juniper Kite Lantern Meadow Notely Orbit Paper Quill River Sketch Tally Umbra Vista Willow Yonder Zephyr Birch Cedar Delta Echo Forge Grove Hazel Iris Jade Koala Lumen Maple Nova Opal Pebble Quartz Rook Sage Tango Umber Velvet Wren".split(separator: " ").map(String.init)
            for (n, x) in names.enumerated() { put(app(x, [version("2.\(n % 9)", ago(20 + Double(n)), n % 10 == 3 ? company(["Ada Brook", "Tom Ellery", "Lena Voss", "Piet Hagen", "Rosa Quint"][n / 10]) : company("\(x) Software, Inc."), n % 3 == 0 ? [.camera, .microphone] : n % 5 == 0 ? [.serial] : [])])) }
        }
        return m
    }

    /// Shows a state of App Check. False when it belongs to the view that checks a file.
    static func apply(_ state: String, _ router: PulseRouter, _ s: PulseServices) -> Bool {
        AppClock.fixed = now; AppPage.preview = AppStory.More(apple: true, asked: true, running: true)
        router.apps = AppWhere()
        func one(_ r: AppRecord, _ more: AppStory.More? = nil) { var m = memory(odd: false, buddy: nil, more: true); m.apps[r.id] = r; s.apps.preview(m); router.apps.app = r.id; if let more { AppPage.preview = more } }
        let web = AppStory.More(apple: true, asked: true, host: "windowbuddy.example", agent: "Safari", came: ago(0, 14, 3), running: true)
        switch state {
        case "", "look", "person.list", "nobody.list", "find": s.apps.preview(memory(more: true)); router.kept["apps.show"] = ["look": AppMemory.Show.look, "person.list": .person, "nobody.list": .nobody][state].map(AnyHashable.init); if state == "find" { router.kept["apps.find"] = "zzz" }
        case "few": s.apps.preview(memory())
        case "updates": s.apps.preview(memory(odd: false, more: true)); router.apps.tab = .updates
        case "updates.odd": s.apps.preview(memory(more: true)); router.apps.tab = .updates
        case "updates.one": var m = memory(more: true); m.apps["sample.Quick Note"] = note(true); s.apps.preview(m); router.apps.tab = .updates
        case "updates.fine": var m = memory(more: true); m.apps["sample.Quick Note"] = note(true); m.apps["sample.Nimbus"] = nimbus(true); s.apps.preview(m); router.apps.tab = .updates
        case "updates.many":
            var m = memory(more: true); for k in 0..<30 { let id = "sample.\(["Atlas", "Beacon", "Canvas", "Drift", "Ember", "Falcon", "Garden", "Harbor", "Inkwell", "Juniper"][k % 10])"; if var r = m.apps[id] { r.versions.append(version("3.\(k)", ago(13.8 - Double(k) * 0.45), r.now.maker, r.now.can + (k % 7 == 0 ? [.contacts] : []))); m.apps[id] = r } }
            s.apps.preview(m); router.apps.tab = .updates
        case "updates.none": s.apps.preview(memory(odd: false, updates: false, more: true)); router.apps.tab = .updates
        case "updates.first": var m = memory(odd: false, buddy: nil, more: true); for (k, r) in m.apps { m.apps[k]!.versions = [r.now] }; s.apps.preview(m); router.apps.tab = .updates
        case "reading": s.apps.preview(AppMemory(), .init(done: 21, all: 59, path: "/samples/Pages.app"))
        case "waiting": s.apps.preview(AppMemory())
        case "failed": s.apps.preview(AppMemory(), failed: true)
        case "hidden": one(nimbus())
        case "maker": one(note())
        case "maker.none": var r = note(); r.versions[2].maker = AppMaker(kind: .nobody); one(r)
        case "person": one(buddy(), web)
        case "person.fine": one(buddy(true), web)
        case "one": s.apps.preview(memory(odd: false)); router.apps.app = "sample.Huddle"
        case "one.file": s.apps.preview(memory(odd: false)); router.apps.app = "sample.Postcard"
        case "fine": one(nimbus(true))
        case "fine.maker": one(note(true))
        case "known": one(app("Terminal Pro", [version("5.1", ago(60), company("Maya Lindholm")), version("5.2", ago(20), company("Maya Lindholm"))]))
        case "fake": one(app("ChatGPT", [version("1.0", ago(1), AppMaker(kind: .nobody), [.keyboard, .screen, .camera], fake: "ChatGPT")], since: ago(1)), AppStory.More(apple: false, asked: true, host: "chat-gpt-mac.example", agent: "Safari", came: ago(1), running: true))
        case "nobody": one(app("Old Tool", [version("0.9", ago(300), AppMaker(kind: .nobody), [.hardware])]), AppStory.More(asked: true))
        case "closed": one(app("Photo Helper", [version("2.0", ago(50), company("Clearview Studio, Inc."), read: false)]))
        case "plain": one(app("Slack", [version("4.52", ago(40), company("Slack Technologies"), [.keyboard, .camera, .microphone, .screen, .hardware, .testMac, .bluetooth, .contacts]), version("4.53", ago(18), company("Slack Technologies"), [.keyboard, .camera, .microphone, .screen, .hardware, .testMac, .bluetooth, .contacts], hidden: [])]))
        case "apple": one(app("Pages", [version("16.0", ago(40), AppMaker(kind: .store, name: "Apple"), [.camera, .photos])]))
        case "store": one(app("Clocker", [version("26.2", ago(40), AppMaker(kind: .store, team: "T"), [.calendar])]))
        case "gone": s.apps.preview(memory()); router.apps.app = "sample.Nothing"
        default: AppClock.fixed = nil; return false
        }
        return true
    }
    /// The three alerts, as the detector makes them.
    static var incidents: [Incident] {
        [AppFinding(kind: .maker, id: "sample.Quick Note", name: "Quick Note", path: "/samples/Quick Note.app", version: note().now, change: note().changes.last, at: ago(0, 9, 12)),
         AppFinding(kind: .hidden, id: "sample.Nimbus", name: "Nimbus", path: "/samples/Nimbus.app", version: nimbus().now, change: nimbus().changes.last, at: ago(0, 9, 12)),
         AppFinding(kind: .person, id: "sample.Window Buddy", name: "Window Buddy", path: "/samples/Window Buddy.app", version: buddy().now, change: nil, at: ago(0, 14, 5))].map(AppDetector.incident)
    }
}
#endif
