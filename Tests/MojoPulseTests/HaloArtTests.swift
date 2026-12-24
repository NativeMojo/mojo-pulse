import AppKit
import SwiftUI
import Testing
@testable import AIModel
@testable import MojoPulse

/// The artwork beside a title has to agree with the words next to it.
@Suite @MainActor struct HaloArtTests {
    private func mac(_ percent: Int, plugged: Bool = true, charging: Bool = false, condition: String? = nil, falling: Bool = false) -> BatterySnapshot {
        BatterySnapshot(percent: percent, isCharging: charging, isPluggedIn: plugged, healthLabel: "Good", healthCondition: condition, timeToFullMinutes: nil, timeToEmptyMinutes: nil, healthPercent: 87, cycleCount: 208,
                        designCapacitymAh: nil, fullChargeCapacitymAh: nil, temperatureC: nil, voltageV: nil, adapterWatts: nil, adapterName: nil, fall: falling ? ChargeFall(since: Date(), from: 80, low: percent) : nil)
    }

    @Test func batteryLightsOneCellPerEighth() {
        let cells: [(Int, Int)] = [(100, 8), (97, 8), (79, 6), (50, 4), (30, 2), (8, 1), (1, 1), (0, 1)]
        for (percent, lit) in cells { #expect(HaloArt.battery(mac(percent, charging: true)).picture(dark: true) == "battery-calm-\(lit)-dark", "\(percent)%") }
    }

    @Test func batteryWarnsWhenThePageDoes() {
        #expect(HaloArt.battery(mac(79, charging: true)).tone == .calm)
        #expect(HaloArt.battery(mac(63, plugged: false)).tone == .calm)
        #expect(HaloArt.battery(mac(20, plugged: false)).tone == .watch)
        #expect(HaloArt.battery(mac(10, plugged: false)).tone == .serious)
        #expect(HaloArt.battery(mac(30, falling: true)).tone == .watch)
        #expect(HaloArt.battery(mac(8, falling: true)).tone == .serious)
        #expect(HaloArt.battery(mac(90, condition: "Service Battery")).tone == .watch)
        // Low, but charging: it is being dealt with.
        #expect(HaloArt.battery(mac(8, charging: true)).tone == .calm)
        #expect(HaloArt.battery(nil).picture(dark: false) == "battery-off-light")
    }

    @Test func thermalFollowsItsWords() {
        for (c, state) in [(41.0, ThermalState.nominal), (64, .fair), (79.9, .nominal), (80, .nominal), (97, .fair), (60, .serious), (99, .critical)] {
            let words = ThermalText.summary(c, state), tone = HaloArt.thermal(c, state).tone
            #expect((tone == .serious) == words.contains("slowed down"), "\(words)")
            #expect(tone != .calm || !words.lowercased().contains("hot"), "\(words)")
            #expect(tone != .watch || words.lowercased().contains("hot"), "\(words)")
        }
        #expect(HaloArt.thermal(nil, .nominal).tone == .off)
        #expect(HaloArt.thermal(nil, .critical).tone == .serious)
    }

    @Test func aiIsGrayUntilThereIsSomethingToSay() {
        func tone(_ running: Bool = true, blind: Bool = false, review: Int = 0, harmful: Bool = false) -> HaloArt.Tone { HaloArt.ai(running: running, blind: blind, review: review, harmful: harmful).tone }
        #expect(tone() == .calm)
        #expect(tone(false) == .off)
        #expect(tone(blind: true) == .off)
        #expect(tone(review: 1) == .watch)
        #expect(tone(review: 1, harmful: true) == .serious)
    }

    /// The line under the title must never say "Nothing unusual" beside a red or amber orb.
    @Test func harmfulPlacesAndOpenPortsCountAsThingsToReview() {
        func line(_ place: String, flagged: Bool) -> Line { Line(engine: "claude", via: nil, place: Place(name: place, sure: .company, flagged: flagged), info: RouteInfo(process: "claude", chain: ["claude"], first: Date())) }
        var s = AISample.snapshot()
        let base = AIFacts.toReview(s, oddities: [], allowed: Set(s.ports.map(\.port)))
        #expect(base == 0)
        s.lines += [line("Bad Host", flagged: true), line("Bad Host", flagged: true), line("Fine Host", flagged: false)]
        #expect(AIFacts.toReview(s, oddities: [], allowed: Set(s.ports.map(\.port))) == 1)
        let odd = AIOddity(ai: "claude", speaker: "Claude", via: nil, place: "Bad Host", sent: 1, minutes: 1, pid: 1, path: "/a", chain: [], started: Date())
        #expect(AIFacts.toReview(s, oddities: [odd], allowed: Set(s.ports.map(\.port))) == 1)
        s.ports = [OpenPort(engine: "claude", program: "node", port: 3000, thisMacOnly: false), OpenPort(engine: "claude", program: "node", port: 4000, thisMacOnly: true)]
        #expect(AIFacts.portNeedsLook(s, allowed: []))
        #expect(!AIFacts.portNeedsLook(s, allowed: [3000]))
        s.watchedSince = nil
        #expect(!AIFacts.portNeedsLook(s, allowed: []))
    }

    @Test func everyPictureShips() throws {
        var all: [HaloArt] = []
        for tone in HaloArt.Tone.allCases { all += (0...8).map { HaloArt(piece: .battery(cells: $0), tone: tone) } + [HaloArt(piece: .ai, tone: tone), HaloArt(piece: .thermal, tone: tone)] }
        let names = Set(all.flatMap { [$0.picture(dark: true), $0.picture(dark: false)] })
        for n in names { let i = HaloArtView.load(n); #expect(i != nil && abs(i!.size.width / i!.size.height - 1.5) < 0.01, "\(n)") }
        let files = try FileManager.default.contentsOfDirectory(atPath: "Resources/Art").filter { $0.hasSuffix(".webp") }
        #expect(Set(files.map { String($0.dropLast(5)) }) == names)
        #expect(try String(contentsOfFile: "Makefile", encoding: .utf8).contains("cp -R Resources/Art $(APP_BUNDLE)/Contents/Resources/"))
    }

    /// The header must fit the smallest window without cutting its line of text.
    @Test func smallWindowKeepsTheWords() {
        let page = PKPage("AI activity", "3 of 5 AI tools are using the internet. Nothing unusual.", art: HaloArt(piece: .ai, tone: .calm), tools: { Color.clear.frame(width: 176, height: 30) }) { Color.clear }
        let host = NSHostingView(rootView: page.frame(width: 642, height: 200).environmentObject(PulseRouter())); host.layoutSubtreeIfNeeded()
        #expect(host.fittingSize.width <= 642)
    }
}
