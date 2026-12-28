#if DEBUG
import AIModel
import Foundation

/// Made-up apps for drawing Top now, Earlier and the pinned widgets: the same
/// as in the signed-off drawings.
@MainActor enum TopSamples {
    struct App { let name: String; var cpu: Double, gb: Double, slot: Int, count: Int }
    static let apps = [App(name: "Zoom", cpu: 142, gb: 1.9, slot: 0, count: 5), App(name: "Google Chrome", cpu: 96, gb: 5.4, slot: 1, count: 24), App(name: "Claude", cpu: 61, gb: 3.2, slot: 2, count: 9),
                       App(name: "Xcode", cpu: 38, gb: 6.1, slot: 4, count: 7), App(name: "Music", cpu: 9, gb: 0.4, slot: 5, count: 2), App(name: "Slack", cpu: 3, gb: 1.6, slot: 3, count: 6)]
    /// Smaller ones, for a high window.
    static let small: [(String, Double, Double)] = [("Spotlight", 8, 0.3), ("WindowServer", 7, 0.6), ("Mail", 2.2, 0.9), ("Safari", 2, 0.8), ("Messages", 1.8, 0.3), ("Finder", 1.2, 0.2), ("Calendar", 1, 0.1), ("Dock", 0.9, 0.05), ("Photos", 0.8, 0.5), ("Reminders", 0.4, 0.04), ("Notes", 0.3, 0.2)]
    /// The app the pointer is on.
    static var over: String?
    static let stuck = App(name: "Photo Helper", cpu: 99, gb: 0.7, slot: 6, count: 1)
    static var on = false, hours: (rows: [AppHour], now: Date)?
    static func id(_ n: String) -> String { "/Sample/\(n).app" }
    static func bytes(_ gb: Double) -> UInt64 { UInt64(gb * 1_073_741_824) }

    static func snapshot(_ list: [App]) -> ProcessSnapshot {
        var s = ProcessSnapshot.empty; s.sampled = true; s.sampledAt = Date(); s.count = 1027
        s.apps = list.enumerated().map { i, a in AppUse(id: id(a.name), name: a.name, path: id(a.name) + "/Contents/MacOS/\(a.name)", cpu: a.cpu, memory: bytes(a.gb), count: a.count, roots: [900_000 + i]) } + small.enumerated().map { i, a in AppUse(id: id(a.0), name: a.0, path: id(a.0) + "/Contents/MacOS/\(a.0)", cpu: a.1, memory: bytes(a.2), count: 1, roots: [910_000 + i]) }
        s.totalCPUPercent = list.reduce(29) { $0 + $1.cpu }
        return s
    }

    static func apply(_ state: String, _ router: PulseRouter, _ s: PulseServices) {
        on = false; hours = nil; over = nil
        switch state {
        case "wait": s.top.preview(colors: [:]); s.processes.preview(.empty); return
        case "fail": s.top.preview(colors: [:]); s.processes.preview(.empty, failed: true); return
        default: break
        }
        var list = state == "stuck" ? [stuck] + apps.dropFirst() : apps, used = 32.0, pressure = MemoryPressure.normal, swap = 0.0
        switch state {
        case "tight", "short": for (n, gb) in [("Xcode", 24.6), ("Google Chrome", 12.8), ("Claude", 5.9), ("Slack", 2.4)] { list[list.firstIndex { $0.name == n }!].gb = gb }; used = 59; pressure = state == "tight" ? .warn : .critical; swap = 6.6
        case "flat": for (n, cpu) in [("Xcode", 1410.0), ("Zoom", 22)] { list[list.firstIndex { $0.name == n }!].cpu = cpu }
        case "quiet": for (n, cpu) in [("Google Chrome", 4.6), ("Claude", 3), ("Slack", 2.8), ("Xcode", 2), ("Music", 1), ("Zoom", 0)] { list[list.firstIndex { $0.name == n }!].cpu = cpu }
        case "over": over = id("Google Chrome")
        default: break
        }
        on = true; s.top.preview(colors: Dictionary(uniqueKeysWithValues: (apps + [stuck]).map { (id($0.name), $0.slot) }))
        s.top.fake = (TopFacts.Mac(used: bytes(used), total: bytes(64), pressure: pressure, swap: bytes(swap), cores: 18, apps: 12), state == "stuck" ? [Incident(category: .cpu, severity: .watch, detectorID: "cpu.runaway", templateKey: "cpu.runaway", context: ["name": stuck.name, "pct": "99", "appPath": id(stuck.name) + "/Contents/MacOS/\(stuck.name)", "launch": "standalone"], signature: "cpu:runaway:\(stuck.name)", startedAt: Date().addingTimeInterval(-14 * 60 - 20))] : [])
        var shot = snapshot(Array(list))
        if state == "quiet" { shot.apps = shot.apps.map { var a = $0; if small.contains(where: { $0.0 == a.name }) { a.cpu /= 10 }; return a }; shot.totalCPUPercent = 21 }
        s.processes.preview(shot)
        if state == "app" { router.top.app = id("Google Chrome") }
        if state.hasPrefix("earlier") { router.top.tab = .earlier; hours = state == "earlier.none" ? ([], Date()) : week() }
    }

