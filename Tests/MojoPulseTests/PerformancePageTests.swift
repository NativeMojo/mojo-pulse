import Foundation
import Testing
@testable import MojoPulse

@Suite("Performance page")
struct PerformancePageTests {
    private let start = Date(timeIntervalSince1970: 1_000_000)
    private func at(_ s: Double, _ v: Double) -> ChartSlots.Point { .init(start.addingTimeInterval(s), v) }
    private func slots(_ p: [ChartSlots.Point], bridge: Int = 0) -> [Double?] { ChartSlots.values(p, from: start, to: start.addingTimeInterval(100), count: 10, bridge: bridge) }

    @Test func readingsAreAveragedPerStep() {
        let v = slots([at(1, 10), at(9, 30), at(95, 5), at(100, 7)])
        #expect(v[0] == 20); #expect(v[9] == 6); #expect(v[5] == nil)
    }

    @Test func onlySmallHolesAreJoined() {
        let p = [at(5, 0), at(35, 30), at(95, 90)]
        let v = slots(p, bridge: 2)
        #expect(v[1] == 10); #expect(v[2] == 20)
        // Five empty steps: Pulse was not running, so the chart must show it.
        #expect(v[4...8].allSatisfy { $0 == nil })
    }

    @Test func readingsOutsideTheRangeAreIgnored() { #expect(slots([at(-1, 5), at(101, 5)]).allSatisfy { $0 == nil }) }

    @Test func oneReadingIsNotALine() {
        #expect(!ChartSlots.drawable([nil, 1, nil, 2])); #expect(ChartSlots.drawable([nil, 1, 2])); #expect(!ChartSlots.drawable([]))
    }

    @Test func amountsReadLikeActivityMonitor() {
        #expect(PerformanceText.memory(68_719_476_736) == "64 GB")
        #expect(PerformanceText.memory(49_928_994_816) == "46.5 GB")
        #expect(PerformanceText.memory(432_013_312) == "412 MB")
        #expect(PerformanceText.swap(0) == "nothing swapped")
        #expect(PerformanceText.swap(3_221_225_472) == "3 GB swapped")
        #expect(PerformanceText.rate(28 * 1024) == "28 KB/s"); #expect(PerformanceText.rate(-5) == "0 KB/s")
    }

    @Test func theTopOfTheNetworkChartIsARoundNumber() {
        #expect(PerformanceText.rate(PerformanceText.niceRate(55 * 1024)) == "60 KB/s")
        #expect(PerformanceText.rate(PerformanceText.niceRate(0)) == "10 KB/s")
        #expect(PerformanceText.rate(PerformanceText.niceRate(1.2 * 1_048_576)) == "1.5 MB/s")
        #expect(PerformanceText.rate(PerformanceText.niceRate(1000 * 1024)) == "1000 KB/s")
        for v in [1.0, 9e3, 7e5, 3.3e6, 9.99e8] { #expect(PerformanceText.niceRate(v) >= v) }
    }
}
