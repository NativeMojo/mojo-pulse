import SwiftUI

/// This Mac's battery, its last day, and every connected device that reports one.
struct BatteryPage: View {
    let s: PulseServices
    @ObservedObject private var system: SystemCollector
    @ObservedObject private var peripherals: PeripheralBatteryCollector
    @State private var day: [MetricRollupRow]?
    @State private var failed = false

    init(s: PulseServices) { self.s = s; _system = ObservedObject(wrappedValue: s.system); _peripherals = ObservedObject(wrappedValue: s.peripherals) }

    #if DEBUG
    private var battery: BatterySnapshot? { PreviewFakes.battery.map(\.mac) ?? system.current.battery }
    private var connected: [PeripheralBatteryDevice] { PreviewFakes.battery?.devices ?? peripherals.devices }
    private var access: PeripheralBatteryCollector.Access { PreviewFakes.battery?.access ?? peripherals.access }
    #else
    private var battery: BatterySnapshot? { system.current.battery }
    private var connected: [PeripheralBatteryDevice] { peripherals.devices }
    private var access: PeripheralBatteryCollector.Access { peripherals.access }
    #endif

    var body: some View {
        let parts = BatteryText.parts(connected)
        PKPage("Battery", BatteryText.summary(battery, drawWatts: system.current.engines.totalWatts, parts: parts), art: .battery(battery)) {
            if let b = battery {
                PKStats(BatteryText.stats(b))
                if let p = BatteryPowerText.make(b) { PKSection("Power right now", note: p.note) { power(p) } }
                chart(b)
            }
            if battery == nil, parts.isEmpty, access == .granted {
                PKEmpty("battery.0percent", "This Mac has no battery", "AirPods, keyboards, mice and trackpads show up here while they are connected.").fillsPKPage()
            } else {
                PKSection("Your devices") { PKCard { devices(parts) } }
            }
        }
        .task {
            #if DEBUG
            if let fake = PreviewFakes.batteryDay { day = fake; return }
            #endif
            while !Task.isCancelled {
                let rows = await ChartSlots.load([MetricHistoryStore.Key.batt], since: Date().addingTimeInterval(-86400), from: s.database)
                guard !Task.isCancelled else { return }
                failed = rows == nil
                if let rows { day = rows[MetricHistoryStore.Key.batt] ?? [] }
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    private func chart(_ b: BatterySnapshot) -> some View {
        let now = Date(), start = now.addingTimeInterval(-86400)
        let values = ChartSlots.values((day ?? []).map { .init($0.ts, $0.avg) }, now: .init(now, Double(b.percent)), span: 86400, count: 144, bridge: 2)
        // Where it began to fall although it was plugged in: that part is yellow.
        let fell = b.fall.map { min(max(0, Int($0.since.timeIntervalSince(start) / 600)), values.count - 2) }
        func line(_ color: Color, _ keep: (Int) -> Bool) -> ChartLine { ChartLine(values.enumerated().map { keep($0) ? $1 : nil }, color, from: start, to: now) }
        let lines = fell.map { at in [line(PK.green) { $0 <= at }, line(PK.amber) { $0 >= at }] } ?? [line(PK.green) { _ in true }]
        let drawn = ChartSlots.drawable(values), low = drawn ? lines.flatMap { $0.runs.joined() }.min { $0.y < $1.y } : nil
        return PKSection("Last 24 hours", note: low.map { "Lowest \(Int($0.y.rounded()))%, \(BatteryText.lowest(Date(timeIntervalSinceReferenceDate: $0.x), now: now))" } ?? "", beside: true) {
            if drawn || (day == nil && !failed) {
                ChartCard(spec: ChartSpec(lines: lines, span: 86400, end: now, top: 100, scale: [(1, "100%"), (0.5, "50%")], gap: "No readings"), name: "Battery level, past day", marks: ChartMark.even(PastSpan.day.ticks(now))) { "\(Int($0.rounded()))%" }
                if let f = b.fall { PKLegend([(PK.green, "Battery level"), (PK.amber, "Falling while plugged in, since \(AlertWords.moment(f.since, now: now, inSentence: true))")]).padding(.horizontal, 3) }
            } else {
                note(failed ? "Pulse could not read its saved history." : "Nothing saved yet. Pulse saves a reading every minute while it runs.")
            }
        }
    }

    @ViewBuilder private func power(_ p: BatteryPowerText) -> some View {
        PKCard {
            if p.bars.isEmpty { ForEach(p.rows.indices, id: \.self) { i in PKRow(p.rows[i].name, last: i == p.rows.count - 1) { Text(p.rows[i].value) } } } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(p.bars, id: \.name) { PowerBar(bar: $0, scale: p.scale) }
                    PKLegend(p.legend.map { ($0.source.color, $0.text) }).padding(.leading, PowerBar.lead + 14)
                    if let say = p.say {
                        Rectangle().fill(PK.line).frame(height: 1).padding(.top, 2)
                        Text(say).font(.system(size: 13)).foregroundStyle(PK.ink2).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 14)
            }
        }
    }

    @ViewBuilder private func devices(_ parts: [BatteryPart]) -> some View {
        switch access {
        case .granted:
            if parts.isEmpty { note("No connected device is reporting its battery.") }
            ForEach(parts) { p in
                PKRow(p.title, sub: p.detail, last: p.id == parts.last?.id) { PKTile("battery.75percent") } trail: {
                    PKMeter(fraction: Double(p.percent) / 100, warnAt: 2, color: p.percent <= 10 ? PK.red : p.percent <= 20 ? PK.amber : PK.green, height: 7).frame(width: 120).accessibilityHidden(true)
                    Text("\(p.percent)%").fontWeight(.bold).foregroundStyle(PK.ink).frame(width: 38, alignment: .trailing)
                }
                .accessibilityElement(children: .combine)
            }
        case .undetermined:
            PKRow("AirPods, keyboards and mice", sub: "Pulse needs Bluetooth access to read these. macOS asks once, and nothing leaves this Mac.", last: true) { PKTile("battery.75percent") } trail: {
                Button("Allow Bluetooth") { peripherals.requestAccess() }.buttonStyle(.pk)
            }
        case .denied:
            PKRow("AirPods, keyboards and mice", sub: "Bluetooth access is off for Pulse. Turn it on in System Settings, under Privacy & Security, Bluetooth.", last: true) { PKTile("battery.75percent") } trail: { EmptyView() }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 12.5)).foregroundStyle(PK.ink2).padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .haloSurface()
    }
}

/// The "Power right now" card, worked out from one reading.
struct BatteryPowerText: Equatable {
    enum Source { case charger, battery, shortfall
        var color: Color { switch self { case .charger: PK.down; case .battery: PK.green; case .shortfall: PK.amber } } }
    struct Bar: Equatable { let name: String, total: Int, parts: [Part]
        /// How long the empty track is, in watts.
        let room: Double }
    struct Part: Equatable { let source: Source, watts: Double }
    struct Key: Equatable { let source: Source, text: String }
    struct Row: Equatable { let name: String, value: String }
    var note = "", bars: [Bar] = [], legend: [Key] = [], rows: [Row] = [], say: String?
    var scale: Double { max(bars.map(\.room).max() ?? 1, 1) }

