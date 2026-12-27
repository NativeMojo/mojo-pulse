@testable import AIModel
import Foundation
import XCTest

/// Traffic the live feed leaves out, read from macOS's own list.
final class SystemListTests: XCTestCase {
    private let me = getpid()
    private func text(_ total: (Int, Int), _ rows: String...) -> String { ",interface,state,bytes_in,bytes_out,\r\nMy, App.\(me),,,\(total.0),\(total.1),\r\n" + rows.map { $0 + ",\r\n" }.joined() }
    private func lists(_ t: String) -> [SystemList.List] { SystemList.lists(t) }

    func testReadsEveryKindOfLine() {
        let l = lists(",interface,state,bytes_in,bytes_out,\nSafari, really.42,,,10,20,\ntcp4 192.168.1.2:500<->1.1.1.1:443,en0,Established,7,8,\ntcp6 fe80::1%en0.600<->fe80::2%en0.513,en0,TimeWait,1,2,\nudp4 *:41641<->*:*,en0,,3,4,\nudp6 *.41641<->*.*,en0,,5,6,\nquic4 192.168.1.2:700<->8.8.8.8:443,en0,,,,\ntcp4 *:22<->*:*,,Listen,0,0,\ntcpdump.9,,,1,1,\nbroken\n")
        XCTAssertEqual(l.count, 1); let r = l[0].rows; XCTAssertEqual(r.count, 6); XCTAssertEqual(l[0].totals, [42: Bytes(rx: 10, tx: 20), 9: Bytes(rx: 1, tx: 1)])
        XCTAssertEqual(r[0], .init(pid: 42, process: "Safari, really", udp: false, local: "192.168.1.2", localPort: 500, remote: "1.1.1.1", remotePort: 443, link: "en0", listening: false, rx: 7, tx: 8))
        XCTAssertEqual(r[1].remote, "fe80::2"); XCTAssertEqual(r[1].remotePort, 513); XCTAssertEqual(r[2].remote, ""); XCTAssertEqual(r[2].localPort, 41641); XCTAssertEqual(r[2].id, r[3].id); XCTAssertNotEqual(r[2].line, r[3].line)
        XCTAssertTrue(r[4].udp && r[4].rx == 0 && r[5].listening); XCTAssertEqual(r[0].id, SystemList.id(udp: false, localPort: 500, remote: "::ffff:1.1.1.1", remotePort: 443, pid: 1))
        XCTAssertTrue(lists("").isEmpty && lists("tcp4 1.1.1.1:1<->2.2.2.2:2,en0,,1,1,").isEmpty)
    }

    private func total(_ w: FlowWatcher) -> [String: Bytes] { var o: [String: Bytes] = [:]; for m in w.traffic().minutes.values { for (k, b) in m { o["\(k.remote):\(k.port)", default: Bytes()].add(b) } }; return o }

    func testCountsOnceAndMissesNothing() {
        let w = FlowWatcher(table: ProcessTable()), a = "tcp4 10.0.0.2:500<->1.1.1.1:443,en0,Established,", b = "tcp4 10.0.0.2:501<->2.2.2.2:443,en0,Established,"
        func step(_ t: String) { lists(t).forEach(w.add) }
        step(text((5000, 0), a + "5000,0")); step(text((5000, 0), a + "5000,0")); XCTAssertTrue(total(w).isEmpty, "what moved before Pulse was watching is not new")
        step(text((5600, 40), a + "5500,40", b + "100,0")); XCTAssertEqual(total(w), ["1.1.1.1:443": Bytes(rx: 500, tx: 40), "2.2.2.2:443": Bytes(rx: 100, tx: 0)])
        // The second one closed after moving 300 more. Only the app's total says so.
        step(text((6000, 40), a + "5600,40")); XCTAssertEqual(total(w)["2.2.2.2:443"], Bytes(rx: 400, tx: 0)); XCTAssertEqual(total(w)["1.1.1.1:443"]?.rx, 600)
        // Another opened and closed between two lists.
        step(text((6000, 40), a + "5600,40")); step(text((6250, 40), a + "5600,40")); XCTAssertEqual(total(w)[":0"], Bytes(rx: 250, tx: 0)); XCTAssertEqual(total(w).values.reduce(0) { $0 + $1.total }, 1290)
        XCTAssertEqual(w.traffic().open.count, 1)
        // One list without it does not make an open connection new again.
        step(text((6250, 40))); step(text((6300, 40), a + "5650,40")); XCTAssertEqual(total(w)["1.1.1.1:443"]?.rx, 650); XCTAssertEqual(total(w).values.reduce(0) { $0 + $1.total }, 1340)
    }

