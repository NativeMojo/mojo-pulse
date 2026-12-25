import Foundation

/// What one app used in one hour. The row without an app is the whole Mac.
struct AppHour: Equatable, Sendable {
    var at: Date, app: String, name: String, path: String
    /// Cores times seconds, and bytes times seconds.
    var cpu = 0.0, memory = 0.0
    /// Seconds in which it used at least a quarter of a core.
    var busy = 0.0, most = 0.0
    /// How long Pulse was looking in this hour.
    var seconds = 0.0
}

/// Adds up every reading per hour and app, and keeps seven days on this Mac.
@MainActor final class TopHistory {
    nonisolated static let busyFrom = 25.0, days = 7, many = 20
    /// Readings further apart than this say nothing about the time between them:
    /// the Mac was asleep, or Pulse was not running.
    nonisolated static let longest: TimeInterval = 60
    private let database: Database?, calendar: Calendar
    private var hour: Date?, apps: [String: AppHour] = [:], mac = AppHour(at: .distantPast, app: "", name: "", path: ""), last: Date?, saved = Date.distantPast, dirty = false

    init(database: Database?, now: Date = Date(), calendar: Calendar = .current) {
        self.database = database; self.calendar = calendar
        // Carry on with this hour where the last run stopped.
        let h = Self.hour(now, calendar); begin(h)
        for r in (try? database?.fetchAppHours(since: h)) ?? [] where r.at == h { if r.app.isEmpty { mac = r } else { apps[r.app] = r } }
    }

    nonisolated static func hour(_ d: Date, _ c: Calendar) -> Date { c.dateInterval(of: .hour, for: d)?.start ?? Date(timeIntervalSince1970: (d.timeIntervalSince1970 / 3600).rounded(.down) * 3600) }
    private func begin(_ h: Date) { hour = h; apps = [:]; mac = AppHour(at: h, app: "", name: "", path: "") }

    func take(_ s: ProcessSnapshot, memory used: UInt64) {
        guard s.sampled, let now = s.sampledAt else { return }
        defer { last = now }
        guard let last, now > last, now.timeIntervalSince(last) <= Self.longest else { return }
        let gap = now.timeIntervalSince(last), h = Self.hour(now, calendar)
        if h != hour { save(); begin(h); prune(now) }
        for a in s.apps where a.cpu >= 0.1 || a.memory >= 50_000_000 {
            var r = apps[a.id] ?? AppHour(at: h, app: a.id, name: a.name, path: a.path)
            r.cpu += a.cpu / 100 * gap; r.memory += Double(a.memory) * gap; r.most = max(r.most, Double(a.memory)); r.seconds += gap; if a.cpu >= Self.busyFrom { r.busy += gap }
            apps[a.id] = r
        }
        mac.cpu += s.totalCPUPercent / 100 * gap; mac.memory += Double(used) * gap; mac.most = max(mac.most, Double(used)); mac.seconds += gap; if s.totalCPUPercent >= Self.busyFrom { mac.busy += gap }
        dirty = true
        if now.timeIntervalSince(saved) >= 120 { save(); saved = now }
    }

    /// The biggest ones of each kind. The others stay in the total.
    nonisolated static func worth(_ all: [AppHour]) -> [AppHour] {
        let cpu = all.sorted { $0.cpu > $1.cpu }.prefix(many), names = Set(cpu.map(\.app))
        return cpu + all.sorted { $0.memory > $1.memory }.prefix(many).filter { !names.contains($0.app) }
    }
    func save() { guard dirty, let hour else { return }; dirty = false; try? database?.saveAppHours([mac] + Self.worth(Array(apps.values)), at: hour) }
    private func prune(_ now: Date) { if let from = calendar.date(byAdding: .day, value: -Self.days, to: Self.hour(now, calendar)) { try? database?.pruneAppHours(before: from) } }

