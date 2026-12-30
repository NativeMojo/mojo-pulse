import AIModel
import AppKit
import Foundation
import SwiftUI
import Testing
@testable import MojoPulse

/// What the widgets and the hourly notes cost on this Mac, in processor time,
/// the programs Pulse starts for it included. Only when asked:
/// PULSE_COST=1 swift test --skip-build --filter PinCostCheck
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["PULSE_COST"] != nil)) @MainActor struct PinCostCheck {
    private static func used() -> Double {
        func t(_ w: Int32) -> Double { var r = rusage(); getrusage(w, &r); return Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1e6 }
        return t(RUSAGE_SELF) + t(RUSAGE_CHILDREN)
    }
    private func ms(_ n: Int, _ body: () async -> Void) async -> Double { let a = Self.used(); for _ in 0..<n { await body() }; return (Self.used() - a) / Double(n) * 1000 }

    @Test func processes() async throws {
        var last = ProcessSnapshot.empty
        let read = await ms(8) { last = await Task.detached { ProcessSampler.sample(top: 8) }.value ?? last }
        let db = try Database.open(at: FileManager.default.temporaryDirectory.appendingPathComponent("cost-\(UUID()).sqlite3")), h = TopHistory(database: db); var i = 0.0
        let keep = await ms(50) { i += 5; var s = last; s.sampledAt = Date().addingTimeInterval(i); h.take(s, memory: 1) }
        var order = TopOrder(), colors = TopColors()
        let facts = await ms(50) { _ = TopFacts.make(last, mac: .init(used: 1 << 35, total: 1 << 36, cores: 18, apps: 12), alerts: [], order: &order, colors: &colors, net: { _ in nil }, now: Date()) }
        print(String(format: "COST processes: a reading %.1f ms, keeping it %.2f ms, the widget's facts %.2f ms. Pinned, every 5 s: %.2f%% of a core. Only for Earlier, every 30 s: %.2f%%", read, keep, facts, (read + keep + facts) / 50, (read + keep) / 300))
        #expect(last.apps.count > 3)
    }

    @Test func network() async throws {
        let store = try NetStoreTests.store(), reader = AIReader(), net = NetMonitor(reader: reader, store: store, settings: Settings(defaults: UserDefaults(suiteName: "cost-\(UUID().uuidString)")!), defaults: nil)
        _ = await reader.read(watched: false); net.start(); try await Task.sleep(for: .seconds(5))
        let a = Self.used(); try await Task.sleep(for: .seconds(18)); let b = Self.used(); net.pin(true); try await Task.sleep(for: .seconds(4))
        let c = Self.used(); try await Task.sleep(for: .seconds(18)); let d = Self.used(); net.pin(false)
        print(String(format: "COST network: as always %.2f%% of a core, pinned %.2f%%, live %d uses", (b - a) / 18 * 100, (d - c) / 18 * 100, net.live?.minutes.count ?? 0))
    }

    /// Top now in a big window, with new numbers for every app each time.
    @Test(arguments: [1120.0, 1500]) func topNow(_ wide: Double) async throws {
        let s = await PagePreview.services(folder: NSTemporaryDirectory(), database: FileManager.default.temporaryDirectory.appendingPathComponent("cost-\(UUID()).sqlite3").path), router = PulseRouter()
        TopSamples.apply("now", router, s); try await Task.sleep(for: .seconds(6))
        let view = TopCost(top: s.top, size: CGSize(width: wide - 218, height: wide * 0.6))
        let host = NSHostingView(rootView: view.environment(\.colorScheme, .dark)), w = FilmWindow(contentRect: NSRect(x: -30000, y: -30000, width: view.size.width, height: view.size.height), styleMask: .borderless, backing: .buffered, defer: false)
        w.contentView = host; w.hideAway(); try await Task.sleep(for: .seconds(1)); var n = 0, idle: [Double] = [], cost: [Double] = []
        for _ in 0..<5 {
            idle.append(await ms(12) { try? await Task.sleep(for: .milliseconds(100)) })
            cost.append(await ms(12) { n += 1; s.processes.preview(TopSamples.snapshot(TopSamples.apps.map { var a = $0; a.cpu *= 1 + Double((n * 7 + a.slot * 3) % 5) / 9; return a })); try? await Task.sleep(for: .milliseconds(100)) })
        }
        print(String(format: "COST Top now at %.0f: %.1f ms for each reading", wide, cost.sorted()[2] - idle.sorted()[2])); w.orderOut(nil)
    }

    /// The window's own thread, in a window that was put away: nothing may move there.
    /// PULSE_PUT_AWAY names the pages, PULSE_REST how long to wait first, for pages that come to rest.
    @Test func putAway() async throws {
        func busy() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e6 }
        let s = await PagePreview.services(folder: NSTemporaryDirectory(), database: FileManager.default.temporaryDirectory.appendingPathComponent("cost-\(UUID()).sqlite3").path), router = PulseRouter()
        let w = AwayWindow(contentRect: NSRect(x: -30000, y: -30000, width: 1120, height: 780), styleMask: [.titled, .fullSizeContentView, .resizable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; let host = NSHostingView(rootView: PulseWindowView(services: s, router: router, engine: s.engine)); host.sizingOptions = []; w.contentView = host; w.alphaValue = 0; w.orderFrontRegardless()
        w.setFrameOrigin(NSPoint(x: -30000, y: -30000)); defer { w.orderOut(nil) }
        let rest = ProcessInfo.processInfo.environment["PULSE_REST"].flatMap(Double.init) ?? 1.5
        for name in (ProcessInfo.processInfo.environment["PULSE_PUT_AWAY"] ?? "settings").split(separator: " ") {
            let p = name.split(separator: ":").map(String.init), page = PulsePage(rawValue: p[0])!
            router.go(page == .settings ? .alerts : .settings); try await Task.sleep(for: .milliseconds(100)); router.go(page); await PreviewStates.apply(p.count > 1 ? p[1] : "", page, router, s)
            var part: [Double] = []
            for seen in [true, false] { w.show(seen); try await Task.sleep(for: .seconds(rest));
                let a = busy(); try await Task.sleep(for: .seconds(2)); part.append((busy() - a) / 20) }
            w.show(true); print(String(format: "AWAY %@: %.1f%% of a core in view, %.1f%% put away", String(name), part[0], part[1]))
        }
    }

    /// What one picture of the menu's AI card costs, and what that makes at the rate the menu
    /// draws. A window off screen does not follow the screen, so pictures are asked for one by one.
    @Test func menuCard() async throws {
        for state in ["aitwo", "clear", "aidone"] {
            func strip(_ i: Int) -> HomeStrip { let (s, work, odd) = HomeAISamples.make(state); var h = HomeStrip.make(s, busy: work, oddities: odd, learning: false, blind: false)!; h.sent += UInt64(i) * 1_000_000; return h }
            let feed = CardFeed(strip(0)), host = NSHostingView(rootView: CardCost(feed: feed).environment(\.colorScheme, .dark)), w = FilmWindow(contentRect: NSRect(x: -30000, y: -30000, width: 336, height: 160), styleMask: .borderless, backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false; w.contentView = host; w.hideAway(); try await Task.sleep(for: .seconds(1))
            let all = (0..<150).map(strip); var idle: [Double] = [], cost: [Double] = [], drawn = 0
            for k in 0..<5 {
                idle.append(await ms(30) { try? await Task.sleep(for: .milliseconds(30)) }); let n = AIMotion.steps; var i = 0
                cost.append(await ms(30) { feed.strip = all[k * 30 + i]; i += 1; try? await Task.sleep(for: .milliseconds(30)) }); drawn += AIMotion.steps - n
            }
            let one = (cost.sorted()[2] - idle.sorted()[2]) * 150 / Double(max(1, drawn))
            print(String(format: "COST AI card %@: %.2f ms a picture (%d drawn), %.1f%% of a core at %.0f a second", state, one, drawn, one * PageDrawing.rate / 10, PageDrawing.rate)); w.orderOut(nil)
        }
    }

    /// Reading this Mac's AI tools: seldom, as while the menu is closed, and often, as while it is open.
    @Test func reading() async throws {
        func used() -> Double { var r = rusage(); getrusage(RUSAGE_SELF, &r); return Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1e6 }
        let reader = AIReader(); _ = await reader.read(watched: false); try await Task.sleep(for: .seconds(6)); _ = await reader.read(watched: false)
        let a = used(); try await Task.sleep(for: .seconds(20)); _ = await reader.read(watched: false); let b = used(); reader.watch("menu", true); try await Task.sleep(for: .seconds(2))
        let c = used(); for _ in 0..<10 { _ = await reader.read(watched: false); try await Task.sleep(for: .seconds(2)) }; let d = used(); reader.stop()
        print(String(format: "COST reading AI: menu closed %.2f%% of a core, menu open %.2f%%", (b - a) / 20 * 100, (d - c) / 20 * 100))
    }

    @Test func drawing() async throws {
        let s = await PagePreview.services(folder: NSTemporaryDirectory(), database: FileManager.default.temporaryDirectory.appendingPathComponent("cost-\(UUID()).sqlite3").path), router = PulseRouter()
        _ = PinPreview.view("processes", s, router); try await Task.sleep(for: .seconds(8))
        for kind in PinKind.allCases {
            let host = NSHostingView(rootView: PinPreview.view(kind.rawValue, s, router)), w = FilmWindow(contentRect: NSRect(x: -30000, y: -30000, width: 290, height: 300), styleMask: .borderless, backing: .buffered, defer: false)
            w.contentView = host; w.hideAway(); try await Task.sleep(for: .seconds(1)); var n = 0, idle: [Double] = [], cost: [Double] = []
            // What the rest of the preview costs is measured in turns with it, and taken off.
            for _ in 0..<5 {
                idle.append(await ms(20) { try? await Task.sleep(for: .milliseconds(50)) })
                cost.append(await ms(20) {
                    n += 1
                    if kind == .processes { s.processes.preview(TopSamples.snapshot(TopSamples.apps.map { var a = $0; a.cpu += Double(n % 7); return a })) } else { s.pins.network.preview(PinPreview.network(n % 2 == 0 ? [] : ["quiet"]), past: PinPreview.past.map { var m = $0; m.down += Double(n * 1000); return m }, failed: false) }
                    try? await Task.sleep(for: .milliseconds(50))
                })
            }
            print(String(format: "COST drawing %@: %.1f ms each time", kind.rawValue, cost.sorted()[2] - idle.sorted()[2])); w.orderOut(nil)
        }
    }
}

private struct TopCost: View {
    @ObservedObject var top: TopModel; let size: CGSize
    @State private var picked: String?
    var body: some View { if let f = top.facts { TopStage(facts: f, width: size.width, space: size.height - 122, picked: $picked).frame(width: size.width, height: size.height, alignment: .top) } }
}

/// Says it can be seen or not, as a test wants it.
final class AwayWindow: NSWindow {
    private var seen = true
    override var occlusionState: NSWindow.OcclusionState { seen ? .visible : [] }
    func show(_ on: Bool) { seen = on; NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: self) }
}

private final class CardFeed: ObservableObject { @Published var strip: HomeStrip; init(_ s: HomeStrip) { strip = s } }
private struct CardCost: View {
    @ObservedObject var feed: CardFeed
    var body: some View { HomeAICard(strip: feed.strip, plan: nil, seen: false) {}.frame(width: 336) }
}