    func testLeavesAloneWhatTheFeedReports() {
        let w = FlowWatcher(table: ProcessTable()), a = "tcp4 10.0.0.2:500<->1.1.1.1:443,en0,Established,"; w.know(SystemList.id(udp: false, localPort: 500, remote: "1.1.1.1", remotePort: 443, pid: me))
        for n in [0, 0, 900, 1800] { lists(text((n, 0), a + "\(n),0")).forEach(w.add) }; XCTAssertNil(total(w)["1.1.1.1:443"]); XCTAssertTrue(w.traffic().open.isEmpty)
    }

    func testSystemServicesHaveNames() {
        for (p, n) in [("/Library/Apple/System/Library/PrivateFrameworks/RemotePairing.framework/Versions/A/XPCServices/remotepairingd.xpc/Contents/MacOS/remotepairingd", "iPhone and iPad"), ("/System/Library/PrivateFrameworks/ApplePushService.framework/apsd", "Push notifications")] { XCTAssertEqual(AppID.of(path: p, process: "x").name, n) }
        XCTAssertFalse(SystemList.carriesVPN("/usr/bin/curl")); XCTAssertFalse(SystemList.carriesVPN("/nowhere/a.systemextension/Contents/MacOS/a"))
    }

    /// The real tool, on this Mac.
    func testTheToolAnswersAtOnce() {
        let q = DispatchQueue(label: "t"), got = expectation(description: "a list"); got.assertForOverFulfill = false; nonisolated(unsafe) var rows = 0
        let l = SystemList(on: q) { rows = $0.rows.count; if rows > 0 { got.fulfill() } }; q.async { l.run(every: 2) }
        wait(for: [got], timeout: 8); q.sync { l.stop() }; XCTAssertGreaterThan(rows, 0)
    }

    private func running(every s: Int) -> [pid_t] {
        var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 256); let n = Int(proc_listallpids(&pids, Int32(pids.count * 4)))
        return pids.prefix(n).filter { ProcessTable.path($0) == "/usr/bin/nettop" && ProcessTable.arguments($0).contains("\(s)") }
    }

    /// Stopping it just after a start once left it running for good.
    func testNeverLeavesTheToolRunning() {
        let q = DispatchQueue(label: "t"), l = SystemList(on: q) { _ in }
        for i in 0..<40 { q.sync { l.run(every: Double(8601 + i % 2)) }; usleep(UInt32(i % 8) * 700); if i % 3 == 0 { q.sync { l.stop() } } }
        q.sync { l.stop() }; usleep(300_000); XCTAssertEqual(running(every: 8601) + running(every: 8602), [])
        q.sync { l.run(every: 8603) }; usleep(300_000); XCTAssertEqual(running(every: 8603).count, 1); q.sync { l.stop() }; usleep(200_000); XCTAssertEqual(running(every: 8603), [])
    }

    func testClearsAwayOnlyItsOwnLeftovers() {
        var w = SystemList.arguments(every: 5); XCTAssertTrue(SystemList.isLeftover(parent: 1, w)); XCTAssertFalse(SystemList.isLeftover(parent: 700, w), "someone still reads it")
        w[10] = "interface"; XCTAssertTrue(SystemList.isLeftover(parent: 1, w)); XCTAssertFalse(SystemList.isLeftover(parent: 1, ["/usr/bin/nettop"]) || SystemList.isLeftover(parent: 1, []) || SystemList.isLeftover(parent: 1, ["nettop", "-n", "-x", "-L", "0", "-s", "5", "-t", "wifi", "-J", "interface"]))
    }
}
