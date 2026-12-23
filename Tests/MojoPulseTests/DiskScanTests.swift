import Foundation
import Testing
@testable import MojoPulse

@Suite struct DiskScanTests {
    private static let megabyte = 1_000_000

    /// Builds files in a fresh folder, scans it, and returns the total in MB.
    private func scannedMegabytes(_ build: (URL) throws -> Void) async throws -> Int {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pulse-disk-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("sub"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try build(dir)
        let counters = ScanCounters()
        let node = try #require(await DiskScanner.scanRoot(dir, counters: counters) { false })
        #expect(counters.snapshot.bytes == node.size)
        return Int((Double(node.size) / Double(Self.megabyte)).rounded())
    }

    private func write(_ mb: Int, to url: URL) throws {
        try Data((0..<(mb * Self.megabyte)).map { UInt8(truncatingIfNeeded: $0 &* 31) }).write(to: url)
    }

    @Test func hardLinksCountOnce() async throws {
        let mb = try await scannedMegabytes { dir in
            try write(4, to: dir.appendingPathComponent("a"))
            try FileManager.default.linkItem(at: dir.appendingPathComponent("a"), to: dir.appendingPathComponent("sub/b"))
        }
        #expect(mb == 4)
    }

    @Test("Identical APFS clones count once")
    func clonesCountOnce() async throws {
        let mb = try await scannedMegabytes { dir in
            let a = dir.appendingPathComponent("a")
            try write(4, to: a)
            for name in ["b", "sub/c"] {
                try #require(clonefile(a.path, dir.appendingPathComponent(name).path, 0) == 0)
            }
        }
        #expect(mb == 4)
    }

    @Test("Two separate files with the same bytes both count")
    func copiesCountTwice() async throws {
        let mb = try await scannedMegabytes { dir in
            try write(4, to: dir.appendingPathComponent("a"))
            try write(4, to: dir.appendingPathComponent("sub/b"))
        }
        #expect(mb == 8)
    }

    @Test func aBundleSharesWithTheRestOfTheScan() async throws {
        let mb = try await scannedMegabytes { dir in
            let app = dir.appendingPathComponent("X.app/Contents")
            try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
            try write(4, to: app.appendingPathComponent("a"))
            try #require(clonefile(app.appendingPathComponent("a").path, dir.appendingPathComponent("b").path, 0) == 0)
        }
        #expect(mb == 4)
    }
}
