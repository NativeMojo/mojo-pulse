#if DEBUG
import AppKit
import SwiftUI

/// The welcome window in every state of the design's boards, for comparing by eye.
@MainActor enum WelcomePreviews {
    private final class Nobody: WelcomeHost {
        let state: WelcomeState
        init(_ s: WelcomeState) { state = s }
        func read() async -> WelcomeState { state }
        func set(_ t: WelcomeThing, _ on: Bool) {}
        func decline(_ t: WelcomeThing) {}
        func askMacOS() async {}
    }

    /// `first`, `where`, `learn`, `ask`, `done`, `blocked`, `disk`, `old`; and those
    /// the boards don't have: `chosen`, `all`, `none`, `checking`, `review`, `mojo`, `full`, `nologin`.
    static func model(_ name: String) -> WelcomeModel? {
        let easy: Set<WelcomeThing> = [.login, .updates, .notices], all = Set(WelcomeThing.allCases)
        var s = WelcomeState(), page = WelcomeModel.Page.choose, isNew = true, wanted: Set<WelcomeThing> = [], chosen: Set<WelcomeThing>?
        func on(_ t: Set<WelcomeThing>) {
            s.login = t.contains(.login) ? .on : .off; s.updates = t.contains(.updates); s.permission = t.contains(.notices) ? .allowed : .notAsked
            s.looksUp = t.contains(.places); s.watches = s.looksUp; s.sharing = t.contains(.macs); s.macs = s.sharing ? .settingUp : .off
        }
        switch name {
        case "first": break
        case "chosen": chosen = all
        case "where": page = .explain(.places)
        case "learn": page = .explain(.macs)
        case "ask": page = .asking; on([.login, .updates]); wanted = easy
        case "askall": page = .asking; on([.login, .updates, .places, .macs]); wanted = all
        case "done", "checking", "review", "serious": page = .result; on(easy); wanted = easy
        case "all": page = .result; on(all); wanted = all
        case "none": page = .result
        case "blocked", "full":
            page = .result; on(name == "full" ? all : [.updates, .macs]); s.login = .heldBack; s.permission = .blocked; s.macs = name == "full" ? .full : .unreachable; s.offline = true; wanted = all
        case "mojo": page = .result; on(all); s.macs = .unreachable; wanted = all
        case "disk": page = .disk
        case "old": isNew = false; on([.login, .notices])
        case "oldall": isNew = false
        default: return nil
        }
        let m = WelcomeModel(host: Nobody(s), log: WelcomeLog(isNew: isNew), defaults: nil, onDisk: page == .disk, state: s)
        m.preview(page, chosen: chosen, wanted: wanted)
        return m
    }

    static func draw(_ name: String, _ router: PulseRouter, _ s: PulseServices, _ look: NSAppearance.Name, to file: String) async -> Bool {
        guard let m = model(name) else { return false }
        // A made-up Mac: what the first check found.
        _ = HomeSamples.show(name == "checking" ? "checking" : name == "review" ? "" : name == "serious" ? "serious" : "clear", router, s)
        defer { HomeSamples.reading = nil }
        let host = NSHostingView(rootView: WelcomeView(s: s, model: m, close: {}, look: {})); host.sizingOptions = []
        let window = FilmWindow(contentRect: NSRect(origin: NSPoint(x: -30000, y: -30000), size: WelcomeView.size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host; window.appearance = NSAppearance(named: look); window.hideAway()
        try? await Task.sleep(for: .seconds(1)); host.layoutSubtreeIfNeeded(); host.display()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return false }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
        window.close()
        return true
    }
}
#endif