    /// Everything kept, with what this hour has so far.
    func read() async -> [AppHour] { save(); guard let database else { return [] }; return await Task.detached(priority: .userInitiated) { (try? database.fetchAppHours(since: .distantPast)) ?? [] }.value }
}

/// Hours side by side, by app, ready to draw.
struct TopHours: Equatable, Sendable {
    enum What: Hashable, Sendable { case cpu, memory }
    enum Span: Hashable, Sendable { case today, yesterday, week }
    struct Bar: Equatable, Sendable { var at: Date, parts: [Double], total: Double, seconds: Double }
    struct App: Equatable, Sendable { var id: String, name: String, path: String }
    /// One app in the chosen hour.
    struct Line: Equatable, Sendable, Identifiable { let app: App?; let value: Double, text: String; var id: String { app?.id ?? "" } }

    var what = What.cpu, span = Span.today, bars: [Bar] = []
    /// The biggest first. The last part of every bar is what the others used.
    var apps: [App] = []
    var top = 1.0, ticks: [Double] = []
    /// The hour with the most in it.
    var busiest: Int?
    /// When the first hour was kept.
    var since: Date?

    static func hours(_ span: Span, now: Date, calendar c: Calendar) -> [Date] {
        let today = c.startOfDay(for: now), from = c.date(byAdding: .day, value: span == .today ? 0 : span == .yesterday ? -1 : 1 - TopHistory.days, to: today)!, to = c.date(byAdding: .day, value: span == .yesterday ? 0 : 1, to: today)!
        var out: [Date] = [], at = from; while at < to { out.append(at); at = at.addingTimeInterval(3600) }
        return out.map { TopHistory.hour($0, c) }
    }

    static func make(_ rows: [AppHour], _ what: What, _ span: Span, now: Date, calendar c: Calendar = .current) -> TopHours {
        func amount(_ r: AppHour) -> Double { what == .cpu ? r.cpu : r.memory }
        let hours = hours(span, now: now, calendar: c), shown = Set(hours), mine = rows.filter { shown.contains($0.at) }
        var sums: [String: (Double, AppHour)] = [:]; for r in mine where !r.app.isEmpty { sums[r.app] = ((sums[r.app]?.0 ?? 0) + amount(r), r) }
        let best = sums.values.sorted { ($0.0, $1.1.app) > ($1.0, $0.1.app) }.prefix(4).map(\.1), by = Dictionary(grouping: mine, by: \.at)
        let bars = hours.map { h -> Bar in
            let here = by[h] ?? []; guard let whole = here.first(where: \.app.isEmpty), whole.seconds > 0 else { return Bar(at: h, parts: Array(repeating: 0, count: best.count + 1), total: 0, seconds: 0) }
            let parts = best.map { b in here.first { $0.app == b.app }.map { amount($0) / whole.seconds } ?? 0 }, total = max(amount(whole) / whole.seconds, parts.reduce(0, +))
            return Bar(at: h, parts: parts + [total - parts.reduce(0, +)], total: total, seconds: whole.seconds)
        }
        let most = bars.map(\.total).max() ?? 0, scale = what == .cpu ? 1.0 : 1_073_741_824, high = max(most / scale, what == .cpu ? 0.9 : 1), step = step(high)
        // A few minutes say little about an hour.
        let fair = bars.indices.filter { bars[$0].seconds >= 300 }, any = fair.isEmpty ? bars.indices.filter { bars[$0].seconds > 0 } : fair
        return TopHours(what: what, span: span, bars: bars, apps: best.map { App(id: $0.app, name: $0.name, path: $0.path) }, top: high * 1.055 * scale, ticks: stride(from: 0, through: high * 1.055, by: step).map { $0 * scale }, busiest: any.max { bars[$0].total < bars[$1].total }, since: rows.map(\.at).min())
    }
    /// Three or four lines with round numbers.
    static func step(_ high: Double) -> Double {
        let rough = high / 3, p = pow(10, floor(log10(rough)))
        return ([1, 2, 3, 5, 10] as [Double]).min { abs($0 * p - rough) < abs($1 * p - rough) }! * p
    }