    static func make(_ b: BatterySnapshot) -> BatteryPowerText? {
        guard b.isPluggedIn else {
            guard let f = b.flow else { return nil }
            return BatteryPowerText(note: "Not plugged in", bars: [Bar(name: "Being used", total: Int(f.used.rounded()), parts: [Part(source: .battery, watts: f.used)], room: max(60, f.used))], legend: [Key(source: .battery, text: "From the battery")])
        }
        guard let f = b.flow, let given = f.incoming, !f.isMeasuring else {
            return BatteryPowerText(rows: [Row(name: "Charger", value: b.adapterWatts.map { "\($0) W" } ?? "Size not reported"), Row(name: "Coming in and being used", value: b.flow == nil ? "This Mac does not report it" : "Measuring")])
        }
        let i = Int(given.rounded()), u = Int(f.used.rounded()), short = u - i
        var out = BatteryPowerText(note: b.adapterWatts.map { "\($0) W charger" } ?? ""), room = max(given, Double(b.adapterWatts ?? 0))
        if short > 0 {
            out.bars = [Bar(name: "Coming in", total: i, parts: [Part(source: .charger, watts: given)], room: room),
                        Bar(name: "Being used", total: u, parts: [Part(source: .charger, watts: given), Part(source: .shortfall, watts: f.used - given)], room: f.used)]
            out.legend = [Key(source: .charger, text: "From the charger"), Key(source: .shortfall, text: "From the battery, \(short) W")]
            // Advice only once it has gone on long enough to matter.
            if b.fall != nil { out.say = "This Mac is using \(short) W more than it gets." + (ChargerAdvice.watts(using: max(f.used, b.fall?.used ?? 0), have: b.adapterWatts).map { " A charger of \($0) W or more would cover it." } ?? "") }
        } else {
            room = max(room, f.used)
            out.bars = [Bar(name: "Coming in", total: i, parts: [Part(source: .charger, watts: min(f.used, given))] + (short < 0 ? [Part(source: .battery, watts: given - f.used)] : []), room: room),
                        Bar(name: "Being used", total: u, parts: [Part(source: .charger, watts: f.used)], room: f.used)]
            out.legend = [Key(source: .charger, text: "Used by this Mac")] + (short < 0 ? [Key(source: .battery, text: "Into the battery, \(-short) W")] : [])
        }
        return out
    }
}

private struct PowerBar: View {
    static let lead: CGFloat = 92
    let bar: BatteryPowerText.Bar, scale: Double
    var body: some View {
        HStack(spacing: 14) {
            Text(bar.name).font(.system(size: 13, weight: .medium)).frame(width: Self.lead, alignment: .leading)
            GeometryReader { g in
                let w = g.size.width / scale
                HStack(spacing: 0) {
                    ForEach(bar.parts.indices, id: \.self) { i in
                        bar.parts[i].source.color.frame(width: max(0, bar.parts[i].watts * w - (i > 0 ? 2 : 0))).padding(.leading, i > 0 ? 2 : 0)
                    }
                }
                .frame(width: bar.room * w, height: 12, alignment: .leading).background(PK.track).clipShape(Capsule(style: .circular))
            }
            .frame(height: 12)
            Text("\(bar.total) W").font(.system(size: 13, weight: .bold)).monospacedDigit().frame(width: 48, alignment: .trailing)
        }
        .foregroundStyle(PK.ink).accessibilityElement(children: .ignore).accessibilityLabel(bar.name).accessibilityValue("\(bar.total) watts")
    }
}

/// One battery inside a device: a bud, the case, or a mouse's only one.
struct BatteryPart: Identifiable, Equatable {
    let id: String, title: String, detail: String, percent: Int, charging: Bool
}

enum BatteryText {
    static func parts(_ devices: [PeripheralBatteryDevice], now: Date = Date()) -> [BatteryPart] {
        devices.flatMap { d in
            d.components.map { c in
                var detail = d.modelName ?? "Connected"
                if c.isCharging { detail += ", charging" }
                if let at = d.updatedAt {
                    let min = Int(now.timeIntervalSince(at) / 60)
                    if min >= 90 { detail += ", last heard from \(min / 60) hours ago" } else if min >= 5 { detail += ", last heard from \(min) min ago" }
                }
                return BatteryPart(id: "\(d.id).\(c.id)", title: c.label.map { "\(d.name), \($0.lowercased())" } ?? d.name, detail: detail, percent: c.percent, charging: c.isCharging)
            }
        }
    }

