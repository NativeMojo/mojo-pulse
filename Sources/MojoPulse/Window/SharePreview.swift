#if DEBUG
import Foundation

/// Made-up states of "Learn from other Macs", as drawn on the boards.
@MainActor enum SharePreviews {
    /// Never talks to anyone and keeps nothing.
    static func sharing(_ memory: AlertMemory, _ database: Database?) -> OtherMacs {
        struct Nowhere: Error {}
        struct NoKeys: ShareKeys { func read() -> String? { nil }; func write(_ key: String) {}; func delete() {} }
        return OtherMacs(memory: memory, records: { since in try (database?.fetchRecentIncidents(limit: AlertMemory.limit) ?? []).filter { $0.startedAt >= since } },
                         client: ShareClient(send: { _ in throw Nowhere() }), keys: NoKeys(), defaults: nil)
    }

    static let chrome = "EQHXZ8M8AV:com.google.Chrome", docker = "9BNSXJN65R:com.docker.docker", photos = "apple:com.apple.mediaanalysisd"
    static let photosPath = "/System/Library/PrivateFrameworks/MediaAnalysis.framework/Versions/A/mediaanalysisd"
    static let facts = [ShareFact(kind: .busy, software: chrome, often: .many), ShareFact(kind: .memory, software: "BQR82RBBHL:com.tinyspeck.slackmacgap", often: .few),
                        ShareFact(kind: .busy, software: photos, often: .few), ShareFact(kind: .crash, software: "BJ4HAAB9B3:us.zoom.xos", often: .once),
                        ShareFact(kind: .dismissed, about: .internet, often: .few), ShareFact(kind: .allowed, about: .openPort, often: .once)]

    static func on(_ change: (inout OtherMacs.Saved) -> Void = { _ in }) -> OtherMacs.Saved {
        var x = OtherMacs.Saved(on: true, asked: true, id: "b77de7b9-d5dc-489c-8e9a-1fa837c3cb9a", sent: .init(week: ShareCount.week(Date()), at: Date(), facts: facts), next: Date().addingTimeInterval(7.4 * 86400))
        x.news = ShareNews(macs: 60, apps: PublicApps.bundled.apps, common: [.init(kind: "busy", software: photos, seen_on: 20), .init(kind: "busy", software: chrome, seen_on: 20), .init(kind: "memory", software: docker, seen_on: 20)])
        change(&x)
        return x
    }

    /// `share.<state>` for the settings, `list.<state>` for the page behind them.
    static func settings(_ state: String, _ router: PulseRouter, _ s: PulseServices) {
        let deleted = Calendar.current.date(byAdding: .day, value: -1, to: Date())!, late = Calendar.current.date(byAdding: .day, value: -9, to: Date())!
        // This Mac's own list, as the user would see it.
        if state == "list.real" { s.sharing.preview(.init()); SharePage.preview = nil; router.sharing = true; return }
        func show(_ x: OtherMacs.Saved, working: Bool = false) { s.sharing.preview(x, working: working) }
        var list = ShareList(facts: facts, kept: .init(apps: 23, files: 9, names: 4, addresses: 17), week: ShareCount.week(Date()))
        AlertPreviews.alerts("nothing", router, s)
        show(.init()); SharePage.preview = nil
        switch state {
        case "share.on": show(on())
        case "share.ask": router.question = .start
        case "share.stop": show(on()); router.question = .stop
        case "share.joining": show(on { $0.sent = nil }, working: true)
        case "share.unreachable": show(on { $0.sent = nil; $0.trouble = .unreachable })
        case "share.full": show(on { $0.sent = nil; $0.trouble = .full })
        case "share.nothing": show(on { $0.sent = nil; $0.trouble = .nothing })
        case "share.late": show(on { $0.trouble = .failed; $0.sent = .init(week: "", at: late, facts: facts) })
        case "share.refused": show(on { $0.refused = true })
        case "share.deleting": show(.init(leaving: true), working: true)
        case "share.notdeleted": show(.init(leaving: true, trouble: .unreachable))
        case "share.deleted": show(.init(asked: true, deletedOn: deleted))
        case "list.off": SharePage.preview = (list, false)
        case "list.on": known(s); show(on()); s.sharing.preview(on(), ids: ids); SharePage.preview = (list, false)
        case "list.early": show(on { $0.news = ShareNews(macs: nil, apps: PublicApps.bundled.apps, common: []) }); SharePage.preview = (list, false)
        case "list.wait": SharePage.preview = (nil, false)
        case "list.none": list.facts = []; show(on { $0.sent = nil; $0.trouble = .nothing }); SharePage.preview = (list, false)
        case "list.fail": show(on()); SharePage.preview = (nil, true)
        default: break
        }
        if state.hasPrefix("list.") { router.sharing = true }
    }

    static let ids = ["/Applications/Google Chrome.app": chrome, "/Applications/Docker.app": docker, photosPath: photos]

    /// What this Mac did itself with the two apps many Macs know.
    private static func known(_ s: PulseServices) {
        var rows = (1...6).map { AlertPreviews.record("cpu.runaway", ["name": "Google Chrome", "quiet": "usual"], days: $0, minutes: 4, "cpu:runaway:Google Chrome") }
        rows += photosQuiet
        s.engine.memory.preview(rows)
    }
    static var photosQuiet: [IncidentRecord] {
        (1...3).map { AlertPreviews.record("cpu.sustained.watch", ["topProcess": "mediaanalysisd (310%)", "topCPU": "mediaanalysisd", "topCPUPath": photosPath, "parts": "cpu", "quiet": "others", "others": "20"], days: $0, minutes: 14, "load") }
    }
}
#endif
