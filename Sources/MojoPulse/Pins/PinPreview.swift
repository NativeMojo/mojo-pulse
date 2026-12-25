#if DEBUG
import AppKit
import SwiftUI

/// Draws one widget in one state: `pin:processes`, `pin:network.over`,
/// `pin:processes.strip`, `pin:network.odd` and so on.
@MainActor enum PinPreview {
    private static func row(_ n: String, _ down: UInt64, _ up: UInt64, _ slot: Int, odd: Bool = false) -> NetPinFacts.Row { .init(id: "/Sample/\(n).app", name: n, slot: slot, down: down * 1000, up: up * 1000, odd: odd) }
    static let rows = [row("Zoom", 1100, 310, 0), row("Google Chrome", 480, 22, 1), row("Slack", 96, 12, 3), row("Claude", 84, 61, 2), row("iCloud", 40, 7, 5)]
    static var past: [NetPinModel.Moment] {
        let now = Date(), down = [55, 70, 62, 85, 90, 82, 80, 92, 78, 70, 84, 72, 74, 90, 80, 88, 92, 76, 66, 40, 44, 36], up = [22, 26, 22, 30, 34, 28, 24, 30, 32, 26, 24, 28, 30, 26, 22, 30, 24, 28, 30, 34, 30, 38]
        return down.indices.map { .init(at: now.addingTimeInterval(Double($0 - down.count + 1) * 60 / Double(down.count - 1)), down: Double(down[$0]) * 20_000, up: Double(up[$0]) * 14_000) }
    }

    static func network(_ words: [Substring]) -> NetPinFacts? {
        var f = NetPinFacts(rows: rows, down: 1_800_000, up: 412_000)
        if words.contains("wait") || words.contains("fail") { return nil }
        if words.contains("odd") { f.rows = [row("PDF Tools", 0, 240, 6, odd: true)] + rows.dropLast(); f.trouble = .odd(app: "/Sample/PDF Tools.app", name: "PDF Tools", rate: 240_000, place: "Riga, Latvia") }
        if words.contains("offline") { f.rows = []; f.trouble = .offline(since: Calendar.current.date(bySettingHour: 9, minute: 12, second: 0, of: Date()), link: "Your Wi-Fi is on.") }
        if words.contains("quiet") { f.rows = [row("Slack", 0, 1, 3), row("Claude", 0, 0, 2)]; f.down = 400; f.up = 1200 }
        return f
    }

    static func view(_ state: String, _ s: PulseServices, _ router: PulseRouter) -> PinView {
        let words = state.split(separator: "."), kind: PinKind = words.first == "network" ? .network : .processes
        if kind == .processes { TopSamples.apply(words.contains("stuck") ? "stuck" : words.contains("wait") ? "wait" : words.contains("fail") ? "fail" : "now", router, s) } else { s.pins.network.preview(network(words), past: past, failed: words.contains("fail")) }
        return PinView(kind: kind, look: PinLook(strip: words.contains("strip"), over: words.contains("over")), top: s.top, network: s.pins.network, acts: PinActs())
    }

    static func draw(_ state: String, _ s: PulseServices, _ router: PulseRouter, _ look: NSAppearance.Name, to file: String) async {
        let wall = look == .darkAqua ? [PK.hex(0x1d3350), PK.hex(0x2b2550)] : [PK.hex(0xcfe3f2), PK.hex(0xddd8f0)]
        let host = NSHostingView(rootView: view(state, s, router).fixedSize().compositingGroup().shadow(color: .black.opacity(look == .darkAqua ? 0.5 : 0.25), radius: 16, y: 12).padding(26).background(LinearGradient(colors: wall, startPoint: .topLeading, endPoint: .bottomTrailing)))
        let window = FilmWindow(contentRect: NSRect(origin: NSPoint(x: -30000, y: -30000), size: host.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: look); window.contentView = host; window.hideAway()
        try? await Task.sleep(for: .milliseconds(350)); host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep); try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file)); window.orderOut(nil)
    }

    /// Puts both widgets on the real screen for a few seconds, with this Mac's
    /// own numbers, clicks and drags them, and says what happened.
    static func live(_ s: PulseServices, folder: String) async {
        func say(_ t: String) { print("PIN \(t)") }
        func act(_ p: PinPanel, _ t: NSEvent.EventType, _ at: NSPoint) { if let e = NSEvent.mouseEvent(with: t, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: p.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1) { p.sendEvent(e) } }
        func draw(_ k: PinKind, _ n: String) { if let v = s.pins.window(k)?.shown.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) { v.cacheDisplay(in: v.bounds, to: r); try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/live-\(n).png")) } }
        var opened: [String] = []; s.pins.openPage = { p, set in let r = PulseRouter(); set(r); opened.append("\(p.rawValue) \(r.top.app ?? r.net.app ?? r.inspect.map { "\($0)".prefix(40).description } ?? "-")") }
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        s.pins.start(); s.pins.turn(.processes); try? await Task.sleep(for: .seconds(1)); s.pins.turn(.network); try? await Task.sleep(for: .seconds(9))
        guard let a = s.pins.window(.processes), let b = s.pins.window(.network), let free = NSScreen.screens.first?.visibleFrame else { say("no windows"); return }
        for (k, w) in [(PinKind.processes, a), (.network, b)] { say("\(k.rawValue): frame \(w.shown.frame) inside \(free.contains(w.shown.frame)) seen \(w.isSeen) space \(w.shown.isOnActiveSpace)") ; draw(k, k.rawValue) }
        say("apart \(!a.shown.frame.intersects(b.shown.frame)), reads processes \(s.processes.pinned), rows \(s.top.facts?.busiest.count ?? 0), network rows \(s.pins.network.facts?.rows.count ?? 0), moments \(s.pins.network.past.count)")
        say("the app in front stays \(front == NSWorkspace.shared.frontmostApplication?.processIdentifier), Pulse is active \(NSApp.isActive)")
        // A click on the first row of each.
        for w in [a, b] { let at = NSPoint(x: 120, y: w === a ? 124 : 122); act(w.shown, .leftMouseDown, at); act(w.shown, .leftMouseUp, at); try? await Task.sleep(for: .milliseconds(400)) }
        say("clicks opened \(opened)")
        let was = a.shown.frame; act(a.shown, .leftMouseDown, NSPoint(x: 120, y: 200)); for d in 1...10 { act(a.shown, .leftMouseDragged, NSPoint(x: 120 - (d == 1 ? 40 : 0), y: 200)); _ = d }; act(a.shown, .leftMouseUp, NSPoint(x: 120, y: 200))
        say("dragged \(was.minX) to \(a.shown.frame.minX), kept \(s.pins.states[.processes]?.spot.map { "\($0.x)" } ?? "-"), opened still \(opened.count)")
        let right = a.shown.frame.maxX; s.pins.set(.processes) { $0.strip = true }; s.pins.set(.network) { $0.strip = true; $0.seeThrough = true }; try? await Task.sleep(for: .seconds(1.2))
        say("strips \(a.shown.frame.size) \(b.shown.frame.size), right edge kept \(abs(a.shown.frame.maxX - right) < 1), see-through \(b.shown.alphaValue)"); draw(.processes, "processes-strip"); draw(.network, "network-strip")
        s.pins.turn(.processes); s.pins.turn(.network); try? await Task.sleep(for: .seconds(0.5)); say("unpinned: windows \(s.pins.window(.processes) == nil && s.pins.window(.network) == nil), reads \(s.processes.pinned) \(s.pins.network.on)")
    }
}
#endif
