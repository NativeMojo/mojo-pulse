import AIModel
import AppKit
import Foundation
import SwiftUI
import Testing
@testable import MojoPulse

@Suite struct PinPlaceTests {
    private let screen = CGRect(x: 0, y: 60, width: 1440, height: 800), size = CGSize(width: 282, height: 248)

    @Test func staysWhereItWasPut() {
        for f in [CGRect(x: 30, y: 500, width: 282, height: 248), CGRect(x: 1100, y: 90, width: 282, height: 248)] { #expect(PinSpot(f, on: screen, screen: "a").frame(size, on: screen) == f) }
    }
    @Test func growsAwayFromTheNearestEdge() {
        let top = PinSpot(CGRect(x: 1100, y: 580, width: 282, height: 248), on: screen, screen: "a").frame(CGSize(width: 340, height: 300), on: screen)
        #expect(top.maxY == 828); #expect(top.maxX == 1382)
        let low = PinSpot(CGRect(x: 30, y: 70, width: 282, height: 248), on: screen, screen: "a").frame(CGSize(width: 340, height: 300), on: screen); #expect(low.minY == 70); #expect(low.minX == 30)
    }
    @MainActor @Test func theSecondOneGoesBelowTheFirst() {
        #expect(PinCenter.firstSpot(beside: nil) == PinSpot())
        let below = PinCenter.firstSpot(beside: (PinSpot(), 248)); #expect(!below.frame(size, on: screen).intersects(PinSpot().frame(size, on: screen))); #expect(below.x == PinSpot().x)
        #expect(PinCenter.firstSpot(beside: (PinSpot(right: false, x: 30, y: 30), 248)) == PinSpot()); #expect(PinCenter.firstSpot(beside: (PinSpot(x: 24, y: 600), 248)) == PinSpot())
    }
    @Test func isNeverOffTheScreen() {
        for s in [PinSpot(x: 5000, y: 5000), PinSpot(right: false, bottom: true, x: -900, y: -900)] { #expect(screen.contains(s.frame(size, on: screen))) }
        let small = CGRect(x: 0, y: 0, width: 800, height: 500); #expect(small.contains(PinSpot(right: true, x: 700, y: 400).frame(size, on: small)))
    }
}

@Suite struct NetPinTests {
    private let wifi = NetWay(kind: .direct, name: "Wi-Fi"), lan = NetWay(kind: .local, name: "Local")
    private func use(_ a: String, _ down: UInt64, _ up: UInt64, to r: String = "1.1.1.1", way: NetWay? = nil) -> NetUse { NetUse(app: a, remote: r, way: way ?? wifi, bytes: Bytes(rx: down, tx: up)) }
    private func make(_ now: [NetUse], recent: [NetUse] = [], before: [String] = [], odd: String? = nil, offline: NetPinFacts.Trouble? = nil) -> NetPinFacts {
        NetPinFacts.make(now: now, recent: recent, before: before, name: { $0 }, odd: { a in a == odd ? NetEvent(kind: .newServer, app: a, place: "x", remote: "9.9.9.9", at: Date(), bytes: 5, unknown: true) : nil },
                         place: { ip in var p = NetPlace(name: ip); if ip == "9.9.9.9" { p.city = "Riga"; p.country = "Latvia" }; p.local = ip == "192.168.1.9"; return p }, offline: offline)
    }

    @Test func theBusiestFiveAndTheTotals() {
        let f = make((1...7).map { use("a\($0)", UInt64($0) * 100_000, 1000) } + [use("a7", 50_000, 0, to: "2.2.2.2"), use("nas", 9_000_000, 0, way: lan), use("nas2", 9_000_000, 0, to: "192.168.1.9")])
        #expect(f.rows.map(\.id) == ["a7", "a6", "a5", "a4", "a3"]); #expect(f.rows[0].down == 750_000); #expect(f.down == 2_850_000); #expect(f.up == 7000); #expect(f.trouble == nil)
    }
    @Test func rowsStayUntilTheDifferenceIsClear() {
        #expect(make([use("a", 100_000, 0), use("b", 108_000, 0)], before: ["a", "b"]).rows.map(\.id) == ["a", "b"])
        #expect(make([use("a", 100_000, 0), use("b", 300_000, 0)], before: ["a", "b"]).rows.map(\.id) == ["b", "a"])
        #expect(make([use("a", 100_000, 0)], recent: [use("a", 1, 1), use("b", 1, 1)], before: ["b", "a"]).rows.map(\.id) == ["a", "b"])
    }
    @Test func warnsOnlyWhileItIsSending() {
        let f = make([use("Zoom", 900_000, 0), use("PDF Tools", 0, 240_000, to: "9.9.9.9")], odd: "PDF Tools")
        #expect(f.trouble == .odd(app: "PDF Tools", name: "PDF Tools", rate: 240_000, place: "Riga, Latvia")); #expect(f.rows.first?.odd == true); #expect(f.rows.first?.id == "PDF Tools")
        #expect(make([use("Zoom", 900_000, 0)], recent: [use("PDF Tools", 1, 1)], odd: "PDF Tools").trouble == nil)
        #expect(make([use("PDF Tools", 0, 240_000, to: "9.9.9.9")], odd: "PDF Tools", offline: .offline(since: nil, link: "x")).stopped)
    }
}

@MainActor @Suite struct PinWindowTests {
    private func press(_ p: NSPanel, _ t: NSEvent.EventType, _ at: NSPoint, _ flags: NSEvent.ModifierFlags = []) -> NSEvent { NSEvent.mouseEvent(with: t, location: at, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: p.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)! }

    @Test func dragsFromAnywhereAndAClickIsNotADrag() {
        let p = PinPanel(title: "x"); var dropped = 0; p.dropped = { dropped += 1 }; p.setFrame(NSRect(x: -20_000, y: -20_000, width: 282, height: 248), display: false)
        p.sendEvent(press(p, .leftMouseDown, NSPoint(x: 100, y: 100))); p.sendEvent(press(p, .leftMouseDragged, NSPoint(x: 102, y: 101))); #expect(!p.isDragging); p.sendEvent(press(p, .leftMouseUp, NSPoint(x: 102, y: 101)))
        #expect(p.frame.minX == -20_000); #expect(dropped == 0)
        p.sendEvent(press(p, .leftMouseDown, NSPoint(x: 100, y: 100))); p.sendEvent(press(p, .leftMouseDragged, NSPoint(x: 160, y: 70))); #expect(p.isDragging); #expect(p.frame.origin == NSPoint(x: -19_940, y: -20_030))
        p.sendEvent(press(p, .leftMouseUp, NSPoint(x: 100, y: 100))); #expect(!p.isDragging); #expect(dropped == 1)
    }
    @Test func neverTakesTheKeyboard() { let p = PinPanel(title: "x"); #expect(!p.canBecomeKey); #expect(!p.canBecomeMain); #expect(p.level == .floating); #expect(!p.styleMask.contains(.titled)); #expect(p.styleMask.contains(.nonactivatingPanel)); #expect(!p.hidesOnDeactivate) }
    @Test func overFullScreenIsAChoice() {
        #expect(PinWindow.behavior(PinState()).contains([.canJoinAllSpaces, .fullScreenAuxiliary])); #expect(!PinWindow.behavior(PinState(overFullScreen: false)).contains(.fullScreenAuxiliary))
    }
    @Test func optionsSayWhatIsOn() {
        var did: [PinWindow.Option] = []; let m = PinWindow.options(PinState(on: true, strip: true, seeThrough: true)) { did.append($0) }
        #expect(m.items.map(\.title) == ["Card", "Strip", "", "See-through when I am not using it", "Also over full-screen apps", "", "Open in Pulse", "Unpin"])
        #expect(m.items.filter { $0.state == .on }.map(\.title) == ["Strip", "See-through when I am not using it", "Also over full-screen apps"])
        for i in m.items.indices where !m.items[i].isSeparatorItem { m.performActionForItem(at: i) }; #expect(did == PinWindow.Option.allCases)
    }
    @Test func whatIsPinnedIsRemembered() throws {
        let name = "pin-tests-\(UUID())", d = UserDefaults(suiteName: name)!; defer { d.removePersistentDomain(forName: name) }
        let s = Settings(defaults: d), processes = ProcessCollector(settings: s), net = NetMonitor(reader: nil, store: nil, settings: s, defaults: nil), system = SystemCollector(), wifi = WiFiCollector()
        let engine = DetectorEngine(detectors: [], multiDetectors: [], feedback: InMemoryFeedbackStore(), persistence: nil, memory: AlertMemory(database: nil, defaults: nil)), top = TopModel(processes: processes, system: system, engine: engine, net: net, defaults: nil)
        let sentinel = NetworkSentinel(settings: s, wifi: wifi, system: system, reachability: ReachabilityMonitor(database: nil), database: nil)
        func center() -> PinCenter { PinCenter(processes: processes, net: net, speed: SpeedTestEngine(database: nil, wifi: wifi), network: NetPinModel(net: net, wifi: wifi, info: NetworkInfo(), sentinel: sentinel, engine: engine, top: top), top: top, defaults: d) }
        let a = center(); #expect(!a.isOn(.processes)); a.turn(.processes); a.perform(.strip, .processes); a.set(.processes) { $0.spot = PinSpot(screen: "s", x: 5, y: 6) }
        let b = center(); #expect(b.isOn(.processes)); #expect(!b.isOn(.network)); #expect(b.states[.processes]?.strip == true); #expect(b.states[.processes]?.spot == PinSpot(screen: "s", x: 5, y: 6))
        // The menu gets out of the way of a new widget, and stays when one goes.
        var closed = 0; let row = PinMenuRow(pins: b, close: { closed += 1 }); row.press(.network); #expect(b.isOn(.network)); #expect(closed == 1); row.press(.network); #expect(!b.isOn(.network)); #expect(closed == 1)
        b.perform(.unpin, .processes); #expect(!center().isOn(.processes)); #expect(center().states[.processes]?.spot != nil)
    }
}
