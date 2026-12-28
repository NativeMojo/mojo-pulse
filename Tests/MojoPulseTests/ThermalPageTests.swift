import Foundation
import Testing
@testable import MojoPulse

@Suite("Thermal page")
struct ThermalPageTests {
    @Test func theSummarySaysHowWarmAndWhetherItSlows() {
        #expect(ThermalText.summary(64, .nominal) == "Warm, not slowing down"); #expect(ThermalText.summary(41, .nominal) == "Cool, not slowing down")
        #expect(ThermalText.summary(97, .serious) == "Very hot, slowed down to cool off"); #expect(ThermalText.summary(nil, .nominal) == "Not slowing down")
    }

    @Test func statsLeaveOutWhatIsNotReported() {
        #expect(ThermalText.stats(.empty).map(\.value) == ["None"])
        let r = ThermalReadout(sensors: [.init(name: "PMU tdie1", celsius: 63.6)], fans: [.init(index: 0, rpm: 3454, minRPM: 0, maxRPM: 7000, targetRPM: 3454)])
        #expect(ThermalText.stats(r).map(\.label) == ["CPU", "Hottest sensor", "Fan"]); #expect(ThermalText.stats(r)[0].value == "64")
    }

    @Test func everyWattIsShownSomewhere() {
        let e = EngineSnapshot(gpuUtilPercent: nil, rendererPercent: nil, tilerPercent: nil, cpuWatts: 38, gpuWatts: 1, aneWatts: 0.5, mediaWatts: 1, dramWatts: 2, displayWatts: nil, otherWatts: 0.5, neuralActive: false, mediaActive: false, neuralActiveSince: nil, mediaActiveSince: nil)
        #expect(ThermalText.shares(e).reduce(0) { $0 + $1.watts } == e.totalWatts)
        #expect(ThermalText.shares(e).map(\.name) == ["CPU", "Memory and the rest", "GPU", "Neural Engine"])
    }

    private func rails(_ all: [(String, Double)]) -> EnergySampler.Rails { all.reduce(into: .init()) { $0.add($1.0, $1.1) } }

    @Test func aStandingCounterIsNotZeroWatts() {
        // What an M5 Max reported on macOS 27.3: only the GPU still counted.
        #expect(rails([("CPU Energy", 0), ("DRAM0", 0), ("GPU Energy", 0.03)]).watts(over: 3) == nil)
        #expect(rails([]).watts(over: 3) == nil); #expect(EngineSnapshot.empty.totalWatts == nil)
    }

    @Test func numberedCountersCountToo() {
        let w = rails([("CPU Energy", 20), ("MCPU0", 12), ("MCPU0DTL00", 3), ("AMCC0", 9), ("DCS0", 9), ("DRAM0", 4), ("FAB0", 2), ("ISP0", 1), ("GPU Energy", 6), ("GPU0", 5), ("GPU0_SRAM", 5), ("ANE0", 1), ("AVE0", 1), ("DISP0", 2), ("DISPEXT0", 2)]).watts(over: 2)
        #expect(w == .init(cpu: 10, gpu: 3, ane: 0.5, media: 0.5, dram: 2, display: 2, other: 1.5))
        #expect(rails([("CPU Energy", 20), ("DRAM", 4), ("ISP", 1), ("GPU", 6)]).watts(over: 2) == .init(cpu: 10, gpu: 3, dram: 2, other: 0.5))
    }

    @Test func anUltraAddsItsTwoHalves() {
        #expect(rails([("DIE_0_CPU Energy", 20), ("DIE_1_CPU Energy", 10)]).watts(over: 2)?.cpu == 15)
        #expect(rails([("CPU Energy", 30), ("DIE_0_CPU Energy", 20), ("DIE_1_CPU Energy", 10)]).watts(over: 2)?.cpu == 15)
    }
}
