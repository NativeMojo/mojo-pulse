@testable import AIModel
import Foundation
import XCTest

/// A connection that stays open must keep counting. macOS has a call that
/// lists connections with amounts that never change; this catches using it.
final class OpenConnectionTests: XCTestCase {
    func testAnOpenConnectionKeepsCounting() throws {
        let listen = socket(AF_INET, SOCK_STREAM, 0), client = socket(AF_INET, SOCK_STREAM, 0); defer { close(listen); close(client) }
        var a = sockaddr_in(); a.sin_family = sa_family_t(AF_INET); a.sin_addr.s_addr = inet_addr("127.0.0.1"); a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); var n = socklen_t(MemoryLayout<sockaddr_in>.size)
        func at<T>(_ body: (UnsafeMutablePointer<sockaddr>) -> T) -> T { withUnsafeMutablePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1, body) } }
        XCTAssertEqual(at { Darwin.bind(listen, $0, n) }, 0); XCTAssertEqual(Darwin.listen(listen, 1), 0); _ = at { getsockname(listen, $0, &n) }
        XCTAssertEqual(at { connect(client, $0, n) }, 0); let server = accept(listen, nil, nil); defer { close(server) }
        _ = at { getsockname(client, $0, &n) }; let port = Int(UInt16(bigEndian: a.sin_port))
        func send(_ bytes: Int) { let d = [UInt8](repeating: 1, count: 10_000); var into = d; for _ in 0..<(bytes / 10_000) { _ = write(server, d, d.count); var got = 0; while got < d.count { let r = read(client, &into, into.count); if r <= 0 { return }; got += r } } }
        // Open and busy before anyone is watching.
        send(500_000)
        let w = FlowWatcher(table: ProcessTable()); try w.start(poll: 0.3); defer { w.stop() }
        func wait(_ enough: UInt64) -> UInt64 { let end = Date().addingTimeInterval(6); while w.moved(from: port) < enough, Date() < end { usleep(50_000) }; return w.moved(from: port) }
        let first = wait(500_000); XCTAssertGreaterThanOrEqual(first, 500_000)
        for i in 1...3 { send(200_000); let want = first + UInt64(i) * 200_000; XCTAssertGreaterThanOrEqual(wait(want), want, "still open, and still counted") }
    }
}
