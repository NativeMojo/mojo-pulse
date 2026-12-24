import SwiftUI

/// How warm this Mac is, whether macOS is slowing it down, and what makes the heat.
struct ThermalPage: View {
    let s: PulseServices
    @StateObject private var model = ThermalDetailModel()
    @State private var hour: [MetricRollupRow]?
    @State private var showsSensors = false
    @State private var settled = false
    @State private var width: CGFloat = 900

    init(s: PulseServices) { self.s = s }

    var body: some View {
        #if DEBUG
        let r = PreviewFakes.thermal ?? model.readout
        #else
        let r = model.readout
        #endif
        PKPage("Thermal", ThermalText.summary(r.headlineTempC, model.thermalState), art: .thermal(r.headlineTempC, model.thermalState)) {
            if r.sensors.isEmpty, r.fans.isEmpty {
                PKEmpty("thermometer.medium", "No temperature readings", "This Mac does not share its sensors with apps. Pulse can still tell when macOS slows it down to cool off.")
            } else {
                stats(ThermalText.stats(r))
                PKSection("CPU temperature") { if let c = r.cpuTempC { chart(c) } else { note("This Mac does not report its CPU temperature.") } }
            }
            heat
            if !r.sensors.isEmpty { sensors(r.sensors) }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onAppear { model.stop(); model.start() }
        .onDisappear { model.stop() }
        .task { try? await Task.sleep(for: .seconds(4)); settled = true }
        .task {
            while !Task.isCancelled {
                let rows = await ChartSlots.load([MetricHistoryStore.Key.temp], since: Date().addingTimeInterval(-3600), from: s.database)
                guard !Task.isCancelled else { return }
                hour = rows?[MetricHistoryStore.Key.temp] ?? []
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    /// Two lines when the window is too narrow for one, as the design wraps.
    @ViewBuilder private func stats(_ all: [PKStat]) -> some View {
        if width < 700, all.count > 4 { VStack(alignment: .leading, spacing: 14) { PKStats(Array(all.prefix(4))); PKStats(Array(all.dropFirst(4))) } } else { PKStats(all) }
    }

    @ViewBuilder private func chart(_ current: Double) -> some View {
        let now = Date(), points = (hour ?? []).map { ChartSlots.Point($0.ts, $0.avg) } + [.init(now, current)]
        let values = ChartSlots.values(points, from: now.addingTimeInterval(-3600), to: now, count: 60, bridge: 2)
        if ChartSlots.drawable(values) || hour == nil {
            let top = (values.compactMap { $0 }.max() ?? 0) > 88 ? 110.0 : 90
            PKChart(series: [.init(values, PK.amber)], top: top, topLabel: "\(Int(top)) °C", ticks: ["1 hour ago", "now"], height: 120)
        } else {
            note("Pulse has just started recording this. The line fills in over the next hour.")
        }
    }

    private var heat: some View {
        let e = model.engines, shares = ThermalText.shares(e), total = e.totalWatts
        return PKSection("Where the heat comes from", note: total.map { "\(Int($0.rounded())) W in total" } ?? "") {
            if let total, total > 0 {
                PKCard {
                    VStack(alignment: .leading, spacing: 8) {
                        GeometryReader { g in
                            let drawn = shares.filter { $0.watts >= 0.5 }, room = g.size.width - CGFloat(max(0, drawn.count - 1)) * 2, sum = drawn.reduce(0) { $0 + $1.watts }
                            HStack(spacing: 2) { ForEach(drawn) { Rectangle().fill($0.color).frame(width: max(2, room * $0.watts / max(sum, 0.1))) } }
                        }
                        .frame(height: 14).background(PK.track).clipShape(Capsule()).accessibilityHidden(true)
                        PKLegend(shares.map { ($0.color, "\($0.name) \(Int($0.watts.rounded())) W") })
                    }
                    .padding(14)
                }
            } else {
                note(settled ? "This Mac does not report how much power each part uses." : "Reading")
            }
        }
    }

    private func sensors(_ all: [ThermalReadout.Sensor]) -> some View {
        PKCard {
            Button { showsSensors.toggle() } label: {
                PKRow("All sensors", last: !showsSensors) { Text("\(all.count)"); PKIcon(showsSensors ? "chevron.down" : "chevron.right", size: 10).foregroundStyle(PK.ink3) }
            }
            .buttonStyle(PKRowButtonStyle()).accessibilityValue(showsSensors ? "Open" : "Closed")
            if showsSensors { ForEach(all) { PKRow($0.name, "\(Int($0.celsius.rounded())) °C", last: $0.id == all.last?.id) } }
        }
    }

    private func note(_ text: String) -> some View {
        PKCard { Text(text).font(.system(size: 12.5)).foregroundStyle(PK.ink2).padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading) }
    }
}

enum ThermalText {
    struct Share: Identifiable { let name: String, color: Color, watts: Double; var id: String { name } }

    /// Fixed order, so the bar's parts grow and shrink in place.
    static func shares(_ e: EngineSnapshot) -> [Share] {
        [Share(name: "CPU", color: PK.down, watts: e.cpuWatts ?? 0),
         Share(name: "Memory and the rest", color: PK.hex(0x93a6ba), watts: [e.dramWatts, e.displayWatts, e.otherWatts, e.mediaWatts].compactMap { $0 }.reduce(0, +)),
         Share(name: "GPU", color: PK.teal, watts: e.gpuWatts ?? 0),
         Share(name: "Neural Engine", color: PK.up, watts: e.aneWatts ?? 0)]
    }

    /// Where "Warm" becomes "Hot", in words and in the artwork.
    static let hot = 80.0

    /// Apple silicon idles near 40 °C and works normally up to the 90s.
    static func summary(_ celsius: Double?, _ state: ThermalState) -> String {
        let speed = switch state {
        case .nominal, .fair: "not slowing down"
        case .serious: "slowed down to cool off"
        case .critical: "slowed down a lot to cool off"
        }
        guard let celsius else { return speed.prefix(1).uppercased() + speed.dropFirst() }
        return "\(celsius >= 95 ? "Very hot" : celsius >= hot ? "Hot" : celsius >= 50 ? "Warm" : "Cool"), \(speed)"
    }

    static func stats(_ r: ThermalReadout) -> [PKStat] {
        var out: [PKStat] = []
        func add(_ c: Double?, _ label: String) { if let c { out.append(PKStat("\(Int(c.rounded()))", "°C", label)) } }
        add(r.cpuTempC, "CPU"); add(r.hottest?.celsius, "Hottest sensor"); add(r.batteryTempC, "Battery"); add(r.ssdTempC, "SSD")
        if r.fans.isEmpty { out.append(PKStat("None", "", "Fans found")) }
        for f in r.fans { out.append(PKStat(f.rpm.formatted(), "rpm", r.fans.count > 1 ? "Fan \(f.index + 1)" : "Fan")) }
        return out
    }
}
