import AppKit
import SwiftUI
import Testing
@testable import MojoPulse

/// Clicking into things and coming back out, as signed off on 2026-12-23.
@MainActor @Suite struct GoingBackTests {
    private let chrome = ProcInfo(pid: 501, name: "Google Chrome", path: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", cpuPercent: 12, memoryBytes: 1)

    @Test func everyStepLeadsBackToWhereItStarted() {
        let r = PulseRouter()
        r.go(.alerts); r.kept["alert"] = "b"; r.scroll = 0
        #expect(r.cameFrom == nil)
        r.open(.processes) { $0.processFilter = "chrome" }
        #expect(r.cameFrom?.title == "Alerts"); r.kept["filter"] = "chrome"; r.scroll = 420
        r.open(.processes) { $0.inspect = chrome }
        #expect(r.cameFrom?.title == "Processes"); #expect(r.kept.isEmpty)
        r.open(.appCheck)
        #expect(r.cameFrom?.title == "Google Chrome"); #expect(r.inspect == nil)

        r.back(); #expect(r.page == .processes); #expect(r.inspect == chrome)
        r.back(); #expect(r.page == .processes); #expect(r.inspect == nil); #expect(r.kept["filter"]?.base as? String == "chrome"); #expect(r.returnTo == 420)
        r.back(); #expect(r.page == .alerts); #expect(r.kept["alert"]?.base as? String == "b"); #expect(r.returnTo == nil)
        #expect(r.cameFrom == nil)
        r.back(); #expect(r.page == .alerts)
    }

    @Test func anAICanBeLeftAndFoundAgainAsItWas() {
        let r = PulseRouter()
        r.go(.ai); r.aiTab = .today
        r.open(.ai) { $0.aiFocus = AIFocus(tab: .processes, group: "python"); $0.aiEngine = "claude" }
        #expect(r.cameFrom?.title == "AI activity")
        r.open(.lookup) { $0.lookUp = "8.8.8.8" }
        #expect(r.cameFrom?.title == "Claude"); #expect(r.aiEngine == nil)
        r.back(); #expect(r.page == .ai); #expect(r.aiEngine == "claude"); #expect(r.aiFocus == AIFocus(tab: .processes, group: "python"))
        r.back(); #expect(r.aiEngine == nil); #expect(r.aiTab == .today)
    }

    /// The side menu and the menu bar start fresh. Something inside a page still has that page behind it.
    @Test func theSideMenuStartsFresh() {
        let r = PulseRouter()
        r.go(.security); r.open(.ports); r.go(.battery)
        #expect(r.trail.isEmpty); #expect(r.cameFrom == nil)
        r.go(.processes); r.inspect = chrome
        #expect(r.cameFrom?.title == "Processes")
        r.back(); #expect(r.page == .processes); #expect(r.inspect == nil); #expect(r.cameFrom == nil)
    }

    @Test func namesSayWhichOverview() {
        #expect(PulsePlace(page: .network).title == "Network"); #expect(PulsePlace(page: .security).title == "Security"); #expect(PulsePlace(page: .activity).title == "Network activity")
    }

    /// Pages that sample faster while they are open are told once each way.
    @Test func pagesAreToldWhenTheyAreLeft() {
        let r = PulseRouter(); var log: [String] = []
        r.go(.network); r.onLeave = { log.append("-\($0.rawValue)") }; r.onEnter = { log.append("+\($0.rawValue)") }
        r.open(.ports); r.back(); r.open(.network) { $0.inspect = nil }; r.back()
        #expect(log == ["-network", "+ports", "-ports", "+network"])
    }

    @Test func aLongWalkForgetsOnlyTheOldest() {
        let r = PulseRouter(); r.go(.alerts)
        for i in 0..<40 { r.open(i % 2 == 0 ? .history : .alerts) }
        #expect(r.trail.count == 30)
    }

    /// Only the side menu may start fresh; a page that did would lose the way back.
    /// The films for the website press the side menu themselves, and are not in the released app.
    @Test func pagesNeverStartFresh() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/MojoPulse/Window")
        for f in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) where f.pathExtension == "swift" && !f.lastPathComponent.contains("Preview") && f.lastPathComponent != "FilmScenes.swift" {
            let n = try String(contentsOf: f, encoding: .utf8).components(separatedBy: "router.go(").count - 1
            #expect(n == (f.lastPathComponent == "PulseWindow.swift" ? 1 : 0), "\(f.lastPathComponent)")
        }
    }

    // MARK: On screen

    private struct Rooms: View {
        @ObservedObject var router: PulseRouter
        var body: some View { Group { if router.page == .history { Room() } else { Text("Elsewhere") } }.environmentObject(router).frame(width: 400, height: 300) }
    }
    private struct Room: View {
        @State private var choice = "All"
        var body: some View {
            ScrollView { Button(choice) { choice = "Security" }.frame(height: 2000) }.keepsScroll().kept("filter", $choice)
                .onReceive(NotificationCenter.default.publisher(for: Notification.Name("room.choose"))) { _ in choice = "Security" }
        }
    }
    private func scroller(_ v: NSView) -> NSScrollView? { (v as? NSScrollView) ?? v.subviews.lazy.compactMap { scroller($0) }.first }

    @Test func aPageComesBackAsItWas() async throws {
        let r = PulseRouter(); r.go(.history)
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 400, height: 300), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; let host = NSHostingView(rootView: Rooms(router: r)); window.contentView = host; window.orderFrontRegardless()
        defer { window.close() }
        func settle(_ done: () -> Bool) async throws { for _ in 0..<60 where !done() { try await Task.sleep(for: .milliseconds(50)); host.layoutSubtreeIfNeeded() } }

        try await settle { scroller(host)?.documentView?.frame.height ?? 0 >= 2000 && r.kept["filter"] != nil }
        let s = try #require(scroller(host))
        NotificationCenter.default.post(name: Notification.Name("room.choose"), object: nil)
        s.contentView.scroll(to: NSPoint(x: 0, y: 900)); s.reflectScrolledClipView(s.contentView)
        try await settle { r.scroll == 900 && r.kept["filter"]?.base as? String == "Security" }
        #expect(r.scroll == 900); #expect(r.kept["filter"]?.base as? String == "Security")

        r.open(.lookup); try await settle { scroller(host) == nil }
        #expect(scroller(host) == nil)
        r.back(); try await settle { scroller(host)?.contentView.bounds.minY == 900 }
        #expect(scroller(host)?.contentView.bounds.minY == 900); #expect(r.kept["filter"]?.base as? String == "Security")
    }

    /// Controls start at the left and wrap; none means no gap.
    @Test func controlsStartOnTheLeft() {
        func size(_ n: Int, _ width: CGFloat) -> CGSize {
            let v = NSHostingView(rootView: PKFlow(insets: EdgeInsets(top: 3, leading: 22, bottom: 6, trailing: 22)) { ForEach(0..<n, id: \.self) { _ in Color.red.frame(width: 200, height: 34) } }.frame(width: width))
            return v.fittingSize
        }
        #expect(size(0, 642).height == 0); #expect(size(2, 642).height == 43); #expect(size(3, 642).height == 85)
    }
}