    /// The page's one line: this Mac's battery first, then what is running low.
    static func summary(_ b: BatterySnapshot?, drawWatts: Double?, parts: [BatteryPart]) -> String {
        var said: [String] = []
        if let f = b?.fall {
            said.append(f.used == nil ? "The battery is running down even though this Mac is plugged in." : "Your charger can't keep up, so the battery is running down.")
        } else if let b {
            if b.needsService { said.append("macOS says this Mac's battery needs service.") }
            else if let h = b.healthPercent { said.append(h < 80 ? "This Mac's battery is worn, which is normal with age." : "This Mac is healthy.") }
        } else { said.append("This Mac has no battery.") }
        var low = [String]()
        if let b, !b.isPluggedIn, b.percent <= 10 { low.append("This Mac") }
        // Low but on its way up is not "running low", and not fine either.
        let quiet = b.map { $0.fall != nil || ($0.isPluggedIn && $0.percent <= 20) } ?? false
        // A charging part is already being dealt with.
        low += parts.filter { $0.percent <= 20 && !$0.charging }.map(\.title)
        if let first = low.first { said.append(low.count == 1 ? "\(first) is running low." : "\(first) and \(low.count - 1) more are running low.") }
        else if let b, !b.isPluggedIn, let w = drawWatts, w >= 25 { said.append("It is draining fast right now.") }
        else if !quiet, b != nil || !parts.isEmpty { said.append("Nothing is running low.") }
        return said.joined(separator: " ")
    }

    static func stats(_ b: BatterySnapshot) -> [PKStat] {
        var out = [PKStat("\(b.percent)", "%", b.fall != nil ? "Plugged in, losing charge" : b.isCharging ? "Charging" : !b.isPluggedIn ? "On battery" : b.percent >= 100 ? "Fully charged" : "Plugged in, not charging")]
        // macOS needs a few minutes on a new power source before it has a time.
        if let f = b.fall { out.append(PKStat(f.minutesLeft.map(clock) ?? "Calculating", "", "Until empty")) }
        else if b.isCharging { out.append(PKStat(b.timeToFullMinutes.map(clock) ?? "Calculating", "", "Until full")) }
        else if !b.isPluggedIn { out.append(PKStat(b.timeToEmptyMinutes.map(clock) ?? "Calculating", "", "Until empty")) }
        out.append(b.healthPercent.map { PKStat("\($0)", "%", "Of original capacity") } ?? PKStat("Unknown", "", "Of original capacity"))
        out.append(PKStat(b.cycleCount.map { $0.formatted() } ?? "Unknown", "", "Charge cycles"))
        return out
    }

    static func clock(_ minutes: Int) -> String { "\(minutes / 60):" + String(format: "%02d", minutes % 60) }

    /// "right now", "at 2:40 AM", "yesterday at 11:10 PM".
    static func lowest(_ d: Date, now: Date) -> String { now.timeIntervalSince(d) < 600 ? "right now" : Calendar.current.isDate(d, inSameDayAs: now) ? "at \(NetText.clock(d))" : NetText.inSentence(d, now: now) }
}
