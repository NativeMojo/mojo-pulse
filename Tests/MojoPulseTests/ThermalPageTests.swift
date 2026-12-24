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
}