    /// What was behind one hour.
    static func lines(_ rows: [AppHour], at h: Date, _ what: What) -> [Line] {
        let here = rows.filter { $0.at == h }; guard let whole = here.first(where: \.app.isEmpty), whole.seconds > 0 else { return [] }
        let floor = what == .cpu ? 0.05 : 50_000_000, all = here.filter { !$0.app.isEmpty }.map { ($0, (what == .cpu ? $0.cpu : $0.memory) / whole.seconds) }.sorted { ($0.1, $1.0.app) > ($1.1, $0.0.app) }.prefix(5).filter { $0.1 >= floor }
        let rest = (what == .cpu ? whole.cpu : whole.memory) / whole.seconds - all.reduce(0) { $0 + $1.1 }
        return all.map { r, v in Line(app: App(id: r.app, name: r.name, path: r.path), value: v, text: what == .cpu ? busy(r.busy, of: whole.seconds) : r.most > v * 1.1 ? "At most \(TopWords.size(UInt64(r.most)))" : "") } + (rest >= floor ? [Line(app: nil, value: rest, text: "")] : [])
    }
    static func busy(_ s: Double, of all: Double) -> String { s < 60 ? "" : s >= all * 0.95 ? all >= 3300 ? "All hour" : "All the time" : "Busy for \(AlertWords.span(s))" }

    static func value(_ v: Double, _ what: What) -> String { what == .memory ? TopWords.size(UInt64(max(0, v))) : v < 0.05 ? "0 cores" : "\(String(format: "%.1f", v)) cores" }

    /// "Mostly Xcode, which kept 6 of your 18 cores busy."
    static func story(_ lines: [Line], total: Double, _ what: What, cores: Int, memory: UInt64) -> String {
        guard let one = lines.first, let app = one.app else { return "Nothing worked hard." }
        if what == .memory { return "\(app.name) held the most, \(TopWords.size(UInt64(one.value)).replacingOccurrences(of: " GB", with: "")) of your \(TopWords.whole(memory))." }
        if total < max(0.3, Double(cores) * 0.02) { return "A quiet hour. Nothing worked hard." }
        func kept(_ v: Double) -> String { v < 0.95 ? "\(Int((v * 10).rounded()) * 10)% of one core" : "\(v >= 3 ? "\(Int(v.rounded()))" : TopWords.cores(v)) of your \(cores) cores" }
        return one.value >= total * 0.45 ? "Mostly \(app.name), which kept \(kept(one.value)) busy." : "Spread over several apps. Together they kept \(kept(total)) busy."
    }

    static func clock(_ d: Date, _ c: Calendar) -> String { var f = Date.FormatStyle(date: .omitted, time: .omitted).hour(.defaultDigits(amPM: .abbreviated)); f.timeZone = c.timeZone; return d.formatted(f) }
    /// "2 PM to 3 PM", with the day when it is not today.
    static func title(_ h: Date, now: Date, calendar c: Calendar = .current) -> String {
        let end = h.addingTimeInterval(3600), hours = now < end ? "\(clock(h, c)) until now" : "\(clock(h, c)) to \(clock(end, c))"
        if c.isDate(h, inSameDayAs: now) { return hours }
        if let y = c.date(byAdding: .day, value: -1, to: now), c.isDate(h, inSameDayAs: y) { return "Yesterday, \(hours)" }
        var f = Date.FormatStyle(date: .omitted, time: .omitted).weekday(.wide); f.timeZone = c.timeZone; return "\(h.formatted(f)), \(hours)"
    }
    /// Said when Pulse saw only a part of the hour.
    static func part(_ seconds: Double, _ h: Date, now: Date) -> String? { now < h.addingTimeInterval(3600) || seconds >= 45 * 60 || seconds <= 0 ? nil : "Pulse saw \(AlertWords.span(seconds)) of this hour. Your Mac was asleep for the rest, or Pulse was not running." }
}
