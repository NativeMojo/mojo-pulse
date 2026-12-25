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