    static func parts(_ app: String) -> (parts: [TopPart], about: String)? {
        guard on, app == id("Google Chrome") else { return on ? ([], "Open since 8:41 AM.") : nil }
        return ([.init(kind: .pages, count: 19, cpu: 42, memory: bytes(3.4)), .init(kind: .itself, count: 1, cpu: 31, memory: bytes(0.88)), .init(kind: .graphics, count: 1, cpu: 18, memory: bytes(0.69)), .init(kind: .rest, count: 3, cpu: 5, memory: bytes(0.4))], "Made by Google LLC. Open since 8:41 AM.")
    }

    /// Today as in the drawing, and six days before it.
    static func week() -> (rows: [AppHour], now: Date) {
        let c = Calendar.current, now = c.date(bySettingHour: 15, minute: 40, second: 0, of: Date())!, today = c.startOfDay(for: now), names = ["Xcode", "Google Chrome", "Zoom", "Claude"], gb = [6.1, 5.4, 1.1, 3.2]
        let table: [Int: [Double]] = [7: [0, 0.3, 0, 0, 0.2], 8: [0.2, 0.8, 0, 0.3, 0.4], 9: [1.8, 0.9, 1.3, 0.4, 0.5], 10: [1.1, 0.8, 1.4, 0.5, 0.5], 11: [2.7, 0.9, 0, 0.8, 0.6], 12: [0.3, 0.7, 0, 0.2, 0.4], 13: [1.6, 0.9, 0, 1.1, 0.6], 14: [6.2, 0.8, 0, 1.4, 0.7], 15: [4.4, 0.9, 0, 1.2, 0.6]]
        var out: [AppHour] = []
        for d in 0..<7 {
            for h in 0..<24 where d > 0 || h <= 15 {
                let at = c.date(byAdding: .hour, value: h, to: c.date(byAdding: .day, value: -d, to: today)!)!, full = h == 15 && d == 0 ? 2400.0 : 3600, k = d == 0 ? 1 : [0, 0.8, 0.55, 1.1, 0.7, 0.15, 0.2][d]
                let v = (table[d == 0 ? h : (h + d) % 24] ?? [0, 0.05, 0, 0, 0.12]).map { $0 * k }
                var used = 14.2
                for (i, n) in names.enumerated() where v[i] > 0 {
                    used += gb[i]; let busy = i == 0 && h == 14 ? 48.0 * 60 : i == 3 && h == 14 ? 31 * 60 : v[i] > 0.6 ? full : v[i] > 0.2 ? full / 2 : 0
                    out.append(AppHour(at: at, app: id(n), name: n, path: id(n), cpu: v[i] * full, memory: gb[i] * 1_073_741_824 * full, busy: busy, most: gb[i] * 1_073_741_824 * 1.2, seconds: full))
                }
                out.append(AppHour(at: at, app: "", name: "", path: "", cpu: v.reduce(0, +) * full, memory: used * 1_073_741_824 * full, busy: 0, most: used * 1_073_741_824, seconds: full))
            }
        }
        return (out, now)
    }
}
#endif
