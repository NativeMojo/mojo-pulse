@testable import AIModel
import AppKit
import Foundation
import SwiftUI
import Testing
@testable import MojoPulse

/// Runs against this Mac's real traffic, beside macOS's own counter. Only when
/// asked: PULSE_LIVE=1 swift test --skip-build --filter NetLiveCheck
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["PULSE_LIVE"] != nil)) @MainActor struct NetLiveCheck {
    private static func cpu() -> Double { var r = rusage(); getrusage(RUSAGE_SELF, &r); return Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1e6 }

    @Test func numbersMatchTheSystem() async throws {
        let store = try NetStoreTests.store(), reader = AIReader(), net = NetMonitor(reader: reader, store: store, settings: Settings(defaults: UserDefaults(suiteName: "live-\(UUID().uuidString)")!), defaults: nil)
        // In the app the AI monitor starts the feed; both read the same one.
        _ = await reader.read(watched: false); net.pageOpened(); try await Task.sleep(for: .seconds(4))
        let secs = 18, p = Process(), out = Pipe(); p.executableURL = URL(fileURLWithPath: "/usr/bin/nettop"); p.arguments = ["-x", "-t", "external", "-L", "3", "-s", "\(secs)", "-J", "bytes_in,bytes_out"]; p.standardOutput = out
        func sum() -> [String: Bytes] { var o: [String: Bytes] = [:]; for (k, b) in (net.live?.minutes ?? []).flatMap({ $0 }) { o[net.book.name(k.app), default: Bytes()].add(b) }; return o }
        let c0 = Self.cpu(); try p.run(); async let first = { @MainActor in try? await Task.sleep(for: .seconds(Double(secs) + 1.6)); return sum() }()
        let text = await Task.detached { String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) }.value
        try await Task.sleep(for: .seconds(1.6)); let a = await first, b = sum(), open = (Self.cpu() - c0) / Double(secs * 2) * 100
        // Its first list leaves out many connections, so the second and third are
        // compared. Device announcements (port 5353) are left out here as in Pulse.
        var lists: [[String: UInt64]] = [], process = ""
        for l in text.split(separator: "\n") {
            let f = l.split(separator: ",", omittingEmptySubsequences: false).map(String.init); guard f.count > 2 else { continue }
            if f[1] == "bytes_in" { lists.append([:]); continue }
            guard f[0].hasPrefix("tcp") || f[0].hasPrefix("udp") else { process = f[0]; continue }
            if !f[0].contains("5353"), let i = UInt64(f[1]), let o = UInt64(f[2]), !lists.isEmpty { lists[lists.count - 1][process + " " + f[0], default: 0] += i + o }
        }
        #expect(lists.count == 3); func grown(_ k: String, _ v: UInt64) -> UInt64 { v - min(v, lists[1][k] ?? 0) }
        let system = lists[2].reduce(UInt64(0)) { $0 + grown($1.key, $1.value) }
        let mine = b.reduce(UInt64(0)) { $0 + $1.value.total - min($1.value.total, a[$1.key]?.total ?? 0) }
        print("LIVE system \(system / 1000) KB, Pulse \(mine / 1000) KB, apps \(b.count), open \(net.live?.open.count ?? 0), feed \(net.feed), processor with the page open \(String(format: "%.1f", open))%")
        var by: [String: UInt64] = [:]; for (k, v) in lists[2] { by[k.components(separatedBy: " tcp")[0].components(separatedBy: " udp")[0], default: 0] += grown(k, v) }
        for (k, v) in by.sorted(by: { $0.value > $1.value }).prefix(12) where v > 1500 { print("LIVE   system \(k) \(v / 1000) KB") }
        for (k, v) in b.map({ ($0.key, $0.value.total - min($0.value.total, a[$0.key]?.total ?? 0)) }).sorted(by: { $0.1 > $1.1 }).prefix(12) where v > 1500 { print("LIVE   Pulse \(k) \(v / 1000) KB") }
        #expect(net.feed == .ok && b.count > 3)
        net.save(force: true); try await Task.sleep(for: .seconds(2))
        let now = Date(), uses = try store.uses(from: now.addingTimeInterval(-3600), to: now, now: now), saved = NetFacts.total(uses).total, held = b.values.reduce(UInt64(0)) { $0 + $1.total }
        print("LIVE held \(held / 1000) KB, saved \(saved / 1000) KB, places \(net.book.places.count), named \(net.book.places.values.filter { $0.sure != .unknown }.count)"); #expect(saved >= held)
        let hour = NetSpan.days(30, now: now)[0]
        for k in Set(uses.map(\.app)).prefix(40) { let h = try store.hours(app: k, now: now).reduce(UInt64(0)) { $0 + $1.bytes.total }, u = NetFacts.total(try store.uses(from: hour, to: now, app: k, now: now)).total; #expect(h == u, "\(k)") }
        net.pageClosed(); let c1 = Self.cpu(); try await Task.sleep(for: .seconds(12)); print("LIVE processor with the page closed \(String(format: "%.2f", (Self.cpu() - c1) / 12 * 100))%"); net.stop(); reader.stop()
    }

    /// How long one picture takes to draw. Live and the map draw 24 a second.
    @Test func picturesAreQuick() throws {
        let store = try NetSampleData.store(), now = NetSampleData.now, b = try store.book(now: now), uses = try store.uses(from: now.addingTimeInterval(-86400), to: now, now: now), spots = NetSpot.all(uses, b), camera = NetCamera()
        func time(_ name: String, _ size: CGSize, _ v: some View) {
            var ms: [Double] = []
            // At a quarter of the size only working out what goes where is left. On screen the graphics chip does the painting.
            for scale in [2, 0.5] as [CGFloat] {
                let ctx = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!; ctx.scaleBy(x: scale, y: scale)
                func draw() { ImageRenderer(content: v.frame(width: size.width, height: size.height)).render { _, paint in paint(ctx) } }
                draw(); let t = Date(); for _ in 0..<12 { camera.lon += 1; draw() }; ms.append(Date().timeIntervalSince(t) / 12 * 1000)
            }
            print("LIVE \(name): \(ms.map { String(format: "%.1f", $0) }.joined(separator: " and ")) ms a picture, full size and quarter size")
        }
        let l = NetSampleData.live(), all = l.now(), f = NetFlow.make(now: all, around: all, busy: all, book: b, order: NetOrder())
        time("live", CGSize(width: 912, height: 628), NetStage(flow: f, book: b, picked: .constant(nil), popup: { _ in EmptyView() }, over: { EmptyView() }))
        time("globe", CGSize(width: 902, height: 640), NetGlobe(spots: spots, home: (-93.3, 41.6), camera: camera, center: CGPoint(x: 300, y: 322), radius: 246, says: { _ in "1 GB" }, picked: .constant(nil)))
        time("flat map", CGSize(width: 902, height: 432), NetFlat(spots: spots, home: (-93.3, 41.6), camera: camera, says: { _ in "1 GB" }, picked: .constant(nil)))
    }
}
