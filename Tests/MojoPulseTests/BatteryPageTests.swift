import Foundation
import Testing
@testable import MojoPulse

@Suite("Battery page")
struct BatteryPageTests {
    private func mac(_ percent: Int = 79, charging: Bool = false, plugged: Bool = false, condition: String? = nil, full: Int? = nil, empty: Int? = nil, health: Int? = 87, cycles: Int? = 208) -> BatterySnapshot {
        BatterySnapshot(percent: percent, isCharging: charging, isPluggedIn: plugged, healthLabel: "Good", healthCondition: condition, timeToFullMinutes: full, timeToEmptyMinutes: empty, healthPercent: health, cycleCount: cycles,
                        designCapacitymAh: nil, fullChargeCapacitymAh: nil, temperatureC: nil, voltageV: nil, adapterWatts: nil, adapterName: nil)
    }
    private func part(_ title: String, _ percent: Int, charging: Bool = false) -> BatteryPart { BatteryPart(id: title, title: title, detail: "", percent: percent, charging: charging) }

    @Test func theSummaryNamesWhatIsLow() {
        #expect(BatteryText.summary(mac(), drawWatts: 5, parts: [part("Mouse", 80)]) == "This Mac is healthy. Nothing is running low.")
        #expect(BatteryText.summary(mac(), drawWatts: 5, parts: [part("Mouse", 9)]) == "This Mac is healthy. Mouse is running low.")
        #expect(BatteryText.summary(mac(6), drawWatts: 5, parts: [part("Mouse", 9)]) == "This Mac is healthy. This Mac and 1 more are running low.")
        #expect(BatteryText.summary(mac(), drawWatts: 5, parts: [part("Case", 9, charging: true)]).hasSuffix("Nothing is running low."))
    }

    @Test func unknownHealthIsNotCalledHealthy() {
        #expect(!BatteryText.summary(mac(health: nil), drawWatts: nil, parts: []).contains("healthy"))
        #expect(BatteryText.summary(mac(condition: "Service Battery"), drawWatts: nil, parts: []).contains("needs service"))
        #expect(BatteryText.summary(mac(health: 71), drawWatts: nil, parts: []).contains("worn"))
        #expect(BatteryText.summary(nil, drawWatts: nil, parts: []) == "This Mac has no battery.")
    }

    @Test func statsFollowThePowerSource() {
        #expect(BatteryText.stats(mac(charging: true, plugged: true, full: 52)).map(\.value) == ["79", "0:52", "87", "208"])
        #expect(BatteryText.stats(mac(empty: 185))[1].value == "3:05")
        #expect(BatteryText.stats(mac())[1].value == "Calculating")
        #expect(BatteryText.stats(mac(100, plugged: true)).map(\.label) == ["Fully charged", "Of original capacity", "Charge cycles"])
        #expect(BatteryText.stats(mac(health: nil, cycles: nil)).suffix(2).map(\.value) == ["Unknown", "Unknown"])
    }

    @Test func eachPartOfADeviceIsARow() {
        let now = Date()
        let d = PeripheralBatteryDevice(id: "a", name: "AirPods Pro", symbol: "airpodspro", modelName: "AirPods Pro", components: [.init(label: "Left", percent: 71, isCharging: false), .init(label: "Case", percent: 93, isCharging: true)], updatedAt: now.addingTimeInterval(-720), isEarbuds: true)
        let p = BatteryText.parts([d], now: now)
        #expect(p.map(\.title) == ["AirPods Pro, left", "AirPods Pro, case"])
        #expect(p[0].detail == "AirPods Pro, last heard from 12 min ago"); #expect(p[1].detail.contains("charging"))
        #expect(Set(p.map(\.id)).count == 2)
    }
}
