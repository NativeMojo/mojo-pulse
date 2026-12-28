import Foundation
import Testing
@testable import MojoPulse

/// Reads the apps on this Mac, with PULSE_APPS=1. It prints no names of people.
@Suite("Apps on this Mac") struct AppsLiveCheck {
    private final class Read: @unchecked Sendable { var all: [(AppFound, AppVersion, Double)] = []; let lock = NSLock() }
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PULSE_APPS"] == "1")) func reads() throws {
        let all = try #require(AppReader.live.list()); var m = AppMemory(); let read = Read()
        let start = Date()
        // Three at a time. Pulse itself reads them one after the other, so it stays out of the way.
        let queue = OperationQueue(); queue.maxConcurrentOperationCount = 3
        for f in all { queue.addOperation { let t = Date(), v = AppReader.live.read(f); read.lock.withLock { read.all.append((f, v, Date().timeIntervalSince(t))) } } }
        queue.waitUntilAllOperationsAreFinished(); for r in read.all { m.take(r.0, r.1, now: Date(), first: true) }
        print("LIVE \(all.count) apps in \(Int(Date().timeIntervalSince(start))) s, slowest \(read.all.sorted { $0.2 > $1.2 }.prefix(5).map { "\($0.0.name) \(String(format: "%.1f", $0.2))" })")
        for r in m.here.sorted(by: { $0.name < $1.name }) {
            let v = r.now, person = v.maker.isPerson
            print("LIVE \(r.name) \(v.version) | \(person ? "a person" : v.maker.kind == .developer ? v.maker.name : "\(v.maker.kind) \(v.maker.name)") | \(v.can.map(\.rawValue).joined(separator: " ")) | own \(v.own.count) | \(v.hidden.count) hidden \(v.hidden.prefix(3).map { "\($0.name) \($0.size / 1000)K" }) | \(v.read ? "" : "CLOSED") \(v.fake ?? "") \(m.state(r, now: Date()) == .plain ? "" : "\(m.state(r, now: Date()))".prefix(12)) | \(v.at.formatted(date: .abbreviated, time: .omitted))")
        }
        for r in m.here { #expect(!m.state(r, now: Date()).isOpen) }
    }
}
