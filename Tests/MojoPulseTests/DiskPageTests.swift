import Foundation
import Testing
@testable import MojoPulse

@Suite("Disk page")
struct DiskPageTests {
    private func node(_ path: String, _ size: Int64, _ kids: [DiskNode] = []) -> DiskNode {
        let u = URL(fileURLWithPath: path); return DiskNode(url: u, name: u.lastPathComponent, isDirectory: true, size: size, children: kids)
    }

    @Test func sizesUseFinderUnits() {
        #expect(DiskText.size(616_000_000_000) == "616 GB"); #expect(DiskText.size(2_000_000_000_000) == "2 TB")
        #expect(DiskText.size(1_384_000_000_000) == "1.38 TB"); #expect(DiskText.size(4_250_000_000) == "4.2 GB")
        #expect(DiskText.size(999_700_000) == "1 GB"); #expect(DiskText.size(-5) == "0 KB")
    }

    @Test func dotFoldersCountAsOneAtHome() {
        let kids = [node("/h/Projects", 500), node("/h/.docker", 100), node("/h/.cache", 60), node("/h/.Trash", 5), node("/h/Empty", 0)]
        let items = DiskItem.list(kids, atHome: true)
        #expect(items.map(\.name) == ["Projects", "Hidden tool folders", "Trash"])
        #expect(items[1].size == 160); #expect(items[1].items.map(\.name) == [".docker", ".cache"]); #expect(items[1].url == nil)
        #expect(DiskItem.list(kids, atHome: false).map(\.name) == ["Projects", ".docker", ".cache", ".Trash"])
    }

    @Test func theTwoApplicationsFoldersCanBeToldApart() {
        let items = DiskItem.list([node("/Applications", 90), node("/h/Applications", 10)], atHome: true)
        #expect(items.map(\.name) == ["Applications", "Applications in Home"])
    }

    @Test func theMapKeepsSixBlocksAndTheWholeSize() {
        let items = DiskItem.list((1...40).map { node("/h/f\($0)", Int64($0)) }, atHome: false), tiles = DiskItem.tiles(items)
        #expect(tiles.count == 6); #expect(tiles.reduce(0) { $0 + $1.size } == items.reduce(0) { $0 + $1.size })
        #expect(tiles.filter(\.isRest).first?.items.count == 35)
        #expect(DiskItem.tiles(Array(items.prefix(6))).allSatisfy { !$0.isRest })
    }

    @Test func blocksFillTheMapInProportion() {
        let area = CGSize(width: 868, height: 290)
        for sizes in [[612.0, 324, 219, 96, 71, 17], [5], [5, 1], [9, 1, 1], [1, 0]] {
            let r = DiskMap.layout(sizes, in: area)
            #expect(r.count == sizes.count)
            #expect(r.allSatisfy { $0.minX >= 0 && $0.maxX <= area.width + 0.01 && $0.maxY <= area.height + 0.01 && $0.width >= 0 && $0.height >= 0 })
            #expect(abs((r.map(\.maxX).max() ?? 0) - area.width) < 0.01)
        }
        #expect(DiskMap.layout([0, 0], in: area).allSatisfy { $0 == .zero })
    }

    @Test func homeScanAddsTheApplicationsFolder() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("disk-page-\(UUID().uuidString)"); defer { try? FileManager.default.removeItem(at: base) }
        let home = base.appendingPathComponent("home"), apps = base.appendingPathComponent("Applications")
        for (d, n) in [(home, 200_000), (apps, 100_000)] {
            try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true); try Data(count: n).write(to: d.appendingPathComponent("file"))
        }
        let tree = try #require(await DiskScanner.scanHome(home, applications: apps, counters: ScanCounters()) { false })
        #expect(tree.children.contains { $0.name == "Applications" }); #expect(tree.size == tree.children.reduce(0) { $0 + $1.size })
        #expect(await DiskScanner.scanHome(home, applications: apps, counters: ScanCounters()) { true } == nil)
    }

    @Test func longNamesAreCutForButtons() { #expect(DiskText.short("Projects") == "Projects"); #expect(DiskText.short(String(repeating: "a", count: 90)).count <= 22) }
}
