import Foundation
import Testing
@testable import MojoPulse

/// Plays a copy of a real alert history through today's rules and prints what the
/// user would have been told. Needs a copy: PULSE_REPLAY=/path/to/copy.sqlite3.
@MainActor
struct AlertReplay {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PULSE_REPLAY"] != nil))
    func realHistory() throws {
        let db = try Database.open(at: URL(fileURLWithPath: ProcessInfo.processInfo.environment["PULSE_REPLAY"]!))
        let clock = ContinuousClock()
        var rows: [IncidentRecord] = []
        let read = try clock.measure { rows = try db.fetchRecentIncidents(limit: 100_000).reversed() }
        var full: AlertMemory!
        let load = clock.measure { full = AlertMemory(load: { (rows.reversed(), [:]) }) }
        print("read \(rows.count) in \(read), learn in \(load), failed \(full.failed)")

        let memory = AlertMemory(), judge = AlertJudge(memory: memory)
        var open: [String: (id: UUID, start: Date, end: Date, told: Bool)] = [:]
        var told: [String: [Date]] = [:], quiet: [String: Int] = [:], day: [String: Int] = [:], names: [String: [String: Int]] = [:]
        let detector = ["cpu.sustained": "load", "memory": "load", "swap": "load", "thermal": "load", "network.offline": "internet", "network.degrade": "internet"]
        for r in rows where !["network.speedtest", "network.egress.change", "engine.neural"].contains(r.templateKey) {
            // Red alarms that the checks themselves no longer raise.
            if r.templateKey == "security.riskyNetwork.arp" || r.templateKey == "network.lan.gatewayMAC" || r.templateKey == "security.connFlagged" { quiet["fixed check", default: 0] += 1; continue }
            if r.templateKey == "security.impersonation", r.context["path"]?.contains("/ms-playwright/") == true { quiet["fixed check", default: 0] += 1; continue }
            if r.templateKey == "event.crash", r.context["path"]?.hasPrefix("/Volumes/VOLUME") == true { quiet["fixed check", default: 0] += 1; continue }
            let key = AlertSubject.key(template: r.templateKey, signature: r.signature, context: r.context)
            let end = r.endedAt ?? r.startedAt, gap = AlertSubject.gap(key)
            let same = open[key].flatMap { r.startedAt.timeIntervalSince($0.end) <= gap && !key.hasPrefix("restart") ? $0 : nil }
            var c = r.context
            let id = same?.id ?? r.id
            let d = detector.first { r.templateKey.hasPrefix($0.key) }?.value ?? r.detectorID
            func incident() -> Incident {
                Incident(id: id, category: r.category, severity: r.severity, detectorID: d, templateKey: r.templateKey, context: c, signature: d == "load" || d == "internet" ? d : r.signature, startedAt: same?.start ?? r.startedAt)
            }
            var t = r.startedAt, was = same?.told ?? false, why = ""
            if same == nil, judge.verdict(for: incident(), now: t) != .drop { judge.opened(incident()) }
            while true {
                let v = judge.verdict(for: incident(), now: t)
                if case .tell = v { if !was { was = true; told[r.templateKey, default: []].append(t); names[r.templateKey, default: [:]][String(key.suffix(60)), default: 0] += 1 }; c["quiet"] = nil; c["told"] = "1" }
                if case .quiet(let q, _) = v, !was { why = q.rawValue; c["quiet"] = q.rawValue }
                if v == .drop { why = "same restart"; break }
                if t >= end { break }
                t = min(end, t.addingTimeInterval(60))
                if t.timeIntervalSince(r.startedAt) > 6 * 3600 { break }
            }
            if !was { quiet[r.templateKey + " " + why, default: 0] += 1 }
            judge.updated(incident()); judge.closed(incident(), at: end)
            open[key] = (id, same?.start ?? r.startedAt, end, was)
        }
        let all = told.values.flatMap { $0 }, cal = Calendar.current
        for t in all { day[t.formatted(.iso8601.year().month().day()), default: 0] += 1 }
        let days = Set(rows.map { cal.startOfDay(for: $0.startedAt) }).sorted()
        let last = days.suffix(30).map { $0.formatted(.iso8601.year().month().day()) }
        for (k, v) in told.sorted(by: { $0.value.count > $1.value.count }) { print("told \(v.count)\t\(k)\t\(names[k]!.sorted { $0.value > $1.value }.prefix(4).map { "\($0.value)x \($0.key)" })") }
        for (k, v) in quiet.sorted(by: { $0.value > $1.value }).prefix(24) { print("quiet \(v)\t\(k)") }
        print("told \(all.count) over \(days.count) days = \(Double(all.count) / Double(days.count)) a day; last 30: \(Double(last.compactMap { day[$0] }.reduce(0, +)) / 30), quiet days \(last.filter { day[$0] == nil }.count), most \(last.compactMap { day[$0] }.max() ?? 0)")
    }
}
