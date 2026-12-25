import Combine
import Foundation
import Testing
@testable import MojoPulse

@MainActor
@Suite struct SettingChangeTests {
    private final class Switches: ObservableObject { @Published var on = true }

    @Test("Subscribers that read the setting back see the new value")
    func afterChange() async {
        let switches = Switches()
        var direct: [Bool] = [], after: [Bool] = []
        var bag = Set<AnyCancellable>()
        switches.$on.dropFirst().sink { _ in direct.append(switches.on) }.store(in: &bag)
        await withCheckedContinuation { done in
            switches.$on.dropFirst().afterChange()
                .sink { _ in after.append(switches.on); done.resume() }.store(in: &bag)
            switches.on = false
        }
        #expect(direct == [true])   // what @Published does on its own
        #expect(after == [false])
    }
}

@MainActor
@Suite struct NetworkHealthLogicTests {
    private func dns(_ answers: [Double?], every seconds: TimeInterval) -> [NetworkSentinel.Sample] {
        answers.enumerated().map { .init(at: t0 + Double($0.offset) * seconds, ms: $0.element, busy: false) }
    }

    @Test("Three slow answers at the normal five-minute rate are enough to judge")
    func dnsAtTheNormalRate() throws {
        // Five one-minute cycles, each a few seconds longer for its own probes.
        let samples = dns([10, 200, 210, 220], every: 5 * 63)
        let kept = NetworkSentinel.recentDNS(samples, now: samples.last!.at)
        let verdict = try #require(NetworkSentinel.judgeDNS(kept, usual: 12))
        #expect(verdict.slow)
        #expect(verdict.worst == 220)
    }

    @Test func dnsRecoversAndIgnoresOldAnswers() throws {
        let back = try #require(NetworkSentinel.judgeDNS(dns([200, 210, 11], every: 315), usual: 12))
        #expect(!back.slow)
        #expect(back.normal)
        let old = dns([200, 210, 220], every: 60)
        #expect(NetworkSentinel.recentDNS(old, now: t0 + 3600).isEmpty)
        #expect(NetworkSentinel.judgeDNS(dns([200, nil, 220], every: 315), usual: 12) == nil)
    }

    @Test("\"Right on your usual\" needs to be near it")
    func usual() {
        func quality(_ now: Double?, _ usual: Double?) -> SentinelQuality {
            SentinelQuality(state: .normal, rttMs: now, gwMs: nil, baselineMs: usual, gwBaselineMs: nil,
                            lossPct: nil, network: "n")
        }
        #expect(quality(22, 20).isNearUsual)
        #expect(quality(8, 4).isNearUsual)
        #expect(!quality(55, 30).isNearUsual)
        #expect(!quality(10, 40).isNearUsual)
        #expect(!quality(nil, 40).isNearUsual)
    }
}

@Suite struct ProcessListTests {
    private func row(_ pid: Int, _ trust: TrustInfo?) -> ProcViewerRow {
        ProcViewerRow(pid: pid, ppid: 1, name: "p", path: "/p", cpu: 0, memBytes: 0, threads: 1, user: "u", trust: trust)
    }

    @Test func nothingIsVerifiedUntilEverythingWasChecked() {
        #expect(!ProcessViewerModel.allChecked([]))
        #expect(!ProcessViewerModel.allChecked([row(1, .unknown), row(2, nil)]))
        #expect(ProcessViewerModel.allChecked([row(1, .unknown)]))
    }
}

@MainActor
@Suite struct HistoryStoreTests {
    @Test("The full log is read only while its window is open, and isn't cut at 200")
    func fullLog() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pulse-history-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = try Database.open(at: dir.appendingPathComponent("test.sqlite3"))
        for i in 0..<260 {
            try db.insertIncidentStart(Incident(
                id: UUID(), category: .cpu, severity: .watch, detectorID: "t", templateKey: "cpu.watch",
                context: [:], signature: "s\(i)", startedAt: t0 + Double(i)))
        }
        let history = HistoryStore(database: db)
        history.refresh()
        #expect(history.recent.count == 10)
        #expect(history.all.isEmpty)
        history.loadsFullLog = true
        #expect(history.all.count == 260)
        #expect(history.recent.first?.signature == "s259")
        history.loadsFullLog = false
        #expect(history.all.isEmpty)
    }

    @Test("The menu counts today the way the History page lists it")
    func countsToday() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pulse-history-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = try Database.open(at: dir.appendingPathComponent("test.sqlite3")), midnight = Calendar.current.startOfDay(for: Date())
        func add(_ key: String, _ name: String, _ at: Date) throws {
            try db.insertIncidentStart(Incident(id: UUID(), category: .cpu, severity: .watch, detectorID: "t", templateKey: key, context: ["name": name], signature: "\(key):\(name)", startedAt: at))
        }
        // More of one thing than the short list holds, one other thing, and one from yesterday.
        for i in 0..<14 { try add("cpu.runaway", "python3.13", midnight + Double(i)) }
        try add("cpu.runaway", "node", midnight + 20); try add("cpu.runaway", "ruby", midnight - 60)
        let history = HistoryStore(database: db)
        history.refresh()
        #expect(history.today == 2); #expect(history.recent.count == 10)
        history.loadsFullLog = true
        #expect(history.today == HistoryLog.make(history.all).week.last?.count)
    }
}
