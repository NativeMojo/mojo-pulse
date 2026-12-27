import Foundation
import SwiftUI
import Testing
@testable import MojoPulse

@Suite("Smooth charts") @MainActor
struct SmoothChartTests {
    /// 2026-06-10, a Wednesday, 3 PM here.
    private let now = Calendar.current.date(from: DateComponents(year: 2026, month: 6, day: 10, hour: 15))!
    private let bumpy: [Double] = [3, 40, 41, 5, 5, 90, 4, 60, 61, 62, 10, 0, 0, 33, 80, 12]
    private func p(_ v: [Double]) -> [CGPoint] { v.enumerated().map { CGPoint(x: Double($0), y: $1) } }
    private func samples(_ v: [Double], every: Double = 2) -> [MetricSample] { v.enumerated().map { MetricSample(timestamp: now.addingTimeInterval(Double($0) * every), value: $1) } }

    @Test("The line never says more or less than was read", arguments: [true, false])
    func withinReadings(exact: Bool) {
        let line = Curve.silk(p(bumpy), exact: exact)
        for x in stride(from: 0.0, through: 15, by: 0.05) { let v = Curve.value(line, at: x)!; #expect(v >= 0 && v <= 90) }
        #expect(line.first == CGPoint(x: 0, y: 3) && line.last == CGPoint(x: 15, y: 12))
        #expect(zip(line, line.dropFirst()).allSatisfy { $0.x < $1.x })
    }

    @Test("A saved peak keeps its height, and a flat line stays flat")
    func peaks() {
        let line = Curve.silk(p([10, 10, 10, 80, 10, 10, 10]), exact: true)
        #expect(line.map(\.y).max()! > 65)
        #expect(Curve.silk(p(Array(repeating: 7, count: 9)), exact: true).allSatisfy { abs($0.y - 7) < 1e-9 })
        #expect(Curve.silk(p([4, 6]), exact: true) == p([4, 6]))
    }

    @Test("Pointing says what is drawn")
    func valueOnTheLine() {
        let line = Curve.silk(p(bumpy), exact: true), path = Curve.line(line)
        // Points of the drawn path itself, and the value given for that place.
        for share in stride(from: 0.02, to: 1, by: 0.049) {
            let end = path.trimmedPath(from: 0, to: share).currentPoint!, said = Curve.value(line, at: end.x)!
            #expect(abs(said - end.y) < 1.5, "at \(end.x)")
        }
        #expect(Curve.value(line, at: -0.1) == nil && Curve.value(line, at: 15.1) == nil && Curve.value([], at: 0) == nil)
    }

    @Test("Time without readings is a gap, not a line")
    func gaps() {
        let line = ChartLine([1, 2, 3, nil, nil, nil, 5, 6, nil, 9], .blue, from: now, to: now.addingTimeInterval(900))
        #expect(line.runs.count == 3 && line.isDrawable)
        #expect(line.value(at: now.addingTimeInterval(400)) == nil && line.value(at: now.addingTimeInterval(600)) == 5)
        #expect(!ChartLine([nil, 4, nil, 5], .blue, from: now, to: now.addingTimeInterval(300)).isDrawable)
        #expect(ChartLine([], .blue, from: now, to: now).runs.isEmpty)
        let walk = [0.0, 5, 11, 60, 65].map { MetricSample(timestamp: now.addingTimeInterval($0), value: $0) }
        #expect(ChartLine(readings: walk, .blue, join: 15).runs.count == 2)
    }

    @Test("A live line keeps its shape when the next reading comes", arguments: [(2.0, 5.0, 2.0), (4, 10, 2), (4, 10, 3)])
    func noJumps(step: Double, lag: Double, every: Double) {
        let all = samples((0..<90).map { bumpy[($0 * 7) % bumpy.count] }, every: every)
        for n in stride(from: 40, to: 89, by: 3) {
            // Just before and just after reading n, up to the right edge that is seen then.
            // 0.05 of 100 is less than a tenth of a pixel.
            let edge = all[n].timestamp.addingTimeInterval(-lag), a = ChartLine(live: Array(all[..<n]), .blue, step: step, join: 20), b = ChartLine(live: Array(all[...n]), .blue, step: step, join: 20)
            for back in stride(from: 0.0, to: 30, by: 0.7) {
                let at = edge.addingTimeInterval(-back); #expect(abs((a.value(at: at) ?? -1) - (b.value(at: at) ?? -1)) < 0.05, "reading \(n), \(back) s before the edge")
            }
        }
    }

    @Test("A line ends at the number beside it")
    func endsNow() {
        let points = (0..<120).map { ChartSlots.Point(now.addingTimeInterval(Double($0 - 119) * 60), 20) }
        let v = ChartSlots.values(points, now: .init(now, 74), span: 7200, count: 120, bridge: 2)
        #expect(v.count == 120 && v.last == 74 && v[60] == 20)
        #expect(ChartLine(v, .blue, from: now.addingTimeInterval(-7200), to: now).value(at: now) == 74)
    }

    @Test("Places on the chart and moments match, also with upload below the line")
    func plan() {
        let line = ChartLine([1, 2], .blue, from: now.addingTimeInterval(-60), to: now), up = ChartLine([1, 1], .purple, from: now.addingTimeInterval(-60), to: now, below: true)
        let size = CGSize(width: 600, height: 120), one = ChartPlan(ChartSpec(lines: [line], span: 60, end: now, top: 100), size, end: now), two = ChartPlan(ChartSpec(lines: [line, up], span: 60, end: now, top: 100), size, end: now)
        #expect(one.x(now) == 600 && one.x(now.addingTimeInterval(-60)) == 0 && abs(one.date(150).timeIntervalSince(now) + 45) < 0.001 && one.date(9000) == now)
        #expect(one.y(0) == 119 && one.y(100) == 14 && one.y(500) == 2 && one.y(-3) == 119)
        #expect(two.y(0) == 83 && two.y(100) == 14 && two.y(0, below: true) == 83)
        // The most upload that is promised to fit does fit.
        #expect(two.y(100 / ChartSpec.mirror, below: true) <= 118)
    }

    @Test("Fewer pictures a second on slow charts, never none")
    func rate() {
        func r(_ w: CGFloat, _ s: TimeInterval) -> Double { SmoothChart.rate(w, over: s, lowPower: false) }
        #expect(r(650, 300) < 10 && r(120, 7200) == 4 && r(2000, 10) == 24 && r(318, 60) < 11 && SmoothChart.rate(2000, over: 10, lowPower: true) == 4)
    }

    @Test("A clock that is set back does not break the chart")
    func clockSetBack() {
        let all = (0..<40).map { MetricSample(timestamp: now.addingTimeInterval(Double($0) * 3 - ($0 > 20 ? 700 : 0)), value: Double($0)) }
        for step in [1.0, 2, 5] {
            let l = ChartLine(live: all, .blue, step: step, join: 12); #expect(l.runs.allSatisfy { r in zip(r, r.dropFirst()).allSatisfy { $0.x < $1.x } } && l.runs.count == 2)
            for back in stride(from: -800.0, through: 200, by: 7) { let plan = ChartPlan(ChartSpec(lines: [l], span: 60, top: 50), CGSize(width: 300, height: 60), end: now.addingTimeInterval(back)); for r in l.runs { _ = plan.points(r, below: false) } }
        }
    }

    @Test("The words of a moment")
    func words() {
        let clean = { (s: String) in s.replacingOccurrences(of: "\u{202f}", with: " ") }
        #expect(clean(ChartWords.moment(now, span: 300, now: now)) == "3:00:00 PM" && clean(ChartWords.moment(now, span: 7200, now: now)) == "3:00 PM")
        #expect(clean(ChartWords.moment(now, span: 604_800, now: now)) == "Wed, 3 PM")
        #expect(clean(ChartWords.at(now, span: 7200, now: now)) == "at 3:00 PM" && clean(ChartWords.at(now, span: 604_800, now: now)) == "Wed, 3 PM")
        #expect(clean(ChartWords.note(now, span: 7200, band: nil, isRead: false, now: now)) == "No readings, 3:00 PM" && clean(ChartWords.note(now, span: 7200, band: "Slow", isRead: true, now: now)) == "Slow, 3:00 PM")
    }

    @Test("The times under a chart")
    func marks() {
        #expect(ChartMark.past(300).map(\.text) == ["5 min ago", "4 min", "3 min", "2 min", "1 min", "now"])
        #expect(ChartMark.past(7200, now: now).map(\.at) == [0, 0.25, 0.5, 0.75, 1])
        for h in 0..<24 {
            let m = ChartMark.past(604_800, now: Calendar.current.date(byAdding: .hour, value: h, to: now)!)
            #expect(m.last == ChartMark(at: 1, text: "now") && (6...8).contains(m.count) && m.dropLast().allSatisfy { $0.at >= 0 && $0.at < 0.89 } && Set(m.map(\.text)).count >= m.count - 1)
        }
    }

    @Test("Room for heat, and numbers beside their unit")
    func smallThings() {
        #expect(ThermalText.top(61) == 105 && ThermalText.top(100) == 105 && ThermalText.top(103) == 110 && ThermalText.top(112) == 120)
        #expect(PerformanceText.split("46.5 GB") == ("46.5", "GB") && PerformanceText.split("12%") == ("12%", ""))
        #expect(BatteryText.lowest(now.addingTimeInterval(-60), now: now) == "right now")
    }
}
